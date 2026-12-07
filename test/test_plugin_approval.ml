(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings
open Sinter_dataflow
open Sinter_plugin_approval
module Kw = Sinter_identifiers.Kind_word
module Path = Sinter_paths.Path
module Hash = Sinter_hashes.Hash
module Json = Sinter_json
module Store = Sinter_object_store.Store
module Store_checks = Sinter_object_store.Store_checks
module Store_fs = Sinter_file_read.Store_fs
module Gen = QCheck2.Gen
module Posix_run = Run.Make (Store_fs.Posix)

let property ?(count = 200) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> Alcotest.failf "invalid UTF-8 text: %S" s

let unwrap_some msg = function
  | Some x -> x
  | None -> Alcotest.failf "expected Some: %s" msg

let unwrap_ok msg = function
  | Ok x -> x
  | Error _ -> Alcotest.failf "expected Ok: %s" msg

let slot s = unwrap_some ("slot " ^ s) (Slot_name.of_text (text s))
let path s = unwrap_ok ("path " ^ s) (Path.of_text (text s))
let subject_of s = unwrap_ok ("subject " ^ s) (Subject.of_text (text s))
let cid s = unwrap_some ("content ID " ^ s) (Content_id.of_string s)
let stream s = unwrap_some ("stream " ^ s) (Stream_name.of_string s)
let node_name s = unwrap_some ("node " ^ s) (Node_name.of_string s)

let loc_span file_path ~line ~col ~end_col =
  unwrap_ok "location"
    (Location.of_positions (path file_path)
       ~start:{ Lines.line; column = col }
       ~after:{ Lines.line; column = end_col })

let jstr s = Json.string (text s)
let jint n = unwrap_some "json int" (Json.integer n)
let jbool = Json.boolean
let jarr = Json.array

let jobj pairs =
  unwrap_some "json object"
    (Json.object_ (List.map (fun (k, v) -> (text k, v)) pairs))

let decl_obj ?(deprecated = false) ?(items = []) ?(citations = []) ?label kind
    name body =
  unwrap_some ("declared_item " ^ name)
    (Object.declared_item ~kind ~name:(text name) ~label:(Option.map text label)
       ~text:(text body) ~deprecated ~items ~citations)

let approval_obj ?subject ?ts ?(revises = []) by judges =
  unwrap_some "approval"
    (Object.approval ~by:(text by) ~judges ~revises
       ?subject:(Option.map text subject) ?ts:(Option.map text ts) ())

let decline_obj ?reason ?subject ?ts ?(revises = []) by judges =
  unwrap_some "decline"
    (Object.decline ~by:(text by) ~judges ~revises
       ?reason:(Option.map text reason) ?subject:(Option.map text subject)
       ?ts:(Option.map text ts) ())

let void_obj ?ts ?(revises = []) by reason withdraws =
  unwrap_some "void"
    (Object.void ~by:(text by) ~reason:(text reason) ~withdraws ~revises
       ?ts:(Option.map text ts) ())

let ext_record_obj ?(edges = []) kind_str =
  let base = [ ("kind", jstr kind_str); ("v", jint 1) ] in
  let members =
    match edges with
    | [] -> base
    | es ->
        let sorted = List.sort Edge.compare es in
        ("edges", jarr (List.map Edge.to_json sorted)) :: base
  in
  unwrap_some ("ext record " ^ kind_str) (Object.of_json (jobj members))

let assert_invalid_arg msg f =
  match f () with
  | exception Invalid_argument _ -> ()
  | _ -> Alcotest.failf "expected Invalid_argument: %s" msg

let assert_invalid_input msg = function
  | Error (Run_fault.Invalid_input _) -> ()
  | Error _ -> Alcotest.failf "expected Run_fault.Invalid_input: %s" msg
  | Ok _ -> Alcotest.failf "expected Error Invalid_input, got Ok: %s" msg

let kinds_of_strings ss =
  unwrap_some "approval kinds" (Approval_kinds.of_strings ss)

let finding_class_str f =
  Text.encode (Class_slug.to_text (Finding_parts.class_slug f))

let finding_subject_str f =
  Text.encode (Subject.to_text (Finding_parts.subject f))

let parse_subject_text raw =
  match String.index_opt raw ':' with
  | None -> Alcotest.failf "subject text has no colon: %S" raw
  | Some idx ->
      let kind_s = String.sub raw 0 idx in
      let name_s = String.sub raw (idx + 1) (String.length raw - idx - 1) in
      let kind = unwrap_some ("kind word " ^ kind_s) (Kw.of_string kind_s) in
      (kind, text name_s)

let cid_of_subject_and_hash subject_str hash_str =
  let kind, _ = parse_subject_text subject_str in
  let hash = unwrap_some ("hash " ^ hash_str) (Hash.validate hash_str) in
  Content_id.of_hash (Object_kind.core (Object_kind.of_kind_word kind)) hash

let declared_record_json ~tree ~file ?(line = 1) ?(col = 1) ?(end_col = 20)
    ?design ?design_id ?spec ?spec_id obj =
  match Object.view obj with
  | Object.Declared_item { kind; name; deprecated; _ } ->
      let slug_owner =
        match (kind, design_id) with
        | Kw.Design, _ -> true
        | Kw.Spec, None -> true
        | _ -> false
      in
      let fields =
        [
          ("tree", jstr tree);
          ("kind", jstr (Kw.to_string kind));
          ("name", Json.string name);
          ("file", jstr file);
          ("at", jobj [ ("line", jint line); ("column", jint col) ]);
          ("after", jobj [ ("line", jint line); ("column", jint end_col) ]);
          ("declaration-span", jobj [ ("from", jint 0); ("to", jint 10) ]);
          ("content-id", Content_id.to_json (Object.content_id obj));
          ("content-hash", jstr (Object.content_hash obj :> string));
          ("object", Object.json obj);
          ("deprecated", jbool deprecated);
          ("slug-owner", jbool slug_owner);
        ]
        @ (match design with Some d -> [ ("design", jstr d) ] | None -> [])
        @ (match design_id with
          | Some id -> [ ("design-id", Content_id.to_json id) ]
          | None -> [])
        @ (match spec with
          | Some s -> [ ("specification", jstr s) ]
          | None -> [])
        @
        match spec_id with
        | Some id -> [ ("specification-id", Content_id.to_json id) ]
        | None -> []
      in
      jobj fields
  | _ -> Alcotest.fail "declared_record_json requires a declared-item object"

let edge_record_json ~tree ~kind ~file ?(line = 1) ?(col = 1) ?(end_col = 15)
    ~fits ~source_kind ?source_id ~cited_kind ?cited_id ?cited_item_kind
    ~subject ~target_cid () =
  let kind_str =
    match kind with
    | Citation.Cites -> "cites"
    | Citation.Satisfies -> "satisfies"
    | Citation.Verifies -> "verifies"
    | Citation.Refines -> "refines"
    | Citation.Supersedes -> "supersedes"
  in
  let fields =
    [
      ("tree", jstr tree);
      ("kind", jstr kind_str);
      ("file", jstr file);
      ("at", jobj [ ("line", jint line); ("column", jint col) ]);
      ("after", jobj [ ("line", jint line); ("column", jint end_col) ]);
      ("span", jobj [ ("from", jint 0); ("to", jint 10) ]);
      ("to", Content_id.to_json target_cid);
      ("fits", jbool fits);
      ("source-kind", jstr source_kind);
      ("cited-kind", jstr cited_kind);
      ("subject", jstr subject);
    ]
    @ (match source_id with
      | Some id -> [ ("source-id", Content_id.to_json id) ]
      | None -> [])
    @ (match cited_id with
      | Some id -> [ ("cited-id", Content_id.to_json id) ]
      | None -> [])
    @
    match cited_item_kind with
    | Some k -> [ ("cited-item-kind", jstr (Kw.to_string k)) ]
    | None -> []
  in
  jobj fields

let envelope_json ?tree obj =
  let env =
    match tree with
    | None -> Object_envelope.make obj
    | Some s -> Object_envelope.make ~tree:(slot s) obj
  in
  Object_envelope.to_json env

let pass_through_findings_node () =
  let raw_stream = stream "raw-findings" in
  let desc =
    unwrap_some "pass-through descriptor"
      (Node_descriptor.make
         ~name:(node_name "forward-findings")
         ~role:Node_descriptor.Transform ~required_inputs:[ raw_stream ]
         ~optional_inputs:[] ~outputs:[ Stream_name.finding ])
  in
  Node.transform
    (module struct
      type state = unit

      let descriptor = desc
      let init () = Ok ()

      let on_record () ~stream:_ record ~emit =
        emit Stream_name.finding record;
        Ok ()

      let finish () ~emit:_ = Ok ()
    end)

let collector_node ~name ~inputs collected =
  let desc =
    unwrap_some ("collector " ^ name)
      (Node_descriptor.make ~name:(node_name name)
         ~role:Node_descriptor.Transform ~required_inputs:inputs
         ~optional_inputs:[] ~outputs:[])
  in
  Node.transform
    (module struct
      type state = unit

      let descriptor = desc
      let init () = Ok ()

      let on_record () ~stream record ~emit:_ =
        collected := (Stream_name.to_string stream, record) :: !collected;
        Ok ()

      let finish () ~emit:_ = Ok ()
    end)

let assert_invalid_arg_msg msg expected f =
  match f () with
  | exception Invalid_argument got -> Alcotest.(check string) msg expected got
  | _ -> Alcotest.failf "expected Invalid_argument: %s" msg

let json_fields = function
  | Json.Object members -> List.map (fun (k, v) -> (Text.encode k, v)) members
  | _ -> Alcotest.fail "expected a JSON object"

let set_member key value j =
  jobj ((key, value) :: List.filter (fun (k, _) -> k <> key) (json_fields j))

let drop_member key j =
  jobj (List.filter (fun (k, _) -> k <> key) (json_fields j))

let state_json ?(tree = "head") obj own state =
  match Object.view obj with
  | Object.Declared_item { kind; name; _ } ->
      Approval_state.Record.to_json
        {
          Approval_state.Record.tree;
          content_id = Object.content_id obj;
          kind;
          name;
          own_state = own;
          state;
        }
  | _ -> Alcotest.fail "state_json requires a declared-item object"

let retirement_json ?(tree = "head") obj in_force =
  match Object.view obj with
  | Object.Declared_item { kind; name; _ } ->
      Retirement.Record.to_json
        (Retirement.Record.Item
           {
             tree;
             content_id = Object.content_id obj;
             kind;
             name;
             state = Approval_state.Neither;
             deprecated = false;
             in_force;
           })
  | _ -> Alcotest.fail "retirement_json requires a declared-item object"

let pin_id name label =
  Object.content_id
    (unwrap_some "pin" (Object.pin ~name:(text name) ~label:(text label)))

let run_states_node kinds ~trees ~decls ~objs =
  let collected = ref [] in
  let g =
    unwrap_ok "states graph"
      (Graph.make
         ~streams:
           [
             (stream "declared-items", Stream_kind.Json_value);
             (stream "store-objects", Stream_kind.Canonical_object);
             (stream "approval-states", Stream_kind.Json_value);
             (stream "raw-findings", Stream_kind.Finding);
           ]
         ~sources:[ stream "declared-items"; stream "store-objects" ]
         [
           Subject_states.node kinds ~persons:Persons.unbound ~trees;
           collector_node ~name:"collect-states"
             ~inputs:[ stream "approval-states" ]
             collected;
           pass_through_findings_node ();
         ])
  in
  Result.map
    (fun (outcome : Run.outcome) ->
      ( List.rev_map
          (fun (_, r) ->
            match r with
            | Record.Json j ->
                unwrap_some "approval-states record"
                  (Approval_state.Record.of_json j)
            | _ -> Alcotest.fail "expected a JSON record")
          !collected,
        outcome.findings ))
    (Posix_run.run g
       ~sources:
         [ (stream "declared-items", decls); (stream "store-objects", objs) ]
       ~slots:[] ~store:None)

let run_findings_node kinds ~trees ~decls ~edges ~states ~retirements =
  let g =
    unwrap_ok "findings graph"
      (Graph.make
         ~streams:
           [
             (stream "declared-items", Stream_kind.Json_value);
             (stream "edges", Stream_kind.Json_value);
             (stream "approval-states", Stream_kind.Json_value);
             (stream "retirement", Stream_kind.Json_value);
             (stream "raw-findings", Stream_kind.Finding);
           ]
         ~sources:
           [
             stream "declared-items";
             stream "edges";
             stream "approval-states";
             stream "retirement";
           ]
         [ Approval_findings.node kinds ~trees; pass_through_findings_node () ])
  in
  Result.map
    (fun (outcome : Run.outcome) -> outcome.findings)
    (Posix_run.run g
       ~sources:
         [
           (stream "declared-items", decls);
           (stream "edges", edges);
           (stream "approval-states", states);
           (stream "retirement", retirements);
         ]
       ~slots:[] ~store:None)

let class_subject_pairs findings =
  List.map (fun f -> (finding_class_str f, finding_subject_str f)) findings

let find_finding findings cls subj =
  unwrap_some
    (cls ^ " finding of " ^ subj)
    (List.find_opt
       (fun f -> finding_class_str f = cls && finding_subject_str f = subj)
       findings)

let check_location msg expected f =
  Alcotest.(check bool)
    msg true
    (Option.equal Location.equal expected (Finding_parts.location f))

module Id_map = Map.Make (Content_id)

type retirement_input = {
  ri_tree : string;
  ri_id : Content_id.t;
  ri_kind : Kw.t;
  ri_name : Text.t;
  ri_file : string;
  ri_line : int;
  ri_column : int;
  ri_object : Object.t;
  ri_design : Content_id.t option;
  ri_spec : Content_id.t option;
}

let json_member key = function
  | Json.Object members ->
      List.find_map
        (fun (k, v) -> if Text.encode k = key then Some v else None)
        members
  | _ -> None

let json_text key j =
  match json_member key j with Some (Json.String t) -> Some t | _ -> None

let json_int key j =
  match json_member key j with Some (Json.Integer n) -> Some n | _ -> None

let json_cid key j =
  Option.bind (json_text key j) (fun t -> Content_id.of_string (Text.encode t))

let retirement_fault detail =
  Run_fault.Invalid_input { what = "compute-retirement"; detail }

let decode_retirement_input = function
  | Record.Json j -> (
      let ( let* ) = Option.bind in
      let decoded =
        let* tree = json_text "tree" j in
        let* id = json_cid "content-id" j in
        let* kind =
          Option.bind (json_text "kind" j) (fun t ->
              Kw.of_string (Text.encode t))
        in
        let* name = json_text "name" j in
        let* file = json_text "file" j in
        let* at = json_member "at" j in
        let* line = json_int "line" at in
        let* column = json_int "column" at in
        let* obj = Option.bind (json_member "object" j) Object.of_json in
        Some
          {
            ri_tree = Text.encode tree;
            ri_id = id;
            ri_kind = kind;
            ri_name = name;
            ri_file = Text.encode file;
            ri_line = line;
            ri_column = column;
            ri_object = obj;
            ri_design = json_cid "design-id" j;
            ri_spec = json_cid "specification-id" j;
          }
      in
      match decoded with
      | Some d -> Ok d
      | None -> Error (retirement_fault "a declared-items record is not valid"))
  | _ -> Error (retirement_fault "expected a JSON record")

let retirement_input_order a b =
  match Content_id.compare a.ri_id b.ri_id with
  | 0 ->
      compare
        (a.ri_file, a.ri_line, a.ri_column)
        (b.ri_file, b.ri_line, b.ri_column)
  | c -> c

let compute_retirement_node ~trees =
  let declared_stream = stream "declared-items" in
  let edges_stream = stream "edges" in
  let states_stream = stream "approval-states" in
  let retirement_stream = stream "retirement" in
  let desc =
    unwrap_some "compute-retirement descriptor"
      (Node_descriptor.make
         ~name:(node_name "compute-retirement")
         ~role:Node_descriptor.Transform
         ~required_inputs:[ declared_stream; edges_stream; states_stream ]
         ~optional_inputs:[] ~outputs:[ retirement_stream ])
  in
  let decode_supersedes_edge = function
    | Record.Json j -> (
        match
          ( json_text "kind" j,
            json_text "source-kind" j,
            json_text "cited-kind" j )
        with
        | Some kind, Some source_kind, Some cited_kind
          when Text.encode kind = "supersedes"
               && Text.encode source_kind = "declared"
               && Text.encode cited_kind = "declared" -> (
            match
              (json_text "tree" j, json_cid "source-id" j, json_cid "cited-id" j)
            with
            | Some tree, Some s, Some c -> Ok (Some (Text.encode tree, s, c))
            | _ -> Error (retirement_fault "a supersedes edge is not valid"))
        | Some _, Some _, Some _ -> Ok None
        | _ -> Error (retirement_fault "an edges record is not valid"))
    | _ -> Error (retirement_fault "expected a JSON record")
  in
  Node.transform
    (module struct
      type state = {
        decls : retirement_input list;
        edges : (string * Content_id.t * Content_id.t) list;
        states : Approval_state.Record.t list;
      }

      let descriptor = desc
      let init () = Ok { decls = []; edges = []; states = [] }

      let on_record st ~stream record ~emit:_ =
        match Stream_name.to_string stream with
        | "declared-items" ->
            Result.map
              (fun d -> { st with decls = d :: st.decls })
              (decode_retirement_input record)
        | "edges" ->
            Result.map
              (function
                | Some e -> { st with edges = e :: st.edges } | None -> st)
              (decode_supersedes_edge record)
        | "approval-states" -> (
            match record with
            | Record.Json j -> (
                match Approval_state.Record.of_json j with
                | Some r -> Ok { st with states = r :: st.states }
                | None ->
                    Error
                      (retirement_fault "an approval-states record is not valid")
                )
            | _ -> Error (retirement_fault "expected a JSON record"))
        | _ -> Ok st

      let finish st ~emit =
        List.fold_left
          (fun acc tree_slot ->
            match acc with
            | Error _ -> acc
            | Ok () -> (
                let tree_str = Text.encode (Slot_name.to_text tree_slot) in
                let decls =
                  st.decls
                  |> List.filter (fun d -> String.equal d.ri_tree tree_str)
                  |> List.sort retirement_input_order
                  |> Array.of_list
                in
                let first =
                  Array.fold_right
                    (fun d (i, map) -> (i - 1, Id_map.add d.ri_id i map))
                    decls
                    (Array.length decls - 1, Id_map.empty)
                  |> snd
                in
                let pos id = Id_map.find_opt id first in
                let tree_items_list =
                  Array.to_list
                    (Array.map
                       (fun d ->
                         {
                           Tree_items.object_ = d.ri_object;
                           design = Option.bind d.ri_design pos;
                           specification = Option.bind d.ri_spec pos;
                         })
                       decls)
                in
                match Tree_items.make tree_items_list with
                | None -> Error (retirement_fault "invalid tree containment")
                | Some tree_items ->
                    let state_by_id =
                      List.fold_left
                        (fun map (r : Approval_state.Record.t) ->
                          if String.equal r.tree tree_str then
                            Id_map.add r.content_id r.state map
                          else map)
                        Id_map.empty st.states
                    in
                    let state_at i =
                      Option.value ~default:Approval_state.Approved
                        (Id_map.find_opt decls.(i).ri_id state_by_id)
                    in
                    let supersedes =
                      List.filter_map
                        (fun (t, s, c) ->
                          if not (String.equal t tree_str) then None
                          else
                            match (pos s, pos c) with
                            | Some si, Some ci -> Some (si, ci)
                            | _ -> None)
                        st.edges
                    in
                    let ret =
                      Retirement.compute tree_items
                        ~approved:(fun i ->
                          state_at i = Approval_state.Approved)
                        ~supersedes
                    in
                    Array.iteri
                      (fun i d ->
                        let status = Retirement.status ret i in
                        let rec_val =
                          Retirement.Record.Item
                            {
                              tree = tree_str;
                              content_id = d.ri_id;
                              kind = d.ri_kind;
                              name = d.ri_name;
                              state = state_at i;
                              deprecated = status.deprecated_effective;
                              in_force = status.in_force;
                            }
                        in
                        emit retirement_stream
                          (Record.json (Retirement.Record.to_json rec_val)))
                      decls;
                    List.iter
                      (fun (si, ci) ->
                        let rec_val =
                          Retirement.Record.Effective_supersedes
                            {
                              tree = tree_str;
                              source_id = decls.(si).ri_id;
                              cited_id = decls.(ci).ri_id;
                            }
                        in
                        emit retirement_stream
                          (Record.json (Retirement.Record.to_json rec_val)))
                      (Retirement.effective ret);
                    Ok ()))
          (Ok ()) trees
    end)

let approval_vectors = Set_vectors.read "approval"

let parse_vector_objects key input =
  match Set_vectors.member_opt key input with
  | None -> []
  | Some v ->
      List.map
        (fun item ->
          unwrap_some ("vector object in " ^ key) (Object.of_json item))
        (Set_vectors.elements v)

let parse_vector_persons input =
  match Set_vectors.member_opt "persons" input with
  | None -> Persons.unbound
  | Some v ->
      Persons.listed (List.map Set_vectors.to_text (Set_vectors.elements v))

let check_vector_finding_invariants ~tree f =
  Alcotest.(check (option string))
    "finding tree matches slot"
    (Some (Text.encode (Slot_name.to_text tree)))
    (Option.map
       (fun s -> Text.encode (Slot_name.to_text s))
       (Finding_parts.tree f));
  Alcotest.(check bool) "finding has no mark" true (Finding_parts.mark f = None);
  Alcotest.(check bool)
    "finding has no related messages" true
    (Finding_parts.related f = []);
  Alcotest.(check bool) "finding is not ackable" false (Finding_parts.ackable f)

(* @verifies approval#{acceptance-vector@r1, give-judgment-acceptance@r1, persons@r1}
   Each vector supplies canonical judgments, optional voids, and an optional
   persons binding; the test evaluates Statements and asserts
   Judgments.acceptance matches every expected boolean under both forward and
   reversed object order. *)
let acceptance_group =
  Set_vectors.group approval_vectors ~name:"acceptance"
    ~form:"#acceptance-vector@r1" (fun vector ->
      let judgments = parse_vector_objects "judgments" vector.input in
      let voids = parse_vector_objects "voids" vector.input in
      let persons = parse_vector_persons vector.input in
      let objects = judgments @ voids in
      let statements = Statements.evaluate ~persons ~objects ~base:None in
      let statements_rev =
        Statements.evaluate ~persons ~objects:(List.rev objects) ~base:None
      in
      let accepted =
        List.map
          (fun j ->
            let a = Judgments.acceptance statements j in
            let a_rev = Judgments.acceptance statements_rev j in
            Alcotest.(check bool)
              "acceptance does not depend on object arrival order" true
              (a = a_rev);
            match a with
            | Judgments.Accepted -> Json.boolean true
            | Judgments.Not_accepted -> Json.boolean false)
          judgments
      in
      {
        Set_vectors.result = None;
        values = Set_vectors.object_ [ ("accepted", Json.array accepted) ];
      })

(* @verifies approval#{checks-vector@r1, give-judgment-check-findings@r1, persons@r1}
   Each vector supplies canonical judgments, optional voids, and an optional
   persons binding; the test runs Judgments.check_findings and checks that
   the emitted unaccepted-statement and statement-conflict findings match the
   vector subjects, ordering, locations, and finding-part invariants. *)
let checks_group =
  Set_vectors.group approval_vectors ~name:"checks" ~form:"#checks-vector@r1"
    (fun vector ->
      let judgments = parse_vector_objects "judgments" vector.input in
      let voids = parse_vector_objects "voids" vector.input in
      let persons = parse_vector_persons vector.input in
      let objects = judgments @ voids in
      let statements = Statements.evaluate ~persons ~objects ~base:None in
      let head = slot "head" in
      let findings = Judgments.check_findings ~tree:head statements ~objects in
      let conflicts = ref [] in
      let unaccepted = ref [] in
      List.iter
        (fun f ->
          check_vector_finding_invariants ~tree:head f;
          let subj = finding_subject_str f in
          match finding_class_str f with
          | "statement-conflict" ->
              Alcotest.(check bool)
                "statement-conflict has no location" true
                (Finding_parts.location f = None);
              conflicts := Set_vectors.string subj :: !conflicts
          | "unaccepted-statement" ->
              let expected_path = Content_id.object_path_string (cid subj) in
              let actual_loc =
                Option.map
                  (fun l -> Text.encode (Path.to_text (Location.path l)))
                  (Finding_parts.location f)
              in
              Alcotest.(check (option string))
                "unaccepted-statement locates the object file"
                (Some expected_path) actual_loc;
              unaccepted := Set_vectors.string subj :: !unaccepted
          | other -> Alcotest.failf "unexpected finding class: %s" other)
        findings;
      {
        Set_vectors.result = None;
        values =
          Set_vectors.object_
            [
              ("conflicts", Json.array (List.rev !conflicts));
              ("unaccepted", Json.array (List.rev !unaccepted));
            ];
      })

(* @verifies approval#{states-vector@r1, give-subject-states@r1, approval-kinds@r1, persons@r1}
   Each vector supplies an approval-kinds binding, a queried subject with its
   content hash, optional held items, judgments, optional voids, and optional
   persons; the test checks both Subject_states.compute and
   Subject_states.own with Subject_states.conjoin against the expected
   declared-item approval state. *)
let states_group =
  Set_vectors.group approval_vectors ~name:"states" ~form:"#states-vector@r1"
    (fun vector ->
      let binding_strings =
        List.map
          (fun v -> Text.encode (Set_vectors.to_text v))
          (Set_vectors.elements (Set_vectors.member "binding" vector.input))
      in
      let kinds = kinds_of_strings binding_strings in
      let subj_str =
        Text.encode
          (Set_vectors.to_text (Set_vectors.member "subject" vector.input))
      in
      let hash_str =
        Text.encode
          (Set_vectors.to_text (Set_vectors.member "hash" vector.input))
      in
      let root_kind, _ = parse_subject_text subj_str in
      let root_cid = cid_of_subject_and_hash subj_str hash_str in
      let held_entries =
        match Set_vectors.member_opt "held" vector.input with
        | None -> []
        | Some v ->
            List.map
              (fun entry ->
                let h_subj =
                  Text.encode
                    (Set_vectors.to_text (Set_vectors.member "subject" entry))
                in
                let h_hash =
                  Text.encode
                    (Set_vectors.to_text (Set_vectors.member "hash" entry))
                in
                cid_of_subject_and_hash h_subj h_hash)
              (Set_vectors.elements v)
      in
      let judgments = parse_vector_objects "judgments" vector.input in
      let voids = parse_vector_objects "voids" vector.input in
      let persons = parse_vector_persons vector.input in
      let statements =
        Statements.evaluate ~persons ~objects:(judgments @ voids) ~base:None
      in
      let root_item =
        {
          Subject_states.content_id = root_cid;
          design = None;
          specification = None;
        }
      in
      let held_items =
        List.map
          (fun h_cid ->
            match root_kind with
            | Kw.Design ->
                {
                  Subject_states.content_id = h_cid;
                  design = Some 0;
                  specification = None;
                }
            | Kw.Spec ->
                {
                  Subject_states.content_id = h_cid;
                  design = None;
                  specification = Some 0;
                }
            | _ ->
                Alcotest.fail
                  "states vector has held items on non-container subject")
          held_entries
      in
      let items = Array.of_list (root_item :: held_items) in
      let computed = Subject_states.compute kinds statements items in
      let direct_own = Subject_states.own kinds statements root_cid in
      let direct_state =
        Subject_states.conjoin root_kind ~own:direct_own
          ~held:(List.map (Subject_states.own kinds statements) held_entries)
      in
      Alcotest.(check string)
        "compute matches own + conjoin"
        (Approval_state.to_string direct_state)
        (Approval_state.to_string computed.(0).state);
      Alcotest.(check string)
        "compute own matches direct own"
        (Approval_state.to_string direct_own)
        (Approval_state.to_string computed.(0).own);
      {
        Set_vectors.result = Some (Approval_state.to_string computed.(0).state);
        values = Set_vectors.object_ [];
      })

(* @verifies approval#{findings-vector@r1, give-approval-findings@r1, approval-kinds@r1}
   Each vector supplies an approval-kinds binding, subjects with states and
   containment, and tree edges; the test runs Approval_findings.compute and
   checks every returned awaiting-approval, declined, and unapproved-req
   finding. *)
let findings_group =
  Set_vectors.group approval_vectors ~name:"findings"
    ~form:"#findings-vector@r1" (fun vector ->
      let binding_strings =
        List.map
          (fun v -> Text.encode (Set_vectors.to_text v))
          (Set_vectors.elements (Set_vectors.member "binding" vector.input))
      in
      let kinds = kinds_of_strings binding_strings in
      let subjects =
        Array.of_list
          (List.map
             (fun entry ->
               let subj_str =
                 Text.encode
                   (Set_vectors.to_text (Set_vectors.member "subject" entry))
               in
               let kind, name = parse_subject_text subj_str in
               let state_str =
                 Text.encode
                   (Set_vectors.to_text (Set_vectors.member "state" entry))
               in
               let own_state =
                 unwrap_some ("state " ^ state_str)
                   (Approval_state.of_string state_str)
               in
               let in_force =
                 match Set_vectors.member "in-force" entry with
                 | Json.Boolean b -> b
                 | _ -> Alcotest.fail "in-force must be boolean"
               in
               let specification =
                 Option.map
                   (fun v -> Set_vectors.to_int v - 1)
                   (Set_vectors.member_opt "spec" entry)
               in
               let design =
                 Option.map
                   (fun v -> Set_vectors.to_int v - 1)
                   (Set_vectors.member_opt "design" entry)
               in
               {
                 Approval_findings.kind;
                 name;
                 own_state;
                 in_force;
                 specification;
                 design;
                 location = None;
               })
             (Set_vectors.elements (Set_vectors.member "subjects" vector.input)))
      in
      let edges =
        List.map
          (fun entry ->
            let kind_str =
              Text.encode
                (Set_vectors.to_text (Set_vectors.member "kind" entry))
            in
            let edge_kind =
              unwrap_some ("edge kind " ^ kind_str)
                (Edge.kind_of_string kind_str)
            in
            let kind =
              unwrap_some
                ("citation kind " ^ kind_str)
                (Citation.of_edge_kind edge_kind)
            in
            let fits =
              match Set_vectors.member "fits" entry with
              | Json.Boolean b -> b
              | _ -> Alcotest.fail "fits must be boolean"
            in
            let at_str =
              Text.encode (Set_vectors.to_text (Set_vectors.member "at" entry))
            in
            let subject = subject_of at_str in
            let cited =
              Option.map
                (fun v -> Set_vectors.to_int v - 1)
                (Set_vectors.member_opt "cited" entry)
            in
            { Approval_findings.kind; fits; subject; cited; location = None })
          (Set_vectors.elements (Set_vectors.member "edges" vector.input))
      in
      let head = slot "head" in
      let findings =
        Approval_findings.compute ~tree:head kinds subjects edges
      in
      let awaiting = ref [] in
      let declined = ref [] in
      let unapproved = ref [] in
      List.iter
        (fun f ->
          check_vector_finding_invariants ~tree:head f;
          let s = Set_vectors.string (finding_subject_str f) in
          match finding_class_str f with
          | "awaiting-approval" -> awaiting := s :: !awaiting
          | "declined" -> declined := s :: !declined
          | "unapproved-req" -> unapproved := s :: !unapproved
          | other -> Alcotest.failf "unexpected finding class: %s" other)
        findings;
      {
        Set_vectors.result = None;
        values =
          Set_vectors.object_
            [
              ( "findings",
                Set_vectors.object_
                  [
                    ("awaiting-approval", Json.array (List.rev !awaiting));
                    ("declined", Json.array (List.rev !declined));
                    ("unapproved-req", Json.array (List.rev !unapproved));
                  ] );
            ];
      })

let approval_vector_groups =
  [ acceptance_group; checks_group; states_group; findings_group ]

(* @verifies approval#approval-kinds@r1
   The test checks Approval_kinds constructors, deduplication, empty binding,
   rejection of non-kind words, membership queries, and code-point ordering
   of kind words. *)
let test_approval_kinds_unit () =
  let empty = Approval_kinds.of_kind_words [] in
  Alcotest.(check (list string))
    "empty binding yields no kind words" []
    (List.map Kw.to_string (Approval_kinds.to_kind_words empty));
  List.iter
    (fun k ->
      Alcotest.(check bool)
        ("empty binding needs no approval for " ^ Kw.to_string k)
        false
        (Approval_kinds.needs_approval empty k))
    Kw.all;
  let dup =
    Approval_kinds.of_kind_words [ Kw.Term; Kw.Req; Kw.Spec; Kw.Req; Kw.Term ]
  in
  Alcotest.(check (list string))
    "duplicates collapse in code-point order" [ "req"; "spec"; "term" ]
    (List.map Kw.to_string (Approval_kinds.to_kind_words dup));
  let all_rev = Approval_kinds.of_kind_words (List.rev Kw.all) in
  Alcotest.(check (list string))
    "all seven kinds sort in code-point order"
    [ "atom"; "decision"; "design"; "req"; "schema"; "spec"; "term" ]
    (List.map Kw.to_string (Approval_kinds.to_kind_words all_rev));
  Alcotest.(check (option (list string)))
    "of_strings accepts empty list" (Some [])
    (Option.map
       (fun b -> List.map Kw.to_string (Approval_kinds.to_kind_words b))
       (Approval_kinds.of_strings []));
  Alcotest.(check (option (list string)))
    "of_strings deduplicates and sorts valid kind words"
    (Some [ "design"; "req"; "spec" ])
    (Option.map
       (fun b -> List.map Kw.to_string (Approval_kinds.to_kind_words b))
       (Approval_kinds.of_strings [ "spec"; "req"; "design"; "spec" ]));
  List.iter
    (fun k ->
      let single =
        unwrap_some
          ("single " ^ Kw.to_string k)
          (Approval_kinds.of_strings [ Kw.to_string k ])
      in
      List.iter
        (fun other ->
          Alcotest.(check bool)
            ("single " ^ Kw.to_string k ^ " checks " ^ Kw.to_string other)
            (k = other)
            (Approval_kinds.needs_approval single other))
        Kw.all)
    Kw.all;
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("of_strings rejects " ^ bad)
        true
        (Approval_kinds.of_strings [ "req"; bad ] = None))
    [
      "";
      "REQ";
      "Spec";
      "example";
      "approval";
      "decline";
      "void";
      "name";
      "pin";
      "ext";
      "requirement";
      "acme/req";
      "req ";
      " req";
    ]

let gen_kind_word = Gen.oneof_list Kw.all

(* @verifies approval#approval-kinds@r1
   The test checks that Approval_kinds.of_kind_words and of_strings agree,
   produce strictly sorted duplicate-free code-point lists, preserve
   membership, and reject any list containing a string outside the seven kind
   words. *)
let prop_approval_kinds =
  property ~name:"Approval_kinds round-trip, order, and membership"
    ~print:(fun ws -> String.concat "," (List.map Kw.to_string ws))
    (Gen.list_size (Gen.int_range 0 14) gen_kind_word)
    (fun words ->
      let binding = Approval_kinds.of_kind_words words in
      let from_strings =
        Approval_kinds.of_strings (List.map Kw.to_string words)
      in
      let out = Approval_kinds.to_kind_words binding in
      let out_strings = List.map Kw.to_string out in
      let rec strictly_sorted = function
        | [] | [ _ ] -> true
        | a :: (b :: _ as rest) ->
            Text.compare (text a) (text b) < 0 && strictly_sorted rest
      in
      let membership_ok =
        List.for_all
          (fun k -> Approval_kinds.needs_approval binding k = List.mem k words)
          Kw.all
      in
      let idempotent =
        Approval_kinds.to_kind_words (Approval_kinds.of_kind_words out) = out
      in
      let strings_match =
        match from_strings with
        | Some b -> Approval_kinds.to_kind_words b = out
        | None -> false
      in
      strictly_sorted out_strings
      && membership_ok && idempotent && strings_match)

(* @verifies approval#approval-kinds@r1
   The test checks that Approval_kinds.of_strings returns None whenever an
   input string is not one of the seven declared-item kind words. *)
let prop_approval_kinds_rejects_unknown =
  let gen_bad =
    Gen.oneof_list
      [
        "";
        "REQ";
        "example";
        "approval";
        "decline";
        "void";
        "other";
        "acme/spec";
        "req\n";
      ]
  in
  property ~name:"Approval_kinds.of_strings rejects invalid words"
    ~print:(fun (ws, b) -> String.concat "," ws ^ " + " ^ b)
    (Gen.pair
       (Gen.list_size (Gen.int_range 0 5) (Gen.map Kw.to_string gen_kind_word))
       gen_bad)
    (fun (good, bad) -> Approval_kinds.of_strings (bad :: good) = None)

(* @verifies approval#{give-judgment-acceptance@r1, give-judgment-check-findings@r1, persons@r1}
   The test checks Judgments.acceptance error on non-judgment objects,
   absent-judgment rejection, base-tree void acceptance, persons
   independence, and Judgments.check_findings deduplication, ordering, and
   non-judgment exclusion. *)
let test_judgments_unit () =
  let req1 = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let req2 = decl_obj Kw.Req "billing#fee" ~label:"r1" "Fee." in
  let req1_id = Object.content_id req1 in
  let req2_id = Object.content_id req2 in
  let ex =
    unwrap_some "example"
      (Object.example ~parent_name:(text "billing#limit") ~index:1
         ~text:(text "ex") ~cites:[])
  in
  let nm = unwrap_some "name" (Object.name (text "billing#limit")) in
  let pn =
    unwrap_some "pin"
      (Object.pin ~name:(text "billing#limit") ~label:(text "r1"))
  in
  let xt = unwrap_some "ext" (Object.ext ~external_ref:(text "rfc/5234")) in
  let ext_rec = ext_record_obj "acme/review" in
  let a1 = approval_obj "Ada" req1_id in
  let a1_id = Object.content_id a1 in
  let d1 = decline_obj ~reason:"no" "Bo" req1_id in
  let d1_id = Object.content_id d1 in
  let v1 = void_obj "Cy" "mistake" a1_id in
  let st_empty =
    Statements.evaluate ~persons:Persons.unbound ~objects:[] ~base:None
  in
  List.iter
    (fun non_j ->
      assert_invalid_arg
        ("non-judgment " ^ Object_kind.to_string (Object.kind non_j))
        (fun () -> ignore (Judgments.acceptance st_empty non_j)))
    [ req1; ex; nm; pn; xt; v1; ext_rec ];
  Alcotest.(check bool)
    "judgment absent from evaluated tree is Not_accepted" true
    (Judgments.acceptance st_empty a1 = Judgments.Not_accepted);
  let a_revises_a1 = approval_obj ~revises:[ a1_id ] "Bo" req1_id in
  let a_revises_a1_id = Object.content_id a_revises_a1 in
  let v_matching_base =
    void_obj ~revises:[ a1_id ] "Ada" "retract" a_revises_a1_id
  in
  let v_mismatched_base = void_obj "Ada" "retract" a_revises_a1_id in
  let a_revises_deleted =
    approval_obj ~revises:[ a_revises_a1_id ] "Cy" req1_id
  in
  let st_base_ok =
    Statements.evaluate
      ~persons:(Persons.listed [ text "Ada" ])
      ~objects:[ v_matching_base; a_revises_deleted ]
      ~base:(Some [ a1; a_revises_a1 ])
  in
  Alcotest.(check bool)
    "counting void validated against base tree satisfies revises edge" true
    (Judgments.acceptance st_base_ok a_revises_deleted = Judgments.Accepted);
  let st_base_bad =
    Statements.evaluate
      ~persons:(Persons.listed [ text "Ada" ])
      ~objects:[ v_mismatched_base; a_revises_deleted ]
      ~base:(Some [ a1; a_revises_a1 ])
  in
  Alcotest.(check bool)
    "void missing base object's revises edge does not count" true
    (Judgments.acceptance st_base_bad a_revises_deleted = Judgments.Not_accepted);
  let st_empty_persons =
    Statements.evaluate ~persons:(Persons.listed [])
      ~objects:[ a1; v_matching_base; a_revises_deleted ]
      ~base:(Some [ a1; a_revises_a1 ])
  in
  let st_empty_persons_present =
    Statements.evaluate ~persons:(Persons.listed [])
      ~objects:[ a1; a_revises_a1 ] ~base:None
  in
  Alcotest.(check bool)
    "revising present same-target judgment stays accepted under empty persons"
    true
    (Judgments.acceptance st_empty_persons_present a_revises_a1
    = Judgments.Accepted);
  Alcotest.(check bool)
    "revising absent judgment via void is not accepted under empty persons" true
    (Judgments.acceptance st_empty_persons a_revises_deleted
    = Judgments.Not_accepted);
  let missing_id = cid "approval:00000000000000000000000000000000" in
  let bad_j1 = approval_obj ~revises:[ missing_id ] "Ada" req1_id in
  let bad_j2 = decline_obj ~revises:[ missing_id ] "Bo" req2_id in
  let a_revising_bad =
    approval_obj ~revises:[ Object.content_id bad_j1 ] "Cy" req1_id
  in
  let st_rev_bad =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ bad_j1; a_revising_bad ] ~base:None
  in
  Alcotest.(check bool)
    "revising a present unaccepted judgment of same target is accepted" true
    (Judgments.acceptance st_rev_bad a_revising_bad = Judgments.Accepted);
  let a2 = approval_obj "Ada" req2_id in
  let d2 = decline_obj "Bo" req2_id in
  let bad_void = void_obj ~revises:[ missing_id ] "Ada" "bad" a1_id in
  let objs =
    [ d2; bad_j2; a1; d1; a1; bad_j1; bad_j1; a2; bad_void; ext_rec ]
  in
  let st_all =
    Statements.evaluate ~persons:Persons.unbound ~objects:objs ~base:None
  in
  let head = slot "head" in
  let findings = Judgments.check_findings ~tree:head st_all ~objects:objs in
  let pairs =
    List.map (fun f -> (finding_class_str f, finding_subject_str f)) findings
  in
  let expected_conflicts =
    List.sort String.compare
      [ Content_id.to_string req1_id; Content_id.to_string req2_id ]
    |> List.map (fun s -> ("statement-conflict", s))
  in
  let expected_unaccepted =
    List.sort String.compare
      [
        Content_id.to_string (Object.content_id bad_j1);
        Content_id.to_string (Object.content_id bad_j2);
      ]
    |> List.map (fun s -> ("unaccepted-statement", s))
  in
  Alcotest.(check (list (pair string string)))
    "check_findings deduplicates, orders by class then subject, and omits \
     non-judgments"
    (expected_conflicts @ expected_unaccepted)
    pairs;
  let void_bad_j1 =
    void_obj ~revises:[ missing_id ] "Ada" "retract" (Object.content_id bad_j1)
  in
  let st_withdrawn_unacc =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ bad_j1; void_bad_j1 ] ~base:None
  in
  let f_withdrawn_unacc =
    Judgments.check_findings ~tree:head st_withdrawn_unacc
      ~objects:[ bad_j1; void_bad_j1 ]
  in
  Alcotest.(check (list (pair string string)))
    "withdrawn unaccepted judgment still yields unaccepted-statement"
    [
      ("unaccepted-statement", Content_id.to_string (Object.content_id bad_j1));
    ]
    (List.map
       (fun f -> (finding_class_str f, finding_subject_str f))
       f_withdrawn_unacc);
  Alcotest.(check int)
    "empty objects yields no check findings" 0
    (List.length (Judgments.check_findings ~tree:head st_empty ~objects:[]));
  ignore d1_id

let shuffle_with_keys items keys =
  List.combine keys items
  |> List.sort (fun (k1, _) (k2, _) -> Int.compare k1 k2)
  |> List.map snd

(* @verifies approval#give-judgment-check-findings@r1
   The test checks that Judgments.check_findings produces identical sorted,
   deduplicated findings regardless of object list permutation. *)
let prop_judgments_check_findings_permutation =
  let req1 = decl_obj Kw.Req "billing#a" ~label:"r1" "A." in
  let req2 = decl_obj Kw.Req "billing#b" ~label:"r1" "B." in
  let id1 = Object.content_id req1 in
  let id2 = Object.content_id req2 in
  let a1 = approval_obj "Ada" id1 in
  let d1 = decline_obj "Bo" id1 in
  let a2 = approval_obj "Ada" id2 in
  let d2 = decline_obj ~reason:"bad" "Cy" id2 in
  let missing = cid "approval:00000000000000000000000000000000" in
  let bad1 = approval_obj ~revises:[ missing ] "Ada" id1 in
  let bad2 = decline_obj ~revises:[ Object.content_id a1 ] "Bo" id2 in
  let v_a2 = void_obj "Cy" "oops" (Object.content_id a2) in
  let pool = [ a1; d1; a2; d2; bad1; bad2; v_a2 ] in
  let head = slot "head" in
  let base_st =
    Statements.evaluate ~persons:Persons.unbound ~objects:pool ~base:None
  in
  let expected = Judgments.check_findings ~tree:head base_st ~objects:pool in
  property ~name:"Judgments.check_findings is permutation invariant"
    ~print:(fun ks -> String.concat "," (List.map string_of_int ks))
    (Gen.list_size (Gen.return (List.length pool)) (Gen.int_range 0 10000))
    (fun keys ->
      let perm = shuffle_with_keys pool keys in
      let st =
        Statements.evaluate ~persons:Persons.unbound ~objects:perm ~base:None
      in
      let got = Judgments.check_findings ~tree:head st ~objects:perm in
      List.length got = List.length expected
      && List.for_all2 Finding_parts.equal got expected)

(* @verifies approval#write-judgments@r1
   The test checks Judgment_write.prepare for Approve, Decline with and
   without reason, with_subject true and false, ts Some and None, exact
   revises and confirm canonical bytes in content-ID order, base-tree void
   handling, empty persons binding, and error cases including No_such_item. *)
let test_judgment_write_prepare_unit () =
  let req1 = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let req2 = decl_obj Kw.Req "billing#fee" ~label:"r1" "Fee." in
  let id1 = Object.content_id req1 in
  let id2 = Object.content_id req2 in
  let p_first =
    unwrap_ok "first approve"
      (Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ]
         ~objects:[] ~base:None
         {
           by = text "Ada Lovelace <ada@example.com>";
           item = id1;
           decision = Judgment_write.Approve;
           with_subject = false;
           ts = None;
         })
  in
  Alcotest.(check bool) "no revised judgments" true (p_first.revised = []);
  (match p_first.intent with
  | Store_write_intent.Object_write { object_; confirm } ->
      Alcotest.(check bool)
        "intent object equals prepared statement" true
        (Object.equal object_ p_first.statement);
      Alcotest.(check int) "no confirm items" 0 (List.length confirm)
  | _ -> Alcotest.fail "expected Object_write intent");
  (match Object.json p_first.statement with
  | Json.Object members ->
      let keys = List.map (fun (k, _) -> Text.encode k) members in
      Alcotest.(check bool) "subject omitted" false (List.mem "subject" keys);
      Alcotest.(check bool) "ts omitted" false (List.mem "ts" keys)
  | _ -> Alcotest.fail "expected JSON object");
  let old_d = decline_obj "Ada" id1 in
  let old_d_id = Object.content_id old_d in
  let latest_a = approval_obj ~revises:[ old_d_id ] "Bo" id1 in
  let latest_d = decline_obj ~reason:"still unclear" "Cy" id1 in
  let unlisted_a = approval_obj "Mallory" id1 in
  let withdrawn_a = approval_obj "Dana" id1 in
  let void_dana = void_obj "Ada" "retract" (Object.content_id withdrawn_a) in
  let other_a = approval_obj "Ada" id2 in
  let persons =
    Persons.listed [ text "Ada"; text "Bo"; text "Cy"; text "Dana" ]
  in
  let p_settle =
    unwrap_ok "settle conflict"
      (Judgment_write.prepare ~persons ~items:[ req1; req2 ]
         ~objects:
           [
             old_d;
             latest_a;
             latest_d;
             unlisted_a;
             withdrawn_a;
             void_dana;
             other_a;
           ]
         ~base:None
         {
           by = text "Ada";
           item = id1;
           decision =
             Judgment_write.Decline { reason = Some (text "needs bound") };
           with_subject = true;
           ts = Some (text "2026-12-04T12:00:00Z");
         })
  in
  let expected_revised =
    List.sort
      (fun a b ->
        Content_id.compare (Object.content_id a) (Object.content_id b))
      [ latest_a; latest_d ]
  in
  Alcotest.(check (list string))
    "revised holds only latest counting judgments in content-ID order"
    (List.map
       (fun o -> Content_id.to_string (Object.content_id o))
       expected_revised)
    (List.map
       (fun o -> Content_id.to_string (Object.content_id o))
       p_settle.revised);
  (match Object.view p_settle.statement with
  | Object.Decline { by; judges; revises } ->
      Alcotest.(check string) "by matches" "Ada" (Text.encode by);
      Alcotest.(check string)
        "judges matches" (Content_id.to_string id1)
        (Content_id.to_string judges);
      Alcotest.(check (list string))
        "revises edges match revised list"
        (List.map
           (fun o -> Content_id.to_string (Object.content_id o))
           expected_revised)
        (List.map Content_id.to_string revises)
  | _ -> Alcotest.fail "expected Decline statement");
  (match Object.json p_settle.statement with
  | Json.Object members ->
      let find k =
        List.find_map
          (fun (mk, v) -> if Text.encode mk = k then Some v else None)
          members
      in
      Alcotest.(check (option string))
        "subject equals item name" (Some "billing#limit")
        (Option.bind (find "subject") (function
          | Json.String t -> Some (Text.encode t)
          | _ -> None));
      Alcotest.(check (option string))
        "reason present" (Some "needs bound")
        (Option.bind (find "reason") (function
          | Json.String t -> Some (Text.encode t)
          | _ -> None));
      Alcotest.(check (option string))
        "ts present" (Some "2026-12-04T12:00:00Z")
        (Option.bind (find "ts") (function
          | Json.String t -> Some (Text.encode t)
          | _ -> None))
  | _ -> Alcotest.fail "expected JSON object");
  (match p_settle.intent with
  | Store_write_intent.Object_write { confirm; _ } ->
      Alcotest.(check (list string))
        "confirm holds exact canonical bytes of revised judgments in order"
        (List.map Object.bytes expected_revised)
        (List.map (fun m -> Text.encode (Message.to_text m)) confirm)
  | _ -> Alcotest.fail "expected Object_write");
  let p_decline_no_reason =
    unwrap_ok "decline without reason"
      (Judgment_write.prepare ~persons:(Persons.listed []) ~items:[ req1 ]
         ~objects:[ latest_a; latest_d ] ~base:None
         {
           by = text "Ada";
           item = id1;
           decision = Judgment_write.Decline { reason = None };
           with_subject = false;
           ts = None;
         })
  in
  Alcotest.(check int)
    "empty persons binding treats zero existing judgments as counting" 0
    (List.length p_decline_no_reason.revised);
  (match Object.json p_decline_no_reason.statement with
  | Json.Object members ->
      let keys = List.map (fun (k, _) -> Text.encode k) members in
      Alcotest.(check bool) "reason omitted" false (List.mem "reason" keys)
  | _ -> Alcotest.fail "expected JSON object");
  let bad_void_base =
    void_obj "Ada" "missing revises" (Object.content_id latest_a)
  in
  let good_void_base =
    void_obj ~revises:[ old_d_id ] "Ada" "copied revises"
      (Object.content_id latest_a)
  in
  let p_base_void_bad =
    unwrap_ok "unaccepted void under base leaves old_d unreplaced"
      (Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ]
         ~objects:[ old_d; bad_void_base ]
         ~base:(Some [ old_d; latest_a ])
         {
           by = text "Ada";
           item = id1;
           decision = Judgment_write.Approve;
           with_subject = false;
           ts = None;
         })
  in
  Alcotest.(check (list string))
    "unaccepted void under base does not replace old_d"
    [ Content_id.to_string old_d_id ]
    (List.map
       (fun o -> Content_id.to_string (Object.content_id o))
       p_base_void_bad.revised);
  let p_base_void_good =
    unwrap_ok "accepted void under base replaces old_d via copied revises"
      (Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ]
         ~objects:[ old_d; good_void_base ]
         ~base:(Some [ old_d; latest_a ])
         {
           by = text "Ada";
           item = id1;
           decision = Judgment_write.Approve;
           with_subject = false;
           ts = None;
         })
  in
  Alcotest.(check (list string))
    "accepted void under base keeps old_d replaced" []
    (List.map
       (fun o -> Content_id.to_string (Object.content_id o))
       p_base_void_good.revised);
  let missing_err =
    Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ] ~objects:[]
      ~base:None
      {
        by = text "Ada";
        item = id2;
        decision = Judgment_write.Approve;
        with_subject = false;
        ts = None;
      }
  in
  (match missing_err with
  | Error (Judgment_write.No_such_item missing) ->
      Alcotest.(check string)
        "No_such_item carries requested content ID" (Content_id.to_string id2)
        (Content_id.to_string missing)
  | _ -> Alcotest.fail "expected No_such_item");
  let non_decl = unwrap_some "name" (Object.name (text "billing#limit")) in
  let non_decl_err =
    Judgment_write.prepare ~persons:Persons.unbound ~items:[ non_decl ]
      ~objects:[] ~base:None
      {
        by = text "Ada";
        item = Object.content_id non_decl;
        decision = Judgment_write.Approve;
        with_subject = false;
        ts = None;
      }
  in
  (match non_decl_err with
  | Error (Judgment_write.No_such_item missing) ->
      Alcotest.(check string)
        "a non-declared object in items gives No_such_item"
        (Content_id.to_string (Object.content_id non_decl))
        (Content_id.to_string missing)
  | _ -> Alcotest.fail "expected No_such_item for a non-declared object");
  let with_ts ?(item = id1) ts =
    Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ] ~objects:[]
      ~base:None
      {
        by = text "Ada";
        item;
        decision = Judgment_write.Approve;
        with_subject = false;
        ts = Some (text ts);
      }
  in
  List.iter
    (fun ts ->
      match with_ts ts with
      | Error (Judgment_write.Invalid_timestamp got) ->
          Alcotest.(check string)
            ("Invalid_timestamp carries the member ts " ^ ts)
            ts (Text.encode got)
      | _ -> Alcotest.failf "expected Invalid_timestamp for %S" ts)
    [
      "not-a-timestamp";
      "2026-02-29T00:00:00Z";
      "2026-12-04T12:00:00";
      "2026-12-04t12:00:00z";
      "2026-12-04T12:00:00.5Z";
    ];
  ignore (unwrap_ok "a leap day timestamp" (with_ts "2028-02-29T23:59:59Z"));
  (match with_ts ~item:id2 "not-a-timestamp" with
  | Error (Judgment_write.No_such_item _) -> ()
  | _ -> Alcotest.fail "expected No_such_item before Invalid_timestamp");
  let unicode_d =
    decline_obj ~reason:"line1\nline2\t\"q\" 𐀀" "Zoë <zoe@example.com>" id1
  in
  let p_unicode =
    unwrap_ok "unicode revised judgment confirm bytes"
      (Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ]
         ~objects:[ unicode_d ] ~base:None
         {
           by = text "Ada";
           item = id1;
           decision = Judgment_write.Decline { reason = Some (text "") };
           with_subject = true;
           ts = None;
         })
  in
  (match p_unicode.intent with
  | Store_write_intent.Object_write { confirm; _ } ->
      Alcotest.(check (list string))
        "escaped canonical bytes of unicode revised judgment form valid \
         confirm message"
        [ Object.bytes unicode_d ]
        (List.map (fun m -> Text.encode (Message.to_text m)) confirm)
  | _ -> Alcotest.fail "expected Object_write");
  let all_kind_items =
    [
      (decl_obj Kw.Design "billing" ~label:"r1" "D.", "billing");
      (decl_obj Kw.Spec "billing#auth" ~label:"r1" "S.", "billing#auth");
      (decl_obj Kw.Schema "billing#rec" ~label:"r1" "Sch.", "billing#rec");
      (decl_obj Kw.Req "billing#lim" ~label:"r1" "R.", "billing#lim");
      (decl_obj Kw.Atom "billing#ok" ~label:"r1" "A.", "billing#ok");
      (decl_obj Kw.Term "billing#rate" "T.", "billing#rate");
      (decl_obj Kw.Decision "use-json" ~label:"r1" "Dec.", "use-json");
    ]
  in
  List.iter
    (fun (obj, expected_name) ->
      let prep =
        unwrap_ok
          ("with_subject " ^ expected_name)
          (Judgment_write.prepare ~persons:Persons.unbound ~items:[ obj ]
             ~objects:[] ~base:None
             {
               by = text "Ada";
               item = Object.content_id obj;
               decision = Judgment_write.Approve;
               with_subject = true;
               ts = None;
             })
      in
      match Object.json prep.statement with
      | Json.Object members ->
          let got =
            List.find_map
              (fun (k, v) ->
                if Text.encode k = "subject" then
                  match v with
                  | Json.String t -> Some (Text.encode t)
                  | _ -> None
                else None)
              members
          in
          Alcotest.(check (option string))
            ("subject matches item name " ^ expected_name)
            (Some expected_name) got
      | _ -> Alcotest.fail "expected JSON object")
    all_kind_items

(* @verifies approval#write-judgments@r1
   The test checks Judgment_write.node descriptor, non-selected tree slot
   isolation, and Run_fault.Invalid_input on malformed inputs, treeless store
   envelopes, and missing declared items. *)
let test_judgment_write_node_unit () =
  let req1 = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let id1 = Object.content_id req1 in
  let head = slot "head" in
  let req_val =
    {
      Judgment_write.by = text "Ada";
      item = id1;
      decision = Judgment_write.Approve;
      with_subject = true;
      ts = None;
    }
  in
  let nd =
    Judgment_write.node ~persons:Persons.unbound ~tree:head ~base:None req_val
  in
  let desc = Node.descriptor nd in
  Alcotest.(check string)
    "node name is write-judgments" "write-judgments"
    (Node_name.to_string (Node_descriptor.name desc));
  Alcotest.(check bool)
    "role is Transform" true
    (Node_descriptor.role desc = Node_descriptor.Transform);
  Alcotest.(check (list string))
    "required inputs are declared-items and store-objects"
    [ "declared-items"; "store-objects" ]
    (List.sort String.compare
       (List.map Stream_name.to_string (Node_descriptor.required_inputs desc)));
  Alcotest.(check (list string))
    "optional inputs empty" []
    (List.map Stream_name.to_string (Node_descriptor.optional_inputs desc));
  Alcotest.(check (list string))
    "output is store-write sink only" [ "store-write" ]
    (List.map Stream_name.to_string (Node_descriptor.outputs desc));
  let mk_graph node =
    unwrap_ok "write graph"
      (Graph.make
         ~streams:
           [
             (stream "declared-items", Stream_kind.Json_value);
             (stream "store-objects", Stream_kind.Canonical_object);
           ]
         ~sources:[ stream "declared-items"; stream "store-objects" ]
         [ node ])
  in
  Fixture.with_temporary_folder (fun root ->
      let target =
        {
          Store_write_sink.root;
          base = None;
          persons = Persons.unbound;
          agent_execution = false;
          confirm = (fun _ -> true);
        }
      in
      let g = mk_graph nd in
      assert_invalid_input "malformed declared-items record"
        (Posix_run.run g
           ~sources:
             [
               (stream "declared-items", [ jobj [ ("bad", jint 1) ] ]);
               (stream "store-objects", []);
             ]
           ~slots:[] ~store:(Some target));
      assert_invalid_input "store-objects envelope without tree"
        (Posix_run.run g
           ~sources:
             [
               ( stream "declared-items",
                 [ declared_record_json ~tree:"head" ~file:"a.md" req1 ] );
               ( stream "store-objects",
                 [ envelope_json (approval_obj "Bo" id1) ] );
             ]
           ~slots:[] ~store:(Some target));
      assert_invalid_input "item only in non-selected tree slot"
        (Posix_run.run g
           ~sources:
             [
               ( stream "declared-items",
                 [ declared_record_json ~tree:"other" ~file:"a.md" req1 ] );
               (stream "store-objects", []);
             ]
           ~slots:[] ~store:(Some target));
      let seen_confirm = ref None in
      let target_check =
        {
          target with
          confirm =
            (fun msgs ->
              seen_confirm := Some msgs;
              true);
        }
      in
      let other_approval = approval_obj "Other" id1 in
      let res =
        Posix_run.run g
          ~sources:
            [
              ( stream "declared-items",
                [ declared_record_json ~tree:"head" ~file:"a.md" req1 ] );
              ( stream "store-objects",
                [ envelope_json ~tree:"other" other_approval ] );
            ]
          ~slots:[] ~store:(Some target_check)
      in
      let outcome = unwrap_ok "ignores non-selected slot store object" res in
      Alcotest.(check (option int))
        "non-selected slot judgment does not enter confirm items" (Some 0)
        (Option.map List.length !seen_confirm);
      Alcotest.(check bool) "store outcome present" true (outcome.store <> None));
  Fixture.with_temporary_folder (fun root ->
      let old_a = approval_obj "Ada" id1 in
      let rev_a = approval_obj ~revises:[ Object.content_id old_a ] "Bo" id1 in
      let bad_v = void_obj "Cy" "no copied revises" (Object.content_id rev_a) in
      let segs =
        String.split_on_char '/'
          (Content_id.object_path_string (Object.content_id old_a))
      in
      unwrap_ok "seed old_a"
        (Store_fs.Posix.write_new_object ~root segs (Object.bytes old_a));
      let segs_v =
        String.split_on_char '/'
          (Content_id.object_path_string (Object.content_id bad_v))
      in
      unwrap_ok "seed bad_v"
        (Store_fs.Posix.write_new_object ~root segs_v (Object.bytes bad_v));
      let nd_base =
        Judgment_write.node ~persons:Persons.unbound ~tree:head
          ~base:(Some (slot "base"))
          req_val
      in
      let g_base = mk_graph nd_base in
      let base_store = Store.add Store.empty rev_a in
      let seen = ref [] in
      let target_base =
        {
          Store_write_sink.root;
          base = Some base_store;
          persons = Persons.unbound;
          agent_execution = false;
          confirm =
            (fun msgs ->
              seen := List.map (fun m -> Text.encode (Message.to_text m)) msgs;
              true);
        }
      in
      ignore
        (unwrap_ok "node with base slot"
           (Posix_run.run g_base
              ~sources:
                [
                  ( stream "declared-items",
                    [ declared_record_json ~tree:"head" ~file:"a.md" req1 ] );
                  ( stream "store-objects",
                    [
                      envelope_json ~tree:"head" old_a;
                      envelope_json ~tree:"head" bad_v;
                      envelope_json ~tree:"base" rev_a;
                    ] );
                ]
              ~slots:[] ~store:(Some target_base)));
      Alcotest.(check (list string))
        "base slot prevents bad_v from counting so old_a stays revised"
        [ Object.bytes old_a ]
        !seen)

(* @verifies approval#give-subject-states@r1
   The test checks Subject_states.own, Subject_states.conjoin across all seven
   declared-item kinds, and Subject_states.compute including multi-level
   containment and Invalid_argument preconditions. *)
let test_subject_states_unit () =
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let s = decl_obj Kw.Spec "billing#auth" ~label:"r1" "Spec." in
  let r = decl_obj Kw.Req "billing#limit" ~label:"r1" "Req." in
  let sch = decl_obj Kw.Schema "billing#rec" ~label:"r1" "Schema." in
  let at = decl_obj Kw.Atom "billing#ok" ~label:"r1" "Atom." in
  let tm = decl_obj Kw.Term "billing#rate" "Term." in
  let dec = decl_obj Kw.Decision "use-json" ~label:"r1" "Decision." in
  let st_empty =
    Statements.evaluate ~persons:Persons.unbound ~objects:[] ~base:None
  in
  let kinds_all = Approval_kinds.of_kind_words Kw.all in
  List.iter
    (fun bad_cid ->
      assert_invalid_arg
        ("own non-declared " ^ Content_id.to_string bad_cid)
        (fun () -> ignore (Subject_states.own kinds_all st_empty bad_cid)))
    [
      cid "approval:00000000000000000000000000000000";
      cid "decline:00000000000000000000000000000000";
      cid "void:00000000000000000000000000000000";
      cid "name:00000000000000000000000000000000";
      cid "pin:00000000000000000000000000000000";
      cid "ext:00000000000000000000000000000000";
      cid "example:00000000000000000000000000000000";
      cid "acme/review:00000000000000000000000000000000";
      cid "task:00000000000000000000000000000000";
    ];
  let non_containers = [ Kw.Schema; Kw.Req; Kw.Atom; Kw.Term; Kw.Decision ] in
  List.iter
    (fun k ->
      List.iter
        (fun own ->
          let got =
            Subject_states.conjoin k ~own
              ~held:[ Approval_state.Declined; Approval_state.Neither ]
          in
          Alcotest.(check string)
            ("non-container " ^ Kw.to_string k ^ " ignores held")
            (Approval_state.to_string own)
            (Approval_state.to_string got))
        [
          Approval_state.Approved;
          Approval_state.Declined;
          Approval_state.Neither;
        ])
    non_containers;
  List.iter
    (fun k ->
      Alcotest.(check string)
        (Kw.to_string k ^ " approved with empty held")
        "approved"
        (Approval_state.to_string
           (Subject_states.conjoin k ~own:Approval_state.Approved ~held:[]));
      Alcotest.(check string)
        (Kw.to_string k ^ " approved with all approved held")
        "approved"
        (Approval_state.to_string
           (Subject_states.conjoin k ~own:Approval_state.Approved
              ~held:[ Approval_state.Approved; Approval_state.Approved ]));
      Alcotest.(check string)
        (Kw.to_string k ^ " approved with declined held becomes neither")
        "neither"
        (Approval_state.to_string
           (Subject_states.conjoin k ~own:Approval_state.Approved
              ~held:[ Approval_state.Approved; Approval_state.Declined ]));
      Alcotest.(check string)
        (Kw.to_string k ^ " declined stays declined regardless of held")
        "declined"
        (Approval_state.to_string
           (Subject_states.conjoin k ~own:Approval_state.Declined
              ~held:[ Approval_state.Approved ]));
      Alcotest.(check string)
        (Kw.to_string k ^ " neither stays neither")
        "neither"
        (Approval_state.to_string
           (Subject_states.conjoin k ~own:Approval_state.Neither
              ~held:[ Approval_state.Declined ])))
    [ Kw.Design; Kw.Spec ];
  let st =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:
        [
          approval_obj "Ada" (Object.content_id d);
          approval_obj "Ada" (Object.content_id s);
          decline_obj "Ada" (Object.content_id r);
          approval_obj "Ada" (Object.content_id sch);
          approval_obj "Ada" (Object.content_id at);
          approval_obj "Ada" (Object.content_id tm);
          approval_obj "Ada" (Object.content_id dec);
        ]
      ~base:None
  in
  let items =
    [|
      {
        Subject_states.content_id = Object.content_id r;
        design = Some 2;
        specification = Some 1;
      };
      {
        Subject_states.content_id = Object.content_id s;
        design = Some 2;
        specification = None;
      };
      {
        Subject_states.content_id = Object.content_id d;
        design = None;
        specification = None;
      };
    |]
  in
  let out = Subject_states.compute kinds_all st items in
  Alcotest.(check string)
    "req state declined" "declined"
    (Approval_state.to_string out.(0).state);
  Alcotest.(check string)
    "spec own approved" "approved"
    (Approval_state.to_string out.(1).own);
  Alcotest.(check string)
    "spec state neither" "neither"
    (Approval_state.to_string out.(1).state);
  Alcotest.(check string)
    "design own approved" "approved"
    (Approval_state.to_string out.(2).own);
  Alcotest.(check string)
    "design state neither" "neither"
    (Approval_state.to_string out.(2).state);
  Alcotest.(check int)
    "compute on empty array" 0
    (Array.length (Subject_states.compute kinds_all st [||]));
  let all_states =
    [ Approval_state.Approved; Approval_state.Declined; Approval_state.Neither ]
  in
  let mk_judgments cid = function
    | Approval_state.Approved -> [ approval_obj "Ada" cid ]
    | Approval_state.Declined -> [ decline_obj "Ada" cid ]
    | Approval_state.Neither -> []
  in
  List.iter
    (fun d_st ->
      List.iter
        (fun s_st ->
          List.iter
            (fun r_st ->
              let objs =
                mk_judgments (Object.content_id d) d_st
                @ mk_judgments (Object.content_id s) s_st
                @ mk_judgments (Object.content_id r) r_st
              in
              let st_case =
                Statements.evaluate ~persons:Persons.unbound ~objects:objs
                  ~base:None
              in
              let res = Subject_states.compute kinds_all st_case items in
              let exp_s =
                Subject_states.conjoin Kw.Spec ~own:s_st ~held:[ r_st ]
              in
              let exp_d =
                Subject_states.conjoin Kw.Design ~own:d_st ~held:[ exp_s; r_st ]
              in
              Alcotest.(check string)
                "3-level req state"
                (Approval_state.to_string r_st)
                (Approval_state.to_string res.(0).state);
              Alcotest.(check string)
                "3-level spec state"
                (Approval_state.to_string exp_s)
                (Approval_state.to_string res.(1).state);
              Alcotest.(check string)
                "3-level design state"
                (Approval_state.to_string exp_d)
                (Approval_state.to_string res.(2).state))
            all_states)
        all_states)
    all_states;
  assert_invalid_arg "compute non-declared content_id" (fun () ->
      ignore
        (Subject_states.compute kinds_all st
           [|
             {
               Subject_states.content_id =
                 cid "name:00000000000000000000000000000000";
               design = None;
               specification = None;
             };
           |]));
  assert_invalid_arg "compute design out of bounds negative" (fun () ->
      ignore
        (Subject_states.compute kinds_all st
           [|
             {
               Subject_states.content_id = Object.content_id r;
               design = Some (-1);
               specification = None;
             };
           |]));
  let containment = "Subject_states.compute: the containment is not valid" in
  let held_by_design =
    Subject_states.compute kinds_all st
      [|
        {
          Subject_states.content_id = Object.content_id d;
          design = None;
          specification = None;
        };
        {
          Subject_states.content_id = Object.content_id r;
          design = Some 0;
          specification = None;
        };
      |]
  in
  Alcotest.(check string)
    "a design at position 0 holds the item at position 1"
    (Approval_state.to_string
       (Subject_states.conjoin Kw.Design ~own:held_by_design.(0).own
          ~held:[ held_by_design.(1).state ]))
    (Approval_state.to_string held_by_design.(0).state);
  let held_by_spec =
    Subject_states.compute kinds_all st
      [|
        {
          Subject_states.content_id = Object.content_id s;
          design = None;
          specification = None;
        };
        {
          Subject_states.content_id = Object.content_id r;
          design = None;
          specification = Some 0;
        };
      |]
  in
  Alcotest.(check string)
    "a specification at position 0 holds the item at position 1"
    (Approval_state.to_string
       (Subject_states.conjoin Kw.Spec ~own:held_by_spec.(0).own
          ~held:[ held_by_spec.(1).state ]))
    (Approval_state.to_string held_by_spec.(0).state);
  assert_invalid_arg_msg "compute specification at the length of the items"
    containment (fun () ->
      ignore
        (Subject_states.compute kinds_all st
           [|
             {
               Subject_states.content_id = Object.content_id r;
               design = None;
               specification = Some 1;
             };
           |]));
  assert_invalid_arg_msg "compute design out of bounds high" containment
    (fun () ->
      ignore
        (Subject_states.compute kinds_all st
           [|
             {
               Subject_states.content_id = Object.content_id r;
               design = Some 1;
               specification = None;
             };
           |]));
  assert_invalid_arg "compute design pointing to spec" (fun () ->
      ignore
        (Subject_states.compute kinds_all st
           [|
             {
               Subject_states.content_id = Object.content_id s;
               design = None;
               specification = None;
             };
             {
               Subject_states.content_id = Object.content_id r;
               design = Some 0;
               specification = None;
             };
           |]));
  assert_invalid_arg "compute specification out of bounds" (fun () ->
      ignore
        (Subject_states.compute kinds_all st
           [|
             {
               Subject_states.content_id = Object.content_id r;
               design = None;
               specification = Some 2;
             };
           |]));
  assert_invalid_arg "compute specification pointing to design" (fun () ->
      ignore
        (Subject_states.compute kinds_all st
           [|
             {
               Subject_states.content_id = Object.content_id d;
               design = None;
               specification = None;
             };
             {
               Subject_states.content_id = Object.content_id r;
               design = None;
               specification = Some 0;
             };
           |]))

(* @verifies approval#{give-subject-states@r1, give-judgment-check-findings@r1}
   The test checks Subject_states.node cross-file design-id and
   specification-id joining, base-slot void acceptance, non-selected slot
   ignoring, and Run_fault.Invalid_input on malformed records and broken
   containment links. *)
let test_subject_states_node_unit () =
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let s = decl_obj Kw.Spec "billing#auth" ~label:"r1" "Spec." in
  let r = decl_obj Kw.Req "billing#limit" ~label:"r1" "Req." in
  let d_id = Object.content_id d in
  let s_id = Object.content_id s in
  let r_id = Object.content_id r in
  let head = slot "head" in
  let base = slot "base" in
  let kinds = kinds_of_strings [ "design"; "spec"; "req" ] in
  let nd =
    Subject_states.node kinds ~persons:Persons.unbound
      ~trees:[ (head, Some base) ]
  in
  let desc = Node.descriptor nd in
  Alcotest.(check string)
    "node name is approval-states" "approval-states"
    (Node_name.to_string (Node_descriptor.name desc));
  Alcotest.(check (list string))
    "outputs are approval-states and raw-findings"
    [ "approval-states"; "raw-findings" ]
    (List.sort String.compare
       (List.map Stream_name.to_string (Node_descriptor.outputs desc)));
  let run_states ~decls ~objs =
    let collected = ref [] in
    let col_node =
      collector_node ~name:"collect-states"
        ~inputs:[ stream "approval-states" ]
        collected
    in
    let g =
      unwrap_ok "states graph"
        (Graph.make
           ~streams:
             [
               (stream "declared-items", Stream_kind.Json_value);
               (stream "store-objects", Stream_kind.Canonical_object);
               (stream "approval-states", Stream_kind.Json_value);
               (stream "raw-findings", Stream_kind.Finding);
             ]
           ~sources:[ stream "declared-items"; stream "store-objects" ]
           [ nd; col_node; pass_through_findings_node () ])
    in
    match
      Posix_run.run g
        ~sources:
          [ (stream "declared-items", decls); (stream "store-objects", objs) ]
        ~slots:[] ~store:None
    with
    | Error f -> Error f
    | Ok outcome ->
        let state_recs =
          List.map
            (fun (_, rec_) ->
              match rec_ with
              | Record.Json j ->
                  unwrap_some "approval-state record"
                    (Approval_state.Record.of_json j)
              | _ -> Alcotest.fail "expected json record")
            !collected
        in
        Ok (state_recs, outcome.findings)
  in
  let a_d = approval_obj "Ada" d_id in
  let a_s = approval_obj "Ada" s_id in
  let a_r_old = approval_obj "Ada" r_id in
  let a_r = approval_obj ~revises:[ Object.content_id a_r_old ] "Bo" r_id in
  let void_a_r_bad = void_obj "Cy" "missing revises" (Object.content_id a_r) in
  let unaccepted_j =
    approval_obj
      ~revises:[ cid "approval:00000000000000000000000000000000" ]
      "Dee"
      (Object.content_id (decl_obj Kw.Req "billing#fee" ~label:"r1" "Fee."))
  in
  let decls =
    [
      declared_record_json ~tree:"head" ~file:"a.md" d;
      declared_record_json ~tree:"head" ~file:"b.md" ~design:"billing"
        ~design_id:d_id s;
      declared_record_json ~tree:"head" ~file:"c.md" ~design:"billing"
        ~design_id:d_id ~spec:"billing#auth" ~spec_id:s_id r;
      declared_record_json ~tree:"other" ~file:"z.md" r;
    ]
  in
  let objs_base_blocks_void =
    [
      envelope_json ~tree:"head" a_d;
      envelope_json ~tree:"head" a_s;
      envelope_json ~tree:"head" a_r_old;
      envelope_json ~tree:"head" void_a_r_bad;
      envelope_json ~tree:"base" a_r;
      envelope_json ~tree:"other" (decline_obj "Mallory" r_id);
      envelope_json ~tree:"head" unaccepted_j;
      envelope_json ~tree:"other" unaccepted_j;
    ]
  in
  let recs, findings =
    unwrap_ok "cross-file join with base slot"
      (run_states ~decls ~objs:objs_base_blocks_void)
  in
  Alcotest.(check bool)
    "raw-findings hold only the unaccepted-statement finding of the head tree"
    true
    (List.length findings = 1
    && List.for_all2 Finding_parts.equal findings
         [ Store_checks.unaccepted_statement ~tree:head unaccepted_j ]);
  Alcotest.(check int) "non-selected slot ignored" 3 (List.length recs);
  let find_state id =
    List.find
      (fun (x : Approval_state.Record.t) -> Content_id.equal x.content_id id)
      recs
  in
  Alcotest.(check string)
    "design approved through cross-file spec and req" "approved"
    (Approval_state.to_string (find_state d_id).state);
  let void_a_r_good =
    void_obj
      ~revises:[ Object.content_id a_r_old ]
      "Cy" "retract" (Object.content_id a_r)
  in
  let recs2, findings2 =
    unwrap_ok "valid base-checked void replaces a_r_old via copied revises"
      (run_states ~decls
         ~objs:
           [
             envelope_json ~tree:"head" a_d;
             envelope_json ~tree:"head" a_s;
             envelope_json ~tree:"head" a_r_old;
             envelope_json ~tree:"head" void_a_r_good;
             envelope_json ~tree:"base" a_r;
           ])
  in
  let find_state2 id =
    List.find
      (fun (x : Approval_state.Record.t) -> Content_id.equal x.content_id id)
      recs2
  in
  Alcotest.(check int)
    "accepted judgments give no raw-findings" 0 (List.length findings2);
  Alcotest.(check string)
    "req becomes neither when withdrawn" "neither"
    (Approval_state.to_string (find_state2 r_id).state);
  Alcotest.(check string)
    "spec becomes neither by cross-file conjunction" "neither"
    (Approval_state.to_string (find_state2 s_id).state);
  Alcotest.(check string)
    "design becomes neither by cross-file conjunction" "neither"
    (Approval_state.to_string (find_state2 d_id).state);
  assert_invalid_input "malformed declared-items record"
    (run_states ~decls:[ jobj [ ("tree", jstr "head") ] ] ~objs:[]);
  assert_invalid_input "store-objects without tree"
    (run_states
       ~decls:[ declared_record_json ~tree:"head" ~file:"a.md" d ]
       ~objs:[ envelope_json a_d ]);
  assert_invalid_input "dangling design-id"
    (run_states
       ~decls:
         [ declared_record_json ~tree:"head" ~file:"b.md" ~design_id:d_id s ]
       ~objs:[]);
  assert_invalid_input "design-id pointing to a spec"
    (run_states
       ~decls:
         [
           declared_record_json ~tree:"head" ~file:"b.md" s;
           declared_record_json ~tree:"head" ~file:"c.md" ~design_id:s_id r;
         ]
       ~objs:[]);
  assert_invalid_input "dangling specification-id"
    (run_states
       ~decls:[ declared_record_json ~tree:"head" ~file:"c.md" ~spec_id:s_id r ]
       ~objs:[]);
  assert_invalid_input "specification-id pointing to a design"
    (run_states
       ~decls:
         [
           declared_record_json ~tree:"head" ~file:"a.md" d;
           declared_record_json ~tree:"head" ~file:"c.md" ~spec_id:d_id r;
         ]
       ~objs:[]);
  assert_invalid_input "mismatched kind and content-id gives invalid record"
    (run_states
       ~decls:
         [
           set_member "content-id" (Content_id.to_json s_id)
             (declared_record_json ~tree:"head" ~file:"c.md" r);
         ]
       ~objs:[])

(* @verifies approval#give-subject-states@r1
   The test checks that Subject_states.node emits identical approval-states and
   raw-findings multisets under arbitrary permutations of declared-items and
   store-objects arrival order. *)
let prop_subject_states_node_permutation =
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let s = decl_obj Kw.Spec "billing#auth" ~label:"r1" "Spec." in
  let r1 = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let r2 = decl_obj Kw.Req "billing#fee" ~label:"r1" "Fee." in
  let d_id = Object.content_id d in
  let s_id = Object.content_id s in
  let r1_id = Object.content_id r1 in
  let r2_id = Object.content_id r2 in
  let decls =
    [
      declared_record_json ~tree:"head" ~file:"a.md" d;
      declared_record_json ~tree:"head" ~file:"b.md" ~design_id:d_id s;
      declared_record_json ~tree:"head" ~file:"c.md" ~design_id:d_id
        ~spec_id:s_id r1;
      declared_record_json ~tree:"head" ~file:"d.md" ~design_id:d_id
        ~spec_id:s_id r2;
    ]
  in
  let objs =
    [
      envelope_json ~tree:"head" (approval_obj "Ada" d_id);
      envelope_json ~tree:"head" (approval_obj "Ada" s_id);
      envelope_json ~tree:"head" (approval_obj "Ada" r1_id);
      envelope_json ~tree:"head" (decline_obj "Bo" r1_id);
      envelope_json ~tree:"head" (decline_obj "Ada" r2_id);
      envelope_json ~tree:"head"
        (approval_obj
           ~revises:[ cid "approval:00000000000000000000000000000000" ]
           "Cy" r2_id);
    ]
  in
  let kinds = kinds_of_strings [ "design"; "spec"; "req" ] in
  let run_once ds os =
    let collected = ref [] in
    let nd =
      Subject_states.node kinds ~persons:Persons.unbound
        ~trees:[ (slot "head", None) ]
    in
    let col =
      collector_node ~name:"collect"
        ~inputs:[ stream "approval-states" ]
        collected
    in
    let g =
      unwrap_ok "perm graph"
        (Graph.make
           ~streams:
             [
               (stream "declared-items", Stream_kind.Json_value);
               (stream "store-objects", Stream_kind.Canonical_object);
               (stream "approval-states", Stream_kind.Json_value);
               (stream "raw-findings", Stream_kind.Finding);
             ]
           ~sources:[ stream "declared-items"; stream "store-objects" ]
           [ nd; col; pass_through_findings_node () ])
    in
    let outcome =
      unwrap_ok "perm run"
        (Posix_run.run g
           ~sources:
             [ (stream "declared-items", ds); (stream "store-objects", os) ]
           ~slots:[] ~store:None)
    in
    let states =
      !collected
      |> List.map (fun (_, r) ->
          Json.canonical_byte_sequence (Record.to_json r))
      |> List.sort String.compare
    in
    (states, outcome.findings)
  in
  let expected_states, expected_findings = run_once decls objs in
  property ~count:80 ~name:"Subject_states.node is permutation invariant"
    ~print:(fun (dk, ok) ->
      Printf.sprintf "d=%d o=%d" (List.length dk) (List.length ok))
    (Gen.pair
       (Gen.list_size (Gen.return (List.length decls)) (Gen.int_range 0 10000))
       (Gen.list_size (Gen.return (List.length objs)) (Gen.int_range 0 10000)))
    (fun (dk, ok) ->
      let got_states, got_findings =
        run_once (shuffle_with_keys decls dk) (shuffle_with_keys objs ok)
      in
      got_states = expected_states
      && List.length got_findings = List.length expected_findings
      && List.for_all2 Finding_parts.equal got_findings expected_findings)

(* @verifies approval#give-approval-findings@r1
   The test checks Approval_findings.compute for all three classes, subject
   deduplication retaining the first location in subject order, edge
   deduplication retaining a location only when one edge has that subject,
   in-force inheritance from enclosing containers, and Invalid_argument
   preconditions. *)
let test_approval_findings_unit () =
  let head = slot "head" in
  let kinds = kinds_of_strings [ "req"; "spec" ] in
  let loc1 = loc_span "a.md" ~line:2 ~col:1 ~end_col:10 in
  let loc2 = loc_span "b.md" ~line:5 ~col:1 ~end_col:12 in
  let eloc1 = loc_span "src/a.ml" ~line:3 ~col:4 ~end_col:20 in
  let eloc2 = loc_span "src/b.ml" ~line:8 ~col:4 ~end_col:20 in
  let subjects =
    [|
      {
        Approval_findings.kind = Kw.Req;
        name = text "billing#dup";
        own_state = Approval_state.Approved;
        in_force = true;
        specification = None;
        design = None;
        location = Some loc1;
      };
      {
        Approval_findings.kind = Kw.Req;
        name = text "billing#dup";
        own_state = Approval_state.Declined;
        in_force = true;
        specification = None;
        design = None;
        location = Some loc2;
      };
      {
        Approval_findings.kind = Kw.Design;
        name = text "billing";
        own_state = Approval_state.Approved;
        in_force = true;
        specification = None;
        design = None;
        location = None;
      };
      {
        Approval_findings.kind = Kw.Req;
        name = text "billing#retired-in-design";
        own_state = Approval_state.Neither;
        in_force = false;
        specification = None;
        design = Some 2;
        location = Some loc2;
      };
    |]
  in
  let dup_edge_subj =
    subject_of
      "req:0dc878fd2dc3c179e4b8fa1829666011 satisfies \
       pin:7692c3ad3540bb803c020b3aee66cd88"
  in
  let single_edge_subj = subject_of "src/a.ml@L3C4" in
  let edges =
    [
      {
        Approval_findings.kind = Citation.Satisfies;
        fits = true;
        subject = dup_edge_subj;
        cited = Some 1;
        location = Some eloc1;
      };
      {
        Approval_findings.kind = Citation.Satisfies;
        fits = true;
        subject = dup_edge_subj;
        cited = Some 1;
        location = Some eloc2;
      };
      {
        Approval_findings.kind = Citation.Verifies;
        fits = true;
        subject = single_edge_subj;
        cited = Some 1;
        location = Some eloc1;
      };
      {
        Approval_findings.kind = Citation.Satisfies;
        fits = true;
        subject = subject_of "src/ret.ml@L1C1";
        cited = Some 3;
        location = Some eloc2;
      };
    ]
  in
  let findings = Approval_findings.compute ~tree:head kinds subjects edges in
  let find_f cls subj =
    List.find_opt
      (fun f -> finding_class_str f = cls && finding_subject_str f = subj)
      findings
  in
  let decl_f =
    unwrap_some "declined finding" (find_f "declined" "req:billing#dup")
  in
  Alcotest.(check bool)
    "subject location comes from first subject in subject order even when \
     second triggered finding"
    true
    (Option.equal Location.equal (Some loc1) (Finding_parts.location decl_f));
  let await_f =
    unwrap_some "retired in in-force design gives awaiting-approval"
      (find_f "awaiting-approval" "req:billing#retired-in-design")
  in
  Alcotest.(check bool)
    "awaiting-approval carries subject location" true
    (Option.equal Location.equal (Some loc2) (Finding_parts.location await_f));
  Alcotest.(check bool)
    "edge to retired item gives no unapproved-req" true
    (find_f "unapproved-req" "src/ret.ml@L1C1" = None);
  let single_f =
    unwrap_some "single edge finding" (find_f "unapproved-req" "src/a.ml@L3C4")
  in
  Alcotest.(check bool)
    "unique edge subject preserves location" true
    (Option.equal Location.equal (Some eloc1) (Finding_parts.location single_f));
  let dup_f =
    unwrap_some "duplicate edge finding"
      (find_f "unapproved-req"
         "req:0dc878fd2dc3c179e4b8fa1829666011 satisfies \
          pin:7692c3ad3540bb803c020b3aee66cd88")
  in
  Alcotest.(check bool)
    "duplicate edge subject drops location" true
    (Finding_parts.location dup_f = None);
  let mixed_subj = subject_of "src/mixed.ml@L2C1" in
  let mixed_findings =
    Approval_findings.compute ~tree:head kinds subjects
      [
        {
          Approval_findings.kind = Citation.Satisfies;
          fits = true;
          subject = mixed_subj;
          cited = Some 1;
          location = Some eloc1;
        };
        {
          Approval_findings.kind = Citation.Cites;
          fits = true;
          subject = mixed_subj;
          cited = Some 1;
          location = Some eloc2;
        };
      ]
  in
  let mixed_f =
    unwrap_some "mixed subject edge finding"
      (List.find_opt
         (fun f ->
           finding_class_str f = "unapproved-req"
           && finding_subject_str f = "src/mixed.ml@L2C1")
         mixed_findings)
  in
  Alcotest.(check bool)
    "second non-qualifying edge with same subject removes location" true
    (Finding_parts.location mixed_f = None);
  Alcotest.(check int)
    "empty subjects and edges yield no findings" 0
    (List.length (Approval_findings.compute ~tree:head kinds [||] []));
  let outside =
    "Approval_findings.compute: a position is outside the subjects"
  in
  let not_container =
    "Approval_findings.compute: a container position names no container of its \
     kind"
  in
  let held_subject ?specification ?design kind name =
    {
      Approval_findings.kind;
      name = text name;
      own_state = Approval_state.Neither;
      in_force = false;
      specification;
      design;
      location = None;
    }
  in
  let in_force_container kind name =
    { (held_subject kind name) with in_force = true }
  in
  List.iter
    (fun (label, subjects) ->
      Alcotest.(check (list (pair string string)))
        label
        [ ("awaiting-approval", "req:billing#held") ]
        (class_subject_pairs
           (Approval_findings.compute ~tree:head
              (kinds_of_strings [ "req" ])
              subjects [])))
    [
      ( "an in-force specification at position 0 covers the item it holds",
        [|
          in_force_container Kw.Spec "billing#auth";
          held_subject ~specification:0 Kw.Req "billing#held";
        |] );
      ( "an in-force design at position 0 covers the item it holds",
        [|
          in_force_container Kw.Design "billing";
          held_subject ~design:0 Kw.Req "billing#held";
        |] );
    ];
  List.iter
    (fun (label, subjects) ->
      assert_invalid_arg_msg label not_container (fun () ->
          ignore (Approval_findings.compute ~tree:head kinds subjects [])))
    [
      ( "a specification position that names a design",
        [|
          in_force_container Kw.Design "billing";
          held_subject ~specification:0 Kw.Req "billing#held";
        |] );
      ( "a design position that names a specification",
        [|
          in_force_container Kw.Spec "billing#auth";
          held_subject ~design:0 Kw.Req "billing#held";
        |] );
      ( "a design position at the length of the subjects",
        [| held_subject ~design:1 Kw.Req "billing#held" |] );
    ];
  let cited_subjects spec_state req_state =
    [|
      {
        (in_force_container Kw.Spec "billing#auth") with
        own_state = spec_state;
      };
      {
        (held_subject ~specification:0 Kw.Req "billing#cited") with
        own_state = req_state;
        in_force = true;
      };
    |]
  in
  let cited_edge ?(kind = Citation.Satisfies) ?(fits = true) () =
    {
      Approval_findings.kind;
      fits;
      subject = single_edge_subj;
      cited = Some 1;
      location = None;
    }
  in
  List.iter
    (fun (label, spec_state, req_state, edge, expected) ->
      Alcotest.(check (list string))
        label expected
        (List.filter_map
           (fun f ->
             if finding_class_str f = "unapproved-req" then
               Some (finding_subject_str f)
             else None)
           (Approval_findings.compute ~tree:head kinds
              (cited_subjects spec_state req_state)
              [ edge ])))
    [
      ( "an edge to an approved requirement in an approved specification",
        Approval_state.Approved,
        Approval_state.Approved,
        cited_edge (),
        [] );
      ( "an edge to an approved requirement in an unapproved specification",
        Approval_state.Neither,
        Approval_state.Approved,
        cited_edge (),
        [ "src/a.ml@L3C4" ] );
      ( "an edge to an unapproved requirement in an approved specification",
        Approval_state.Approved,
        Approval_state.Declined,
        cited_edge (),
        [ "src/a.ml@L3C4" ] );
      ( "an edge that does not fit its kind",
        Approval_state.Approved,
        Approval_state.Neither,
        cited_edge ~fits:false (),
        [] );
      ( "a cites edge",
        Approval_state.Approved,
        Approval_state.Neither,
        cited_edge ~kind:Citation.Cites (),
        [] );
      ( "a verifies edge",
        Approval_state.Approved,
        Approval_state.Neither,
        cited_edge ~kind:Citation.Verifies (),
        [ "src/a.ml@L3C4" ] );
    ];
  Alcotest.(check int)
    "an edge to an approved requirement outside a specification gives no \
     finding"
    0
    (List.length
       (Approval_findings.compute ~tree:head kinds
          [|
            {
              (held_subject Kw.Req "billing#cited") with
              own_state = Approval_state.Approved;
              in_force = true;
            };
          |]
          [ { (cited_edge ()) with cited = Some 0 } ]));
  assert_invalid_arg_msg "specification index out of bounds" not_container
    (fun () ->
      ignore
        (Approval_findings.compute ~tree:head kinds
           [|
             {
               Approval_findings.kind = Kw.Req;
               name = text "a";
               own_state = Approval_state.Neither;
               in_force = true;
               specification = Some 1;
               design = None;
               location = None;
             };
           |]
           []));
  assert_invalid_arg_msg "design index out of bounds" not_container (fun () ->
      ignore
        (Approval_findings.compute ~tree:head kinds
           [|
             {
               Approval_findings.kind = Kw.Req;
               name = text "a";
               own_state = Approval_state.Neither;
               in_force = true;
               specification = None;
               design = Some (-1);
               location = None;
             };
           |]
           []));
  assert_invalid_arg_msg "edge cited index out of bounds" outside (fun () ->
      ignore
        (Approval_findings.compute ~tree:head kinds [||]
           [
             {
               Approval_findings.kind = Citation.Satisfies;
               fits = true;
               subject = single_edge_subj;
               cited = Some 0;
               location = None;
             };
           ]));
  assert_invalid_arg "invalid finding subject with newline" (fun () ->
      ignore
        (Approval_findings.compute ~tree:head kinds
           [|
             {
               Approval_findings.kind = Kw.Req;
               name = text "bad\nname";
               own_state = Approval_state.Neither;
               in_force = true;
               specification = None;
               design = None;
               location = None;
             };
           |]
           []))

(* @verifies approval#give-approval-findings@r1
   The test checks Approval_findings.node cross-file (tree, content-id)
   joining, OR of in-force across duplicate retirement records, subject-order
   location choice, ignoring non-selected slots, and Run_fault.Invalid_input
   on missing records or decode errors. *)
let test_approval_findings_node_unit () =
  let head = slot "head" in
  let kinds = kinds_of_strings [ "req"; "spec" ] in
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let s = decl_obj Kw.Spec "billing#auth" ~label:"r1" "Spec." in
  let r = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let d_id = Object.content_id d in
  let s_id = Object.content_id s in
  let r_id = Object.content_id r in
  let nd = Approval_findings.node kinds ~trees:[ head ] in
  let desc = Node.descriptor nd in
  Alcotest.(check string)
    "node name is approval-findings" "approval-findings"
    (Node_name.to_string (Node_descriptor.name desc));
  Alcotest.(check (list string))
    "required inputs"
    [ "approval-states"; "declared-items"; "edges"; "retirement" ]
    (List.sort String.compare
       (List.map Stream_name.to_string (Node_descriptor.required_inputs desc)));
  let run_findings ~decls ~edges ~states ~retirements =
    let g =
      unwrap_ok "findings graph"
        (Graph.make
           ~streams:
             [
               (stream "declared-items", Stream_kind.Json_value);
               (stream "edges", Stream_kind.Json_value);
               (stream "approval-states", Stream_kind.Json_value);
               (stream "retirement", Stream_kind.Json_value);
               (stream "raw-findings", Stream_kind.Finding);
             ]
           ~sources:
             [
               stream "declared-items";
               stream "edges";
               stream "approval-states";
               stream "retirement";
             ]
           [ nd; pass_through_findings_node () ])
    in
    Posix_run.run g
      ~sources:
        [
          (stream "declared-items", decls);
          (stream "edges", edges);
          (stream "approval-states", states);
          (stream "retirement", retirements);
        ]
      ~slots:[] ~store:None
  in
  let mk_state tree_s obj own state =
    match Object.view obj with
    | Object.Declared_item { kind; name; _ } ->
        Approval_state.Record.to_json
          {
            Approval_state.Record.tree = tree_s;
            content_id = Object.content_id obj;
            kind;
            name;
            own_state = own;
            state;
          }
    | _ -> Alcotest.fail "not declared"
  in
  let mk_ret tree_s obj state in_force =
    match Object.view obj with
    | Object.Declared_item { kind; name; _ } ->
        Retirement.Record.to_json
          (Retirement.Record.Item
             {
               tree = tree_s;
               content_id = Object.content_id obj;
               kind;
               name;
               state;
               deprecated = false;
               in_force;
             })
    | _ -> Alcotest.fail "not declared"
  in
  let decls =
    [
      declared_record_json ~tree:"head" ~file:"b.md" ~line:10 ~col:1 ~end_col:15
        r;
      declared_record_json ~tree:"head" ~file:"a.md" ~line:3 ~col:1 ~end_col:15
        r;
      declared_record_json ~tree:"other" ~file:"z.md" s;
    ]
  in
  let states =
    [ mk_state "head" r Approval_state.Neither Approval_state.Neither ]
  in
  let eff_sup =
    Retirement.Record.to_json
      (Retirement.Record.Effective_supersedes
         { tree = "head"; source_id = r_id; cited_id = r_id })
  in
  let retirements =
    [
      mk_ret "head" r Approval_state.Neither false;
      eff_sup;
      mk_ret "head" r Approval_state.Neither true;
    ]
  in
  let pin_r =
    Object.content_id
      (unwrap_some "pin"
         (Object.pin ~name:(text "billing#limit") ~label:(text "r1")))
  in
  let edges =
    [
      edge_record_json ~tree:"head" ~kind:Citation.Satisfies ~file:"src/x.ml"
        ~line:4 ~col:2 ~end_col:25 ~fits:true ~source_kind:"site"
        ~cited_kind:"declared" ~cited_id:r_id ~cited_item_kind:Kw.Req
        ~subject:"src/x.ml@L4C2" ~target_cid:pin_r ();
      edge_record_json ~tree:"head" ~kind:Citation.Verifies ~file:"test/y.ml"
        ~line:1 ~col:1 ~end_col:10 ~fits:true ~source_kind:"test"
        ~cited_kind:"declared" ~cited_id:s_id ~cited_item_kind:Kw.Spec
        ~subject:"test/y.ml@L1C1" ~target_cid:pin_r ();
    ]
  in
  let outcome =
    unwrap_ok "node joins duplicates with OR of in-force and subject order"
      (run_findings ~decls ~edges ~states ~retirements)
  in
  Alcotest.(check (list (pair string string)))
    "expected awaiting-approval and unapproved-req findings"
    [
      ("awaiting-approval", "req:billing#limit");
      ("unapproved-req", "src/x.ml@L4C2");
    ]
    (List.map
       (fun f -> (finding_class_str f, finding_subject_str f))
       outcome.findings);
  let await_f =
    List.find
      (fun f -> finding_class_str f = "awaiting-approval")
      outcome.findings
  in
  Alcotest.(check (option string))
    "subject order picks earliest file a.md over b.md" (Some "a.md")
    (Option.map
       (fun l -> Text.encode (Path.to_text (Location.path l)))
       (Finding_parts.location await_f));
  let r_alt1 = decl_obj Kw.Req "billing#same" ~label:"r1" "Body one." in
  let r_alt2 = decl_obj Kw.Req "billing#same" ~label:"r2" "Body two." in
  let r_first, r_second =
    if
      Content_id.compare (Object.content_id r_alt1) (Object.content_id r_alt2)
      < 0
    then (r_alt1, r_alt2)
    else (r_alt2, r_alt1)
  in
  let outcome_cid_order =
    unwrap_ok "subject order prefers smaller content-id over smaller file path"
      (run_findings
         ~decls:
           [
             declared_record_json ~tree:"head" ~file:"a.md" ~line:1 ~col:1
               ~end_col:10 r_second;
             declared_record_json ~tree:"head" ~file:"z.md" ~line:9 ~col:1
               ~end_col:10 r_first;
           ]
         ~edges:[]
         ~states:
           [
             mk_state "head" r_first Approval_state.Neither
               Approval_state.Neither;
             mk_state "head" r_second Approval_state.Neither
               Approval_state.Neither;
           ]
         ~retirements:
           [
             mk_ret "head" r_first Approval_state.Neither true;
             mk_ret "head" r_second Approval_state.Neither true;
           ])
  in
  let cid_f =
    List.find
      (fun f -> finding_class_str f = "awaiting-approval")
      outcome_cid_order.findings
  in
  Alcotest.(check (option string))
    "smaller content-id in z.md beats larger content-id in a.md" (Some "z.md")
    (Option.map
       (fun l -> Text.encode (Path.to_text (Location.path l)))
       (Finding_parts.location cid_f));
  assert_invalid_input "missing approval-states record"
    (run_findings
       ~decls:[ declared_record_json ~tree:"head" ~file:"a.md" r ]
       ~edges:[] ~states:[]
       ~retirements:[ mk_ret "head" r Approval_state.Neither true ]);
  assert_invalid_input "missing retirement item record"
    (run_findings
       ~decls:[ declared_record_json ~tree:"head" ~file:"a.md" r ]
       ~edges:[] ~states ~retirements:[ eff_sup ]);
  assert_invalid_input "dangling design-id"
    (run_findings
       ~decls:
         [ declared_record_json ~tree:"head" ~file:"a.md" ~design_id:d_id r ]
       ~edges:[] ~states
       ~retirements:[ mk_ret "head" r Approval_state.Neither true ]);
  assert_invalid_input "dangling specification-id"
    (run_findings
       ~decls:[ declared_record_json ~tree:"head" ~file:"a.md" ~spec_id:s_id r ]
       ~edges:[] ~states
       ~retirements:[ mk_ret "head" r Approval_state.Neither true ]);
  assert_invalid_input "malformed edge record"
    (run_findings ~decls:[]
       ~edges:[ jobj [ ("tree", jstr "head") ] ]
       ~states:[] ~retirements:[]);
  assert_invalid_input "malformed approval-states record"
    (run_findings ~decls:[] ~edges:[]
       ~states:[ jobj [ ("bad", jint 1) ] ]
       ~retirements:[]);
  assert_invalid_input "malformed retirement record"
    (run_findings ~decls:[] ~edges:[] ~states:[]
       ~retirements:[ jobj [ ("bad", jint 1) ] ])

(* @verifies approval#give-approval-findings@r1
   The test checks that Approval_findings.node produces identical findings
   regardless of the arrival order of declared-items, edges, approval-states,
   and retirement records. *)
let prop_approval_findings_node_permutation =
  let head = slot "head" in
  let kinds = kinds_of_strings [ "req"; "spec" ] in
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let s = decl_obj Kw.Spec "billing#auth" ~label:"r1" "Spec." in
  let r1 = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let r2 = decl_obj Kw.Req "billing#fee" ~label:"r1" "Fee." in
  let d_id = Object.content_id d in
  let s_id = Object.content_id s in
  let r1_id = Object.content_id r1 in
  let r2_id = Object.content_id r2 in
  let decls =
    [
      declared_record_json ~tree:"head" ~file:"a.md" ~line:1 ~col:1 ~end_col:10
        d;
      declared_record_json ~tree:"head" ~file:"b.md" ~line:2 ~col:1 ~end_col:12
        ~design_id:d_id s;
      declared_record_json ~tree:"head" ~file:"c.md" ~line:4 ~col:1 ~end_col:15
        ~design_id:d_id ~spec_id:s_id r1;
      declared_record_json ~tree:"head" ~file:"d.md" ~line:1 ~col:1 ~end_col:15
        ~design_id:d_id ~spec_id:s_id r1;
      declared_record_json ~tree:"head" ~file:"e.md" ~line:6 ~col:1 ~end_col:15
        ~design_id:d_id ~spec_id:s_id r2;
    ]
  in
  let mk_st obj own state =
    match Object.view obj with
    | Object.Declared_item { kind; name; _ } ->
        Approval_state.Record.to_json
          {
            tree = "head";
            content_id = Object.content_id obj;
            kind;
            name;
            own_state = own;
            state;
          }
    | _ -> Alcotest.fail "not declared"
  in
  let mk_rt obj state in_force =
    match Object.view obj with
    | Object.Declared_item { kind; name; _ } ->
        Retirement.Record.to_json
          (Retirement.Record.Item
             {
               tree = "head";
               content_id = Object.content_id obj;
               kind;
               name;
               state;
               deprecated = false;
               in_force;
             })
    | _ -> Alcotest.fail "not declared"
  in
  let states =
    [
      mk_st d Approval_state.Approved Approval_state.Neither;
      mk_st s Approval_state.Approved Approval_state.Neither;
      mk_st r1 Approval_state.Declined Approval_state.Declined;
      mk_st r2 Approval_state.Neither Approval_state.Neither;
    ]
  in
  let retirements =
    [
      mk_rt d Approval_state.Neither true;
      mk_rt s Approval_state.Neither true;
      mk_rt r1 Approval_state.Declined false;
      mk_rt r1 Approval_state.Declined true;
      mk_rt r2 Approval_state.Neither true;
    ]
  in
  let pin_r1 =
    Object.content_id
      (unwrap_some "pin"
         (Object.pin ~name:(text "billing#limit") ~label:(text "r1")))
  in
  let pin_r2 =
    Object.content_id
      (unwrap_some "pin"
         (Object.pin ~name:(text "billing#fee") ~label:(text "r1")))
  in
  let edges =
    [
      edge_record_json ~tree:"head" ~kind:Citation.Satisfies ~file:"src/a.ml"
        ~line:3 ~col:1 ~end_col:12 ~fits:true ~source_kind:"site"
        ~cited_kind:"declared" ~cited_id:r1_id ~cited_item_kind:Kw.Req
        ~subject:"src/a.ml@L3C1" ~target_cid:pin_r1 ();
      edge_record_json ~tree:"head" ~kind:Citation.Verifies ~file:"test/b.ml"
        ~line:7 ~col:1 ~end_col:12 ~fits:true ~source_kind:"test"
        ~cited_kind:"declared" ~cited_id:r2_id ~cited_item_kind:Kw.Req
        ~subject:"test/b.ml@L7C1" ~target_cid:pin_r2 ();
    ]
  in
  let run_once ds es ss rs =
    let g =
      unwrap_ok "perm findings graph"
        (Graph.make
           ~streams:
             [
               (stream "declared-items", Stream_kind.Json_value);
               (stream "edges", Stream_kind.Json_value);
               (stream "approval-states", Stream_kind.Json_value);
               (stream "retirement", Stream_kind.Json_value);
               (stream "raw-findings", Stream_kind.Finding);
             ]
           ~sources:
             [
               stream "declared-items";
               stream "edges";
               stream "approval-states";
               stream "retirement";
             ]
           [
             Approval_findings.node kinds ~trees:[ head ];
             pass_through_findings_node ();
           ])
    in
    let outcome =
      unwrap_ok "perm findings run"
        (Posix_run.run g
           ~sources:
             [
               (stream "declared-items", ds);
               (stream "edges", es);
               (stream "approval-states", ss);
               (stream "retirement", rs);
             ]
           ~slots:[] ~store:None)
    in
    outcome.findings
  in
  let expected = run_once decls edges states retirements in
  property ~count:80 ~name:"Approval_findings.node is permutation invariant"
    ~print:(fun _ -> "permutation")
    (Gen.quad
       (Gen.list_size (Gen.return (List.length decls)) (Gen.int_range 0 10000))
       (Gen.list_size (Gen.return (List.length edges)) (Gen.int_range 0 10000))
       (Gen.list_size (Gen.return (List.length states)) (Gen.int_range 0 10000))
       (Gen.list_size
          (Gen.return (List.length retirements))
          (Gen.int_range 0 10000)))
    (fun (dk, ek, sk, rk) ->
      let got =
        run_once
          (shuffle_with_keys decls dk)
          (shuffle_with_keys edges ek)
          (shuffle_with_keys states sk)
          (shuffle_with_keys retirements rk)
      in
      List.length got = List.length expected
      && List.for_all2 Finding_parts.equal got expected)

(* @verifies approval#give-subject-states@r1
   The test checks that the approval-states node takes a declared-items record
   that holds every optional member, and that the node ends the run with an
   invalid-input fault for each declared-items record that breaks the
   declared-items schema or whose members do not agree with its object. *)
let test_declared_items_decoding () =
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let s = decl_obj Kw.Spec "billing#auth" ~label:"r1" "Spec." in
  let r = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let r2 = decl_obj Kw.Req "billing#fee" ~label:"r1" "Fee." in
  let d_id = Object.content_id d in
  let s_id = Object.content_id s in
  let r2_id = Object.content_id r2 in
  let kinds = kinds_of_strings [ "design"; "spec"; "req" ] in
  let run decls =
    run_states_node kinds ~trees:[ (slot "head", None) ] ~decls ~objs:[]
  in
  let valid =
    declared_record_json ~tree:"head" ~file:"c.md" ~line:2 ~col:1 ~end_col:10
      ~design:"billing" ~design_id:d_id ~spec:"billing#auth" ~spec_id:s_id r
  in
  let containers =
    [
      declared_record_json ~tree:"head" ~file:"a.md" d;
      declared_record_json ~tree:"head" ~file:"b.md" ~design:"billing"
        ~design_id:d_id s;
    ]
  in
  let recs, _ =
    unwrap_ok "a record with every optional member decodes"
      (run (valid :: containers))
  in
  Alcotest.(check int)
    "three items give three approval-states records" 3 (List.length recs);
  let pos line column = jobj [ ("line", jint line); ("column", jint column) ] in
  List.iter
    (fun (label, record) ->
      assert_invalid_input
        ("declared-items record with " ^ label)
        (run (record :: containers)))
    [
      ("an unlisted member", set_member "extra" (jint 1) valid);
      ( "an unlisted member in at",
        set_member "at"
          (jobj [ ("line", jint 2); ("column", jint 1); ("x", jint 0) ])
          valid );
      ( "an unlisted member in after",
        set_member "after"
          (jobj [ ("line", jint 2); ("column", jint 10); ("x", jint 0) ])
          valid );
      ( "an unlisted member in declaration-span",
        set_member "declaration-span"
          (jobj [ ("from", jint 0); ("to", jint 10); ("x", jint 0) ])
          valid );
      ("no tree", drop_member "tree" valid);
      ("no kind", drop_member "kind" valid);
      ("no name", drop_member "name" valid);
      ("no file", drop_member "file" valid);
      ("no at", drop_member "at" valid);
      ("no after", drop_member "after" valid);
      ("no declaration-span", drop_member "declaration-span" valid);
      ("no content-id", drop_member "content-id" valid);
      ("no content-hash", drop_member "content-hash" valid);
      ("no object", drop_member "object" valid);
      ("no deprecated", drop_member "deprecated" valid);
      ("no slug-owner", drop_member "slug-owner" valid);
      ("a tree that is no slot name", set_member "tree" (jstr "bad/slot") valid);
      ( "a kind that is no declared-item kind",
        set_member "kind" (jstr "example") valid );
      ("a name that is no string", set_member "name" (jint 1) valid);
      ("a file that is no path", set_member "file" (jstr "../escape.md") valid);
      ("a zero line", set_member "at" (pos 0 1) valid);
      ("a position that is no object", set_member "at" (jint 1) valid);
      ( "a column that is no integer",
        set_member "at" (jobj [ ("line", jint 2); ("column", jstr "1") ]) valid
      );
      ("inverted positions", set_member "at" (pos 5 1) valid);
      ( "a slice member that is no integer",
        set_member "declaration-span"
          (jobj [ ("from", jstr "0"); ("to", jint 10) ])
          valid );
      ( "a deprecated member that is no boolean",
        set_member "deprecated" (jstr "false") valid );
      ( "a slug-owner member that is no boolean",
        set_member "slug-owner" (jstr "false") valid );
      ("a design member that is no string", set_member "design" (jint 1) valid);
      ( "a specification member that is no string",
        set_member "specification" (jint 1) valid );
      ( "an object that is no canonical object",
        set_member "object" (jobj [ ("kind", jstr "nope") ]) valid );
      ( "an object that is no declared item",
        set_member "object"
          (Object.json (approval_obj "Ada" (Object.content_id r)))
          valid );
      ( "a content-id that is no content ID",
        set_member "content-id" (jstr "not-a-cid") valid );
      ( "a content-id of another object",
        set_member "content-id" (Content_id.to_json r2_id) valid );
      ( "a kind other than the kind of the object",
        set_member "kind" (jstr "spec") valid );
      ( "a name other than the name of the object",
        set_member "name" (jstr "billing#other") valid );
      ( "a content-hash of another object",
        set_member "content-hash"
          (jstr (Object.content_hash r2 :> string))
          valid );
      ( "a design-id that is no content ID",
        set_member "design-id" (jstr "not-a-cid") valid );
      ( "a design-id of a spec",
        set_member "design-id" (Content_id.to_json s_id) valid );
      ( "a design-id of a name object",
        set_member "design-id"
          (jstr "name:00000000000000000000000000000000")
          valid );
      ( "a specification-id of a design",
        set_member "specification-id" (Content_id.to_json d_id) valid );
      ( "a specification-id of an unknown object kind",
        set_member "specification-id"
          (jstr "task:00000000000000000000000000000000")
          valid );
    ]

(* @verifies approval#give-approval-findings@r1
   The test checks that the approval-findings node takes each source kind,
   each optional member, and the cited kinds external and none of an edges
   record, that an edge whose cited kind is external or none gives no
   unapproved-req finding, and that the node ends the run with an
   invalid-input fault for each edges record that breaks the edges schema. *)
let test_edges_decoding () =
  let head = slot "head" in
  let r = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let r_id = Object.content_id r in
  let pin_r = pin_id "billing#limit" "r1" in
  let kinds = kinds_of_strings [ "req" ] in
  let run edges =
    run_findings_node kinds ~trees:[ head ]
      ~decls:[ declared_record_json ~tree:"head" ~file:"a.md" r ]
      ~edges
      ~states:[ state_json r Approval_state.Neither Approval_state.Neither ]
      ~retirements:[ retirement_json r true ]
  in
  let edge ~cited_kind ?cited_id () =
    edge_record_json ~tree:"head" ~kind:Citation.Satisfies ~file:"src/a.ml"
      ~line:4 ~col:2 ~end_col:20 ~fits:true ~source_kind:"site" ~cited_kind
      ?cited_id ~subject:"src/a.ml@L4C2" ~target_cid:pin_r ()
  in
  let valid = edge ~cited_kind:"declared" ~cited_id:r_id () in
  let awaiting = ("awaiting-approval", "req:billing#limit") in
  let unapproved = ("unapproved-req", "src/a.ml@L4C2") in
  let check_pairs label expected edges =
    Alcotest.(check (list (pair string string)))
      label expected
      (class_subject_pairs (unwrap_ok label (run edges)))
  in
  check_pairs "a declared edge gives unapproved-req" [ awaiting; unapproved ]
    [ valid ];
  List.iter
    (fun source_kind ->
      check_pairs
        ("the source kind " ^ source_kind ^ " decodes")
        [ awaiting; unapproved ]
        [ set_member "source-kind" (jstr source_kind) valid ])
    [ "declared"; "example"; "site"; "test"; "none" ];
  check_pairs "every optional member decodes" [ awaiting; unapproved ]
    [
      valid
      |> set_member "target-name" (jstr "billing#limit")
      |> set_member "target-label" (jstr "r1")
      |> set_member "source-id" (jstr "test/b.ml#1")
      |> set_member "source-parent-id" (Content_id.to_json r_id)
      |> set_member "cited-item-kind" (jstr "req");
    ];
  check_pairs "an external edge with a cited-id gives no unapproved-req"
    [ awaiting ]
    [ set_member "cited-id" (jstr "rfc:9110") (edge ~cited_kind:"external" ()) ];
  check_pairs "an external edge without a cited-id gives no unapproved-req"
    [ awaiting ]
    [ edge ~cited_kind:"external" () ];
  check_pairs "a none edge gives no unapproved-req" [ awaiting ]
    [ edge ~cited_kind:"none" () ];
  let pos line column = jobj [ ("line", jint line); ("column", jint column) ] in
  List.iter
    (fun (label, record) ->
      assert_invalid_input ("edges record with " ^ label) (run [ record ]))
    [
      ("an unlisted member", set_member "extra" (jint 1) valid);
      ( "an unlisted member in at",
        set_member "at"
          (jobj [ ("line", jint 4); ("column", jint 2); ("x", jint 0) ])
          valid );
      ( "an unlisted member in after",
        set_member "after"
          (jobj [ ("line", jint 4); ("column", jint 20); ("x", jint 0) ])
          valid );
      ( "an unlisted member in span",
        set_member "span"
          (jobj [ ("from", jint 0); ("to", jint 10); ("x", jint 0) ])
          valid );
      ("no tree", drop_member "tree" valid);
      ("no kind", drop_member "kind" valid);
      ("no file", drop_member "file" valid);
      ("no at", drop_member "at" valid);
      ("no after", drop_member "after" valid);
      ("no span", drop_member "span" valid);
      ("no to", drop_member "to" valid);
      ("no fits", drop_member "fits" valid);
      ("no source-kind", drop_member "source-kind" valid);
      ("no cited-kind", drop_member "cited-kind" valid);
      ("no subject", drop_member "subject" valid);
      ( "a kind that is no citation kind",
        set_member "kind" (jstr "judges") valid );
      ("a kind that is no string", set_member "kind" (jint 1) valid);
      ("a file that is no path", set_member "file" (jstr "../escape.ml") valid);
      ("inverted positions", set_member "at" (pos 9 1) valid);
      ("a to that is no content ID", set_member "to" (jstr "not-a-cid") valid);
      ( "a to that names a declared item",
        set_member "to" (Content_id.to_json r_id) valid );
      ( "a target-name that is no string",
        set_member "target-name" (jint 1) valid );
      ("a fits member that is no boolean", set_member "fits" (jstr "true") valid);
      ("an unknown source kind", set_member "source-kind" (jstr "mystery") valid);
      ( "a source-parent-id that is no content ID",
        set_member "source-parent-id" (jstr "not-a-cid") valid );
      ("an unknown cited kind", set_member "cited-kind" (jstr "mystery") valid);
      ("a misspelled cited kind", set_member "cited-kind" (jstr "declard") valid);
      ("an empty cited kind", set_member "cited-kind" (jstr "") valid);
      ("a cited kind that is no string", set_member "cited-kind" (jint 1) valid);
      ("a declared cited kind with no cited-id", edge ~cited_kind:"declared" ());
      ( "a declared cited kind with a cited-id that is no content ID",
        set_member "cited-id" (jstr "not-a-cid") valid );
      ( "a declared cited kind with the cited-id of a pin",
        set_member "cited-id" (Content_id.to_json pin_r) valid );
      ( "a none cited kind with a cited-id",
        edge ~cited_kind:"none" ~cited_id:r_id () );
      ( "a cited-item-kind that is no declared-item kind",
        set_member "cited-item-kind" (jstr "example") valid );
      ("an empty subject", set_member "subject" (jstr "") valid);
      ("a subject with a leading space", set_member "subject" (jstr " a") valid);
    ]

(* @verifies approval#give-subject-states@r1
   The test checks that two identical declarations of a design in two files
   give one approval-states record, whose state conjoins every item that the
   design holds, and that the approval-states node gives no output for an
   empty list of trees and one output for each tree of a list of two trees. *)
let test_subject_states_node_duplicates_and_trees () =
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let r = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let d_id = Object.content_id d in
  let r_id = Object.content_id r in
  let kinds = kinds_of_strings [ "design"; "req" ] in
  let head = slot "head" in
  let base = slot "base" in
  let decls tree =
    [
      declared_record_json ~tree ~file:"a.md" d;
      declared_record_json ~tree ~file:"b.md" d;
      declared_record_json ~tree ~file:"c.md" ~design:"billing" ~design_id:d_id
        r;
    ]
  in
  let states_of recs =
    List.map
      (fun (x : Approval_state.Record.t) ->
        ( x.tree,
          Content_id.to_string x.content_id,
          Approval_state.to_string x.own_state,
          Approval_state.to_string x.state ))
      recs
    |> List.sort compare
  in
  let state_rows =
    Alcotest.(list (pair (pair string string) (pair string string)))
  in
  let rows l = List.map (fun (a, b, c, e) -> ((a, b), (c, e))) l in
  let d_s = Content_id.to_string d_id in
  let r_s = Content_id.to_string r_id in
  List.iter
    (fun (label, ds) ->
      let recs, _ =
        unwrap_ok label
          (run_states_node kinds
             ~trees:[ (head, None) ]
             ~decls:ds
             ~objs:[ envelope_json ~tree:"head" (approval_obj "Ada" d_id) ])
      in
      Alcotest.check state_rows
        ("one record for the duplicate design, which holds an unapproved \
          requirement: " ^ label)
        (rows
           (List.sort compare
              [
                ("head", d_s, "approved", "neither");
                ("head", r_s, "neither", "neither");
              ]))
        (rows (states_of recs)))
    [
      ("declaration order", decls "head");
      ("reversed declaration order", List.rev (decls "head"));
    ];
  let recs_approved, _ =
    unwrap_ok "duplicate design with an approved requirement"
      (run_states_node kinds
         ~trees:[ (head, None) ]
         ~decls:(decls "head")
         ~objs:
           [
             envelope_json ~tree:"head" (approval_obj "Ada" d_id);
             envelope_json ~tree:"head" (approval_obj "Ada" r_id);
           ])
  in
  Alcotest.check state_rows
    "the duplicate design is approved when its requirement is approved"
    (rows
       (List.sort compare
          [
            ("head", d_s, "approved", "approved");
            ("head", r_s, "approved", "approved");
          ]))
    (rows (states_of recs_approved));
  let bad_j =
    approval_obj
      ~revises:[ cid "approval:00000000000000000000000000000000" ]
      "Bo" r_id
  in
  let objs =
    [
      envelope_json ~tree:"head" (approval_obj "Ada" d_id);
      envelope_json ~tree:"head" (approval_obj "Ada" r_id);
      envelope_json ~tree:"base" bad_j;
    ]
  in
  let recs_none, findings_none =
    unwrap_ok "an empty list of trees"
      (run_states_node kinds ~trees:[]
         ~decls:(decls "head" @ decls "base")
         ~objs)
  in
  Alcotest.(check int)
    "an empty list of trees gives no record" 0 (List.length recs_none);
  Alcotest.(check int)
    "an empty list of trees gives no finding" 0
    (List.length findings_none);
  let recs_two, findings_two =
    unwrap_ok "a list of two trees"
      (run_states_node kinds
         ~trees:[ (head, None); (base, None) ]
         ~decls:(decls "head" @ decls "base")
         ~objs)
  in
  Alcotest.check state_rows "each of two trees gives its own records"
    (rows
       (List.sort compare
          [
            ("base", d_s, "neither", "neither");
            ("base", r_s, "neither", "neither");
            ("head", d_s, "approved", "approved");
            ("head", r_s, "approved", "approved");
          ]))
    (rows (states_of recs_two));
  Alcotest.(check bool)
    "the base tree gives the unaccepted-statement finding of its judgment" true
    (List.length findings_two = 1
    && List.for_all2 Finding_parts.equal findings_two
         [ Store_checks.unaccepted_statement ~tree:base bad_j ])

(* @verifies approval#give-approval-findings@r1
   The test checks that the approval-findings node reads the approval-states,
   retirement, and edges records of the selected tree only, gives no
   unapproved-req finding for an edge that cites an item of a kind other than
   requirement and schema, gives no output for an empty list of trees, gives
   the findings of each tree of a list of two trees, and orders duplicate
   declarations in one file by line and then by column. *)
let test_approval_findings_node_slots_and_order () =
  let head = slot "head" in
  let base = slot "base" in
  let all_kinds =
    kinds_of_strings
      [ "atom"; "decision"; "design"; "req"; "schema"; "spec"; "term" ]
  in
  let r = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let r_id = Object.content_id r in
  let pin_r = pin_id "billing#limit" "r1" in
  let satisfies ?(tree = "head") cited_id =
    edge_record_json ~tree ~kind:Citation.Satisfies ~file:"src/a.ml" ~line:4
      ~col:2 ~end_col:20 ~fits:true ~source_kind:"site" ~cited_kind:"declared"
      ~cited_id ~subject:"src/a.ml@L4C2" ~target_cid:pin_r ()
  in
  List.iter
    (fun (obj, subject, gives_finding) ->
      let findings =
        unwrap_ok subject
          (run_findings_node all_kinds ~trees:[ head ]
             ~decls:[ declared_record_json ~tree:"head" ~file:"a.md" obj ]
             ~edges:[ satisfies (Object.content_id obj) ]
             ~states:
               [ state_json obj Approval_state.Neither Approval_state.Neither ]
             ~retirements:[ retirement_json obj true ])
      in
      Alcotest.(check (list (pair string string)))
        ("a fitting satisfies edge that cites " ^ subject)
        (("awaiting-approval", subject)
        ::
        (if gives_finding then [ ("unapproved-req", "src/a.ml@L4C2") ] else [])
        )
        (class_subject_pairs findings))
    [
      (decl_obj Kw.Atom "billing#ok" ~label:"r1" "A.", "atom:billing#ok", false);
      ( decl_obj Kw.Decision "use-json" ~label:"r1" "D.",
        "decision:use-json",
        false );
      (decl_obj Kw.Design "billing" ~label:"r1" "D.", "design:billing", false);
      ( decl_obj Kw.Spec "billing#auth" ~label:"r1" "S.",
        "spec:billing#auth",
        false );
      (decl_obj Kw.Term "billing#rate" "T.", "term:billing#rate", false);
      (r, "req:billing#limit", true);
      ( decl_obj Kw.Schema "billing#rec" ~label:"r1" "S.",
        "schema:billing#rec",
        true );
    ];
  let kinds = kinds_of_strings [ "req" ] in
  let decl_r = declared_record_json ~tree:"head" ~file:"a.md" r in
  let head_state = state_json r Approval_state.Neither Approval_state.Neither in
  let base_state =
    state_json ~tree:"base" r Approval_state.Neither Approval_state.Neither
  in
  assert_invalid_input "an approval-states record of another tree only"
    (run_findings_node kinds ~trees:[ head ] ~decls:[ decl_r ] ~edges:[]
       ~states:[ base_state ]
       ~retirements:[ retirement_json r true ]);
  assert_invalid_input "a retirement record of another tree only"
    (run_findings_node kinds ~trees:[ head ] ~decls:[ decl_r ] ~edges:[]
       ~states:[ head_state ]
       ~retirements:[ retirement_json ~tree:"base" r true ]);
  Alcotest.(check (list (pair string string)))
    "an in-force retirement record of another tree does not cover the item" []
    (class_subject_pairs
       (unwrap_ok "retirement of another tree"
          (run_findings_node kinds ~trees:[ head ] ~decls:[ decl_r ] ~edges:[]
             ~states:[ head_state ]
             ~retirements:
               [ retirement_json r false; retirement_json ~tree:"base" r true ])));
  Alcotest.(check (list (pair string string)))
    "an edge of another tree gives no unapproved-req"
    [ ("awaiting-approval", "req:billing#limit") ]
    (class_subject_pairs
       (unwrap_ok "edge of another tree"
          (run_findings_node kinds ~trees:[ head ] ~decls:[ decl_r ]
             ~edges:[ satisfies ~tree:"base" r_id ]
             ~states:[ head_state ]
             ~retirements:[ retirement_json r true ])));
  let both_decls =
    [ decl_r; declared_record_json ~tree:"base" ~file:"a.md" r ]
  in
  let both_edges = [ satisfies r_id; satisfies ~tree:"base" r_id ] in
  let both_states = [ head_state; base_state ] in
  let both_retirements =
    [ retirement_json r true; retirement_json ~tree:"base" r true ]
  in
  Alcotest.(check int)
    "an empty list of trees gives no finding" 0
    (List.length
       (unwrap_ok "empty list of trees"
          (run_findings_node kinds ~trees:[] ~decls:both_decls ~edges:both_edges
             ~states:both_states ~retirements:both_retirements)));
  let two =
    unwrap_ok "two trees"
      (run_findings_node kinds ~trees:[ head; base ] ~decls:both_decls
         ~edges:both_edges ~states:both_states ~retirements:both_retirements)
  in
  Alcotest.(check (list (pair string (pair string string))))
    "each of two trees gives its own findings"
    (List.sort compare
       [
         ("base", ("awaiting-approval", "req:billing#limit"));
         ("base", ("unapproved-req", "src/a.ml@L4C2"));
         ("head", ("awaiting-approval", "req:billing#limit"));
         ("head", ("unapproved-req", "src/a.ml@L4C2"));
       ])
    (List.sort compare
       (List.map
          (fun f ->
            ( Option.fold ~none:""
                ~some:(fun t -> Text.encode (Slot_name.to_text t))
                (Finding_parts.tree f),
              (finding_class_str f, finding_subject_str f) ))
          two));
  List.iter
    (fun (label, (l1, c1), (l2, c2), expected) ->
      let findings =
        unwrap_ok label
          (run_findings_node kinds ~trees:[ head ]
             ~decls:
               [
                 declared_record_json ~tree:"head" ~file:"a.md" ~line:l1 ~col:c1
                   ~end_col:30 r;
                 declared_record_json ~tree:"head" ~file:"a.md" ~line:l2 ~col:c2
                   ~end_col:30 r;
               ]
             ~edges:[] ~states:[ head_state ]
             ~retirements:[ retirement_json r true ])
      in
      check_location label (Some expected)
        (find_finding findings "awaiting-approval" "req:billing#limit"))
    [
      ( "the earlier line wins over the smaller column",
        (5, 1),
        (2, 9),
        loc_span "a.md" ~line:2 ~col:9 ~end_col:30 );
      ( "the smaller column wins on the same line",
        (3, 7),
        (3, 2),
        loc_span "a.md" ~line:3 ~col:2 ~end_col:30 );
    ]

(* @verifies approval#{give-judgment-acceptance@r1, give-judgment-check-findings@r1, give-subject-states@r1, give-approval-findings@r1}
   The test runs one end-to-end Dataflow graph wiring declared-items, edges,
   and store-objects through Subject_states.node, a compute-retirement node
   wrapping Sinter_ontology.Retirement.compute, Approval_findings.node, and a
   pass-through node to the finding sink, verifying cross-file containment,
   retirement via approved supersedes, and all five finding classes together. *)
let test_e2e_approval_pipeline () =
  let head = slot "head" in
  let kinds = kinds_of_strings [ "req"; "spec" ] in
  let design = decl_obj Kw.Design "billing" ~label:"r1" "Billing design." in
  let spec = decl_obj Kw.Spec "billing#auth" ~label:"r1" "Auth spec." in
  let req_declined = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let req_conflict = decl_obj Kw.Req "billing#fee" ~label:"r1" "Fee." in
  let req_new = decl_obj Kw.Req "billing#new-rule" ~label:"r2" "New rule." in
  let req_old = decl_obj Kw.Req "billing#old-rule" ~label:"r1" "Old rule." in
  let d_id = Object.content_id design in
  let s_id = Object.content_id spec in
  let dec_id = Object.content_id req_declined in
  let conf_id = Object.content_id req_conflict in
  let new_id = Object.content_id req_new in
  let old_id = Object.content_id req_old in
  let bad_j =
    approval_obj
      ~revises:[ cid "approval:00000000000000000000000000000000" ]
      "Ada" dec_id
  in
  let decls =
    [
      declared_record_json ~tree:"head" ~file:"docs/billing.md" ~line:2 ~col:1
        ~end_col:18 design;
      declared_record_json ~tree:"head" ~file:"docs/auth.md" ~line:3 ~col:1
        ~end_col:16 ~design:"billing" ~design_id:d_id spec;
      declared_record_json ~tree:"head" ~file:"docs/limit.md" ~line:4 ~col:1
        ~end_col:18 ~design:"billing" ~design_id:d_id ~spec:"billing#auth"
        ~spec_id:s_id req_declined;
      declared_record_json ~tree:"head" ~file:"docs/fee.md" ~line:5 ~col:1
        ~end_col:16 ~design:"billing" ~design_id:d_id ~spec:"billing#auth"
        ~spec_id:s_id req_conflict;
      declared_record_json ~tree:"head" ~file:"docs/new.md" ~line:2 ~col:1
        ~end_col:20 req_new;
      declared_record_json ~tree:"head" ~file:"docs/old.md" ~line:2 ~col:1
        ~end_col:20 req_old;
    ]
  in
  let pin_of name label =
    Object.content_id
      (unwrap_some "pin" (Object.pin ~name:(text name) ~label:(text label)))
  in
  let edges =
    [
      edge_record_json ~tree:"head" ~kind:Citation.Supersedes
        ~file:"docs/new.md" ~line:3 ~col:1 ~end_col:30 ~fits:true
        ~source_kind:"declared" ~source_id:new_id ~cited_kind:"declared"
        ~cited_id:old_id ~cited_item_kind:Kw.Req
        ~subject:
          (Content_id.to_string new_id
          ^ " supersedes "
          ^ Content_id.to_string (pin_of "billing#old-rule" "r1"))
        ~target_cid:(pin_of "billing#old-rule" "r1")
        ();
      edge_record_json ~tree:"head" ~kind:Citation.Satisfies ~file:"src/fee.ml"
        ~line:12 ~col:4 ~end_col:25 ~fits:true ~source_kind:"site"
        ~cited_kind:"declared" ~cited_id:conf_id ~cited_item_kind:Kw.Req
        ~subject:"src/fee.ml@L12C4"
        ~target_cid:(pin_of "billing#fee" "r1")
        ();
      edge_record_json ~tree:"head" ~kind:Citation.Verifies ~file:"test/old.ml"
        ~line:8 ~col:4 ~end_col:25 ~fits:true ~source_kind:"test"
        ~cited_kind:"declared" ~cited_id:old_id ~cited_item_kind:Kw.Req
        ~subject:"test/old.ml@L8C4"
        ~target_cid:(pin_of "billing#old-rule" "r1")
        ();
    ]
  in
  let store_objects =
    [
      envelope_json ~tree:"head" (approval_obj "Ada" s_id);
      envelope_json ~tree:"head" (decline_obj ~reason:"no" "Ada" dec_id);
      envelope_json ~tree:"head" (approval_obj "Ada" conf_id);
      envelope_json ~tree:"head" (decline_obj ~reason:"disagree" "Bo" conf_id);
      envelope_json ~tree:"head" (approval_obj "Ada" new_id);
      envelope_json ~tree:"head" bad_j;
    ]
  in
  let g =
    unwrap_ok "e2e graph"
      (Graph.make
         ~streams:
           [
             (stream "declared-items", Stream_kind.Json_value);
             (stream "edges", Stream_kind.Json_value);
             (stream "store-objects", Stream_kind.Canonical_object);
             (stream "approval-states", Stream_kind.Json_value);
             (stream "retirement", Stream_kind.Json_value);
             (stream "raw-findings", Stream_kind.Finding);
           ]
         ~sources:
           [ stream "declared-items"; stream "edges"; stream "store-objects" ]
         [
           Subject_states.node kinds ~persons:Persons.unbound
             ~trees:[ (head, None) ];
           compute_retirement_node ~trees:[ head ];
           Approval_findings.node kinds ~trees:[ head ];
           pass_through_findings_node ();
         ])
  in
  let outcome =
    unwrap_ok "e2e run"
      (Posix_run.run g
         ~sources:
           [
             (stream "declared-items", decls);
             (stream "edges", edges);
             (stream "store-objects", store_objects);
           ]
         ~slots:[] ~store:None)
  in
  let pairs =
    List.map
      (fun f -> (finding_class_str f, finding_subject_str f))
      outcome.findings
    |> List.sort (fun (c1, s1) (c2, s2) ->
        let c = String.compare c1 c2 in
        if c <> 0 then c else String.compare s1 s2)
  in
  Alcotest.(check (list (pair string string)))
    "all five finding classes emitted and retired item excluded"
    [
      ("awaiting-approval", "req:billing#fee");
      ("declined", "req:billing#limit");
      ("statement-conflict", Content_id.to_string conf_id);
      ("unaccepted-statement", Content_id.to_string (Object.content_id bad_j));
      ("unapproved-req", "src/fee.ml@L12C4");
    ]
    pairs;
  List.iter
    (fun (cls, subj, expected) ->
      check_location
        ("location of " ^ cls ^ " " ^ subj)
        expected
        (find_finding outcome.findings cls subj))
    [
      ( "awaiting-approval",
        "req:billing#fee",
        Some (loc_span "docs/fee.md" ~line:5 ~col:1 ~end_col:16) );
      ( "declined",
        "req:billing#limit",
        Some (loc_span "docs/limit.md" ~line:4 ~col:1 ~end_col:18) );
      ( "statement-conflict",
        Content_id.to_string conf_id,
        Finding_parts.location
          (Store_checks.statement_conflict ~tree:head conf_id) );
      ( "unaccepted-statement",
        Content_id.to_string (Object.content_id bad_j),
        Finding_parts.location
          (Store_checks.unaccepted_statement ~tree:head bad_j) );
      ( "unapproved-req",
        "src/fee.ml@L12C4",
        Some (loc_span "src/fee.ml" ~line:12 ~col:4 ~end_col:25) );
    ]

(* @verifies approval#write-judgments@r1
   @verifies ontology#write-judgments-only-for-persons@r1
   The test runs Judgment_write.node wired to the store-write sink against a
   real temporary object store: confirms person mode passes exact canonical
   bytes of revised judgments and writes the object file, declined person
   confirmation writes nothing, and agent mode refuses both approval and
   decline judgments and writes nothing. *)
let test_e2e_judgment_write_store_sink () =
  let head = slot "head" in
  let req1 = decl_obj Kw.Req "billing#limit" ~label:"r1" "Limit." in
  let id1 = Object.content_id req1 in
  let prev_a = approval_obj "Ada" id1 in
  let prev_d = decline_obj ~reason:"needs bound" "Bo" id1 in
  let expected_revised =
    List.sort
      (fun a b ->
        Content_id.compare (Object.content_id a) (Object.content_id b))
      [ prev_a; prev_d ]
  in
  let seed_store root =
    List.iter
      (fun o ->
        let segs =
          String.split_on_char '/'
            (Content_id.object_path_string (Object.content_id o))
        in
        unwrap_ok "seed object"
          (Store_fs.Posix.write_new_object ~root segs (Object.bytes o)))
      expected_revised
  in
  let run_write ~root ~decision ~agent_execution ~confirm =
    let req_val =
      {
        Judgment_write.by = text "Cy";
        item = id1;
        decision;
        with_subject = true;
        ts = Some (text "2026-12-04T15:00:00Z");
      }
    in
    let g =
      unwrap_ok "write graph"
        (Graph.make
           ~streams:
             [
               (stream "declared-items", Stream_kind.Json_value);
               (stream "store-objects", Stream_kind.Canonical_object);
             ]
           ~sources:[ stream "declared-items"; stream "store-objects" ]
           [
             Judgment_write.node ~persons:Persons.unbound ~tree:head ~base:None
               req_val;
           ])
    in
    let target =
      {
        Store_write_sink.root;
        base = None;
        persons = Persons.unbound;
        agent_execution;
        confirm;
      }
    in
    Posix_run.run g
      ~sources:
        [
          ( stream "declared-items",
            [ declared_record_json ~tree:"head" ~file:"docs/limit.md" req1 ] );
          ( stream "store-objects",
            [
              envelope_json ~tree:"head" prev_a;
              envelope_json ~tree:"head" prev_d;
            ] );
        ]
      ~slots:[] ~store:(Some target)
  in
  let prepared_approve =
    unwrap_ok "expected prepared"
      (Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ]
         ~objects:[ prev_a; prev_d ] ~base:None
         {
           by = text "Cy";
           item = id1;
           decision = Judgment_write.Approve;
           with_subject = true;
           ts = Some (text "2026-12-04T15:00:00Z");
         })
  in
  let expected_path =
    Content_id.object_path_string (Object.content_id prepared_approve.statement)
  in
  let expected_segs = String.split_on_char '/' expected_path in
  Fixture.with_temporary_folder (fun root ->
      seed_store root;
      let calls = ref 0 in
      let shown = ref [] in
      let outcome =
        unwrap_ok "person confirmation succeeds"
          (run_write ~root ~decision:Judgment_write.Approve
             ~agent_execution:false ~confirm:(fun msgs ->
               incr calls;
               shown := List.map (fun m -> Text.encode (Message.to_text m)) msgs;
               true))
      in
      Alcotest.(check int) "confirm called once" 1 !calls;
      Alcotest.(check (list string))
        "confirm receives exact canonical bytes of revised judgments"
        (List.map Object.bytes expected_revised)
        !shown;
      let store_out = unwrap_some "store outcome" outcome.store in
      Alcotest.(check (list string))
        "outcome confirm_items match"
        (List.map Object.bytes expected_revised)
        (List.map
           (fun m -> Text.encode (Message.to_text m))
           store_out.confirm_items);
      let disk =
        unwrap_ok "inspect written file"
          (Store_fs.Posix.inspect ~root expected_segs)
      in
      match disk with
      | Store_fs.Regular bytes ->
          Alcotest.(check string)
            "written file holds exact canonical bytes"
            (Object.bytes prepared_approve.statement)
            bytes
      | _ -> Alcotest.fail "expected written object regular file");
  Fixture.with_temporary_folder (fun root ->
      seed_store root;
      let calls = ref 0 in
      assert_invalid_input "declined confirmation refuses write"
        (run_write ~root ~decision:Judgment_write.Approve ~agent_execution:false
           ~confirm:(fun _ ->
             incr calls;
             false));
      Alcotest.(check int) "confirm was called" 1 !calls;
      let disk =
        unwrap_ok "inspect absent file"
          (Store_fs.Posix.inspect ~root expected_segs)
      in
      Alcotest.(check bool)
        "declined confirmation writes nothing" true (disk = Store_fs.Missing));
  List.iter
    (fun (label, decision) ->
      Fixture.with_temporary_folder (fun root ->
          seed_store root;
          let prep =
            unwrap_ok "prepare"
              (Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ]
                 ~objects:[ prev_a; prev_d ] ~base:None
                 {
                   by = text "Cy";
                   item = id1;
                   decision;
                   with_subject = true;
                   ts = Some (text "2026-12-04T15:00:00Z");
                 })
          in
          let segs =
            String.split_on_char '/'
              (Content_id.object_path_string (Object.content_id prep.statement))
          in
          assert_invalid_input
            ("agent mode refuses " ^ label)
            (run_write ~root ~decision ~agent_execution:true ~confirm:(fun _ ->
                 true));
          let disk =
            unwrap_ok "inspect absent file in agent mode"
              (Store_fs.Posix.inspect ~root segs)
          in
          Alcotest.(check bool)
            ("agent mode writes nothing for " ^ label)
            true (disk = Store_fs.Missing)))
    [
      ("approval", Judgment_write.Approve);
      ("decline", Judgment_write.Decline { reason = Some (text "agent") });
    ];
  let run_node ~root ~decision ~ts ~objects ~confirm =
    let g =
      unwrap_ok "write graph"
        (Graph.make
           ~streams:
             [
               (stream "declared-items", Stream_kind.Json_value);
               (stream "store-objects", Stream_kind.Canonical_object);
             ]
           ~sources:[ stream "declared-items"; stream "store-objects" ]
           [
             Judgment_write.node ~persons:Persons.unbound ~tree:head ~base:None
               {
                 Judgment_write.by = text "Cy";
                 item = id1;
                 decision;
                 with_subject = false;
                 ts = Some (text ts);
               };
           ])
    in
    Posix_run.run g
      ~sources:
        [
          ( stream "declared-items",
            [ declared_record_json ~tree:"head" ~file:"docs/limit.md" req1 ] );
          ( stream "store-objects",
            List.map (fun o -> envelope_json ~tree:"head" o) objects );
        ]
      ~slots:[]
      ~store:
        (Some
           {
             Store_write_sink.root;
             base = None;
             persons = Persons.unbound;
             agent_execution = false;
             confirm;
           })
  in
  let segs_of statement =
    String.split_on_char '/'
      (Content_id.object_path_string (Object.content_id statement))
  in
  let first_approval =
    unwrap_some "first approval"
      (Object.approval ~by:(text "Cy") ~judges:id1 ~revises:[]
         ~ts:(text "2026-12-04T15:00:00Z")
         ())
  in
  Fixture.with_temporary_folder (fun root ->
      let shown = ref None in
      let outcome =
        unwrap_ok "a first judgment with no confirm item, confirmed"
          (run_node ~root ~decision:Judgment_write.Approve
             ~ts:"2026-12-04T15:00:00Z" ~objects:[] ~confirm:(fun msgs ->
               shown := Some (List.length msgs);
               true))
      in
      Alcotest.(check (option int))
        "the person confirms a first judgment with an empty confirm list"
        (Some 0) !shown;
      Alcotest.(check int)
        "the outcome holds no confirm item" 0
        (List.length (unwrap_some "store outcome" outcome.store).confirm_items);
      match
        unwrap_ok "inspect the first judgment"
          (Store_fs.Posix.inspect ~root (segs_of first_approval))
      with
      | Store_fs.Regular bytes ->
          Alcotest.(check string)
            "the first judgment is written"
            (Object.bytes first_approval)
            bytes
      | _ -> Alcotest.fail "expected the first judgment as a regular file");
  Fixture.with_temporary_folder (fun root ->
      let shown = ref None in
      assert_invalid_input "a first judgment that the person does not confirm"
        (run_node ~root ~decision:Judgment_write.Approve
           ~ts:"2026-12-04T15:00:00Z" ~objects:[] ~confirm:(fun msgs ->
             shown := Some (List.length msgs);
             false));
      Alcotest.(check (option int))
        "the person sees an empty confirm list" (Some 0) !shown;
      Alcotest.(check bool)
        "an unconfirmed first judgment writes nothing" true
        (unwrap_ok "inspect"
           (Store_fs.Posix.inspect ~root (segs_of first_approval))
        = Store_fs.Missing));
  Fixture.with_temporary_folder (fun root ->
      seed_store root;
      let decision =
        Judgment_write.Decline { reason = Some (text "unclear") }
      in
      let prepared =
        unwrap_ok "prepare the decline"
          (Judgment_write.prepare ~persons:Persons.unbound ~items:[ req1 ]
             ~objects:[ prev_a; prev_d ] ~base:None
             {
               by = text "Cy";
               item = id1;
               decision;
               with_subject = false;
               ts = Some (text "2026-12-04T15:00:00Z");
             })
      in
      let shown = ref [] in
      ignore
        (unwrap_ok "a confirmed decline"
           (run_node ~root ~decision ~ts:"2026-12-04T15:00:00Z"
              ~objects:[ prev_a; prev_d ] ~confirm:(fun msgs ->
                shown :=
                  List.map (fun m -> Text.encode (Message.to_text m)) msgs;
                true)));
      Alcotest.(check (list string))
        "the decline shows the revised judgments"
        (List.map Object.bytes expected_revised)
        !shown;
      match
        unwrap_ok "inspect the decline"
          (Store_fs.Posix.inspect ~root (segs_of prepared.statement))
      with
      | Store_fs.Regular bytes ->
          Alcotest.(check string)
            "the confirmed decline is written"
            (Object.bytes prepared.statement)
            bytes
      | _ -> Alcotest.fail "expected the decline as a regular file");
  Fixture.with_temporary_folder (fun root ->
      let calls = ref 0 in
      assert_invalid_input "a request with an invalid ts"
        (run_node ~root ~decision:Judgment_write.Approve
           ~ts:"2026-02-29T00:00:00Z" ~objects:[] ~confirm:(fun _ ->
             incr calls;
             true));
      Alcotest.(check int) "an invalid ts asks the person for nothing" 0 !calls;
      let invalid_ts_approval =
        unwrap_some "approval with an invalid ts"
          (Object.approval ~by:(text "Cy") ~judges:id1 ~revises:[]
             ~ts:(text "2026-02-29T00:00:00Z")
             ())
      in
      Alcotest.(check bool)
        "an invalid ts writes nothing" true
        (unwrap_ok "inspect"
           (Store_fs.Posix.inspect ~root (segs_of invalid_ts_approval))
        = Store_fs.Missing))

let tests =
  Set_vectors.covers "approval" approval_vectors approval_vector_groups
  :: Set_vectors.tests "approval" approval_vector_groups
  @ [
      Alcotest.test_case "Approval_kinds constructors, ordering, and validation"
        `Quick test_approval_kinds_unit;
      prop_approval_kinds;
      prop_approval_kinds_rejects_unknown;
      Alcotest.test_case "Judgments acceptance, base voids, and check_findings"
        `Quick test_judgments_unit;
      prop_judgments_check_findings_permutation;
      Alcotest.test_case
        "Judgment_write.prepare decisions, confirm bytes, and errors" `Quick
        test_judgment_write_prepare_unit;
      Alcotest.test_case
        "Judgment_write.node descriptor, slot filtering, and faults" `Quick
        test_judgment_write_node_unit;
      Alcotest.test_case
        "Subject_states own, conjoin, compute, and preconditions" `Quick
        test_subject_states_unit;
      Alcotest.test_case
        "Subject_states.node cross-file joins, base voids, and faults" `Quick
        test_subject_states_node_unit;
      prop_subject_states_node_permutation;
      Alcotest.test_case
        "Approval_findings.compute classes, deduplication, and preconditions"
        `Quick test_approval_findings_unit;
      Alcotest.test_case
        "Approval_findings.node joins, OR of in-force, and faults" `Quick
        test_approval_findings_node_unit;
      prop_approval_findings_node_permutation;
      Alcotest.test_case "declared-items records decode through public nodes"
        `Quick test_declared_items_decoding;
      Alcotest.test_case "edges records decode through public nodes" `Quick
        test_edges_decoding;
      Alcotest.test_case
        "Subject_states.node duplicate containers and lists of trees" `Quick
        test_subject_states_node_duplicates_and_trees;
      Alcotest.test_case
        "Approval_findings.node tree selection, cited kinds, and order" `Quick
        test_approval_findings_node_slots_and_order;
      Alcotest.test_case
        "End-to-end approval, retirement, and findings pipeline" `Quick
        test_e2e_approval_pipeline;
      Alcotest.test_case "End-to-end Judgment_write node to store-write sink"
        `Quick test_e2e_judgment_write_store_sink;
    ]
