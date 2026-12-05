(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings
open Sinter_object_store
open Sinter_dataflow
module Path = Sinter_paths.Path
module Json = Sinter_json
module Store_fs = Sinter_file_read.Store_fs
module S = Set_vectors
module Gen = QCheck2.Gen

let property ?(count = 300) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text_of s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> Alcotest.failf "invalid UTF-8 text: %S" s

let path_of s =
  match Path.of_text (text_of s) with
  | Ok p -> p
  | Error _ -> Alcotest.failf "invalid path: %S" s

let path_str p = Text.encode (Path.to_text p)

let slot_of s =
  match Slot_name.of_text (text_of s) with
  | Some sl -> sl
  | None -> Alcotest.failf "invalid slot name: %S" s

let msg_of s =
  match Message.of_text (text_of s) with
  | Ok m -> m
  | Error _ -> Alcotest.failf "invalid message: %S" s

let subj_of s =
  match Subject.of_text (text_of s) with
  | Ok sub -> sub
  | Error _ -> Alcotest.failf "invalid subject: %S" s

let cls_of s =
  match Class_slug.of_text (text_of s) with
  | Some c -> c
  | None -> Alcotest.failf "invalid class slug: %S" s

let cid_of s =
  match Content_id.of_string s with
  | Some id -> id
  | None -> Alcotest.failf "invalid content ID: %S" s

let node_name_of s =
  match Node_name.of_string s with
  | Some n -> n
  | None -> Alcotest.failf "invalid node name: %S" s

let stream_name_of s =
  match Stream_name.of_string s with
  | Some n -> n
  | None -> Alcotest.failf "invalid stream name: %S" s

let stream_kind_of s =
  match Stream_kind.of_string s with
  | Some k -> k
  | None -> Alcotest.failf "invalid stream kind: %S" s

let nd_of ~name ~role ?(req = []) ?(opt = []) ?(out = []) () =
  match
    Node_descriptor.make ~name:(node_name_of name) ~role
      ~required_inputs:(List.map stream_name_of req)
      ~optional_inputs:(List.map stream_name_of opt)
      ~outputs:(List.map stream_name_of out)
  with
  | Some d -> d
  | None -> Alcotest.failf "invalid node descriptor for %s" name

let req_cid = cid_of "req:442f852e381c18d89738bdf874e3c83b"

let approval_obj ?subject ?ts ?(revises = []) by judges =
  match
    Object.approval ~by:(text_of by) ~judges ~revises
      ?subject:(Option.map text_of subject)
      ?ts:(Option.map text_of ts) ()
  with
  | Some o -> o
  | None -> Alcotest.fail "approval constructor returned None"

let decline_obj ?reason ?subject ?ts ?(revises = []) by judges =
  match
    Object.decline ~by:(text_of by) ~judges ~revises
      ?reason:(Option.map text_of reason)
      ?subject:(Option.map text_of subject)
      ?ts:(Option.map text_of ts) ()
  with
  | Some o -> o
  | None -> Alcotest.fail "decline constructor returned None"

let void_obj ?ts ?(revises = []) by reason withdraws =
  match
    Object.void ~by:(text_of by) ~reason:(text_of reason) ~withdraws ~revises
      ?ts:(Option.map text_of ts) ()
  with
  | Some o -> o
  | None -> Alcotest.fail "void constructor returned None"

let ext_obj ?(v = 1) ?(extra = []) kind =
  let json =
    S.object_ ([ ("kind", S.string kind); ("v", S.integer v) ] @ extra)
  in
  match Object.of_json json with
  | Some o -> o
  | None -> Alcotest.failf "ext_obj failed for %s" kind

let finding_of ?tree ?location ?mark ?(related = []) ~ackable cls subj msg =
  match
    Finding_parts.make ~tree:(Option.map slot_of tree) ~class_slug:(cls_of cls)
      ~subject:(subj_of subj) ~message:(msg_of msg) ~location ~mark ~related
      ~ackable
  with
  | Ok f -> f
  | Error _ -> Alcotest.fail "Finding_parts.make failed"

let report_of ?tree ?details ~kind msg =
  match
    Report_record.make ~kind ~message:(msg_of msg)
      ?tree:(Option.map slot_of tree) ?details ()
  with
  | Some r -> r
  | None -> Alcotest.failf "Report_record.make failed for %s" kind

let decode_vector_bytes = function
  | Json.String t -> Text.encode t
  | v -> (
      match Json.Hex_bytes.of_json v with
      | Some b -> b
      | None -> Alcotest.failf "unexpected byte content: %s" (S.print v))

let decode_hex_payload v =
  match Json.Hex_bytes.of_json v with
  | Some b -> b
  | None -> Alcotest.failf "expected byte-payload: %s" (S.print v)

let bool_of = function
  | Json.Boolean b -> b
  | other -> Alcotest.failf "expected boolean: %s" (S.print other)

let path_segments_of_str s = String.split_on_char '/' s

let proper_ancestors names =
  let rec go prefix = function
    | [] | [ _ ] -> []
    | x :: rest ->
        let next = prefix @ [ x ] in
        next :: go next rest
  in
  go [] names

let parent_of names =
  match List.rev names with [] | [ _ ] -> [] | _ :: rev -> List.rev rev

module Fake_fs = struct
  type entry =
    | Regular of string
    | Dir
    | Symlink
    | Other
    | Read_error
    | Write_refused

  type call =
    | Inspect of string list
    | Ensure_dir of string list
    | Write_new_object of string list * string
    | Write_local_file of string list * string
    | Delete_regular_file of string list

  let nodes : (string list, entry) Hashtbl.t = Hashtbl.create 64
  let log : call list ref = ref []
  let written_store : (string, string) Hashtbl.t = Hashtbl.create 16
  let written_local : (string, string) Hashtbl.t = Hashtbl.create 16
  let deleted_store : string list ref = ref []
  let deleted_local : string list ref = ref []

  let write_override : (call -> (unit, Store_fs.write_error) result option) ref
      =
    ref (fun _ -> None)

  let inspect_override :
      (string list -> (Store_fs.inspected, Store_fs.failure) result option) ref
      =
    ref (fun _ -> None)

  let reset entries =
    Hashtbl.reset nodes;
    Hashtbl.reset written_store;
    Hashtbl.reset written_local;
    deleted_store := [];
    deleted_local := [];
    log := [];
    (write_override := fun _ -> None);
    (inspect_override := fun _ -> None);
    List.iter (fun (k, v) -> Hashtbl.replace nodes k v) entries

  let calls () = List.rev !log

  let has_mutating_calls () =
    List.exists (function Inspect _ -> false | _ -> true) !log

  let is_prefix a b =
    let rec go = function
      | [], _ :: _ -> true
      | x :: xs, y :: ys when String.equal x y -> go (xs, ys)
      | _ -> false
    in
    go (a, b)

  let is_implicit_dir names =
    Hashtbl.fold (fun k _ acc -> acc || is_prefix names k) nodes false

  let inspect ~root:_ names =
    log := Inspect names :: !log;
    match !inspect_override names with
    | Some res -> res
    | None -> (
        if names = [] then Error Store_fs.Invalid_names
        else
          let rec check_anc = function
            | [] -> `Continue
            | a :: rest -> (
                match Hashtbl.find_opt nodes a with
                | Some (Dir | Write_refused) -> check_anc rest
                | Some Read_error -> `Result (Ok Store_fs.Cannot_read)
                | Some (Regular _ | Symlink | Other) ->
                    `Result (Ok (Store_fs.Blocked_ancestor a))
                | None ->
                    if is_implicit_dir a then check_anc rest
                    else `Result (Ok Store_fs.Missing))
          in
          match check_anc (proper_ancestors names) with
          | `Result r -> r
          | `Continue -> (
              match Hashtbl.find_opt nodes names with
              | Some (Regular b) -> Ok (Store_fs.Regular b)
              | Some Dir -> Ok Store_fs.Directory
              | Some Symlink -> Ok Store_fs.Symbolic_link
              | Some Other -> Ok Store_fs.Other_kind
              | Some Read_error -> Ok Store_fs.Cannot_read
              | Some Write_refused ->
                  if is_implicit_dir names then Ok Store_fs.Directory
                  else Ok (Store_fs.Regular "")
              | None ->
                  if is_implicit_dir names then Ok Store_fs.Directory
                  else Ok Store_fs.Missing))

  let ensure_dir_inner names =
    match names with
    | ".sinter" :: _ ->
        let rec step prefix = function
          | [] -> Ok ()
          | x :: rest -> (
              let cur = prefix @ [ x ] in
              match Hashtbl.find_opt nodes cur with
              | Some (Dir | Write_refused) -> step cur rest
              | Some (Regular _ | Symlink | Other | Read_error) ->
                  Error (Store_fs.Ancestor_not_directory cur)
              | None ->
                  if is_implicit_dir cur then (
                    Hashtbl.replace nodes cur Dir;
                    step cur rest)
                  else if
                    prefix <> []
                    && Hashtbl.find_opt nodes prefix = Some Write_refused
                  then
                    Error (Store_fs.System { names = cur; error = Unix.EACCES })
                  else (
                    Hashtbl.replace nodes cur Dir;
                    step cur rest))
        in
        step [] names
    | _ -> Error Store_fs.Not_in_store

  let ensure_dir ~root:_ names =
    let c = Ensure_dir names in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> ensure_dir_inner names

  let write_new_object ~root:_ names bytes =
    let c = Write_new_object (names, bytes) in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> (
        match names with
        | ".sinter" :: "objects" :: _ :: _ -> (
            let parent = parent_of names in
            match ensure_dir_inner parent with
            | Error e -> Error e
            | Ok () -> (
                if Hashtbl.find_opt nodes parent = Some Write_refused then
                  Error (Store_fs.System { names; error = Unix.EACCES })
                else
                  match Hashtbl.find_opt nodes names with
                  | Some Write_refused ->
                      Error (Store_fs.System { names; error = Unix.EACCES })
                  | Some _ -> Error Store_fs.Target_exists
                  | None ->
                      if is_implicit_dir names then Error Store_fs.Target_exists
                      else (
                        Hashtbl.replace nodes names (Regular bytes);
                        Hashtbl.replace written_store (String.concat "/" names)
                          bytes;
                        Ok ())))
        | _ -> Error Store_fs.Not_in_store)

  let write_local_file ~root:_ names bytes =
    let c = Write_local_file (names, bytes) in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> (
        match names with
        | ".sinter" :: "local" :: _ :: _ -> (
            let parent = parent_of names in
            match ensure_dir_inner parent with
            | Error e -> Error e
            | Ok () -> (
                if Hashtbl.find_opt nodes parent = Some Write_refused then
                  Error (Store_fs.System { names; error = Unix.EACCES })
                else
                  match Hashtbl.find_opt nodes names with
                  | Some Write_refused ->
                      Error (Store_fs.System { names; error = Unix.EACCES })
                  | Some (Dir | Symlink | Other | Read_error) ->
                      Error Store_fs.Target_not_regular
                  | Some (Regular _) | None ->
                      if is_implicit_dir names then
                        Error Store_fs.Target_not_regular
                      else (
                        Hashtbl.replace nodes names (Regular bytes);
                        Hashtbl.replace written_local (String.concat "/" names)
                          bytes;
                        Ok ())))
        | _ -> Error Store_fs.Not_in_store)

  let delete_regular_file ~root:_ names =
    let c = Delete_regular_file names in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> (
        match names with
        | ".sinter" :: area :: _ -> (
            let rec check_anc = function
              | [] -> Ok ()
              | a :: rest -> (
                  match Hashtbl.find_opt nodes a with
                  | Some (Dir | Write_refused) -> check_anc rest
                  | Some (Regular _ | Symlink | Other | Read_error) ->
                      Error (Store_fs.Ancestor_not_directory a)
                  | None ->
                      if is_implicit_dir a then check_anc rest
                      else Error (Store_fs.Ancestor_missing a))
            in
            let parent = parent_of names in
            match check_anc (proper_ancestors names) with
            | Error e -> Error e
            | Ok () -> (
                match Hashtbl.find_opt nodes names with
                | Some Write_refused ->
                    Error (Store_fs.System { names; error = Unix.EACCES })
                | Some (Regular _) ->
                    if Hashtbl.find_opt nodes parent = Some Write_refused then
                      Error (Store_fs.System { names; error = Unix.EACCES })
                    else (
                      Hashtbl.remove nodes names;
                      let p = String.concat "/" names in
                      if String.equal area "objects" then
                        deleted_store := p :: !deleted_store
                      else if String.equal area "local" then
                        deleted_local := p :: !deleted_local;
                      Ok ())
                | Some (Dir | Symlink | Other | Read_error) ->
                    Error Store_fs.Target_not_regular
                | None ->
                    if is_implicit_dir names then
                      Error Store_fs.Target_not_regular
                    else Error Store_fs.Target_missing))
        | _ -> Error Store_fs.Not_in_store)
end

module Fake_sink = Store_write_sink.Make (Fake_fs)
module Fake_run = Run.Make (Fake_fs)
module Posix_sink = Store_write_sink.Make (Store_fs.Posix)
module Posix_run = Run.Make (Store_fs.Posix)

let dataflow_set = S.read "dataflow"

let give_record (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let kind_str = Text.encode (S.to_text (S.member "kind" vector.input)) in
  let kind = stream_kind_of kind_str in
  let record_json = S.member "record" vector.input in
  let valid = Record.validate kind record_json in
  let decoded = Record.of_json kind record_json in
  Alcotest.(check bool)
    "Record.validate agrees with Record.of_json" valid (Option.is_some decoded);
  (match decoded with
  | Some r ->
      Alcotest.(check bool)
        "Record.kind matches input kind" true
        (Record.kind r = kind);
      let round = Record.to_json r in
      Alcotest.(check bool)
        "Record.to_json round-trips valid vector record" true
        (Json.equal round record_json)
  | None -> ());
  {
    S.result = Some (if valid then "valid" else "invalid");
    values = S.object_ [];
  }

(* @verifies dataflow#{record-vector@r1, validate-stream-record@r1}
   Each vector gives a stream kind, a candidate JSON record, and the expected
   validity; the test fails when Record.validate, Record.of_json, Record.kind,
   or Record.to_json round-tripping disagrees. *)
let record_vectors =
  S.group dataflow_set ~name:"records" ~form:"#record-vector@r1" give_record

let give_graph (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let res = Graph_descriptor.of_json vector.input in
  (match res with
  | Ok gd ->
      let names =
        List.map
          (fun d -> Node_name.to_string (Node_descriptor.name d))
          (Graph_descriptor.nodes gd)
      in
      let index_of = Hashtbl.create 16 in
      List.iteri (fun i n -> Hashtbl.replace index_of n i) names;
      let producers = Hashtbl.create 16 in
      List.iter
        (fun d ->
          let n = Node_name.to_string (Node_descriptor.name d) in
          List.iter
            (fun out ->
              let s = Stream_name.to_string out in
              let prev =
                Option.value (Hashtbl.find_opt producers s) ~default:[]
              in
              Hashtbl.replace producers s (n :: prev))
            (Node_descriptor.outputs d))
        (Graph_descriptor.nodes gd);
      List.iter
        (fun d ->
          let n = Node_name.to_string (Node_descriptor.name d) in
          let idx_n = Hashtbl.find index_of n in
          List.iter
            (fun inp ->
              let s = Stream_name.to_string inp in
              let ps =
                Option.value (Hashtbl.find_opt producers s) ~default:[]
              in
              List.iter
                (fun p ->
                  Alcotest.(check bool)
                    "producer precedes consumer in Graph_descriptor.nodes" true
                    (Hashtbl.find index_of p < idx_n))
                ps)
            (Node_descriptor.required_inputs d
            @ Node_descriptor.optional_inputs d))
        (Graph_descriptor.nodes gd)
  | Error _ -> ());
  {
    S.result = Some (if Result.is_ok res then "valid" else "invalid");
    values = S.object_ [];
  }

(* @verifies dataflow#{graph-vector@r1, validate-graph@r1}
   Each vector gives a candidate graph descriptor JSON value and the expected
   validity; the test fails when Graph_descriptor.of_json disagrees or returns
   nodes out of topological order. *)
let graph_vectors =
  S.group dataflow_set ~name:"graphs" ~form:"#graph-vector@r1" give_graph

let parse_slot_entry json =
  match S.member_opt "error" json with
  | Some (Json.String t) when String.equal (Text.encode t) "read-error" ->
      Source_slot.make
        ~read:(fun p ->
          Error (Run_fault.Read_error { path = Some p; detail = "slot error" }))
        ~paths:(fun () ->
          Error (Run_fault.Read_error { path = None; detail = "slot error" }))
  | Some other ->
      Alcotest.failf "unexpected slot error value: %s" (S.print other)
  | None ->
      let tbl = Hashtbl.create 16 in
      let all_paths = ref [] in
      List.iter
        (fun (k, v) ->
          let p =
            match Path.of_text k with
            | Ok p -> p
            | Error _ ->
                Alcotest.failf "invalid path in source-slots: %S"
                  (Text.encode k)
          in
          all_paths := p :: !all_paths;
          let status = Text.encode (S.to_text (S.member "status" v)) in
          let outcome =
            match status with
            | "found" ->
                Ok (Record.Found (decode_hex_payload (S.member "content" v)))
            | "no-file" -> Ok Record.No_file
            | "symbolic-link" -> Ok Record.Symbolic_link
            | "not-a-regular-file" -> Ok Record.Not_a_regular_file
            | "read-error" ->
                Error
                  (Run_fault.Read_error { path = Some p; detail = "read error" })
            | other -> Alcotest.failf "unexpected slot file status: %S" other
          in
          Hashtbl.replace tbl (path_str p) outcome)
        (S.members json);
      let sorted_paths = List.sort Path.compare !all_paths in
      Source_slot.make
        ~read:(fun p ->
          match Hashtbl.find_opt tbl (path_str p) with
          | Some res -> res
          | None -> Ok Record.No_file)
        ~paths:(fun () -> Ok sorted_paths)

let sorted_json_list xs = List.sort Json.compare_canonical xs

let json_multiset_equal a b =
  List.equal Json.equal (sorted_json_list a) (sorted_json_list b)

let build_discovery_node (nd : Node_descriptor.t) =
  let out_stream =
    match Node_descriptor.outputs nd with
    | [ s ] -> s
    | _ -> Alcotest.fail "discovery node in vector must have 1 output"
  in
  Node.discovery
    (module struct
      type state = unit

      let descriptor = nd
      let init () = Ok ()
      let on_record () ~stream:_ _ ~emit:_ = Ok ()

      let finish () ~paths ~emit =
        List.iter
          (fun (slot, slot_paths) ->
            let sorted = List.sort Path.compare slot_paths in
            let rec_json =
              S.object_
                [
                  ( "paths",
                    Json.array
                      (List.map (fun p -> S.string (path_str p)) sorted) );
                  ("source", S.text (Slot_name.to_text slot));
                ]
            in
            emit out_stream (Record.json rec_json))
          paths;
        Ok ()
    end)

let build_transform_node (gd : Graph_descriptor.t) (nd : Node_descriptor.t)
    cases =
  let declared_inputs =
    Node_descriptor.required_inputs nd @ Node_descriptor.optional_inputs nd
  in
  Node.transform
    (module struct
      type state = (string, Json.t list) Hashtbl.t

      let descriptor = nd

      let init () =
        let tbl = Hashtbl.create 8 in
        List.iter
          (fun s -> Hashtbl.replace tbl (Stream_name.to_string s) [])
          declared_inputs;
        Ok tbl

      let on_record tbl ~stream record ~emit:_ =
        let key = Stream_name.to_string stream in
        let prev = Option.value (Hashtbl.find_opt tbl key) ~default:[] in
        Hashtbl.replace tbl key (Record.to_json record :: prev);
        Ok tbl

      let finish tbl ~emit =
        let matches_case case =
          let when_obj = S.member "when" case in
          List.for_all
            (fun s ->
              let key = Stream_name.to_string s in
              let got = Option.value (Hashtbl.find_opt tbl key) ~default:[] in
              let expected = S.elements (S.member key when_obj) in
              json_multiset_equal got expected)
            declared_inputs
        in
        match List.find_opt matches_case cases with
        | None ->
            Alcotest.failf "no matching transform case for node %s"
              (Node_name.to_string (Node_descriptor.name nd))
        | Some case -> (
            match S.member_opt "fault" case with
            | Some (Json.Boolean true) ->
                Error
                  (Run_fault.Invalid_input
                     { what = "transform"; detail = "vector node fault" })
            | _ -> (
                match S.member_opt "emit" case with
                | None -> Ok ()
                | Some emit_obj ->
                    List.iter
                      (fun (k, v) ->
                        let s_name = stream_name_of (Text.encode k) in
                        let kind =
                          match Graph_descriptor.kind_of gd s_name with
                          | Some k -> k
                          | None -> Stream_kind.Json_value
                        in
                        List.iter
                          (fun item ->
                            let record =
                              match Record.of_json kind item with
                              | Some r -> r
                              | None -> Record.json item
                            in
                            emit s_name record)
                          (S.elements v))
                      (S.members emit_obj);
                    Ok ()))
    end)

let give_execution (vector : Sinter_test_vectors.Test_vector_set.vector) =
  Fake_fs.reset [];
  let graph_json = S.member "graph" vector.input in
  let sources_json = S.member "sources" vector.input in
  let slots_json =
    Option.value
      (S.member_opt "source-slots" vector.input)
      ~default:(S.object_ [])
  in
  let transforms_json =
    Option.value
      (S.member_opt "transforms" vector.input)
      ~default:(S.object_ [])
  in
  let fail_answer = { S.result = Some "failed"; values = S.object_ [] } in
  match Graph_descriptor.of_json graph_json with
  | Error _ -> fail_answer
  | Ok gd -> (
      let parsed_slots =
        List.fold_left
          (fun acc (k, v) ->
            match (acc, Slot_name.of_text k) with
            | Error _, _ -> Error ()
            | _, None -> Error ()
            | Ok lst, Some sl -> Ok ((sl, parse_slot_entry v) :: lst))
          (Ok []) (S.members slots_json)
      in
      let parsed_sources =
        List.fold_left
          (fun acc (k, v) ->
            match (acc, Stream_name.of_string (Text.encode k), v) with
            | Error _, _, _ -> Error ()
            | Ok lst, Some sn, Json.Array items -> Ok ((sn, items) :: lst)
            | _ -> Error ())
          (Ok []) (S.members sources_json)
      in
      match (parsed_slots, parsed_sources) with
      | Error (), _ | _, Error () -> fail_answer
      | Ok slots, Ok sources -> (
          let nodes =
            List.map
              (fun nd ->
                match Node_descriptor.role nd with
                | Node_descriptor.Host_reader ->
                    let all_in =
                      Node_descriptor.required_inputs nd
                      @ Node_descriptor.optional_inputs nd
                    in
                    let is_byte_reader =
                      List.exists
                        (fun s ->
                          Graph_descriptor.kind_of gd s
                          = Some Stream_kind.Read_intent)
                        all_in
                    in
                    if is_byte_reader then Node.byte_reader nd
                    else build_discovery_node nd
                | Node_descriptor.Transform ->
                    let n_str = Node_name.to_string (Node_descriptor.name nd) in
                    let cases =
                      match S.member_opt n_str transforms_json with
                      | None -> []
                      | Some obj -> S.elements (S.member "cases" obj)
                    in
                    build_transform_node gd nd cases)
              (Graph_descriptor.nodes gd)
          in
          match
            Graph.make
              ~streams:(Graph_descriptor.streams gd)
              ~sources:(Graph_descriptor.sources gd)
              nodes
          with
          | Error _ -> fail_answer
          | Ok graph -> (
              match
                Fake_run.run graph ~sources:(List.rev sources)
                  ~slots:(List.rev slots) ~store:None
              with
              | Error _ -> fail_answer
              | Ok outcome ->
                  Alcotest.(check bool)
                    "store outcome is None when no target working tree" true
                    (Option.is_none outcome.store);
                  {
                    S.result = Some "ok";
                    values =
                      S.object_
                        [
                          ( "findings",
                            Json.array
                              (List.map Finding_parts.to_json outcome.findings)
                          );
                          ( "reports",
                            Json.array
                              (List.map Report_record.to_json outcome.reports)
                          );
                        ];
                  })))

(* @verifies dataflow#{execution-vector@r1, run-graph@r1, evaluate-finding-sink@r1}
   Each vector gives a graph descriptor, caller sources, source slots, and
   transform tables; the test runs the graph through Run.Make and fails when
   the outcome, findings, or reports disagree. *)
let execution_vectors =
  S.group dataflow_set ~name:"execution" ~form:"#execution-vector@r1"
    give_execution

let eval_finding_emissions emissions =
  List.fold_left
    (fun acc em ->
      match acc with
      | Error _ as e -> e
      | Ok sink -> (
          let p_str = Text.encode (S.to_text (S.member "producer" em)) in
          let rec_json = S.member "record" em in
          match (Node_name.of_string p_str, Finding_parts.of_json rec_json) with
          | Some producer, Ok finding -> Finding_sink.add sink ~producer finding
          | _ ->
              Error
                (Run_fault.Invalid_input
                   { what = "emission"; detail = "invalid producer or record" })
          ))
    (Ok Finding_sink.empty) emissions

let give_finding_sink (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let emissions = S.elements (S.member "emissions" vector.input) in
  let fwd = eval_finding_emissions emissions in
  let rev = eval_finding_emissions (List.rev emissions) in
  match (fwd, rev) with
  | Ok s1, Ok s2 ->
      let f1 = Finding_sink.findings s1 in
      let f2 = Finding_sink.findings s2 in
      Alcotest.(check bool)
        "finding sink is order-independent" true
        (List.equal Finding_parts.equal f1 f2);
      {
        S.result = Some "ok";
        values =
          S.object_
            [ ("findings", Json.array (List.map Finding_parts.to_json f1)) ];
      }
  | Error _, Error _ -> { S.result = Some "failed"; values = S.object_ [] }
  | _ -> Alcotest.fail "finding sink depended on emission arrival order"

(* @verifies dataflow#{finding-sink-vector@r1, evaluate-finding-sink@r1}
   Each vector gives producer-attributed finding emissions and expects either
   sorted deduplicated findings or failure; the test fails when Finding_sink
   disagrees or depends on emission order. *)
let finding_sink_vectors =
  S.group dataflow_set ~name:"finding-sink" ~form:"#finding-sink-vector@r1"
    give_finding_sink

let fake_entries_of_files_json files_json =
  List.map
    (fun (k, v) ->
      let names = path_segments_of_str (Text.encode k) in
      let status = Text.encode (S.to_text (S.member "status" v)) in
      let entry =
        match status with
        | "found" ->
            Fake_fs.Regular (decode_vector_bytes (S.member "content" v))
        | "directory" -> Fake_fs.Dir
        | "symbolic-link" -> Fake_fs.Symlink
        | "not-a-regular-file" -> Fake_fs.Other
        | "read-error" -> Fake_fs.Read_error
        | "write-refused" -> Fake_fs.Write_refused
        | other -> Alcotest.failf "unexpected files status: %S" other
      in
      (names, entry))
    (S.members files_json)

let base_store_of_json base_json =
  List.fold_left
    (fun acc (k, v) ->
      let path =
        match Path.of_text k with
        | Ok p -> p
        | Error _ -> Alcotest.failf "invalid path in base: %S" (Text.encode k)
      in
      let bytes = decode_vector_bytes v in
      match Store_file.classify path bytes with
      | Store_file.Valid o -> Store.add acc o
      | Store_file.Newer_form _ | Store_file.Broken _ -> acc)
    Store.empty (S.members base_json)

let is_core_statement (o : Object.t) =
  match Object.kind o with
  | Object_kind.Core
      (Object_kind.Approval | Object_kind.Decline | Object_kind.Void) ->
      true
  | _ -> false

let give_store_write_sink (vector : Sinter_test_vectors.Test_vector_set.vector)
    =
  let files_json =
    Option.value (S.member_opt "files" vector.input) ~default:(S.object_ [])
  in
  let base = Option.map base_store_of_json (S.member_opt "base" vector.input) in
  let persons =
    match S.member_opt "persons" vector.input with
    | None -> Persons.unbound
    | Some arr -> Persons.listed (List.map S.to_text (S.elements arr))
  in
  let agent_execution =
    Option.value
      (Option.map bool_of (S.member_opt "agent-execution" vector.input))
      ~default:false
  in
  let person_confirmed =
    Option.value
      (Option.map bool_of (S.member_opt "person-confirmed" vector.input))
      ~default:false
  in
  let prior_read_error =
    Option.value
      (Option.map bool_of (S.member_opt "read-error" vector.input))
      ~default:false
  in
  let raw_emissions = S.elements (S.member "emissions" vector.input) in
  let parsed_emissions =
    List.fold_left
      (fun acc em ->
        match acc with
        | Error () -> Error ()
        | Ok lst -> (
            let p_str = Text.encode (S.to_text (S.member "producer" em)) in
            let intent_json = S.member "intent" em in
            match
              (Node_name.of_string p_str, Store_write_intent.of_json intent_json)
            with
            | Some p, Some intent -> Ok ((p, intent) :: lst)
            | _ -> Error ()))
      (Ok []) raw_emissions
  in
  Fake_fs.reset (fake_entries_of_files_json files_json);
  let confirm_calls = ref 0 in
  let confirm_seen = ref [] in
  let target : Store_write_sink.target =
    {
      root = "r";
      base;
      persons;
      agent_execution;
      confirm =
        (fun items ->
          incr confirm_calls;
          confirm_seen := items;
          person_confirmed);
    }
  in
  let fail_answer = { S.result = Some "failed"; values = S.object_ [] } in
  match parsed_emissions with
  | Error () -> fail_answer
  | Ok rev_emissions -> (
      let emissions = List.rev rev_emissions in
      if prior_read_error then
        let read_nd =
          nd_of ~name:"reader" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
            ~out:[ "fc" ] ()
        in
        let emit_nd =
          nd_of ~name:"emitter" ~role:Node_descriptor.Transform
            ~out:[ "store-write" ] ()
        in
        let emit_node =
          Node.transform
            (module struct
              type state = unit

              let descriptor = emit_nd
              let init () = Ok ()
              let on_record () ~stream:_ _ ~emit:_ = Ok ()

              let finish () ~emit =
                List.iter
                  (fun (_, intent) ->
                    emit Stream_name.store_write (Record.store_write intent))
                  emissions;
                Ok ()
            end)
        in
        let graph =
          match
            Graph.make
              ~streams:
                [
                  (stream_name_of "ri", Stream_kind.Read_intent);
                  (stream_name_of "fc", Stream_kind.File_content);
                ]
              ~sources:[ stream_name_of "ri" ]
              [ Node.byte_reader read_nd; emit_node ]
          with
          | Ok g -> g
          | Error _ -> Alcotest.fail "prior-read-error test graph must be valid"
        in
        let bad_slot =
          Source_slot.make
            ~read:(fun p ->
              Error
                (Run_fault.Read_error { path = Some p; detail = "prior error" }))
            ~paths:(fun () -> Ok [ path_of "a.md" ])
        in
        let res =
          Fake_run.run graph
            ~sources:
              [
                ( stream_name_of "ri",
                  [
                    S.object_
                      [ ("path", S.string "a.md"); ("source", S.string "work") ];
                  ] );
              ]
            ~slots:[ (slot_of "work", bad_slot) ]
            ~store:(Some target)
        in
        match res with
        | Error (Run_fault.Read_error _) ->
            Alcotest.(check bool)
              "prior read error writes nothing" false
              (Fake_fs.has_mutating_calls ());
            fail_answer
        | Ok _ -> Alcotest.fail "prior read error must fail the run"
        | Error _ ->
            Alcotest.fail "prior read error must return Run_fault.Read_error"
      else
        let needs_confirm =
          List.exists
            (fun (_, intent) ->
              match intent with
              | Store_write_intent.Object_write { object_; confirm } ->
                  is_core_statement object_ || confirm <> []
              | _ -> false)
            emissions
        in
        match Fake_sink.evaluate target emissions with
        | Error fault ->
            (match fault with
            | Run_fault.Store_apply_failed { partial_writes_applied = true; _ }
              ->
                ()
            | _ ->
                Alcotest.(check bool)
                  "failed store-write-sink without partial apply writes nothing"
                  false
                  (Hashtbl.length Fake_fs.written_store > 0
                  || Hashtbl.length Fake_fs.written_local > 0
                  || !Fake_fs.deleted_store <> []
                  || !Fake_fs.deleted_local <> []));
            Alcotest.(check bool)
              "confirm called at most once on failure" true (!confirm_calls <= 1);
            fail_answer
        | Ok outcome ->
            Alcotest.(check int)
              "confirm call count matches batch requirement"
              (if needs_confirm then 1 else 0)
              !confirm_calls;
            if needs_confirm then
              Alcotest.(check bool)
                "confirm items passed to callback match outcome.confirm_items"
                true
                (List.equal Message.equal !confirm_seen outcome.confirm_items);
            let step_written_store = ref [] in
            let step_deleted_store = ref [] in
            let step_written_local = ref [] in
            let step_deleted_local = ref [] in
            List.iter
              (fun (p, st) ->
                let ps = path_str p in
                match (Store_layout.area p, st) with
                | Store_layout.Store, Store_write.Create ->
                    let bytes =
                      match Hashtbl.find_opt Fake_fs.written_store ps with
                      | Some b -> b
                      | None ->
                          Alcotest.failf
                            "expected written store file in Fake_fs: %s" ps
                    in
                    step_written_store :=
                      (ps, Json.Hex_bytes.to_json bytes) :: !step_written_store
                | Store_layout.Store, Store_write.Unchanged ->
                    Alcotest.(check bool)
                      "Unchanged store file was not written" false
                      (Hashtbl.mem Fake_fs.written_store ps)
                | Store_layout.Store, Store_write.Delete ->
                    Alcotest.(check bool)
                      "Deleted store file was removed" true
                      (List.mem ps !Fake_fs.deleted_store);
                    step_deleted_store := ps :: !step_deleted_store
                | Store_layout.Local, (Store_write.Create | Store_write.Replace)
                  ->
                    let bytes =
                      match Hashtbl.find_opt Fake_fs.written_local ps with
                      | Some b -> b
                      | None ->
                          Alcotest.failf
                            "expected written local file in Fake_fs: %s" ps
                    in
                    step_written_local :=
                      (ps, Json.Hex_bytes.to_json bytes) :: !step_written_local
                | Store_layout.Local, Store_write.Delete ->
                    Alcotest.(check bool)
                      "Deleted local file was removed" true
                      (List.mem ps !Fake_fs.deleted_local);
                    step_deleted_local := ps :: !step_deleted_local
                | Store_layout.Local, Store_write.Already_absent ->
                    Alcotest.(check bool)
                      "Already_absent local file was not deleted" false
                      (List.mem ps !Fake_fs.deleted_local)
                | _ -> Alcotest.failf "unexpected step for %s" ps)
              outcome.steps;
            let confirm_json =
              Json.array
                (List.map
                   (fun m -> S.text (Message.to_text m))
                   outcome.confirm_items)
            in
            {
              S.result = Some "ok";
              values =
                S.object_
                  [
                    ("confirm", confirm_json);
                    ( "deleted-local-files",
                      Json.array
                        (List.map S.string (List.rev !step_deleted_local)) );
                    ( "deleted-store-files",
                      Json.array
                        (List.map S.string (List.rev !step_deleted_store)) );
                    ("written-local-files", S.object_ !step_written_local);
                    ("written-store-files", S.object_ !step_written_store);
                  ];
            })

(* @verifies dataflow#{store-write-sink-vector@r1, evaluate-store-write-sink@r1}
   Each vector gives pre-write tree entries, optional base store, persons,
   agent and confirmation flags, and store-write emissions; the test runs
   Store_write_sink.Make (and Run.Make on prior read-error) and fails when
   the result, confirmation items, or durable file effects disagree. *)
let store_write_sink_vectors =
  S.group dataflow_set ~name:"store-write-sink"
    ~form:"#store-write-sink-vector@r1" give_store_write_sink

let vector_groups =
  [
    record_vectors;
    graph_vectors;
    execution_vectors;
    finding_sink_vectors;
    store_write_sink_vectors;
  ]

let is_lower_alnum c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
let is_lower_alpha c = c >= 'a' && c <= 'z'

let ref_is_bare_kind_word s =
  let n = String.length s in
  if n = 0 || not (is_lower_alpha s.[0]) then false
  else
    let rec go i prev_dash =
      if i >= n then not prev_dash
      else
        let c = s.[i] in
        if c = '-' then if prev_dash then false else go (i + 1) true
        else if is_lower_alnum c then go (i + 1) false
        else false
    in
    go 1 false

let ref_is_object_kind_word s =
  match String.split_on_char '/' s with
  | [ w ] -> ref_is_bare_kind_word w
  | [ ns; w ] ->
      ref_is_bare_kind_word ns && ref_is_bare_kind_word w
      && not (String.equal ns "sinter")
  | _ -> false

(* @verifies dataflow#validate-stream-record@r1
   Tests Node_name, Stream_name, and Stream_kind constructors, accessors,
   predicates, ordering, and error conditions. *)
let test_names_kinds_and_json_build () =
  let s_core = stream_name_of "parser-1" in
  Alcotest.(check string)
    "core word to_string" "parser-1"
    (Stream_name.to_string s_core);
  Alcotest.(check (option string))
    "core word namespace" None
    (Stream_name.namespace s_core);
  let s_ext = stream_name_of "my-ns/check-2" in
  Alcotest.(check (option string))
    "ext namespace" (Some "my-ns")
    (Stream_name.namespace s_ext);
  Alcotest.(check bool) "word equal" true (Stream_name.equal s_core s_core);
  Alcotest.(check bool) "word not equal" false (Stream_name.equal s_core s_ext);
  Alcotest.(check int)
    "word compare" (-1)
    (Int.compare (Stream_name.compare s_ext s_core) 0);
  Alcotest.(check int)
    "word compare reversed" 1
    (Int.compare (Stream_name.compare s_core s_ext) 0);
  Alcotest.(check int) "word compare equal" 0 (Stream_name.compare s_ext s_ext);
  Alcotest.(check bool)
    "sinter bare word is valid" true
    (Option.is_some (Stream_name.of_string "sinter"));
  Alcotest.(check bool)
    "sinter namespace rejected" true
    (Option.is_none (Stream_name.of_string "sinter/x"));
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("of_string rejects " ^ bad)
        true
        (Option.is_none (Stream_name.of_string bad)))
    [ ""; "Lint"; "1a"; "-a"; "a-"; "a--b"; "a_b"; "sinter/a"; "a/b/c" ];
  Alcotest.(check bool)
    "Node_name equal/compare" true
    (let a = node_name_of "acme/a" and b = node_name_of "parser" in
     Node_name.equal a a
     && (not (Node_name.equal a b))
     && Node_name.compare a b < 0
     && Node_name.namespace a = Some "acme"
     && Node_name.namespace b = None);
  Alcotest.(check string)
    "finding" "finding"
    (Stream_name.to_string Stream_name.finding);
  Alcotest.(check string)
    "report" "report"
    (Stream_name.to_string Stream_name.report);
  Alcotest.(check string)
    "store-write" "store-write"
    (Stream_name.to_string Stream_name.store_write);
  Alcotest.(check string)
    "active-streams" "active-streams"
    (Stream_name.to_string Stream_name.active_streams);
  List.iter
    (fun (s, expected) ->
      Alcotest.(check bool)
        ("is_reserved_sink " ^ Stream_name.to_string s)
        expected
        (Stream_name.is_reserved_sink s))
    [
      (Stream_name.finding, true);
      (Stream_name.report, true);
      (Stream_name.store_write, true);
      (Stream_name.active_streams, false);
      (stream_name_of "acme/finding", false);
      (stream_name_of "raw-finding", false);
    ];
  let all_kinds =
    [
      (Stream_kind.Json_value, "json-value", true);
      (Stream_kind.Read_intent, "read-intent", true);
      (Stream_kind.File_content, "file-content", true);
      (Stream_kind.Canonical_object, "canonical-object", true);
      (Stream_kind.Finding, "finding", true);
      (Stream_kind.Report, "report", false);
      (Stream_kind.Store_write, "store-write", false);
      (Stream_kind.Active_streams, "active-streams", false);
    ]
  in
  List.iter
    (fun (k, name, decl) ->
      Alcotest.(check string)
        ("to_string " ^ name) name (Stream_kind.to_string k);
      Alcotest.(check bool)
        ("of_string " ^ name) true
        (Stream_kind.of_string name = Some k);
      Alcotest.(check bool)
        ("is_declarable " ^ name) decl
        (Stream_kind.is_declarable k))
    all_kinds;
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("unknown stream kind " ^ bad)
        true
        (Option.is_none (Stream_kind.of_string bad)))
    [ ""; "FINDING"; "json"; "active_streams"; "store_write"; "sinter/finding" ]

let word_piece_gen =
  Gen.oneof_list
    [ "a"; "b"; "z"; "0"; "9"; "-"; "/"; "sinter"; "acme"; "A"; "_"; "." ]

let candidate_name_gen =
  Gen.oneof
    [
      Gen.map (String.concat "")
        (Gen.list_size (Gen.int_range 0 5) word_piece_gen);
      Gen.oneof_list
        [
          "parser";
          "acme/lint";
          "my-ns/rule-1";
          "sinter";
          "sinter/lint";
          "a--b";
          "-a/b";
          "a/-b";
          "a/b/c";
          "a/";
          "/a";
          "";
        ];
    ]

(* @verifies dataflow#validate-stream-record@r1
   Verifies that Node_name and Stream_name agree with the
   object-kind-word grammar (excluding the sinter namespace) and preserve text,
   namespace, equality, and code-point comparison. *)
let prop_names_match_grammar =
  property ~count:500
    ~name:"Node_name and Stream_name match object-kind-word grammar"
    ~print:String.escaped candidate_name_gen (fun s ->
      let expected = ref_is_object_kind_word s in
      let expected_ns =
        match String.index_opt s '/' with
        | None -> None
        | Some i -> Some (String.sub s 0 i)
      in
      match (Node_name.of_string s, Stream_name.of_string s) with
      | Some nn, Some sn ->
          expected
          && String.equal (Node_name.to_string nn) s
          && String.equal (Stream_name.to_string sn) s
          && Node_name.namespace nn = expected_ns
          && Stream_name.namespace sn = expected_ns
          && Node_name.equal nn nn && Stream_name.equal sn sn
          && Node_name.compare nn nn = 0
          && Stream_name.compare sn sn = 0
      | None, None -> not expected
      | _ -> false)

(* @verifies dataflow#validate-stream-record@r1
   Tests all eight Record kinds, Object_envelope, Report_record, and
   Store_write_intent constructors, accessors, round-trips, confirm:[], raw
   non-UTF-8 bytes, and Active_streams invariants. *)
let test_records_unit () =
  let gd =
    match
      Graph_descriptor.make
        ~streams:
          [
            (stream_name_of "z-src", Stream_kind.Json_value);
            (stream_name_of "a-out", Stream_kind.Json_value);
            (stream_name_of "unused", Stream_kind.Json_value);
          ]
        ~sources:[ stream_name_of "z-src" ]
        ~nodes:
          [
            nd_of ~name:"n" ~role:Node_descriptor.Transform
              ~req:[ "active-streams"; "z-src" ]
              ~out:[ "a-out"; "report" ] ();
          ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "valid graph descriptor expected"
  in
  let r_active = Record.active_streams gd in
  Alcotest.(check bool)
    "active_streams record kind" true
    (Record.kind r_active = Stream_kind.Active_streams);
  (match r_active with
  | Record.Active_streams xs ->
      Alcotest.(check (list string))
        "active_streams sorted, unique, excludes active-streams and unused"
        [ "a-out"; "report"; "z-src" ]
        (List.map Stream_name.to_string xs)
  | _ -> Alcotest.fail "expected Active_streams");
  Alcotest.(check bool)
    "active_streams round-trip" true
    (Option.is_some
       (Record.of_json Stream_kind.Active_streams (Record.to_json r_active)));
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("reject bad active-streams " ^ S.print bad)
        false
        (Record.validate Stream_kind.Active_streams bad))
    [
      S.object_ [ ("streams", Json.array [ S.string "b"; S.string "a" ]) ];
      S.object_ [ ("streams", Json.array [ S.string "a"; S.string "a" ]) ];
      S.object_ [ ("streams", Json.array [ S.string "active-streams" ]) ];
      S.object_ [ ("streams", Json.array [ S.string "sinter/x" ]) ];
    ];
  let r_ri = Record.read_intent ~source:(slot_of "work") (path_of "a/b.bin") in
  Alcotest.(check bool)
    "read_intent kind" true
    (Record.kind r_ri = Stream_kind.Read_intent);
  (match Record.of_json Stream_kind.Read_intent (Record.to_json r_ri) with
  | Some (Record.Read_intent { source; path }) ->
      Alcotest.(check string)
        "ri source" "work"
        (Text.encode (Slot_name.to_text source));
      Alcotest.(check string) "ri path" "a/b.bin" (path_str path)
  | _ -> Alcotest.fail "read_intent round-trip failed");
  let raw_bytes = "\x00\xff\xfe\x80\x81\x0a\x0d" in
  let r_fc_found =
    Record.file_content ~source:(slot_of "head") (path_of "raw.bin")
      (Record.Found raw_bytes)
  in
  (match
     Record.of_json Stream_kind.File_content (Record.to_json r_fc_found)
   with
  | Some (Record.File_content { status = Record.Found b; _ }) ->
      Alcotest.(check string)
        "non-UTF-8 File_content bytes preserved" raw_bytes b
  | _ -> Alcotest.fail "File_content Found round-trip failed");
  List.iter
    (fun st ->
      let r = Record.file_content ~source:(slot_of "head") (path_of "p") st in
      match Record.of_json Stream_kind.File_content (Record.to_json r) with
      | Some (Record.File_content { status; _ }) ->
          Alcotest.(check bool) "file_status round-trip" true (status = st)
      | _ -> Alcotest.fail "file_status round-trip failed")
    [ Record.No_file; Record.Symbolic_link; Record.Not_a_regular_file ];
  let name_o = Option.get (Object.name (text_of "billing#cap")) in
  let env_no_tree = Object_envelope.make name_o in
  let env_tree = Object_envelope.make ~tree:(slot_of "head") name_o in
  Alcotest.(check bool)
    "Object_envelope accessors" true
    (Object.equal (Object_envelope.object_ env_no_tree) name_o
    && Content_id.equal
         (Object_envelope.id env_no_tree)
         (Object.content_id name_o)
    && Option.is_none (Object_envelope.tree env_no_tree)
    && Option.equal Slot_name.equal
         (Object_envelope.tree env_tree)
         (Some (slot_of "head")));
  let r_co = Record.canonical_object env_tree in
  (match Record.of_json Stream_kind.Canonical_object (Record.to_json r_co) with
  | Some (Record.Canonical_object e) ->
      Alcotest.(check bool)
        "Object_envelope round-trip" true
        (Object.equal (Object_envelope.object_ e) name_o
        && Option.equal Slot_name.equal (Object_envelope.tree e)
             (Some (slot_of "head")))
  | _ -> Alcotest.fail "Canonical_object round-trip failed");
  let f =
    finding_of ~tree:"head" ~ackable:true "no-test" "billing#cap" "missing test"
  in
  let r_f = Record.finding f in
  (match Record.of_json Stream_kind.Finding (Record.to_json r_f) with
  | Some (Record.Finding f2) ->
      Alcotest.(check bool) "Finding round-trip" true (Finding_parts.equal f f2)
  | _ -> Alcotest.fail "Finding round-trip failed");
  let rep1 = report_of ~kind:"meta" "alpha" in
  let rep2 =
    report_of ~tree:"work"
      ~details:(S.object_ [ ("k", S.integer 1) ])
      ~kind:"acme/info" "beta"
  in
  Alcotest.(check string) "report kind" "acme/info" (Report_record.kind rep2);
  Alcotest.(check (option string))
    "report kind_namespace" (Some "acme")
    (Report_record.kind_namespace rep2);
  Alcotest.(check (option string))
    "core report kind_namespace" None
    (Report_record.kind_namespace rep1);
  Alcotest.(check bool)
    "report message/tree/details" true
    (Message.equal (Report_record.message rep2) (msg_of "beta")
    && Option.equal Slot_name.equal (Report_record.tree rep2)
         (Some (slot_of "work"))
    && Option.equal Json.equal
         (Report_record.details rep2)
         (Some (S.object_ [ ("k", S.integer 1) ])));
  Alcotest.(check int)
    "Report_record.compare matches compare_canonical"
    (compare (Report_record.compare rep1 rep2) 0)
    (compare
       (Json.compare_canonical
          (Report_record.to_json rep1)
          (Report_record.to_json rep2))
       0);
  Alcotest.(check bool)
    "Report_record.make rejects bad kind" true
    (Option.is_none
       (Report_record.make ~kind:"sinter/x" ~message:(msg_of "m") ()));
  Alcotest.(check bool)
    "Report_record.make rejects non-object details" true
    (Option.is_none
       (Report_record.make ~kind:"meta" ~message:(msg_of "m")
          ~details:(Json.array []) ()));
  let r_rep = Record.report rep2 in
  Alcotest.(check bool)
    "Report round-trip" true
    (match Record.of_json Stream_kind.Report (Record.to_json r_rep) with
    | Some (Record.Report r2) -> Report_record.compare rep2 r2 = 0
    | _ -> false);
  let appr = approval_obj ~ts:"2026-10-31T14:05:09Z" "Ada" req_cid in
  let ext1 = ext_obj "acme/note" in
  Alcotest.(check bool)
    "object_write rejects non-stored kind" true
    (Option.is_none (Store_write_intent.object_write name_o));
  let iw_empty_confirm =
    Option.get (Store_write_intent.object_write ~confirm:[] appr)
  in
  let iw_no_confirm = Option.get (Store_write_intent.object_write appr) in
  Alcotest.(check bool)
    "object_write ~confirm:[] omits confirm in JSON" true
    (Json.equal
       (Store_write_intent.to_json iw_empty_confirm)
       (Store_write_intent.to_json iw_no_confirm)
    && Option.is_none
         (S.member_opt "confirm" (Store_write_intent.to_json iw_empty_confirm))
    );
  let bad_confirm_json =
    S.object_
      [
        ("confirm", Json.array []);
        ("object", Object.json appr);
        ("op", S.string "object-write");
      ]
  in
  Alcotest.(check bool)
    "Store_write_intent.of_json rejects confirm: []" true
    (Option.is_none (Store_write_intent.of_json bad_confirm_json));
  Alcotest.(check bool)
    "Record.validate rejects confirm: []" false
    (Record.validate Stream_kind.Store_write bad_confirm_json);
  let iw_with_confirm =
    Option.get
      (Store_write_intent.object_write ~confirm:[ msg_of "confirm me" ] ext1)
  in
  let v_id = cid_of "void:11111111111111111111111111111111" in
  Alcotest.(check bool)
    "object_delete rejects void as id" true
    (Option.is_none (Store_write_intent.object_delete ~id:v_id ~void:v_id));
  Alcotest.(check bool)
    "object_delete rejects req as id" true
    (Option.is_none (Store_write_intent.object_delete ~id:req_cid ~void:v_id));
  Alcotest.(check bool)
    "object_delete rejects a bare kind word outside the core kinds" true
    (Option.is_none
       (Store_write_intent.object_delete
          ~id:(cid_of "unknown:0123456789abcdef0123456789abcdef")
          ~void:v_id));
  Alcotest.(check bool)
    "object_delete rejects non-void as void" true
    (Option.is_none
       (Store_write_intent.object_delete ~id:(Object.content_id appr)
          ~void:(Object.content_id appr)));
  let idel =
    Option.get
      (Store_write_intent.object_delete ~id:(Object.content_id appr) ~void:v_id)
  in
  let ilw =
    Store_write_intent.local_write ~slot:(slot_of "sinter")
      (path_of "bin/data.raw") raw_bytes
  in
  let ild =
    Store_write_intent.local_delete ~slot:(slot_of "acme") (path_of "old.dat")
  in
  List.iter
    (fun intent ->
      let r = Record.store_write intent in
      Alcotest.(check bool)
        "store_write kind" true
        (Record.kind r = Stream_kind.Store_write);
      let j = Record.to_json r in
      match Record.of_json Stream_kind.Store_write j with
      | Some r2 ->
          Alcotest.(check bool)
            "store_write round-trip" true
            (Json.equal j (Record.to_json r2))
      | None -> Alcotest.fail "store_write round-trip returned None")
    [ iw_empty_confirm; iw_with_confirm; idel; ilw; ild ];
  (match Store_write_intent.of_json (Store_write_intent.to_json ilw) with
  | Some (Store_write_intent.Local_write { bytes; _ }) ->
      Alcotest.(check string)
        "Local_write preserves non-UTF-8 bytes" raw_bytes bytes
  | _ -> Alcotest.fail "Local_write round-trip failed");
  let r_json = Record.json (S.object_ [ ("k", S.integer 42) ]) in
  Alcotest.(check bool)
    "Json record round-trip" true
    (match Record.of_json Stream_kind.Json_value (Record.to_json r_json) with
    | Some (Record.Json v) -> Json.equal v (S.object_ [ ("k", S.integer 42) ])
    | _ -> false)

let raw_bytes_gen = Gen.string_size ~gen:Gen.char (Gen.int_range 0 64)

let slot_str_gen =
  Gen.oneof_list [ "head"; "base"; "work"; "sinter"; "acme"; "slot_1.a-2" ]

let path_str_gen =
  Gen.oneof_list [ "a.md"; "dir/sub/file.bin"; "a/.../b.txt"; "empty" ]

let msg_str_gen =
  Gen.oneof_list [ "ok"; "missing test"; "a:b"; "é \xf0\x9f\x98\x80" ]

let rec arb_json_gen depth =
  let leaf =
    Gen.oneof
      [
        Gen.map S.string
          (Gen.oneof_list [ ""; "a"; "sinter"; "head"; "00"; "fffe"; "a/b" ]);
        Gen.map S.integer (Gen.oneof_list [ -1; 0; 1; 42 ]);
        Gen.map Json.boolean Gen.bool;
      ]
  in
  if depth <= 0 then leaf
  else
    Gen.oneof
      [
        leaf;
        Gen.map Json.array
          (Gen.list_size (Gen.int_range 0 3) (arb_json_gen (depth - 1)));
        Gen.map
          (fun pairs ->
            let dedup =
              List.sort_uniq (fun (a, _) (b, _) -> String.compare a b) pairs
            in
            S.object_ dedup)
          (Gen.list_size (Gen.int_range 0 4)
             (Gen.pair
                (Gen.oneof_list
                   [
                     "streams";
                     "source";
                     "path";
                     "status";
                     "content";
                     "hex";
                     "id";
                     "object";
                     "tree";
                     "kind";
                     "message";
                     "details";
                     "op";
                     "slot";
                     "confirm";
                     "void";
                     "class";
                     "subject";
                     "ackable";
                     "related";
                     "extra";
                   ])
                (arb_json_gen (depth - 1))));
      ]

let stream_kind_gen =
  Gen.oneof_list
    [
      Stream_kind.Json_value;
      Stream_kind.Read_intent;
      Stream_kind.File_content;
      Stream_kind.Canonical_object;
      Stream_kind.Finding;
      Stream_kind.Report;
      Stream_kind.Store_write;
      Stream_kind.Active_streams;
    ]

(* @verifies dataflow#validate-stream-record@r1
   Verifies that Record.of_json and Record.validate never crash on arbitrary
   JSON values across all eight stream kinds and always agree with each other. *)
let prop_record_decoder_total =
  property ~count:500
    ~name:
      "Record.of_json and Record.validate are total and agree on arbitrary JSON"
    ~print:(fun (k, v) ->
      Printf.sprintf "%s: %s" (Stream_kind.to_string k) (S.print v))
    (Gen.pair stream_kind_gen (arb_json_gen 3))
    (fun (kind, value) ->
      let valid = Record.validate kind value in
      match Record.of_json kind value with
      | Some r ->
          valid && Record.kind r = kind && Json.equal (Record.to_json r) value
      | None -> not valid)

(* @verifies dataflow#validate-stream-record@r1
   Verifies round-tripping of generated records across all eight stream kinds,
   including arbitrary non-UTF-8 byte payloads. *)
let prop_record_roundtrip =
  let valid_record_gen =
    let open Gen in
    oneof
      [
        map Record.json (arb_json_gen 2);
        map2
          (fun sl p -> Record.read_intent ~source:(slot_of sl) (path_of p))
          slot_str_gen path_str_gen;
        map3
          (fun sl p st ->
            Record.file_content ~source:(slot_of sl) (path_of p) st)
          slot_str_gen path_str_gen
          (oneof
             [
               map (fun b -> Record.Found b) raw_bytes_gen;
               return Record.No_file;
               return Record.Symbolic_link;
               return Record.Not_a_regular_file;
             ]);
        map
          (fun tree ->
            let o = Option.get (Object.name (text_of "billing#cap")) in
            Record.canonical_object
              (Object_envelope.make ?tree:(Option.map slot_of tree) o))
          (option slot_str_gen);
        map3
          (fun tree ackable msg ->
            Record.finding
              (finding_of ?tree ~ackable "acme/check" "billing#cap" msg))
          (option slot_str_gen) bool msg_str_gen;
        map3
          (fun tree has_details msg ->
            let details =
              if has_details then Some (S.object_ [ ("n", S.integer 1) ])
              else None
            in
            Record.report (report_of ?tree ?details ~kind:"acme/notice" msg))
          (option slot_str_gen) bool msg_str_gen;
        map3
          (fun sl p b ->
            Record.store_write
              (Store_write_intent.local_write ~slot:(slot_of sl) (path_of p) b))
          slot_str_gen path_str_gen raw_bytes_gen;
        map2
          (fun sl p ->
            Record.store_write
              (Store_write_intent.local_delete ~slot:(slot_of sl) (path_of p)))
          slot_str_gen path_str_gen;
        map
          (fun confirm ->
            let o = ext_obj "acme/note" in
            let msgs = List.map msg_of confirm in
            Record.store_write
              (Option.get (Store_write_intent.object_write ~confirm:msgs o)))
          (list_size (int_range 0 3) msg_str_gen);
      ]
  in
  property ~count:400
    ~name:"every constructed Record round-trips through to_json and of_json"
    ~print:(fun r -> S.print (Record.to_json r))
    valid_record_gen
    (fun r ->
      let k = Record.kind r in
      let j = Record.to_json r in
      Record.validate k j
      &&
      match Record.of_json k j with
      | Some r2 -> Record.kind r2 = k && Json.equal (Record.to_json r2) j
      | None -> false)

(* @verifies dataflow#validate-graph@r1
   Tests Node_descriptor, Graph_descriptor.make, all six valid-graph
   conditions, error priority order, bipartite same-name acyclicity, diamond
   DAG ordering, kind_of, and active_streams. *)
let test_graph_descriptor_unit () =
  let d =
    nd_of ~name:"worker" ~role:Node_descriptor.Transform ~req:[ "b"; "a" ]
      ~opt:[ "c" ] ~out:[ "z"; "y" ] ()
  in
  Alcotest.(check (list string))
    "required_inputs preserves order" [ "b"; "a" ]
    (List.map Stream_name.to_string (Node_descriptor.required_inputs d));
  Alcotest.(check (list string))
    "optional_inputs preserves order" [ "c" ]
    (List.map Stream_name.to_string (Node_descriptor.optional_inputs d));
  Alcotest.(check (list string))
    "outputs preserves order" [ "z"; "y" ]
    (List.map Stream_name.to_string (Node_descriptor.outputs d));
  Alcotest.(check bool)
    "Node_descriptor to_json/of_json round-trip" true
    (match Node_descriptor.of_json (Node_descriptor.to_json d) with
    | Some d2 ->
        Json.equal (Node_descriptor.to_json d) (Node_descriptor.to_json d2)
    | None -> false);
  let names l = Json.array (List.map S.string l) in
  List.iter
    (fun (label, nd, role, req, opt, out) ->
      Alcotest.(check string)
        label
        (S.print
           (S.object_
              [
                ( "name",
                  S.string (Node_name.to_string (Node_descriptor.name nd)) );
                ("role", S.string role);
                ("required-inputs", names req);
                ("optional-inputs", names opt);
                ("outputs", names out);
              ]))
        (S.print (Node_descriptor.to_json nd)))
    [
      ("Transform to_json", d, "transform", [ "b"; "a" ], [ "c" ], [ "z"; "y" ]);
      ( "Host_reader to_json",
        nd_of ~name:"acme/reader" ~role:Node_descriptor.Host_reader
          ~req:[ "ri" ] ~out:[ "fc" ] (),
        "host-reader",
        [ "ri" ],
        [],
        [ "fc" ] );
    ];
  Alcotest.(check bool)
    "Node_descriptor of_json reads host-reader" true
    (Option.map Node_descriptor.role
       (Node_descriptor.of_json
          (Node_descriptor.to_json
             (nd_of ~name:"h" ~role:Node_descriptor.Host_reader ())))
    = Some Node_descriptor.Host_reader);
  Alcotest.(check bool)
    "Node_descriptor rejects duplicate req" true
    (Option.is_none
       (Node_descriptor.make ~name:(node_name_of "n")
          ~role:Node_descriptor.Transform
          ~required_inputs:[ stream_name_of "a"; stream_name_of "a" ]
          ~optional_inputs:[] ~outputs:[]));
  Alcotest.(check bool)
    "Node_descriptor rejects duplicate opt" true
    (Option.is_none
       (Node_descriptor.make ~name:(node_name_of "n")
          ~role:Node_descriptor.Transform ~required_inputs:[]
          ~optional_inputs:[ stream_name_of "a"; stream_name_of "a" ]
          ~outputs:[]));
  Alcotest.(check bool)
    "Node_descriptor rejects duplicate out" true
    (Option.is_none
       (Node_descriptor.make ~name:(node_name_of "n")
          ~role:Node_descriptor.Transform ~required_inputs:[]
          ~optional_inputs:[]
          ~outputs:[ stream_name_of "a"; stream_name_of "a" ]));
  Alcotest.(check bool)
    "Node_descriptor rejects req/opt overlap" true
    (Option.is_none
       (Node_descriptor.make ~name:(node_name_of "n")
          ~role:Node_descriptor.Transform
          ~required_inputs:[ stream_name_of "a" ]
          ~optional_inputs:[ stream_name_of "a" ]
          ~outputs:[]));
  let check_err label expected res =
    match (expected, res) with
    | `Malformed m, Error (Graph_descriptor.Malformed got) ->
        Alcotest.(check string) label m got
    | `Duplicate_node n, Error (Graph_descriptor.Duplicate_node got) ->
        Alcotest.(check string) label n (Node_name.to_string got)
    | ( `Invalid_output (n, s),
        Error (Graph_descriptor.Invalid_output { node; stream }) ) ->
        Alcotest.(check string) (label ^ " node") n (Node_name.to_string node);
        Alcotest.(check string)
          (label ^ " stream") s
          (Stream_name.to_string stream)
    | `Sink_input (n, s), Error (Graph_descriptor.Sink_input { node; stream })
      ->
        Alcotest.(check string) (label ^ " node") n (Node_name.to_string node);
        Alcotest.(check string)
          (label ^ " stream") s
          (Stream_name.to_string stream)
    | ( `Uncovered_input (n, s),
        Error (Graph_descriptor.Uncovered_input { node; stream }) ) ->
        Alcotest.(check string) (label ^ " node") n (Node_name.to_string node);
        Alcotest.(check string)
          (label ^ " stream") s
          (Stream_name.to_string stream)
    | ( `Extension_output (n, s),
        Error (Graph_descriptor.Extension_output { node; stream }) ) ->
        Alcotest.(check string) (label ^ " node") n (Node_name.to_string node);
        Alcotest.(check string)
          (label ^ " stream") s
          (Stream_name.to_string stream)
    | `Cycle n, Error (Graph_descriptor.Cycle got) ->
        Alcotest.(check string) label n (Node_name.to_string got)
    | _ -> Alcotest.failf "%s: unexpected Graph_descriptor.make result" label
  in
  check_err "duplicate declared stream"
    (`Malformed "a stream is declared twice")
    (Graph_descriptor.make
       ~streams:
         [
           (stream_name_of "s", Stream_kind.Json_value);
           (stream_name_of "s", Stream_kind.Json_value);
         ]
       ~sources:[] ~nodes:[]);
  check_err "reserved sink declared in streams"
    (`Malformed "a reserved sink name is declared as a stream")
    (Graph_descriptor.make
       ~streams:[ (Stream_name.finding, Stream_kind.Finding) ]
       ~sources:[] ~nodes:[]);
  check_err "active-streams declared in streams"
    (`Malformed "active-streams is declared as a stream")
    (Graph_descriptor.make
       ~streams:[ (Stream_name.active_streams, Stream_kind.Json_value) ]
       ~sources:[] ~nodes:[]);
  check_err "non-declarable kind in streams"
    (`Malformed "a declared stream has a kind that is not declarable")
    (Graph_descriptor.make
       ~streams:[ (stream_name_of "x", Stream_kind.Report) ]
       ~sources:[] ~nodes:[]);
  check_err "duplicate source" (`Malformed "a source is listed twice")
    (Graph_descriptor.make
       ~streams:[ (stream_name_of "s", Stream_kind.Json_value) ]
       ~sources:[ stream_name_of "s"; stream_name_of "s" ]
       ~nodes:[]);
  check_err "undeclared source" (`Malformed "a source is not a declared stream")
    (Graph_descriptor.make ~streams:[]
       ~sources:[ stream_name_of "s" ]
       ~nodes:[]);
  check_err "condition 1 duplicate node" (`Duplicate_node "dup")
    (Graph_descriptor.make ~streams:[] ~sources:[]
       ~nodes:
         [
           nd_of ~name:"dup" ~role:Node_descriptor.Transform ();
           nd_of ~name:"dup" ~role:Node_descriptor.Transform ();
         ]);
  check_err "condition 2 output is source"
    (`Invalid_output ("w", "cfg"))
    (Graph_descriptor.make
       ~streams:[ (stream_name_of "cfg", Stream_kind.Json_value) ]
       ~sources:[ stream_name_of "cfg" ]
       ~nodes:
         [ nd_of ~name:"w" ~role:Node_descriptor.Transform ~out:[ "cfg" ] () ]);
  check_err "condition 2 output undeclared"
    (`Invalid_output ("w", "nope"))
    (Graph_descriptor.make ~streams:[] ~sources:[]
       ~nodes:
         [ nd_of ~name:"w" ~role:Node_descriptor.Transform ~out:[ "nope" ] () ]);
  check_err "condition 2 host-reader outputs to report"
    (`Invalid_output ("hr", "report"))
    (Graph_descriptor.make ~streams:[] ~sources:[]
       ~nodes:
         [
           nd_of ~name:"hr" ~role:Node_descriptor.Host_reader ~out:[ "report" ]
             ();
         ]);
  check_err "condition 3 sink input required"
    (`Sink_input ("r", "finding"))
    (Graph_descriptor.make ~streams:[] ~sources:[]
       ~nodes:
         [
           nd_of ~name:"r" ~role:Node_descriptor.Transform ~req:[ "finding" ] ();
         ]);
  check_err "condition 3 sink input optional"
    (`Sink_input ("r", "store-write"))
    (Graph_descriptor.make ~streams:[] ~sources:[]
       ~nodes:
         [
           nd_of ~name:"r" ~role:Node_descriptor.Transform
             ~opt:[ "store-write" ] ();
         ]);
  check_err "condition 4 uncovered required input"
    (`Uncovered_input ("c", "dead"))
    (Graph_descriptor.make
       ~streams:[ (stream_name_of "dead", Stream_kind.Json_value) ]
       ~sources:[]
       ~nodes:
         [ nd_of ~name:"c" ~role:Node_descriptor.Transform ~req:[ "dead" ] () ]);
  check_err "condition 5 extension output bare json-value"
    (`Extension_output ("acme/n", "core-s"))
    (Graph_descriptor.make
       ~streams:[ (stream_name_of "core-s", Stream_kind.Json_value) ]
       ~sources:[]
       ~nodes:
         [
           nd_of ~name:"acme/n" ~role:Node_descriptor.Transform
             ~out:[ "core-s" ] ();
         ]);
  check_err "condition 5 extension output foreign namespace"
    (`Extension_output ("acme/n", "beta/s"))
    (Graph_descriptor.make
       ~streams:[ (stream_name_of "beta/s", Stream_kind.Finding) ]
       ~sources:[]
       ~nodes:
         [
           nd_of ~name:"acme/n" ~role:Node_descriptor.Transform
             ~out:[ "beta/s" ] ();
         ]);
  check_err "condition 6 cycle" (`Cycle "a")
    (Graph_descriptor.make
       ~streams:
         [
           (stream_name_of "s1", Stream_kind.Json_value);
           (stream_name_of "s2", Stream_kind.Json_value);
         ]
       ~sources:[]
       ~nodes:
         [
           nd_of ~name:"a" ~role:Node_descriptor.Transform ~req:[ "s2" ]
             ~out:[ "s1" ] ();
           nd_of ~name:"b" ~role:Node_descriptor.Transform ~req:[ "s1" ]
             ~out:[ "s2" ] ();
         ]);
  check_err "priority: Duplicate_node before Invalid_output"
    (`Duplicate_node "d")
    (Graph_descriptor.make ~streams:[] ~sources:[]
       ~nodes:
         [
           nd_of ~name:"d" ~role:Node_descriptor.Transform ~out:[ "undeclared" ]
             ();
           nd_of ~name:"d" ~role:Node_descriptor.Transform ();
         ]);
  match
    Graph_descriptor.make
      ~streams:
        [
          (stream_name_of "s", Stream_kind.Json_value);
          (stream_name_of "a", Stream_kind.Json_value);
          (stream_name_of "unused", Stream_kind.Finding);
        ]
      ~sources:[ stream_name_of "s"; stream_name_of "a" ]
      ~nodes:
        [
          nd_of ~name:"s" ~role:Node_descriptor.Transform ~req:[ "a" ]
            ~out:[ "finding" ] ();
          nd_of ~name:"files" ~role:Node_descriptor.Transform ~req:[ "s" ]
            ~out:[ "report" ] ();
        ]
  with
  | Error _ -> Alcotest.fail "bipartite same-name node and stream must be valid"
  | Ok gd ->
      Alcotest.(check (list string))
        "streams sorted in code-point order" [ "a"; "s"; "unused" ]
        (List.map
           (fun (s, _) -> Stream_name.to_string s)
           (Graph_descriptor.streams gd));
      Alcotest.(check (list string))
        "sources preserve caller order" [ "s"; "a" ]
        (List.map Stream_name.to_string (Graph_descriptor.sources gd));
      Alcotest.(check (list string))
        "active_streams exact sorted set"
        [ "a"; "finding"; "report"; "s" ]
        (List.map Stream_name.to_string (Graph_descriptor.active_streams gd));
      Alcotest.(check bool)
        "kind_of covers declared, sinks, active-streams, unknown" true
        (Graph_descriptor.kind_of gd (stream_name_of "unused")
         = Some Stream_kind.Finding
        && Graph_descriptor.kind_of gd Stream_name.finding
           = Some Stream_kind.Finding
        && Graph_descriptor.kind_of gd Stream_name.report
           = Some Stream_kind.Report
        && Graph_descriptor.kind_of gd Stream_name.store_write
           = Some Stream_kind.Store_write
        && Graph_descriptor.kind_of gd Stream_name.active_streams
           = Some Stream_kind.Active_streams
        && Graph_descriptor.kind_of gd (stream_name_of "absent") = None)

(* @verifies dataflow#validate-graph@r1
   Generates random layered DAGs and verifies that Graph_descriptor.make accepts
   every permutation of their nodes, outputs a valid topological order, and
   computes the exact sorted active-stream list, while adding a back-edge always
   yields Error (Cycle c) with c on the cycle. *)
let prop_graph_descriptor_dag_and_cycle =
  let dag_gen =
    let open Gen in
    let* n = int_range 2 6 in
    let* edges =
      list_size
        (int_range 1 (n * 2))
        (let* u = int_range 0 (n - 2) in
         let* v = int_range (u + 1) (n - 1) in
         return (u, v))
    in
    let* reverse_nodes = bool in
    return (n, edges, reverse_nodes)
  in
  property ~count:200
    ~name:"random layered DAGs validate and back-edges are rejected as Cycle"
    ~print:(fun (n, edges, rev) ->
      Printf.sprintf "n=%d edges=%d rev=%b" n (List.length edges) rev)
    dag_gen
    (fun (n, edges, rev) ->
      let uniq_edges =
        List.sort_uniq
          (fun (a, b) (c, d) ->
            let r = Int.compare a c in
            if r <> 0 then r else Int.compare b d)
          edges
      in
      let stream_of u v = stream_name_of (Printf.sprintf "s-%d-%d" u v) in
      let streams =
        List.map
          (fun (u, v) -> (stream_of u v, Stream_kind.Json_value))
          uniq_edges
      in
      let make_nodes extra_in extra_out =
        let list =
          List.init n (fun i ->
              let outs =
                List.filter_map
                  (fun (u, v) -> if u = i then Some (stream_of u v) else None)
                  uniq_edges
                @ if i = n - 1 then extra_out else []
              in
              let reqs =
                List.filter_map
                  (fun (u, v) -> if v = i then Some (stream_of u v) else None)
                  uniq_edges
                @ if i = 0 then extra_in else []
              in
              Option.get
                (Node_descriptor.make
                   ~name:(node_name_of (Printf.sprintf "n-%d" i))
                   ~role:Node_descriptor.Transform ~required_inputs:reqs
                   ~optional_inputs:[] ~outputs:outs))
        in
        if rev then List.rev list else list
      in
      let nodes = make_nodes [] [] in
      let ok_dag =
        match Graph_descriptor.make ~streams ~sources:[] ~nodes with
        | Error _ -> false
        | Ok gd ->
            let expected_active =
              List.sort Stream_name.compare (List.map fst streams)
            in
            let position i =
              let name = Printf.sprintf "n-%d" i in
              let rec go k = function
                | [] -> -1
                | d :: rest ->
                    if
                      String.equal
                        (Node_name.to_string (Node_descriptor.name d))
                        name
                    then k
                    else go (k + 1) rest
              in
              go 0 (Graph_descriptor.nodes gd)
            in
            List.equal Stream_name.equal
              (Graph_descriptor.active_streams gd)
              expected_active
            && List.length (Graph_descriptor.nodes gd) = n
            && List.for_all (fun i -> position i >= 0) (List.init n Fun.id)
            && List.for_all (fun (u, v) -> position u < position v) uniq_edges
      in
      let back = stream_name_of "back-edge" in
      let cyc_streams = (back, Stream_kind.Json_value) :: streams in
      let cyc_nodes = make_nodes [ back ] [ back ] in
      let adj = Array.make n [] in
      List.iter (fun (u, v) -> adj.(u) <- v :: adj.(u)) uniq_edges;
      let reaches a b =
        let seen = Array.make n false in
        let rec dfs u =
          if u = b then true
          else if seen.(u) then false
          else (
            seen.(u) <- true;
            List.exists dfs adj.(u))
        in
        dfs a
      in
      let has_path = reaches 0 (n - 1) in
      let cyc_ok =
        match
          Graph_descriptor.make ~streams:cyc_streams ~sources:[]
            ~nodes:cyc_nodes
        with
        | Error (Graph_descriptor.Cycle c) ->
            has_path
            &&
            let c = Scanf.sscanf (Node_name.to_string c) "n-%d" Fun.id in
            reaches 0 c && reaches c (n - 1)
        | Ok _ -> not has_path
        | Error _ -> false
      in
      ok_dag && cyc_ok)

let probe_fault = Run_fault.Invalid_input { what = "probe"; detail = "after" }

let sink_target : Store_write_sink.target =
  {
    root = "r";
    base = None;
    persons = Persons.unbound;
    agent_execution = false;
    confirm = (fun _ -> true);
  }

let emit_confined ~producer ~stream ~kind record =
  let s = stream_name_of stream in
  let nd =
    nd_of ~name:producer ~role:Node_descriptor.Transform ~out:[ stream ] ()
  in
  let node =
    Node.transform
      (module struct
        type state = unit

        let descriptor = nd
        let init () = Ok ()
        let on_record () ~stream:_ _ ~emit:_ = Ok ()

        let finish () ~emit =
          emit s record;
          Error probe_fault
      end)
  in
  let streams = if Stream_name.is_reserved_sink s then [] else [ (s, kind) ] in
  let g =
    match Graph.make ~streams ~sources:[] [ node ] with
    | Ok g -> g
    | Error _ -> Alcotest.failf "confinement graph of %s must be valid" producer
  in
  Fake_fs.reset [];
  match Fake_run.run g ~sources:[] ~slots:[] ~store:(Some sink_target) with
  | Error f when f = probe_fault -> true
  | Error (Run_fault.Invalid_input { what; detail })
    when String.equal what ("node " ^ producer)
         && String.equal detail
              ("the node emits a record outside its own area onto " ^ stream) ->
      false
  | _ -> Alcotest.failf "unexpected result of the emission of %s" producer

(* @verifies dataflow#{run-graph@r1, evaluate-finding-sink@r1, evaluate-store-write-sink@r1}
   Tests the confinement of core and extension producers at emit time through
   Run, and at the terminal sinks through Finding_sink and Store_write_sink. *)
let test_confinement_unit () =
  let f_core = finding_of ~ackable:true "no-test" "s" "m" in
  let f_acme = finding_of ~ackable:true "acme/warn" "s" "m" in
  let f_beta = finding_of ~ackable:true "beta/warn" "s" "m" in
  List.iter
    (fun (producer, stream, f, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%s emits %s onto %s" producer
           (Text.encode (Class_slug.to_text (Finding_parts.class_slug f)))
           stream)
        expected
        (emit_confined ~producer ~stream ~kind:Stream_kind.Finding
           (Record.finding f));
      if String.equal stream "finding" then
        let sink =
          Finding_sink.add Finding_sink.empty ~producer:(node_name_of producer)
            f
        in
        match (sink, expected) with
        | Ok _, true -> ()
        | ( Error (Run_fault.Invalid_input { what = "finding sink"; detail }),
            false ) ->
            Alcotest.(check string)
              "finding sink confinement detail"
              ("the extension node " ^ producer
             ^ " emits a finding of a class outside its namespace")
              detail
        | _ -> Alcotest.failf "finding sink confinement of %s" producer)
    [
      ("core-node", "finding", f_core, true);
      ("core-node", "finding", f_acme, true);
      ("core-node", "raw", f_acme, true);
      ("acme/node", "finding", f_acme, true);
      ("acme/node", "raw", f_acme, true);
      ("acme/node", "finding", f_core, false);
      ("acme/node", "raw", f_core, false);
      ("acme/node", "finding", f_beta, false);
      ("acme/node", "acme/raw", f_beta, false);
    ];
  (let other = finding_of ~ackable:true "no-test" "s" "other" in
   match
     Result.bind
       (Finding_sink.add Finding_sink.empty ~producer:(node_name_of "core-node")
          f_core)
       (fun sink ->
         Finding_sink.add sink ~producer:(node_name_of "core-node") other)
   with
   | Error (Run_fault.Invalid_input { what = "finding sink"; detail }) ->
       Alcotest.(check string)
         "finding sink conflict detail"
         ("two findings disagree for "
         ^ Text.encode (Finding_id.to_text (Finding_parts.id f_core)))
         detail
   | _ -> Alcotest.fail "two findings of one ID must conflict");
  let o_core = approval_obj "Ada" req_cid in
  let o_acme = ext_obj "acme/note" in
  let o_beta = ext_obj "beta/note" in
  List.iter
    (fun (producer, stream, o, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%s emits the object %s onto %s" producer
           (Content_id.to_string (Object.content_id o))
           stream)
        expected
        (emit_confined ~producer ~stream ~kind:Stream_kind.Canonical_object
           (Record.canonical_object (Object_envelope.make o))))
    [
      ("core-node", "objs", o_core, true);
      ("core-node", "objs", o_acme, true);
      ("acme/node", "objs", o_acme, true);
      ("acme/node", "acme/objs", o_acme, true);
      ("acme/node", "objs", o_core, false);
      ("acme/node", "objs", o_beta, false);
      ("acme/node", "acme/objs", o_beta, false);
    ];
  let r_core = report_of ~kind:"meta" "m" in
  let r_acme = report_of ~kind:"acme/meta" "m" in
  let r_beta = report_of ~kind:"beta/meta" "m" in
  List.iter
    (fun (producer, r, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%s emits the report %s" producer (Report_record.kind r))
        expected
        (emit_confined ~producer ~stream:"report" ~kind:Stream_kind.Report
           (Record.report r)))
    [
      ("core-node", r_core, true);
      ("core-node", r_acme, true);
      ("acme/node", r_acme, true);
      ("acme/node", r_core, false);
      ("acme/node", r_beta, false);
    ];
  let v_id = cid_of "void:11111111111111111111111111111111" in
  let ow o = Option.get (Store_write_intent.object_write o) in
  let od o =
    Option.get
      (Store_write_intent.object_delete ~id:(Object.content_id o) ~void:v_id)
  in
  let lw slot =
    Store_write_intent.local_write ~slot:(slot_of slot) (path_of "a") "x"
  in
  let ld slot =
    Store_write_intent.local_delete ~slot:(slot_of slot) (path_of "a")
  in
  List.iter
    (fun (label, producer, intent, expected) ->
      Alcotest.(check bool)
        (producer ^ " emits " ^ label)
        expected
        (emit_confined ~producer ~stream:"store-write"
           ~kind:Stream_kind.Store_write
           (Record.store_write intent));
      Fake_fs.reset [];
      match
        ( Fake_sink.evaluate sink_target [ (node_name_of producer, intent) ],
          expected )
      with
      | ( Error (Run_fault.Invalid_input { what = "store-write sink"; detail }),
          false ) ->
          Alcotest.(check string)
            ("sink refuses " ^ producer ^ " " ^ label)
            ("the node " ^ producer ^ " writes outside its own area")
            detail
      | ( Error (Run_fault.Invalid_input { what = "store-write sink"; detail }),
          true )
        when String.ends_with ~suffix:"writes outside its own area" detail ->
          Alcotest.failf "sink refuses %s %s" producer label
      | _, true -> ()
      | _, false -> Alcotest.failf "sink admits %s %s" producer label)
    [
      ("ow core", "core-node", ow o_core, true);
      ("ow acme", "core-node", ow o_acme, true);
      ("od core", "core-node", od o_core, true);
      ("od acme", "core-node", od o_acme, true);
      ("lw sinter", "core-node", lw "sinter", true);
      ("lw acme", "core-node", lw "acme", false);
      ("ld sinter", "core-node", ld "sinter", true);
      ("ld acme", "core-node", ld "acme", false);
      ("ow acme", "acme/node", ow o_acme, true);
      ("ow core", "acme/node", ow o_core, false);
      ("ow beta", "acme/node", ow o_beta, false);
      ("od acme", "acme/node", od o_acme, true);
      ("od core", "acme/node", od o_core, false);
      ("od beta", "acme/node", od o_beta, false);
      ("lw acme", "acme/node", lw "acme", true);
      ("lw sinter", "acme/node", lw "sinter", false);
      ("lw beta", "acme/node", lw "beta", false);
      ("ld acme", "acme/node", ld "acme", true);
      ("ld sinter", "acme/node", ld "sinter", false);
    ]

(* @verifies dataflow#evaluate-finding-sink@r1
   Verifies that Finding_sink.add is permutation-invariant, deduplicates equal
   findings, and orders Finding_sink.findings in canonical code-point order. *)
let prop_finding_sink_order_independent =
  let item_gen =
    let open Gen in
    let* cls = oneof_list [ "no-test"; "stale-doc"; "acme/warn" ] in
    let* prod =
      if String.starts_with ~prefix:"acme/" cls then
        oneof_list [ "core"; "acme/a" ]
      else return "core"
    in
    let* tree = oneof_list [ None; Some "head"; Some "base" ] in
    let* subj = oneof_list [ "a"; "b"; "c" ] in
    return
      ( node_name_of prod,
        finding_of ?tree ~ackable:true cls subj ("m-" ^ cls ^ "-" ^ subj) )
  in
  property ~count:300
    ~name:
      "Finding_sink.add deduplicates and orders independently of arrival order"
    ~print:(fun xs -> Printf.sprintf "%d emissions" (List.length xs))
    (Gen.list_size (Gen.int_range 0 12) item_gen)
    (fun items ->
      let run xs =
        List.fold_left
          (fun acc (producer, f) ->
            Result.bind acc (fun sink -> Finding_sink.add sink ~producer f))
          (Ok Finding_sink.empty) xs
      in
      match (run items, run (List.rev items)) with
      | Ok s1, Ok s2 ->
          let l1 = Finding_sink.findings s1 in
          let l2 = Finding_sink.findings s2 in
          let jsons = List.map Finding_parts.to_json l1 in
          let sorted = List.sort Json.compare_canonical jsons in
          List.equal Finding_parts.equal l1 l2
          && List.equal Json.equal jsons sorted
      | _ -> false)

let noop_transform nd =
  Node.transform
    (module struct
      type state = unit

      let descriptor = nd
      let init () = Ok ()
      let on_record () ~stream:_ _ ~emit:_ = Ok ()
      let finish () ~emit:_ = Ok ()
    end)

let noop_discovery nd =
  Node.discovery
    (module struct
      type state = unit

      let descriptor = nd
      let init () = Ok ()
      let on_record () ~stream:_ _ ~emit:_ = Ok ()
      let finish () ~paths:_ ~emit:_ = Ok ()
    end)

let node_of_descriptor nd =
  match Node_descriptor.role nd with
  | Node_descriptor.Transform -> noop_transform nd
  | Host_reader -> noop_discovery nd

(* @verifies dataflow#validate-graph@r1
   Tests that Graph.make refuses a descriptor for each of the seven
   Graph_descriptor errors with the exact graph fault, that a cycle is reported
   at a node on the cycle even when a node downstream of the cycle comes first,
   and that Graph_descriptor.of_json refuses an unknown stream kind and a
   "streams" member that is not an object. *)
let test_graph_make_errors () =
  let tr = Node_descriptor.Transform in
  let s name kind = (stream_name_of name, kind) in
  let jv = Stream_kind.Json_value in
  let cycle_a_b =
    [
      nd_of ~name:"a" ~role:tr ~req:[ "s2" ] ~out:[ "s1" ] ();
      nd_of ~name:"b" ~role:tr ~req:[ "s1" ] ~out:[ "s2" ] ();
    ]
  in
  let downstream_first =
    [
      nd_of ~name:"d" ~role:tr ~req:[ "u1"; "s1" ] ~out:[ "s3" ] ();
      nd_of ~name:"u" ~role:tr ~out:[ "u1" ] ();
    ]
    @ cycle_a_b
  in
  let cases =
    [
      ( "malformed",
        [ (Stream_name.finding, Stream_kind.Finding) ],
        [],
        [],
        "a reserved sink name is declared as a stream" );
      ( "duplicate node",
        [],
        [],
        [ nd_of ~name:"dup" ~role:tr (); nd_of ~name:"dup" ~role:tr () ],
        "two nodes have the name dup" );
      ( "invalid output",
        [],
        [],
        [ nd_of ~name:"w" ~role:tr ~out:[ "undeclared" ] () ],
        "the node w cannot write the stream undeclared" );
      ( "sink input",
        [],
        [],
        [ nd_of ~name:"r" ~role:tr ~req:[ "finding" ] () ],
        "the node r cannot read the sink finding" );
      ( "uncovered input",
        [ s "s" jv ],
        [],
        [ nd_of ~name:"r" ~role:tr ~req:[ "s" ] () ],
        "no source and no node writes s, which the node r needs" );
      ( "extension output",
        [ s "beta/s" Stream_kind.Finding ],
        [],
        [ nd_of ~name:"acme/n" ~role:tr ~out:[ "beta/s" ] () ],
        "the extension node acme/n cannot write the stream beta/s" );
      ( "cycle",
        [ s "s1" jv; s "s2" jv ],
        [],
        cycle_a_b,
        "the node a lies on a cycle" );
      ( "cycle after a downstream node",
        [ s "s1" jv; s "s2" jv; s "s3" jv; s "u1" jv ],
        [],
        downstream_first,
        "the node a lies on a cycle" );
      ( "cycle after downstream nodes in reverse order",
        [ s "s1" jv; s "s2" jv; s "s3" jv; s "u1" jv ],
        [],
        List.rev downstream_first,
        "the node b lies on a cycle" );
      ( "self loop after a downstream node",
        [ s "s" jv; s "t" jv ],
        [],
        [
          nd_of ~name:"after" ~role:tr ~req:[ "s" ] ~out:[ "t" ] ();
          nd_of ~name:"self" ~role:tr ~req:[ "s" ] ~out:[ "s" ] ();
        ],
        "the node self lies on a cycle" );
    ]
  in
  List.iter
    (fun (label, streams, sources, nds, detail) ->
      (match Graph.make ~streams ~sources (List.map node_of_descriptor nds) with
      | Error f ->
          Alcotest.(check bool)
            (label ^ ": the graph fault")
            true
            (f = Run_fault.Invalid_input { what = "graph"; detail })
      | Ok _ -> Alcotest.failf "%s: Graph.make must refuse the graph" label);
      match Graph_descriptor.make ~streams ~sources ~nodes:nds with
      | Error (Graph_descriptor.Cycle n) ->
          Alcotest.(check string)
            (label ^ ": the cycle text")
            detail
            ("the node " ^ Node_name.to_string n ^ " lies on a cycle")
      | Error _ -> ()
      | Ok _ -> Alcotest.failf "%s: the descriptor must be refused" label)
    cases;
  let of_text text = Option.get (Json.read_json_text text) in
  List.iter
    (fun (label, text, reason) ->
      match Graph_descriptor.of_json (of_text text) with
      | Error (Graph_descriptor.Malformed m) ->
          Alcotest.(check bool)
            (label ^ ": the reason " ^ m)
            true
            (String.ends_with ~suffix:reason m)
      | _ -> Alcotest.failf "%s: of_json must give Malformed" label)
    [
      ( "unknown stream kind",
        {|{"streams":{"s":"bogus"},"sources":[],"nodes":[]}|},
        "not a stream kind" );
      ( "streams not an object",
        {|{"streams":[],"sources":[],"nodes":[]}|},
        "not an object" );
      ( "stream name not valid",
        {|{"streams":{"S":"json-value"},"sources":[],"nodes":[]}|},
        "not a stream name with a stream kind" );
      ( "stream kind not a string",
        {|{"streams":{"s":1},"sources":[],"nodes":[]}|},
        "not a stream name with a stream kind" );
    ];
  match
    Graph_descriptor.of_json
      (of_text
         {|{"streams":{"b":"json-value","a":"finding"},"sources":["b"],"nodes":[]}|})
  with
  | Ok gd ->
      Alcotest.(check (list string))
        "of_json streams" [ "a"; "b" ]
        (List.map
           (fun (n, _) -> Stream_name.to_string n)
           (Graph_descriptor.streams gd));
      Alcotest.(check bool)
        "of_json stream kinds" true
        (Graph_descriptor.kind_of gd (stream_name_of "a")
         = Some Stream_kind.Finding
        && Graph_descriptor.kind_of gd (stream_name_of "b")
           = Some Stream_kind.Json_value)
  | Error _ -> Alcotest.fail "of_json must accept two declared streams"

(* @verifies dataflow#run-graph@r1
   Tests Graph.make shape validation for Transform, Byte_reader, and Discovery
   nodes and verifies Graph.descriptor and Graph.nodes ordering. *)
let test_graph_make_shapes () =
  let ri = stream_name_of "ri" in
  let fc = stream_name_of "fc" in
  let jv = stream_name_of "jv" in
  let streams =
    [
      (ri, Stream_kind.Read_intent);
      (fc, Stream_kind.File_content);
      (jv, Stream_kind.Json_value);
    ]
  in
  let expect_invalid label res =
    match res with
    | Error (Run_fault.Invalid_input { what = "graph"; detail })
      when String.ends_with ~suffix:" does not fit the shape of its role" detail
      ->
        ()
    | _ -> Alcotest.failf "%s: expected Error (Invalid_input _)" label
  in
  expect_invalid "Transform with Host_reader role"
    (Graph.make ~streams ~sources:[]
       [ noop_transform (nd_of ~name:"t" ~role:Node_descriptor.Host_reader ()) ]);
  expect_invalid "Byte_reader with Transform role"
    (Graph.make ~streams ~sources:[ ri ]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Transform ~req:[ "ri" ]
              ~out:[ "fc" ] ());
       ]);
  expect_invalid "Byte_reader with 0 inputs"
    (Graph.make ~streams ~sources:[]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Host_reader ~out:[ "fc" ] ());
       ]);
  expect_invalid "Byte_reader with non-read-intent input"
    (Graph.make ~streams ~sources:[ jv ]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Host_reader ~req:[ "jv" ]
              ~out:[ "fc" ] ());
       ]);
  expect_invalid "Byte_reader with active-streams input"
    (Graph.make ~streams ~sources:[ ri ]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Host_reader
              ~req:[ "ri"; "active-streams" ] ~out:[ "fc" ] ());
       ]);
  expect_invalid "Byte_reader with undeclared optional input"
    (Graph.make ~streams ~sources:[ ri ]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
              ~opt:[ "undecl" ] ~out:[ "fc" ] ());
       ]);
  expect_invalid "Byte_reader with 0 outputs"
    (Graph.make ~streams ~sources:[ ri ]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Host_reader ~req:[ "ri" ] ());
       ]);
  expect_invalid "Byte_reader with 2 outputs"
    (Graph.make
       ~streams:((stream_name_of "fc2", Stream_kind.File_content) :: streams)
       ~sources:[ ri ]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
              ~out:[ "fc"; "fc2" ] ());
       ]);
  expect_invalid "Byte_reader with json-value output"
    (Graph.make ~streams ~sources:[ ri ]
       [
         Node.byte_reader
           (nd_of ~name:"b" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
              ~out:[ "jv" ] ());
       ]);
  expect_invalid "Discovery with Transform role"
    (Graph.make ~streams ~sources:[]
       [
         noop_discovery
           (nd_of ~name:"d" ~role:Node_descriptor.Transform ~out:[ "jv" ] ());
       ]);
  expect_invalid "Discovery with required read-intent input"
    (Graph.make ~streams ~sources:[ ri ]
       [
         noop_discovery
           (nd_of ~name:"d" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
              ~out:[ "jv" ] ());
       ]);
  expect_invalid "Discovery with optional read-intent input"
    (Graph.make ~streams ~sources:[]
       [
         noop_discovery
           (nd_of ~name:"d" ~role:Node_descriptor.Host_reader ~opt:[ "ri" ]
              ~out:[ "jv" ] ());
       ]);
  let n_cons =
    noop_transform
      (nd_of ~name:"consumer" ~role:Node_descriptor.Transform ~req:[ "fc" ] ())
  in
  let n_br =
    Node.byte_reader
      (nd_of ~name:"br" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
         ~out:[ "fc" ] ())
  in
  let n_disc =
    noop_discovery
      (nd_of ~name:"disc" ~role:Node_descriptor.Host_reader
         ~opt:[ "active-streams" ] ~out:[ "jv" ] ())
  in
  match Graph.make ~streams ~sources:[ ri ] [ n_cons; n_br; n_disc ] with
  | Error _ -> Alcotest.fail "valid Graph.make should succeed"
  | Ok g ->
      let gd_names =
        List.map
          (fun d -> Node_name.to_string (Node_descriptor.name d))
          (Graph_descriptor.nodes (Graph.descriptor g))
      in
      let g_names =
        List.map
          (fun n ->
            Node_name.to_string (Node_descriptor.name (Node.descriptor n)))
          (Graph.nodes g)
      in
      Alcotest.(check (list string))
        "Graph.nodes matches Graph_descriptor.nodes order" gd_names g_names

(* @verifies dataflow#run-graph@r1
   Runs a 3,000-node chain and a 5,000-record fan-out inside Small_stack.run
   to verify constant-stack iterative trampoline execution. *)
let test_run_deep_chain_and_large_fanout () =
  let depth = 3000 in
  let stream_i i = stream_name_of (Printf.sprintf "s-%d" i) in
  let streams =
    List.init (depth + 1) (fun i -> (stream_i i, Stream_kind.Json_value))
  in
  let nodes =
    List.init depth (fun i ->
        let in_s = stream_i i in
        let out_s = stream_i (i + 1) in
        let nd =
          Option.get
            (Node_descriptor.make
               ~name:(node_name_of (Printf.sprintf "n-%d" i))
               ~role:Node_descriptor.Transform ~required_inputs:[ in_s ]
               ~optional_inputs:[]
               ~outputs:
                 (if i = depth - 1 then [ Stream_name.report ] else [ out_s ]))
        in
        Node.transform
          (module struct
            type state = int

            let descriptor = nd
            let init () = Ok 0

            let on_record acc ~stream:_ r ~emit =
              let v =
                match r with Record.Json (Json.Integer k) -> k | _ -> 0
              in
              if i < depth - 1 then emit out_s (Record.json (S.integer (v + 1)));
              Ok (acc + v + 1)

            let finish acc ~emit =
              if i = depth - 1 then
                emit Stream_name.report
                  (Record.report (report_of ~kind:"depth" (string_of_int acc)));
              Ok ()
          end))
  in
  let chain_graph =
    match Graph.make ~streams ~sources:[ stream_i 0 ] (List.rev nodes) with
    | Ok g -> g
    | Error _ -> Alcotest.fail "deep chain graph must be valid"
  in
  Small_stack.run (fun () ->
      match
        Fake_run.run chain_graph
          ~sources:[ (stream_i 0, [ S.integer 0 ]) ]
          ~slots:[] ~store:None
      with
      | Ok outcome ->
          Alcotest.(check (list string))
            "deep chain final report"
            [ string_of_int depth ]
            (List.map
               (fun r ->
                 Text.encode (Message.to_text (Report_record.message r)))
               outcome.reports)
      | Error _ -> Alcotest.fail "deep chain failed");
  let fanout_n = 5000 in
  let src_s = stream_name_of "src" in
  let mid_s = stream_name_of "mid" in
  let emitter_nd =
    nd_of ~name:"emitter" ~role:Node_descriptor.Transform ~req:[ "src" ]
      ~out:[ "mid" ] ()
  in
  let collector_nd =
    nd_of ~name:"collector" ~role:Node_descriptor.Transform ~req:[ "mid" ]
      ~out:[ "report" ] ()
  in
  let emitter =
    Node.transform
      (module struct
        type state = unit

        let descriptor = emitter_nd
        let init () = Ok ()

        let on_record () ~stream:_ _ ~emit =
          for k = 1 to fanout_n do
            emit mid_s (Record.json (S.integer k))
          done;
          Ok ()

        let finish () ~emit:_ = Ok ()
      end)
  in
  let collector =
    Node.transform
      (module struct
        type state = int

        let descriptor = collector_nd
        let init () = Ok 0

        let on_record acc ~stream:_ r ~emit:_ =
          match r with
          | Record.Json (Json.Integer k) -> Ok (acc + k)
          | _ -> Ok acc

        let finish acc ~emit =
          emit Stream_name.report
            (Record.report (report_of ~kind:"sum" (string_of_int acc)));
          Ok ()
      end)
  in
  let fanout_graph =
    match
      Graph.make
        ~streams:
          [ (src_s, Stream_kind.Json_value); (mid_s, Stream_kind.Json_value) ]
        ~sources:[ src_s ] [ collector; emitter ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "fanout graph must be valid"
  in
  let expected_sum = fanout_n * (fanout_n + 1) / 2 in
  Small_stack.run (fun () ->
      match
        Fake_run.run fanout_graph
          ~sources:[ (src_s, [ S.integer 1 ]) ]
          ~slots:[] ~store:None
      with
      | Ok outcome ->
          Alcotest.(check (list string))
            "large fanout sum"
            [ string_of_int expected_sum ]
            (List.map
               (fun r ->
                 Text.encode (Message.to_text (Report_record.message r)))
               outcome.reports)
      | Error _ -> Alcotest.fail "large fanout failed")

(* @verifies dataflow#run-graph@r1
   Tests diamond DAG finish ordering, single finish call on empty inputs, and
   delivery of Active_streams only to nodes declaring active-streams. *)
let test_run_diamond_empty_and_active_streams () =
  let events = ref [] in
  let log ev = events := ev :: !events in
  let s_a1 = stream_name_of "a1" in
  let s_a2 = stream_name_of "a2" in
  let s_join = stream_name_of "join" in
  let make_node ~name ~req ~opt ~out ~on_finish =
    let nd = nd_of ~name ~role:Node_descriptor.Transform ~req ~opt ~out () in
    Node.transform
      (module struct
        type state = int

        let descriptor = nd

        let init () =
          log ("init:" ^ name);
          Ok 0

        let on_record count ~stream r ~emit:_ =
          log ("rec:" ^ name ^ ":" ^ Stream_name.to_string stream);
          (match (Stream_name.equal stream Stream_name.active_streams, r) with
          | true, Record.Active_streams _ -> ()
          | false, Record.Active_streams _ ->
              Alcotest.fail "unexpected Active_streams on non-metadata stream"
          | _ -> ());
          Ok (count + 1)

        let finish count ~emit =
          log ("finish:" ^ name ^ ":" ^ string_of_int count);
          on_finish count emit;
          Ok ()
      end)
  in
  let na =
    make_node ~name:"a" ~req:[] ~opt:[ "absent-opt" ] ~out:[ "a1"; "a2" ]
      ~on_finish:(fun _ emit ->
        emit s_a1 (Record.json (S.integer 1));
        emit s_a2 (Record.json (S.integer 2)))
  in
  let nb =
    make_node ~name:"b" ~req:[ "a1" ] ~opt:[] ~out:[ "join" ]
      ~on_finish:(fun _ emit -> emit s_join (Record.json (S.integer 10)))
  in
  let nc =
    make_node ~name:"c" ~req:[ "a2" ] ~opt:[ "active-streams" ] ~out:[ "join" ]
      ~on_finish:(fun _ emit -> emit s_join (Record.json (S.integer 20)))
  in
  let nd_join =
    make_node ~name:"d" ~req:[ "join" ] ~opt:[] ~out:[ "report" ]
      ~on_finish:(fun count emit ->
        emit Stream_name.report
          (Record.report (report_of ~kind:"count" (string_of_int count))))
  in
  let empty_in = stream_name_of "empty-src" in
  let n_empty =
    make_node ~name:"empty-consumer" ~req:[ "empty-src" ] ~opt:[ "absent-opt" ]
      ~out:[] ~on_finish:(fun _ _ -> ())
  in
  let g =
    match
      Graph.make
        ~streams:
          [
            (s_a1, Stream_kind.Json_value);
            (s_a2, Stream_kind.Json_value);
            (s_join, Stream_kind.Json_value);
            (empty_in, Stream_kind.Json_value);
          ]
        ~sources:[ empty_in ]
        [ nd_join; nc; nb; na; n_empty ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "diamond graph must be valid"
  in
  match Fake_run.run g ~sources:[ (empty_in, []) ] ~slots:[] ~store:None with
  | Error _ -> Alcotest.fail "diamond run failed"
  | Ok outcome ->
      let evs = List.rev !events in
      let pos label =
        match List.find_index (String.equal label) evs with
        | Some i -> i
        | None -> Alcotest.failf "missing event %s" label
      in
      Alcotest.(check bool)
        "a finishes before b" true
        (pos "finish:a:0" < pos "finish:b:1");
      Alcotest.(check bool)
        "a finishes before c" true
        (pos "finish:a:0" < pos "finish:c:2");
      Alcotest.(check bool)
        "b finishes before d" true
        (pos "finish:b:1" < pos "finish:d:2");
      Alcotest.(check bool)
        "c finishes before d" true
        (pos "finish:c:2" < pos "finish:d:2");
      Alcotest.(check int)
        "empty-consumer finishes exactly once with 0 records" 1
        (List.length (List.filter (String.equal "finish:empty-consumer:0") evs));
      Alcotest.(check bool)
        "active-streams delivered to c" true
        (List.mem "rec:c:active-streams" evs);
      List.iter
        (fun node ->
          Alcotest.(check bool)
            ("active-streams not delivered to " ^ node)
            false
            (List.mem ("rec:" ^ node ^ ":active-streams") evs))
        [ "a"; "b"; "d"; "empty-consumer" ];
      Alcotest.(check (list string))
        "diamond report" [ "2" ]
        (List.map
           (fun r -> Text.encode (Message.to_text (Report_record.message r)))
           outcome.reports)

(* @verifies dataflow#run-graph@r1
   Tests Byte_reader all-slot validation before any OS lookup, deduplication
   across streams in code-point order, and Discovery listing without reading
   file bytes. *)
let test_run_byte_reader_and_discovery () =
  let ri1 = stream_name_of "ri1" in
  let ri2 = stream_name_of "ri2" in
  let fc = stream_name_of "fc" in
  let br_nd =
    nd_of ~name:"br" ~role:Node_descriptor.Host_reader ~req:[ "ri1"; "ri2" ]
      ~out:[ "fc" ] ()
  in
  let received = ref [] in
  let sink_nd =
    nd_of ~name:"collect" ~role:Node_descriptor.Transform ~req:[ "fc" ] ()
  in
  let collector =
    Node.transform
      (module struct
        type state = unit

        let descriptor = sink_nd
        let init () = Ok ()

        let on_record () ~stream:_ r ~emit:_ =
          (match r with
          | Record.File_content { source; path; status } ->
              received :=
                (Text.encode (Slot_name.to_text source), path_str path, status)
                :: !received
          | _ -> Alcotest.fail "expected File_content");
          Ok ()

        let finish () ~emit:_ = Ok ()
      end)
  in
  let g =
    match
      Graph.make
        ~streams:
          [
            (ri1, Stream_kind.Read_intent);
            (ri2, Stream_kind.Read_intent);
            (fc, Stream_kind.File_content);
          ]
        ~sources:[ ri1; ri2 ]
        [ Node.byte_reader br_nd; collector ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "byte_reader graph must be valid"
  in
  let read_calls = ref 0 in
  let head_slot =
    Source_slot.make
      ~read:(fun p ->
        incr read_calls;
        Ok (Record.Found ("body:" ^ path_str p)))
      ~paths:(fun () -> Ok [])
  in
  let intent sl p =
    S.object_ [ ("path", S.string p); ("source", S.string sl) ]
  in
  (match
     Fake_run.run g
       ~sources:
         [
           (ri1, [ intent "head" "a.md" ]);
           (ri2, [ intent "missing-slot" "b.md" ]);
         ]
       ~slots:[ (slot_of "head", head_slot) ]
       ~store:None
   with
  | Error (Run_fault.Invalid_input { what; detail }) ->
      Alcotest.(check (pair string string))
        "the unregistered slot fault"
        ( "node br",
          "a read intent names a source slot that the run does not register" )
        (what, detail);
      Alcotest.(check int)
        "no Source_slot.read call before all slots validated" 0 !read_calls
  | _ -> Alcotest.fail "unregistered slot must fail with Invalid_input");
  read_calls := 0;
  received := [];
  (match
     Fake_run.run g
       ~sources:
         [
           (ri1, [ intent "head" "z.md"; intent "head" "a.md" ]);
           (ri2, [ intent "head" "a.md"; intent "base" "m.md" ]);
         ]
       ~slots:[ (slot_of "head", head_slot); (slot_of "base", head_slot) ]
       ~store:None
   with
  | Error _ -> Alcotest.fail "dedup byte_reader run failed"
  | Ok _ ->
      Alcotest.(check int) "exact 3 unique reads" 3 !read_calls;
      Alcotest.(check (list (pair string string)))
        "emitted in code-point order of (source, path)"
        [ ("base", "m.md"); ("head", "a.md"); ("head", "z.md") ]
        (List.map (fun (s, p, _) -> (s, p)) (List.rev !received)));
  let seen_slots = ref [] in
  let disc_valid_nd =
    nd_of ~name:"disc" ~role:Node_descriptor.Host_reader ~out:[ "paths" ] ()
  in
  let disc_node =
    Node.discovery
      (module struct
        type state = unit

        let descriptor = disc_valid_nd
        let init () = Ok ()
        let on_record () ~stream:_ _ ~emit:_ = Ok ()

        let finish () ~paths ~emit:_ =
          seen_slots :=
            List.map
              (fun (sl, ps) ->
                (Text.encode (Slot_name.to_text sl), List.map path_str ps))
              paths;
          Ok ()
      end)
  in
  let dg =
    match
      Graph.make
        ~streams:[ (stream_name_of "paths", Stream_kind.Json_value) ]
        ~sources:[] [ disc_node ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "discovery graph must be valid"
  in
  let no_read_slot ps =
    Source_slot.make
      ~read:(fun _ ->
        Alcotest.fail "discovery must never call Source_slot.read")
      ~paths:(fun () -> Ok (List.map path_of ps))
  in
  match
    Fake_run.run dg ~sources:[]
      ~slots:
        [
          (slot_of "work", no_read_slot [ "w.md" ]);
          (slot_of "base", no_read_slot [ "b.md" ]);
        ]
      ~store:None
  with
  | Error _ -> Alcotest.fail "discovery run failed"
  | Ok _ ->
      Alcotest.(check (list (pair string (list string))))
        "discovery receives slots in code-point order without reading bytes"
        [ ("base", [ "b.md" ]); ("work", [ "w.md" ]) ]
        !seen_slots

(* @verifies dataflow#{run-graph@r1, evaluate-finding-sink@r1, evaluate-store-write-sink@r1}
   Tests pre-run input checks, emit-time confinement, emit-time kind and
   undeclared-stream faults, on_allocation callbacks, Fun.protect cleanup on
   abort, and Store_apply_failed partial-write reporting. *)
let test_run_faults_alloc_and_cleanup () =
  let s_cfg = stream_name_of "cfg" in
  let init_ran = ref false in
  let allocs = ref [] in
  let t_nd =
    nd_of ~name:"worker" ~role:Node_descriptor.Transform ~req:[ "cfg" ]
      ~out:[ "report" ] ()
  in
  let t_node =
    Node.transform
      (module struct
        type state = unit

        let descriptor = t_nd

        let init () =
          init_ran := true;
          Ok ()

        let on_record () ~stream:_ _ ~emit =
          emit Stream_name.report (Record.report (report_of ~kind:"ok" "done"));
          Ok ()

        let finish () ~emit:_ = Ok ()
      end)
  in
  let g =
    match
      Graph.make
        ~streams:[ (s_cfg, Stream_kind.Read_intent) ]
        ~sources:[ s_cfg ] [ t_node ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "worker graph must be valid"
  in
  let dummy_slot =
    Source_slot.make ~read:(fun _ -> Ok Record.No_file) ~paths:(fun () -> Ok [])
  in
  let valid_ri =
    S.object_ [ ("path", S.string "a.md"); ("source", S.string "head") ]
  in
  List.iter
    (fun (label, sources, slots, expected) ->
      init_ran := false;
      allocs := [];
      match
        Fake_run.run
          ~on_allocation:(fun n b ->
            allocs := (Node_name.to_string n, b) :: !allocs)
          g ~sources ~slots ~store:None
      with
      | Error (Run_fault.Invalid_input { what; detail }) ->
          Alcotest.(check (pair string string))
            (label ^ ": the fault") expected (what, detail);
          Alcotest.(check bool) (label ^ ": init did not run") false !init_ran;
          Alcotest.(check int)
            (label ^ ": on_allocation did not run")
            0 (List.length !allocs)
      | _ -> Alcotest.failf "%s: expected Error (Invalid_input _)" label)
    [
      ( "duplicate source port",
        [ (s_cfg, []); (s_cfg, []) ],
        [],
        ("caller source map", "a port is given twice") );
      ( "missing source port",
        [],
        [],
        ("caller source map", "the port cfg is missing") );
      ( "extra source port",
        [ (s_cfg, []); (stream_name_of "extra", []) ],
        [],
        ("caller source map", "extra is not a source port") );
      ( "malformed source record",
        [ (s_cfg, [ S.integer 1 ]) ],
        [],
        ( "caller source map",
          "a record of the port cfg does not meet the schema of its kind" ) );
      ( "duplicate slot",
        [ (s_cfg, [ valid_ri ]) ],
        [ (slot_of "head", dummy_slot); (slot_of "head", dummy_slot) ],
        ("caller source slots", "a slot is given twice") );
    ];
  allocs := [];
  (match
     Fake_run.run
       ~on_allocation:(fun n b ->
         allocs := (Node_name.to_string n, b) :: !allocs)
       g
       ~sources:[ (s_cfg, [ valid_ri ]) ]
       ~slots:[ (slot_of "head", dummy_slot) ]
       ~store:None
   with
  | Ok _ ->
      Alcotest.(check int) "on_allocation fired once" 1 (List.length !allocs);
      let n, bytes = List.hd !allocs in
      Alcotest.(check string) "on_allocation node name" "worker" n;
      Alcotest.(check bool) "on_allocation non-negative" true (bytes >= 0.0)
  | Error _ -> Alcotest.fail "valid run must succeed");
  let cleanup_ran = ref false in
  let alloc_on_fault = ref 0 in
  let make_emitting_graph ~node_name ~streams ~out ~emit_fn =
    let nd = nd_of ~name:node_name ~role:Node_descriptor.Transform ~out () in
    let node =
      Node.transform
        (module struct
          type state = unit

          let descriptor = nd
          let init () = Ok ()
          let on_record () ~stream:_ _ ~emit:_ = Ok ()

          let finish () ~emit =
            Fun.protect
              ~finally:(fun () -> cleanup_ran := true)
              (fun () -> emit_fn emit);
            Ok ()
        end)
    in
    match Graph.make ~streams ~sources:[] [ node ] with
    | Ok g -> g
    | Error _ -> Alcotest.fail ("emitting graph invalid for " ^ node_name)
  in
  let check_emit_fault label ?store ?what ~detail ~node_name ~streams ~out
      emit_fn =
    cleanup_ran := false;
    alloc_on_fault := 0;
    let what = Option.value ~default:("node " ^ node_name) what in
    let g = make_emitting_graph ~node_name ~streams ~out ~emit_fn in
    match
      Fake_run.run
        ~on_allocation:(fun _ _ -> incr alloc_on_fault)
        g ~sources:[] ~slots:[] ~store
    with
    | Error (Run_fault.Invalid_input got) ->
        Alcotest.(check (pair string string))
          (label ^ ": the fault") (what, detail) (got.what, got.detail);
        Alcotest.(check bool)
          (label ^ ": Fun.protect finally ran")
          true !cleanup_ran;
        Alcotest.(check int)
          (label ^ ": on_allocation did not fire")
          0 !alloc_on_fault
    | _ -> Alcotest.failf "%s: expected Error (Invalid_input _)" label
  in
  check_emit_fault "undeclared output stream"
    ~detail:"the node cannot emit onto nope" ~node_name:"p" ~streams:[] ~out:[]
    (fun emit -> emit (stream_name_of "nope") (Record.json (S.integer 1)));
  check_emit_fault "wrong record kind for stream"
    ~detail:"a record does not meet the schema of the stream f" ~node_name:"p"
    ~streams:[ (stream_name_of "f", Stream_kind.Finding) ]
    ~out:[ "f" ]
    (fun emit -> emit (stream_name_of "f") (Record.json (S.integer 1)));
  check_emit_fault "ext emits core finding onto intermediate stream"
    ~detail:"the node emits a record outside its own area onto raw"
    ~node_name:"acme/p"
    ~streams:[ (stream_name_of "raw", Stream_kind.Finding) ]
    ~out:[ "raw" ]
    (fun emit ->
      emit (stream_name_of "raw")
        (Record.finding (finding_of ~ackable:true "no-test" "s" "m")));
  check_emit_fault "ext emits other-ns finding onto sink"
    ~detail:"the node emits a record outside its own area onto finding"
    ~node_name:"acme/p" ~streams:[] ~out:[ "finding" ] (fun emit ->
      emit Stream_name.finding
        (Record.finding (finding_of ~ackable:true "beta/w" "s" "m")));
  check_emit_fault "ext emits core object onto canonical-object"
    ~detail:"the node emits a record outside its own area onto objs"
    ~node_name:"acme/p"
    ~streams:[ (stream_name_of "objs", Stream_kind.Canonical_object) ]
    ~out:[ "objs" ]
    (fun emit ->
      emit (stream_name_of "objs")
        (Record.canonical_object
           (Object_envelope.make (approval_obj "Ada" req_cid))));
  check_emit_fault "ext emits core report onto report sink"
    ~detail:"the node emits a record outside its own area onto report"
    ~node_name:"acme/p" ~streams:[] ~out:[ "report" ] (fun emit ->
      emit Stream_name.report (Record.report (report_of ~kind:"meta" "m")));
  let target : Store_write_sink.target =
    {
      root = "r";
      base = None;
      persons = Persons.unbound;
      agent_execution = false;
      confirm = (fun _ -> true);
    }
  in
  check_emit_fault "ext emits wrong-slot store-write" ~store:target
    ~detail:"the node emits a record outside its own area onto store-write"
    ~node_name:"acme/p" ~streams:[] ~out:[ "store-write" ] (fun emit ->
      emit Stream_name.store_write
        (Record.store_write
           (Store_write_intent.local_write ~slot:(slot_of "sinter")
              (path_of "a") "x")));
  check_emit_fault "core emits store-write with store=None"
    ~what:"store-write sink"
    ~detail:"a node writes to the store, and the run has no target working tree"
    ~node_name:"p" ~streams:[] ~out:[ "store-write" ] (fun emit ->
      emit Stream_name.store_write
        (Record.store_write
           (Store_write_intent.local_delete ~slot:(slot_of "sinter")
              (path_of "a"))));
  Fake_fs.reset [];
  (Fake_fs.write_override :=
     function
     | Fake_fs.Write_local_file (names, _) when List.mem "a.txt" names ->
         Some (Error (Store_fs.System { names; error = Unix.ENOSPC }))
     | _ -> None);
  let i1 =
    Store_write_intent.local_write ~slot:(slot_of "sinter") (path_of "a.txt")
      "1"
  in
  let i2 =
    Store_write_intent.local_write ~slot:(slot_of "sinter") (path_of "b.txt")
      "2"
  in
  (match
     Fake_sink.evaluate target
       [ (node_name_of "w", i1); (node_name_of "w", i2) ]
   with
  | Error (Run_fault.Store_apply_failed { partial_writes_applied = false; _ })
    ->
      Alcotest.(check int)
        "stopped immediately after first apply failure" 0
        (Hashtbl.length Fake_fs.written_local)
  | _ ->
      Alcotest.fail
        "expected Store_apply_failed with partial_writes_applied=false");
  Fake_fs.reset [];
  (Fake_fs.write_override :=
     function
     | Fake_fs.Write_local_file (names, _) when List.mem "b.txt" names ->
         Some (Error (Store_fs.System { names; error = Unix.ENOSPC }))
     | _ -> None);
  match
    Fake_sink.evaluate target [ (node_name_of "w", i1); (node_name_of "w", i2) ]
  with
  | Error (Run_fault.Store_apply_failed { partial_writes_applied = true; _ }) ->
      Alcotest.(check int)
        "first write succeeded before second failed" 1
        (Hashtbl.length Fake_fs.written_local)
  | _ ->
      Alcotest.fail
        "expected Store_apply_failed with partial_writes_applied=true"

let ( / ) = Filename.concat

let write_file path content =
  Out_channel.with_open_bin path (fun ch ->
      Out_channel.output_string ch content)

let as_root = Unix.geteuid () = 0

(* @verifies dataflow#evaluate-store-write-sink@r1
   Tests Store_write_sink on a real POSIX directory tree: no-op approval write
   under a 0555 parent directory still requires confirmation and succeeds when
   confirmed, absent local-delete under 0555 succeeds without confirmation, and
   a symlinked .sinter never modifies files outside .sinter. *)
let test_store_write_sink_posix_safety () =
  Fixture.with_temporary_folder (fun tmp ->
      let root = tmp / "tree" in
      let outside = tmp / "outside" in
      Unix.mkdir root 0o755;
      Unix.mkdir outside 0o755;
      write_file (outside / "secret.txt") "untouched";
      let appr = approval_obj ~ts:"2026-10-31T14:05:09Z" "Ada" req_cid in
      let op = Object_path.of_object appr in
      let hex = Object_path.hex op in
      let d = String.sub hex 0 2 in
      Unix.mkdir (root / ".sinter") 0o755;
      Unix.mkdir (root / ".sinter" / "objects") 0o755;
      Unix.mkdir (root / ".sinter" / "objects" / d) 0o755;
      write_file
        (root / ".sinter" / "objects" / d / (hex ^ ".json"))
        (Object.bytes appr);
      Unix.mkdir (root / ".sinter" / "local") 0o755;
      Unix.mkdir (root / ".sinter" / "local" / "sinter") 0o755;
      let obj_dir = root / ".sinter" / "objects" / d in
      let loc_dir = root / ".sinter" / "local" / "sinter" in
      Fun.protect
        ~finally:(fun () ->
          Unix.chmod obj_dir 0o755;
          Unix.chmod loc_dir 0o755)
        (fun () ->
          Unix.chmod obj_dir 0o555;
          Unix.chmod loc_dir 0o555;
          let iw = Option.get (Store_write_intent.object_write appr) in
          let called = ref 0 in
          let unconfirmed : Store_write_sink.target =
            {
              root;
              base = None;
              persons = Persons.unbound;
              agent_execution = false;
              confirm =
                (fun _ ->
                  incr called;
                  false);
            }
          in
          (match Posix_sink.evaluate unconfirmed [ (node_name_of "w", iw) ] with
          | Error
              (Run_fault.Invalid_input
                 {
                   what = "store-write sink";
                   detail = "no person confirmed the batch";
                 }) ->
              Alcotest.(check int)
                "core statement no-op still asks for confirmation" 1 !called
          | _ -> Alcotest.fail "unconfirmed core statement no-op must fail");
          called := 0;
          let confirmed =
            {
              unconfirmed with
              confirm =
                (fun _ ->
                  incr called;
                  true);
            }
          in
          (match Posix_sink.evaluate confirmed [ (node_name_of "w", iw) ] with
          | Ok outcome ->
              Alcotest.(check int)
                "confirmed core statement no-op called confirm" 1 !called;
              Alcotest.(check bool)
                "no-op step is Unchanged" true
                (outcome.steps
                = [ (Object_path.to_path op, Store_write.Unchanged) ])
          | Error _ -> Alcotest.fail "confirmed no-op under 0555 must succeed");
          called := 0;
          let ld =
            Store_write_intent.local_delete ~slot:(slot_of "sinter")
              (path_of "absent.json")
          in
          match Posix_sink.evaluate confirmed [ (node_name_of "w", ld) ] with
          | Ok outcome ->
              Alcotest.(check int)
                "absent local-delete does not call confirm" 0 !called;
              Alcotest.(check bool)
                "absent local-delete step is Already_absent" true
                (outcome.steps
                = [
                    ( path_of ".sinter/local/sinter/absent.json",
                      Store_write.Already_absent );
                  ])
          | Error _ ->
              Alcotest.fail "absent local-delete under 0555 must succeed"));
  Fixture.with_temporary_folder (fun tmp ->
      let root = tmp / "tree" in
      let outside = tmp / "outside" in
      Unix.mkdir root 0o755;
      Unix.mkdir outside 0o755;
      write_file (outside / "keep") "safe";
      Unix.symlink "../outside" (root / ".sinter");
      let target : Store_write_sink.target =
        {
          root;
          base = None;
          persons = Persons.unbound;
          agent_execution = false;
          confirm = (fun _ -> true);
        }
      in
      let lw =
        Store_write_intent.local_write ~slot:(slot_of "sinter") (path_of "pwn")
          "bad"
      in
      (match Posix_sink.evaluate target [ (node_name_of "w", lw) ] with
      | Error (Run_fault.Invalid_input { what = "store-write sink"; detail })
        when String.starts_with ~prefix:"the entry .sinter blocks" detail ->
          ()
      | _ -> Alcotest.fail "symlinked .sinter must fail");
      Alcotest.(check bool)
        "outside directory untouched" false
        (Sys.file_exists (outside / "local"));
      Alcotest.(check string)
        "outside file intact" "safe"
        (In_channel.with_open_bin (outside / "keep") In_channel.input_all))

(* @verifies dataflow#run-graph@r1
   Tests Source_slot.directory_tree on a real POSIX tree for regular UTF-8 and
   binary files, absent files, direct and intermediate symbolic links,
   directories, FIFOs, unreadable files, and end-to-end Posix_run execution. *)
let test_source_slot_directory_tree_posix () =
  Fixture.with_temporary_folder (fun root ->
      let raw_bin = "\x00\xff\xfe\x80\x0a" in
      write_file (root / "hello.txt") "hello\n";
      write_file (root / "raw.bin") raw_bin;
      Unix.mkdir (root / "sub") 0o755;
      write_file (root / "sub" / "nested.txt") "nested";
      Unix.symlink "hello.txt" (root / "link-file");
      Unix.symlink "sub" (root / "link-dir");
      Unix.mkfifo (root / "pipe") 0o644;
      write_file (root / "secret.txt") "no-read";
      Fun.protect
        ~finally:(fun () ->
          try Unix.chmod (root / "secret.txt") 0o644
          with Unix.Unix_error _ -> ())
        (fun () ->
          if not as_root then Unix.chmod (root / "secret.txt") 0o000;
          let slot =
            Source_slot.directory_tree ~root ~paths:(fun () ->
                Ok [ path_of "hello.txt"; path_of "raw.bin" ])
          in
          Alcotest.(check bool)
            "directory_tree paths" true
            (match Source_slot.paths slot with
            | Ok ps -> List.map path_str ps = [ "hello.txt"; "raw.bin" ]
            | Error _ -> false);
          Alcotest.(check bool)
            "regular UTF-8 file" true
            (Source_slot.read slot (path_of "hello.txt")
            = Ok (Record.Found "hello\n"));
          Alcotest.(check bool)
            "regular non-UTF-8 binary file" true
            (Source_slot.read slot (path_of "raw.bin")
            = Ok (Record.Found raw_bin));
          Alcotest.(check bool)
            "absent file" true
            (Source_slot.read slot (path_of "missing.txt") = Ok Record.No_file);
          Alcotest.(check bool)
            "direct symlink" true
            (Source_slot.read slot (path_of "link-file")
            = Ok Record.Symbolic_link);
          Alcotest.(check bool)
            "path through symlink directory (O_NOFOLLOW)" true
            (Source_slot.read slot (path_of "link-dir/nested.txt")
            = Ok Record.Symbolic_link);
          Alcotest.(check bool)
            "directory is Not_a_regular_file" true
            (Source_slot.read slot (path_of "sub")
            = Ok Record.Not_a_regular_file);
          Alcotest.(check bool)
            "FIFO is Not_a_regular_file without blocking" true
            (Source_slot.read slot (path_of "pipe")
            = Ok Record.Not_a_regular_file);
          if not as_root then
            Alcotest.(check bool)
              "unreadable file gives Read_error" true
              (Source_slot.read slot (path_of "secret.txt")
              = Error
                  (Run_fault.Read_error
                     {
                       path = Some (path_of "secret.txt");
                       detail = "the system cannot read the file";
                     }));
          Alcotest.(check bool)
            "a root that names no directory gives Read_error" true
            (Source_slot.read
               (Source_slot.directory_tree ~root:(root / "absent")
                  ~paths:(fun () -> Ok []))
               (path_of "hello.txt")
            = Error
                (Run_fault.Read_error
                   {
                     path = Some (path_of "hello.txt");
                     detail = "the system cannot read the file";
                   }));
          let ri = stream_name_of "ri" in
          let fc = stream_name_of "fc" in
          let br =
            Node.byte_reader
              (nd_of ~name:"fetch" ~role:Node_descriptor.Host_reader
                 ~req:[ "ri" ] ~out:[ "fc" ] ())
          in
          let check_nd =
            nd_of ~name:"check" ~role:Node_descriptor.Transform ~req:[ "fc" ]
              ~out:[ "report" ] ()
          in
          let checker =
            Node.transform
              (module struct
                type state = int

                let descriptor = check_nd
                let init () = Ok 0

                let on_record n ~stream:_ r ~emit:_ =
                  match r with
                  | Record.File_content { status = Record.Found b; _ }
                    when String.equal b raw_bin ->
                      Ok (n + 1)
                  | _ -> Ok n

                let finish n ~emit =
                  emit Stream_name.report
                    (Record.report (report_of ~kind:"found" (string_of_int n)));
                  Ok ()
              end)
          in
          let g =
            match
              Graph.make
                ~streams:
                  [
                    (ri, Stream_kind.Read_intent); (fc, Stream_kind.File_content);
                  ]
                ~sources:[ ri ] [ br; checker ]
            with
            | Ok g -> g
            | Error _ -> Alcotest.fail "posix e2e graph must be valid"
          in
          match
            Posix_run.run g
              ~sources:
                [
                  ( ri,
                    [
                      S.object_
                        [
                          ("path", S.string "raw.bin");
                          ("source", S.string "work");
                        ];
                      S.object_
                        [
                          ("path", S.string "link-dir/nested.txt");
                          ("source", S.string "work");
                        ];
                    ] );
                ]
              ~slots:[ (slot_of "work", slot) ]
              ~store:None
          with
          | Ok outcome ->
              Alcotest.(check (list string))
                "posix e2e report" [ "1" ]
                (List.map
                   (fun r ->
                     Text.encode (Message.to_text (Report_record.message r)))
                   outcome.reports)
          | Error _ -> Alcotest.fail "posix e2e run failed"))

let root_error = ref Unix.ENOENT

module Root_failing = struct
  type descr = unit

  let open_root _ = raise (Unix.Unix_error (!root_error, "open", "root"))
  let open_directory () _ = ()
  let open_file () _ = ()
  let kind () _ : Sinter_file_read.kind = Regular_file
  let check_search () = ()
  let listing () = []
  let is_regular_file () = true
  let content () = ""
  let close () = ()
  let eilseq = -1
  let estale = -2
  let enotsup = -3
end

module Failing_slot = Source_slot.Make (Root_failing)

(* @verifies dataflow#run-graph@r1
   Tests that a directory-tree slot on the calls of a system maps each limit
   of the program to the exact Resource_limit fault at the logical path, and a
   refused permission or a root that names no directory to Read_error. *)
let test_source_slot_system_faults () =
  let path = path_of "a/b.txt" in
  let slot =
    Failing_slot.directory_tree ~root:"root" ~paths:(fun () -> Ok [ path ])
  in
  Alcotest.(check bool)
    "the listing of the slot" true
    (Source_slot.paths slot = Ok [ path ]);
  let read_error =
    Run_fault.Read_error
      { path = Some path; detail = "the system cannot read the file" }
  in
  let limit l = Run_fault.Resource_limit { limit = l; where = "a/b.txt" } in
  List.iter
    (fun (label, error, expected) ->
      root_error := error;
      Alcotest.(check bool)
        label true
        (Source_slot.read slot path = Error expected))
    [
      ("EMFILE", Unix.EMFILE, limit "file descriptors");
      ("ENFILE", Unix.ENFILE, limit "file descriptors");
      ("ENOMEM", Unix.ENOMEM, limit "memory");
      ("EOVERFLOW", Unix.EOVERFLOW, limit "file size");
      ("ENAMETOOLONG", Unix.ENAMETOOLONG, limit "pathname length");
      ("EACCES", Unix.EACCES, read_error);
      ("ENOENT", Unix.ENOENT, read_error);
    ]

(* @verifies dataflow#run-graph@r1
   Tests that on_allocation bills the allocations of a node to that node: the
   bytes that a reader allocates for each record, and the dispatch of the
   records that a node emits, are not billed to the node whose emission
   started the dispatch. *)
let test_run_allocation_attribution () =
  let s1 = stream_name_of "s1" in
  let s2 = stream_name_of "s2" in
  let count = 20_000 in
  let transform nd ~on_record ~finish =
    Node.transform
      (module struct
        type state = unit

        let descriptor = nd
        let init () = Ok ()

        let on_record () ~stream:_ _ ~emit =
          on_record emit;
          Ok ()

        let finish () ~emit =
          finish emit;
          Ok ()
      end)
  in
  let nothing _ = () in
  let start_kept = ref [] in
  let start =
    transform
      (nd_of ~name:"start" ~role:Node_descriptor.Transform ~out:[ "s1" ] ())
      ~on_record:nothing ~finish:(fun emit ->
        emit s1 (Record.json (S.integer 1));
        start_kept := Bytes.create 32_768 :: !start_kept)
  in
  let fan =
    transform
      (nd_of ~name:"fan" ~role:Node_descriptor.Transform ~req:[ "s1" ]
         ~out:[ "s2" ] ())
      ~on_record:(fun emit ->
        for i = 1 to count do
          emit s2 (Record.json (S.integer i))
        done)
      ~finish:nothing
  in
  let kept = ref [] in
  let sink =
    transform
      (nd_of ~name:"sink" ~role:Node_descriptor.Transform ~req:[ "s2" ] ())
      ~on_record:(fun _ -> kept := Bytes.create 64 :: !kept)
      ~finish:nothing
  in
  let g =
    match
      Graph.make
        ~streams:[ (s1, Stream_kind.Json_value); (s2, Stream_kind.Json_value) ]
        ~sources:[] [ sink; fan; start ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "the allocation graph must be valid"
  in
  let totals = ref [] in
  (match
     Fake_run.run
       ~on_allocation:(fun n b ->
         totals := (Node_name.to_string n, b) :: !totals)
       g ~sources:[] ~slots:[] ~store:None
   with
  | Ok _ -> ()
  | Error _ -> Alcotest.fail "the allocation run must succeed");
  let total name = List.assoc name !totals in
  Alcotest.(check (list string))
    "on_allocation reports each node once in the order of the graph"
    [ "start"; "fan"; "sink" ] (List.rev_map fst !totals);
  Alcotest.(check int) "the sink kept each record" count (List.length !kept);
  Alcotest.(check bool)
    "the sink pays for its buffers" true
    (total "sink" >= float_of_int (count * 64));
  Alcotest.(check int)
    "start kept its post-emit buffer" 1 (List.length !start_kept);
  Alcotest.(check bool)
    (Printf.sprintf "the start node pays for its own work only (%.0f bytes)"
       (total "start"))
    true
    (total "start" >= 32_768. && total "start" < 100_000.);
  Alcotest.(check bool)
    (Printf.sprintf "the fan node pays for its emissions (%.0f bytes)"
       (total "fan"))
    true
    (total "fan" > 0.)

(* @verifies dataflow#{run-graph@r1, evaluate-store-write-sink@r1}
   Tests that a read error of a host-reader node after valid store-write
   emissions ends the run with that fault, and that the store-write sink then
   neither inspects nor changes the target tree. *)
let test_run_read_error_after_store_writes () =
  let ri = stream_name_of "ri" in
  let fc = stream_name_of "fc" in
  let emitter_nd =
    nd_of ~name:"emitter" ~role:Node_descriptor.Transform
      ~out:[ "store-write"; "ri" ] ()
  in
  let emitter =
    Node.transform
      (module struct
        type state = unit

        let descriptor = emitter_nd
        let init () = Ok ()
        let on_record () ~stream:_ _ ~emit:_ = Ok ()

        let finish () ~emit =
          emit Stream_name.store_write
            (Record.store_write
               (Store_write_intent.local_write ~slot:(slot_of "sinter")
                  (path_of "state.txt") "x"));
          emit Stream_name.store_write
            (Record.store_write
               (Option.get
                  (Store_write_intent.object_write (approval_obj "Ada" req_cid))));
          emit ri
            (Record.read_intent ~source:(slot_of "work") (path_of "a/b.txt"));
          Ok ()
      end)
  in
  let fetch =
    Node.byte_reader
      (nd_of ~name:"fetch" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
         ~out:[ "fc" ] ())
  in
  let g =
    match
      Graph.make
        ~streams:
          [ (ri, Stream_kind.Read_intent); (fc, Stream_kind.File_content) ]
        ~sources:[] [ fetch; emitter ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "the store-write and read graph must be valid"
  in
  root_error := Unix.EACCES;
  Fake_fs.reset [];
  let confirmed = ref 0 in
  let target =
    {
      sink_target with
      confirm =
        (fun _ ->
          incr confirmed;
          true);
    }
  in
  Alcotest.(check bool)
    "the run ends with the read error" true
    (Fake_run.run g ~sources:[]
       ~slots:
         [
           ( slot_of "work",
             Failing_slot.directory_tree ~root:"root" ~paths:(fun () -> Ok [])
           );
         ]
       ~store:(Some target)
    = Error
        (Run_fault.Read_error
           {
             path = Some (path_of "a/b.txt");
             detail = "the system cannot read the file";
           }));
  Alcotest.(check int) "no call of the store" 0 (List.length (Fake_fs.calls ()));
  Alcotest.(check int) "no confirmation" 0 !confirmed;
  Alcotest.(check int) "no local write" 0 (Hashtbl.length Fake_fs.written_local);
  Alcotest.(check int)
    "no object write" 0
    (Hashtbl.length Fake_fs.written_store)

(* @verifies dataflow#evaluate-store-write-sink@r1
   Tests the exact fault of the store-write sink for each refusal of the first
   phase that a batch of intents can meet. *)
let test_store_write_sink_refusal_texts () =
  let appr = approval_obj ~ts:"2026-10-31T14:05:09Z" "Ada" req_cid in
  let bad_ts = approval_obj ~ts:"2026-13-31T14:05:09Z" "Ada" req_cid in
  let v = void_obj "Ada" "withdraw" (Object.content_id appr) in
  let cid o = Content_id.to_string (Object.content_id o) in
  let ow o = Option.get (Store_write_intent.object_write o) in
  let lw path bytes =
    Store_write_intent.local_write ~slot:(slot_of "sinter") (path_of path) bytes
  in
  let appr_names = Object_path.names (Object_path.of_object appr) in
  List.iter
    (fun (label, agent_execution, entries, intents, detail) ->
      Fake_fs.reset entries;
      let target = { sink_target with agent_execution } in
      match
        Fake_sink.evaluate target
          (List.map (fun i -> (node_name_of "w", i)) intents)
      with
      | Error (Run_fault.Invalid_input { what; detail = got }) ->
          Alcotest.(check (pair string string))
            label
            ("store-write sink", detail)
            (what, got);
          Alcotest.(check int)
            (label ^ ": no change") 0
            (Hashtbl.length Fake_fs.written_local
            + Hashtbl.length Fake_fs.written_store)
      | _ -> Alcotest.failf "%s: the sink must refuse the batch" label)
    [
      ( "agent statement",
        true,
        [],
        [ ow appr ],
        "an agent execution cannot write the statement " ^ cid appr );
      ( "invalid timestamp",
        false,
        [],
        [ ow bad_ts ],
        "the statement " ^ cid bad_ts ^ " has an invalid ts" );
      ( "void of no accepted record",
        false,
        [],
        [ ow v ],
        "the void " ^ cid v ^ " withdraws no accepted record" );
      ( "delete with no counting void",
        false,
        [ (appr_names, Fake_fs.Regular (Object.bytes appr)) ],
        [
          Option.get
            (Store_write_intent.object_delete ~id:(Object.content_id appr)
               ~void:(Object.content_id v));
        ],
        "no counting void withdraws " ^ cid appr );
      ( "conflict",
        false,
        [],
        [ lw "a.txt" "1"; lw "a.txt" "2" ],
        "the batch conflicts at .sinter/local/sinter/a.txt" );
      ( "blocked",
        false,
        [ ([ ".sinter"; "local"; "sinter" ], Fake_fs.Regular "file") ],
        [ lw "a.txt" "1" ],
        "the entry .sinter/local/sinter blocks the change at \
         .sinter/local/sinter/a.txt" );
    ]

(* @verifies dataflow#{run-graph@r1, evaluate-store-write-sink@r1}
   Tests Store_write_sink refusal mapping for Read_error and all four
   Resource_limit variants, write-before-delete apply ordering, Run.Make with
   store=Some target on success and on upstream faults, Discovery with input
   records and faults, Transform init/on_record/finish faults, Report sink
   deduplication and canonical ordering, and multi-node on_allocation. *)
let test_run_store_limits_and_node_faults () =
  let target ~confirm_fn : Store_write_sink.target =
    {
      root = "r";
      base = None;
      persons = Persons.unbound;
      agent_execution = false;
      confirm = confirm_fn;
    }
  in
  let lw =
    Store_write_intent.local_write ~slot:(slot_of "sinter") (path_of "a.txt")
      "x"
  in
  List.iter
    (fun (label, limit, text) ->
      Fake_fs.reset [];
      (Fake_fs.inspect_override :=
         fun names -> Some (Error (Store_fs.Stopped { limit; names })));
      let confirmed = ref false in
      let t =
        target ~confirm_fn:(fun _ ->
            confirmed := true;
            true)
      in
      match Fake_sink.evaluate t [ (node_name_of "w", lw) ] with
      | Error (Run_fault.Resource_limit { limit; where }) ->
          Alcotest.(check string) (label ^ ": the limit") text limit;
          Alcotest.(check bool)
            (label ^ ": the place " ^ where)
            true
            (String.starts_with ~prefix:".sinter" where);
          Alcotest.(check bool)
            (label ^ ": confirm not called")
            false !confirmed
      | _ -> Alcotest.failf "%s: expected Run_fault.Resource_limit" label)
    [
      ("Descriptors", Store_fs.Descriptors, "file descriptors");
      ("Memory", Store_fs.Memory, "memory");
      ("File_size", Store_fs.File_size, "file size");
      ("Pathname_length", Store_fs.Pathname_length, "pathname length");
    ];
  Fake_fs.reset
    [ ([ ".sinter"; "local"; "sinter"; "a.txt" ], Fake_fs.Read_error) ];
  (match
     Fake_sink.evaluate
       (target ~confirm_fn:(fun _ -> true))
       [ (node_name_of "w", lw) ]
   with
  | Error (Run_fault.Read_error { path = None; detail }) ->
      Alcotest.(check string)
        "the read error detail"
        "the system cannot read .sinter/local/sinter/a.txt" detail
  | _ -> Alcotest.fail "inspect Cannot_read must map to Run_fault.Read_error");
  let appr = approval_obj ~ts:"2026-10-31T14:05:09Z" "Ada" req_cid in
  let v = void_obj "Ada" "withdraw" (Object.content_id appr) in
  let appr_names = Object_path.names (Object_path.of_object appr) in
  let v_names = Object_path.names (Object_path.of_object v) in
  Fake_fs.reset
    [
      (appr_names, Fake_fs.Regular (Object.bytes appr));
      ([ ".sinter"; "local"; "sinter"; "del.txt" ], Fake_fs.Regular "old");
    ];
  let iw_v = Option.get (Store_write_intent.object_write v) in
  let id_a =
    Option.get
      (Store_write_intent.object_delete ~id:(Object.content_id appr)
         ~void:(Object.content_id v))
  in
  let lw_z =
    Store_write_intent.local_write ~slot:(slot_of "sinter") (path_of "z.txt")
      "new"
  in
  let ld_a =
    Store_write_intent.local_delete ~slot:(slot_of "sinter") (path_of "del.txt")
  in
  (match
     Fake_sink.evaluate
       (target ~confirm_fn:(fun _ -> true))
       [
         (node_name_of "w", id_a);
         (node_name_of "w", ld_a);
         (node_name_of "w", lw_z);
         (node_name_of "w", iw_v);
       ]
   with
  | Error _ -> Alcotest.fail "mixed write+delete batch must succeed"
  | Ok _ ->
      let muts =
        List.filter
          (function
            | Fake_fs.Write_new_object _ | Fake_fs.Write_local_file _
            | Fake_fs.Delete_regular_file _ ->
                true
            | _ -> false)
          (Fake_fs.calls ())
      in
      let is_write = function
        | Fake_fs.Write_new_object _ | Fake_fs.Write_local_file _ -> true
        | _ -> false
      in
      let rec writes_then_deletes seen_del = function
        | [] -> true
        | c :: rest ->
            if is_write c then (not seen_del) && writes_then_deletes false rest
            else writes_then_deletes true rest
      in
      Alcotest.(check bool)
        "all writes applied before all deletions" true
        (writes_then_deletes false muts);
      Alcotest.(check bool)
        "void written and approval deleted" true
        (Hashtbl.mem Fake_fs.nodes v_names
        && not (Hashtbl.mem Fake_fs.nodes appr_names)));
  Fake_fs.reset [];
  let s_in = stream_name_of "in" in
  let core_w =
    Node.transform
      (module struct
        type state = unit

        let descriptor =
          nd_of ~name:"core-w" ~role:Node_descriptor.Transform ~req:[ "in" ]
            ~out:[ "report"; "store-write" ]
            ()

        let init () = Ok ()

        let on_record () ~stream:_ _ ~emit =
          emit Stream_name.report (Record.report (report_of ~kind:"z" "second"));
          emit Stream_name.report (Record.report (report_of ~kind:"a" "first"));
          emit Stream_name.report (Record.report (report_of ~kind:"a" "first"));
          Ok ()

        let finish () ~emit =
          emit Stream_name.store_write (Record.store_write lw);
          Ok ()
      end)
  in
  let ext_w =
    Node.transform
      (module struct
        type state = unit

        let descriptor =
          nd_of ~name:"acme/w" ~role:Node_descriptor.Transform
            ~out:[ "finding"; "store-write" ]
            ()

        let init () = Ok ()
        let on_record () ~stream:_ _ ~emit:_ = Ok ()

        let finish () ~emit =
          emit Stream_name.finding
            (Record.finding (finding_of ~ackable:true "acme/check" "s" "m"));
          emit Stream_name.store_write
            (Record.store_write
               (Store_write_intent.local_write ~slot:(slot_of "acme")
                  (path_of "e.txt") "ext"));
          Ok ()
      end)
  in
  let g_store =
    match
      Graph.make
        ~streams:[ (s_in, Stream_kind.Json_value) ]
        ~sources:[ s_in ] [ core_w; ext_w ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "store e2e graph must be valid"
  in
  let alloc_names = ref [] in
  (match
     Fake_run.run
       ~on_allocation:(fun n b ->
         Alcotest.(check bool) "alloc >= 0" true (b >= 0.0);
         alloc_names := Node_name.to_string n :: !alloc_names)
       g_store
       ~sources:[ (s_in, [ S.integer 1 ]) ]
       ~slots:[]
       ~store:(Some (target ~confirm_fn:(fun _ -> true)))
   with
  | Error _ -> Alcotest.fail "store e2e run failed"
  | Ok outcome -> (
      Alcotest.(check (list string))
        "on_allocation called for every node" [ "acme/w"; "core-w" ]
        (List.sort String.compare !alloc_names);
      Alcotest.(check (list string))
        "reports deduplicated and canonically sorted" [ "a"; "z" ]
        (List.map Report_record.kind outcome.reports);
      Alcotest.(check int) "1 finding returned" 1 (List.length outcome.findings);
      match outcome.store with
      | None -> Alcotest.fail "store outcome must be Some"
      | Some st ->
          Alcotest.(check (list string))
            "store steps in code-point order"
            [ ".sinter/local/acme/e.txt"; ".sinter/local/sinter/a.txt" ]
            (List.map (fun (p, _) -> path_str p) st.steps)));
  let empty_store_g =
    match Graph.make ~streams:[] ~sources:[] [] with
    | Ok g -> g
    | Error _ -> Alcotest.fail "empty graph must be valid"
  in
  Fake_fs.reset [];
  (match
     Fake_run.run empty_store_g ~sources:[] ~slots:[]
       ~store:(Some (target ~confirm_fn:(fun _ -> true)))
   with
  | Ok { store = Some { confirm_items = []; steps = [] }; _ } -> ()
  | _ ->
      Alcotest.fail "empty graph with Some target must give empty store outcome");
  List.iter
    (fun (label, phase, fault) ->
      Fake_fs.reset [];
      let confirm_called = ref false in
      let good_w =
        Node.transform
          (module struct
            type state = unit

            let descriptor =
              nd_of ~name:"good" ~role:Node_descriptor.Transform
                ~out:[ "store-write" ] ()

            let init () = Ok ()
            let on_record () ~stream:_ _ ~emit:_ = Ok ()

            let finish () ~emit =
              emit Stream_name.store_write (Record.store_write lw);
              Ok ()
          end)
      in
      let bad_n =
        Node.transform
          (module struct
            type state = unit

            let descriptor =
              nd_of ~name:"bad" ~role:Node_descriptor.Transform ~req:[ "in" ] ()

            let init () = if phase = `Init then Error fault else Ok ()

            let on_record () ~stream:_ _ ~emit:_ =
              if phase = `Record then Error fault else Ok ()

            let finish () ~emit:_ =
              if phase = `Finish then Error fault else Ok ()
          end)
      in
      let g =
        match
          Graph.make
            ~streams:[ (s_in, Stream_kind.Json_value) ]
            ~sources:[ s_in ] [ good_w; bad_n ]
        with
        | Ok g -> g
        | Error _ -> Alcotest.fail "fault graph invalid"
      in
      match
        Fake_run.run g
          ~sources:[ (s_in, [ S.integer 1 ]) ]
          ~slots:[]
          ~store:
            (Some
               (target ~confirm_fn:(fun _ ->
                    confirm_called := true;
                    true)))
      with
      | Error got ->
          Alcotest.(check bool) (label ^ ": fault matches") true (got = fault);
          Alcotest.(check bool)
            (label ^ ": store-write did not mutate Fake_fs")
            false
            (Fake_fs.has_mutating_calls ());
          Alcotest.(check bool)
            (label ^ ": confirm not called")
            false !confirm_called
      | Ok _ -> Alcotest.failf "%s: expected fault" label)
    [
      ( "transform init Missing_part",
        `Init,
        Run_fault.Missing_part { what = "cfg"; recovery_hint = "supply cfg" } );
      ( "transform on_record Newer_store_file",
        `Record,
        Run_fault.Newer_store_file
          (path_of ".sinter/objects/00/00000000000000000000000000000000.json")
      );
      ( "transform finish Broken_store_file",
        `Finish,
        Run_fault.Broken_store_file
          { path = path_of ".sinter/objects/bad"; detail = "bad" } );
    ];
  let disc_rec_count = ref 0 in
  let disc_with_in =
    Node.discovery
      (module struct
        type state = int

        let descriptor =
          nd_of ~name:"disc" ~role:Node_descriptor.Host_reader ~req:[ "in" ]
            ~out:[ "paths" ] ()

        let init () = Ok 0

        let on_record n ~stream:_ _ ~emit:_ =
          incr disc_rec_count;
          Ok (n + 1)

        let finish n ~paths ~emit =
          emit (stream_name_of "paths")
            (Record.json (S.integer (n + List.length paths)));
          Ok ()
      end)
  in
  let dg =
    match
      Graph.make
        ~streams:
          [
            (s_in, Stream_kind.Json_value);
            (stream_name_of "paths", Stream_kind.Json_value);
          ]
        ~sources:[ s_in ] [ disc_with_in ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "discovery-with-input graph must be valid"
  in
  let slot_ok =
    Source_slot.make ~read:(fun _ -> Ok Record.No_file) ~paths:(fun () -> Ok [])
  in
  (match
     Fake_run.run dg
       ~sources:[ (s_in, [ S.integer 1; S.integer 2 ]) ]
       ~slots:[ (slot_of "head", slot_ok) ]
       ~store:None
   with
  | Ok _ ->
      Alcotest.(check int)
        "discovery received 2 input records" 2 !disc_rec_count
  | Error _ -> Alcotest.fail "discovery with input records must succeed");
  let slot_lim =
    Source_slot.make
      ~read:(fun _ ->
        Error
          (Run_fault.Resource_limit
             { limit = "file descriptors"; where = "slot" }))
      ~paths:(fun () ->
        Error
          (Run_fault.Resource_limit
             { limit = "file descriptors"; where = "slot" }))
  in
  match
    Fake_run.run dg
      ~sources:[ (s_in, []) ]
      ~slots:[ (slot_of "head", slot_lim) ]
      ~store:None
  with
  | Error (Run_fault.Resource_limit _) -> ()
  | _ -> Alcotest.fail "discovery slot Resource_limit must propagate"

(* @verifies dataflow#start-no-node-processes@r1
   Verifies that transform, discovery, and byte-reader nodes run inside the
   current process with the same PID and without spawning external processes. *)
let test_start_no_node_processes () =
  let my_pid = Unix.getpid () in
  let pids = ref [] in
  let s_paths = stream_name_of "paths" in
  let s_ri = stream_name_of "ri" in
  let s_fc = stream_name_of "fc" in
  let disc =
    Node.discovery
      (module struct
        type state = unit

        let descriptor =
          nd_of ~name:"disc" ~role:Node_descriptor.Host_reader ~out:[ "paths" ]
            ()

        let init () =
          pids := Unix.getpid () :: !pids;
          Ok ()

        let on_record () ~stream:_ _ ~emit:_ = Ok ()

        let finish () ~paths:_ ~emit =
          pids := Unix.getpid () :: !pids;
          emit s_paths (Record.json (S.string "a.md"));
          Ok ()
      end)
  in
  let sel =
    Node.transform
      (module struct
        type state = unit

        let descriptor =
          nd_of ~name:"sel" ~role:Node_descriptor.Transform ~req:[ "paths" ]
            ~out:[ "ri" ] ()

        let init () =
          pids := Unix.getpid () :: !pids;
          Ok ()

        let on_record () ~stream:_ _ ~emit =
          pids := Unix.getpid () :: !pids;
          emit s_ri
            (Record.read_intent ~source:(slot_of "work") (path_of "a.md"));
          Ok ()

        let finish () ~emit:_ =
          pids := Unix.getpid () :: !pids;
          Ok ()
      end)
  in
  let br =
    Node.byte_reader
      (nd_of ~name:"br" ~role:Node_descriptor.Host_reader ~req:[ "ri" ]
         ~out:[ "fc" ] ())
  in
  let g =
    match
      Graph.make
        ~streams:
          [
            (s_paths, Stream_kind.Json_value);
            (s_ri, Stream_kind.Read_intent);
            (s_fc, Stream_kind.File_content);
          ]
        ~sources:[] [ disc; sel; br ]
    with
    | Ok g -> g
    | Error _ -> Alcotest.fail "in-process graph must be valid"
  in
  let slot =
    Source_slot.make
      ~read:(fun _ ->
        pids := Unix.getpid () :: !pids;
        Ok (Record.Found "hi"))
      ~paths:(fun () ->
        pids := Unix.getpid () :: !pids;
        Ok [ path_of "a.md" ])
  in
  match
    Fake_run.run g ~sources:[] ~slots:[ (slot_of "work", slot) ] ~store:None
  with
  | Error _ -> Alcotest.fail "in-process run failed"
  | Ok _ ->
      Alcotest.(check bool) "all callbacks ran" true (List.length !pids = 7);
      Alcotest.(check bool)
        "every callback ran in current PID" true
        (List.for_all (Int.equal my_pid) !pids)

let tests =
  S.covers "dataflow" dataflow_set vector_groups
  :: S.tests "dataflow" vector_groups
  @ [
      Alcotest.test_case "names and kinds" `Quick
        test_names_kinds_and_json_build;
      prop_names_match_grammar;
      Alcotest.test_case "all eight record kinds, envelopes, reports, intents"
        `Quick test_records_unit;
      prop_record_decoder_total;
      prop_record_roundtrip;
      Alcotest.test_case
        "Graph_descriptor rules, priority, bipartite acyclicity" `Quick
        test_graph_descriptor_unit;
      prop_graph_descriptor_dag_and_cycle;
      Alcotest.test_case "Confinement predicates across core and extension"
        `Quick test_confinement_unit;
      prop_finding_sink_order_independent;
      Alcotest.test_case "Graph.make refuses each descriptor error" `Quick
        test_graph_make_errors;
      Alcotest.test_case "Graph.make shape validation" `Quick
        test_graph_make_shapes;
      Alcotest.test_case "Run deep chain and large fan-out on small stack"
        `Quick test_run_deep_chain_and_large_fanout;
      Alcotest.test_case
        "Run diamond finish order, empty inputs, and active-streams delivery"
        `Quick test_run_diamond_empty_and_active_streams;
      Alcotest.test_case
        "Run Byte_reader slot check before lookup, dedup, and Discovery" `Quick
        test_run_byte_reader_and_discovery;
      Alcotest.test_case
        "Run pre-run faults, emit confinement, allocation, cleanup, apply stop"
        `Quick test_run_faults_alloc_and_cleanup;
      Alcotest.test_case
        "Store_write_sink limits, apply order, Run store integration, node \
         faults"
        `Quick test_run_store_limits_and_node_faults;
      Alcotest.test_case "Store_write_sink POSIX 0555 and symlink safety" `Quick
        test_store_write_sink_posix_safety;
      Alcotest.test_case "Source_slot.directory_tree POSIX integration" `Quick
        test_source_slot_directory_tree_posix;
      Alcotest.test_case "Source_slot.Make maps system faults" `Quick
        test_source_slot_system_faults;
      Alcotest.test_case "Run read error after store-write emissions" `Quick
        test_run_read_error_after_store_writes;
      Alcotest.test_case "Run bills allocations to each node" `Quick
        test_run_allocation_attribution;
      Alcotest.test_case "Store_write_sink refusal texts" `Quick
        test_store_write_sink_refusal_texts;
      Alcotest.test_case "Run executes all nodes in process" `Quick
        test_start_no_node_processes;
    ]
