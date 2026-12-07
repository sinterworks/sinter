(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Json = Sinter_json
module Kinds = Map.Make (Stream_name)

type error =
  | Malformed of string
  | Duplicate_node of Node_name.t
  | Invalid_output of { node : Node_name.t; stream : Stream_name.t }
  | Sink_input of { node : Node_name.t; stream : Stream_name.t }
  | Uncovered_input of { node : Node_name.t; stream : Stream_name.t }
  | Extension_output of { node : Node_name.t; stream : Stream_name.t }
  | Cycle of Node_name.t

type t = {
  kinds : Stream_kind.t Kinds.t;
  sources : Stream_name.t list;
  nodes : Node_descriptor.t list;
  active : Stream_name.t list;
}

let ( let* ) = Result.bind

let rec first = function
  | [] -> Ok ()
  | check :: rest ->
      let* () = check () in
      first rest

let each items check = first (List.map (fun item () -> check item) items)

let inputs d =
  Node_descriptor.required_inputs d @ Node_descriptor.optional_inputs d

let declare streams =
  List.fold_left
    (fun acc (name, kind) ->
      let* kinds = acc in
      if Stream_name.is_reserved_sink name then
        Error (Malformed "a reserved sink name is declared as a stream")
      else if Stream_name.equal name Stream_name.active_streams then
        Error (Malformed "active-streams is declared as a stream")
      else if not (Stream_kind.is_declarable kind) then
        Error (Malformed "a declared stream has a kind that is not declarable")
      else if Kinds.mem name kinds then
        Error (Malformed "a stream is declared twice")
      else Ok (Kinds.add name kind kinds))
    (Ok Kinds.empty) streams

let check_sources kinds sources =
  if
    List.length (List.sort_uniq Stream_name.compare sources)
    <> List.length sources
  then Error (Malformed "a source is listed twice")
  else if List.exists (fun s -> not (Kinds.mem s kinds)) sources then
    Error (Malformed "a source is not a declared stream")
  else Ok ()

(* @satisfies dataflow#validate-graph@r1
   Refuses two nodes of one name. *)
let check_unique nodes =
  let rec go seen = function
    | [] -> Ok ()
    | d :: rest ->
        let name = Node_descriptor.name d in
        if List.exists (Node_name.equal name) seen then
          Error (Duplicate_node name)
        else go (name :: seen) rest
  in
  go [] nodes

(* @satisfies dataflow#validate-graph@r1
   Refuses an output that is a source, that is neither a reserved sink name nor
   a declared stream, or that is a reserved sink name of a host-reader node. *)
let check_outputs kinds sources d =
  each (Node_descriptor.outputs d) (fun s ->
      let sink = Stream_name.is_reserved_sink s in
      if
        List.exists (Stream_name.equal s) sources
        || (not (sink || Kinds.mem s kinds))
        || (sink && Node_descriptor.role d = Node_descriptor.Host_reader)
      then Error (Invalid_output { node = Node_descriptor.name d; stream = s })
      else Ok ())

(* @satisfies dataflow#validate-graph@r1
   Refuses a reserved sink name as an input. *)
let check_sink_inputs d =
  each (inputs d) (fun s ->
      if Stream_name.is_reserved_sink s then
        Error (Sink_input { node = Node_descriptor.name d; stream = s })
      else Ok ())

(* @satisfies dataflow#validate-graph@r1
   Refuses a required input that is neither active-streams nor an active
   stream. *)
let check_covered active d =
  each (Node_descriptor.required_inputs d) (fun s ->
      if
        Stream_name.equal s Stream_name.active_streams
        || List.exists (Stream_name.equal s) active
      then Ok ()
      else Error (Uncovered_input { node = Node_descriptor.name d; stream = s }))

let confined_kind = function
  | Some (Stream_kind.Read_intent | Finding | Canonical_object) -> true
  | _ -> false

(* @satisfies dataflow#validate-graph@r1
   An extension node writes only streams of its own namespace, core streams of
   kind read-intent, finding, or canonical-object, and reserved sinks. *)
let check_confined kinds d =
  match Node_name.namespace (Node_descriptor.name d) with
  | None -> Ok ()
  | Some ns ->
      each (Node_descriptor.outputs d) (fun s ->
          match Stream_name.namespace s with
          | Some own when String.equal own ns -> Ok ()
          | None
            when Stream_name.is_reserved_sink s
                 || confined_kind (Kinds.find_opt s kinds) ->
              Ok ()
          | Some _ | None ->
              Error
                (Extension_output { node = Node_descriptor.name d; stream = s }))

(* @satisfies dataflow#validate-graph@r1
   Orders the nodes by Kahn's algorithm. When a node never becomes free of
   unfinished producers, the walk back along its unfinished producers repeats
   a node, and that node lies on a directed cycle. *)
let order nodes =
  let nodes = Array.of_list nodes in
  let n = Array.length nodes in
  let producers =
    Array.fold_left
      (fun acc (i, d) ->
        List.fold_left
          (fun acc s ->
            Kinds.update s (fun l -> Some (i :: Option.value ~default:[] l)) acc)
          acc
          (Node_descriptor.outputs d))
      Kinds.empty
      (Array.mapi (fun i d -> (i, d)) nodes)
  in
  let preds =
    Array.map
      (fun d ->
        List.sort_uniq Int.compare
          (List.concat_map
             (fun s -> Option.value ~default:[] (Kinds.find_opt s producers))
             (inputs d)))
      nodes
  in
  let waiting = Array.map List.length preds in
  let succs = Array.make n [] in
  Array.iteri
    (fun j ps -> List.iter (fun i -> succs.(i) <- j :: succs.(i)) ps)
    preds;
  let ready = Queue.create () in
  Array.iteri (fun i w -> if w = 0 then Queue.add i ready) waiting;
  let rec go acc =
    match Queue.take_opt ready with
    | None -> List.rev acc
    | Some i ->
        List.iter
          (fun j ->
            waiting.(j) <- waiting.(j) - 1;
            if waiting.(j) = 0 then Queue.add j ready)
          (List.rev succs.(i));
        go (nodes.(i) :: acc)
  in
  let sorted = go [] in
  let seen = Array.make n false in
  let rec on_cycle i =
    if seen.(i) then i
    else (
      seen.(i) <- true;
      on_cycle (List.find (fun p -> waiting.(p) > 0) preds.(i)))
  in
  match List.find_opt (fun i -> waiting.(i) > 0) (List.init n Fun.id) with
  | Some i -> Error (Cycle (Node_descriptor.name nodes.(on_cycle i)))
  | None -> Ok sorted

let make ~streams ~sources ~nodes =
  let* kinds = declare streams in
  let* () = check_sources kinds sources in
  let active =
    List.sort_uniq Stream_name.compare
      (sources @ List.concat_map Node_descriptor.outputs nodes)
  in
  let* () = check_unique nodes in
  let* () = each nodes (check_outputs kinds sources) in
  let* () = each nodes check_sink_inputs in
  let* () = each nodes (check_covered active) in
  let* () = each nodes (check_confined kinds) in
  let* sorted = order nodes in
  Ok { kinds; sources; nodes = sorted; active }

let name_decoder =
  Json_build.option_decoder "not a stream name" Stream_name.of_string
    Json_build.text_decoder

let streams_decoder =
  Json.Decode.check
    (function
      | Json.Object members ->
          List.fold_left
            (fun acc (key, value) ->
              let* streams = acc in
              match
                (Stream_name.of_string (Sinter_text.Text.encode key), value)
              with
              | Some name, Json.String text -> (
                  match
                    Stream_kind.of_string (Sinter_text.Text.encode text)
                  with
                  | Some kind -> Ok ((name, kind) :: streams)
                  | None -> Error "not a stream kind")
              | _ -> Error "not a stream name with a stream kind")
            (Ok []) members
          |> Result.map List.rev
      | _ -> Error "not an object")
    Json.Decode.value

let decoder =
  let open Json.Decode in
  object_
    (let+ streams = required "streams" streams_decoder
     and+ sources = required "sources" (array name_decoder)
     and+ nodes =
       required "nodes"
         (array
            (Json_build.option_decoder "not a node descriptor"
               Node_descriptor.of_json value))
     in
     (streams, sources, nodes))

let of_json value =
  match Json.Decode.run decoder value with
  | Ok (streams, sources, nodes) -> make ~streams ~sources ~nodes
  | Error e -> Error (Malformed (Json.Decode.error_message e))

let streams g = Kinds.bindings g.kinds
let sources g = g.sources
let nodes g = g.nodes

let kind_of g name =
  match Kinds.find_opt name g.kinds with
  | Some kind -> Some kind
  | None ->
      List.assoc_opt
        (Stream_name.to_string name)
        [
          ("finding", Stream_kind.Finding);
          ("report", Report);
          ("store-write", Store_write);
          ("active-streams", Active_streams);
        ]

let active_streams g = g.active
