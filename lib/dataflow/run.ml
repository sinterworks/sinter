(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings
module Path = Sinter_paths.Path
module Streams = Map.Make (Stream_name)
module Slots = Map.Make (Slot_name)
module Reports = Set.Make (Report_record)

module Intents = Map.Make (struct
  type t = Slot_name.t * Path.t

  let compare (a, p) (b, q) =
    match Slot_name.compare a b with 0 -> Path.compare p q | c -> c
end)

type outcome = {
  findings : Finding_parts.t list;
  reports : Report_record.t list;
  store : Store_write_sink.outcome option;
}

exception Abort of Run_fault.t

type instance = {
  name : Node_name.t;
  inputs : Stream_name.t list;
  deliver : Stream_name.t -> Record.t -> unit;
  finish : unit -> unit;
}

let invalid what detail = Abort (Run_fault.Invalid_input { what; detail })
let get = function Ok x -> x | Error fault -> raise (Abort fault)
let node_text name = Node_name.to_string name
let stream_text name = Stream_name.to_string name

let rec duplicate compare = function
  | a :: (b :: _ as rest) -> compare a b = 0 || duplicate compare rest
  | [] | [ _ ] -> false

let has_duplicate compare items = duplicate compare (List.sort compare items)

(* @satisfies dataflow#run-graph@r1
   Refuses a caller source map with a missing port, an extra port, or a record
   that fails the schema of the kind of its port, before any node runs. *)
let source_records descriptor sources =
  let ports = Graph_descriptor.sources descriptor in
  let given = List.map fst sources in
  if has_duplicate Stream_name.compare given then
    raise (invalid "caller source map" "a port is given twice");
  List.iter
    (fun port ->
      if not (List.exists (Stream_name.equal port) ports) then
        raise
          (invalid "caller source map"
             (stream_text port ^ " is not a source port")))
    given;
  List.iter
    (fun port ->
      if not (List.exists (Stream_name.equal port) given) then
        raise
          (invalid "caller source map"
             ("the port " ^ stream_text port ^ " is missing")))
    ports;
  List.concat_map
    (fun (port, values) ->
      List.map
        (fun value ->
          match
            Option.bind (Graph_descriptor.kind_of descriptor port) (fun kind ->
                Record.of_json kind value)
          with
          | Some record -> (port, record)
          | None ->
              raise
                (invalid "caller source map"
                   ("a record of the port " ^ stream_text port
                  ^ " does not meet the schema of its kind")))
        values)
    sources

let slot_map slots =
  if has_duplicate Slot_name.compare (List.map fst slots) then
    raise (invalid "caller source slots" "a slot is given twice");
  List.fold_left
    (fun acc (name, slot) -> Slots.add name slot acc)
    Slots.empty slots

let inputs d =
  Node_descriptor.required_inputs d @ Node_descriptor.optional_inputs d

(* @satisfies dataflow#run-graph@r1
   Refuses an emission onto a stream that is not an output of the node or that
   does not have the kind of the record, and a record outside the area of the
   node: for an extension node, a finding class, an object kind, a report kind,
   or a store-write intent outside its namespace, and for a core node, a local
   store-write intent outside the slot sinter. *)
let check_emission descriptor ~producer ~outputs stream record =
  let node = "node " ^ node_text producer in
  if not (List.exists (Stream_name.equal stream) outputs) then
    raise (invalid node ("the node cannot emit onto " ^ stream_text stream));
  if Graph_descriptor.kind_of descriptor stream <> Some (Record.kind record)
  then
    raise
      (invalid node
         ("a record does not meet the schema of the stream "
        ^ stream_text stream));
  let confined =
    match (record : Record.t) with
    | Finding f -> Confinement.finding ~producer f
    | Canonical_object e ->
        Confinement.object_ ~producer (Object_envelope.object_ e)
    | Report r -> Confinement.report ~producer r
    | Store_write intent -> Confinement.store_write ~producer intent
    | _ -> true
  in
  if not confined then
    raise
      (invalid node
         ("the node emits a record outside its own area onto "
        ^ stream_text stream))

type meter = { totals : float array; mark : float ref; current : int ref }

let switch meter i =
  match meter with
  | None -> i
  | Some m ->
      let now = Gc.allocated_bytes () in
      let previous = !(m.current) in
      if previous >= 0 then
        m.totals.(previous) <- m.totals.(previous) +. (now -. !(m.mark));
      m.mark := now;
      m.current := i;
      previous

let within meter i f =
  let previous = switch meter i in
  let result = f () in
  ignore (switch meter previous : int);
  result

module Make (Fs : Sinter_file_read.Store_fs.S) = struct
  module Sink = Store_write_sink.Make (Fs)

  (* @satisfies dataflow#start-no-node-processes@r1
     Runs every node as OCaml code inside this process, and starts no process
     and no program. *)
  (* @satisfies dataflow#run-graph@r1
     Delivers the active-streams record to the nodes that list it, each record
     of a stream once for each emission to each reader, finishes each node
     after all its producers, and returns the terminal results only after a
     run with no run fault. *)
  let run_exn ?on_allocation graph ~sources ~slots ~store =
    let descriptor = Graph.descriptor graph in
    let records = source_records descriptor sources in
    let slots = slot_map slots in
    let nodes = Array.of_list (Graph.nodes graph) in
    let meter =
      Option.map
        (fun _ ->
          {
            totals = Array.make (Array.length nodes) 0.;
            mark = ref 0.;
            current = ref (-1);
          })
        on_allocation
    in
    let queue = Queue.create () in
    let readers = ref Streams.empty in
    let findings = ref Finding_sink.empty in
    let reports = ref Reports.empty in
    let writes = ref [] in
    let rec deliver_all () =
      match Queue.take_opt queue with
      | None -> ()
      | Some (stream, record) ->
          List.iter
            (fun reader -> reader.deliver stream record)
            (Option.value ~default:[] (Streams.find_opt stream !readers));
          deliver_all ()
    in
    let emit_of ~on_queued d stream record =
      let producer = Node_descriptor.name d in
      check_emission descriptor ~producer
        ~outputs:(Node_descriptor.outputs d)
        stream record;
      match (record : Record.t) with
      | Finding f when Stream_name.equal stream Stream_name.finding ->
          findings := get (Finding_sink.add !findings ~producer f)
      | Report r -> reports := Reports.add r !reports
      | Store_write intent -> (
          match store with
          | Some _ -> writes := (producer, intent) :: !writes
          | None ->
              raise
                (invalid "store-write sink"
                   "a node writes to the store, and the run has no target \
                    working tree"))
      | _ ->
          Queue.add (stream, record) queue;
          on_queued ()
    in
    let instance i node =
      let d = Node.descriptor node in
      let emit_record = emit_of ~on_queued:Fun.id d in
      let emit_finish =
        emit_of ~on_queued:(fun () -> within meter (-1) deliver_all) d
      in
      let name = Node_descriptor.name d in
      let base deliver finish = { name; inputs = inputs d; deliver; finish } in
      match (node : Node.t) with
      | Transform m ->
          let module M = (val m) in
          let state = ref (get (within meter i M.init)) in
          base
            (fun stream record ->
              within meter i (fun () ->
                  state :=
                    get (M.on_record !state ~stream record ~emit:emit_record)))
            (fun () ->
              within meter i (fun () -> get (M.finish !state ~emit:emit_finish)))
      | Discovery m ->
          let module M = (val m) in
          let state = ref (get (within meter i M.init)) in
          base
            (fun stream record ->
              within meter i (fun () ->
                  state :=
                    get (M.on_record !state ~stream record ~emit:emit_record)))
            (fun () ->
              within meter i (fun () ->
                  let paths =
                    List.map
                      (fun (slot, source) ->
                        (slot, get (Source_slot.paths source)))
                      (Slots.bindings slots)
                  in
                  get (M.finish !state ~paths ~emit:emit_finish)))
      | Byte_reader _ ->
          let intents = ref Intents.empty in
          let output = Node_descriptor.outputs d in
          (* @satisfies dataflow#run-graph@r1
             A byte reader checks the source slot of each read intent when the
             intent arrives, before any file read, deduplicates the intents by
             source and path, and reads only the files that valid intents name,
             one at a time. *)
          base
            (fun _ record ->
              match (record : Record.t) with
              | Read_intent { source; path } -> (
                  match Slots.find_opt source slots with
                  | Some slot ->
                      intents := Intents.add (source, path) slot !intents
                  | None ->
                      raise
                        (invalid
                           ("node " ^ node_text name)
                           "a read intent names a source slot that the run \
                            does not register"))
              | _ -> ())
            (fun () ->
              Intents.iter
                (fun (source, path) slot ->
                  let status =
                    within meter i (fun () -> get (Source_slot.read slot path))
                  in
                  List.iter
                    (fun stream ->
                      emit_finish stream
                        (Record.file_content ~source path status))
                    output)
                !intents)
    in
    let instances = Array.mapi instance nodes in
    readers :=
      Array.fold_right
        (fun inst acc ->
          List.fold_left
            (fun acc stream ->
              Streams.update stream
                (fun l -> Some (inst :: Option.value ~default:[] l))
                acc)
            acc inst.inputs)
        instances Streams.empty;
    Queue.add
      (Stream_name.active_streams, Record.active_streams descriptor)
      queue;
    List.iter (fun entry -> Queue.add entry queue) records;
    deliver_all ();
    Array.iter (fun inst -> inst.finish ()) instances;
    let store =
      Option.map
        (fun target -> get (Sink.evaluate target (List.rev !writes)))
        store
    in
    (match (on_allocation, meter) with
    | Some report, Some m ->
        Array.iteri (fun i inst -> report inst.name m.totals.(i)) instances
    | _ -> ());
    {
      findings = Finding_sink.findings !findings;
      reports = Reports.elements !reports;
      store;
    }

  let run ?on_allocation graph ~sources ~slots ~store =
    match run_exn ?on_allocation graph ~sources ~slots ~store with
    | outcome -> Ok outcome
    | exception Abort fault -> Error fault
end
