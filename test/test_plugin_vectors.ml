(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings
open Sinter_dataflow
open Sinter_plugin_vectors
module S = Set_vectors
module J = Sinter_json
module Path = Sinter_paths.Path
module Path_set = Sinter_paths.Path_set
module Kw = Sinter_identifiers.Kind_word
module Fr = Sinter_documents_extract.File_readers
module Fe = Sinter_documents_extract.File_extraction
module Cp = Sinter_documents_extract.Code_parse
module ML = Sinter_markdown_limits.Markdown_limits
module Tree = Sinter_documents.Tree
module Sr = Sinter_documents.Stream_records
module Store_fs = Sinter_file_read.Store_fs
module Posix_run = Run.Make (Store_fs.Posix)
module Retirement_node = Sinter_revisions.Retirement_node
module Junit_node = Sinter_plugin_junit.Junit_node
module Runner_profiles = Sinter_plugin_junit.Runner_profiles
module Test_vector_set = Sinter_test_vectors.Test_vector_set
module Gen = QCheck2.Gen

let case name f = Alcotest.test_case name `Quick f

let property ?(count = 200) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let unwrap_some msg = function
  | Some x -> x
  | None -> Alcotest.failf "expected Some: %s" msg

let unwrap_ok msg = function
  | Ok x -> x
  | Error _ -> Alcotest.failf "expected Ok: %s" msg

let text_of s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> Alcotest.failf "invalid UTF-8 text: %S" s

let path_of s = unwrap_ok ("path " ^ s) (Path.of_text (text_of s))
let slot_of s = unwrap_some ("slot " ^ s) (Slot_name.of_text (text_of s))
let subject_of s = unwrap_ok ("subject " ^ s) (Subject.of_text (text_of s))
let stream_of s = unwrap_some ("stream " ^ s) (Stream_name.of_string s)
let node_name_of s = unwrap_some ("node " ^ s) (Node_name.of_string s)
let kind_of s = unwrap_some ("kind " ^ s) (Kw.of_string s)
let check_string = Alcotest.(check string)
let check_int = Alcotest.(check int)
let check_bool = Alcotest.(check bool)
let check_strings = Alcotest.(check (list string))
let jstr s = J.string (text_of s)
let jint n = unwrap_some "json int" (J.integer n)
let jbool = J.boolean
let jarr = J.array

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

let add_member key value = function
  | J.Object members ->
      unwrap_some "add_member" (J.object_ ((text_of key, value) :: members))
  | _ -> Alcotest.fail "add_member expects a JSON object"

let head_slot = lazy (slot_of "head")
let base_slot = lazy (slot_of "base")
let other_slot = lazy (slot_of "other")

let path_set_of patterns =
  let ps =
    unwrap_ok "path_set of_texts"
      (Path_set.of_texts (List.map text_of patterns))
  in
  unwrap_ok "path_set validate" (Path_set.validate ps)

let vector_files_of pairs =
  unwrap_ok "vector_files make"
    (Vector_files.make (List.map (fun (k, p) -> (text_of k, text_of p)) pairs))

let assert_invalid_arg msg f =
  match f () with
  | exception Invalid_argument m when not (String.equal m "index out of bounds")
    ->
      ()
  | exception Invalid_argument _ ->
      Alcotest.failf
        "expected a checked Invalid_argument, not an array bound: %s" msg
  | _ -> Alcotest.failf "expected Invalid_argument: %s" msg

let finding_class_str f =
  Text.encode (Class_slug.to_text (Finding_parts.class_slug f))

let finding_subject_str f =
  Text.encode (Subject.to_text (Finding_parts.subject f))

let finding_summary f =
  let cls = finding_class_str f in
  let subj = finding_subject_str f in
  let loc =
    match Finding_parts.location f with
    | None -> "none"
    | Some (Location.Whole_file p) -> "file:" ^ Text.encode (Path.to_text p)
    | Some (Location.Span { path; slice; start; after }) ->
        let slice_s =
          match slice with
          | None -> ""
          | Some { from; to_ } -> Printf.sprintf "[%d..%d]" from to_
        in
        Printf.sprintf "span:%s@L%dC%d-L%dC%d%s"
          (Text.encode (Path.to_text path))
          start.line start.column after.line after.column slice_s
  in
  Printf.sprintf "%s|%s|%s" cls subj loc

let check_finding_invariants ~tree f =
  Alcotest.(check (option string))
    "finding tree matches slot"
    (Some (Text.encode (Slot_name.to_text tree)))
    (Option.map
       (fun s -> Text.encode (Slot_name.to_text s))
       (Finding_parts.tree f));
  check_bool "finding has no mark" true (Option.is_none (Finding_parts.mark f));
  check_int "finding has no related messages" 0
    (List.length (Finding_parts.related f));
  check_bool "finding is not ackable" false (Finding_parts.ackable f);
  check_bool "finding message is non-empty" true
    (Text.length (Message.to_text (Finding_parts.message f)) > 0)

let vector_line ?(group = "g") ?(input = "x") ?(result = "valid") form =
  let obj =
    jobj
      [
        ("form", jstr form);
        ("group", jstr group);
        ("input", jstr input);
        ("result", jstr result);
      ]
  in
  J.canonical_byte_sequence obj ^ "\n"

let flat_slug_owner kind ~design name =
  match kind with
  | Kw.Design -> true
  | Kw.Spec ->
      Option.is_none design && Sinter_identifiers.Slug_form.is_slug name
  | Kw.Atom | Kw.Decision | Kw.Req | Kw.Schema | Kw.Term -> false

let make_item ?design ?specification ?slug_owner ?label ?(in_force = true) kind
    name : Item.t =
  {
    Item.kind;
    name = text_of name;
    design = Option.map text_of design;
    specification = Option.map text_of specification;
    slug_owner =
      Option.value slug_owner ~default:(flat_slug_owner kind ~design name);
    label = Option.map text_of label;
    in_force;
  }

let binding_of namespaces =
  unwrap_ok "external-namespaces binding"
    (Sinter_identifiers.Binding.make namespaces)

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

let items_of_tree analysis =
  let tree_items = Array.of_list (Tree.items analysis) in
  Array.map
    (fun (it : Tree.declared_item) ->
      {
        Item.kind = it.kind;
        name = it.name;
        design = Option.map (fun i -> tree_items.(i - 1).name) it.design;
        specification =
          Option.map (fun i -> tree_items.(i - 1).name) it.specification;
        slug_owner = it.slug_owner;
        label = it.label;
        in_force = true;
      })
    tree_items

let decode_tree_files json =
  List.map
    (fun (k, v) ->
      let p = unwrap_ok "valid path" (Path.of_text k) in
      let bytes =
        match v with
        | J.String t -> Text.encode t
        | _ ->
            unwrap_some "hex content"
              (J.Hex_bytes.decode (S.to_text (S.member "hex" v)))
      in
      (p, bytes))
    (S.members json)

let decode_vector_files_opt input =
  match S.member_opt "vector-files" input with
  | None -> Vector_files.empty
  | Some arr ->
      let pairs =
        List.map
          (fun pair ->
            match S.elements pair with
            | [ k; p ] -> (S.to_text k, S.to_text p)
            | _ -> Alcotest.fail "vector-files pair must have two strings")
          (S.elements arr)
      in
      unwrap_ok "vector-files binding" (Vector_files.make pairs)

let decode_md_tree_input input =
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
  let readers = unwrap_ok "file-readers" (Fr.make reader_sets) in
  let binding = binding_of namespaces in
  let files = decode_tree_files (S.member "files" input) in
  let analysis = extract_tree ~binding ~readers files in
  let vf = decode_vector_files_opt input in
  (files, analysis, vf)

let decode_bool msg = function
  | J.Boolean b -> b
  | _ -> Alcotest.failf "expected boolean: %s" msg

let decode_items_array json =
  Array.of_list
    (List.map
       (fun obj ->
         let kind = kind_of (Text.encode (S.to_text (S.member "kind" obj))) in
         let name = S.to_text (S.member "name" obj) in
         let design = Option.map S.to_text (S.member_opt "design" obj) in
         let specification = Option.map S.to_text (S.member_opt "spec" obj) in
         let in_force = decode_bool "in-force" (S.member "in-force" obj) in
         let slug_owner = flat_slug_owner kind ~design (Text.encode name) in
         {
           Item.kind;
           name;
           design;
           specification;
           slug_owner;
           label = None;
           in_force;
         })
       (S.elements json))

let lookup_file_bytes files path =
  List.find_map
    (fun (p, bytes) -> if Path.equal p path then Some bytes else None)
    files

let read_owner_files files owners =
  List.map
    (fun (idx, path) ->
      let bytes = lookup_file_bytes files path in
      (idx, Vector_file.read path bytes))
    owners

let span_location_to_json ~files (loc : Location.t) =
  match loc with
  | Location.Whole_file _ -> Alcotest.fail "expected Span location"
  | Location.Span { path; slice; start; after } ->
      let { Text.from; to_ } = unwrap_some "span slice" slice in
      (match lookup_file_bytes files path with
      | Some bytes -> (
          match Text.decode bytes with
          | Ok t -> (
              let lines = Lines.of_text t in
              match Lines.span lines { Text.from; to_ } with
              | Ok (exp_start, exp_after) ->
                  check_int "span start line" exp_start.line start.line;
                  check_int "span start col" exp_start.column start.column;
                  check_int "span after line" exp_after.line after.line;
                  check_int "span after col" exp_after.column after.column
              | Error _ -> Alcotest.fail "location slice is not a valid span")
          | Error _ -> Alcotest.fail "span location file is not valid UTF-8")
      | None -> Alcotest.fail "span location file missing from input");
      S.object_
        [
          ("path", S.text (Path.to_text path));
          ("span", S.object_ [ ("from", S.integer from); ("to", S.integer to_) ]);
        ]

let vectors_set = S.read "vectors"

let give_files (vector : Test_vector_set.vector) =
  let head = Lazy.force head_slot in
  let files, analysis, vf = decode_md_tree_input vector.input in
  let items = items_of_tree analysis in
  let paths = List.map fst files in
  let owners = Bindings.owners items vf ~paths in
  let owner_files = read_owner_files files owners in
  let bound =
    List.map
      (fun (idx, (vfile : Vector_file.t)) ->
        let base =
          [
            ("owner", S.text items.(idx).name);
            ("path", S.text (Path.to_text vfile.path));
          ]
        in
        let content =
          match vfile.content with
          | Vector_file.Vector_set { lines; _ } ->
              [ ("lines", S.integer lines); ("valid-set", J.boolean true) ]
          | Vector_file.Not_a_vector_set -> [ ("valid-set", J.boolean false) ]
        in
        S.object_ (base @ content))
      owner_files
  in
  let findings =
    Bindings.findings ~tree:head items vf ~paths
      ~files:(List.map snd owner_files)
  in
  let findings_json =
    List.map
      (fun f ->
        check_finding_invariants ~tree:head f;
        let path_field =
          match Finding_parts.location f with
          | None -> []
          | Some (Location.Whole_file p) ->
              [ ("path", S.text (Path.to_text p)) ]
          | Some (Location.Span _) ->
              Alcotest.fail "file finding must not carry a span"
        in
        S.object_
          ([
             ("class", S.text (Class_slug.to_text (Finding_parts.class_slug f)));
             ("subject", S.text (Subject.to_text (Finding_parts.subject f)));
           ]
          @ path_field))
      findings
  in
  {
    S.result = None;
    values =
      S.object_
        [ ("bound", J.array bound); ("findings", J.array findings_json) ];
  }

let give_form_pins (vector : Test_vector_set.vector) =
  let head = Lazy.force head_slot in
  let files, analysis, vf = decode_md_tree_input vector.input in
  let items = items_of_tree analysis in
  let paths = List.map fst files in
  let owners = Bindings.owners items vf ~paths in
  let owner_files = read_owner_files files owners in
  let pins = Form_pins.resolve items owner_files in
  let findings = Form_pins.findings ~tree:head items pins in
  let findings_json =
    List.map
      (fun f ->
        check_finding_invariants ~tree:head f;
        let loc =
          span_location_to_json ~files
            (unwrap_some "form-pin finding location" (Finding_parts.location f))
        in
        S.object_
          [
            ("class", S.text (Class_slug.to_text (Finding_parts.class_slug f)));
            ("location", loc);
            ("subject", S.text (Subject.to_text (Finding_parts.subject f)));
          ])
      findings
  in
  {
    S.result = None;
    values = S.object_ [ ("findings", J.array findings_json) ];
  }

let give_retired_forms (vector : Test_vector_set.vector) =
  let head = Lazy.force head_slot in
  let files = decode_tree_files (S.member "files" vector.input) in
  let items = decode_items_array (S.member "items" vector.input) in
  let vf = decode_vector_files_opt vector.input in
  let historical_paths =
    Option.map
      (fun arr ->
        let ps =
          unwrap_ok "historical-paths of_texts"
            (Path_set.of_texts (List.map S.to_text (S.elements arr)))
        in
        unwrap_ok "historical-paths validate" (Path_set.validate ps))
      (S.member_opt "historical-paths" vector.input)
  in
  let paths = List.map fst files in
  let owners = Bindings.owners items vf ~paths in
  let owner_files = read_owner_files files owners in
  let pins = Form_pins.resolve items owner_files in
  let findings =
    Form_pins.retired_findings ~tree:head items
      ~historical:(Form_pins.historical historical_paths)
      pins
  in
  let findings_json =
    List.map
      (fun f ->
        check_finding_invariants ~tree:head f;
        check_string "retired-form class" "retired-form" (finding_class_str f);
        let loc =
          span_location_to_json ~files
            (unwrap_some "retired-form finding location"
               (Finding_parts.location f))
        in
        S.object_
          [
            ("ackable", J.boolean (Finding_parts.ackable f));
            ("location", loc);
            ("subject", S.text (Subject.to_text (Finding_parts.subject f)));
          ])
      findings
  in
  {
    S.result = None;
    values = S.object_ [ ("findings", J.array findings_json) ];
  }

let give_coverage (vector : Test_vector_set.vector) =
  let head = Lazy.force head_slot in
  let has_evidence =
    decode_bool "evidence" (S.member "evidence" vector.input)
  in
  let files = decode_tree_files (S.member "files" vector.input) in
  let items = decode_items_array (S.member "items" vector.input) in
  let vf = decode_vector_files_opt vector.input in
  let outcomes =
    Array.of_list
      (List.map
         (fun obj ->
           match S.member_opt "outcome" obj with
           | None -> None
           | Some v -> (
               match Text.encode (S.to_text v) with
               | "passed" -> Some Coverage.Passed
               | "failed" -> Some Coverage.Failed
               | "not run" -> Some Coverage.Not_run
               | other -> Alcotest.failf "unknown test outcome: %s" other))
         (S.elements (S.member "tests" vector.input)))
  in
  let verifies =
    List.map
      (fun obj ->
        {
          Coverage.source = S.to_int (S.member "source" obj);
          cited = S.to_int (S.member "cited" obj);
          fits = decode_bool "fits" (S.member "fits" obj);
        })
      (S.elements (S.member "verifies" vector.input))
  in
  let paths = List.map fst files in
  let owners = Bindings.owners items vf ~paths in
  let owner_files = read_owner_files files owners in
  let pins = Form_pins.resolve items owner_files in
  let findings =
    Coverage.findings ~tree:head ~has_evidence items pins ~outcomes verifies
  in
  let findings_json =
    List.map
      (fun f ->
        check_finding_invariants ~tree:head f;
        check_string "unverified-vector class" "unverified-vector"
          (finding_class_str f);
        let path_field =
          match Finding_parts.location f with
          | None -> []
          | Some (Location.Whole_file p) ->
              [ ("path", S.text (Path.to_text p)) ]
          | Some (Location.Span _) ->
              Alcotest.fail "unverified-vector finding must not carry a span"
        in
        S.object_
          (("subject", S.text (Subject.to_text (Finding_parts.subject f)))
          :: path_field))
      findings
  in
  {
    S.result = None;
    values = S.object_ [ ("findings", J.array findings_json) ];
  }

(* @verifies vectors#{vector-files-vector@r1, vector-files@r1, give-vector-files@r1, give-vector-file-findings@r1}
   Each vector in the group files supplies a tree of files, file readers,
   external namespaces, and an optional vector-files binding. The test extracts
   the declared items with Sinter_documents, computes the bound owners and
   vector-file findings with Bindings.owners, Vector_file.read, and
   Bindings.findings, and compares the resulting bound entries and findings
   against values.bound and values.findings. *)
let files_group =
  S.group vectors_set ~name:"files" ~form:"#vector-files-vector@r1" give_files

(* @verifies vectors#{form-pins-vector@r1, give-form-pin-findings@r1}
   Each vector in the group form-pins supplies a tree of Markdown files and
   vector files with an optional vector-files binding. The test extracts the
   declared items with Sinter_documents, resolves each valid vector file's form
   pins with Form_pins.resolve, computes dangling-form, invalid-form, and
   suspect-form findings with Form_pins.findings, and compares each class,
   subject, and exact code-point span against values.findings. *)
let form_pins_group =
  S.group vectors_set ~name:"form-pins" ~form:"#form-pins-vector@r1"
    give_form_pins

(* @verifies vectors#{retired-forms-vector@r1, give-retired-form-findings@r1}
   Each vector in the group retired-forms supplies vector files, declared items
   with retirement states, an optional vector-files binding, and optional
   historical-paths. The test resolves each form pin with Form_pins.resolve,
   computes retired-form findings with Form_pins.retired_findings and
   Form_pins.historical, and verifies every subject, location span, and
   non-ackable flag against values.findings. *)
let retired_forms_group =
  S.group vectors_set ~name:"retired-forms" ~form:"#retired-forms-vector@r1"
    give_retired_forms

(* @verifies vectors#{coverage-vector@r1, give-unverified-vector-findings@r1}
   Each vector in the group coverage supplies tree evidence presence, vector
   files, declared items, tests with optional outcomes, verifies edges, and an
   optional vector-files binding. The test computes unverified-vector findings
   with Coverage.findings and compares every subject and optional file path
   against values.findings. *)
let coverage_group =
  S.group vectors_set ~name:"coverage" ~form:"#coverage-vector@r1" give_coverage

let vector_groups =
  [ files_group; form_pins_group; retired_forms_group; coverage_group ]

(* @verifies vectors#vector-files@r1
   Vector_files.make accepts valid slug and full-name targets paired with valid
   non-store paths, sorts pairs in code point order of target names, reports
   binds_path accurately, and rejects invalid target names, invalid paths,
   .sinter paths, duplicate targets, and duplicate paths in the specified error
   precedence order. *)
let test_vector_files_unit =
  case "Vector_files validates, sorts, checks precedence, and binds paths"
    (fun () ->
      check_int "empty has no pairs" 0
        (List.length (Vector_files.pairs Vector_files.empty));
      check_bool "empty binds no path" false
        (Vector_files.binds_path Vector_files.empty (path_of "a.jsonl"));
      let empty_made = vector_files_of [] in
      check_int "make [] has no pairs" 0
        (List.length (Vector_files.pairs empty_made));
      let vf =
        vector_files_of
          [
            ("z#s", "docs/.sinter/z.test-vectors.jsonl");
            ("a/b", ".sinter-extra/a.test-vectors.jsonl");
            ("d/e#s1", "a/.sinter");
            ("A_0.1-b", "docs/A.test-vectors.jsonl");
          ]
      in
      check_strings "pairs sorted in code point order of target names"
        [
          "A_0.1-b=docs/A.test-vectors.jsonl";
          "a/b=.sinter-extra/a.test-vectors.jsonl";
          "d/e#s1=a/.sinter";
          "z#s=docs/.sinter/z.test-vectors.jsonl";
        ]
        (List.map
           (fun (k, p) -> Text.encode k ^ "=" ^ Text.encode (Path.to_text p))
           (Vector_files.pairs vf));
      check_bool "binds exact path" true
        (Vector_files.binds_path vf
           (path_of ".sinter-extra/a.test-vectors.jsonl"));
      check_bool "binds path with inner .sinter segment" true
        (Vector_files.binds_path vf (path_of "a/.sinter"));
      check_bool "case mismatch is not bound" false
        (Vector_files.binds_path vf (path_of "docs/a.test-vectors.jsonl"));
      check_bool "unbound path is false" false
        (Vector_files.binds_path vf (path_of "other.test-vectors.jsonl"));
      let check_err label pairs expected =
        let raw = List.map (fun (k, p) -> (text_of k, text_of p)) pairs in
        match Vector_files.make raw with
        | Ok _ -> Alcotest.failf "expected Error for %s" label
        | Error err ->
            let ok =
              match (err, expected) with
              | Vector_files.Not_a_target_name t, `Bad_target s ->
                  String.equal (Text.encode t) s
              | Vector_files.Not_a_path t, `Bad_path s ->
                  String.equal (Text.encode t) s
              | Vector_files.Store_path p, `Store s ->
                  String.equal (Text.encode (Path.to_text p)) s
              | Vector_files.Repeated_target_name t, `Dup_target s ->
                  String.equal (Text.encode t) s
              | Vector_files.Repeated_path p, `Dup_path s ->
                  String.equal (Text.encode (Path.to_text p)) s
              | _ -> false
            in
            check_bool label true ok
      in
      List.iter
        (fun bad ->
          check_err ("bad target " ^ bad) [ (bad, "a.jsonl") ] (`Bad_target bad))
        [
          "";
          "#q";
          "d#";
          "d#a#b";
          "d@v1";
          "#q@v1";
          "d//s";
          "/d";
          "d/";
          "d#a/b";
          "-d";
          "d-";
          "d--e";
          "d s";
          "d\ns";
          "d#a--b";
          "d#-a";
        ];
      List.iter
        (fun bad ->
          check_err ("bad path " ^ bad) [ ("d", bad) ] (`Bad_path bad))
        [
          "";
          "/a.jsonl";
          "a.jsonl/";
          "a//b.jsonl";
          "./a.jsonl";
          "../a.jsonl";
          "a/../b.jsonl";
          " a.jsonl";
          "a.jsonl ";
          "a\nb.jsonl";
          "a\000b.jsonl";
        ];
      List.iter
        (fun store ->
          check_err ("store path " ^ store) [ ("d", store) ] (`Store store))
        [ ".sinter"; ".sinter/a.test-vectors.jsonl"; ".sinter/local/b.jsonl" ];
      check_err "bad target beats bad path"
        [ ("#bad", "/bad") ]
        (`Bad_target "#bad");
      check_err "bad target beats store path"
        [ ("#bad", ".sinter/a") ]
        (`Bad_target "#bad");
      check_err "bad target beats duplicate target and path"
        [ ("d", "a.jsonl"); ("bad target", "a.jsonl") ]
        (`Bad_target "bad target");
      check_err "bad path beats duplicate target"
        [ ("d", "a.jsonl"); ("d", "") ]
        (`Bad_path "");
      check_err "store path beats duplicate target"
        [ ("d", "a.jsonl"); ("d", ".sinter/a.jsonl") ]
        (`Store ".sinter/a.jsonl");
      check_err "duplicate target beats duplicate path"
        [ ("d", "a.jsonl"); ("d", "a.jsonl") ]
        (`Dup_target "d");
      check_err "duplicate path reported when target is fresh"
        [ ("d1", "a.jsonl"); ("d2", "a.jsonl") ]
        (`Dup_path "a.jsonl");
      check_err "first failing pair wins"
        [ ("d1", ".sinter/x"); ("bad!", "") ]
        (`Store ".sinter/x"))

let gen_slug_str =
  let seg =
    Gen.oneof_list [ "a"; "b"; "d1"; "d2"; "spec_a"; "Spec.1"; "x-y"; "z" ]
  in
  Gen.oneof [ seg; Gen.map2 (fun a b -> a ^ "#" ^ b) seg seg ]

let gen_valid_non_store_path_str =
  let seg =
    Gen.oneof_list
      [
        "docs";
        "a";
        "b";
        "archive";
        ".sinter-extra";
        "sub";
        "v.test-vectors.jsonl";
      ]
  in
  Gen.map (String.concat "/") (Gen.list_size (Gen.int_range 1 3) seg)

let shuffle_with_keys items keys =
  List.map fst
    (List.sort (fun (_, a) (_, b) -> Int.compare a b) (List.combine items keys))

let gen_permutation list =
  let n = List.length list in
  Gen.map (shuffle_with_keys list) (Gen.list_size (Gen.return n) Gen.int)

(* @verifies vectors#vector-files@r1
   Vector_files.make never raises on arbitrary text pairs, produces identical
   sorted pairs and binds_path results under any permutation of valid input
   pairs, and round-trips through Vector_files.pairs. *)
let prop_vector_files_round_trip =
  let gen =
    let gen_pair = Gen.pair gen_slug_str gen_valid_non_store_path_str in
    Gen.bind
      (Gen.list_size (Gen.int_range 0 8) gen_pair)
      (fun raw ->
        let seen_k = Hashtbl.create 8 in
        let seen_p = Hashtbl.create 8 in
        let unique =
          List.filter
            (fun (k, p) ->
              if Hashtbl.mem seen_k k || Hashtbl.mem seen_p p then false
              else (
                Hashtbl.add seen_k k ();
                Hashtbl.add seen_p p ();
                true))
            raw
        in
        Gen.pair (Gen.return unique) (gen_permutation unique))
  in
  property ~count:250 ~name:"Vector_files.make permutation and round-trip"
    ~print:(fun (a, _) ->
      String.concat ", " (List.map (fun (k, p) -> k ^ "->" ^ p) a))
    gen
    (fun (orig, perm) ->
      let b1 = vector_files_of orig in
      let b2 = vector_files_of perm in
      let p1 = Vector_files.pairs b1 in
      let p2 = Vector_files.pairs b2 in
      let same_pairs =
        List.length p1 = List.length orig
        && List.length p1 = List.length p2
        && List.for_all2
             (fun (k1, pa1) (k2, pa2) -> Text.equal k1 k2 && Path.equal pa1 pa2)
             p1 p2
      in
      let rec strictly_sorted = function
        | [] | [ _ ] -> true
        | (k1, _) :: ((k2, _) :: _ as rest) ->
            Text.compare k1 k2 < 0 && strictly_sorted rest
      in
      let binds_all =
        List.for_all (fun (_, p) -> Vector_files.binds_path b1 p) p1
      in
      let round_trip =
        match
          Vector_files.make (List.map (fun (k, p) -> (k, Path.to_text p)) p1)
        with
        | Ok b3 ->
            List.equal
              (fun (k1, pa1) (k2, pa2) ->
                Text.equal k1 k2 && Path.equal pa1 pa2)
              p1 (Vector_files.pairs b3)
        | Error _ -> false
      in
      same_pairs && strictly_sorted p1 && binds_all && round_trip)

(* @verifies vectors#vector-files@r1
   Vector_files.make is total over arbitrary UTF-8 strings and never raises an
   exception on malformed targets, paths, store paths, or duplicates. *)
let prop_vector_files_total =
  let gen_str =
    Gen.oneof
      [
        Gen.oneof_list
          [
            "";
            "#";
            ".sinter";
            ".sinter/a";
            ".sinter-extra/a";
            "d";
            "d#s";
            "d#s#t";
            "/a";
            "a/";
            "../x";
            " a";
          ];
        Gen.string_size ~gen:Gen.printable (Gen.int_range 0 12);
      ]
  in
  let gen = Gen.list_size (Gen.int_range 0 6) (Gen.pair gen_str gen_str) in
  property ~count:250 ~name:"Vector_files.make never raises on arbitrary text"
    ~print:(fun ps ->
      String.concat "; "
        (List.map (fun (k, p) -> Printf.sprintf "%S:%S" k p) ps))
    gen
    (fun ps ->
      let pairs = List.map (fun (k, p) -> (text_of k, text_of p)) ps in
      match Vector_files.make pairs with Ok _ | Error _ -> true)

(* @verifies vectors#{give-vector-files@r1, give-form-pin-findings@r1}
   Vector_file.read converts missing bytes and invalid test-vector sets to
   Not_a_vector_set, parses valid canonical sets with exact 1-based line
   numbers, part names, labels, column-10 subjects, and Unicode code-point
   form slices, and never raises. *)
let test_vector_file_unit =
  case "Vector_file.read handles None, invalid sets, and code-point slices"
    (fun () ->
      let p = path_of "docs/d.test-vectors.jsonl" in
      let check_invalid label opt =
        let vf = Vector_file.read p opt in
        check_bool (label ^ " keeps path") true (Path.equal p vf.path);
        match vf.content with
        | Vector_file.Not_a_vector_set -> ()
        | Vector_file.Vector_set _ ->
            Alcotest.failf "expected Not_a_vector_set for %s" label
      in
      check_invalid "None bytes" None;
      check_invalid "invalid UTF-8" (Some "\xff\xfe");
      check_invalid "UTF-8 BOM" (Some ("\xef\xbb\xbf" ^ vector_line "#q@v1"));
      check_invalid "missing trailing LF"
        (Some
           "{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"ok\"}");
      check_invalid "CRLF ending"
        (Some
           "{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"ok\"}\r\n");
      check_invalid "non-canonical key order"
        (Some
           "{\"group\":\"g\",\"form\":\"#q@v1\",\"input\":\"x\",\"result\":\"ok\"}\n");
      check_invalid "JSON null"
        (Some
           "{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":null,\"result\":\"ok\"}\n");
      check_invalid "blank line" (Some "\n");
      check_invalid "two schemas in one group"
        (Some (vector_line ~group:"g" "#a@v1" ^ vector_line ~group:"g" "#b@v1"));
      check_invalid "missing result and values"
        (Some "{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\"}\n");
      check_invalid "invalid form pin"
        (Some
           "{\"form\":\"q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"ok\"}\n");
      let empty = Vector_file.read p (Some "") in
      (match empty.content with
      | Vector_file.Vector_set { lines = 0; pins = [] } -> ()
      | _ -> Alcotest.fail "empty file must be Vector_set with 0 lines");
      let line1 = vector_line ~group:"g1" ~input:"é中𐀀" "#A_0.b@r1.2-rc+1" in
      let line2 =
        vector_line ~group:"g2" ~input:"ok" "#q@!$%&'()+-.:;<>?^_`|~"
      in
      let content = line1 ^ line2 in
      let vf = Vector_file.read p (Some content) in
      match vf.content with
      | Vector_file.Not_a_vector_set -> Alcotest.fail "expected Vector_set"
      | Vector_file.Vector_set { lines; pins } -> (
          check_int "two lines" 2 lines;
          check_int "two pins" 2 (List.length pins);
          let t = text_of content in
          let check_pin idx exp_line exp_part exp_label (pin : Vector_file.pin)
              =
            check_int "pin line" exp_line pin.line;
            check_string "pin part" exp_part (Text.encode pin.part);
            check_string "pin label" exp_label (Text.encode pin.label);
            check_string "pin subject"
              (Printf.sprintf "docs/d.test-vectors.jsonl@L%dC10" exp_line)
              (Text.encode (Subject.to_text pin.subject));
            let expected_form = "#" ^ exp_part ^ "@" ^ exp_label in
            match pin.location with
            | Location.Whole_file _ ->
                Alcotest.fail "pin location must be a Span"
            | Location.Span { path; slice; start; after } ->
                check_bool "pin path matches" true (Path.equal p path);
                check_int "start line" exp_line start.line;
                check_int "start col" 10 start.column;
                check_int "after line" exp_line after.line;
                check_int "after col"
                  (10 + String.length expected_form)
                  after.column;
                let sl = unwrap_some "pin slice" slice in
                let extracted =
                  unwrap_some
                    (Printf.sprintf "extract slice %d" idx)
                    (Text.sub t sl)
                in
                check_string "slice extracts exact form pin" expected_form
                  (Text.encode extracted)
          in
          match pins with
          | [ p1; p2 ] ->
              check_pin 1 1 "A_0.b" "r1.2-rc+1" p1;
              check_pin 2 2 "q" "!$%&'()+-.:;<>?^_`|~" p2
          | _ -> Alcotest.fail "expected exactly two pins"))

(* @verifies vectors#{give-vector-files@r1, give-form-pin-findings@r1}
   Vector_file.read never raises on arbitrary bytes and agrees with
   Test_vector_set.read on validity and line count, with every pin slice
   extracting its exact form pin from the UTF-8 text. *)
let prop_vector_file_total_and_slices =
  let gen_part = Gen.oneof_list [ "q"; "s1"; "A_b.c"; "item-2" ] in
  let gen_label = Gen.oneof_list [ "v1"; "r2"; "r1.0-rc+1"; "2026-01" ] in
  let gen_input = Gen.oneof_list [ "a"; ""; "é"; "中"; "𐀀"; "a\\nb\"c" ] in
  let gen_valid =
    Gen.map
      (fun rows ->
        let lines =
          List.mapi
            (fun i (part, label, inp) ->
              vector_line ~group:(Printf.sprintf "g%d" i) ~input:inp
                ("#" ^ part ^ "@" ^ label))
            rows
        in
        Some (String.concat "" lines))
      (Gen.list_size (Gen.int_range 0 5)
         (Gen.triple gen_part gen_label gen_input))
  in
  let gen_arbitrary =
    Gen.oneof
      [
        Gen.return None;
        gen_valid;
        Gen.map Option.some (Gen.string_size (Gen.int_range 0 64));
      ]
  in
  let p = path_of "v.test-vectors.jsonl" in
  property ~count:250 ~name:"Vector_file.read totality and slice accuracy"
    ~print:(function None -> "None" | Some s -> Printf.sprintf "Some %S" s)
    gen_arbitrary
    (fun opt ->
      let vf = Vector_file.read p opt in
      match (opt, vf.content) with
      | None, Vector_file.Not_a_vector_set -> true
      | None, Vector_file.Vector_set _ -> false
      | Some bytes, Vector_file.Not_a_vector_set ->
          Result.is_error (Test_vector_set.read bytes)
      | Some bytes, Vector_file.Vector_set { lines; pins } -> (
          match (Test_vector_set.read bytes, Text.decode bytes) with
          | Ok set, Ok t ->
              lines = List.length set.vectors
              && lines = List.length pins
              && List.for_all2
                   (fun (vec : Test_vector_set.vector) (pin : Vector_file.pin)
                      ->
                     let form =
                       "#" ^ Text.encode pin.part ^ "@" ^ Text.encode pin.label
                     in
                     String.equal form vec.form
                     &&
                     match pin.location with
                     | Location.Span { slice = Some sl; _ } -> (
                         match Text.sub t sl with
                         | Some sub -> String.equal (Text.encode sub) vec.form
                         | None -> false)
                     | _ -> false)
                   set.vectors pins
          | _ -> false))

(* @verifies vectors#{give-vector-files@r1, give-vector-file-findings@r1}
   Bindings.owners returns only uniquely eligible designs, top-level
   specifications, and child specifications whose owning design is unique in
   the shared name set and whose own name is unique in the design's name set.
   Bindings.findings reports each invalid-vector-file once with condition
   precedence and location rules, skips bound files and .sinter/ files from
   orphan-vector-file, and flags non-.sinter .test-vectors.jsonl files. *)
let test_bindings_unit =
  case "Bindings eligibility, error precedence, and orphan rules" (fun () ->
      let head = Lazy.force head_slot in
      let items =
        [|
          make_item Kw.Design "d";
          make_item ~design:"d" Kw.Spec "d#s";
          make_item Kw.Spec "top";
          make_item Kw.Design "dup";
          make_item Kw.Design "dup";
          make_item ~design:"dup" Kw.Spec "dup#s";
          make_item Kw.Design "col-dec";
          make_item Kw.Decision "col-dec";
          make_item ~design:"col-dec" Kw.Spec "col-dec#s";
          make_item Kw.Design "col-bare";
          make_item Kw.Req "col-bare";
          make_item ~design:"d" Kw.Spec "d#dup";
          make_item ~design:"d" Kw.Req "d#dup";
          make_item ~design:"ghost" Kw.Spec "ghost#s";
          make_item Kw.Spec "orphan#spec";
          make_item Kw.Decision "dec";
          make_item ~design:"d" Kw.Schema "d#q";
          make_item ~design:"d" Kw.Req "d#r";
          make_item ~design:"d" Kw.Atom "d#a";
          make_item ~design:"d" Kw.Term "d#t";
        |]
      in
      let vf =
        vector_files_of
          [
            ("top", "top.test-vectors.jsonl");
            ("d#s", "d.s.test-vectors.jsonl");
            ("d", "d.test-vectors.jsonl");
            ("dup", "dup.test-vectors.jsonl");
            ("dup#s", "dup.s.test-vectors.jsonl");
            ("col-dec", "col-dec.test-vectors.jsonl");
            ("col-dec#s", "col-dec.s.test-vectors.jsonl");
            ("col-bare", "col-bare.test-vectors.jsonl");
            ("d#dup", "d.dup.test-vectors.jsonl");
            ("ghost#s", "ghost.s.test-vectors.jsonl");
            ("orphan#spec", "orphan.spec.test-vectors.jsonl");
            ("dec", "dec.test-vectors.jsonl");
            ("d#q", "d.q.test-vectors.jsonl");
            ("d#r", "d.r.test-vectors.jsonl");
            ("d#a", "d.a.test-vectors.jsonl");
            ("d#t", "d.t.test-vectors.jsonl");
            ("missing-target", "missing.test-vectors.jsonl");
          ]
      in
      let paths =
        List.map path_of
          [
            "top.test-vectors.jsonl";
            "d.s.test-vectors.jsonl";
            "d.test-vectors.jsonl";
            "d.test-vectors.jsonl";
            "dup.test-vectors.jsonl";
            "dup.s.test-vectors.jsonl";
            "col-dec.test-vectors.jsonl";
            "col-dec.s.test-vectors.jsonl";
            "col-bare.test-vectors.jsonl";
            "d.dup.test-vectors.jsonl";
            "ghost.s.test-vectors.jsonl";
            "orphan.spec.test-vectors.jsonl";
            "dec.test-vectors.jsonl";
            "d.q.test-vectors.jsonl";
            "d.r.test-vectors.jsonl";
            "d.a.test-vectors.jsonl";
            "d.t.test-vectors.jsonl";
            ".sinter/ignored.test-vectors.jsonl";
            ".sinter/sub/ignored2.test-vectors.jsonl";
            ".sinter-extra/flagged.test-vectors.jsonl";
            "docs/.sinter/flagged2.test-vectors.jsonl";
            ".test-vectors.jsonl";
            ".test-vectors.jsonl";
            "docs/OTHER.TEST-VECTORS.JSONL";
            "docs/foo.test-vectors.jsonl.bak";
            "docs/notes.jsonl";
          ]
      in
      let owners = Bindings.owners items vf ~paths in
      check_strings "only the three eligible unique targets become owners"
        [
          "0:d.test-vectors.jsonl";
          "1:d.s.test-vectors.jsonl";
          "2:top.test-vectors.jsonl";
        ]
        (List.map
           (fun (i, p) ->
             Printf.sprintf "%d:%s" i (Text.encode (Path.to_text p)))
           owners);
      let files =
        [
          Vector_file.read
            (path_of "d.test-vectors.jsonl")
            (Some (vector_line "#q@v1"));
          Vector_file.read (path_of "d.s.test-vectors.jsonl") (Some "bad\n");
          Vector_file.read (path_of "top.test-vectors.jsonl") None;
          Vector_file.read (path_of "dec.test-vectors.jsonl") (Some "bad\n");
        ]
      in
      let findings = Bindings.findings ~tree:head items vf ~paths ~files in
      List.iter (check_finding_invariants ~tree:head) findings;
      check_strings "bindings findings match exact classes, subjects, locations"
        [
          "invalid-vector-file|col-bare.test-vectors.jsonl|file:col-bare.test-vectors.jsonl";
          "invalid-vector-file|col-dec.s.test-vectors.jsonl|file:col-dec.s.test-vectors.jsonl";
          "invalid-vector-file|col-dec.test-vectors.jsonl|file:col-dec.test-vectors.jsonl";
          "invalid-vector-file|d.a.test-vectors.jsonl|file:d.a.test-vectors.jsonl";
          "invalid-vector-file|d.dup.test-vectors.jsonl|file:d.dup.test-vectors.jsonl";
          "invalid-vector-file|d.q.test-vectors.jsonl|file:d.q.test-vectors.jsonl";
          "invalid-vector-file|d.r.test-vectors.jsonl|file:d.r.test-vectors.jsonl";
          "invalid-vector-file|d.s.test-vectors.jsonl|file:d.s.test-vectors.jsonl";
          "invalid-vector-file|d.t.test-vectors.jsonl|file:d.t.test-vectors.jsonl";
          "invalid-vector-file|dec.test-vectors.jsonl|file:dec.test-vectors.jsonl";
          "invalid-vector-file|dup.s.test-vectors.jsonl|file:dup.s.test-vectors.jsonl";
          "invalid-vector-file|dup.test-vectors.jsonl|file:dup.test-vectors.jsonl";
          "invalid-vector-file|ghost.s.test-vectors.jsonl|file:ghost.s.test-vectors.jsonl";
          "invalid-vector-file|missing.test-vectors.jsonl|none";
          "invalid-vector-file|orphan.spec.test-vectors.jsonl|file:orphan.spec.test-vectors.jsonl";
          "invalid-vector-file|top.test-vectors.jsonl|file:top.test-vectors.jsonl";
          "orphan-vector-file|.sinter-extra/flagged.test-vectors.jsonl|file:.sinter-extra/flagged.test-vectors.jsonl";
          "orphan-vector-file|.test-vectors.jsonl|file:.test-vectors.jsonl";
          "orphan-vector-file|docs/.sinter/flagged2.test-vectors.jsonl|file:docs/.sinter/flagged2.test-vectors.jsonl";
        ]
        (List.map finding_summary findings);
      let msg_of subj =
        let f =
          unwrap_some ("finding " ^ subj)
            (List.find_opt
               (fun f -> String.equal (finding_subject_str f) subj)
               findings)
        in
        Text.encode (Message.to_text (Finding_parts.message f))
      in
      check_bool "missing path message differs from ineligible target message"
        true
        (not
           (String.equal
              (msg_of "missing.test-vectors.jsonl")
              (msg_of "dec.test-vectors.jsonl")));
      check_bool "ineligible target message differs from invalid file message"
        true
        (not
           (String.equal
              (msg_of "dec.test-vectors.jsonl")
              (msg_of "d.s.test-vectors.jsonl")));
      let multi_items =
        [|
          make_item Kw.Design "org/d";
          make_item ~design:"org/d" Kw.Spec "org/d#s";
          make_item Kw.Design "clash-sp";
          make_item Kw.Spec "clash-sp";
          make_item Kw.Design "clash-sc";
          make_item Kw.Schema "clash-sc";
          make_item Kw.Design "clash-at";
          make_item Kw.Atom "clash-at";
          make_item Kw.Design "clash-tm";
          make_item Kw.Term "clash-tm";
          make_item Kw.Req "other#org/d";
          make_item ~specification:"top" Kw.Spec "nested";
        |]
      in
      let multi_vf =
        vector_files_of
          [
            ("org/d", "org.d.test-vectors.jsonl");
            ("org/d#s", "org.d.s.test-vectors.jsonl");
            ("clash-sp", "csp.test-vectors.jsonl");
            ("clash-sc", "csc.test-vectors.jsonl");
            ("clash-at", "cat.test-vectors.jsonl");
            ("clash-tm", "ctm.test-vectors.jsonl");
            ("nested", "nested.test-vectors.jsonl");
          ]
      in
      let multi_paths =
        List.map path_of
          [
            "org.d.test-vectors.jsonl";
            "org.d.s.test-vectors.jsonl";
            "csp.test-vectors.jsonl";
            "csc.test-vectors.jsonl";
            "cat.test-vectors.jsonl";
            "ctm.test-vectors.jsonl";
            "nested.test-vectors.jsonl";
          ]
      in
      check_strings
        "multi-segment slugs eligible; shared-set collisions ineligible"
        [ "0:org.d.test-vectors.jsonl"; "1:org.d.s.test-vectors.jsonl" ]
        (List.map
           (fun (i, p) ->
             Printf.sprintf "%d:%s" i (Text.encode (Path.to_text p)))
           (Bindings.owners multi_items multi_vf ~paths:multi_paths));
      let dup_bad_files =
        [
          Vector_file.read (path_of "org.d.test-vectors.jsonl") (Some "bad\n");
          Vector_file.read (path_of "org.d.test-vectors.jsonl") (Some "bad\n");
        ]
      in
      check_int "duplicate files produce one invalid-vector-file finding" 6
        (List.length
           (Bindings.findings ~tree:head multi_items multi_vf ~paths:multi_paths
              ~files:dup_bad_files));
      let non_design_parent_items =
        [| make_item Kw.Decision "d"; make_item ~design:"d" Kw.Spec "d#s" |]
      in
      let non_design_vf =
        vector_files_of [ ("d#s", "d.s.test-vectors.jsonl") ]
      in
      check_int "child spec whose named design is a decision is not eligible" 0
        (List.length
           (Bindings.owners non_design_parent_items non_design_vf
              ~paths:[ path_of "d.s.test-vectors.jsonl" ]));
      let missing_from_files_items = [| make_item Kw.Design "d" |] in
      let missing_from_files_vf =
        vector_files_of [ ("d", "d.test-vectors.jsonl") ]
      in
      check_int "eligible bound path absent from files list gives no finding" 0
        (List.length
           (Bindings.findings ~tree:head missing_from_files_items
              missing_from_files_vf
              ~paths:[ path_of "d.test-vectors.jsonl" ]
              ~files:[])))

(* @verifies vectors#{give-vector-files@r1, give-vector-file-findings@r1}
   Bindings.owners and Bindings.findings produce the same owner names and
   paths, and the same sorted deduplicated findings, regardless of the order of
   items, paths, and read vector files. *)
let prop_bindings_permutation =
  let head = Lazy.force head_slot in
  let base_items =
    [
      make_item Kw.Design "d1";
      make_item ~design:"d1" Kw.Spec "d1#s1";
      make_item Kw.Spec "s2";
      make_item Kw.Decision "dec";
      make_item Kw.Design "d2";
    ]
  in
  let base_paths =
    List.map path_of
      [
        "d1.test-vectors.jsonl";
        "d1.s1.test-vectors.jsonl";
        "s2.test-vectors.jsonl";
        "dec.test-vectors.jsonl";
        "orphan1.test-vectors.jsonl";
        "orphan2.test-vectors.jsonl";
        ".sinter/hidden.test-vectors.jsonl";
      ]
  in
  let base_files =
    [
      Vector_file.read
        (path_of "d1.test-vectors.jsonl")
        (Some (vector_line "#q@v1"));
      Vector_file.read (path_of "d1.s1.test-vectors.jsonl") (Some "not json\n");
      Vector_file.read (path_of "s2.test-vectors.jsonl") None;
    ]
  in
  let vf =
    vector_files_of
      [
        ("d1", "d1.test-vectors.jsonl");
        ("d1#s1", "d1.s1.test-vectors.jsonl");
        ("s2", "s2.test-vectors.jsonl");
        ("dec", "dec.test-vectors.jsonl");
        ("d2", "absent.test-vectors.jsonl");
      ]
  in
  let ref_items = Array.of_list base_items in
  let ref_owners =
    List.map
      (fun (i, p) ->
        (Text.encode ref_items.(i).name, Text.encode (Path.to_text p)))
      (Bindings.owners ref_items vf ~paths:base_paths)
  in
  let ref_findings =
    Bindings.findings ~tree:head ref_items vf ~paths:base_paths
      ~files:base_files
  in
  let gen =
    Gen.triple
      (gen_permutation base_items)
      (gen_permutation base_paths)
      (gen_permutation base_files)
  in
  property ~count:150 ~name:"Bindings order independence"
    ~print:(fun _ -> "permuted bindings inputs")
    gen
    (fun (items_l, paths, files) ->
      let items = Array.of_list items_l in
      let owners =
        List.map
          (fun (i, p) ->
            (Text.encode items.(i).name, Text.encode (Path.to_text p)))
          (Bindings.owners items vf ~paths)
      in
      let findings = Bindings.findings ~tree:head items vf ~paths ~files in
      owners = ref_owners
      && List.equal Finding_parts.equal findings ref_findings)

(* @verifies vectors#{give-form-pin-findings@r1, give-retired-form-findings@r1}
   Form_pins.resolve enforces containment and unique name resolution, skips
   invalid vector files, preserves file and line order, and rejects out-of-range
   owners. Form_pins.historical respects path sets, negations, and excludes
   paths under .sinter/. Form_pins.findings and Form_pins.retired_findings
   produce sorted, deduplicated, non-ackable findings and reject out-of-range
   indices. *)
let test_form_pins_unit =
  case "Form_pins resolve, historical, findings, retired_findings, and bounds"
    (fun () ->
      let head = Lazy.force head_slot in
      let items =
        [|
          make_item ~label:"v1" Kw.Design "d";
          make_item ~design:"d" ~label:"v1" Kw.Spec "d#s1";
          make_item ~design:"d" ~label:"v1" Kw.Spec "d#s2";
          make_item ~design:"d" ~label:"v1" Kw.Schema "d#direct";
          make_item ~design:"d" ~specification:"d#s1" ~label:"v2" Kw.Schema
            "d#child";
          make_item ~design:"d" ~specification:"d#s1" Kw.Schema "d#nolabel";
          make_item ~design:"d" ~label:"v2" Kw.Req "d#req";
          make_item ~design:"d" ~label:"v1" Kw.Schema "d#dup";
          make_item ~design:"d" ~specification:"d#s1" ~label:"v1" Kw.Schema
            "d#dup";
          make_item ~label:"v1" Kw.Spec "top";
          make_item ~specification:"top" ~label:"v1" ~in_force:false Kw.Schema
            "top#ret";
          make_item ~design:"d" ~label:"v1" ~in_force:false Kw.Schema "d#ret";
          make_item ~design:"d" ~label:"v1" ~in_force:false Kw.Req "d#retreq";
        |]
      in
      let d_vf =
        Vector_file.read
          (path_of "d.test-vectors.jsonl")
          (Some
             (String.concat ""
                [
                  vector_line ~group:"g1" "#direct@v1";
                  vector_line ~group:"g2" "#child@v1";
                  vector_line ~group:"g3" "#nolabel@v9";
                  vector_line ~group:"g4" "#req@v1";
                  vector_line ~group:"g5" "#dup@v1";
                  vector_line ~group:"g6" "#ret@v1";
                  vector_line ~group:"g7" "#retreq@v1";
                  vector_line ~group:"g8" "#missing@v1";
                ]))
      in
      let s1_vf =
        Vector_file.read
          (path_of "d.s1.test-vectors.jsonl")
          (Some
             (String.concat ""
                [
                  vector_line ~group:"g1" "#child@v2";
                  vector_line ~group:"g2" "#direct@v1";
                ]))
      in
      let s2_vf =
        Vector_file.read
          (path_of "d.s2.test-vectors.jsonl")
          (Some (vector_line ~group:"g1" "#child@v2"))
      in
      let top_vf =
        Vector_file.read
          (path_of "archive/top.test-vectors.jsonl")
          (Some (vector_line ~group:"g1" "#ret@v1"))
      in
      let bad_vf = Vector_file.read (path_of "bad.test-vectors.jsonl") None in
      let empty_vf =
        Vector_file.read (path_of "empty.test-vectors.jsonl") (Some "")
      in
      let pins =
        Form_pins.resolve items
          [
            (0, d_vf);
            (0, bad_vf);
            (0, empty_vf);
            (1, s1_vf);
            (2, s2_vf);
            (9, top_vf);
          ]
      in
      check_int "total pins across valid files" 12 (List.length pins);
      Alcotest.(check (list (option int)))
        "resolved indices match containment and uniqueness"
        [
          Some 3;
          Some 4;
          Some 5;
          Some 6;
          None;
          Some 11;
          Some 12;
          None;
          Some 4;
          None;
          None;
          Some 10;
        ]
        (List.map (fun (p : Form_pins.pin) -> p.resolved) pins);
      let findings = Form_pins.findings ~tree:head items pins in
      List.iter (check_finding_invariants ~tree:head) findings;
      check_strings "form-pin findings sorted"
        [
          "dangling-form|d.s1.test-vectors.jsonl@L2C10";
          "dangling-form|d.s2.test-vectors.jsonl@L1C10";
          "dangling-form|d.test-vectors.jsonl@L5C10";
          "dangling-form|d.test-vectors.jsonl@L8C10";
          "invalid-form|d.test-vectors.jsonl@L4C10";
          "invalid-form|d.test-vectors.jsonl@L7C10";
          "suspect-form|d.test-vectors.jsonl@L2C10";
        ]
        (List.map
           (fun f -> finding_class_str f ^ "|" ^ finding_subject_str f)
           findings);
      check_int "findings on empty pins is empty" 0
        (List.length (Form_pins.findings ~tree:head [||] []));
      check_int "retired_findings on empty pins is empty" 0
        (List.length
           (Form_pins.retired_findings ~tree:head [||]
              ~historical:(fun _ -> false)
              []));
      check_bool "historical None is always false" false
        (Form_pins.historical None (path_of "archive/top.test-vectors.jsonl"));
      let hist_all = path_set_of [ "**" ] in
      check_bool "historical excludes .sinter/a" false
        (Form_pins.historical (Some hist_all)
           (path_of ".sinter/a.test-vectors.jsonl"));
      check_bool "historical excludes .sinter/sub/a" false
        (Form_pins.historical (Some hist_all)
           (path_of ".sinter/sub/a.test-vectors.jsonl"));
      check_bool "historical includes 1-segment .sinter under **" true
        (Form_pins.historical (Some hist_all) (path_of ".sinter"));
      check_bool "historical includes .sinter-extra/a" true
        (Form_pins.historical (Some hist_all)
           (path_of ".sinter-extra/a.test-vectors.jsonl"));
      check_bool "historical includes docs/.sinter/a" true
        (Form_pins.historical (Some hist_all)
           (path_of "docs/.sinter/a.test-vectors.jsonl"));
      let hist_archive =
        path_set_of [ "archive/**"; "!archive/live.test-vectors.jsonl" ]
      in
      check_bool "archive match is historical" true
        (Form_pins.historical (Some hist_archive)
           (path_of "archive/top.test-vectors.jsonl"));
      check_bool "negated archive path is not historical" false
        (Form_pins.historical (Some hist_archive)
           (path_of "archive/live.test-vectors.jsonl"));
      let ret_all =
        Form_pins.retired_findings ~tree:head items
          ~historical:(Form_pins.historical None)
          pins
      in
      List.iter (check_finding_invariants ~tree:head) ret_all;
      check_strings "retired-form findings without historical-paths"
        [
          "retired-form|archive/top.test-vectors.jsonl@L1C10";
          "retired-form|d.test-vectors.jsonl@L6C10";
        ]
        (List.map
           (fun f -> finding_class_str f ^ "|" ^ finding_subject_str f)
           ret_all);
      let ret_filtered =
        Form_pins.retired_findings ~tree:head items
          ~historical:(Form_pins.historical (Some hist_archive))
          pins
      in
      check_strings "retired-form suppresses historical archive file"
        [ "retired-form|d.test-vectors.jsonl@L6C10" ]
        (List.map
           (fun f -> finding_class_str f ^ "|" ^ finding_subject_str f)
           ret_filtered);
      assert_invalid_arg "resolve negative owner" (fun () ->
          ignore (Form_pins.resolve items [ (-1, d_vf) ]));
      assert_invalid_arg "resolve owner == length" (fun () ->
          ignore (Form_pins.resolve items [ (Array.length items, d_vf) ]));
      assert_invalid_arg "resolve owner on empty array" (fun () ->
          ignore (Form_pins.resolve [||] [ (0, d_vf) ]));
      assert_invalid_arg "resolve out-of-range owner on invalid file" (fun () ->
          ignore (Form_pins.resolve items [ (Array.length items, bad_vf) ]));
      assert_invalid_arg "resolve out-of-range owner on empty file" (fun () ->
          ignore (Form_pins.resolve items [ (-1, empty_vf) ]));
      let small_items = [| make_item Kw.Design "d" |] in
      assert_invalid_arg "findings out-of-range resolved" (fun () ->
          ignore (Form_pins.findings ~tree:head small_items pins));
      assert_invalid_arg "retired_findings out-of-range owner" (fun () ->
          ignore
            (Form_pins.retired_findings ~tree:head small_items
               ~historical:(fun _ -> false)
               pins));
      let dangling_only = Form_pins.resolve items [ (2, s2_vf) ] in
      assert_invalid_arg "retired_findings out-of-range owner on dangling pin"
        (fun () ->
          ignore
            (Form_pins.retired_findings ~tree:head small_items
               ~historical:(fun _ -> false)
               dangling_only));
      let smaller_for_resolved = Array.sub items 0 2 in
      let only_d_pins = Form_pins.resolve items [ (0, d_vf) ] in
      assert_invalid_arg "retired_findings out-of-range resolved" (fun () ->
          ignore
            (Form_pins.retired_findings ~tree:head smaller_for_resolved
               ~historical:(fun _ -> false)
               only_d_pins));
      let slug_items =
        [|
          make_item ~label:"v1" Kw.Design "org/d";
          make_item ~design:"org/d" ~label:"v1" Kw.Spec "org/d#s";
          make_item ~design:"org/d" ~specification:"org/d#s" ~label:"v1"
            Kw.Schema "org/d#q";
          make_item ~label:"v1" Kw.Spec "org/top";
          make_item ~specification:"org/top" ~label:"v1" Kw.Schema "org/top#q";
          make_item ~specification:"org/d" ~label:"v1" Kw.Schema "org/d#wrong1";
          make_item ~design:"org/top" ~label:"v1" Kw.Schema "org/top#wrong2";
        |]
      in
      let slug_vf =
        Vector_file.read
          (path_of "org.test-vectors.jsonl")
          (Some
             (vector_line ~group:"g1" "#q@v1"
             ^ vector_line ~group:"g2" "#wrong1@v1"
             ^ vector_line ~group:"g3" "#wrong2@v1"))
      in
      let slug_pins =
        Form_pins.resolve slug_items
          [ (0, slug_vf); (1, slug_vf); (3, slug_vf) ]
      in
      Alcotest.(check (list (option int)))
        "multi-segment slug containment matches only exact owner relation"
        [ Some 2; None; None; Some 2; None; None; Some 4; None; None ]
        (List.map (fun (p : Form_pins.pin) -> p.resolved) slug_pins);
      let non_owner_vf =
        Vector_file.read
          (path_of "dec.test-vectors.jsonl")
          (Some (vector_line "#q@v1"))
      in
      List.iter
        (fun kind ->
          let non_owner_items =
            [|
              make_item ~label:"v1" kind "dec";
              make_item ~design:"dec" ~label:"v1" Kw.Schema "dec#q";
            |]
          in
          Alcotest.(check (list (option int)))
            (Kw.to_string kind ^ " owner holds no item")
            [ None ]
            (List.map
               (fun (p : Form_pins.pin) -> p.resolved)
               (Form_pins.resolve non_owner_items [ (0, non_owner_vf) ])))
        [ Kw.Atom; Kw.Decision; Kw.Req; Kw.Schema; Kw.Term ];
      let truth_vf =
        Vector_file.read
          (path_of "docs/t.test-vectors.jsonl")
          (Some (vector_line "#x@v1"))
      in
      List.iter
        (fun is_schema ->
          List.iter
            (fun owner_in_force ->
              List.iter
                (fun target_in_force ->
                  List.iter
                    (fun is_hist ->
                      let target_kind =
                        if is_schema then Kw.Schema else Kw.Req
                      in
                      let arr =
                        [|
                          make_item ~in_force:owner_in_force ~label:"v1"
                            Kw.Design "d";
                          make_item ~design:"d" ~in_force:target_in_force
                            ~label:"v1" target_kind "d#x";
                        |]
                      in
                      let ps = Form_pins.resolve arr [ (0, truth_vf) ] in
                      let rf =
                        Form_pins.retired_findings ~tree:head arr
                          ~historical:(fun _ -> is_hist)
                          ps
                      in
                      let expect =
                        if
                          is_schema && owner_in_force && (not target_in_force)
                          && not is_hist
                        then 1
                        else 0
                      in
                      check_int
                        (Printf.sprintf
                           "retired truth table schema=%b owner=%b target=%b \
                            hist=%b"
                           is_schema owner_in_force target_in_force is_hist)
                        expect (List.length rf);
                      List.iter
                        (fun f ->
                          check_bool "retired-form ackable always false" false
                            (Finding_parts.ackable f))
                        rf)
                    [ false; true ])
                [ false; true ])
            [ false; true ])
        [ false; true ];
      let all_non_schema_kinds =
        [ Kw.Design; Kw.Spec; Kw.Req; Kw.Atom; Kw.Term; Kw.Decision ]
      in
      List.iter
        (fun k ->
          let arr =
            [|
              make_item ~label:"v1" Kw.Design "d";
              make_item ~design:"d" ~label:"v9" k "d#x";
            |]
          in
          let ps = Form_pins.resolve arr [ (0, truth_vf) ] in
          let fs = Form_pins.findings ~tree:head arr ps in
          check_strings
            ("non-schema kind " ^ Kw.to_string k ^ " gives only invalid-form")
            [ "invalid-form" ]
            (List.map finding_class_str fs))
        all_non_schema_kinds)

(* @verifies vectors#{give-form-pin-findings@r1, give-retired-form-findings@r1}
   Form_pins.findings and Form_pins.retired_findings produce the same sorted
   non-ackable findings regardless of the order of their input pin list. *)
let prop_form_pins_permutation =
  let head = Lazy.force head_slot in
  let items =
    [|
      make_item ~label:"v1" Kw.Design "d";
      make_item ~design:"d" ~label:"v1" Kw.Schema "d#ok";
      make_item ~design:"d" ~label:"v2" Kw.Schema "d#sus";
      make_item ~design:"d" ~label:"v1" Kw.Req "d#req";
      make_item ~design:"d" ~label:"v1" ~in_force:false Kw.Schema "d#ret";
    |]
  in
  let vf =
    Vector_file.read
      (path_of "d.test-vectors.jsonl")
      (Some
         (String.concat ""
            [
              vector_line ~group:"g1" "#ok@v1";
              vector_line ~group:"g2" "#sus@v1";
              vector_line ~group:"g3" "#req@v1";
              vector_line ~group:"g4" "#missing@v1";
              vector_line ~group:"g5" "#ret@v1";
            ]))
  in
  let pins = Form_pins.resolve items [ (0, vf) ] in
  let ref_fp = Form_pins.findings ~tree:head items pins in
  let ref_ret =
    Form_pins.retired_findings ~tree:head items
      ~historical:(Form_pins.historical None)
      pins
  in
  property ~count:150 ~name:"Form_pins findings permutation invariance"
    ~print:(fun _ -> "permuted pins")
    (gen_permutation pins)
    (fun perm ->
      let fp = Form_pins.findings ~tree:head items perm in
      let ret =
        Form_pins.retired_findings ~tree:head items
          ~historical:(Form_pins.historical None)
          perm
      in
      List.equal Finding_parts.equal fp ref_fp
      && List.equal Finding_parts.equal ret ref_ret
      && List.for_all (fun f -> not (Finding_parts.ackable f)) ret)

(* @verifies vectors#give-unverified-vector-findings@r1
   Coverage.findings returns no findings without evidence, reports each
   unverified in-force pinned schema with whole-file location for one pinning
   file and no location for two or more pinning files, honours passed, failed,
   not run, and absent test outcomes as well as fits flags, ignores retired and
   non-schema items, and rejects out-of-range test and item positions. *)
let test_coverage_unit =
  case "Coverage outcomes, multi-file location, suspect pins, and bounds"
    (fun () ->
      let head = Lazy.force head_slot in
      let items =
        [|
          make_item ~label:"v1" Kw.Design "d";
          make_item ~design:"d" ~label:"v1" Kw.Spec "d#s";
          make_item ~design:"d" ~specification:"d#s" ~label:"v2" Kw.Schema
            "d#q1";
          make_item ~design:"d" ~specification:"d#s" ~label:"v1" Kw.Schema
            "d#q2";
          make_item ~design:"d" ~label:"v1" Kw.Schema "d#q3";
          make_item ~design:"d" ~label:"v1" ~in_force:false Kw.Schema "d#ret";
          make_item ~design:"d" ~label:"v1" Kw.Req "d#r";
          make_item ~design:"d" ~label:"v1" Kw.Schema "d#unpinned";
        |]
      in
      let vf_d =
        Vector_file.read
          (path_of "docs/d.test-vectors.jsonl")
          (Some
             (String.concat ""
                [
                  vector_line ~group:"g1" "#q1@v1";
                  vector_line ~group:"g2" "#q2@v1";
                  vector_line ~group:"g3" "#q2@v1";
                  vector_line ~group:"g4" "#q3@v1";
                  vector_line ~group:"g5" "#ret@v1";
                  vector_line ~group:"g6" "#r@v1";
                ]))
      in
      let vf_s =
        Vector_file.read
          (path_of "docs/d.s.test-vectors.jsonl")
          (Some (vector_line ~group:"g1" "#q1@v2"))
      in
      let pins = Form_pins.resolve items [ (0, vf_d); (1, vf_s) ] in
      check_int "no evidence gives no findings" 0
        (List.length
           (Coverage.findings ~tree:head ~has_evidence:false items pins
              ~outcomes:[||] []));
      let zero_tests =
        Coverage.findings ~tree:head ~has_evidence:true items pins
          ~outcomes:[||] []
      in
      List.iter (check_finding_invariants ~tree:head) zero_tests;
      check_strings "evidence with zero tests reports all three pinned schemas"
        [
          "unverified-vector|d#q1|none";
          "unverified-vector|d#q2|file:docs/d.test-vectors.jsonl";
          "unverified-vector|d#q3|file:docs/d.test-vectors.jsonl";
        ]
        (List.map finding_summary zero_tests);
      let outcomes =
        [|
          Some Coverage.Passed;
          Some Coverage.Failed;
          Some Coverage.Not_run;
          None;
        |]
      in
      let edges =
        [
          { Coverage.source = 1; cited = 2; fits = true };
          { Coverage.source = 2; cited = 2; fits = true };
          { Coverage.source = 0; cited = 2; fits = false };
          { Coverage.source = 3; cited = 2; fits = false };
          { Coverage.source = 0; cited = 3; fits = true };
          { Coverage.source = 1; cited = 3; fits = true };
          { Coverage.source = 1; cited = 4; fits = true };
          { Coverage.source = 3; cited = 4; fits = true };
        ]
      in
      let got =
        Coverage.findings ~tree:head ~has_evidence:true items (pins @ pins)
          ~outcomes (edges @ edges)
      in
      check_strings
        "only d#q1 remains unverified under duplicate pins and edges"
        [ "unverified-vector|d#q1|none" ]
        (List.map finding_summary got);
      let single_dup =
        Coverage.findings ~tree:head ~has_evidence:true items
          (Form_pins.resolve items [ (0, vf_d); (0, vf_d) ])
          ~outcomes:[||] []
      in
      check_strings "duplicate pins of one file keep whole-file location"
        [
          "unverified-vector|d#q1|file:docs/d.test-vectors.jsonl";
          "unverified-vector|d#q2|file:docs/d.test-vectors.jsonl";
          "unverified-vector|d#q3|file:docs/d.test-vectors.jsonl";
        ]
        (List.map finding_summary single_dup);
      let vf_third =
        Vector_file.read
          (path_of "docs/d.extra.test-vectors.jsonl")
          (Some (vector_line ~group:"g1" "#q1@v2"))
      in
      let three_files =
        Coverage.findings ~tree:head ~has_evidence:true items
          (Form_pins.resolve items [ (0, vf_d); (1, vf_s); (0, vf_third) ])
          ~outcomes:[||] []
      in
      check_strings "three pinning files give one finding with no location"
        [
          "unverified-vector|d#q1|none";
          "unverified-vector|d#q2|file:docs/d.test-vectors.jsonl";
          "unverified-vector|d#q3|file:docs/d.test-vectors.jsonl";
        ]
        (List.map finding_summary three_files);
      assert_invalid_arg "edge source negative" (fun () ->
          ignore
            (Coverage.findings ~tree:head ~has_evidence:true items pins
               ~outcomes
               [ { Coverage.source = -1; cited = 2; fits = true } ]));
      assert_invalid_arg "edge source == length" (fun () ->
          ignore
            (Coverage.findings ~tree:head ~has_evidence:true items pins
               ~outcomes
               [
                 {
                   Coverage.source = Array.length outcomes;
                   cited = 2;
                   fits = true;
                 };
               ]));
      assert_invalid_arg "edge cited negative" (fun () ->
          ignore
            (Coverage.findings ~tree:head ~has_evidence:true items pins
               ~outcomes
               [ { Coverage.source = 0; cited = -1; fits = true } ]));
      assert_invalid_arg "edge cited == length" (fun () ->
          ignore
            (Coverage.findings ~tree:head ~has_evidence:true items pins
               ~outcomes
               [
                 {
                   Coverage.source = 0;
                   cited = Array.length items;
                   fits = true;
                 };
               ]));
      assert_invalid_arg "pin resolved out of range" (fun () ->
          ignore
            (Coverage.findings ~tree:head ~has_evidence:true
               (Array.sub items 0 2) pins ~outcomes [])))

(* @verifies vectors#give-unverified-vector-findings@r1
   Coverage.findings produces the same sorted deduplicated non-ackable findings
   regardless of the order of pins and verifies edges, and returns empty when
   has_evidence is false. *)
let prop_coverage_permutation =
  let head = Lazy.force head_slot in
  let items =
    [|
      make_item ~label:"v1" Kw.Design "d";
      make_item ~design:"d" ~label:"v1" Kw.Spec "d#s";
      make_item ~design:"d" ~specification:"d#s" ~label:"v1" Kw.Schema "d#q1";
      make_item ~design:"d" ~label:"v1" Kw.Schema "d#q2";
      make_item ~design:"d" ~label:"v1" Kw.Schema "d#q3";
    |]
  in
  let vf1 =
    Vector_file.read
      (path_of "d.test-vectors.jsonl")
      (Some
         (vector_line ~group:"g1" "#q1@v1"
         ^ vector_line ~group:"g2" "#q2@v1"
         ^ vector_line ~group:"g3" "#q3@v1"))
  in
  let vf2 =
    Vector_file.read
      (path_of "d.s.test-vectors.jsonl")
      (Some (vector_line ~group:"g1" "#q1@v1"))
  in
  let pins = Form_pins.resolve items [ (0, vf1); (1, vf2) ] in
  let outcomes =
    [|
      Some Coverage.Passed; Some Coverage.Failed; Some Coverage.Not_run; None;
    |]
  in
  let edges =
    [
      { Coverage.source = 1; cited = 2; fits = true };
      { Coverage.source = 0; cited = 3; fits = true };
      { Coverage.source = 2; cited = 4; fits = true };
      { Coverage.source = 0; cited = 4; fits = false };
    ]
  in
  let ref_findings =
    Coverage.findings ~tree:head ~has_evidence:true items pins ~outcomes edges
  in
  let gen =
    Gen.triple Gen.bool (gen_permutation pins) (gen_permutation edges)
  in
  property ~count:150 ~name:"Coverage.findings permutation invariance"
    ~print:(fun (ev, _, _) -> Printf.sprintf "evidence=%b" ev)
    gen
    (fun (has_evidence, perm_pins, perm_edges) ->
      let got =
        Coverage.findings ~tree:head ~has_evidence items perm_pins ~outcomes
          perm_edges
      in
      if not has_evidence then got = []
      else
        List.equal Finding_parts.equal got ref_findings
        && List.for_all (fun f -> not (Finding_parts.ackable f)) got)

let make_decl_obj ?(deprecated = false) ?(items = []) ?(citations = []) ?label
    kind name body =
  unwrap_some ("declared_item " ^ name)
    (Object.declared_item ~kind ~name:(text_of name)
       ~label:(Option.map text_of label) ~text:(text_of body) ~deprecated ~items
       ~citations)

let make_decl_record ?(tree = "head") ?(file = "d.md") ?(line = 1) ?(col = 1)
    ?(end_col = 15) ?(span = { Text.from = 0; to_ = 14 }) ?slug_owner ?design
    ?specification obj : Sr.Declared_item.t =
  match Object.view obj with
  | Object.Declared_item { kind; name; deprecated; _ } ->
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
        content_hash = Object.content_hash obj;
        object_ = obj;
        deprecated;
        slug_owner;
        design;
        specification;
      }
  | _ -> Alcotest.fail "make_decl_record requires a declared-item object"

let make_retirement_item ?(tree = "head") ?(state = Approval_state.Approved)
    ?(deprecated = false) ~in_force obj =
  match Object.view obj with
  | Object.Declared_item { kind; name; _ } ->
      Retirement.Record.to_json
        (Retirement.Record.Item
           {
             tree;
             content_id = Object.content_id obj;
             kind;
             name;
             state;
             deprecated;
             in_force;
           })
  | _ -> Alcotest.fail "make_retirement_item requires a declared-item object"

let make_tree_path_json ~tree path =
  jobj [ ("tree", jstr tree); ("path", jstr path) ]

let make_test_record ?(tree = "head") ?(file = "t.ml") ?(idx = 1)
    ?(kind = Cp.Test_case) ?(name = "test_one") ?(enclosing_suites = []) () =
  let test_id = Printf.sprintf "%s#%d" file idx in
  Sr.Test.to_json
    {
      Sr.Test.tree = slot_of tree;
      test_id = text_of test_id;
      path = path_of file;
      kind;
      at = { Lines.line = 1; column = 1 };
      after = { Lines.line = 1; column = 10 };
      code = { Text.from = 0; to_ = 9 };
      name = [ [ Cp.Text_piece (text_of name) ] ];
      enclosing_suites = List.map text_of enclosing_suites;
    }

let make_verifies_edge ?(tree = "head") ?(kind = Citation.Verifies)
    ?(file = "t.ml") ?(line = 1) ?(fits = true) ~target_name ~source ~cited () =
  let to_ =
    Object.content_id
      (unwrap_some "name target" (Object.name (text_of target_name)))
  in
  let kind_str =
    match kind with
    | Citation.Cites -> "cites"
    | Citation.Satisfies -> "satisfies"
    | Citation.Verifies -> "verifies"
    | Citation.Refines -> "refines"
    | Citation.Supersedes -> "supersedes"
  in
  let subject =
    match source with
    | Sr.Edge.Declared cid | Sr.Edge.Example { id = cid; _ } ->
        Printf.sprintf "%s %s %s" (Content_id.to_string cid) kind_str
          (Content_id.to_string to_)
    | Sr.Edge.Site | Sr.Edge.Test _ | Sr.Edge.No_source ->
        Printf.sprintf "%s@L%dC1" file line
  in
  Sr.Edge.to_json
    {
      Sr.Edge.tree = slot_of tree;
      kind;
      file = path_of file;
      at = { Lines.line; column = 1 };
      after = { Lines.line; column = 12 };
      span = { Text.from = 0; to_ = 11 };
      to_;
      target_name = Some (text_of target_name);
      target_label = None;
      fits;
      source;
      cited;
      subject = subject_of subject;
    }

let make_evidence_json ~tree ~has_evidence ~import_count =
  jobj
    [
      ("record", jstr "evidence");
      ("tree", jstr tree);
      ("has-evidence", jbool has_evidence);
      ("import-count", jint import_count);
    ]

let make_test_outcome_json ~tree ~test_id ~path ~outcome ?(ambiguous = false) ()
    =
  let h = "0000000000000000000000000000000000000000000000000000000000000001" in
  let source =
    jobj
      [
        ("files", jarr [ jobj [ ("hash", jstr h); ("reading", jstr "bound") ] ]);
        ("narrowing", jarr []);
        ("outcome", jstr outcome);
        ("results", jarr []);
      ]
  in
  jobj
    [
      ("record", jstr "test");
      ("tree", jstr tree);
      ("test-id", jstr test_id);
      ("path", jstr path);
      ("outcome", jstr outcome);
      ("ambiguous", jbool ambiguous);
      ("sources", jarr [ source ]);
    ]

let pass_through_findings_node () =
  let raw_stream = stream_of "raw-findings" in
  let desc =
    unwrap_some "forward-findings descriptor"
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

let vector_byte_reader_node () =
  let desc =
    unwrap_some "byte-reader descriptor"
      (Node_descriptor.make
         ~name:(node_name_of "byte-reader")
         ~role:Node_descriptor.Host_reader
         ~required_inputs:[ stream_of "read-intents" ]
         ~optional_inputs:[]
         ~outputs:[ stream_of "file-contents" ])
  in
  Node.byte_reader desc

let slot_of_file_map files =
  let paths = List.map fst files in
  Source_slot.make
    ~read:(fun p ->
      match List.find_opt (fun (fp, _) -> Path.equal fp p) files with
      | Some (_, status) -> Ok status
      | None -> Ok Record.No_file)
    ~paths:(fun () -> Ok paths)

let run_read_intents ~binding ~trees ~tree_paths ~declared_items =
  let collected = ref [] in
  let g =
    unwrap_ok "read-intents graph"
      (Graph.make
         ~streams:
           [
             (stream_of "tree-paths", Stream_kind.Json_value);
             (stream_of "declared-items", Stream_kind.Json_value);
             (stream_of "read-intents", Stream_kind.Read_intent);
           ]
         ~sources:[ stream_of "tree-paths"; stream_of "declared-items" ]
         [
           Vectors_node.read_intents_node binding ~trees;
           collector_node ~name:"collect-intents"
             ~inputs:[ stream_of "read-intents" ]
             collected;
         ])
  in
  Result.map
    (fun _ ->
      List.rev_map
        (fun (_, rec_) ->
          match rec_ with
          | Record.Read_intent { source; path } -> (source, path)
          | _ -> Alcotest.fail "expected Read_intent record")
        !collected)
    (Posix_run.run g
       ~sources:
         [
           (stream_of "tree-paths", tree_paths);
           (stream_of "declared-items", declared_items);
         ]
       ~slots:[] ~store:None)

let run_vectors_direct ~binding ?(historical_paths = None) ~trees ~tree_paths
    ~declared_items ~edges ~tests ~retirement ~file_contents
    ?(test_outcomes = None) () =
  let raw_collected = ref [] in
  let base_streams =
    [
      (stream_of "tree-paths", Stream_kind.Json_value);
      (stream_of "declared-items", Stream_kind.Json_value);
      (stream_of "edges", Stream_kind.Json_value);
      (stream_of "tests", Stream_kind.Json_value);
      (stream_of "retirement", Stream_kind.Json_value);
      (stream_of "file-contents", Stream_kind.File_content);
      (stream_of "raw-findings", Stream_kind.Finding);
    ]
  in
  let base_sources =
    [
      stream_of "tree-paths";
      stream_of "declared-items";
      stream_of "edges";
      stream_of "tests";
      stream_of "retirement";
      stream_of "file-contents";
    ]
  in
  let base_data =
    [
      (stream_of "tree-paths", tree_paths);
      (stream_of "declared-items", declared_items);
      (stream_of "edges", edges);
      (stream_of "tests", tests);
      (stream_of "retirement", retirement);
      (stream_of "file-contents", List.map Record.to_json file_contents);
    ]
  in
  let streams, source_names, sources =
    match test_outcomes with
    | None -> (base_streams, base_sources, base_data)
    | Some outcomes ->
        ( (stream_of "test-outcomes", Stream_kind.Json_value) :: base_streams,
          stream_of "test-outcomes" :: base_sources,
          (stream_of "test-outcomes", outcomes) :: base_data )
  in
  let g =
    unwrap_ok "vectors direct graph"
      (Graph.make ~streams ~sources:source_names
         [
           Vectors_node.node binding ~historical_paths ~trees;
           collector_node ~name:"collect-raw"
             ~inputs:[ stream_of "raw-findings" ]
             raw_collected;
           pass_through_findings_node ();
         ])
  in
  Result.map
    (fun (outcome : Run.outcome) ->
      let raw =
        List.rev_map
          (fun (_, rec_) ->
            match rec_ with
            | Record.Finding f -> f
            | _ -> Alcotest.fail "expected Finding record")
          !raw_collected
      in
      (raw, outcome.findings))
    (Posix_run.run g ~sources ~slots:[] ~store:None)

let run_vectors_pipeline ~binding ?(historical_paths = None) ~trees ~tree_paths
    ~declared_items ~edges ~tests ~retirement ~slots ?(test_outcomes = None) ()
    =
  let intents_collected = ref [] in
  let raw_collected = ref [] in
  let base_streams =
    [
      (stream_of "tree-paths", Stream_kind.Json_value);
      (stream_of "declared-items", Stream_kind.Json_value);
      (stream_of "edges", Stream_kind.Json_value);
      (stream_of "tests", Stream_kind.Json_value);
      (stream_of "retirement", Stream_kind.Json_value);
      (stream_of "read-intents", Stream_kind.Read_intent);
      (stream_of "file-contents", Stream_kind.File_content);
      (stream_of "raw-findings", Stream_kind.Finding);
    ]
  in
  let base_sources =
    [
      stream_of "tree-paths";
      stream_of "declared-items";
      stream_of "edges";
      stream_of "tests";
      stream_of "retirement";
    ]
  in
  let base_data =
    [
      (stream_of "tree-paths", tree_paths);
      (stream_of "declared-items", declared_items);
      (stream_of "edges", edges);
      (stream_of "tests", tests);
      (stream_of "retirement", retirement);
    ]
  in
  let streams, source_names, sources =
    match test_outcomes with
    | None -> (base_streams, base_sources, base_data)
    | Some outcomes ->
        ( (stream_of "test-outcomes", Stream_kind.Json_value) :: base_streams,
          stream_of "test-outcomes" :: base_sources,
          (stream_of "test-outcomes", outcomes) :: base_data )
  in
  let g =
    unwrap_ok "vectors e2e graph"
      (Graph.make ~streams ~sources:source_names
         [
           Vectors_node.read_intents_node binding ~trees;
           collector_node ~name:"collect-intents"
             ~inputs:[ stream_of "read-intents" ]
             intents_collected;
           vector_byte_reader_node ();
           Vectors_node.node binding ~historical_paths ~trees;
           collector_node ~name:"collect-raw"
             ~inputs:[ stream_of "raw-findings" ]
             raw_collected;
           pass_through_findings_node ();
         ])
  in
  Result.map
    (fun (outcome : Run.outcome) ->
      let intents =
        List.rev_map
          (fun (_, rec_) ->
            match rec_ with
            | Record.Read_intent { source; path } -> (source, path)
            | _ -> Alcotest.fail "expected Read_intent record")
          !intents_collected
      in
      let raw =
        List.rev_map
          (fun (_, rec_) ->
            match rec_ with
            | Record.Finding f -> f
            | _ -> Alcotest.fail "expected Finding record")
          !raw_collected
      in
      (intents, raw, outcome.findings))
    (Posix_run.run g ~sources ~slots ~store:None)

let assert_invalid_input label = function
  | Error (Run_fault.Invalid_input { what; detail }) ->
      check_bool (label ^ " what non-empty") true (what <> "");
      check_bool (label ^ " detail non-empty") true (detail <> "")
  | Error (Run_fault.Missing_part { what; _ }) ->
      Alcotest.failf "%s: expected Invalid_input, got Missing_part (%s)" label
        what
  | Error _ ->
      Alcotest.failf "%s: expected Invalid_input, got other fault" label
  | Ok _ -> Alcotest.failf "%s: expected Invalid_input, got Ok" label

let assert_missing_part label = function
  | Error (Run_fault.Missing_part { what; recovery_hint }) ->
      check_bool (label ^ " what non-empty") true (what <> "");
      check_bool (label ^ " recovery_hint non-empty") true (recovery_hint <> "")
  | Error (Run_fault.Invalid_input { what; detail }) ->
      Alcotest.failf "%s: expected Missing_part, got Invalid_input (%s: %s)"
        label what detail
  | Error _ -> Alcotest.failf "%s: expected Missing_part, got other fault" label
  | Ok _ -> Alcotest.failf "%s: expected Missing_part, got Ok" label

(* @verifies vectors#{give-vector-files@r1, give-vector-file-findings@r1, give-form-pin-findings@r1, give-retired-form-findings@r1, give-unverified-vector-findings@r1}
   Vectors_node.read_intents_descriptor and Vectors_node.descriptor declare the
   exact node names, transform roles, required inputs, optional inputs, and
   outputs specified by the v3 stream contracts. *)
let test_vectors_node_descriptors =
  case "Vectors_node descriptors match v3 stream contracts" (fun () ->
      let rd = Vectors_node.read_intents_descriptor in
      check_string "read_intents name" "vector-reads"
        (Node_name.to_string (Node_descriptor.name rd));
      check_bool "read_intents role is Transform" true
        (Node_descriptor.role rd = Node_descriptor.Transform);
      check_strings "read_intents required inputs"
        [ "declared-items"; "tree-paths" ]
        (List.sort String.compare
           (List.map Stream_name.to_string (Node_descriptor.required_inputs rd)));
      check_strings "read_intents optional inputs" []
        (List.map Stream_name.to_string (Node_descriptor.optional_inputs rd));
      check_strings "read_intents outputs" [ "read-intents" ]
        (List.map Stream_name.to_string (Node_descriptor.outputs rd));
      let vd = Vectors_node.descriptor in
      check_string "vectors name" "vectors"
        (Node_name.to_string (Node_descriptor.name vd));
      check_bool "vectors role is Transform" true
        (Node_descriptor.role vd = Node_descriptor.Transform);
      check_strings "vectors required inputs"
        [
          "declared-items";
          "edges";
          "file-contents";
          "retirement";
          "tests";
          "tree-paths";
        ]
        (List.sort String.compare
           (List.map Stream_name.to_string (Node_descriptor.required_inputs vd)));
      check_strings "vectors optional inputs" [ "test-outcomes" ]
        (List.map Stream_name.to_string (Node_descriptor.optional_inputs vd));
      check_strings "vectors outputs" [ "raw-findings" ]
        (List.map Stream_name.to_string (Node_descriptor.outputs vd)))

(* @verifies vectors#{vector-files-vector@r1, form-pins-vector@r1, retired-forms-vector@r1, coverage-vector@r1, give-vector-files@r1, give-vector-file-findings@r1, give-form-pin-findings@r1, give-retired-form-findings@r1, give-unverified-vector-findings@r1}
   Running all 58 conformance vectors across all four groups through
   Vectors_node.read_intents_node, Node.byte_reader, and Vectors_node.node in a
   Dataflow graph produces the exact findings expected by every vector line. *)
let test_all_58_vectors_through_dataflow =
  case "all 58 conformance vectors match through Vectors_node Dataflow pipeline"
    (fun () ->
      let head = Lazy.force head_slot in
      let all_files = S.vectors vectors_set "files" in
      let all_fp = S.vectors vectors_set "form-pins" in
      let all_ret = S.vectors vectors_set "retired-forms" in
      let all_cov = S.vectors vectors_set "coverage" in
      check_int "total conformance vectors" 58
        (List.length all_files + List.length all_fp + List.length all_ret
       + List.length all_cov);
      let run_md_group group_name vectors =
        List.iteri
          (fun idx (v : Test_vector_set.vector) ->
            let files, analysis, vf = decode_md_tree_input v.input in
            let tree_paths =
              List.map
                (fun (p, _) ->
                  make_tree_path_json ~tree:"head"
                    (Text.encode (Path.to_text p)))
                files
            in
            let decls = Sr.Declared_item.of_tree ~tree:head analysis in
            let decls_json = List.map Sr.Declared_item.to_json decls in
            let ret_json =
              List.map
                (fun (d : Sr.Declared_item.t) ->
                  Retirement.Record.to_json
                    (Retirement.Record.Item
                       {
                         tree = "head";
                         content_id = d.content_id;
                         kind = d.kind;
                         name = d.name;
                         state = Approval_state.Approved;
                         deprecated = d.deprecated;
                         in_force = true;
                       }))
                decls
            in
            let slot =
              slot_of_file_map
                (List.map (fun (p, b) -> (p, Record.Found b)) files)
            in
            let intents, raw, _sink =
              unwrap_ok
                (Printf.sprintf "%s vector %d" group_name (idx + 1))
                (run_vectors_pipeline ~binding:vf ~trees:[ head ] ~tree_paths
                   ~declared_items:decls_json ~edges:[] ~tests:[]
                   ~retirement:ret_json
                   ~slots:[ (head, slot) ]
                   ())
            in
            List.iter (check_finding_invariants ~tree:head) raw;
            let expected_owners =
              Bindings.owners (items_of_tree analysis) vf
                ~paths:(List.map fst files)
            in
            let expected_paths =
              List.sort Path.compare (List.map snd expected_owners)
            in
            check_strings
              (Printf.sprintf "%s vector %d read-intents" group_name (idx + 1))
              (List.map (fun p -> Text.encode (Path.to_text p)) expected_paths)
              (List.map (fun (_, p) -> Text.encode (Path.to_text p)) intents);
            let expected_json =
              S.member "findings" (unwrap_some "values" v.values)
            in
            let relevant =
              List.filter
                (fun f ->
                  let c = finding_class_str f in
                  if String.equal group_name "files" then
                    c = "invalid-vector-file" || c = "orphan-vector-file"
                  else
                    c = "dangling-form" || c = "invalid-form"
                    || c = "suspect-form")
                raw
            in
            let got_json =
              J.array
                (List.map
                   (fun f ->
                     if String.equal group_name "files" then
                       let path_field =
                         match Finding_parts.location f with
                         | None -> []
                         | Some (Location.Whole_file p) ->
                             [ ("path", S.text (Path.to_text p)) ]
                         | Some (Location.Span _) ->
                             Alcotest.fail "unexpected span on file finding"
                       in
                       S.object_
                         ([
                            ( "class",
                              S.text
                                (Class_slug.to_text
                                   (Finding_parts.class_slug f)) );
                            ( "subject",
                              S.text (Subject.to_text (Finding_parts.subject f))
                            );
                          ]
                         @ path_field)
                     else
                       let loc =
                         span_location_to_json ~files
                           (unwrap_some "form-pin loc"
                              (Finding_parts.location f))
                       in
                       S.object_
                         [
                           ( "class",
                             S.text
                               (Class_slug.to_text (Finding_parts.class_slug f))
                           );
                           ("location", loc);
                           ( "subject",
                             S.text (Subject.to_text (Finding_parts.subject f))
                           );
                         ])
                   relevant)
            in
            check_string
              (Printf.sprintf "%s vector %d findings match" group_name (idx + 1))
              (J.canonical_byte_sequence expected_json)
              (J.canonical_byte_sequence got_json))
          vectors
      in
      run_md_group "files" all_files;
      run_md_group "form-pins" all_fp;
      let build_synthetic_decls items =
        let objs =
          Array.mapi
            (fun i (it : Item.t) ->
              let label = if it.kind = Kw.Term then None else Some "v1" in
              make_decl_obj ?label it.kind (Text.encode it.name)
                (Printf.sprintf "Item %d." i))
            items
        in
        let find_cid name =
          let rec go i =
            if i >= Array.length items then
              Alcotest.failf "missing container %s" (Text.encode name)
            else if Text.equal items.(i).name name then
              Object.content_id objs.(i)
            else go (i + 1)
          in
          go 0
        in
        let decls =
          Array.to_list
            (Array.mapi
               (fun i (it : Item.t) ->
                 let design = Option.map (fun d -> (d, find_cid d)) it.design in
                 let specification =
                   Option.map (fun s -> (s, find_cid s)) it.specification
                 in
                 Sr.Declared_item.to_json
                   (make_decl_record ~line:(i + 1) ?design ?specification
                      objs.(i)))
               items)
        in
        let retirement =
          Array.to_list
            (Array.mapi
               (fun i (it : Item.t) ->
                 make_retirement_item ~in_force:it.in_force objs.(i))
               items)
        in
        (objs, decls, retirement)
      in
      List.iteri
        (fun idx (v : Test_vector_set.vector) ->
          let files = decode_tree_files (S.member "files" v.input) in
          let items = decode_items_array (S.member "items" v.input) in
          let vf = decode_vector_files_opt v.input in
          let historical_paths =
            Option.map
              (fun arr ->
                let ps =
                  unwrap_ok "hist of_texts"
                    (Path_set.of_texts (List.map S.to_text (S.elements arr)))
                in
                unwrap_ok "hist validate" (Path_set.validate ps))
              (S.member_opt "historical-paths" v.input)
          in
          let _objs, decls_json, ret_json = build_synthetic_decls items in
          let tree_paths =
            List.map
              (fun (p, _) ->
                make_tree_path_json ~tree:"head" (Text.encode (Path.to_text p)))
              files
          in
          let slot =
            slot_of_file_map
              (List.map (fun (p, b) -> (p, Record.Found b)) files)
          in
          let _intents, raw, _sink =
            unwrap_ok
              (Printf.sprintf "retired-forms vector %d" (idx + 1))
              (run_vectors_pipeline ~binding:vf ~historical_paths
                 ~trees:[ head ] ~tree_paths ~declared_items:decls_json
                 ~edges:[] ~tests:[] ~retirement:ret_json
                 ~slots:[ (head, slot) ]
                 ())
          in
          let relevant =
            List.filter
              (fun f -> String.equal (finding_class_str f) "retired-form")
              raw
          in
          let got_json =
            J.array
              (List.map
                 (fun f ->
                   check_finding_invariants ~tree:head f;
                   let loc =
                     span_location_to_json ~files
                       (unwrap_some "retired loc" (Finding_parts.location f))
                   in
                   S.object_
                     [
                       ("ackable", J.boolean (Finding_parts.ackable f));
                       ("location", loc);
                       ( "subject",
                         S.text (Subject.to_text (Finding_parts.subject f)) );
                     ])
                 relevant)
          in
          let expected_json =
            S.member "findings" (unwrap_some "values" v.values)
          in
          check_string
            (Printf.sprintf "retired-forms vector %d match" (idx + 1))
            (J.canonical_byte_sequence expected_json)
            (J.canonical_byte_sequence got_json))
        all_ret;
      List.iteri
        (fun idx (v : Test_vector_set.vector) ->
          let has_evidence =
            decode_bool "evidence" (S.member "evidence" v.input)
          in
          let files = decode_tree_files (S.member "files" v.input) in
          let items = decode_items_array (S.member "items" v.input) in
          let vf = decode_vector_files_opt v.input in
          let objs, decls_json, ret_json = build_synthetic_decls items in
          let tests_elems = S.elements (S.member "tests" v.input) in
          let tests_json =
            List.mapi
              (fun i _ ->
                make_test_record ~file:"t.ml" ~idx:(i + 1)
                  ~name:(Printf.sprintf "test_%d" i)
                  ())
              tests_elems
          in
          let test_outcomes =
            make_evidence_json ~tree:"head" ~has_evidence
              ~import_count:(if has_evidence then 1 else 0)
            :: List.filter_map
                 (fun x -> x)
                 (List.mapi
                    (fun i obj ->
                      Option.map
                        (fun out ->
                          make_test_outcome_json ~tree:"head"
                            ~test_id:(Printf.sprintf "t.ml#%d" (i + 1))
                            ~path:"t.ml"
                            ~outcome:(Text.encode (S.to_text out))
                            ())
                        (S.member_opt "outcome" obj))
                    tests_elems)
          in
          let edges_json =
            List.mapi
              (fun i obj ->
                let src = S.to_int (S.member "source" obj) in
                let cited_idx = S.to_int (S.member "cited" obj) in
                let fits = decode_bool "fits" (S.member "fits" obj) in
                let cited_item = items.(cited_idx) in
                let raw_edge =
                  make_verifies_edge ~line:(i + 1) ~fits:true
                    ~target_name:(Text.encode cited_item.name)
                    ~source:
                      (Sr.Edge.Test
                         (text_of (Printf.sprintf "t.ml#%d" (src + 1))))
                    ~cited:
                      (Sr.Edge.Cited_declared
                         {
                           id = Object.content_id objs.(cited_idx);
                           item_kind = cited_item.kind;
                         })
                    ()
                in
                if fits then raw_edge
                else set_member "fits" (jbool false) raw_edge)
              (S.elements (S.member "verifies" v.input))
          in
          let tree_paths =
            List.map
              (fun (p, _) ->
                make_tree_path_json ~tree:"head" (Text.encode (Path.to_text p)))
              files
          in
          let slot =
            slot_of_file_map
              (List.map (fun (p, b) -> (p, Record.Found b)) files)
          in
          let _intents, raw, _sink =
            unwrap_ok
              (Printf.sprintf "coverage vector %d" (idx + 1))
              (run_vectors_pipeline ~binding:vf ~trees:[ head ] ~tree_paths
                 ~declared_items:decls_json ~edges:edges_json ~tests:tests_json
                 ~retirement:ret_json
                 ~slots:[ (head, slot) ]
                 ~test_outcomes:(Some test_outcomes) ())
          in
          let relevant =
            List.filter
              (fun f -> String.equal (finding_class_str f) "unverified-vector")
              raw
          in
          let got_json =
            J.array
              (List.map
                 (fun f ->
                   check_finding_invariants ~tree:head f;
                   let path_field =
                     match Finding_parts.location f with
                     | None -> []
                     | Some (Location.Whole_file p) ->
                         [ ("path", S.text (Path.to_text p)) ]
                     | Some (Location.Span _) ->
                         Alcotest.fail "unexpected span on coverage finding"
                   in
                   S.object_
                     (( "subject",
                        S.text (Subject.to_text (Finding_parts.subject f)) )
                     :: path_field))
                 relevant)
          in
          let expected_json =
            S.member "findings" (unwrap_some "values" v.values)
          in
          check_string
            (Printf.sprintf "coverage vector %d match" (idx + 1))
            (J.canonical_byte_sequence expected_json)
            (J.canonical_byte_sequence got_json))
        all_cov)

(* @verifies vectors#{give-vector-files@r1, give-vector-file-findings@r1, give-form-pin-findings@r1, give-retired-form-findings@r1, give-unverified-vector-findings@r1}
   End-to-end Dataflow runs combining vector-reads, byte-reader, compute-retirement,
   junit, and vectors handle directory-tree slots, symbolic links, non-regular
   files, multi-tree slot ordering and deduplication, unrelated slot ignoring,
   optional test-outcomes omission, duplicate declarations sharing a content ID,
   and all seven finding classes. *)
let test_vectors_node_e2e =
  case "Vectors_node end-to-end integration with retirement, junit, and slots"
    (fun () ->
      let head = Lazy.force head_slot in
      let base = Lazy.force base_slot in
      let d_obj = make_decl_obj ~label:"v1" Kw.Design "d" "Design d." in
      let d_id = Object.content_id d_obj in
      let ok_obj = make_decl_obj ~label:"v2" Kw.Schema "d#ok" "Ok schema." in
      let ret_obj =
        make_decl_obj ~deprecated:true ~label:"v1" Kw.Schema "d#ret"
          "Deprecated schema."
      in
      let req_obj = make_decl_obj ~label:"v1" Kw.Req "d#req" "Requirement." in
      let cov_obj = make_decl_obj ~label:"v1" Kw.Schema "d#cov" "Covered." in
      let s_sym_obj = make_decl_obj ~label:"v1" Kw.Spec "sym" "Symlink spec." in
      let s_dir_obj = make_decl_obj ~label:"v1" Kw.Spec "dirspec" "Dir spec." in
      let decl_items ~tree =
        [
          make_decl_record ~tree d_obj;
          make_decl_record ~tree ~design:(text_of "d", d_id) ok_obj;
          make_decl_record ~tree ~design:(text_of "d", d_id) ret_obj;
          make_decl_record ~tree ~design:(text_of "d", d_id) req_obj;
          make_decl_record ~tree ~design:(text_of "d", d_id) cov_obj;
          make_decl_record ~tree s_sym_obj;
          make_decl_record ~tree s_dir_obj;
        ]
      in
      let head_vec =
        String.concat ""
          [
            vector_line ~group:"g1" "#ok@v1";
            vector_line ~group:"g2" "#ret@v1";
            vector_line ~group:"g3" "#req@v1";
            vector_line ~group:"g4" "#missing@v1";
            vector_line ~group:"g5" "#cov@v1";
          ]
      in
      let binding =
        vector_files_of
          [
            ("d", "docs/d.test-vectors.jsonl");
            ("sym", "docs/sym.test-vectors.jsonl");
            ("dirspec", "docs/dir.test-vectors.jsonl");
            ("absent-owner", "docs/absent.test-vectors.jsonl");
          ]
      in
      let head_slot_val =
        slot_of_file_map
          [
            (path_of "docs/d.test-vectors.jsonl", Record.Found head_vec);
            (path_of "docs/sym.test-vectors.jsonl", Record.Symbolic_link);
            (path_of "docs/dir.test-vectors.jsonl", Record.Not_a_regular_file);
            (path_of "docs/orphan.test-vectors.jsonl", Record.Found "");
            (path_of "docs/extra.txt", Record.Found "ignored");
          ]
      in
      let base_slot_val =
        slot_of_file_map
          [ (path_of "docs/d.test-vectors.jsonl", Record.Found "") ]
      in
      let profiles =
        unwrap_ok "runner profiles"
          (Runner_profiles.of_json
             (jobj [ ("plain", jobj [ ("path", jarr [ jstr "name" ]) ]) ]))
      in
      let report_xml =
        "<testsuite><testcase name=\"verify_cov\"/></testsuite>"
      in
      let reports_slot =
        slot_of_file_map [ (path_of "junit.xml", Record.Found report_xml) ]
      in
      let import_rec =
        jobj
          [
            ("tree", jstr "head");
            ("import-index", jint 1);
            ( "reports",
              jarr
                [
                  jobj
                    [
                      ("source", jstr "reports");
                      ("path", jstr "junit.xml");
                      ("profile", jstr "plain");
                    ];
                ] );
          ]
      in
      let report_byte_reader =
        let desc =
          unwrap_some "report byte-reader"
            (Node_descriptor.make
               ~name:(node_name_of "all-byte-reader")
               ~role:Node_descriptor.Host_reader
               ~required_inputs:[ stream_of "read-intents" ]
               ~optional_inputs:[]
               ~outputs:[ stream_of "file-contents" ])
        in
        Node.byte_reader desc
      in
      let raw_collected = ref [] in
      let g =
        unwrap_ok "full cross-plugin graph"
          (Graph.make
             ~streams:
               [
                 (stream_of "tree-paths", Stream_kind.Json_value);
                 (stream_of "declared-items", Stream_kind.Json_value);
                 (stream_of "edges", Stream_kind.Json_value);
                 (stream_of "tests", Stream_kind.Json_value);
                 (stream_of "report-imports", Stream_kind.Json_value);
                 (stream_of "retirement", Stream_kind.Json_value);
                 (stream_of "read-intents", Stream_kind.Read_intent);
                 (stream_of "file-contents", Stream_kind.File_content);
                 (stream_of "test-outcomes", Stream_kind.Json_value);
                 (stream_of "raw-findings", Stream_kind.Finding);
               ]
             ~sources:
               [
                 stream_of "tree-paths";
                 stream_of "declared-items";
                 stream_of "edges";
                 stream_of "tests";
                 stream_of "report-imports";
               ]
             [
               Retirement_node.node ~trees:[ head; base ];
               Junit_node.read_intents_node ~trees:[ head; base ];
               Vectors_node.read_intents_node binding
                 ~trees:[ head; base; head ];
               report_byte_reader;
               Junit_node.node profiles ~trees:[ head; base ];
               Vectors_node.node binding ~historical_paths:None
                 ~trees:[ head; base; head ];
               collector_node ~name:"collect-raw"
                 ~inputs:[ stream_of "raw-findings" ]
                 raw_collected;
               pass_through_findings_node ();
             ])
      in
      let head_paths =
        List.map
          (make_tree_path_json ~tree:"head")
          [
            "docs/d.test-vectors.jsonl";
            "docs/sym.test-vectors.jsonl";
            "docs/dir.test-vectors.jsonl";
            "docs/orphan.test-vectors.jsonl";
          ]
      in
      let base_paths =
        [ make_tree_path_json ~tree:"base" "docs/d.test-vectors.jsonl" ]
      in
      let other_paths =
        [ make_tree_path_json ~tree:"other" "docs/ignored.test-vectors.jsonl" ]
      in
      let tests =
        [
          make_test_record ~tree:"head" ~file:"t.ml" ~idx:1 ~name:"verify_cov"
            ();
          make_test_record ~tree:"other" ~file:"t.ml" ~idx:1 ~name:"other_t" ();
        ]
      in
      let edges =
        [
          make_verifies_edge ~tree:"head" ~file:"t.ml" ~line:1 ~fits:true
            ~target_name:"d#cov"
            ~source:(Sr.Edge.Test (text_of "t.ml#1"))
            ~cited:
              (Sr.Edge.Cited_declared
                 { id = Object.content_id cov_obj; item_kind = Kw.Schema })
            ();
          make_verifies_edge ~tree:"head" ~kind:Citation.Cites ~file:"t.ml"
            ~line:2 ~fits:true ~target_name:"d#ok"
            ~source:(Sr.Edge.Declared d_id)
            ~cited:
              (Sr.Edge.Cited_declared
                 { id = Object.content_id ok_obj; item_kind = Kw.Schema })
            ();
          make_verifies_edge ~tree:"head" ~file:"t.ml" ~line:3 ~fits:false
            ~target_name:"d#ok" ~source:Sr.Edge.Site ~cited:Sr.Edge.No_cited ();
        ]
      in
      let outcome =
        unwrap_ok "cross-plugin run"
          (Posix_run.run g
             ~sources:
               [
                 (stream_of "tree-paths", head_paths @ base_paths @ other_paths);
                 ( stream_of "declared-items",
                   List.map Sr.Declared_item.to_json
                     (decl_items ~tree:"head" @ decl_items ~tree:"base"
                    @ decl_items ~tree:"other") );
                 (stream_of "edges", edges);
                 (stream_of "tests", tests);
                 (stream_of "report-imports", [ import_rec ]);
               ]
             ~slots:
               [
                 (head, head_slot_val);
                 (base, base_slot_val);
                 (slot_of "reports", reports_slot);
               ]
             ~store:None)
      in
      let emitted =
        List.rev_map
          (fun (_, rec_) ->
            match rec_ with
            | Record.Finding f -> f
            | _ -> Alcotest.fail "expected Finding")
          !raw_collected
      in
      let base_emitted =
        List.filter
          (fun f ->
            Option.equal Slot_name.equal (Finding_parts.tree f) (Some base))
          emitted
      in
      let head_emitted =
        List.filter
          (fun f ->
            Option.equal Slot_name.equal (Finding_parts.tree f) (Some head))
          emitted
      in
      check_int "no findings for ignored slot other" 0
        (List.length
           (List.filter
              (fun f ->
                Option.equal Slot_name.equal (Finding_parts.tree f)
                  (Some (Lazy.force other_slot)))
              emitted));
      check_strings "base slot findings emitted before head"
        [
          "invalid-vector-file|docs/absent.test-vectors.jsonl|none";
          "invalid-vector-file|docs/dir.test-vectors.jsonl|none";
          "invalid-vector-file|docs/sym.test-vectors.jsonl|none";
        ]
        (List.map finding_summary base_emitted);
      check_strings "head slot produces all seven finding classes"
        [
          "invalid-vector-file|docs/absent.test-vectors.jsonl|none";
          "invalid-vector-file|docs/dir.test-vectors.jsonl|file:docs/dir.test-vectors.jsonl";
          "invalid-vector-file|docs/sym.test-vectors.jsonl|file:docs/sym.test-vectors.jsonl";
          "orphan-vector-file|docs/orphan.test-vectors.jsonl|file:docs/orphan.test-vectors.jsonl";
          "dangling-form|docs/d.test-vectors.jsonl@L4C10|span:docs/d.test-vectors.jsonl@L4C10-L4C21[191..202]";
          "invalid-form|docs/d.test-vectors.jsonl@L3C10|span:docs/d.test-vectors.jsonl@L3C10-L3C17[130..137]";
          "suspect-form|docs/d.test-vectors.jsonl@L1C10|span:docs/d.test-vectors.jsonl@L1C10-L1C16[9..15]";
          "retired-form|docs/d.test-vectors.jsonl@L2C10|span:docs/d.test-vectors.jsonl@L2C10-L2C17[69..76]";
          "unverified-vector|d#ok|file:docs/d.test-vectors.jsonl";
        ]
        (List.map finding_summary head_emitted);
      check_bool "base findings precede head findings in raw-findings stream"
        true
        (let first_head =
           List.find_index
             (fun f ->
               Option.equal Slot_name.equal (Finding_parts.tree f) (Some head))
             emitted
         in
         let last_base =
           List.fold_left
             (fun acc (i, f) ->
               if
                 Option.equal Slot_name.equal (Finding_parts.tree f) (Some base)
               then Some i
               else acc)
             None
             (List.mapi (fun i f -> (i, f)) emitted)
         in
         match (last_base, first_head) with
         | Some lb, Some fh -> lb < fh
         | _ -> false);
      check_int "sink finding count equals emitted count" (List.length emitted)
        (List.length outcome.findings);
      Fixture.with_temporary_folder (fun folder ->
          let vec_path = Filename.concat folder "d.test-vectors.jsonl" in
          Out_channel.with_open_bin vec_path (fun ch ->
              Out_channel.output_string ch (vector_line "#ok@v2"));
          let dir_slot =
            Source_slot.directory_tree ~root:folder ~paths:(fun () ->
                Ok [ path_of "d.test-vectors.jsonl" ])
          in
          let simple_vf = vector_files_of [ ("d", "d.test-vectors.jsonl") ] in
          let simple_decls =
            List.map Sr.Declared_item.to_json
              [
                make_decl_record d_obj;
                make_decl_record ~design:(text_of "d", d_id) ok_obj;
              ]
          in
          let simple_ret =
            [
              make_retirement_item ~in_force:true d_obj;
              make_retirement_item ~in_force:true ok_obj;
            ]
          in
          let intents, raw, _ =
            unwrap_ok "directory_tree e2e without test-outcomes"
              (run_vectors_pipeline ~binding:simple_vf ~trees:[ head ]
                 ~tree_paths:
                   [ make_tree_path_json ~tree:"head" "d.test-vectors.jsonl" ]
                 ~declared_items:simple_decls ~edges:[] ~tests:[]
                 ~retirement:simple_ret
                 ~slots:[ (head, dir_slot) ]
                 ~test_outcomes:None ())
          in
          check_int "one read intent" 1 (List.length intents);
          check_int "no findings when valid and test-outcomes absent" 0
            (List.length raw)))

(* @verifies vectors#{give-vector-files@r1, give-vector-file-findings@r1, give-form-pin-findings@r1, give-retired-form-findings@r1, give-unverified-vector-findings@r1}
   Vectors_node.read_intents_node and Vectors_node.node reject every malformed
   v3 stream record, unexpected stream, conflicting file content, missing
   retirement record, duplicate test ID, unknown test ID in edges
   or test outcomes, conflicting test outcome or evidence marker, and missing
   or No_file vector file content, while accepting identical duplicate records,
   ignoring unbound file contents, and emitting nothing when any tree faults. *)
let test_vectors_node_faults =
  case "Vectors_node strict v3 decode rejection, semantic faults, and atomicity"
    (fun () ->
      let head = Lazy.force head_slot in
      let base = Lazy.force base_slot in
      let d_obj = make_decl_obj ~label:"v1" Kw.Design "d" "Design d." in
      let d_id = Object.content_id d_obj in
      let q_obj = make_decl_obj ~label:"v1" Kw.Schema "d#q" "Schema q." in
      let q_id = Object.content_id q_obj in
      let dec_obj = make_decl_obj ~label:"v1" Kw.Decision "dec" "Decision." in
      let vf =
        vector_files_of
          [ ("d", "d.test-vectors.jsonl"); ("dec", "dec.test-vectors.jsonl") ]
      in
      let valid_paths =
        [
          make_tree_path_json ~tree:"head" "d.test-vectors.jsonl";
          make_tree_path_json ~tree:"head" "dec.test-vectors.jsonl";
        ]
      in
      let valid_decls =
        List.map Sr.Declared_item.to_json
          [
            make_decl_record d_obj;
            make_decl_record ~design:(text_of "d", d_id) q_obj;
            make_decl_record dec_obj;
          ]
      in
      let valid_ret =
        [
          make_retirement_item ~in_force:true d_obj;
          make_retirement_item ~in_force:true q_obj;
          make_retirement_item ~in_force:true dec_obj;
        ]
      in
      let valid_test = make_test_record ~file:"t.ml" ~idx:1 ~name:"t1" () in
      let valid_edge =
        make_verifies_edge ~file:"t.ml" ~line:1 ~fits:true ~target_name:"d#q"
          ~source:(Sr.Edge.Test (text_of "t.ml#1"))
          ~cited:(Sr.Edge.Cited_declared { id = q_id; item_kind = Kw.Schema })
          ()
      in
      let valid_fc =
        Record.file_content ~source:head
          (path_of "d.test-vectors.jsonl")
          (Record.Found (vector_line "#q@v1"))
      in
      let valid_ev =
        make_evidence_json ~tree:"head" ~has_evidence:true ~import_count:1
      in
      let valid_out =
        make_test_outcome_json ~tree:"head" ~test_id:"t.ml#1" ~path:"t.ml"
          ~outcome:"passed" ()
      in
      let run_ok ?(binding = vf) ?(trees = [ head ]) ?(tree_paths = valid_paths)
          ?(declared_items = valid_decls) ?(edges = [ valid_edge ])
          ?(tests = [ valid_test ]) ?(retirement = valid_ret)
          ?(file_contents = [ valid_fc ])
          ?(test_outcomes = Some [ valid_ev; valid_out ]) () =
        run_vectors_direct ~binding ~trees ~tree_paths ~declared_items ~edges
          ~tests ~retirement ~file_contents ~test_outcomes ()
      in
      let raw_base, _ = unwrap_ok "baseline valid run" (run_ok ()) in
      check_strings "baseline has only ineligible dec invalid-vector-file"
        [
          "invalid-vector-file|dec.test-vectors.jsonl|file:dec.test-vectors.jsonl";
        ]
        (List.map finding_summary raw_base);
      let _ =
        unwrap_ok "identical duplicate records and effective-supersedes succeed"
          (run_ok
             ~tree_paths:(valid_paths @ valid_paths)
             ~retirement:
               (valid_ret @ valid_ret
               @ [
                   Retirement.Record.to_json
                     (Retirement.Record.Effective_supersedes
                        { tree = "head"; source_id = q_id; cited_id = q_id });
                 ])
             ~file_contents:
               [
                 valid_fc;
                 valid_fc;
                 Record.file_content ~source:head
                   (path_of "unbound.test-vectors.jsonl")
                   (Record.Found "a");
                 Record.file_content ~source:head
                   (path_of "unbound.test-vectors.jsonl")
                   (Record.Found "b");
                 Record.file_content ~source:head
                   (path_of "dec.test-vectors.jsonl")
                   Record.No_file;
                 Record.file_content ~source:base
                   (path_of "d.test-vectors.jsonl")
                   (Record.Found "x");
                 Record.file_content ~source:base
                   (path_of "d.test-vectors.jsonl")
                   (Record.Found "y");
               ]
             ~test_outcomes:(Some [ valid_ev; valid_ev; valid_out; valid_out ])
             ())
      in
      let dup_decl_ret, _ =
        unwrap_ok "duplicate declared-items share one retirement record"
          (run_ok
             ~declared_items:
               (valid_decls
               @ [
                   Sr.Declared_item.to_json
                     (make_decl_record ~file:"d2.md"
                        ~design:(text_of "d", d_id)
                        q_obj);
                 ])
             ())
      in
      check_bool "duplicated schema produces dangling-form" true
        (List.exists
           (fun f -> String.equal (finding_class_str f) "dangling-form")
           dup_decl_ret);
      assert_invalid_input "bad tree-paths missing key"
        (run_ok ~tree_paths:[ jobj [ ("tree", jstr "head") ] ] ());
      assert_invalid_input "bad tree-paths extra key"
        (run_ok
           ~tree_paths:
             [
               jobj
                 [
                   ("tree", jstr "head");
                   ("path", jstr "d.test-vectors.jsonl");
                   ("extra", jint 1);
                 ];
             ]
           ());
      assert_invalid_input "bad tree-paths invalid path"
        (run_ok ~tree_paths:[ make_tree_path_json ~tree:"head" "/abs" ] ());
      assert_invalid_input "bad tree-paths invalid slot"
        (run_ok ~tree_paths:[ make_tree_path_json ~tree:"bad slot" "a.md" ] ());
      assert_invalid_input "bad tree-paths on untracked slot"
        (run_ok
           ~tree_paths:
             (make_tree_path_json ~tree:"other" "../bad" :: valid_paths)
           ());
      assert_invalid_input "bad declared-items extra key"
        (run_ok
           ~declared_items:[ add_member "extra" (jint 1) (List.hd valid_decls) ]
           ());
      assert_invalid_input "bad declared-items missing key"
        (run_ok ~declared_items:[ drop_member "name" (List.hd valid_decls) ] ());
      assert_invalid_input "bad declared-items design without design-id"
        (run_ok
           ~declared_items:
             [
               add_member "design" (jstr "d")
                 (Sr.Declared_item.to_json (make_decl_record q_obj));
             ]
           ());
      assert_invalid_input "bad declared-items design-id without design"
        (run_ok
           ~declared_items:
             [
               add_member "design-id"
                 (jstr (Content_id.to_string d_id))
                 (Sr.Declared_item.to_json (make_decl_record q_obj));
             ]
           ());
      assert_invalid_input "bad declared-items spec without specification-id"
        (run_ok
           ~declared_items:
             [
               add_member "specification" (jstr "s")
                 (Sr.Declared_item.to_json (make_decl_record q_obj));
             ]
           ());
      assert_invalid_input "bad edges extra key"
        (run_ok ~edges:[ add_member "extra" (jint 1) valid_edge ] ());
      assert_invalid_input "bad edges missing fits"
        (run_ok ~edges:[ drop_member "fits" valid_edge ] ());
      assert_invalid_input "bad tests extra key"
        (run_ok ~tests:[ add_member "extra" (jint 1) valid_test ] ());
      assert_invalid_input "bad tests missing test-id"
        (run_ok ~tests:[ drop_member "test-id" valid_test ] ());
      assert_invalid_input "bad retirement unknown record"
        (run_ok
           ~retirement:
             (jobj [ ("record", jstr "other"); ("tree", jstr "head") ]
             :: valid_ret)
           ());
      assert_invalid_input "bad retirement extra key"
        (run_ok
           ~retirement:
             (add_member "extra" (jint 1) (List.hd valid_ret) :: valid_ret)
           ());
      assert_invalid_input "bad test-outcomes unknown record"
        (run_ok
           ~test_outcomes:
             (Some
                [ jobj [ ("record", jstr "mystery"); ("tree", jstr "head") ] ])
           ());
      assert_invalid_input "bad test-outcomes evidence negative import-count"
        (run_ok
           ~test_outcomes:
             (Some
                [
                  make_evidence_json ~tree:"head" ~has_evidence:true
                    ~import_count:(-1);
                ])
           ());
      assert_invalid_input "bad test-outcomes evidence extra key"
        (run_ok
           ~test_outcomes:(Some [ add_member "extra" (jint 1) valid_ev ])
           ());
      assert_invalid_input "bad test-outcomes test invalid outcome"
        (run_ok
           ~test_outcomes:
             (Some [ valid_ev; set_member "outcome" (jstr "skipped") valid_out ])
           ());
      assert_invalid_input "bad test-outcomes test extra key"
        (run_ok
           ~test_outcomes:
             (Some [ valid_ev; add_member "extra" (jint 1) valid_out ])
           ());
      assert_invalid_input "bad test-outcomes evidence bad tree"
        (run_ok
           ~test_outcomes:
             (Some [ set_member "tree" (jstr "bad slot") valid_ev ])
           ());
      assert_invalid_input "bad test-outcomes evidence non-bool has-evidence"
        (run_ok
           ~test_outcomes:(Some [ set_member "has-evidence" (jint 1) valid_ev ])
           ());
      assert_invalid_input "bad test-outcomes test bad path"
        (run_ok
           ~test_outcomes:
             (Some [ valid_ev; set_member "path" (jstr "/abs") valid_out ])
           ());
      assert_invalid_input "bad test-outcomes test non-bool ambiguous"
        (run_ok
           ~test_outcomes:
             (Some [ valid_ev; set_member "ambiguous" (jstr "no") valid_out ])
           ());
      assert_invalid_input "bad test-outcomes test non-array sources"
        (run_ok
           ~test_outcomes:
             (Some [ valid_ev; set_member "sources" (jstr "none") valid_out ])
           ());
      let ext_cid =
        Object.content_id
          (unwrap_some "ext" (Object.ext ~external_ref:(text_of "gh/1")))
      in
      let ext_edge =
        Sr.Edge.to_json
          {
            Sr.Edge.tree = head;
            kind = Citation.Verifies;
            file = path_of "t.ml";
            at = { Lines.line = 4; column = 1 };
            after = { Lines.line = 4; column = 12 };
            span = { Text.from = 0; to_ = 11 };
            to_ = ext_cid;
            target_name = None;
            target_label = None;
            fits = false;
            source = Sr.Edge.Test (text_of "t.ml#1");
            cited = Sr.Edge.Cited_external (text_of "gh/1");
            subject = subject_of "t.ml@L4C1";
          }
      in
      let other_schema_cid =
        Object.content_id
          (make_decl_obj ~label:"v1" Kw.Schema "other#q" "Other schema.")
      in
      let absent_cited_edge =
        make_verifies_edge ~file:"t.ml" ~line:5 ~fits:true
          ~target_name:"other#q"
          ~source:(Sr.Edge.Test (text_of "t.ml#1"))
          ~cited:
            (Sr.Edge.Cited_declared
               { id = other_schema_cid; item_kind = Kw.Schema })
          ()
      in
      let cites_test_edge =
        make_verifies_edge ~kind:Citation.Cites ~file:"t.ml" ~line:6 ~fits:true
          ~target_name:"d#q"
          ~source:(Sr.Edge.Test (text_of "t.ml#1"))
          ~cited:(Sr.Edge.Cited_declared { id = q_id; item_kind = Kw.Schema })
          ()
      in
      let _ =
        unwrap_ok "external, absent-cited, and non-verifies test edges accepted"
          (run_ok
             ~edges:[ valid_edge; ext_edge; absent_cited_edge; cites_test_edge ]
             ())
      in
      let invalid_utf8_raw, _ =
        unwrap_ok
          "invalid UTF-8 bytes on file-contents yields invalid-vector-file"
          (run_ok
             ~file_contents:
               [
                 Record.file_content ~source:head
                   (path_of "d.test-vectors.jsonl")
                   (Record.Found "\xff\xfe");
               ]
             ())
      in
      check_bool "invalid UTF-8 file-contents produces invalid-vector-file" true
        (List.exists
           (fun f ->
             String.equal (finding_class_str f) "invalid-vector-file"
             && String.equal (finding_subject_str f) "d.test-vectors.jsonl")
           invalid_utf8_raw);
      let sym_dup_raw, _ =
        unwrap_ok "identical duplicate Symbolic_link file-contents succeeds"
          (run_ok
             ~file_contents:
               [
                 Record.file_content ~source:head
                   (path_of "d.test-vectors.jsonl")
                   Record.Symbolic_link;
                 Record.file_content ~source:head
                   (path_of "d.test-vectors.jsonl")
                   Record.Symbolic_link;
               ]
             ())
      in
      check_bool "duplicate Symbolic_link produces invalid-vector-file" true
        (List.exists
           (fun f ->
             String.equal (finding_class_str f) "invalid-vector-file"
             && String.equal (finding_subject_str f) "d.test-vectors.jsonl")
           sym_dup_raw);
      let term_obj = make_decl_obj Kw.Term "d#tm" "A term." in
      let term_raw, _ =
        unwrap_ok "unlabelled term item decodes and produces invalid-form"
          (run_ok
             ~declared_items:
               (valid_decls
               @ [
                   Sr.Declared_item.to_json
                     (make_decl_record ~design:(text_of "d", d_id) term_obj);
                 ])
             ~retirement:
               (valid_ret
               @ [
                   make_retirement_item ~state:Approval_state.Declined
                     ~deprecated:true ~in_force:false term_obj;
                 ])
             ~file_contents:
               [
                 Record.file_content ~source:head
                   (path_of "d.test-vectors.jsonl")
                   (Record.Found (vector_line "#tm@v1"));
               ]
             ())
      in
      check_bool "pinning unlabelled term gives invalid-form" true
        (List.exists
           (fun f -> String.equal (finding_class_str f) "invalid-form")
           term_raw);
      let multi_intents =
        unwrap_ok "read_intents_node sorts and deduplicates multi-tree intents"
          (run_read_intents
             ~binding:
               (vector_files_of
                  [
                    ("d", "z.test-vectors.jsonl"); ("a", "a.test-vectors.jsonl");
                  ])
             ~trees:[ head; base; head ]
             ~tree_paths:
               [
                 make_tree_path_json ~tree:"head" "z.test-vectors.jsonl";
                 make_tree_path_json ~tree:"head" "a.test-vectors.jsonl";
                 make_tree_path_json ~tree:"base" "z.test-vectors.jsonl";
                 make_tree_path_json ~tree:"other" "a.test-vectors.jsonl";
               ]
             ~declared_items:
               (List.map Sr.Declared_item.to_json
                  [
                    make_decl_record ~tree:"head" d_obj;
                    make_decl_record ~tree:"head"
                      (make_decl_obj ~label:"v1" Kw.Design "a" "A.");
                    make_decl_record ~tree:"base" d_obj;
                    make_decl_record ~tree:"other"
                      (make_decl_obj ~label:"v1" Kw.Design "a" "A.");
                  ]))
      in
      check_strings "read_intents sorted by source then path and deduplicated"
        [
          "base:z.test-vectors.jsonl";
          "head:a.test-vectors.jsonl";
          "head:z.test-vectors.jsonl";
        ]
        (List.map
           (fun (s, p) ->
             Text.encode (Slot_name.to_text s)
             ^ ":"
             ^ Text.encode (Path.to_text p))
           multi_intents);
      let empty_ri =
        unwrap_ok "read_intents_node with empty trees emits nothing"
          (run_read_intents ~binding:vf ~trees:[] ~tree_paths:valid_paths
             ~declared_items:valid_decls)
      in
      check_int "empty trees read_intents is empty" 0 (List.length empty_ri);
      assert_invalid_input
        "read_intents_node with empty trees still rejects bad input"
        (run_read_intents ~binding:vf ~trees:[]
           ~tree_paths:[ jobj [ ("tree", jstr "head") ] ]
           ~declared_items:valid_decls);
      assert_invalid_input "conflicting kept file-contents bytes"
        (run_ok
           ~file_contents:
             [
               valid_fc;
               Record.file_content ~source:head
                 (path_of "d.test-vectors.jsonl")
                 (Record.Found (vector_line "#q@v2"));
             ]
           ());
      assert_invalid_input "conflicting kept file-contents valid vs invalid"
        (run_ok
           ~file_contents:
             [
               valid_fc;
               Record.file_content ~source:head
                 (path_of "d.test-vectors.jsonl")
                 Record.Symbolic_link;
             ]
           ());
      assert_invalid_input "conflicting kept file-contents found vs No_file"
        (run_ok
           ~file_contents:
             [
               valid_fc;
               Record.file_content ~source:head
                 (path_of "d.test-vectors.jsonl")
                 Record.No_file;
             ]
           ());
      assert_invalid_input
        "conflicting kept file-contents symlink vs not-regular"
        (run_ok
           ~file_contents:
             [
               Record.file_content ~source:head
                 (path_of "d.test-vectors.jsonl")
                 Record.Symbolic_link;
               Record.file_content ~source:head
                 (path_of "d.test-vectors.jsonl")
                 Record.Not_a_regular_file;
             ]
           ());
      assert_invalid_input "empty trees still rejects malformed tree-paths"
        (run_ok ~trees:[] ~tree_paths:[ jobj [ ("tree", jstr "head") ] ] ());
      let empty_out, _ =
        unwrap_ok "empty trees valid run emits nothing" (run_ok ~trees:[] ())
      in
      check_int "empty trees emits zero findings" 0 (List.length empty_out);
      let not_run_raw, _ =
        unwrap_ok "not-run outcome emits unverified-vector"
          (run_ok
             ~test_outcomes:
               (Some
                  [
                    valid_ev;
                    make_test_outcome_json ~tree:"head" ~test_id:"t.ml#1"
                      ~path:"t.ml" ~outcome:"not run" ~ambiguous:true ();
                  ])
             ())
      in
      check_bool "not-run triggers unverified-vector" true
        (List.exists
           (fun f -> String.equal (finding_class_str f) "unverified-vector")
           not_run_raw);
      let no_ev_raw, _ =
        unwrap_ok "has-evidence false suppresses unverified-vector"
          (run_ok
             ~test_outcomes:
               (Some
                  [
                    make_evidence_json ~tree:"head" ~has_evidence:false
                      ~import_count:0;
                    make_test_outcome_json ~tree:"head" ~test_id:"t.ml#1"
                      ~path:"t.ml" ~outcome:"failed" ();
                  ])
             ())
      in
      check_bool "has-evidence false emits no unverified-vector" false
        (List.exists
           (fun f -> String.equal (finding_class_str f) "unverified-vector")
           no_ev_raw);
      assert_invalid_input "missing retirement item record"
        (run_ok ~retirement:(List.tl valid_ret) ());
      assert_invalid_input "duplicate test-id in slot"
        (run_ok ~tests:[ valid_test; valid_test ] ());
      assert_invalid_input "edge naming unknown test-id"
        (run_ok
           ~edges:
             [
               make_verifies_edge ~file:"t.ml" ~line:2 ~fits:true
                 ~target_name:"d#q"
                 ~source:(Sr.Edge.Test (text_of "t.ml#99"))
                 ~cited:
                   (Sr.Edge.Cited_declared { id = q_id; item_kind = Kw.Schema })
                 ();
             ]
           ());
      assert_invalid_input "test-outcomes naming unknown test-id"
        (run_ok
           ~test_outcomes:
             (Some
                [
                  valid_ev;
                  make_test_outcome_json ~tree:"head" ~test_id:"t.ml#99"
                    ~path:"t.ml" ~outcome:"passed" ();
                ])
           ());
      assert_invalid_input "conflicting test-outcomes test records"
        (run_ok
           ~test_outcomes:
             (Some
                [
                  valid_ev;
                  valid_out;
                  make_test_outcome_json ~tree:"head" ~test_id:"t.ml#1"
                    ~path:"t.ml" ~outcome:"failed" ();
                ])
           ());
      assert_invalid_input "conflicting test-outcomes evidence records"
        (run_ok
           ~test_outcomes:
             (Some
                [
                  valid_ev;
                  make_evidence_json ~tree:"head" ~has_evidence:false
                    ~import_count:0;
                ])
           ());
      assert_missing_part "owner missing file-content record"
        (run_ok ~file_contents:[] ());
      assert_missing_part "owner No_file file-content record"
        (run_ok
           ~file_contents:
             [
               Record.file_content ~source:head
                 (path_of "d.test-vectors.jsonl")
                 Record.No_file;
             ]
           ());
      assert_invalid_input "read_intents_node rejects bad tree-paths"
        (run_read_intents ~binding:vf ~trees:[ head ]
           ~tree_paths:[ jobj [ ("tree", jstr "head") ] ]
           ~declared_items:valid_decls);
      assert_invalid_input "read_intents_node rejects bad declared-items"
        (run_read_intents ~binding:vf ~trees:[ head ] ~tree_paths:valid_paths
           ~declared_items:[ jobj [ ("tree", jstr "head") ] ]);
      assert_invalid_input "read_intents_node rejects bad record on other slot"
        (run_read_intents ~binding:vf ~trees:[ head ]
           ~tree_paths:(make_tree_path_json ~tree:"other" "/bad" :: valid_paths)
           ~declared_items:valid_decls);
      (match Vectors_node.read_intents_node vf ~trees:[ head ] with
      | Node.Transform (module N) ->
          let st = unwrap_ok "init read_intents" (N.init ()) in
          assert_invalid_input "read_intents_node rejects unexpected stream"
            (N.on_record st ~stream:(stream_of "edges")
               (Record.json (jobj []))
               ~emit:(fun _ _ -> ()));
          assert_invalid_input "read_intents_node rejects non-Json record"
            (N.on_record st ~stream:(stream_of "tree-paths")
               (Record.read_intent ~source:head (path_of "a.md"))
               ~emit:(fun _ _ -> ()))
      | _ -> Alcotest.fail "read_intents_node must be Transform");
      (match Vectors_node.node vf ~historical_paths:None ~trees:[ head ] with
      | Node.Transform (module N) ->
          let st = unwrap_ok "init vectors" (N.init ()) in
          assert_invalid_input "vectors node rejects unexpected stream"
            (N.on_record st ~stream:(stream_of "acks")
               (Record.json (jobj []))
               ~emit:(fun _ _ -> ()));
          assert_invalid_input
            "vectors node rejects non-File_content on file-contents"
            (N.on_record st
               ~stream:(stream_of "file-contents")
               (Record.json (jobj []))
               ~emit:(fun _ _ -> ()));
          assert_invalid_input "vectors node rejects non-Json on tree-paths"
            (N.on_record st ~stream:(stream_of "tree-paths") valid_fc
               ~emit:(fun _ _ -> ()))
      | _ -> Alcotest.fail "vectors node must be Transform");
      let multi_raw = ref [] in
      let multi_g =
        unwrap_ok "multi-tree atomicity graph"
          (Graph.make
             ~streams:
               [
                 (stream_of "tree-paths", Stream_kind.Json_value);
                 (stream_of "declared-items", Stream_kind.Json_value);
                 (stream_of "edges", Stream_kind.Json_value);
                 (stream_of "tests", Stream_kind.Json_value);
                 (stream_of "retirement", Stream_kind.Json_value);
                 (stream_of "file-contents", Stream_kind.File_content);
                 (stream_of "raw-findings", Stream_kind.Finding);
               ]
             ~sources:
               [
                 stream_of "tree-paths";
                 stream_of "declared-items";
                 stream_of "edges";
                 stream_of "tests";
                 stream_of "retirement";
                 stream_of "file-contents";
               ]
             [
               Vectors_node.node vf ~historical_paths:None ~trees:[ base; head ];
               collector_node ~name:"collect-raw"
                 ~inputs:[ stream_of "raw-findings" ]
                 multi_raw;
             ])
      in
      let res =
        Posix_run.run multi_g
          ~sources:
            [
              ( stream_of "tree-paths",
                [
                  make_tree_path_json ~tree:"base" "orphan.test-vectors.jsonl";
                  make_tree_path_json ~tree:"head" "d.test-vectors.jsonl";
                ] );
              ( stream_of "declared-items",
                [
                  Sr.Declared_item.to_json (make_decl_record ~tree:"head" d_obj);
                ] );
              (stream_of "edges", []);
              (stream_of "tests", []);
              ( stream_of "retirement",
                [ make_retirement_item ~tree:"head" ~in_force:true d_obj ] );
              (stream_of "file-contents", []);
            ]
          ~slots:[] ~store:None
      in
      assert_missing_part "second slot Missing_part fails whole run" res;
      check_int "fault emits zero findings for earlier valid slot" 0
        (List.length !multi_raw))

(* @verifies vectors#{give-vector-files@r1, give-vector-file-findings@r1, give-form-pin-findings@r1, give-retired-form-findings@r1, give-unverified-vector-findings@r1}
   Vectors_node.read_intents_node and Vectors_node.node emit the exact same
   read intents and findings in the exact same order under every permutation of
   their input streams. *)
let prop_vectors_node_permutation =
  let head = Lazy.force head_slot in
  let base = Lazy.force base_slot in
  let d_obj = make_decl_obj ~label:"v1" Kw.Design "d" "Design d." in
  let d_id = Object.content_id d_obj in
  let q1_obj = make_decl_obj ~label:"v2" Kw.Schema "d#q1" "Schema q1." in
  let q2_obj =
    make_decl_obj ~deprecated:true ~label:"v1" Kw.Schema "d#q2" "Schema q2."
  in
  let q3_obj = make_decl_obj ~label:"v1" Kw.Schema "d#q3" "Schema q3." in
  let r_obj = make_decl_obj ~label:"v1" Kw.Req "d#r" "Req r." in
  let vf =
    vector_files_of
      [
        ("d", "docs/d.test-vectors.jsonl");
        ("missing", "docs/m.test-vectors.jsonl");
      ]
  in
  let vec_bytes =
    String.concat ""
      [
        vector_line ~group:"g1" "#q1@v1";
        vector_line ~group:"g2" "#q2@v1";
        vector_line ~group:"g3" "#q3@v1";
        vector_line ~group:"g4" "#r@v1";
        vector_line ~group:"g5" "#nope@v1";
      ]
  in
  let tree_paths =
    [
      make_tree_path_json ~tree:"head" "docs/d.test-vectors.jsonl";
      make_tree_path_json ~tree:"head" "docs/orphan.test-vectors.jsonl";
      make_tree_path_json ~tree:"base" "docs/d.test-vectors.jsonl";
    ]
  in
  let decls =
    List.map Sr.Declared_item.to_json
      [
        make_decl_record ~tree:"head" d_obj;
        make_decl_record ~tree:"head" ~design:(text_of "d", d_id) q1_obj;
        make_decl_record ~tree:"head" ~design:(text_of "d", d_id) q2_obj;
        make_decl_record ~tree:"head" ~design:(text_of "d", d_id) q3_obj;
        make_decl_record ~tree:"head" ~design:(text_of "d", d_id) r_obj;
        make_decl_record ~tree:"base" d_obj;
      ]
  in
  let retirement =
    [
      make_retirement_item ~tree:"head" ~in_force:true d_obj;
      make_retirement_item ~tree:"head" ~in_force:true q1_obj;
      make_retirement_item ~tree:"head" ~in_force:false q2_obj;
      make_retirement_item ~tree:"head" ~in_force:true q3_obj;
      make_retirement_item ~tree:"head" ~in_force:true r_obj;
      make_retirement_item ~tree:"base" ~in_force:true d_obj;
    ]
  in
  let tests =
    [
      make_test_record ~tree:"head" ~file:"t.ml" ~idx:1 ~name:"t1" ();
      make_test_record ~tree:"head" ~file:"t.ml" ~idx:2 ~name:"t2" ();
    ]
  in
  let edges =
    [
      make_verifies_edge ~tree:"head" ~file:"t.ml" ~line:1 ~fits:true
        ~target_name:"d#q3"
        ~source:(Sr.Edge.Test (text_of "t.ml#1"))
        ~cited:
          (Sr.Edge.Cited_declared
             { id = Object.content_id q3_obj; item_kind = Kw.Schema })
        ();
      make_verifies_edge ~tree:"head" ~file:"t.ml" ~line:2 ~fits:true
        ~target_name:"d#q1"
        ~source:(Sr.Edge.Test (text_of "t.ml#2"))
        ~cited:
          (Sr.Edge.Cited_declared
             { id = Object.content_id q1_obj; item_kind = Kw.Schema })
        ();
    ]
  in
  let test_outcomes =
    [
      make_evidence_json ~tree:"head" ~has_evidence:true ~import_count:1;
      make_test_outcome_json ~tree:"head" ~test_id:"t.ml#1" ~path:"t.ml"
        ~outcome:"passed" ();
      make_test_outcome_json ~tree:"head" ~test_id:"t.ml#2" ~path:"t.ml"
        ~outcome:"failed" ();
      make_evidence_json ~tree:"base" ~has_evidence:false ~import_count:0;
    ]
  in
  let file_contents =
    [
      Record.file_content ~source:head
        (path_of "docs/d.test-vectors.jsonl")
        (Record.Found vec_bytes);
      Record.file_content ~source:base
        (path_of "docs/d.test-vectors.jsonl")
        (Record.Found "");
    ]
  in
  let ref_intents =
    unwrap_ok "ref intents"
      (run_read_intents ~binding:vf ~trees:[ head; base ] ~tree_paths
         ~declared_items:decls)
  in
  let ref_raw, _ =
    unwrap_ok "ref vectors"
      (run_vectors_direct ~binding:vf ~trees:[ head; base ] ~tree_paths
         ~declared_items:decls ~edges ~tests ~retirement ~file_contents
         ~test_outcomes:(Some test_outcomes) ())
  in
  let gen =
    Gen.map
      (fun (((tp, dl), (ed, ts)), ((rt, fc), to_)) ->
        (tp, dl, ed, ts, rt, fc, to_))
      (Gen.pair
         (Gen.pair
            (Gen.pair (gen_permutation tree_paths) (gen_permutation decls))
            (Gen.pair (gen_permutation edges) (gen_permutation tests)))
         (Gen.pair
            (Gen.pair
               (gen_permutation retirement)
               (gen_permutation file_contents))
            (gen_permutation test_outcomes)))
  in
  property ~count:100 ~name:"Vectors_node input permutation order independence"
    ~print:(fun _ -> "permuted dataflow records")
    gen
    (fun (tp, dl, ed, ts, rt, fc, to_) ->
      match
        ( run_read_intents ~binding:vf ~trees:[ head; base ] ~tree_paths:tp
            ~declared_items:dl,
          run_vectors_direct ~binding:vf ~trees:[ head; base ] ~tree_paths:tp
            ~declared_items:dl ~edges:ed ~tests:ts ~retirement:rt
            ~file_contents:fc ~test_outcomes:(Some to_) () )
      with
      | Ok intents, Ok (raw, _) ->
          List.equal
            (fun (s1, p1) (s2, p2) -> Slot_name.equal s1 s2 && Path.equal p1 p2)
            intents ref_intents
          && List.equal Finding_parts.equal raw ref_raw
      | _ -> false)

let markdown_analysis files =
  extract_tree ~binding:(binding_of [ "gh" ])
    ~readers:
      (unwrap_ok "file-readers" (Fr.make [ (Fr.Markdown, [ text_of "*.md" ]) ]))
    (List.map (fun (p, b) -> (path_of p, b)) files)

let markdown_items files = items_of_tree (markdown_analysis files)

let run_markdown_tree ~binding files =
  let head = Lazy.force head_slot in
  let analysis = markdown_analysis files in
  let decls = Sr.Declared_item.of_tree ~tree:head analysis in
  let retirement =
    List.map
      (fun (d : Sr.Declared_item.t) ->
        Retirement.Record.to_json
          (Retirement.Record.Item
             {
               tree = "head";
               content_id = d.content_id;
               kind = d.kind;
               name = d.name;
               state = Approval_state.Approved;
               deprecated = d.deprecated;
               in_force = true;
             }))
      decls
  in
  run_vectors_pipeline ~binding ~trees:[ head ]
    ~tree_paths:
      (List.map (fun (p, _) -> make_tree_path_json ~tree:"head" p) files)
    ~declared_items:(List.map Sr.Declared_item.to_json decls)
    ~edges:[] ~tests:[] ~retirement
    ~slots:
      [
        ( head,
          slot_of_file_map
            (List.map (fun (p, b) -> (path_of p, Record.Found b)) files) );
      ]
    ()

(* @verifies vectors#{give-vector-files@r1, give-vector-file-findings@r1}
   Only a design or a top-level specification that is the only item of the
   shared set with its name owns a vector file: a specification nested in
   another specification, a multi-segment specification in a design, a
   specification in an unowned full-name specification, an item that is not a
   slug owner, and a design outside the shared set own none, in Bindings and in
   the Dataflow nodes. *)
let test_slug_owner_eligibility =
  case "only designs and top-level specifications own vector files" (fun () ->
      let owners_of items target =
        List.map
          (fun (i, _) -> Text.encode (items : Item.t array).(i).name)
          (Bindings.owners items
             (vector_files_of [ (target, "v.test-vectors.jsonl") ])
             ~paths:[ path_of "v.test-vectors.jsonl" ])
      in
      check_strings "a slug requirement with no container shares the name" []
        (owners_of [| make_item Kw.Design "s"; make_item Kw.Req "s" |] "s");
      check_strings "a requirement held by a specification is not shared"
        [ "s" ]
        (owners_of
           [|
             make_item Kw.Design "s"; make_item ~specification:"t" Kw.Req "s";
           |]
           "s");
      check_strings "a requirement held by a design is not shared" [ "s" ]
        (owners_of
           [| make_item Kw.Design "s"; make_item ~design:"d" Kw.Req "s" |]
           "s");
      check_strings "a design with a full name is shared" [ "x#y" ]
        (owners_of [| make_item Kw.Design "x#y" |] "x#y");
      check_strings "a decision with a full name is shared" []
        (owners_of
           [| make_item Kw.Design "x#y"; make_item Kw.Decision "x#y" |]
           "x#y");
      Alcotest.(check (list (option int)))
        "a specification does not hold an item of its design outside it"
        [ None ]
        (List.map
           (fun (p : Form_pins.pin) -> p.resolved)
           (Form_pins.resolve
              [|
                make_item Kw.Design "d";
                make_item ~design:"d" Kw.Spec "d#s";
                make_item ~design:"d" ~label:"v1" Kw.Schema "d#q";
              |]
              [
                ( 1,
                  Vector_file.read
                    (path_of "d.s.test-vectors.jsonl")
                    (Some (vector_line "#q@v1")) );
              ]));
      let owner_names (items : Item.t array) binding paths =
        List.map
          (fun (i, _) -> Text.encode items.(i).name)
          (Bindings.owners items binding ~paths:(List.map path_of paths))
      in
      let vf = vector_files_of [ ("s", "s.test-vectors.jsonl") ] in
      let paths = [ "s.test-vectors.jsonl" ] in
      check_strings "a top-level specification owns its file" [ "s" ]
        (owner_names [| make_item Kw.Spec "s" |] vf paths);
      check_strings "a specification that is not a slug owner owns nothing" []
        (owner_names [| make_item ~slug_owner:false Kw.Spec "s" |] vf paths);
      check_strings "a requirement marked as a slug owner owns nothing" []
        (owner_names [| make_item ~slug_owner:true Kw.Req "s" |] vf paths);
      check_strings "a design owns its file when it is alone" [ "s" ]
        (owner_names [| make_item Kw.Design "s" |] vf paths);
      check_strings
        "a design outside the shared set owns nothing beside a shared decision"
        []
        (owner_names
           [|
             make_item ~specification:"t" Kw.Design "s";
             make_item Kw.Decision "s";
           |]
           vf paths);
      let cases =
        [
          ( "a specification nested in a specification",
            [ ("s.md", "# S1\n@spec s1@v1\n\n## S2\n@spec s2@v1\n") ],
            "s2",
            Some "s1" );
          ( "a multi-segment specification in a design",
            [ ("d.md", "# D\n@design d@v1\n\n## AB\n@spec a/b@v1\n") ],
            "a/b",
            Some "d" );
          ( "a specification in an unowned full-name specification",
            [ ("g.md", "# G\n@spec ghost#s1@v1\n\n## S2\n@spec s2@v1\n") ],
            "s2",
            None );
        ]
      in
      List.iter
        (fun (label, md, inner, outer) ->
          let bound =
            (inner, "x.test-vectors.jsonl")
            :: Option.fold ~none:[]
                 ~some:(fun o -> [ (o, "y.test-vectors.jsonl") ])
                 outer
          in
          let binding = vector_files_of bound in
          let files =
            md @ List.map (fun (_, p) -> (p, vector_line "#q@v1")) bound
          in
          let items = markdown_items files in
          let inner_item =
            List.find
              (fun (it : Item.t) -> String.equal (Text.encode it.name) inner)
              (Array.to_list items)
          in
          check_bool
            (label ^ ": the item is a specification")
            true
            (inner_item.kind = Kw.Spec);
          check_bool
            (label ^ ": the item is not a slug owner")
            false inner_item.slug_owner;
          check_bool
            (label ^ ": the item has a slug name")
            true
            (Sinter_identifiers.Slug_form.is_slug inner);
          let paths = List.map fst files in
          check_strings (label ^ ": owners") (Option.to_list outer)
            (owner_names items binding paths);
          let expected =
            [
              "invalid-vector-file|x.test-vectors.jsonl|file:x.test-vectors.jsonl";
            ]
          in
          check_strings (label ^ ": findings") expected
            (List.map finding_summary
               (Bindings.findings ~tree:(Lazy.force head_slot) items binding
                  ~paths:(List.map path_of paths) ~files:[]));
          let intents, raw, _ =
            unwrap_ok (label ^ ": Dataflow run")
              (run_markdown_tree ~binding files)
          in
          check_strings (label ^ ": read intents")
            (List.map (fun _ -> "y.test-vectors.jsonl") (Option.to_list outer))
            (List.map (fun (_, p) -> Text.encode (Path.to_text p)) intents);
          check_strings
            (label ^ ": Dataflow findings")
            expected
            (List.filter
               (fun s -> not (String.starts_with ~prefix:"dangling-form" s))
               (List.map finding_summary raw)))
        cases)

type node_fixture = {
  d_obj : Object.t;
  q_obj : Object.t;
  dec_obj : Object.t;
  d_id : Content_id.t;
  q_id : Content_id.t;
  dj : J.t;
  qj : J.t;
  decj : J.t;
  test_json : J.t;
  edge_json : J.t;
  evidence_json : J.t;
  outcome_json : J.t;
}

let node_fixture () =
  let d_obj = make_decl_obj ~label:"v1" Kw.Design "d" "Design d." in
  let d_id = Object.content_id d_obj in
  let q_obj = make_decl_obj ~label:"v1" Kw.Schema "d#q" "Schema q." in
  let q_id = Object.content_id q_obj in
  let dec_obj = make_decl_obj ~label:"v1" Kw.Decision "dec" "Decision." in
  {
    d_obj;
    q_obj;
    dec_obj;
    d_id;
    q_id;
    dj = Sr.Declared_item.to_json (make_decl_record d_obj);
    qj =
      Sr.Declared_item.to_json
        (make_decl_record ~design:(text_of "d", d_id) q_obj);
    decj = Sr.Declared_item.to_json (make_decl_record dec_obj);
    test_json = make_test_record ~file:"t.ml" ~idx:1 ~name:"t1" ();
    edge_json =
      make_verifies_edge ~file:"t.ml" ~line:1 ~fits:true ~target_name:"d#q"
        ~source:(Sr.Edge.Test (text_of "t.ml#1"))
        ~cited:(Sr.Edge.Cited_declared { id = q_id; item_kind = Kw.Schema })
        ();
    evidence_json =
      make_evidence_json ~tree:"head" ~has_evidence:true ~import_count:1;
    outcome_json =
      make_test_outcome_json ~tree:"head" ~test_id:"t.ml#1" ~path:"t.ml"
        ~outcome:"passed" ();
  }

let run_fixture fx ?declared_items ?(extra_decls = []) ?edges ?tests ?retirement
    ?(extra_retirement = []) ?test_outcomes () =
  let value o d = Option.value o ~default:d in
  run_vectors_direct
    ~binding:(vector_files_of [ ("d", "d.test-vectors.jsonl") ])
    ~trees:[ Lazy.force head_slot ]
    ~tree_paths:[ make_tree_path_json ~tree:"head" "d.test-vectors.jsonl" ]
    ~declared_items:
      (value declared_items [ fx.dj; fx.qj; fx.decj ] @ extra_decls)
    ~edges:(value edges [ fx.edge_json ])
    ~tests:(value tests [ fx.test_json ])
    ~retirement:
      (value retirement
         (List.map
            (make_retirement_item ~in_force:true)
            [ fx.d_obj; fx.q_obj; fx.dec_obj ])
      @ extra_retirement)
    ~file_contents:
      [
        Record.file_content ~source:(Lazy.force head_slot)
          (path_of "d.test-vectors.jsonl")
          (Record.Found (vector_line "#q@v1"));
      ]
    ~test_outcomes:
      (Some (value test_outcomes [ fx.evidence_json; fx.outcome_json ]))
    ()

let raw_classes label result =
  let raw, _ = unwrap_ok label result in
  List.map finding_class_str raw

(* @verifies vectors#{give-retired-form-findings@r1, give-unverified-vector-findings@r1}
   Retirement item records of one slot and content ID combine: the item is in
   force when one of them is in force, and records that differ in the name or
   the approval state end the run. Identical declarations under an in-force
   specification and a deprecated specification run through compute-retirement
   and the vectors node without a fault. *)
let test_retirement_duplicates =
  case "retirement records of one content ID combine by in-force" (fun () ->
      let fx = node_fixture () in
      check_strings "the fixture gives no finding" []
        (raw_classes "fixture" (run_fixture fx ()));
      let ret ?state ~in_force obj =
        make_retirement_item ?state ~in_force obj
      in
      let owner_records =
        [
          [ ret ~in_force:false fx.d_obj; ret ~in_force:true fx.d_obj ];
          [ ret ~in_force:true fx.d_obj; ret ~in_force:false fx.d_obj ];
        ]
      in
      List.iteri
        (fun n records ->
          check_strings
            (Printf.sprintf "owner in force through one record (order %d)" n)
            [ "retired-form" ]
            (raw_classes "owner records"
               (run_fixture fx
                  ~retirement:
                    (records
                    @ [
                        ret ~in_force:false fx.q_obj;
                        ret ~in_force:true fx.dec_obj;
                      ])
                  ())))
        owner_records;
      check_strings "a schema in force through one record is not retired" []
        (raw_classes "schema records"
           (run_fixture fx
              ~extra_retirement:[ ret ~in_force:false fx.q_obj ]
              ()));
      assert_invalid_input "records that differ in the approval state"
        (run_fixture fx
           ~extra_retirement:
             [ ret ~state:Approval_state.Declined ~in_force:true fx.q_obj ]
           ());
      assert_invalid_input "records that differ in the name"
        (run_fixture fx
           ~extra_retirement:
             [
               Retirement.Record.to_json
                 (Retirement.Record.Item
                    {
                      tree = "head";
                      content_id = fx.q_id;
                      kind = Kw.Schema;
                      name = text_of "d#q2";
                      state = Approval_state.Approved;
                      deprecated = false;
                      in_force = true;
                    });
             ]
           ());
      let head = Lazy.force head_slot in
      let files =
        [
          ( "d.md",
            "# D\n\
             @design d@v1\n\n\
             ## S1\n\
             @spec s1@v1\n\n\
             ### Q\n\
             @schema q@v1\n\
             Shape.\n\n\
             ### R\n\
             @req r@v1\n\
             Same text.\n\n\
             ## S2\n\
             @spec s2@v1\n\
             @deprecated\n\n\
             ### R\n\
             @req r@v1\n\
             Same text.\n" );
          ("d.test-vectors.jsonl", vector_line "#q@v1");
        ]
      in
      let analysis = markdown_analysis files in
      let retirement_collected = ref [] in
      let raw_collected = ref [] in
      let binding = vector_files_of [ ("d", "d.test-vectors.jsonl") ] in
      let g =
        unwrap_ok "retirement and vectors graph"
          (Graph.make
             ~streams:
               [
                 (stream_of "tree-paths", Stream_kind.Json_value);
                 (stream_of "declared-items", Stream_kind.Json_value);
                 (stream_of "edges", Stream_kind.Json_value);
                 (stream_of "tests", Stream_kind.Json_value);
                 (stream_of "retirement", Stream_kind.Json_value);
                 (stream_of "read-intents", Stream_kind.Read_intent);
                 (stream_of "file-contents", Stream_kind.File_content);
                 (stream_of "raw-findings", Stream_kind.Finding);
               ]
             ~sources:
               [
                 stream_of "tree-paths";
                 stream_of "declared-items";
                 stream_of "edges";
                 stream_of "tests";
               ]
             [
               Retirement_node.node ~trees:[ head ];
               Vectors_node.read_intents_node binding ~trees:[ head ];
               vector_byte_reader_node ();
               Vectors_node.node binding ~historical_paths:None ~trees:[ head ];
               collector_node ~name:"collect-retirement"
                 ~inputs:[ stream_of "retirement" ]
                 retirement_collected;
               collector_node ~name:"collect-raw"
                 ~inputs:[ stream_of "raw-findings" ]
                 raw_collected;
               pass_through_findings_node ();
             ])
      in
      let _ =
        unwrap_ok "compute-retirement and vectors run"
          (Posix_run.run g
             ~sources:
               [
                 ( stream_of "tree-paths",
                   List.map
                     (fun (p, _) -> make_tree_path_json ~tree:"head" p)
                     files );
                 ( stream_of "declared-items",
                   List.map Sr.Declared_item.to_json
                     (Sr.Declared_item.of_tree ~tree:head analysis) );
                 ( stream_of "edges",
                   List.map Sr.Edge.to_json
                     (Sr.Edge.of_tree ~tree:head analysis) );
                 (stream_of "tests", []);
               ]
             ~slots:
               [
                 ( head,
                   slot_of_file_map
                     (List.map
                        (fun (p, b) -> (path_of p, Record.Found b))
                        files) );
               ]
             ~store:None)
      in
      let r_in_force =
        List.filter_map
          (fun (_, record) ->
            match record with
            | Record.Json json -> (
                match Retirement.Record.of_json json with
                | Some (Retirement.Record.Item { name; in_force; _ })
                  when String.equal (Text.encode name) "d#r" ->
                    Some in_force
                | _ -> None)
            | _ -> None)
          !retirement_collected
      in
      Alcotest.(check (list bool))
        "compute-retirement gives two records of d#r that differ in in-force"
        [ false; true ]
        (List.sort Bool.compare r_in_force);
      check_strings "the vectors node gives no finding" []
        (List.map
           (fun (_, record) ->
             match record with
             | Record.Finding f -> finding_summary f
             | _ -> "not a finding")
           !raw_collected))

(* @verifies vectors#{give-form-pin-findings@r1, give-retired-form-findings@r1}
   Form_pins.findings and Form_pins.retired_findings hold each finding once
   when the pins hold one vector line twice. *)
let test_duplicate_pins =
  case "duplicate pins give each form finding once" (fun () ->
      let tree = Lazy.force head_slot in
      let items =
        [|
          make_item Kw.Design "d";
          make_item ~design:"d" ~label:"v2" Kw.Schema "d#q";
          make_item ~design:"d" ~in_force:false Kw.Schema "d#r";
        |]
      in
      let vf =
        Vector_file.read
          (path_of "d.test-vectors.jsonl")
          (Some
             (vector_line ~group:"a" "#q@v1"
             ^ vector_line ~group:"b" "#r@v1"
             ^ vector_line ~group:"c" "#zz@v1"))
      in
      let once = Form_pins.resolve items [ (0, vf) ] in
      let summaries findings = List.map finding_summary findings in
      let expected = summaries (Form_pins.findings ~tree items once) in
      check_strings "one suspect-form and one dangling-form"
        [ "dangling-form"; "suspect-form" ]
        (List.map (fun s -> List.hd (String.split_on_char '|' s)) expected);
      let expected_retired =
        summaries
          (Form_pins.retired_findings ~tree items
             ~historical:(fun _ -> false)
             once)
      in
      check_int "one retired-form" 1 (List.length expected_retired);
      List.iter
        (fun (label, pins) ->
          check_strings
            (label ^ ": form findings")
            expected
            (summaries (Form_pins.findings ~tree items pins));
          check_strings
            (label ^ ": retired findings")
            expected_retired
            (summaries
               (Form_pins.retired_findings ~tree items
                  ~historical:(fun _ -> false)
                  pins)))
        [
          ("pins twice", once @ once);
          ("one file twice", Form_pins.resolve items [ (0, vf); (0, vf) ]);
        ])

(* @verifies vectors#give-form-pin-findings@r1
   Vector_file.read reads a vector file of 50000 lines into one pin for each
   line, with the form slice of the last line at column 10 of that line. *)
let test_large_vector_file =
  case "a vector file of 50000 lines reads into 50000 pins" (fun () ->
      let n = 50_000 in
      let path = path_of "big.test-vectors.jsonl" in
      let bytes =
        String.concat ""
          (List.init n (fun i -> vector_line ~input:(string_of_int i) "#q@v1"))
      in
      match (Vector_file.read path (Some bytes)).content with
      | Vector_file.Vector_set { lines; pins } ->
          check_int "lines" n lines;
          check_int "pins" n (List.length pins);
          let (last : Vector_file.pin) = List.nth pins (n - 1) in
          check_int "last line" n last.line;
          check_string "last subject"
            (Printf.sprintf "big.test-vectors.jsonl@L%dC10" n)
            (Text.encode (Subject.to_text last.subject))
      | Vector_file.Not_a_vector_set -> Alcotest.fail "expected a vector set")

(* @verifies vectors#{give-form-pin-findings@r1, give-retired-form-findings@r1, give-unverified-vector-findings@r1}
   Form_pins.findings, Form_pins.retired_findings, and Coverage.findings raise
   Invalid_argument when the name or the label of an item makes a subject or a
   message that is not valid. *)
let test_item_preconditions =
  case "item names and labels that make no finding raise Invalid_argument"
    (fun () ->
      let tree = Lazy.force head_slot in
      let pins_of items =
        Form_pins.resolve items
          [
            ( 0,
              Vector_file.read
                (path_of "d.test-vectors.jsonl")
                (Some (vector_line "#q@v1")) );
          ]
      in
      let req_items =
        [| make_item Kw.Design "d\r"; make_item ~design:"d\r" Kw.Req "d\r#q" |]
      in
      assert_invalid_arg "invalid-form message with a carriage return"
        (fun () -> Form_pins.findings ~tree req_items (pins_of req_items));
      let label_items =
        [|
          make_item Kw.Design "d";
          make_item ~design:"d" ~label:"v\r2" Kw.Schema "d#q";
        |]
      in
      assert_invalid_arg "suspect-form message with a carriage return"
        (fun () -> Form_pins.findings ~tree label_items (pins_of label_items));
      let retired_items =
        [|
          make_item Kw.Design "d\r";
          make_item ~design:"d\r" ~in_force:false Kw.Schema "d\r#q";
        |]
      in
      assert_invalid_arg "retired-form message with a carriage return"
        (fun () ->
          Form_pins.retired_findings ~tree retired_items
            ~historical:(fun _ -> false)
            (pins_of retired_items));
      let schema_items =
        [|
          make_item Kw.Design "d\n"; make_item ~design:"d\n" Kw.Schema "d\n#q";
        |]
      in
      let pins = pins_of schema_items in
      check_bool "the pin resolves" true
        (List.for_all (fun (p : Form_pins.pin) -> p.resolved = Some 1) pins);
      assert_invalid_arg "unverified-vector subject with a line feed" (fun () ->
          Coverage.findings ~tree ~has_evidence:true schema_items pins
            ~outcomes:[||] []))

let pos line column = jobj [ ("line", jint line); ("column", jint column) ]
let slice_json from upto = jobj [ ("from", jint from); ("to", jint upto) ]

let source_json ?(files = [ ("bound", String.make 64 '0') ]) ?(narrowing = [])
    ?(results = []) () =
  jobj
    [
      ( "files",
        jarr
          (List.map
             (fun (reading, hash) ->
               jobj [ ("hash", jstr hash); ("reading", jstr reading) ])
             files) );
      ("narrowing", jarr narrowing);
      ("outcome", jstr "passed");
      ("results", jarr results);
    ]

let triple_json ?(report = 1) ?(result = 1) () =
  jobj
    [
      ("report", jint report);
      ("result", jint result);
      ("test-id", jstr "t.ml#1");
    ]

let result_json ?(number = 1) ?(report = String.make 64 'a') ?(n = 1)
    ?(status = "pass") () =
  jobj
    [
      ("report-number", jint number);
      ("report", jstr report);
      ("n", jint n);
      ("name", jstr "t1");
      ("status", jstr status);
    ]

(* @verifies vectors#{give-vector-files@r1, give-unverified-vector-findings@r1}
   The vectors node accepts every valid form of the records of declared-items,
   edges, tests, and test-outcomes, and ends the run with Invalid_input for a
   record that breaks one rule of its stream, for a content hash that is not
   the content hash of the object, and for an edge whose source is a test that
   the slot does not have. *)
let test_stream_records =
  case "the vectors node decodes stream records strictly" (fun () ->
      let fx = node_fixture () in
      let accepts label result = ignore (unwrap_ok label result) in
      let s_obj = make_decl_obj ~label:"v1" Kw.Spec "s" "Spec s." in
      let s_id = Object.content_id s_obj in
      let ds_obj = make_decl_obj ~label:"v1" Kw.Spec "d#s" "Spec d#s." in
      let ds_id = Object.content_id ds_obj in
      let s2_obj = make_decl_obj ~label:"v1" Kw.Spec "s2" "Spec s2." in
      let xs_obj = make_decl_obj ~label:"v1" Kw.Spec "x#s" "Spec x#s." in
      let st_obj = make_decl_obj ~label:"v1" Kw.Spec "s#t" "Spec s#t." in
      let sq_obj = make_decl_obj ~label:"v1" Kw.Schema "s#q2" "Schema s#q2." in
      let dq_obj = make_decl_obj ~label:"v1" Kw.Schema "d#q3" "Schema d#q3." in
      let da_obj = make_decl_obj ~label:"v1" Kw.Atom "d#a" "Atom d#a." in
      let record ?slug_owner ?design ?specification obj =
        Sr.Declared_item.to_json
          (make_decl_record ?slug_owner ?design ?specification obj)
      in
      let sj = record s_obj in
      let dsj = record ~design:(text_of "d", fx.d_id) ds_obj in
      let sqj = record ~specification:(text_of "s", s_id) sq_obj in
      let dqj =
        record
          ~design:(text_of "d", fx.d_id)
          ~specification:(text_of "d#s", ds_id)
          dq_obj
      in
      let real_hash = (Object.content_hash fx.q_obj :> string) in
      let prefix = String.sub real_hash 0 32 in
      check_string "the content ID holds the first 32 hex digits of the hash"
        (Content_id.hex fx.q_id) prefix;
      let flipped =
        String.map
          (fun c -> if Char.equal c '0' then '1' else '0')
          (String.sub real_hash 32 32)
      in
      let ret_extra =
        List.map
          (make_retirement_item ~in_force:true)
          [ s_obj; ds_obj; s2_obj; xs_obj; st_obj; sq_obj; dq_obj; da_obj ]
      in
      let decls label ?(extra = []) json =
        ( label,
          run_fixture fx ~declared_items:[ fx.dj; json; fx.decj ]
            ~extra_decls:extra ~extra_retirement:ret_extra () )
      in
      List.iter
        (fun (label, result) -> accepts label result)
        [
          ( "a top-level specification, a nested specification, a design-held \
             specification, and items held by designs and specifications",
            run_fixture fx
              ~extra_decls:
                [
                  sj;
                  record ~slug_owner:false s2_obj;
                  dsj;
                  sqj;
                  dqj;
                  record ~design:(text_of "d", fx.d_id) da_obj;
                ]
              ~extra_retirement:ret_extra () );
          decls "a declaration span of no characters"
            (set_member "declaration-span" (slice_json 3 3) fx.qj);
        ];
      List.iter
        (fun (label, result) -> assert_invalid_input label result)
        [
          decls "a content hash of another object"
            (set_member "content-hash"
               (jstr (Object.content_hash fx.d_obj :> string))
               fx.qj);
          decls "a content hash whose first 32 hex digits are the content ID"
            (set_member "content-hash" (jstr (prefix ^ flipped)) fx.qj);
          decls "an object that is not canonical"
            (set_member "object" (jint 1) fx.qj);
          decls "an object that is not a declared item"
            (set_member "object"
               (Object.json (unwrap_some "name" (Object.name (text_of "d#q"))))
               fx.qj);
          decls "a content ID of another object"
            (set_member "content-id"
               (jstr (Content_id.to_string (Object.content_id dq_obj)))
               fx.qj);
          decls "a kind that differs from the object"
            (set_member "kind" (jstr "req") fx.qj);
          decls "a name that differs from the object"
            (set_member "name" (jstr "d#q2") fx.qj);
          decls "a deprecation that differs from the object"
            (set_member "deprecated" (jbool true) fx.qj);
          decls "a schema that is a slug owner"
            (set_member "slug-owner" (jbool true) fx.qj);
          ( "a design that is not a slug owner",
            run_fixture fx
              ~declared_items:
                [ set_member "slug-owner" (jbool false) fx.dj; fx.qj; fx.decj ]
              ~extra_retirement:ret_extra () );
          decls "a design-held specification that is a slug owner"
            ~extra:[ set_member "slug-owner" (jbool true) dsj ]
            fx.qj;
          decls "a full-name specification that is a slug owner"
            ~extra:
              [
                set_member "slug-owner" (jbool true)
                  (record ~slug_owner:false xs_obj);
              ]
            fx.qj;
          decls "a declaration span that ends before it starts"
            (set_member "declaration-span" (slice_json 3 2) fx.qj);
          decls "a declaration span that starts before 0"
            (set_member "declaration-span" (slice_json (-1) 2) fx.qj);
          decls "an end position before the start position"
            (set_member "at" (pos 2 1) fx.qj);
          decls "a design ID that is not a design"
            (set_member "design-id"
               (jstr (Content_id.to_string (Object.content_id fx.dec_obj)))
               fx.qj);
          decls "a design whose name does not start the item name"
            (set_member "design" (jstr "e") fx.qj);
          decls "a specification ID that is not a specification"
            ~extra:
              [
                set_member "specification-id"
                  (jstr (Content_id.to_string fx.d_id))
                  sqj;
              ]
            fx.qj;
          decls "a specification held by a specification"
            ~extra:
              [
                add_member "specification-id"
                  (jstr (Content_id.to_string s_id))
                  (add_member "specification" (jstr "s")
                     (record ~slug_owner:false st_obj));
              ]
            fx.qj;
          decls "a design held by a specification"
            ~extra:
              [
                add_member "specification-id"
                  (jstr (Content_id.to_string s_id))
                  (add_member "specification" (jstr "s") fx.dj);
              ]
            fx.qj;
          decls "a specification of a design that the design does not name"
            ~extra:[ set_member "specification" (jstr "e#s") dqj ]
            fx.qj;
          decls "a top-level specification that does not start the item name"
            ~extra:[ set_member "specification" (jstr "t") sqj ]
            fx.qj;
        ];
      let declared_edge =
        make_verifies_edge ~kind:Citation.Cites ~file:"t.ml" ~line:2 ~fits:true
          ~target_name:"d#q" ~source:(Sr.Edge.Declared fx.d_id)
          ~cited:
            (Sr.Edge.Cited_declared { id = fx.q_id; item_kind = Kw.Schema })
          ()
      in
      let ext_cid =
        Object.content_id
          (unwrap_some "ext" (Object.ext ~external_ref:(text_of "gh/1")))
      in
      let ext_edge test_id =
        Sr.Edge.to_json
          {
            Sr.Edge.tree = Lazy.force head_slot;
            kind = Citation.Verifies;
            file = path_of "t.ml";
            at = { Lines.line = 4; column = 1 };
            after = { Lines.line = 4; column = 12 };
            span = { Text.from = 0; to_ = 11 };
            to_ = ext_cid;
            target_name = None;
            target_label = None;
            fits = false;
            source = Sr.Edge.Test (text_of test_id);
            cited = Sr.Edge.Cited_external (text_of "gh/1");
            subject = subject_of "t.ml@L4C1";
          }
      in
      let edges label json =
        (label, run_fixture fx ~edges:[ fx.edge_json; json ] ())
      in
      let example_edge =
        add_member "source-parent-id"
          (jstr (Content_id.to_string fx.d_id))
          (set_member "source-kind" (jstr "example") declared_edge)
      in
      List.iter
        (fun (label, result) -> accepts label result)
        [
          edges "an edge from a declared item" declared_edge;
          edges "an edge from an example" example_edge;
          edges "an edge with no source"
            (set_member "source-kind" (jstr "none")
               (drop_member "source-id" declared_edge));
          edges "an edge to an external item" (ext_edge "t.ml#1");
          edges "a test edge of another slot with an unknown test"
            (make_verifies_edge ~tree:"other" ~file:"t.ml" ~line:3 ~fits:true
               ~target_name:"d#q"
               ~source:(Sr.Edge.Test (text_of "t.ml#99"))
               ~cited:
                 (Sr.Edge.Cited_declared { id = fx.q_id; item_kind = Kw.Schema })
               ());
        ];
      List.iter
        (fun (label, result) -> assert_invalid_input label result)
        [
          edges "a cites edge from an unknown test"
            (make_verifies_edge ~kind:Citation.Cites ~file:"t.ml" ~line:3
               ~fits:true ~target_name:"d#q"
               ~source:(Sr.Edge.Test (text_of "t.ml#99"))
               ~cited:
                 (Sr.Edge.Cited_declared { id = fx.q_id; item_kind = Kw.Schema })
               ());
          edges "an edge to an external item from an unknown test"
            (ext_edge "t.ml#99");
          edges "an example edge with no parent"
            (drop_member "source-parent-id" example_edge);
          edges "a declared source that is not a content ID"
            (set_member "source-id" (jstr "nope") declared_edge);
          edges "a site source with a source ID"
            (set_member "source-kind" (jstr "site") declared_edge);
          edges "a test source with a parent"
            (add_member "source-parent-id"
               (jstr (Content_id.to_string fx.d_id))
               fx.edge_json);
          edges "an unknown source kind"
            (set_member "source-kind" (jstr "bogus") fx.edge_json);
          edges "a target that is a declared item"
            (set_member "to" (jstr (Content_id.to_string fx.q_id)) fx.edge_json);
          edges "an unknown citation kind"
            (set_member "kind" (jstr "verify") fx.edge_json);
          edges "a subject that is empty"
            (set_member "subject" (jstr "") fx.edge_json);
          edges "a cited item kind that differs from the cited ID"
            (set_member "cited-item-kind" (jstr "req") fx.edge_json);
          edges "a cited item kind that is not a kind"
            (set_member "cited-item-kind" (jstr "bogus") fx.edge_json);
          edges "a cited ID that is not a content ID"
            (set_member "cited-id" (jstr "nope") fx.edge_json);
          edges "an external citation with a cited item kind"
            (add_member "cited-item-kind" (jstr "schema") (ext_edge "t.ml#1"));
          edges "no citation with a cited ID"
            (set_member "cited-kind" (jstr "none")
               (drop_member "cited-item-kind" fx.edge_json));
          edges "an unknown cited kind"
            (set_member "cited-kind" (jstr "bogus") fx.edge_json);
          edges "an end position before the start position"
            (set_member "at" (pos 2 1) fx.edge_json);
        ];
      let tests label json =
        (label, run_fixture fx ~tests:[ fx.test_json; json ] ())
      in
      let second = make_test_record ~file:"t.ml" ~idx:2 ~name:"t2" () in
      let name pieces = set_member "name" (jarr [ jarr pieces ]) second in
      List.iter
        (fun (label, result) -> accepts label result)
        [
          tests "a test suite"
            (make_test_record ~file:"t.ml" ~idx:2 ~kind:Cp.Test_suite ());
          tests "a name with a placeholder"
            (name [ jobj [ ("placeholder", jstr "x") ] ]);
        ];
      List.iter
        (fun (label, result) -> assert_invalid_input label result)
        [
          tests "an empty name" (set_member "name" (jarr []) second);
          tests "a piece with text and a placeholder"
            (name [ jobj [ ("text", jstr "x"); ("placeholder", jstr "y") ] ]);
          tests "a piece with neither text nor a placeholder" (name [ jobj [] ]);
          tests "an unknown test kind" (set_member "kind" (jstr "test") second);
          tests "a code slice that ends before it starts"
            (set_member "code" (slice_json 3 2) second);
          tests "an enclosing suite that is not a string"
            (set_member "enclosing-suites" (jarr [ jint 1 ]) second);
          tests "an end position before the start position"
            (set_member "at" (pos 2 1) second);
        ];
      let outcomes label records =
        (label, run_fixture fx ~test_outcomes:records ())
      in
      let with_source source =
        run_fixture fx
          ~test_outcomes:
            [
              fx.evidence_json;
              set_member "sources" (jarr [ source ]) fx.outcome_json;
            ]
          ()
      in
      let hex_digits =
        String.concat "" (List.init 4 (fun _ -> "0123456789abcdef"))
      in
      List.iter
        (fun (label, result) -> accepts label result)
        ([
           ( "an unreadable file",
             with_source (source_json ~files:[ ("unreadable", hex_digits) ] ())
           );
           ( "a narrowing triple",
             with_source (source_json ~narrowing:[ triple_json () ] ()) );
           outcomes "no evidence"
             [
               make_evidence_json ~tree:"head" ~has_evidence:false
                 ~import_count:0;
             ];
         ]
        @ List.map
            (fun status ->
              ( "a result of status " ^ status,
                with_source (source_json ~results:[ result_json ~status () ] ())
              ))
            [ "pass"; "fail"; "error"; "skip" ]);
      List.iter
        (fun (label, result) -> assert_invalid_input label result)
        [
          ( "an unknown reading",
            with_source (source_json ~files:[ ("bound2", hex_digits) ] ()) );
          ( "a file hash of 63 digits",
            with_source
              (source_json ~files:[ ("bound", String.make 63 '0') ] ()) );
          ( "a file hash with a digit after f",
            with_source
              (source_json ~files:[ ("bound", String.make 64 'g') ] ()) );
          ( "a file hash with upper case digits",
            with_source
              (source_json ~files:[ ("bound", String.make 64 'A') ] ()) );
          ( "a narrowing report of 0",
            with_source (source_json ~narrowing:[ triple_json ~report:0 () ] ())
          );
          ( "a narrowing result of 0",
            with_source (source_json ~narrowing:[ triple_json ~result:0 () ] ())
          );
          ( "a result report number of 0",
            with_source (source_json ~results:[ result_json ~number:0 () ] ())
          );
          ( "a result n of 0",
            with_source (source_json ~results:[ result_json ~n:0 () ] ()) );
          ( "a result report hash in upper case",
            with_source
              (source_json
                 ~results:[ result_json ~report:(String.make 64 'A') () ]
                 ()) );
          ( "an unknown result status",
            with_source
              (source_json ~results:[ result_json ~status:"passed" () ] ()) );
          outcomes "evidence with no import"
            [
              make_evidence_json ~tree:"head" ~has_evidence:true ~import_count:0;
            ];
          outcomes "no evidence with an import"
            [
              make_evidence_json ~tree:"head" ~has_evidence:false
                ~import_count:1;
            ];
        ])

let tests =
  S.covers "vectors" vectors_set vector_groups
  :: S.tests "vectors" vector_groups
  @ [
      test_vector_files_unit;
      prop_vector_files_round_trip;
      prop_vector_files_total;
      test_vector_file_unit;
      prop_vector_file_total_and_slices;
      test_bindings_unit;
      prop_bindings_permutation;
      test_form_pins_unit;
      prop_form_pins_permutation;
      test_coverage_unit;
      prop_coverage_permutation;
      test_vectors_node_descriptors;
      test_all_58_vectors_through_dataflow;
      test_vectors_node_e2e;
      test_vectors_node_faults;
      prop_vectors_node_permutation;
      test_slug_owner_eligibility;
      test_retirement_duplicates;
      test_duplicate_pins;
      test_large_vector_file;
      test_item_preconditions;
      test_stream_records;
    ]
