(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_dataflow
module Path = Sinter_paths.Path
module String_map = Map.Make (String)
module String_set = Set.Make (String)
module Int_map = Map.Make (Int)
module Path_set = Set.Make (Path)
module Content_id = Sinter_ontology.Content_id

let ( let* ) = Result.bind
let declared_stream = Stream_input.stream "declared-items"
let paths_stream = Stream_input.stream "tree-paths"
let edges_stream = Stream_input.stream "edges"
let tests_stream = Stream_input.stream "tests"
let outcomes_stream = Stream_input.stream "test-outcomes"
let retirement_stream = Stream_input.stream "retirement"
let contents_stream = Stream_input.stream "file-contents"
let intents_stream = Stream_input.stream "read-intents"
let findings_stream = Stream_input.stream "raw-findings"
let invalid = Stream_input.invalid

let unknown_stream =
  invalid ~what:"vectors input" "the record comes from an unknown stream"

let in_trees trees tree = List.exists (Slot_name.equal tree) trees
let slot_key slot = Text.encode (Slot_name.to_text slot)
let path_key path = Text.encode (Path.to_text path)
let slots trees = List.sort_uniq Slot_name.compare trees

let add_to key value map =
  String_map.update key
    (fun list -> Some (value :: Option.value ~default:[] list))
    map

let of_key key map = Option.value ~default:[] (String_map.find_opt key map)
let of_slot slot map = of_key (slot_key slot) map

let all f list =
  List.fold_left
    (fun acc x ->
      let* acc = acc in
      let* y = f x in
      Ok (y :: acc))
    (Ok []) list
  |> Result.map List.rev

type paths_and_items = {
  paths : Path.t list String_map.t;
  items : Stream_input.declared list String_map.t;
}

let keep_path trees state record =
  Result.map
    (fun (tree, path) ->
      if in_trees trees tree then
        { state with paths = add_to (slot_key tree) path state.paths }
      else state)
    (Stream_input.tree_path record)

let keep_declared trees state record =
  Result.map
    (fun (d : Stream_input.declared) ->
      if in_trees trees d.tree then
        { state with items = add_to (slot_key d.tree) d state.items }
      else state)
    (Stream_input.declared record)

let read_intents_descriptor =
  Stream_input.descriptor ~name:"vector-reads"
    ~inputs:[ declared_stream; paths_stream ]
    ~optional:[] ~outputs:[ intents_stream ]

(* @satisfies vectors#give-vector-files@r1
   The node asks for the bytes of the file of each owner of a vector file in
   each tree, so that the node vectors can read every vector file once. *)
let read_intents_node binding ~trees =
  let module M = struct
    type state = paths_and_items

    let descriptor = read_intents_descriptor
    let init () = Ok { paths = String_map.empty; items = String_map.empty }

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream paths_stream then keep_path trees state record
      else if Stream_name.equal stream declared_stream then
        keep_declared trees state record
      else Error unknown_stream

    let finish state ~emit =
      let intents =
        List.concat_map
          (fun slot ->
            let items =
              Array.of_list
                (List.map
                   (fun (d : Stream_input.declared) -> d.item)
                   (of_slot slot state.items))
            in
            Bindings.owners items binding ~paths:(of_slot slot state.paths)
            |> List.map snd
            |> List.sort_uniq Path.compare
            |> List.map (fun path -> (slot, path)))
          (slots trees)
      in
      List.iter
        (fun (source, path) ->
          emit intents_stream (Record.read_intent ~source path))
        intents;
      Ok ()
  end in
  Node.transform (module M)

let descriptor =
  Stream_input.descriptor ~name:"vectors"
    ~inputs:
      [
        declared_stream;
        edges_stream;
        contents_stream;
        retirement_stream;
        tests_stream;
        paths_stream;
      ]
    ~optional:[ outcomes_stream ] ~outputs:[ findings_stream ]

type state = {
  base : paths_and_items;
  edges : (Text.t * Content_id.t option * bool) list String_map.t;
  tests : Text.t list String_map.t;
  outcomes : Stream_input.outcome_record list String_map.t;
  retirement : Stream_input.retirement list String_map.t;
  files : (string * Vector_file.t option) String_map.t;
}

let content_key source path = slot_key source ^ "\000" ^ path_key path

let file_entry path = function
  | Record.Found bytes ->
      ( "found " ^ Digest.BLAKE256.to_hex (Digest.BLAKE256.string bytes),
        Some (Vector_file.read path (Some bytes)) )
  | Record.Symbolic_link -> ("symbolic-link", Some (Vector_file.read path None))
  | Record.Not_a_regular_file ->
      ("not-a-regular-file", Some (Vector_file.read path None))
  | Record.No_file -> ("no-file", None)

let keep_content binding trees state record =
  let* source, path, status = Stream_input.file_content record in
  if in_trees trees source && Vector_files.binds_path binding path then
    let key = content_key source path in
    let ((digest, _) as entry) = file_entry path status in
    match String_map.find_opt key state.files with
    | Some (other, _) when not (String.equal other digest) ->
        Error
          (invalid ~what:"file-contents record"
             "two records of one source and path differ")
    | Some _ | None ->
        Ok { state with files = String_map.add key entry state.files }
  else Ok state

let keep_edge trees state record =
  Result.map
    (fun (e : Stream_input.edge) ->
      match e.test with
      | Some id when in_trees trees e.tree ->
          let cited = if e.verifies then e.cited else None in
          {
            state with
            edges = add_to (slot_key e.tree) (id, cited, e.fits) state.edges;
          }
      | Some _ | None -> state)
    (Stream_input.edge record)

let keep_test trees state record =
  Result.map
    (fun (tree, id) ->
      if in_trees trees tree then
        { state with tests = add_to (slot_key tree) id state.tests }
      else state)
    (Stream_input.test record)

let outcome_tree = function
  | Stream_input.Evidence { tree; _ } | Stream_input.Test { tree; _ } -> tree

let keep_outcome trees state record =
  Result.map
    (fun o ->
      let tree = outcome_tree o in
      if in_trees trees tree then
        { state with outcomes = add_to (slot_key tree) o state.outcomes }
      else state)
    (Stream_input.test_outcome record)

let keep_retirement trees state record =
  Result.map
    (function
      | Some (r : Stream_input.retirement) when in_trees trees r.tree ->
          {
            state with
            retirement = add_to (slot_key r.tree) r state.retirement;
          }
      | Some _ | None -> state)
    (Stream_input.retirement record)

let on_record binding trees state ~stream record =
  if Stream_name.equal stream paths_stream then
    Result.map
      (fun base -> { state with base })
      (keep_path trees state.base record)
  else if Stream_name.equal stream declared_stream then
    Result.map
      (fun base -> { state with base })
      (keep_declared trees state.base record)
  else if Stream_name.equal stream edges_stream then
    keep_edge trees state record
  else if Stream_name.equal stream tests_stream then
    keep_test trees state record
  else if Stream_name.equal stream outcomes_stream then
    keep_outcome trees state record
  else if Stream_name.equal stream retirement_stream then
    keep_retirement trees state record
  else if Stream_name.equal stream contents_stream then
    keep_content binding trees state record
  else Error unknown_stream

let in_force_map records =
  List.fold_left
    (fun acc (r : Stream_input.retirement) ->
      let* map = acc in
      let key = Content_id.to_string r.content_id in
      match String_map.find_opt key map with
      | Some (other : Stream_input.retirement)
        when not (Text.equal other.name r.name && other.state = r.state) ->
          Error
            (invalid ~what:"retirement record"
               ("two records of the content ID " ^ key
              ^ " differ in the name or the approval state"))
      | Some other ->
          Ok
            (String_map.add key
               { r with in_force = r.in_force || other.in_force }
               map)
      | None -> Ok (String_map.add key r map))
    (Ok String_map.empty) records

let slot_items state slot =
  let* in_force = in_force_map (of_slot slot state.retirement) in
  all
    (fun (d : Stream_input.declared) ->
      let key = Content_id.to_string d.content_id in
      match String_map.find_opt key in_force with
      | Some (r : Stream_input.retirement) ->
          Ok ({ d.item with in_force = d.item.in_force && r.in_force }, key)
      | None ->
          Error
            (invalid ~what:"retirement record"
               ("no retirement record has the content ID " ^ key)))
    (List.rev (of_slot slot state.base.items))

let missing path =
  Error
    (Run_fault.Missing_part
       {
         what = "the bytes of the vector file " ^ path_key path;
         recovery_hint = "Read the bound vector files of the tree.";
       })

let owner_files state slot owners =
  all
    (fun (i, path) ->
      match String_map.find_opt (content_key slot path) state.files with
      | Some (_, Some file) -> Ok (i, file)
      | Some (_, None) | None -> missing path)
    owners

let test_positions slot ids =
  let* set =
    List.fold_left
      (fun acc id ->
        let* set = acc in
        let key = Text.encode id in
        if String_set.mem key set then
          Error
            (invalid ~what:"tests record"
               ("two tests of the slot " ^ slot_key slot ^ " have the test ID "
              ^ key))
        else Ok (String_set.add key set))
      (Ok String_set.empty) ids
  in
  Ok
    (String_map.of_list
       (List.mapi (fun i key -> (key, i)) (String_set.elements set)))

let position what positions id =
  match String_map.find_opt (Text.encode id) positions with
  | Some i -> Ok i
  | None -> Error (invalid ~what ("no test has the test ID " ^ Text.encode id))

let add_evidence evidence has_evidence =
  match evidence with
  | Some other when other <> has_evidence ->
      Error
        (invalid ~what:"test-outcomes record"
           "two evidence marker records of one slot differ")
  | Some _ | None -> Ok (Some has_evidence)

let add_outcome positions outcomes id outcome =
  let* i = position "test-outcomes record" positions id in
  match Int_map.find_opt i outcomes with
  | Some other when other <> outcome ->
      Error
        (invalid ~what:"test-outcomes record"
           ("two test outcome records of the test ID " ^ Text.encode id
          ^ " differ"))
  | Some _ | None -> Ok (Int_map.add i outcome outcomes)

let evidence_and_outcomes positions records =
  let* evidence, outcomes =
    List.fold_left
      (fun acc record ->
        let* evidence, outcomes = acc in
        match record with
        | Stream_input.Evidence { has_evidence; _ } ->
            Result.map
              (fun evidence -> (evidence, outcomes))
              (add_evidence evidence has_evidence)
        | Stream_input.Test { id; outcome; _ } ->
            Result.map
              (fun outcomes -> (evidence, outcomes))
              (add_outcome positions outcomes id outcome))
      (Ok (None, Int_map.empty))
      records
  in
  Ok
    ( Option.value ~default:false evidence,
      Array.init (String_map.cardinal positions) (fun i ->
          Int_map.find_opt i outcomes) )

let verifies_edges positions keys edges =
  let by_id =
    List.fold_left
      (fun map (i, key) -> add_to key i map)
      String_map.empty
      (List.mapi (fun i key -> (i, key)) keys)
  in
  let* lists =
    all
      (fun (id, cited, fits) ->
        let* source = position "edges record" positions id in
        Ok
          (match cited with
          | Some cid ->
              List.map
                (fun cited -> { Coverage.source; cited; fits })
                (of_key (Content_id.to_string cid) by_id)
          | None -> []))
      edges
  in
  Ok (List.concat lists)

let slot_findings binding historical_paths state slot =
  let* pairs = slot_items state slot in
  let items = Array.of_list (List.map fst pairs) in
  let paths =
    Path_set.elements (Path_set.of_list (of_slot slot state.base.paths))
  in
  let* files = owner_files state slot (Bindings.owners items binding ~paths) in
  let pins = Form_pins.resolve items files in
  let* positions = test_positions slot (of_slot slot state.tests) in
  let* has_evidence, outcomes =
    evidence_and_outcomes positions (of_slot slot state.outcomes)
  in
  let* edges =
    verifies_edges positions (List.map snd pairs) (of_slot slot state.edges)
  in
  Ok
    (Bindings.findings ~tree:slot items binding ~paths
       ~files:(List.map snd files)
    @ Form_pins.findings ~tree:slot items pins
    @ Form_pins.retired_findings ~tree:slot items
        ~historical:(Form_pins.historical historical_paths)
        pins
    @ Coverage.findings ~tree:slot ~has_evidence items pins ~outcomes edges)

(* @satisfies vectors#give-vector-file-findings@r1
   @satisfies vectors#give-form-pin-findings@r1
   @satisfies vectors#give-retired-form-findings@r1
   @satisfies vectors#give-unverified-vector-findings@r1
   The node computes the findings of every tree before it emits any of them,
   so that a fault in one tree gives no finding for any tree. *)
let node binding ~historical_paths ~trees =
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor

    let init () =
      Ok
        {
          base = { paths = String_map.empty; items = String_map.empty };
          edges = String_map.empty;
          tests = String_map.empty;
          outcomes = String_map.empty;
          retirement = String_map.empty;
          files = String_map.empty;
        }

    let on_record state ~stream record ~emit:_ =
      on_record binding trees state ~stream record

    let finish state ~emit =
      let* lists =
        all (slot_findings binding historical_paths state) (slots trees)
      in
      List.iter
        (fun f -> emit findings_stream (Record.finding f))
        (List.concat lists);
      Ok ()
  end in
  Node.transform (module M)
