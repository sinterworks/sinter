(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings
open Sinter_dataflow
open Sinter_revisions
module S = Set_vectors
module J = Sinter_json
module Path = Sinter_paths.Path
module Kw = Sinter_identifiers.Kind_word
module Fr = Sinter_documents_extract.File_readers
module Fe = Sinter_documents_extract.File_extraction
module Cp = Sinter_documents_extract.Code_parse
module ML = Sinter_markdown_limits.Markdown_limits
module Tree = Sinter_documents.Tree
module Sr = Sinter_documents.Stream_records
module Store_fs = Sinter_file_read.Store_fs
module Posix_run = Run.Make (Store_fs.Posix)
module Approval_kinds = Sinter_plugin_approval.Approval_kinds
module Subject_states = Sinter_plugin_approval.Subject_states
module Gen = QCheck2.Gen

let case name f = Alcotest.test_case name `Quick f

let property ?(count = 200) ~name ~print generator check =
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

let slot_of s =
  match Slot_name.of_text (text_of s) with
  | Some sl -> sl
  | None -> Alcotest.failf "invalid slot name: %S" s

let subject_of s =
  match Subject.of_text (text_of s) with
  | Ok sub -> sub
  | Error _ -> Alcotest.failf "invalid finding subject: %S" s

let stream_of s =
  match Stream_name.of_string s with
  | Some st -> st
  | None -> Alcotest.failf "invalid stream name: %S" s

let node_name_of s =
  match Node_name.of_string s with
  | Some n -> n
  | None -> Alcotest.failf "invalid node name: %S" s

let cid_of s =
  match Content_id.of_string s with
  | Some c -> c
  | None -> Alcotest.failf "invalid content ID: %S" s

let unwrap_some msg = function
  | Some x -> x
  | None -> Alcotest.failf "expected Some: %s" msg

let unwrap_ok msg = function
  | Ok x -> x
  | Error _ -> Alcotest.failf "expected Ok: %s" msg

let check_string = Alcotest.(check string)
let check_int = Alcotest.(check int)
let check_bool = Alcotest.(check bool)
let check_strings = Alcotest.(check (list string))
let jstr s = J.string (text_of s)
let jint n = unwrap_some "json int" (J.integer n)

let jobj pairs =
  unwrap_some "json object"
    (J.object_ (List.map (fun (k, v) -> (text_of k, v)) pairs))

let set_member key value = function
  | J.Object members ->
      let rest =
        List.filter
          (fun (k, _) -> not (String.equal (Text.encode k) key))
          members
      in
      unwrap_some "set_member" (J.object_ ((text_of key, value) :: rest))
  | _ -> Alcotest.fail "set_member expects a JSON object"

let drop_member key = function
  | J.Object members ->
      let rest =
        List.filter
          (fun (k, _) -> not (String.equal (Text.encode k) key))
          members
      in
      unwrap_some "drop_member" (J.object_ rest)
  | _ -> Alcotest.fail "drop_member expects a JSON object"

let binding_of namespaces =
  match Sinter_identifiers.Binding.make namespaces with
  | Ok b -> b
  | Error _ -> Alcotest.fail "external-namespaces binding is valid"

let default_binding = lazy (binding_of [ "gh" ])
let head_slot = lazy (slot_of "head")
let base_slot = lazy (slot_of "base")

let md_readers patterns_list =
  let pairs =
    List.map (fun pats -> (Fr.Markdown, List.map text_of pats)) patterns_list
  in
  match Fr.make pairs with
  | Ok r -> r
  | Error _ -> Alcotest.fail "file-readers binding is valid"

let extract_tree ~binding ~readers files =
  let extractions =
    List.filter_map
      (fun (path, bytes) ->
        match Fe.extract ~limits:ML.default ~binding ~readers ~path ~bytes with
        | Ok opt -> opt
        | Error _ ->
            Alcotest.failf "extraction failed for %s"
              (Text.encode (Path.to_text path)))
      files
  in
  match Tree.analyze extractions with
  | Ok t -> t
  | Error (Tree.Repeated_path p) ->
      Alcotest.failf "repeated path %s" (Text.encode (Path.to_text p))
  | Error (Tree.Markdown_limit _) -> Alcotest.fail "markdown limit exceeded"

let analyze_md ?(namespaces = [ "gh" ]) ?(readers = [ [ "**" ] ]) files =
  let binding = binding_of namespaces in
  let readers = md_readers readers in
  extract_tree ~binding ~readers (List.map (fun (p, b) -> (path_of p, b)) files)

let decode_tree_files json =
  List.map
    (fun (k, v) ->
      let p =
        match Path.of_text k with
        | Ok p -> p
        | Error _ -> Alcotest.failf "invalid path %s" (Text.encode k)
      in
      let bytes =
        match v with
        | J.String t -> Text.encode t
        | _ -> (
            match J.Hex_bytes.decode (S.to_text (S.member "hex" v)) with
            | Some b -> b
            | None -> Alcotest.fail "invalid hex content")
      in
      (p, bytes))
    (S.members json)

let decode_vector_input input =
  let namespaces =
    List.map
      (fun v -> Text.encode (S.to_text v))
      (S.elements (S.member "external-namespaces" input))
  in
  let reader_sets =
    List.map
      (fun arr -> (Fr.Markdown, List.map S.to_text (S.elements arr)))
      (S.elements (S.member "file-readers" input))
  in
  let readers =
    match Fr.make reader_sets with
    | Ok r -> r
    | Error _ -> Alcotest.fail "vector file-readers binding is invalid"
  in
  let binding = binding_of namespaces in
  let base_files = decode_tree_files (S.member "base" input) in
  let tree_files = decode_tree_files (S.member "tree" input) in
  let base_tree = extract_tree ~binding ~readers base_files in
  let target_tree = extract_tree ~binding ~readers tree_files in
  (base_files, tree_files, base_tree, target_tree)

let finding_to_vector_json (f : Revision_findings.t) =
  let cls = Class_slug.to_text (Revision_findings.class_slug f.class_) in
  let loc =
    match f.location with
    | None -> []
    | Some { path; span; _ } ->
        [
          ( "location",
            S.object_
              [
                ("path", S.text (Path.to_text path));
                ( "span",
                  S.object_
                    [
                      ("from", S.integer span.from); ("to", S.integer span.to_);
                    ] );
              ] );
        ]
  in
  S.object_
    ([ ("class", S.text cls); ("subject", S.text (Subject.to_text f.subject)) ]
    @ loc)

let finding_to_summary (f : Revision_findings.t) =
  let cls =
    Text.encode (Class_slug.to_text (Revision_findings.class_slug f.class_))
  in
  let subj = Text.encode (Subject.to_text f.subject) in
  let loc =
    match f.location with
    | None -> "none"
    | Some { path; span; _ } ->
        Printf.sprintf "%s:%d..%d"
          (Text.encode (Path.to_text path))
          span.from span.to_
  in
  Printf.sprintf "%s|%s|%s" cls subj loc

let pass_through_findings_node () =
  let raw_stream = stream_of "raw-findings" in
  let desc =
    unwrap_some "pass-through descriptor"
      (Node_descriptor.make
         ~name:(node_name_of "forward-findings")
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
      (Node_descriptor.make ~name:(node_name_of name)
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

let run_revisions_node ~head ~base ~decls ~edges =
  let raw_emitted = ref [] in
  let raw_stream = stream_of "raw-findings" in
  let g =
    unwrap_ok "revisions graph"
      (Graph.make
         ~streams:
           [
             (stream_of "declared-items", Stream_kind.Json_value);
             (stream_of "edges", Stream_kind.Json_value);
             (raw_stream, Stream_kind.Finding);
           ]
         ~sources:[ stream_of "declared-items"; stream_of "edges" ]
         [
           Revisions_node.node ~head ~base;
           collector_node ~name:"collect-raw" ~inputs:[ raw_stream ] raw_emitted;
           pass_through_findings_node ();
         ])
  in
  Result.map
    (fun (outcome : Run.outcome) ->
      let emitted =
        List.rev_map
          (fun (_, rec_) ->
            match rec_ with
            | Record.Finding f -> f
            | _ -> Alcotest.fail "expected Finding record on raw-findings")
          !raw_emitted
      in
      (emitted, outcome.findings))
    (Posix_run.run g
       ~sources:
         [ (stream_of "declared-items", decls); (stream_of "edges", edges) ]
       ~slots:[] ~store:None)

let run_retirement_node ~trees ~with_approval_states ~decls ~edges ~states =
  let collected = ref [] in
  let base_streams =
    [
      (stream_of "declared-items", Stream_kind.Json_value);
      (stream_of "edges", Stream_kind.Json_value);
      (stream_of "retirement", Stream_kind.Json_value);
    ]
  in
  let streams =
    if with_approval_states then
      (stream_of "approval-states", Stream_kind.Json_value) :: base_streams
    else base_streams
  in
  let source_names =
    let base_sources = [ stream_of "declared-items"; stream_of "edges" ] in
    if with_approval_states then stream_of "approval-states" :: base_sources
    else base_sources
  in
  let sources =
    let base_data =
      [ (stream_of "declared-items", decls); (stream_of "edges", edges) ]
    in
    if with_approval_states then
      (stream_of "approval-states", states) :: base_data
    else base_data
  in
  let g =
    unwrap_ok "retirement graph"
      (Graph.make ~streams ~sources:source_names
         [
           Retirement_node.node ~trees;
           collector_node ~name:"collect-retirement"
             ~inputs:[ stream_of "retirement" ]
             collected;
         ])
  in
  Result.map
    (fun (_outcome : Run.outcome) ->
      List.rev_map
        (fun (_, rec_) ->
          match rec_ with
          | Record.Json j ->
              unwrap_some "retirement record" (Retirement.Record.of_json j)
          | _ -> Alcotest.fail "expected Json record on retirement")
        !collected)
    (Posix_run.run g ~sources ~slots:[] ~store:None)

let revisions_set = S.read "revisions"

let give_trees (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let _base_files, _tree_files, base_tree, target_tree =
    decode_vector_input vector.input
  in
  let findings =
    Revision_findings.of_trees ~tree:target_tree ~base:(Some base_tree)
  in
  let values =
    S.object_
      [ ("findings", J.array (List.map finding_to_vector_json findings)) ]
  in
  { S.result = None; values }

(* @verifies revisions#trees-vector@r1
   @verifies revisions#give-needs-revision-findings@r1
   @verifies revisions#give-suspect-findings@r1
   Each vector in the group trees gives a base tree, a target tree, file-readers
   bindings, and external namespaces. The test resolves both trees with
   sinter.documents, computes all needs-revision and suspect findings through
   Revision_findings.of_trees, and compares the resulting findings array with
   values.findings. *)
let trees_vectors =
  S.group revisions_set ~name:"trees" ~form:"#trees-vector@r1" give_trees

let vector_groups = [ trees_vectors ]

(* @verifies revisions#trees-vector@r1
   @verifies revisions#give-needs-revision-findings@r1
   @verifies revisions#give-suspect-findings@r1
   Running all 59 conformance vectors through Revisions_node.node in a Dataflow
   graph produces the same classes, subjects, and resolved spans as
   Revision_findings.of_trees, with every emitted finding tagged with the head
   slot and marked non-ackable with no mark and no related messages. *)
let conformance_vectors_through_dataflow =
  case "all 59 conformance vectors match through Revisions_node" (fun () ->
      let head = Lazy.force head_slot in
      let base = Lazy.force base_slot in
      let vectors = S.vectors revisions_set "trees" in
      check_int "conformance vector count" 59 (List.length vectors);
      List.iteri
        (fun idx (v : Sinter_test_vectors.Test_vector_set.vector) ->
          let line = idx + 1 in
          let _base_files, tree_files, base_tree, target_tree =
            decode_vector_input v.input
          in
          let lines_of p =
            List.find_map
              (fun (fp, bytes) ->
                if Path.compare fp p = 0 then
                  match Text.decode bytes with
                  | Ok t -> Some (Lines.of_text t)
                  | Error _ -> None
                else None)
              tree_files
          in
          let decls =
            List.map Sr.Declared_item.to_json
              (Sr.Declared_item.of_tree ~tree:head target_tree
              @ Sr.Declared_item.of_tree ~tree:base base_tree)
          in
          let edges =
            List.map Sr.Edge.to_json
              (Sr.Edge.of_tree ~tree:head target_tree
              @ Sr.Edge.of_tree ~tree:base base_tree)
          in
          let emitted, sink_findings =
            unwrap_ok
              (Printf.sprintf "vector line %d run" line)
              (run_revisions_node ~head ~base:(Some base) ~decls ~edges)
          in
          let expected =
            Revision_findings.of_trees ~tree:target_tree ~base:(Some base_tree)
          in
          let expected_parts =
            List.map (Revision_findings.to_finding_parts ~tree:head) expected
          in
          check_int
            (Printf.sprintf "line %d emitted count" line)
            (List.length expected_parts)
            (List.length emitted);
          List.iter2
            (fun exp got ->
              check_bool
                (Printf.sprintf "line %d finding_parts equal" line)
                true
                (Finding_parts.equal exp got);
              check_bool
                (Printf.sprintf "line %d ackable is false" line)
                false
                (Finding_parts.ackable got);
              check_bool
                (Printf.sprintf "line %d mark is none" line)
                true
                (Option.is_none (Finding_parts.mark got));
              check_int
                (Printf.sprintf "line %d related is empty" line)
                0
                (List.length (Finding_parts.related got)))
            expected_parts emitted;
          check_int
            (Printf.sprintf "line %d sink finding count" line)
            (List.length expected_parts)
            (List.length sink_findings);
          let resolved_json =
            J.array
              (List.map (Documents_vectors.finding ~lines:lines_of) emitted)
          in
          let expected_json =
            S.member "findings" (unwrap_some "vector values" v.values)
          in
          check_string
            (Printf.sprintf "line %d dataflow findings match vector" line)
            (J.canonical_byte_sequence expected_json)
            (J.canonical_byte_sequence resolved_json))
        vectors)

let make_decl_obj ?(deprecated = false) ?(items = []) ?(citations = []) ?label
    kind name body =
  unwrap_some ("declared_item " ^ name)
    (Object.declared_item ~kind ~name:(text_of name)
       ~label:(Option.map text_of label) ~text:(text_of body) ~deprecated ~items
       ~citations)

let make_decl_item ?(tree = "head") ?(file = "a.md") ?(line = 1) ?(col = 1)
    ?(end_col = 15) ?(span = { Text.from = 0; to_ = 14 }) ?slug_owner ?design
    ?specification ?override_hash ?override_kind obj : Sr.Declared_item.t =
  match Object.view obj with
  | Object.Declared_item { kind; name; deprecated; _ } ->
      let kind = Option.value ~default:kind override_kind in
      let slug_owner =
        match slug_owner with
        | Some b -> b
        | None -> (
            match (kind, design) with
            | Kw.Design, _ -> true
            | Kw.Spec, None -> true
            | _ -> false)
      in
      {
        Sr.Declared_item.tree = slot_of tree;
        kind;
        name;
        file = path_of file;
        at = { Lines.line; column = col };
        after = { Lines.line; column = end_col };
        declaration_span = span;
        content_id = Object.content_id obj;
        content_hash =
          Option.value ~default:(Object.content_hash obj) override_hash;
        object_ = obj;
        deprecated;
        slug_owner;
        design;
        specification;
      }
  | _ -> Alcotest.fail "make_decl_item requires a declared-item object"

let pin_cid name label =
  Object.content_id
    (unwrap_some "pin" (Object.pin ~name:(text_of name) ~label:(text_of label)))

let name_cid name =
  Object.content_id (unwrap_some "name" (Object.name (text_of name)))

let ext_cid ext_ref =
  Object.content_id
    (unwrap_some "ext" (Object.ext ~external_ref:(text_of ext_ref)))

let make_edge ?(tree = "head") ?(kind = Citation.Cites) ?(file = "a.md")
    ?(line = 1) ?(col = 1) ?(end_col = 10) ?(span = { Text.from = 0; to_ = 9 })
    ~to_ ?target_name ?target_label ?(fits = true) ~source ~cited ~subject () :
    Sr.Edge.t =
  {
    Sr.Edge.tree = slot_of tree;
    kind;
    file = path_of file;
    at = { Lines.line; column = col };
    after = { Lines.line; column = end_col };
    span;
    to_;
    target_name = Option.map text_of target_name;
    target_label = Option.map text_of target_label;
    fits;
    source;
    cited;
    subject = subject_of subject;
  }

let make_state_record ?(tree = "head") obj ~own ~state : Approval_state.Record.t
    =
  match Object.view obj with
  | Object.Declared_item { kind; name; _ } ->
      {
        Approval_state.Record.tree;
        content_id = Object.content_id obj;
        kind;
        name;
        own_state = own;
        state;
      }
  | _ -> Alcotest.fail "make_state_record requires a declared-item object"

let needs_revision_summaries ~tree ~base =
  List.map finding_to_summary (Revision_findings.needs_revision ~tree ~base)

(* @verifies revisions#give-needs-revision-findings@r1
   needs_revision puts an item with a design in the set of that design, an
   item with only a specification in the set of that specification, designs,
   decisions, top-level specifications, and standalone bare-slug items of the
   kinds spec, req, schema, atom, and term in the shared set, and standalone
   full-name items of those five kinds in no set. An owned set corresponds only
   when the tree and the base each hold exactly one slug owner of its name, so
   two or three slug owners of one name in either tree remove the findings of
   that set. *)
let needs_revision_name_sets_unit =
  case "needs_revision assigns every kind of item to its set of names"
    (fun () ->
      let d_obj = make_decl_obj Kw.Design "d" ~label:"v1" "Design." in
      let d_id = Object.content_id d_obj in
      let s_old = make_decl_obj Kw.Spec "s" ~label:"v1" "Top spec old." in
      let s_new = make_decl_obj Kw.Spec "s" ~label:"v1" "Top spec new." in
      let sub_id =
        Object.content_id (make_decl_obj Kw.Spec "d#sub" ~label:"v1" "Sub.")
      in
      let changed ?design ?specification ?slug_owner kind name =
        let item body =
          make_decl_item ?design ?specification ?slug_owner
            (make_decl_obj kind name ~label:"v1" body)
        in
        (item "New.", item "Old.")
      in
      let in_d = (text_of "d", d_id) in
      let pairs =
        [
          changed Kw.Design "dz";
          changed Kw.Decision "dec";
          changed ~design:in_d Kw.Spec "d#sub";
          changed ~design:in_d
            ~specification:(text_of "d#sub", sub_id)
            Kw.Req "d#r1";
          changed
            ~specification:(text_of "s", Object.content_id s_old)
            Kw.Req "s#r2";
          changed Kw.Req "bare";
          changed Kw.Schema "bs";
          changed Kw.Atom "ba";
          changed Kw.Spec "bsp" ~slug_owner:true;
          changed Kw.Term "bt";
          changed ~slug_owner:false Kw.Req "x#r";
          changed ~slug_owner:false Kw.Spec "x#s";
          changed ~slug_owner:false Kw.Schema "x#sc";
          changed ~slug_owner:false Kw.Atom "x#at";
          changed ~slug_owner:false Kw.Term "x#tm";
        ]
      in
      let tree =
        make_decl_item d_obj :: make_decl_item s_new :: List.map fst pairs
      and base =
        make_decl_item d_obj :: make_decl_item s_old :: List.map snd pairs
      in
      let found subjects =
        List.map
          (fun s -> Printf.sprintf "needs-revision|%s|a.md:0..14" s)
          subjects
      in
      check_strings
        "designs, decisions, slug-named items, and items of corresponding \
         owned sets give findings; standalone full-name items do not"
        (found
           [
             "ba";
             "bare";
             "bs";
             "bsp";
             "bt";
             "d#r1";
             "d#sub";
             "dec";
             "dz";
             "s";
             "s#r2";
           ])
        (needs_revision_summaries ~tree ~base);
      let second_d =
        make_decl_item ~file:"b.md"
          (make_decl_obj Kw.Design "d" ~label:"v1" "Other design.")
      and other_s body =
        make_decl_item ~file:"b.md" (make_decl_obj Kw.Spec "s" ~label:"v1" body)
      in
      check_strings
        "two slug owners named d in the tree and two named s in the base \
         remove the findings of the sets d and s, and the shared set stays"
        (found [ "ba"; "bare"; "bs"; "bsp"; "bt"; "dec"; "dz" ])
        (needs_revision_summaries ~tree:(second_d :: tree)
           ~base:(other_s "Second." :: base));
      check_strings
        "three slug owners named s in the base remove the findings of the set s"
        (found
           [ "ba"; "bare"; "bs"; "bsp"; "bt"; "d#r1"; "d#sub"; "dec"; "dz" ])
        (needs_revision_summaries ~tree
           ~base:(other_s "Second." :: other_s "Third." :: base));

      let req name body = make_decl_obj Kw.Req name ~label:"v1" body in
      let in_s = (text_of "s", Object.content_id s_old) in
      let owners = [ make_decl_item d_obj; make_decl_item s_old ] in
      check_strings
        "a base item of another owned set, of the shared set, or of an owned \
         set with no slug owner in the base gives no finding"
        []
        (needs_revision_summaries
           ~tree:
             (owners
             @ [
                 make_decl_item ~specification:in_s (req "s#a" "New.");
                 make_decl_item ~specification:in_s (req "y" "New.");
                 make_decl_item (req "z" "New.");
                 make_decl_item ~design:in_d (req "d#q" "New.");
               ])
           ~base:
             (make_decl_item s_old
             :: [
                  make_decl_item ~design:in_d (req "s#a" "Old.");
                  make_decl_item (req "y" "Old.");
                  make_decl_item ~specification:in_s (req "z" "Old.");
                  make_decl_item ~design:in_d (req "d#q" "Old.");
                ])))

(* @verifies revisions#give-needs-revision-findings@r1
   @verifies revisions#give-suspect-findings@r1
   Revision_findings.class_slug maps Needs_revision to "needs-revision" and
   Suspect to "suspect". Revision_findings.compare orders findings by class
   slug, then subject, then no location before some location, then path, then
   span start and span end. Revision_findings.to_finding_parts builds a
   non-ackable finding with the fixed message of its class, no mark, no related
   messages, and a position-only location without a slice, and raises Invalid_argument on invalid or inverted
   positions. *)
let class_slug_compare_and_parts =
  case "class_slug, compare, and to_finding_parts obey all interface contracts"
    (fun () ->
      check_string "needs-revision slug" "needs-revision"
        (Text.encode
           (Class_slug.to_text (Revision_findings.class_slug Needs_revision)));
      check_string "suspect slug" "suspect"
        (Text.encode
           (Class_slug.to_text (Revision_findings.class_slug Suspect)));
      let loc path from to_ at_line at_col after_line after_col :
          Revision_findings.location =
        {
          path = path_of path;
          span = { Text.from; to_ };
          at = { Lines.line = at_line; column = at_col };
          after = { Lines.line = after_line; column = after_col };
        }
      in
      let f class_ subject location : Revision_findings.t =
        { class_; subject = subject_of subject; location }
      in
      let ordered =
        [
          f Needs_revision "a" None;
          f Needs_revision "a" (Some (loc "a.md" 0 5 1 1 1 6));
          f Needs_revision "a" (Some (loc "a.md" 0 10 1 1 1 11));
          f Needs_revision "a" (Some (loc "a.md" 2 5 1 3 1 6));
          f Needs_revision "a" (Some (loc "b.md" 0 1 1 1 1 2));
          f Needs_revision "b" None;
          f Suspect "a" None;
          f Suspect "b" (Some (loc "a.md" 0 1 1 1 1 2));
        ]
      in
      let rec check_strict = function
        | [] | [ _ ] -> ()
        | x :: (y :: _ as rest) ->
            check_bool
              (Printf.sprintf "%s < %s" (finding_to_summary x)
                 (finding_to_summary y))
              true
              (Revision_findings.compare x y < 0);
            check_bool
              (Printf.sprintf "%s > %s" (finding_to_summary y)
                 (finding_to_summary x))
              true
              (Revision_findings.compare y x > 0);
            check_int
              (Printf.sprintf "%s = itself" (finding_to_summary x))
              0
              (Revision_findings.compare x x);
            check_strict rest
      in
      check_strict ordered;
      check_int
        "compare treats equal path and span with different at/after as 0" 0
        (Revision_findings.compare
           (f Needs_revision "a" (Some (loc "a.md" 0 5 1 1 1 6)))
           (f Needs_revision "a" (Some (loc "a.md" 0 5 2 3 4 5))));
      let tree = Lazy.force head_slot in
      let nr_loc = loc "docs/a.md" 4 16 2 1 2 13 in
      let nr = f Needs_revision "d#a" (Some nr_loc) in
      let nr_parts = Revision_findings.to_finding_parts ~tree nr in
      check_string "nr tree" "head"
        (Text.encode
           (Slot_name.to_text
              (unwrap_some "tree" (Finding_parts.tree nr_parts))));
      check_string "nr class" "needs-revision"
        (Text.encode (Class_slug.to_text (Finding_parts.class_slug nr_parts)));
      check_string "nr subject" "d#a"
        (Text.encode (Subject.to_text (Finding_parts.subject nr_parts)));
      check_string "nr message"
        "The item changed since the base tree, and its revision label stayed \
         the same."
        (Text.encode (Message.to_text (Finding_parts.message nr_parts)));
      check_bool "nr ackable is false" false (Finding_parts.ackable nr_parts);
      check_bool "nr mark is none" true
        (Option.is_none (Finding_parts.mark nr_parts));
      check_int "nr related is empty" 0
        (List.length (Finding_parts.related nr_parts));
      (match Finding_parts.location nr_parts with
      | Some (Location.Span { path; slice; start; after }) ->
          check_string "nr loc path" "docs/a.md"
            (Text.encode (Path.to_text path));
          check_bool "nr loc slice is None" true (Option.is_none slice);
          check_int "nr start line" 2 start.line;
          check_int "nr start col" 1 start.column;
          check_int "nr after line" 2 after.line;
          check_int "nr after col" 13 after.column
      | _ -> Alcotest.fail "expected Span location without slice");
      let sus =
        f Suspect
          "req:00000000000000000000000000000000 cites \
           pin:11111111111111111111111111111111"
          None
      in
      let sus_parts = Revision_findings.to_finding_parts ~tree sus in
      check_bool "sus location is None" true
        (Option.is_none (Finding_parts.location sus_parts));
      check_string "sus message"
        "The citation pins a revision that is not the current revision of the \
         cited item."
        (Text.encode (Message.to_text (Finding_parts.message sus_parts)));
      let assert_invalid_pos label bad_loc =
        let bad = f Needs_revision "d#a" (Some bad_loc) in
        match Revision_findings.to_finding_parts ~tree bad with
        | exception Invalid_argument _ -> ()
        | _ -> Alcotest.failf "expected Invalid_argument for %s" label
      in
      let max_i = J.max_integer in
      assert_invalid_pos "at.line = 0" (loc "a.md" 0 1 0 1 1 2);
      assert_invalid_pos "at.column = 0" (loc "a.md" 0 1 1 0 1 2);
      assert_invalid_pos "after.line = 0" (loc "a.md" 0 1 1 1 0 2);
      assert_invalid_pos "after.column = 0" (loc "a.md" 0 1 1 1 1 0);
      assert_invalid_pos "at.line > max_integer"
        (loc "a.md" 0 1 (max_i + 1) 1 (max_i + 1) 2);
      assert_invalid_pos "after.column > max_integer"
        (loc "a.md" 0 1 1 1 1 (max_i + 1));
      assert_invalid_pos "at.column > after.column" (loc "a.md" 0 1 1 5 1 4);
      assert_invalid_pos "at.line > after.line" (loc "a.md" 0 1 3 1 2 9))

(* @verifies revisions#give-needs-revision-findings@r1
   needs_revision matches items by corresponding name sets across shared sets,
   design sets, and top-level specification sets, ignores standalone full-name
   items that belong to no name set, gives no finding for an item whose unique
   base item belongs to no name set, detects kind changes even when content
   hashes match, detects hash changes and @deprecated changes, ignores label
   bumps, unlabelled terms, and trailing @example edits, excludes .sinter/**
   while reading a file named .sinter and nested .sinter segments, and applies
   the first matching file-readers pair. *)
let needs_revision_unit =
  case
    "needs_revision covers name sets, duplicates, kinds, exclusions, and \
     readers" (fun () ->
      let t_tree =
        analyze_md
          [
            ("s.md", "# S\n@design s@v1\nS.\n\n## A\n@req a@v1\nNew.\n");
            ("dec.md", "# Dec\n@decision s@v1\nDec new.\n");
          ]
      in
      let b_tree =
        analyze_md
          [
            ("s.md", "# S\n@design s@v1\nS.\n\n## A\n@req a@v1\nOld.\n");
            ("dec.md", "# Dec\n@decision s@v1\nDec old.\n");
          ]
      in
      let fs = Revision_findings.of_trees ~tree:t_tree ~base:(Some b_tree) in
      check_strings
        "design + decision sharing slug s duplicates s in Shared but keeps s \
         unique as slug owner"
        [ "needs-revision|s#a|s.md:26..35" ]
        (List.map finding_to_summary fs);

      let t_spec_to_design =
        analyze_md
          [ ("s.md", "# S\n@design s@v1\nS.\n\n## A\n@req a@v1\nNew.\n") ]
      in
      let b_spec_to_design =
        analyze_md
          [ ("s.md", "# S\n@spec s@v1\nS.\n\n## A\n@req a@v1\nOld.\n") ]
      in
      check_strings "top-level spec turning into design flags both s and s#a"
        [ "needs-revision|s|s.md:4..16"; "needs-revision|s#a|s.md:26..35" ]
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_spec_to_design
              ~base:(Some b_spec_to_design)));

      let t_sinter =
        analyze_md
          ~readers:[ [ "**/*.md"; "*.md"; ".sinter" ] ]
          [
            (".sinter/d.md", "# D\n@design d@v1\nNew.\n");
            (".sinter", "# S\n@decision top@v1\nNew.\n");
            ("a/.sinter/b.md", "# B\n@decision nested@v1\nNew.\n");
          ]
      in
      let b_sinter =
        analyze_md
          ~readers:[ [ "**/*.md"; "*.md"; ".sinter" ] ]
          [
            (".sinter/d.md", "# D\n@design d@v1\nOld.\n");
            (".sinter", "# S\n@decision top@v1\nOld.\n");
            ("a/.sinter/b.md", "# B\n@decision nested@v1\nOld.\n");
          ]
      in
      check_strings
        ".sinter/** is excluded while .sinter file and a/.sinter/b.md are read"
        [
          "needs-revision|nested|a/.sinter/b.md:4..23";
          "needs-revision|top|.sinter:4..20";
        ]
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_sinter ~base:(Some b_sinter)));

      let t_readers =
        analyze_md
          ~readers:[ [ "docs/"; "!docs/skip.md" ]; [ "docs/skip.md" ] ]
          [
            ("docs/keep.md", "# K\n@decision k@v1\nNew.\n");
            ("docs/skip.md", "# Sk\n@decision sk@v1\nNew.\n");
          ]
      in
      let b_readers =
        analyze_md
          ~readers:[ [ "docs/"; "!docs/skip.md" ]; [ "docs/skip.md" ] ]
          [
            ("docs/keep.md", "# K\n@decision k@v1\nOld.\n");
            ("docs/skip.md", "# Sk\n@decision sk@v1\nOld.\n");
          ]
      in
      check_strings "first matching file-readers pair matches both files"
        [
          "needs-revision|k|docs/keep.md:4..18";
          "needs-revision|sk|docs/skip.md:5..20";
        ]
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_readers ~base:(Some b_readers)));

      let d_base = make_decl_obj Kw.Design "x" ~label:"v1" "Same." in
      let dec_tree = make_decl_obj Kw.Decision "x" ~label:"v1" "Same." in
      let same_hash_kind_change =
        Revision_findings.needs_revision
          ~tree:
            [
              make_decl_item ~tree:"other-head"
                ~override_hash:(Object.content_hash d_base)
                dec_tree;
            ]
          ~base:[ make_decl_item ~tree:"other-base" d_base ]
      in
      check_strings
        "kind change triggers needs-revision even with identical content hash \
         and different tree slot tags"
        [ "needs-revision|x|a.md:0..14" ]
        (List.map finding_to_summary same_hash_kind_change);

      let orphan_b = make_decl_obj Kw.Req "ghost#a" ~label:"v1" "Old." in
      let orphan_t = make_decl_obj Kw.Req "ghost#a" ~label:"v1" "New." in
      let orphan_fs =
        Revision_findings.needs_revision
          ~tree:[ make_decl_item ~slug_owner:false orphan_t ]
          ~base:[ make_decl_item ~slug_owner:false orphan_b ]
      in
      check_strings "standalone full-name items belong to no name set" []
        (List.map finding_to_summary orphan_fs);

      let term_unlabelled = make_decl_obj Kw.Term "t" "Old." in
      let term_labelled = make_decl_obj Kw.Term "t" ~label:"v1" "New." in
      check_strings "term unlabelled in base only gives no needs-revision" []
        (List.map finding_to_summary
           (Revision_findings.needs_revision
              ~tree:[ make_decl_item term_labelled ]
              ~base:[ make_decl_item term_unlabelled ]));
      check_strings "term unlabelled in tree only gives no needs-revision" []
        (List.map finding_to_summary
           (Revision_findings.needs_revision
              ~tree:[ make_decl_item term_unlabelled ]
              ~base:[ make_decl_item term_labelled ]));

      let dup_b1 = make_decl_obj Kw.Decision "dup" ~label:"v1" "One." in
      let dup_b2 = make_decl_obj Kw.Decision "dup" ~label:"v1" "Two." in
      let dup_t = make_decl_obj Kw.Decision "dup" ~label:"v1" "Three." in
      check_strings "duplicate in base gives no base item" []
        (List.map finding_to_summary
           (Revision_findings.needs_revision
              ~tree:[ make_decl_item dup_t ]
              ~base:
                [
                  make_decl_item ~file:"a.md" dup_b1;
                  make_decl_item ~file:"b.md" dup_b2;
                ]));

      let t_only =
        analyze_md [ ("d.md", "# D\n@design d@v1\n\n## A\n@req a@v1\nNew.\n") ]
      in
      check_strings "of_trees with base = None emits no needs-revision" []
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_only ~base:None));

      let t_orphan_same_name =
        analyze_md
          [
            ("s.md", "# S\n@spec s@v1\nS.\n\n## A\n@req a@v1\nNew.\n");
            ("other.md", "# Other\n@spec s#a@v1\nOther.\n");
          ]
      in
      let b_orphan_same_name =
        analyze_md
          [ ("s.md", "# S\n@spec s@v1\nS.\n\n## A\n@req a@v1\nOld.\n") ]
      in
      check_strings
        "orphan full-name spec sharing name s#a in tree removes unique \
         item-revision"
        []
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_orphan_same_name
              ~base:(Some b_orphan_same_name)));
      check_strings
        "orphan full-name spec sharing name s#a in base removes unique \
         item-revision"
        []
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:b_orphan_same_name
              ~base:(Some t_orphan_same_name)));

      let b_base_dup_owner =
        analyze_md
          [
            ("s.md", "# S\n@design s@v1\nS.\n\n## A\n@req a@v1\nOld.\n");
            ("s2.md", "# S2\n@spec s@v1\nOther.\n");
          ]
      in
      let t_single_owner =
        analyze_md
          [ ("s.md", "# S\n@design s@v1\nS.\n\n## A\n@req a@v1\nNew.\n") ]
      in
      check_strings
        "design and top-level spec sharing slug in base have no corresponding \
         name set"
        []
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_single_owner
              ~base:(Some b_base_dup_owner)));

      let b_bare = analyze_md [ ("r.md", "# R\n@req bare@v1\nOld.\n") ] in
      let t_bare = analyze_md [ ("r.md", "# R\n@req bare@v1\nNew.\n") ] in
      check_strings "standalone bare-slug req belongs to shared name set"
        [ "needs-revision|bare|r.md:4..16" ]
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_bare ~base:(Some b_bare)));

      let b_design_dec =
        analyze_md
          [
            ("s.md", "# S\n@design s@v1\nS.\n\n## A\n@req a@v1\nOld.\n");
            ("dec.md", "# Dec\n@decision s@v1\nDec.\n");
          ]
      in
      let t_design_only =
        analyze_md
          [
            ("s.md", "# S\n@design s@v1\nS changed.\n\n## A\n@req a@v1\nNew.\n");
          ]
      in
      check_strings
        "base design + decision duplicates s in Shared while keeping Owned s \
         unique"
        [ "needs-revision|s#a|s.md:34..43" ]
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_design_only
              ~base:(Some b_design_dec)));

      let b_spec_and_orphan =
        analyze_md
          [
            ("s.md", "# S\n@spec s@v1\nS.\n");
            ("other.md", "# Other\n@spec s#a@v1\nOther.\n");
          ]
      in
      let t_design_with_req =
        analyze_md
          [ ("s.md", "# S\n@design s@v1\nS.\n\n## A\n@req a@v1\nNew.\n") ]
      in
      check_strings
        "a unique base item s#a in no set gives no finding for s#a of the \
         corresponding set s"
        [ "needs-revision|s|s.md:4..16" ]
        (List.map finding_to_summary
           (Revision_findings.of_trees ~tree:t_design_with_req
              ~base:(Some b_spec_and_orphan))))

(* @verifies revisions#give-suspect-findings@r1
   suspect flags pinned citation edges across all five citation kinds (cites,
   satisfies, verifies, refines, supersedes) from declared, example, site, and
   test sources with exact subjects and locations, ignores No_source, name
   targets with or without a target label, external targets, and absent
   targets, flags unlabelled and duplicate targets, deduplicates
   declared and example edges by subject stripping location when two distinct
   locations share a subject, and reports one finding per edge with position
   subject and slice location for site and test sources. *)
let suspect_unit =
  case "suspect covers all 5 citation kinds, all 4 sources, cycles, and dedup"
    (fun () ->
      let code_content =
        "// @verifies d#a@v1\n\
         // @cites d#a@v1\n\
         // @satisfies d#a@v1\n\
         // @refines d#a@v1\n\
         // @supersedes d#a@v1\n\
         fn t1() {}\n\
         // @cites d#a@v1\n\
         // @cites d#a@v1\n\
         let x = 1;\n"
      in
      let lines_idx = Lines.of_text (text_of code_content) in
      let line_slice ln =
        match Lines.line lines_idx ln with
        | Some s -> s
        | None -> Alcotest.failf "missing line %d" ln
      in
      let code_reader =
        Cp.make_reader ~sigils:{ Cp.line = [ "//" ]; block = []; inner = [] }
          ~foreign_tag_words:[] ~parse:(fun _ _ ->
            Cp.Parsed
              {
                comments =
                  [
                    { node_order = 1; slice = line_slice 1; tagged = true };
                    { node_order = 2; slice = line_slice 2; tagged = true };
                    { node_order = 3; slice = line_slice 3; tagged = true };
                    { node_order = 4; slice = line_slice 4; tagged = true };
                    { node_order = 5; slice = line_slice 5; tagged = true };
                    { node_order = 7; slice = line_slice 7; tagged = true };
                    { node_order = 8; slice = line_slice 8; tagged = true };
                  ];
                definitions = [];
                decorations = [];
                tests =
                  [
                    {
                      node_order = 6;
                      slice = line_slice 6;
                      kind = Cp.Test_case;
                      name_path = [ [ Cp.Text_piece (text_of "t1") ] ];
                    };
                  ];
              })
      in
      let binding = Lazy.force default_binding in
      let readers =
        unwrap_ok "md + code readers"
          (Fr.make
             [
               (Fr.Markdown, [ text_of "*.md" ]);
               (Fr.Pack code_reader, [ text_of "*.rs" ]);
             ])
      in
      let md_content =
        "# D\n\
         @design d@v1\n\n\
         ## A\n\
         @req a@v2\n\
         Req A.\n\n\
         ## B\n\
         @req b@v1\n\
         @cites #a@v1\n\
         @satisfies #a@v1\n\
         @verifies #a@v1\n\
         @refines #a@v1\n\
         @supersedes #a@v1\n\
         Body.\n"
      in
      let tree =
        extract_tree ~binding ~readers
          [ (path_of "d.md", md_content); (path_of "t.rs", code_content) ]
      in
      let fs = Revision_findings.of_trees ~tree ~base:None in
      let b_item =
        unwrap_some "d#b item"
          (List.find_opt
             (fun (it : Tree.declared_item) ->
               String.equal (Text.encode it.name) "d#b")
             (Tree.items tree))
      in
      let b_cid = Content_id.to_string (Object.content_id b_item.object_) in
      let a_pin = Content_id.to_string (pin_cid "d#a" "v1") in
      let declared kind span =
        Printf.sprintf "suspect|%s %s %s|d.md:%s" b_cid kind a_pin span
      in
      check_strings
        "all 5 citation kinds on declared, test, and site sources give exact \
         subjects and spans"
        [
          declared "cites" "63..68";
          declared "refines" "111..116";
          declared "satisfies" "80..85";
          declared "supersedes" "129..134";
          declared "verifies" "96..101";
          "suspect|t.rs@L1C14|t.rs:13..19";
          "suspect|t.rs@L2C11|t.rs:30..36";
          "suspect|t.rs@L3C15|t.rs:51..57";
          "suspect|t.rs@L4C13|t.rs:70..76";
          "suspect|t.rs@L5C16|t.rs:92..98";
          "suspect|t.rs@L7C11|t.rs:120..126";
          "suspect|t.rs@L8C11|t.rs:137..143";
        ]
        (List.map finding_to_summary fs);

      let dup_decl_tree =
        analyze_md
          [
            ( "a.md",
              "# D\n\
               @design d@v1\n\n\
               ## A\n\
               @req a@v2\n\
               New.\n\n\
               ## B\n\
               @req b@v1\n\
               @cites #a@v1\n\
               Same.\n" );
            ("b.md", "# B2\n@req d#b@v1\n@cites d#a@v1\nSame.\n");
          ]
      in
      let dup_decl_fs =
        Revision_findings.of_trees ~tree:dup_decl_tree ~base:None
      in
      let item_cid tree name =
        Content_id.to_string
          (Object.content_id
             (unwrap_some name
                (List.find_opt
                   (fun (it : Tree.declared_item) ->
                     String.equal (Text.encode it.name) name)
                   (Tree.items tree)))
               .object_)
      in
      check_strings
        "identical duplicate source items in two files collapse to 1 suspect \
         finding with no location"
        [
          Printf.sprintf "suspect|%s cites %s|none"
            (item_cid dup_decl_tree "d#b")
            a_pin;
        ]
        (List.map finding_to_summary dup_decl_fs);

      let a_v2 = make_decl_obj Kw.Req "d#a" ~label:"v2" "A." in
      let b_v1 = make_decl_obj Kw.Req "d#b" ~label:"v1" "B." in
      let b_id = Object.content_id b_v1 in
      let p_cid = pin_cid "d#a" "v1" in
      let subj_str =
        Printf.sprintf "%s cites %s"
          (Content_id.to_string b_id)
          (Content_id.to_string p_cid)
      in
      let items = [ make_decl_item ~tree:"other" a_v2; make_decl_item b_v1 ] in
      let same_loc_edge =
        make_edge ~tree:"other" ~to_:p_cid ~target_name:"d#a" ~target_label:"v1"
          ~source:(Sr.Edge.Declared b_id) ~cited:Sr.Edge.No_cited
          ~subject:subj_str ()
      in
      let no_src_edge =
        make_edge ~to_:p_cid ~target_name:"d#a" ~target_label:"v1"
          ~source:Sr.Edge.No_source ~cited:Sr.Edge.No_cited ~subject:"a.md@L1C1"
          ()
      in
      let unpinned_edge =
        make_edge ~to_:(name_cid "d#a") ~target_name:"d#a"
          ~source:(Sr.Edge.Declared b_id)
          ~cited:
            (Sr.Edge.Cited_declared
               { id = Object.content_id a_v2; item_kind = Kw.Req })
          ~subject:"a.md@L2C1" ()
      in
      let ext_edge =
        make_edge ~to_:(ext_cid "gh/1") ~source:(Sr.Edge.Declared b_id)
          ~cited:(Sr.Edge.Cited_external (text_of "gh/1"))
          ~subject:"a.md@L3C1" ()
      in
      let missing_target_name =
        make_edge ~to_:p_cid ~target_label:"v1" ~source:(Sr.Edge.Declared b_id)
          ~cited:Sr.Edge.No_cited ~subject:"a.md@L4C1" ()
      in
      let missing_target_label =
        make_edge ~to_:p_cid ~target_name:"d#a" ~source:(Sr.Edge.Declared b_id)
          ~cited:Sr.Edge.No_cited ~subject:"a.md@L5C1" ()
      in
      let name_target_with_label =
        make_edge ~to_:(name_cid "d#a") ~target_name:"d#a" ~target_label:"v1"
          ~source:(Sr.Edge.Declared b_id) ~cited:Sr.Edge.No_cited
          ~subject:"a.md@L6C1" ()
      in
      let synth_fs =
        Revision_findings.suspect ~items
          ~edges:
            [
              same_loc_edge;
              same_loc_edge;
              no_src_edge;
              unpinned_edge;
              ext_edge;
              missing_target_name;
              missing_target_label;
              name_target_with_label;
            ]
      in
      check_strings
        "identical duplicate edges keep location; No_source, name:, ext:, \
         incomplete pin edges, and a name: target with a label are ignored"
        [ Printf.sprintf "suspect|%s|a.md:0..9" subj_str ]
        (List.map finding_to_summary synth_fs);

      let diff_path_edge =
        make_edge ~file:"b.md" ~to_:p_cid ~target_name:"d#a" ~target_label:"v1"
          ~source:(Sr.Edge.Declared b_id) ~cited:Sr.Edge.No_cited
          ~subject:subj_str ()
      in
      let diff_from_edge =
        make_edge ~file:"a.md" ~span:{ Text.from = 1; to_ = 9 } ~to_:p_cid
          ~target_name:"d#a" ~target_label:"v1" ~source:(Sr.Edge.Declared b_id)
          ~cited:Sr.Edge.No_cited ~subject:subj_str ()
      in
      let diff_to_edge =
        make_edge ~file:"a.md"
          ~span:{ Text.from = 0; to_ = 10 }
          ~to_:p_cid ~target_name:"d#a" ~target_label:"v1"
          ~source:(Sr.Edge.Declared b_id) ~cited:Sr.Edge.No_cited
          ~subject:subj_str ()
      in
      List.iter
        (fun (label, pair) ->
          let got = Revision_findings.suspect ~items ~edges:pair in
          check_strings label
            [ Printf.sprintf "suspect|%s|none" subj_str ]
            (List.map finding_to_summary got))
        [
          ( "two edges differing only in path strip location",
            [ same_loc_edge; diff_path_edge ] );
          ( "two edges differing only in span.from strip location",
            [ same_loc_edge; diff_from_edge ] );
          ( "two edges differing only in span.to strip location",
            [ same_loc_edge; diff_to_edge ] );
          ( "three edges with two distinct locations strip location",
            [ same_loc_edge; same_loc_edge; diff_to_edge ] );
        ];

      let multi_ex_tree =
        analyze_md
          [
            ( "d.md",
              "# D\n\
               @design d@v1\n\n\
               ## A\n\
               @req a@v2\n\
               New.\n\n\
               ## B\n\
               @req b@v1\n\
               @cites #a@v1\n\
               Norm.\n\n\
               @example First [a](sinter:#a@v1).\n\n\
               @example Second [a](sinter:#a@v1).\n" );
            ( "site.md",
              "# Site\n\n\
               @cites d#a@v1\n\
               See [a](sinter:d#a@v1) and [a](sinter:d#a@v1).\n" );
          ]
      in
      let multi_ex_fs =
        Revision_findings.of_trees ~tree:multi_ex_tree ~base:None
      in
      let cites source span =
        Printf.sprintf "suspect|%s cites %s|d.md:%s" source a_pin span
      in
      check_strings
        "the parent, 2 separate examples, and 3 site citations (2 on one line) \
         give 6 suspect findings with exact subjects and locations"
        [
          cites "example:8ef7aba8a056a7394e1c8769a3471f8a" "89..106";
          cites "example:f73cb489199172f80731d8c9b53fe486" "125..142";
          cites (item_cid multi_ex_tree "d#b") "61..66";
          "suspect|site.md@L3C8|site.md:15..21";
          "suspect|site.md@L4C28|site.md:49..67";
          "suspect|site.md@L4C5|site.md:26..44";
        ]
        (List.map finding_to_summary multi_ex_fs))

let shuffle_gen list =
  let arr = Array.of_list list in
  let n = Array.length arr in
  if n <= 1 then Gen.return list
  else
    Gen.map
      (fun swaps ->
        let copy = Array.copy arr in
        List.iteri
          (fun i j ->
            let tmp = copy.(i) in
            copy.(i) <- copy.(j);
            copy.(j) <- tmp)
          swaps;
        Array.to_list copy)
      (Gen.flatten_list (List.init n (fun i -> Gen.int_range i (n - 1))))

let is_strictly_sorted cmp =
  let rec go = function
    | [] | [ _ ] -> true
    | a :: (b :: _ as rest) -> cmp a b < 0 && go rest
  in
  go

(* @verifies revisions#give-needs-revision-findings@r1
   needs_revision returns the same sorted list without duplicates for every
   permutation of its tree and base declared-item lists, and returns the empty
   list whenever tree and base hold the same items. *)
let needs_revision_order_and_reflexive_property =
  let base_tree =
    analyze_md
      [
        ( "d.md",
          "# D\n\
           @design d@v1\n\n\
           ## S\n\
           @spec s@v1\n\n\
           ### A\n\
           @req a@v1\n\
           Old A.\n\n\
           ### B\n\
           @req b@v1\n\
           Old B.\n" );
        ("dec.md", "# Dec\n@decision dec@v1\nOld.\n");
        ("t.md", "# T\n@spec top@v1\n\n## X\n@atom x@v1\nOld X.\n");
      ]
  in
  let head_tree =
    analyze_md
      [
        ( "d.md",
          "# D\n\
           @design d@v1\n\n\
           ## S\n\
           @spec s@v1\n\n\
           ### A\n\
           @req a@v1\n\
           New A.\n\n\
           ### B\n\
           @req b@v2\n\
           New B.\n\n\
           ### C\n\
           @req c@v1\n\
           Added.\n" );
        ("dec.md", "# Dec\n@decision dec@v1\nNew.\n");
        ("t.md", "# T\n@spec top@v1\n\n## X\n@term x@v1\nOld X.\n");
      ]
  in
  let base_items =
    Sr.Declared_item.of_tree ~tree:(Lazy.force base_slot) base_tree
  in
  let head_items =
    Sr.Declared_item.of_tree ~tree:(Lazy.force head_slot) head_tree
  in
  let reference =
    Revision_findings.needs_revision ~tree:head_items ~base:base_items
  in
  property ~count:100
    ~name:
      "needs_revision is permutation-invariant, strictly sorted, and reflexive"
    ~print:(fun _ -> "permuted declared-item lists")
    (Gen.pair (shuffle_gen head_items) (shuffle_gen base_items))
    (fun (h, b) ->
      let got = Revision_findings.needs_revision ~tree:h ~base:b in
      let refl = Revision_findings.needs_revision ~tree:h ~base:h in
      List.map finding_to_summary got = List.map finding_to_summary reference
      && is_strictly_sorted Revision_findings.compare got
      && List.for_all
           (fun (f : Revision_findings.t) ->
             f.class_ = Revision_findings.Needs_revision
             && Option.is_some f.location)
           got
      && refl = [])

(* @verifies revisions#give-suspect-findings@r1
   suspect returns the same strictly sorted list without duplicates for every
   permutation of its declared-item and edge lists. *)
let suspect_order_property =
  let tree =
    analyze_md
      [
        ( "d.md",
          "# D\n\
           @design d@v1\n\n\
           ## A\n\
           @req a@v2\n\
           A.\n\n\
           ## T\n\
           @term t\n\
           Term.\n\n\
           ## B\n\
           @req b@v1\n\
           @cites {#a@v1, #t@v1, #ghost@v1}\n\
           See [a](sinter:#a@v1).\n\n\
           @example Uses [a](sinter:#a@v1).\n" );
        ("notes.md", "# Notes\n\n@cites d#a@v1\n@satisfies d#t@v1\n");
      ]
  in
  let items = Sr.Declared_item.of_tree ~tree:(Lazy.force head_slot) tree in
  let edges = Sr.Edge.of_tree ~tree:(Lazy.force head_slot) tree in
  let reference = Revision_findings.suspect ~items ~edges in
  property ~count:100
    ~name:"suspect is permutation-invariant and strictly sorted"
    ~print:(fun _ -> "permuted items and edges")
    (Gen.pair (shuffle_gen items) (shuffle_gen edges))
    (fun (it, ed) ->
      let got = Revision_findings.suspect ~items:it ~edges:ed in
      List.map finding_to_summary got = List.map finding_to_summary reference
      && is_strictly_sorted Revision_findings.compare got
      && List.for_all
           (fun (f : Revision_findings.t) ->
             f.class_ = Revision_findings.Suspect)
           got)

let assert_invalid_input label = function
  | Error (Run_fault.Invalid_input _) -> ()
  | Error _ -> Alcotest.failf "expected Run_fault.Invalid_input for %s" label
  | Ok _ -> Alcotest.failf "expected Error Invalid_input, got Ok for %s" label

(* @verifies revisions#give-needs-revision-findings@r1
   @verifies revisions#give-suspect-findings@r1
   Revisions_node.descriptor declares node name "revisions", role Transform,
   required inputs declared-items and edges, no optional inputs, and output
   raw-findings. Revisions_node.node filters by head and optional base slots,
   ignores unrelated slots and base edges, emits findings in
   Revision_findings.compare order, and rejects malformed or non-JSON input
   records with Run_fault.Invalid_input. *)
let revisions_node_unit =
  case
    "Revisions_node descriptor, slot filtering, and strict v3 decode rejection"
    (fun () ->
      let d = Revisions_node.descriptor in
      check_string "descriptor name" "revisions"
        (Node_name.to_string (Node_descriptor.name d));
      check_bool "descriptor role is Transform" true
        (Node_descriptor.role d = Node_descriptor.Transform);
      check_strings "required inputs"
        [ "declared-items"; "edges" ]
        (List.map Stream_name.to_string (Node_descriptor.required_inputs d));
      check_strings "optional inputs" []
        (List.map Stream_name.to_string (Node_descriptor.optional_inputs d));
      check_strings "outputs" [ "raw-findings" ]
        (List.map Stream_name.to_string (Node_descriptor.outputs d));

      let head = Lazy.force head_slot in
      let base = Lazy.force base_slot in
      let other = slot_of "other" in
      let base_tree =
        analyze_md
          [
            ( "d.md",
              "# D\n\
               @design d@v1\n\n\
               ## A\n\
               @req a@v1\n\
               Old.\n\n\
               ## StaleBase\n\
               @req sb@v1\n\
               @cites #a@v0\n" );
          ]
      in
      let head_tree =
        analyze_md
          [
            ( "d.md",
              "# D\n\
               @design d@v1\n\n\
               ## A\n\
               @req a@v1\n\
               New.\n\n\
               ## U\n\
               @req u@v1\n\
               @cites #a@v0\n" );
          ]
      in
      let other_tree =
        analyze_md
          [
            ( "o.md",
              "# O\n\
               @design o@v1\n\n\
               ## X\n\
               @req x@v1\n\
               @cites #y@v0\n\n\
               ## Y\n\
               @req y@v2\n\
               Y.\n" );
          ]
      in
      let decls =
        List.map Sr.Declared_item.to_json
          (Sr.Declared_item.of_tree ~tree:head head_tree
          @ Sr.Declared_item.of_tree ~tree:base base_tree
          @ Sr.Declared_item.of_tree ~tree:other other_tree)
      in
      let edges =
        List.map Sr.Edge.to_json
          (Sr.Edge.of_tree ~tree:head head_tree
          @ Sr.Edge.of_tree ~tree:base base_tree
          @ Sr.Edge.of_tree ~tree:other other_tree)
      in
      let emitted, _ =
        unwrap_ok "head + base + other run"
          (run_revisions_node ~head ~base:(Some base) ~decls ~edges)
      in
      let expected =
        List.map
          (Revision_findings.to_finding_parts ~tree:head)
          (Revision_findings.of_trees ~tree:head_tree ~base:(Some base_tree))
      in
      check_int "exact finding count ignoring base edges and other slot"
        (List.length expected) (List.length emitted);
      List.iter2
        (fun e g ->
          check_bool "exact emission order and parts" true
            (Finding_parts.equal e g))
        expected emitted;

      let emitted_no_base, _ =
        unwrap_ok "head only (base = None) run"
          (run_revisions_node ~head ~base:None ~decls ~edges)
      in
      check_bool "base = None emits only suspect findings" true
        (List.for_all
           (fun f ->
             String.equal
               (Text.encode (Class_slug.to_text (Finding_parts.class_slug f)))
               "suspect")
           emitted_no_base);
      check_int "base = None emits 1 suspect finding" 1
        (List.length emitted_no_base);

      let emitted_same_slot, _ =
        unwrap_ok "base = Some head"
          (run_revisions_node ~head ~base:(Some head) ~decls ~edges)
      in
      check_int "base = Some head emits only suspect findings" 1
        (List.length emitted_same_slot);

      let valid_decl = List.hd decls in
      let valid_edge = List.hd edges in
      assert_invalid_input "declared-items missing key"
        (run_revisions_node ~head ~base:(Some base)
           ~decls:[ drop_member "content-hash" valid_decl ]
           ~edges:[]);
      assert_invalid_input "declared-items extra key"
        (run_revisions_node ~head ~base:(Some base)
           ~decls:[ set_member "extra" (jstr "bad") valid_decl ]
           ~edges:[]);
      assert_invalid_input "declared-items non-object"
        (run_revisions_node ~head ~base:(Some base)
           ~decls:[ jstr "nope" ]
           ~edges:[]);
      assert_invalid_input "declared-items invalid on unrelated slot"
        (run_revisions_node ~head ~base:(Some base)
           ~decls:
             [
               drop_member "kind" (set_member "tree" (jstr "other") valid_decl);
             ]
           ~edges:[]);
      assert_invalid_input "edges missing key"
        (run_revisions_node ~head ~base:(Some base) ~decls:[]
           ~edges:[ drop_member "to" valid_edge ]);
      assert_invalid_input "edges extra key"
        (run_revisions_node ~head ~base:(Some base) ~decls:[]
           ~edges:[ set_member "extra" (jint 1) valid_edge ]);
      assert_invalid_input "edges invalid on unrelated slot"
        (run_revisions_node ~head ~base:(Some base) ~decls:[]
           ~edges:
             [
               drop_member "subject"
                 (set_member "tree" (jstr "other") valid_edge);
             ]);

      let obj_env =
        Object_envelope.to_json
          (Object_envelope.make ~tree:head
             (make_decl_obj Kw.Decision "x" ~label:"v1" "X."))
      in
      let g_bad_decl_kind =
        unwrap_ok "bad decl stream kind graph"
          (Graph.make
             ~streams:
               [
                 (stream_of "declared-items", Stream_kind.Canonical_object);
                 (stream_of "edges", Stream_kind.Json_value);
                 (stream_of "raw-findings", Stream_kind.Finding);
               ]
             ~sources:[ stream_of "declared-items"; stream_of "edges" ]
             [
               Revisions_node.node ~head ~base:None;
               pass_through_findings_node ();
             ])
      in
      assert_invalid_input "non-json record on declared-items"
        (Posix_run.run g_bad_decl_kind
           ~sources:
             [
               (stream_of "declared-items", [ obj_env ]); (stream_of "edges", []);
             ]
           ~slots:[] ~store:None);

      let g_bad_edge_kind =
        unwrap_ok "bad edge stream kind graph"
          (Graph.make
             ~streams:
               [
                 (stream_of "declared-items", Stream_kind.Json_value);
                 (stream_of "edges", Stream_kind.Canonical_object);
                 (stream_of "raw-findings", Stream_kind.Finding);
               ]
             ~sources:[ stream_of "declared-items"; stream_of "edges" ]
             [
               Revisions_node.node ~head ~base:None;
               pass_through_findings_node ();
             ])
      in
      assert_invalid_input "non-json record on edges"
        (Posix_run.run g_bad_edge_kind
           ~sources:
             [
               (stream_of "declared-items", []); (stream_of "edges", [ obj_env ]);
             ]
           ~slots:[] ~store:None))

(* @verifies revisions#give-needs-revision-findings@r1
   @verifies revisions#give-suspect-findings@r1
   Revisions_node.node emits the exact same finding sequence regardless of the
   arrival order of declared-items and edges records. *)
let revisions_node_permutation_property =
  let head = Lazy.force head_slot in
  let base = Lazy.force base_slot in
  let base_tree =
    analyze_md
      [
        ( "d.md",
          "# D\n\
           @design d@v1\n\n\
           ## A\n\
           @req a@v1\n\
           Old A.\n\n\
           ## B\n\
           @req b@v1\n\
           Old B.\n" );
        ("dec.md", "# Dec\n@decision dec@v1\nOld.\n");
      ]
  in
  let head_tree =
    analyze_md
      [
        ( "d.md",
          "# D\n\
           @design d@v1\n\n\
           ## A\n\
           @req a@v1\n\
           New A.\n\n\
           ## B\n\
           @req b@v2\n\
           New B.\n\n\
           ## C\n\
           @req c@v1\n\
           @cites #b@v1\n\n\
           @example See [b](sinter:#b@v1).\n" );
        ("dec.md", "# Dec\n@decision dec@v1\nNew.\n");
      ]
  in
  let decls =
    List.map Sr.Declared_item.to_json
      (Sr.Declared_item.of_tree ~tree:head head_tree
      @ Sr.Declared_item.of_tree ~tree:base base_tree)
  in
  let edges =
    List.map Sr.Edge.to_json
      (Sr.Edge.of_tree ~tree:head head_tree
      @ Sr.Edge.of_tree ~tree:base base_tree)
  in
  let ref_emitted, ref_sink =
    unwrap_ok "reference revisions run"
      (run_revisions_node ~head ~base:(Some base) ~decls ~edges)
  in
  let encode_findings fs =
    List.map (fun f -> J.canonical_byte_sequence (Finding_parts.to_json f)) fs
  in
  let ref_emitted_s = encode_findings ref_emitted in
  let ref_sink_s = encode_findings ref_sink in
  property ~count:100
    ~name:"Revisions_node output is independent of input record order"
    ~print:(fun _ -> "permuted revisions node inputs")
    (Gen.pair (shuffle_gen decls) (shuffle_gen edges))
    (fun (d, e) ->
      match run_revisions_node ~head ~base:(Some base) ~decls:d ~edges:e with
      | Ok (emitted, sink) ->
          encode_findings emitted = ref_emitted_s
          && encode_findings sink = ref_sink_s
      | Error _ -> false)

let retirement_records_to_strings recs =
  List.map
    (fun r -> J.canonical_byte_sequence (Retirement.Record.to_json r))
    recs

let retirement_error_to_string = function
  | Retirement_node.Missing_state cid -> "missing:" ^ Content_id.to_string cid
  | Conflicting_states cid -> "conflicting:" ^ Content_id.to_string cid
  | Unknown_container cid -> "unknown:" ^ Content_id.to_string cid
  | Invalid_containment -> "invalid_containment"

(* @verifies ontology#compute-states-from-artifacts@r1
   @cites ontology#{
       deprecated-item@r1, effective-supersedes-edge@r1, retired-item@r1,
   }
   Retirement_node.compute computes item retirement status and effective
   supersedes edges with and without approval states, including the states
   declined and neither, which make no edge effective, keeps effective supersedes
   edges out of retired approved non-deprecated items in chains such as
   C -> B -> A, keeps cycle members in force while emitting their effective
   edges, propagates container deprecation and retirement, handles duplicate
   declarations sharing a content ID across files, and reports Missing_state,
   Conflicting_states, Unknown_container, and Invalid_containment errors. *)
let retirement_compute_unit =
  case
    "Retirement_node.compute covers chains, cycles, duplicates, fallback, and \
     errors" (fun () ->
      let head = Lazy.force head_slot in
      let chain_tree =
        analyze_md
          [
            ("a.md", "# A\n@decision a@v1\nA.\n");
            ("b.md", "# B\n@decision b@v1\n@supersedes a@v1\nB.\n");
            ("c.md", "# C\n@decision c@v1\n@supersedes b@v1\nC.\n");
          ]
      in
      let chain_items = Sr.Declared_item.of_tree ~tree:head chain_tree in
      let chain_edges = Sr.Edge.of_tree ~tree:head chain_tree in
      let find_item name items =
        unwrap_some name
          (List.find_opt
             (fun (it : Sr.Declared_item.t) ->
               String.equal (Text.encode it.name) name)
             items)
      in
      let it_a = find_item "a" chain_items in
      let it_b = find_item "b" chain_items in
      let it_c = find_item "c" chain_items in

      let recs_fallback =
        unwrap_ok "chain fallback"
          (Retirement_node.compute ~tree:head chain_items chain_edges
             ~states:None)
      in
      let item_statuses recs =
        List.filter_map
          (function
            | Retirement.Record.Item { name; state; deprecated; in_force; _ } ->
                Some
                  (Printf.sprintf "%s:%s:dep=%b:force=%b" (Text.encode name)
                     (Approval_state.to_string state)
                     deprecated in_force)
            | Effective_supersedes _ -> None)
          recs
      in
      let eff_edges recs =
        List.filter_map
          (function
            | Retirement.Record.Effective_supersedes { source_id; cited_id; _ }
              ->
                Some
                  (Printf.sprintf "%s->%s"
                     (Content_id.to_string source_id)
                     (Content_id.to_string cited_id))
            | Item _ -> None)
          recs
      in
      check_strings "C->B->A fallback item statuses"
        [
          "a:approved:dep=false:force=false";
          "b:approved:dep=false:force=false";
          "c:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses recs_fallback));
      check_strings "C->B->A retired approved B keeps effective B->A edge"
        (List.sort String.compare
           [
             Printf.sprintf "%s->%s"
               (Content_id.to_string it_c.content_id)
               (Content_id.to_string it_b.content_id);
             Printf.sprintf "%s->%s"
               (Content_id.to_string it_b.content_id)
               (Content_id.to_string it_a.content_id);
           ])
        (List.sort String.compare (eff_edges recs_fallback));
      check_bool "records sorted by compare_canonical" true
        (is_strictly_sorted J.compare_canonical
           (List.map Retirement.Record.to_json recs_fallback));

      let states_b_declined =
        [
          make_state_record it_a.object_ ~own:Approved ~state:Approved;
          make_state_record it_b.object_ ~own:Declined ~state:Declined;
          make_state_record it_c.object_ ~own:Approved ~state:Approved;
        ]
      in
      let recs_b_declined =
        unwrap_ok "chain B declined"
          (Retirement_node.compute ~tree:head chain_items chain_edges
             ~states:(Some states_b_declined))
      in
      check_strings "C->B->A with B declined leaves A in force"
        [
          "a:approved:dep=false:force=true";
          "b:declined:dep=false:force=false";
          "c:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses recs_b_declined));
      check_strings "C->B->A with B declined has only effective C->B"
        [
          Printf.sprintf "%s->%s"
            (Content_id.to_string it_c.content_id)
            (Content_id.to_string it_b.content_id);
        ]
        (eff_edges recs_b_declined);

      let recs_b_neither =
        unwrap_ok "chain B neither"
          (Retirement_node.compute ~tree:head chain_items chain_edges
             ~states:
               (Some
                  [
                    make_state_record it_a.object_ ~own:Approved ~state:Approved;
                    make_state_record it_b.object_ ~own:Neither ~state:Neither;
                    make_state_record it_c.object_ ~own:Approved ~state:Approved;
                  ]))
      in
      check_strings "C->B->A with B neither leaves A in force"
        [
          "a:approved:dep=false:force=true";
          "b:neither:dep=false:force=false";
          "c:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses recs_b_neither));
      check_strings "C->B->A with B neither has only effective C->B"
        [
          Printf.sprintf "%s->%s"
            (Content_id.to_string it_c.content_id)
            (Content_id.to_string it_b.content_id);
        ]
        (eff_edges recs_b_neither);

      let dep_chain_tree =
        analyze_md
          [
            ("a.md", "# A\n@decision a@v1\nA.\n");
            ("b.md", "# B\n@decision b@v1\n@deprecated\n@supersedes a@v1\nB.\n");
            ("c.md", "# C\n@decision c@v1\n@supersedes b@v1\nC.\n");
          ]
      in
      let dep_recs =
        unwrap_ok "deprecated B chain"
          (Retirement_node.compute ~tree:head
             (Sr.Declared_item.of_tree ~tree:head dep_chain_tree)
             (Sr.Edge.of_tree ~tree:head dep_chain_tree)
             ~states:None)
      in
      check_strings "deprecated B does not retire A"
        [
          "a:approved:dep=false:force=true";
          "b:approved:dep=true:force=false";
          "c:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses dep_recs));
      check_int "deprecated B leaves only 1 effective edge" 1
        (List.length (eff_edges dep_recs));

      let cycle_tree =
        analyze_md
          [
            ("a.md", "# A\n@decision a@v1\n@supersedes b@v1\nA.\n");
            ("b.md", "# B\n@decision b@v1\n@supersedes a@v1\nB.\n");
            ("self.md", "# Self\n@decision s@v1\n@supersedes s@v1\nS.\n");
          ]
      in
      let cycle_recs =
        unwrap_ok "cycles"
          (Retirement_node.compute ~tree:head
             (Sr.Declared_item.of_tree ~tree:head cycle_tree)
             (Sr.Edge.of_tree ~tree:head cycle_tree)
             ~states:None)
      in
      check_strings "cycle and self-cycle items remain in force"
        [
          "a:approved:dep=false:force=true";
          "b:approved:dep=false:force=true";
          "s:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses cycle_recs));
      check_int "cycle and self-cycle emit all 3 effective edges" 3
        (List.length (eff_edges cycle_recs));

      let dup_tree =
        analyze_md
          [
            ("a1.md", "# A\n@decision a@v1\nSame.\n");
            ("a2.md", "# A\n@decision a@v1\nSame.\n");
            ("b1.md", "# B\n@decision b@v1\n@supersedes a@v1\nB.\n");
          ]
      in
      let dup_items = Sr.Declared_item.of_tree ~tree:head dup_tree in
      let dup_a = find_item "a" dup_items in
      let dup_b = find_item "b" dup_items in
      let dup_sup_edge =
        make_edge ~kind:Citation.Supersedes ~to_:(pin_cid "a" "v1")
          ~target_name:"a" ~target_label:"v1"
          ~source:(Sr.Edge.Declared dup_b.content_id)
          ~cited:
            (Sr.Edge.Cited_declared
               { id = dup_a.content_id; item_kind = Kw.Decision })
          ~subject:
            (Printf.sprintf "%s supersedes %s"
               (Content_id.to_string dup_b.content_id)
               (Content_id.to_string (pin_cid "a" "v1")))
          ()
      in
      let dup_recs =
        unwrap_ok "duplicate content-id across files"
          (Retirement_node.compute ~tree:head dup_items [ dup_sup_edge ]
             ~states:None)
      in
      check_strings
        "duplicate declarations sharing content-id collapse to 1 Item record \
         and both positions retire"
        [
          "a:approved:dep=false:force=false"; "b:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses dup_recs));
      check_int "duplicate declarations emit 1 deduplicated effective edge" 1
        (List.length (eff_edges dup_recs));

      let d_obj = make_decl_obj Kw.Design "d" ~label:"v1" "D." in
      let d_id = Object.content_id d_obj in
      let s_dep =
        make_decl_obj ~deprecated:true Kw.Spec "d#s" ~label:"v1" "Dep spec."
      in
      let s_dep_id = Object.content_id s_dep in
      let r_same = make_decl_obj Kw.Req "d#r" ~label:"v1" "Req." in
      let dup_mixed_recs =
        unwrap_ok "same content-id with differing container deprecation"
          (Retirement_node.compute ~tree:head
             [
               make_decl_item ~file:"d.md" ~line:1 d_obj;
               make_decl_item ~file:"d.md" ~line:2
                 ~design:(text_of "d", d_id)
                 s_dep;
               make_decl_item ~file:"d.md" ~line:3
                 ~design:(text_of "d", d_id)
                 ~specification:(text_of "d#s", s_dep_id)
                 r_same;
               make_decl_item ~file:"extra.md" ~line:1
                 ~design:(text_of "d", d_id)
                 r_same;
             ]
             [] ~states:None)
      in
      check_strings
        "identical req inside deprecated spec and outside emits both distinct \
         status records"
        [
          "d#r:approved:dep=false:force=true";
          "d#r:approved:dep=true:force=false";
          "d#s:approved:dep=true:force=false";
          "d:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses dup_mixed_recs));

      let dup_matching_states =
        [
          make_state_record it_a.object_ ~own:Approved ~state:Approved;
          make_state_record it_a.object_ ~own:Neither ~state:Approved;
          make_state_record it_b.object_ ~own:Approved ~state:Approved;
          make_state_record it_c.object_ ~own:Approved ~state:Approved;
        ]
      in
      check_bool "duplicate state records with same state succeed" true
        (Result.is_ok
           (Retirement_node.compute ~tree:head chain_items chain_edges
              ~states:(Some dup_matching_states)));

      let non_fitting_edge =
        make_edge ~kind:Citation.Supersedes ~to_:(pin_cid "a" "v1")
          ~target_name:"a" ~target_label:"v1"
          ~source:(Sr.Edge.Declared (Object.content_id r_same))
          ~cited:
            (Sr.Edge.Cited_declared
               { id = it_a.content_id; item_kind = Kw.Decision })
          ~fits:false ~subject:"a.md@L1C1" ()
      in
      let absent_edge =
        make_edge ~kind:Citation.Supersedes ~to_:(pin_cid "a" "v1")
          ~target_name:"a" ~target_label:"v1"
          ~source:
            (Sr.Edge.Declared
               (cid_of "decision:00000000000000000000000000000000"))
          ~cited:
            (Sr.Edge.Cited_declared
               { id = it_a.content_id; item_kind = Kw.Decision })
          ~subject:"a.md@L2C1" ()
      in
      let site_sup_edge =
        make_edge ~kind:Citation.Supersedes ~to_:(pin_cid "a" "v1")
          ~target_name:"a" ~target_label:"v1" ~source:Sr.Edge.Site
          ~cited:
            (Sr.Edge.Cited_declared
               { id = it_a.content_id; item_kind = Kw.Decision })
          ~subject:"a.md@L3C1" ()
      in
      let ignored_recs =
        unwrap_ok "non-fitting, absent-source, and site supersedes edges"
          (Retirement_node.compute ~tree:head
             [
               make_decl_item it_a.object_;
               make_decl_item d_obj;
               make_decl_item ~design:(text_of "d", d_id) r_same;
             ]
             [ non_fitting_edge; absent_edge; site_sup_edge ]
             ~states:None)
      in
      check_strings "ignored supersedes edges emit no effective edge" []
        (eff_edges ignored_recs);

      let expect_err label expected res =
        match res with
        | Ok _ ->
            Alcotest.failf "expected Error %s for %s, got Ok" expected label
        | Error e -> check_string label expected (retirement_error_to_string e)
      in
      expect_err "missing state"
        ("missing:" ^ Content_id.to_string it_a.content_id)
        (Retirement_node.compute ~tree:head [ it_a ] [] ~states:(Some []));
      expect_err "conflicting states"
        ("conflicting:" ^ Content_id.to_string it_a.content_id)
        (Retirement_node.compute ~tree:head [ it_a ] []
           ~states:
             (Some
                [
                  make_state_record it_a.object_ ~own:Approved ~state:Approved;
                  make_state_record it_a.object_ ~own:Declined ~state:Declined;
                ]));
      let ghost_d_id = cid_of "design:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" in
      let ghost_s_id = cid_of "spec:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" in
      expect_err "unknown design container"
        ("unknown:" ^ Content_id.to_string ghost_d_id)
        (Retirement_node.compute ~tree:head
           [ make_decl_item ~design:(text_of "d", ghost_d_id) r_same ]
           [] ~states:None);
      expect_err "unknown spec container"
        ("unknown:" ^ Content_id.to_string ghost_s_id)
        (Retirement_node.compute ~tree:head
           [
             make_decl_item d_obj;
             make_decl_item
               ~design:(text_of "d", d_id)
               ~specification:(text_of "d#s", ghost_s_id)
               r_same;
           ]
           [] ~states:None);
      expect_err "invalid containment: decision inside design"
        "invalid_containment"
        (Retirement_node.compute ~tree:head
           [
             make_decl_item d_obj;
             make_decl_item ~design:(text_of "d", d_id) it_a.object_;
           ]
           [] ~states:None);
      expect_err "invalid containment: req design mismatch with spec design"
        "invalid_containment"
        (Retirement_node.compute ~tree:head
           [
             make_decl_item d_obj;
             make_decl_item ~file:"s.md" ~design:(text_of "d", d_id) s_dep;
             make_decl_item ~file:"r.md"
               ~specification:(text_of "d#s", s_dep_id)
               r_same;
           ]
           [] ~states:None);
      expect_err "invalid containment: design inside design"
        "invalid_containment"
        (Retirement_node.compute ~tree:head
           [
             make_decl_item ~file:"d1.md" d_obj;
             make_decl_item ~file:"d2.md"
               ~design:(text_of "d", d_id)
               (make_decl_obj Kw.Design "d2" ~label:"v1" "D2.");
           ]
           [] ~states:None);
      expect_err "invalid containment: spec inside spec" "invalid_containment"
        (Retirement_node.compute ~tree:head
           [
             make_decl_item d_obj;
             make_decl_item ~file:"s1.md" ~design:(text_of "d", d_id) s_dep;
             make_decl_item ~file:"s2.md"
               ~design:(text_of "d", d_id)
               ~specification:(text_of "d#s", s_dep_id)
               (make_decl_obj Kw.Spec "d#s2" ~label:"v1" "S2.");
           ]
           [] ~states:None);
      expect_err "invalid containment: req design points to non-design"
        "invalid_containment"
        (Retirement_node.compute ~tree:head
           [
             make_decl_item it_a.object_;
             make_decl_item ~design:(text_of "a", it_a.content_id) r_same;
           ]
           [] ~states:None);
      expect_err "invalid containment: req spec points to non-spec"
        "invalid_containment"
        (Retirement_node.compute ~tree:head
           [
             make_decl_item d_obj;
             make_decl_item ~specification:(text_of "d", d_id) r_same;
           ]
           [] ~states:None);

      let dup_container_tree =
        analyze_md
          [
            ("d1.md", "# D\n@design d@v1\nSame.\n");
            ("d2.md", "# D\n@design d@v1\nSame.\n");
            ("dnew.md", "# Dnew\n@design dnew@v1\n@supersedes d@v1\nNew.\n");
          ]
      in
      let d_items_base =
        Sr.Declared_item.of_tree ~tree:head dup_container_tree
      in
      let d_one = find_item "d" d_items_base in
      let d_new = find_item "dnew" d_items_base in
      let child_r = make_decl_obj Kw.Req "d#r" ~label:"v1" "Child." in
      let d_items_with_child =
        d_items_base
        @ [
            make_decl_item ~file:"r.md"
              ~design:(text_of "d", d_one.content_id)
              child_r;
          ]
      in
      let sup_d_edge =
        make_edge ~kind:Citation.Supersedes ~to_:(pin_cid "d" "v1")
          ~target_name:"d" ~target_label:"v1"
          ~source:(Sr.Edge.Declared d_new.content_id)
          ~cited:
            (Sr.Edge.Cited_declared
               { id = d_one.content_id; item_kind = Kw.Design })
          ~subject:
            (Printf.sprintf "%s supersedes %s"
               (Content_id.to_string d_new.content_id)
               (Content_id.to_string (pin_cid "d" "v1")))
          ()
      in
      let dup_cont_recs =
        unwrap_ok "superseded duplicate container retires child"
          (Retirement_node.compute ~tree:head d_items_with_child [ sup_d_edge ]
             ~states:None)
      in
      check_strings
        "superseded duplicate design retires its child without deprecation"
        [
          "d#r:approved:dep=false:force=false";
          "d:approved:dep=false:force=false";
          "dnew:approved:dep=false:force=true";
        ]
        (List.sort String.compare (item_statuses dup_cont_recs));

      let dep_design_tree =
        analyze_md
          [
            ( "d.md",
              "# D\n\
               @design d@v1\n\
               @deprecated\n\n\
               ## S\n\
               @spec s@v1\n\n\
               ### R\n\
               @req r@v1\n\
               R.\n" );
          ]
      in
      let dep_design_recs =
        unwrap_ok "deprecated design hierarchy"
          (Retirement_node.compute ~tree:(slot_of "custom")
             (Sr.Declared_item.of_tree ~tree:head dep_design_tree)
             [] ~states:None)
      in
      check_strings
        "deprecated design propagates deprecated=true and in_force=false to \
         spec and req"
        [
          "d#r:approved:dep=true:force=false";
          "d#s:approved:dep=true:force=false";
          "d:approved:dep=true:force=false";
        ]
        (List.sort String.compare (item_statuses dep_design_recs));
      check_bool
        "compute tags output records with ~tree ignoring input item.tree" true
        (List.for_all
           (function
             | Retirement.Record.Item { tree; _ }
             | Effective_supersedes { tree; _ } ->
                 String.equal tree "custom")
           dep_design_recs);

      check_strings "empty items and edges return empty list" []
        (retirement_records_to_strings
           (unwrap_ok "empty compute"
              (Retirement_node.compute ~tree:head [] [] ~states:None)));
      check_strings "empty items with Some [] states return empty list" []
        (retirement_records_to_strings
           (unwrap_ok "empty compute with states"
              (Retirement_node.compute ~tree:head [] [] ~states:(Some [])))))

(* @verifies ontology#compute-states-from-artifacts@r1
   @cites ontology#{
       deprecated-item@r1, effective-supersedes-edge@r1, retired-item@r1,
   }
   Retirement_node.descriptor declares node name "compute-retirement", role
   Transform, required inputs active-streams, declared-items, and edges,
   optional input approval-states, and output retirement. Retirement_node.node
   falls back to treating every item as Approved when approval-states is not
   active, consumes approval-states from either a caller source or
   Sinter_plugin_approval.Subject_states.node when active, emits records per
   requested tree slot in code point order without duplicates, ignores
   unrelated slots, and ends the run with Run_fault.Invalid_input on a missing
   active-streams record, a record of the wrong case on any input stream, a
   malformed record of a requested or an unrelated slot, and every compute
   error, invalid containment among them. *)
let retirement_node_unit =
  case
    "Retirement_node descriptor, fallback, real Subject_states wiring, and \
     errors" (fun () ->
      let d = Retirement_node.descriptor in
      check_string "descriptor name" "compute-retirement"
        (Node_name.to_string (Node_descriptor.name d));
      check_bool "descriptor role is Transform" true
        (Node_descriptor.role d = Node_descriptor.Transform);
      check_strings "required inputs"
        [ "active-streams"; "declared-items"; "edges" ]
        (List.map Stream_name.to_string (Node_descriptor.required_inputs d));
      check_strings "optional inputs" [ "approval-states" ]
        (List.map Stream_name.to_string (Node_descriptor.optional_inputs d));
      check_strings "outputs" [ "retirement" ]
        (List.map Stream_name.to_string (Node_descriptor.outputs d));

      let head = Lazy.force head_slot in
      let base = Lazy.force base_slot in
      let other = slot_of "other" in
      let chain_tree =
        analyze_md
          [
            ("a.md", "# A\n@decision a@v1\nA.\n");
            ("b.md", "# B\n@decision b@v1\n@supersedes a@v1\nB.\n");
            ("c.md", "# C\n@decision c@v1\n@supersedes b@v1\nC.\n");
          ]
      in
      let other_tree = analyze_md [ ("z.md", "# Z\n@decision z@v1\nZ.\n") ] in
      let head_items = Sr.Declared_item.of_tree ~tree:head chain_tree in
      let head_edges = Sr.Edge.of_tree ~tree:head chain_tree in
      let base_items = Sr.Declared_item.of_tree ~tree:base chain_tree in
      let base_edges = Sr.Edge.of_tree ~tree:base chain_tree in
      let other_items = Sr.Declared_item.of_tree ~tree:other other_tree in

      let decls =
        List.map Sr.Declared_item.to_json (head_items @ base_items @ other_items)
      in
      let edges = List.map Sr.Edge.to_json (head_edges @ base_edges) in

      let recs_inactive =
        unwrap_ok "approval-states inactive run"
          (run_retirement_node ~trees:[ head; base; head ]
             ~with_approval_states:false ~decls ~edges ~states:[])
      in
      let expected_base =
        unwrap_ok "expected base"
          (Retirement_node.compute ~tree:base base_items base_edges ~states:None)
      in
      let expected_head =
        unwrap_ok "expected head"
          (Retirement_node.compute ~tree:head head_items head_edges ~states:None)
      in
      check_strings
        "inactive approval-states emits deduplicated slots in code point order \
         (base then head)"
        (retirement_records_to_strings (expected_base @ expected_head))
        (retirement_records_to_strings recs_inactive);

      let find_item name items =
        unwrap_some name
          (List.find_opt
             (fun (it : Sr.Declared_item.t) ->
               String.equal (Text.encode it.name) name)
             items)
      in
      let it_a = find_item "a" head_items in
      let it_b = find_item "b" head_items in
      let it_c = find_item "c" head_items in
      let appr_a =
        unwrap_some "approve a"
          (Object.approval ~by:(text_of "alice") ~judges:it_a.content_id
             ~revises:[] ())
      in
      let decl_b =
        unwrap_some "decline b"
          (Object.decline ~by:(text_of "alice") ~judges:it_b.content_id
             ~revises:[] ())
      in
      let appr_c =
        unwrap_some "approve c"
          (Object.approval ~by:(text_of "alice") ~judges:it_c.content_id
             ~revises:[] ())
      in
      let kinds =
        unwrap_some "approval kinds" (Approval_kinds.of_strings [ "decision" ])
      in
      let collected = ref [] in
      let g_integrated =
        unwrap_ok "integrated approval-states + compute-retirement graph"
          (Graph.make
             ~streams:
               [
                 (stream_of "declared-items", Stream_kind.Json_value);
                 (stream_of "edges", Stream_kind.Json_value);
                 (stream_of "store-objects", Stream_kind.Canonical_object);
                 (stream_of "approval-states", Stream_kind.Json_value);
                 (stream_of "retirement", Stream_kind.Json_value);
                 (stream_of "raw-findings", Stream_kind.Finding);
               ]
             ~sources:
               [
                 stream_of "declared-items";
                 stream_of "edges";
                 stream_of "store-objects";
               ]
             [
               Subject_states.node kinds ~persons:Persons.unbound
                 ~trees:[ (head, None) ];
               Retirement_node.node ~trees:[ head ];
               collector_node ~name:"collect-integrated"
                 ~inputs:[ stream_of "retirement" ]
                 collected;
               pass_through_findings_node ();
             ])
      in
      let store_objs =
        List.map
          (fun o -> Object_envelope.to_json (Object_envelope.make ~tree:head o))
          [ appr_a; decl_b; appr_c ]
      in
      ignore
        (unwrap_ok "integrated run"
           (Posix_run.run g_integrated
              ~sources:
                [
                  ( stream_of "declared-items",
                    List.map Sr.Declared_item.to_json head_items );
                  (stream_of "edges", List.map Sr.Edge.to_json head_edges);
                  (stream_of "store-objects", store_objs);
                ]
              ~slots:[] ~store:None));
      let integrated_recs =
        List.rev_map
          (fun (_, r) ->
            match r with
            | Record.Json j ->
                unwrap_some "integrated retirement record"
                  (Retirement.Record.of_json j)
            | _ -> Alcotest.fail "expected Json record")
          !collected
      in
      let expected_integrated =
        unwrap_ok "expected integrated"
          (Retirement_node.compute ~tree:head head_items head_edges
             ~states:
               (Some
                  [
                    make_state_record it_a.object_ ~own:Approved ~state:Approved;
                    make_state_record it_b.object_ ~own:Declined ~state:Declined;
                    make_state_record it_c.object_ ~own:Approved ~state:Approved;
                  ]))
      in
      check_strings
        "integrated Subject_states -> Retirement_node output matches"
        (retirement_records_to_strings expected_integrated)
        (retirement_records_to_strings integrated_recs);

      let valid_state =
        Approval_state.Record.to_json
          (make_state_record it_a.object_ ~own:Approved ~state:Approved)
      in
      assert_invalid_input "missing approval-states when active"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:true
           ~decls:(List.map Sr.Declared_item.to_json head_items)
           ~edges:[] ~states:[ valid_state ]);
      assert_invalid_input "malformed approval-states record"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:true
           ~decls:[] ~edges:[]
           ~states:[ drop_member "state" valid_state ]);
      assert_invalid_input "conflicting approval-states records"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:true
           ~decls:[ Sr.Declared_item.to_json it_a ]
           ~edges:[]
           ~states:
             [
               valid_state;
               Approval_state.Record.to_json
                 (make_state_record it_a.object_ ~own:Declined ~state:Declined);
             ]);
      assert_invalid_input "malformed declared-items record"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:false
           ~decls:[ drop_member "name" (Sr.Declared_item.to_json it_a) ]
           ~edges:[] ~states:[]);
      assert_invalid_input "malformed edges record"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:false
           ~decls:[]
           ~edges:[ drop_member "to" (List.hd edges) ]
           ~states:[]);

      let other_a = find_item "z" other_items in
      assert_invalid_input
        "malformed declared-items record of an unrelated slot"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:false
           ~decls:[ drop_member "name" (Sr.Declared_item.to_json other_a) ]
           ~edges:[] ~states:[]);
      assert_invalid_input "malformed edges record of an unrelated slot"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:false
           ~decls:[]
           ~edges:[ drop_member "to" (Sr.Edge.to_json (List.hd base_edges)) ]
           ~states:[]);
      assert_invalid_input
        "malformed approval-states record of an unrelated slot"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:true
           ~decls:[] ~edges:[]
           ~states:
             [
               drop_member "state"
                 (Approval_state.Record.to_json
                    (make_state_record ~tree:"other" other_a.object_
                       ~own:Approved ~state:Approved));
             ]);
      let d_obj = make_decl_obj Kw.Design "d" ~label:"v1" "D." in
      let s_obj = make_decl_obj Kw.Spec "d#s" ~label:"v1" "S." in
      let mismatch_decls =
        List.map
          (fun item ->
            match Sr.Declared_item.of_json (Sr.Declared_item.to_json item) with
            | Ok item -> item
            | Error _ -> Alcotest.fail "the declared-items record is not valid")
          [
            make_decl_item d_obj;
            make_decl_item ~file:"s.md" ~slug_owner:false s_obj;
            make_decl_item ~file:"r.md"
              ~design:(text_of "d", Object.content_id d_obj)
              ~specification:(text_of "d#s", Object.content_id s_obj)
              (make_decl_obj Kw.Req "d#r" ~label:"v1" "R.");
          ]
      in
      assert_invalid_input
        "a requirement whose specification has another design is invalid \
         containment in Retirement_node"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:false
           ~decls:(List.map Sr.Declared_item.to_json mismatch_decls)
           ~edges:[] ~states:[]);
      check_bool "the same items make Retirement_node.compute fail" true
        (match
           Retirement_node.compute ~tree:head mismatch_decls [] ~states:None
         with
        | Error Retirement_node.Invalid_containment -> true
        | Ok _ | Error _ -> false);

      let ghost_d_id = cid_of "design:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" in
      let orphan_r = make_decl_obj Kw.Req "d#r" ~label:"v1" "R." in
      let bad_container_decl =
        Sr.Declared_item.to_json
          (make_decl_item ~design:(text_of "d", ghost_d_id) orphan_r)
      in
      assert_invalid_input "unknown container in Retirement_node"
        (run_retirement_node ~trees:[ head ] ~with_approval_states:false
           ~decls:[ bad_container_decl ] ~edges:[] ~states:[]);

      (match Retirement_node.node ~trees:[ head ] with
      | Node.Transform (module M) ->
          let st = unwrap_ok "init" (M.init ()) in
          assert_invalid_input "finish without active-streams record"
            (M.finish st ~emit:(fun _ _ -> ()));
          let st1 =
            unwrap_ok "declared-items before active-streams"
              (M.on_record st
                 ~stream:(stream_of "declared-items")
                 (Record.json (Sr.Declared_item.to_json it_a))
                 ~emit:(fun _ _ -> ()))
          in
          let gd =
            unwrap_ok "graph descriptor for active-streams"
              (Graph_descriptor.make
                 ~streams:
                   [
                     (stream_of "declared-items", Stream_kind.Json_value);
                     (stream_of "edges", Stream_kind.Json_value);
                     (stream_of "retirement", Stream_kind.Json_value);
                   ]
                 ~sources:[ stream_of "declared-items"; stream_of "edges" ]
                 ~nodes:[ Retirement_node.descriptor ])
          in
          let st2 =
            unwrap_ok "active-streams arriving after declared-items"
              (M.on_record st1 ~stream:Stream_name.active_streams
                 (Record.active_streams gd) ~emit:(fun _ _ -> ()))
          in
          assert_invalid_input "a json-value record on active-streams"
            (M.on_record st ~stream:Stream_name.active_streams
               (Record.json (jobj []))
               ~emit:(fun _ _ -> ()));
          assert_invalid_input "an active-streams record on declared-items"
            (M.on_record st ~stream:(stream_of "declared-items")
               (Record.active_streams gd) ~emit:(fun _ _ -> ()));
          assert_invalid_input "an active-streams record on edges"
            (M.on_record st ~stream:(stream_of "edges")
               (Record.active_streams gd) ~emit:(fun _ _ -> ()));
          let late_emitted = ref [] in
          unwrap_ok "finish with late active-streams"
            (M.finish st2 ~emit:(fun _ r -> late_emitted := r :: !late_emitted));
          check_int "late active-streams emits 1 record" 1
            (List.length !late_emitted)
      | _ -> Alcotest.fail "expected Transform node");

      check_strings "empty trees list emits 0 retirement records" []
        (retirement_records_to_strings
           (unwrap_ok "empty trees run"
              (run_retirement_node ~trees:[] ~with_approval_states:false ~decls
                 ~edges ~states:[])));
      check_bool
        "unrelated slot missing approval-states does not fail requested head \
         slot"
        true
        (Result.is_ok
           (run_retirement_node ~trees:[ head ] ~with_approval_states:true
              ~decls:
                (List.map Sr.Declared_item.to_json (head_items @ other_items))
              ~edges:(List.map Sr.Edge.to_json head_edges)
              ~states:
                (List.map
                   (fun (it : Sr.Declared_item.t) ->
                     Approval_state.Record.to_json
                       (make_state_record ~tree:"head" it.object_ ~own:Approved
                          ~state:Approved))
                   head_items)));

      let obj_env =
        Object_envelope.to_json (Object_envelope.make ~tree:head it_a.object_)
      in
      let g_bad_state_kind =
        unwrap_ok "bad state stream kind graph"
          (Graph.make
             ~streams:
               [
                 (stream_of "declared-items", Stream_kind.Json_value);
                 (stream_of "edges", Stream_kind.Json_value);
                 (stream_of "approval-states", Stream_kind.Canonical_object);
                 (stream_of "retirement", Stream_kind.Json_value);
               ]
             ~sources:
               [
                 stream_of "declared-items";
                 stream_of "edges";
                 stream_of "approval-states";
               ]
             [ Retirement_node.node ~trees:[ head ] ])
      in
      assert_invalid_input "non-json record on approval-states"
        (Posix_run.run g_bad_state_kind
           ~sources:
             [
               (stream_of "declared-items", []);
               (stream_of "edges", []);
               (stream_of "approval-states", [ obj_env ]);
             ]
           ~slots:[] ~store:None))

(* @verifies ontology#compute-states-from-artifacts@r1
   @cites ontology#{
       deprecated-item@r1, effective-supersedes-edge@r1, retired-item@r1,
   }
   Retirement_node.node produces identical retirement records regardless of the
   arrival order of declared-items, edges, and approval-states records, both
   when approval-states is inactive and when approval-states is active. *)
let retirement_node_permutation_property =
  let head = Lazy.force head_slot in
  let base = Lazy.force base_slot in
  let tree =
    analyze_md
      [
        ("a.md", "# A\n@decision a@v1\nA.\n");
        ("b.md", "# B\n@decision b@v1\n@supersedes a@v1\nB.\n");
        ("c.md", "# C\n@decision c@v1\n@supersedes b@v1\nC.\n");
        ( "d.md",
          "# D\n\
           @design d@v1\n\n\
           ## S\n\
           @spec s@v1\n\
           @deprecated\n\n\
           ### R\n\
           @req r@v1\n\
           R.\n" );
      ]
  in
  let head_items = Sr.Declared_item.of_tree ~tree:head tree in
  let base_items = Sr.Declared_item.of_tree ~tree:base tree in
  let head_edges = Sr.Edge.of_tree ~tree:head tree in
  let base_edges = Sr.Edge.of_tree ~tree:base tree in
  let decls = List.map Sr.Declared_item.to_json (head_items @ base_items) in
  let edges = List.map Sr.Edge.to_json (head_edges @ base_edges) in
  let mk_states slot_str items =
    List.map
      (fun (it : Sr.Declared_item.t) ->
        let st =
          if String.equal (Text.encode it.name) "b" then Approval_state.Declined
          else Approved
        in
        Approval_state.Record.to_json
          (make_state_record ~tree:slot_str it.object_ ~own:st ~state:st))
      items
  in
  let states = mk_states "head" head_items @ mk_states "base" base_items in
  let ref_inactive =
    retirement_records_to_strings
      (unwrap_ok "ref inactive"
         (run_retirement_node ~trees:[ head; base ] ~with_approval_states:false
            ~decls ~edges ~states:[]))
  in
  let ref_active =
    retirement_records_to_strings
      (unwrap_ok "ref active"
         (run_retirement_node ~trees:[ head; base ] ~with_approval_states:true
            ~decls ~edges ~states))
  in
  property ~count:80
    ~name:"Retirement_node output is independent of input record order"
    ~print:(fun _ -> "permuted retirement node inputs")
    (Gen.triple (shuffle_gen decls) (shuffle_gen edges) (shuffle_gen states))
    (fun (d, e, st) ->
      let ok_inactive =
        match
          run_retirement_node ~trees:[ head; base ] ~with_approval_states:false
            ~decls:d ~edges:e ~states:[]
        with
        | Ok recs -> retirement_records_to_strings recs = ref_inactive
        | Error _ -> false
      in
      let ok_active =
        match
          run_retirement_node ~trees:[ head; base ] ~with_approval_states:true
            ~decls:d ~edges:e ~states:st
        with
        | Ok recs -> retirement_records_to_strings recs = ref_active
        | Error _ -> false
      in
      ok_inactive && ok_active)

(* @verifies ontology#compute-states-from-artifacts@r1
   @cites ontology#{
       deprecated-item@r1, effective-supersedes-edge@r1, retired-item@r1,
   }
   Retirement_node.compute produces the exact same canonically sorted retirement
   records for every permutation of its items, edges, and approval-states
   inputs. *)
let retirement_compute_permutation_property =
  let head = Lazy.force head_slot in
  let tree =
    analyze_md
      [
        ("a.md", "# A\n@decision a@v1\nA.\n");
        ("b.md", "# B\n@decision b@v1\n@supersedes a@v1\nB.\n");
        ("c.md", "# C\n@decision c@v1\n@supersedes b@v1\nC.\n");
        ( "d.md",
          "# D\n@design d@v1\n\n## S\n@spec s@v1\n\n### R\n@req r@v1\nR.\n" );
      ]
  in
  let items = Sr.Declared_item.of_tree ~tree:head tree in
  let edges = Sr.Edge.of_tree ~tree:head tree in
  let states =
    List.map
      (fun (it : Sr.Declared_item.t) ->
        let st =
          if String.equal (Text.encode it.name) "b" then Approval_state.Neither
          else Approved
        in
        make_state_record ~tree:"ignored" it.object_ ~own:st ~state:st)
      items
  in
  let ref_none =
    retirement_records_to_strings
      (unwrap_ok "ref compute none"
         (Retirement_node.compute ~tree:head items edges ~states:None))
  in
  let ref_some =
    retirement_records_to_strings
      (unwrap_ok "ref compute some"
         (Retirement_node.compute ~tree:head items edges ~states:(Some states)))
  in
  property ~count:100
    ~name:
      "Retirement_node.compute is permutation-invariant and canonically sorted"
    ~print:(fun _ -> "permuted Retirement_node.compute inputs")
    (Gen.triple (shuffle_gen items) (shuffle_gen edges) (shuffle_gen states))
    (fun (it, ed, st) ->
      let ok_none =
        match Retirement_node.compute ~tree:head it ed ~states:None with
        | Ok recs ->
            retirement_records_to_strings recs = ref_none
            && is_strictly_sorted J.compare_canonical
                 (List.map Retirement.Record.to_json recs)
        | Error _ -> false
      in
      let ok_some =
        match Retirement_node.compute ~tree:head it ed ~states:(Some st) with
        | Ok recs ->
            retirement_records_to_strings recs = ref_some
            && is_strictly_sorted J.compare_canonical
                 (List.map Retirement.Record.to_json recs)
        | Error _ -> false
      in
      ok_none && ok_some)

let revision_finding_gen =
  let class_gen =
    Gen.oneof_list
      [ Revision_findings.Needs_revision; Revision_findings.Suspect ]
  in
  let subj_gen =
    Gen.map subject_of
      (Gen.oneof_list
         [
           "a";
           "b";
           "d#a";
           "d#z";
           "req:00000000000000000000000000000000 cites \
            pin:11111111111111111111111111111111";
         ])
  in
  let loc_gen =
    Gen.option
      (Gen.map3
         (fun p from len : Revision_findings.location ->
           {
             path = path_of p;
             span = { Text.from; to_ = from + len };
             at = { Lines.line = 1; column = from + 1 };
             after = { Lines.line = 1; column = from + len + 1 };
           })
         (Gen.oneof_list [ "a.md"; "b.md"; "docs/x.md" ])
         (Gen.int_range 0 20) (Gen.int_range 0 10))
  in
  Gen.map3
    (fun class_ subject location : Revision_findings.t ->
      { class_; subject; location })
    class_gen subj_gen loc_gen

(* @verifies revisions#give-needs-revision-findings@r1
   @verifies revisions#give-suspect-findings@r1
   Revision_findings.compare defines a reflexive, antisymmetric, transitive
   ordering over findings and always places Needs_revision before Suspect. *)
let revision_findings_compare_property =
  property ~count:200
    ~name:
      "Revision_findings.compare is a valid ordering with Needs_revision first"
    ~print:(fun (a, b, c) ->
      Printf.sprintf "(%s, %s, %s)" (finding_to_summary a)
        (finding_to_summary b) (finding_to_summary c))
    (Gen.triple revision_finding_gen revision_finding_gen revision_finding_gen)
    (fun (a, b, c) ->
      let sgn x = if x < 0 then -1 else if x > 0 then 1 else 0 in
      let refl = Revision_findings.compare a a = 0 in
      let anti =
        sgn (Revision_findings.compare a b)
        = -sgn (Revision_findings.compare b a)
      in
      let trans =
        not
          (Revision_findings.compare a b <= 0
          && Revision_findings.compare b c <= 0
          && Revision_findings.compare a c > 0)
      in
      let class_order =
        match (a.class_, b.class_) with
        | Needs_revision, Suspect -> Revision_findings.compare a b < 0
        | Suspect, Needs_revision -> Revision_findings.compare a b > 0
        | _ -> true
      in
      refl && anti && trans && class_order)

let tests =
  S.covers "revisions" revisions_set vector_groups
  :: S.tests "revisions" vector_groups
  @ [
      conformance_vectors_through_dataflow;
      needs_revision_name_sets_unit;
      class_slug_compare_and_parts;
      revision_findings_compare_property;
      needs_revision_unit;
      suspect_unit;
      needs_revision_order_and_reflexive_property;
      suspect_order_property;
      revisions_node_unit;
      revisions_node_permutation_property;
      retirement_compute_unit;
      retirement_compute_permutation_property;
      retirement_node_unit;
      retirement_node_permutation_property;
    ]
