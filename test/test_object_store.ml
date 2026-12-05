(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings
open Sinter_object_store
module Path = Sinter_paths.Path
module Hash = Sinter_hashes.Hash
module Json = Sinter_json
module Store_fs = Sinter_file_read.Store_fs
module Kw = Sinter_identifiers.Kind_word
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
  | Some slot -> slot
  | None -> Alcotest.failf "invalid slot name: %S" s

let cid_of s =
  match Content_id.of_string s with
  | Some id -> id
  | None -> Alcotest.failf "invalid content ID: %S" s

let opath_of s =
  match Object_path.of_string s with
  | Some p -> p
  | None -> Alcotest.failf "invalid object path: %S" s

let hash_path bytes =
  Object_path.to_path (Object_path.of_hash (Hash.compute bytes))

let req_id = cid_of "req:f6259f147d032738f64394a0796087a3"
let req_id_2 = cid_of "req:0123456789abcdef0123456789abcdef"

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

let ext_obj_v1 ?(revises = []) ?(extra = []) kind =
  let edges =
    match revises with
    | [] -> []
    | targets ->
        let sorted = List.sort Content_id.compare targets in
        [
          ( "edges",
            Json.array
              (List.map
                 (fun t ->
                   S.object_
                     [
                       ("kind", S.string "revises");
                       ("to", S.string (Content_id.to_string t));
                     ])
                 sorted) );
        ]
  in
  let value =
    S.object_ ([ ("kind", S.string kind); ("v", S.integer 1) ] @ edges @ extra)
  in
  match Object.of_json value with
  | Some o -> o
  | None -> Alcotest.failf "ext_obj_v1 failed for %s" kind

let ext_obj_v2 ?(extra = []) kind =
  let value =
    S.object_ ([ ("kind", S.string kind); ("v", S.integer 2) ] @ extra)
  in
  match Object.of_json value with
  | Some o -> o
  | None -> Alcotest.failf "ext_obj_v2 failed for %s" kind

let decode_vector_bytes value =
  match value with
  | Json.String t -> Text.encode t
  | Json.Object [ (k, Json.String hex_t) ]
    when String.equal (Text.encode k) "hex" ->
      Vector_json.of_hex (Text.encode hex_t)
  | other ->
      Alcotest.failf "unexpected content value in vector: %s" (S.print other)

let decode_file_map value =
  List.map
    (fun (k, v) ->
      match Path.of_text k with
      | Ok p -> (p, decode_vector_bytes v)
      | Error _ ->
          Alcotest.failf "invalid path in vector file map: %S" (Text.encode k))
    (S.members value)

let object_store_set = S.read "object-store"

let give_object_path (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let raw_text = S.to_text (S.member "path" vector.input) in
  let raw = Text.encode raw_text in
  let parsed = Object_path.of_string raw in
  (match Path.of_text raw_text with
  | Ok p ->
      Alcotest.(check bool)
        "of_path agrees with of_string" (Option.is_some parsed)
        (Option.is_some (Object_path.of_path p))
  | Error _ ->
      Alcotest.(check bool)
        "invalid path is not an object path" false (Option.is_some parsed));
  (match parsed with
  | Some op ->
      Alcotest.(check string)
        "to_string round-trip" raw (Object_path.to_string op);
      Alcotest.(check string)
        "to_path round-trip" raw
        (path_str (Object_path.to_path op))
  | None -> ());
  {
    S.result = Some (if Option.is_some parsed then "valid" else "invalid");
    values = S.object_ [];
  }

(* @verifies object-store#{object-path-vector@r1, validate-object-paths@r1}
   Each vector gives a text and the expected object-path validity; the test
   fails when Object_path.of_string or Object_path.of_path disagrees. *)
let object_path_vectors =
  S.group object_store_set ~name:"object-paths" ~form:"#object-path-vector@r1"
    give_object_path

let give_store_object_file (vector : Sinter_test_vectors.Test_vector_set.vector)
    =
  let path_text = S.to_text (S.member "path" vector.input) in
  let path =
    match Path.of_text path_text with
    | Ok p -> p
    | Error _ ->
        Alcotest.failf "invalid path in store-object-files: %S"
          (Text.encode path_text)
  in
  let bytes = decode_vector_bytes (S.member "content" vector.input) in
  let stored = Store_file.stored_object path bytes in
  let classified = Store_file.classify path bytes in
  (match (stored, classified) with
  | Some obj, Store_file.Valid o ->
      Alcotest.(check bool)
        "stored_object equals Valid object JSON" true
        (Json.equal obj (Object.json o))
  | Some _, Store_file.Broken { reason = Store_file.Fails_object_kind; _ } -> ()
  | Some _, Store_file.Newer_form _ ->
      Alcotest.fail "store-object-file cannot be Newer_form"
  | Some _, Store_file.Broken _ ->
      Alcotest.fail "store-object-file cannot fail before Fails_object_kind"
  | None, Store_file.Valid _ ->
      Alcotest.fail "non-store-object-file cannot be Valid"
  | None, Store_file.Broken { reason = Store_file.Fails_object_kind; _ } ->
      Alcotest.fail "non-store-object-file cannot fail at Fails_object_kind"
  | None, (Store_file.Newer_form _ | Store_file.Broken _) -> ());
  {
    S.result = Some (if Option.is_some stored then "valid" else "invalid");
    values = S.object_ [];
  }

(* @verifies object-store#{store-object-file-vector@r1, validate-store-object-files@r1}
   Each vector gives a store path, content bytes, and the expected
   store-object-file validity; the test fails when Store_file.stored_object or
   its consistency with Store_file.classify disagrees. *)
let store_object_file_vectors =
  S.group object_store_set ~name:"store-object-files"
    ~form:"#store-object-file-vector@r1" give_store_object_file

let failing_file_path = function
  | Store_file.Valid o -> Object_path.to_path (Object_path.of_object o)
  | Store_file.Newer_form { path; _ } -> path
  | Store_file.Broken { path; _ } -> path

let check_tree_store_report (inv : Tree_store.invalid) =
  let first_newer =
    List.find_map
      (function
        | Store_file.Newer_form { path; _ } -> Some path
        | Store_file.Broken _ | Store_file.Valid _ -> None)
      inv.failing_files
  in
  let first_broken =
    List.find_map
      (function
        | Store_file.Broken { path; reason } -> Some (path, reason)
        | Store_file.Newer_form _ | Store_file.Valid _ -> None)
      inv.failing_files
  in
  match (first_newer, first_broken, inv.disallowed_entries, inv.report) with
  | Some p, _, _, Tree_store.Newer_release_required rp ->
      Alcotest.(check string) "newer report path" (path_str p) (path_str rp)
  | ( None,
      Some (p, r),
      _,
      Tree_store.Broken_store_file { path = rp; reason = rr } ) ->
      Alcotest.(check string) "broken report path" (path_str p) (path_str rp);
      Alcotest.(check bool) "broken report reason" true (r = rr)
  | None, None, e :: _, Tree_store.Disallowed_entry re ->
      Alcotest.(check string) "disallowed report entry" e re
  | _ ->
      Alcotest.fail "Tree_store.invalid report violates priority specification"

let give_tree_store (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let files = decode_file_map (S.member "files" vector.input) in
  let res = Tree_store.of_files files in
  let rev_res = Tree_store.of_files (List.rev files) in
  match (res, rev_res) with
  | Ok store, Ok store_rev ->
      let objs = Store.objects store in
      let objs_rev = Store.objects store_rev in
      Alcotest.(check bool)
        "order-independent valid store" true
        (List.equal Object.equal objs objs_rev);
      let members =
        List.map
          (fun o ->
            let op = Object_path.of_object o in
            Alcotest.(check bool)
              "Store.find finds object" true
              (Option.equal Object.equal (Store.find store op) (Some o));
            Alcotest.(check bool)
              "Store.holds_file holds canonical bytes" true
              (Store.holds_file store op (Object.bytes o));
            (Content_id.to_string (Object.content_id o), Object.json o))
          objs
      in
      {
        S.result = Some "ok";
        values = S.object_ [ ("objects", S.object_ members) ];
      }
  | Error inv, Error inv_rev ->
      Alcotest.(check (list string))
        "no disallowed entries in file-map vector" [] inv.disallowed_entries;
      Alcotest.(check bool)
        "order-independent invalid store" true
        (inv.failing_files = inv_rev.failing_files
        && inv.report = inv_rev.report);
      check_tree_store_report inv;
      let failing_paths = List.map failing_file_path inv.failing_files in
      let sorted_paths = List.sort Path.compare failing_paths in
      Alcotest.(check (list string))
        "failing_files sorted in code point order"
        (List.map path_str sorted_paths)
        (List.map path_str failing_paths);
      let failing_json =
        List.map
          (function
            | Store_file.Newer_form { path; _ } ->
                S.object_
                  [
                    ("newer-form", Json.boolean true);
                    ("path", S.string (path_str path));
                  ]
            | Store_file.Broken { path; _ } ->
                S.object_
                  [
                    ("newer-form", Json.boolean false);
                    ("path", S.string (path_str path));
                  ]
            | Store_file.Valid _ ->
                Alcotest.fail "Valid file appeared in failing_files")
          inv.failing_files
      in
      {
        S.result = Some "failed";
        values = S.object_ [ ("failing", Json.array failing_json) ];
      }
  | _ -> Alcotest.fail "Tree_store.of_files depended on input order"

(* @verifies object-store#{tree-store-vector@r1, give-store-objects@r1}
   Each vector gives a file map and expects either the canonical objects by
   content ID or the sorted failing store files with their newer-form flags;
   the test fails when Tree_store.of_files disagrees or depends on order. *)
let tree_store_vectors =
  S.group object_store_set ~name:"tree-stores" ~form:"#tree-store-vector@r1"
    give_tree_store

let rec flatten_entries prefix entries =
  List.concat_map
    (fun entry ->
      let name = Text.encode (S.to_text (S.member "name" entry)) in
      let mode = Text.encode (S.to_text (S.member "mode" entry)) in
      let kind =
        match Tree_store.entry_kind_of_mode mode with
        | Some k -> k
        | None -> Alcotest.failf "unexpected mode in store-entries: %S" mode
      in
      let byte_path = if prefix = "" then name else prefix ^ "/" ^ name in
      let children =
        match S.member_opt "entries" entry with
        | Some nested -> flatten_entries byte_path (S.elements nested)
        | None -> []
      in
      (byte_path, kind) :: children)
    entries

let give_store_entry (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let flat =
    flatten_entries "" (S.elements (S.member "entries" vector.input))
  in
  let run entries =
    Tree_store.finish
      (List.fold_left
         (fun acc (bp, kind) -> Tree_store.add_entry acc bp kind)
         Tree_store.empty entries)
  in
  match (run flat, run (List.rev flat)) with
  | Ok store, Ok _ ->
      Alcotest.(check int)
        "no files added" 0
        (List.length (Store.objects store));
      { S.result = Some "ok"; values = S.object_ [] }
  | Error inv, Error inv_rev ->
      Alcotest.(check int)
        "no failing files in entry vector" 0
        (List.length inv.failing_files);
      Alcotest.(check (list string))
        "order-independent disallowed entries" inv.disallowed_entries
        inv_rev.disallowed_entries;
      check_tree_store_report inv;
      let failing =
        List.map
          (fun bp -> S.object_ [ ("path", S.string bp) ])
          inv.disallowed_entries
      in
      {
        S.result = Some "failed";
        values = S.object_ [ ("failing", Json.array failing) ];
      }
  | _ -> Alcotest.fail "Tree_store.add_entry depended on input order"

(* @verifies object-store#{store-entry-vector@r1, give-store-objects@r1}
   Each vector gives nested git tree entries and expects either ok or the
   sorted disallowed byte paths; the test fails when Tree_store.add_entry or
   Tree_store.entry_kind_of_mode disagrees. *)
let store_entry_vectors =
  S.group object_store_set ~name:"store-entries" ~form:"#store-entry-vector@r1"
    give_store_entry

let valid_store_of_json value =
  match Tree_store.of_files (decode_file_map value) with
  | Ok store -> store
  | Error _ -> Alcotest.fail "store-checks vector tree must have a valid store"

let check_store_finding_invariants ~tree finding =
  Alcotest.(check bool)
    "finding tree matches slot" true
    (Option.equal Slot_name.equal (Finding_parts.tree finding) (Some tree));
  Alcotest.(check bool)
    "finding has no mark" true
    (Option.is_none (Finding_parts.mark finding));
  Alcotest.(check int)
    "finding has no related messages" 0
    (List.length (Finding_parts.related finding));
  Alcotest.(check bool)
    "finding is not ackable" false
    (Finding_parts.ackable finding);
  Alcotest.(check bool)
    "finding message is non-empty" true
    (String.length
       (Text.encode (Message.to_text (Finding_parts.message finding)))
    > 0)

let finding_to_vector_json finding =
  let base_fields =
    [
      ("class", S.text (Class_slug.to_text (Finding_parts.class_slug finding)));
      ("subject", S.text (Subject.to_text (Finding_parts.subject finding)));
    ]
  in
  let fields =
    match Finding_parts.location finding with
    | None -> base_fields
    | Some (Location.Whole_file p) ->
        ("location", S.object_ [ ("path", S.string (path_str p)) ])
        :: base_fields
    | Some (Location.Span _) ->
        Alcotest.fail "store-check finding must not have a span location"
  in
  S.object_ fields

let give_store_check (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let tree = slot_of "head" in
  let head = valid_store_of_json (S.member "head" vector.input) in
  let base =
    Option.map valid_store_of_json (S.member_opt "base" vector.input)
  in
  let findings =
    Store_checks.check ~tree ~persons:Persons.unbound ~base ~head
  in
  List.iter (check_store_finding_invariants ~tree) findings;
  let statements =
    Statements.evaluate ~persons:Persons.unbound ~objects:(Store.objects head)
      ~base:(Option.map Store.objects base)
  in
  let manual =
    match base with
    | None -> Store_checks.void_acceptance ~tree ~statements ~head
    | Some b ->
        Store_checks.altered_store_files ~tree ~statements ~base:b ~head
        @ Store_checks.void_acceptance ~tree ~statements ~head
        @ Store_checks.withdrawn_store_files ~tree ~statements ~base:b ~head
  in
  Alcotest.(check bool)
    "check agrees with individual check functions" true
    (List.equal Finding_parts.equal findings manual);
  {
    S.result = None;
    values =
      S.object_
        [ ("findings", Json.array (List.map finding_to_vector_json findings)) ];
  }

(* @verifies object-store#{store-check-vector@r1, give-store-check-findings@r1}
   Each vector gives head and optional base trees and expects the sorted
   store-check findings; the test fails when Store_checks.check or the
   individual check functions disagree or violate finding-part invariants. *)
let store_check_vectors =
  S.group object_store_set ~name:"store-checks" ~form:"#store-check-vector@r1"
    give_store_check

let uncommitted_of_json value =
  List.fold_left
    (fun acc (p, bytes) -> Uncommitted.add acc p bytes)
    Uncommitted.empty (decode_file_map value)

let give_uncommitted_store (vector : Sinter_test_vectors.Test_vector_set.vector)
    =
  let work_files = decode_file_map (S.member "work" vector.input) in
  let work =
    List.fold_left
      (fun acc (p, b) -> Uncommitted.add acc p b)
      Uncommitted.empty work_files
  in
  let work_rev =
    List.fold_left
      (fun acc (p, b) -> Uncommitted.add acc p b)
      Uncommitted.empty (List.rev work_files)
  in
  let head =
    Option.map uncommitted_of_json (S.member_opt "head" vector.input)
  in
  let notice = Uncommitted.notice ~head ~work in
  let notice_rev = Uncommitted.notice ~head ~work:work_rev in
  Alcotest.(check bool) "notice is order-independent" notice notice_rev;
  { S.result = None; values = S.object_ [ ("notice", Json.boolean notice) ] }

(* @verifies object-store#{uncommitted-store-vector@r1, report-uncommitted-statements@r1}
   Each vector gives working-tree and optional head-commit file maps and expects
   the uncommitted-store notice boolean; the test fails when Uncommitted.notice
   disagrees or depends on insertion order. *)
let uncommitted_store_vectors =
  S.group object_store_set ~name:"uncommitted-store"
    ~form:"#uncommitted-store-vector@r1" give_uncommitted_store

let vector_groups =
  [
    object_path_vectors;
    store_object_file_vectors;
    tree_store_vectors;
    store_entry_vectors;
    store_check_vectors;
    uncommitted_store_vectors;
  ]

let is_lower_hex c = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')

let ref_is_object_path s =
  let prefix = ".sinter/objects/" in
  let plen = String.length prefix in
  String.length s = plen + 2 + 1 + 32 + 5
  && String.starts_with ~prefix s
  && s.[plen + 2] = '/'
  && String.ends_with ~suffix:".json" s
  && s.[plen] = s.[plen + 3]
  && s.[plen + 1] = s.[plen + 4]
  &&
  let rec all_hex i stop =
    i >= stop || (is_lower_hex s.[i] && all_hex (i + 1) stop)
  in
  all_hex plen (plen + 2) && all_hex (plen + 3) (plen + 35)

(* @verifies object-store#validate-object-paths@r1
   Tests every constructor, accessor, comparison, and invalid-input case of
   Object_path, including invalid UTF-8, leading slash, and trailing space. *)
let test_object_path_unit () =
  let a = approval_obj "Ada Lovelace <ada@example.com>" req_id in
  let h = Object.content_hash a in
  let id = Object.content_id a in
  let op_h = Object_path.of_hash h in
  let op_id = Object_path.of_content_id id in
  let op_o = Object_path.of_object a in
  let expected_hex = String.sub (h :> string) 0 32 in
  let expected_dir = String.sub expected_hex 0 2 in
  let expected_str =
    Printf.sprintf ".sinter/objects/%s/%s.json" expected_dir expected_hex
  in
  Alcotest.(check string) "to_string" expected_str (Object_path.to_string op_o);
  Alcotest.(check string)
    "to_path" expected_str
    (path_str (Object_path.to_path op_o));
  Alcotest.(check string) "hex" expected_hex (Object_path.hex op_o);
  Alcotest.(check (list string))
    "names"
    [ ".sinter"; "objects"; expected_dir; expected_hex ^ ".json" ]
    (Object_path.names op_o);
  Alcotest.(check bool) "of_hash = of_object" true (Object_path.equal op_h op_o);
  Alcotest.(check bool)
    "of_content_id = of_object" true
    (Object_path.equal op_id op_o);
  Alcotest.(check int) "compare self = 0" 0 (Object_path.compare op_o op_h);
  Alcotest.(check bool)
    "of_string round-trip" true
    (Option.equal Object_path.equal
       (Object_path.of_string expected_str)
       (Some op_o));
  Alcotest.(check bool)
    "of_path round-trip" true
    (Option.equal Object_path.equal
       (Object_path.of_path (Object_path.to_path op_o))
       (Some op_o));
  let task_id = cid_of "task:0123456789abcdef0123456789abcdef" in
  let op_task = Object_path.of_content_id task_id in
  Alcotest.(check string)
    "of_content_id strips unknown kind word"
    ".sinter/objects/01/0123456789abcdef0123456789abcdef.json"
    (Object_path.to_string op_task);
  let p_low =
    opath_of ".sinter/objects/00/00000000000000000000000000000000.json"
  in
  let p_high =
    opath_of ".sinter/objects/ff/ffffffffffffffffffffffffffffffff.json"
  in
  Alcotest.(check bool) "equal false" false (Object_path.equal p_low p_high);
  Alcotest.(check bool) "compare < 0" true (Object_path.compare p_low p_high < 0);
  Alcotest.(check bool) "compare > 0" true (Object_path.compare p_high p_low > 0);
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("rejects " ^ String.escaped bad)
        true
        (Option.is_none (Object_path.of_string bad)))
    [
      "";
      "\xff\xfe";
      ".sinter/objects/0d/0d0000000000000000000000000000\xff\xff.json";
      "/.sinter/objects/0d/0d000000000000000000000000000000.json";
      ".sinter/objects/0d/0d000000000000000000000000000000.json ";
      " .sinter/objects/0d/0d000000000000000000000000000000.json";
      ".sinter/objects/0d/0d000000000000000000000000000000.json\n";
      ".sinter/objects/0d/0d000000000000000000000000000000.json\000";
      ".sinter/objects/ab/0d000000000000000000000000000000.json";
      ".sinter/objects/ad/0d000000000000000000000000000000.json";
      ".sinter/objects/0a/0d000000000000000000000000000000.json";
      ".sinter/objects/0d/0d00000000000000000000000000000G.json";
    ];
  Alcotest.(check bool)
    "of_path rejects non-object valid path" true
    (Option.is_none
       (Object_path.of_path (path_of ".sinter/objects/readme.txt")));
  Alcotest.(check bool)
    "of_path rejects non-ASCII valid path" true
    (Option.is_none
       (Object_path.of_path
          (path_of
             ".sinter/objects/\xc3\xa9/0d000000000000000000000000000000.json")))

let hex_char_gen =
  Gen.oneof_list
    [
      '0';
      '1';
      '2';
      '3';
      '4';
      '5';
      '6';
      '7';
      '8';
      '9';
      'a';
      'b';
      'c';
      'd';
      'e';
      'f';
    ]

let hex32_gen = Gen.string_size ~gen:hex_char_gen (Gen.return 32)

let one_char_edit base char =
  Gen.bind base (fun s ->
      if String.length s = 0 then Gen.return s
      else
        Gen.map2
          (fun i c -> String.mapi (fun j x -> if j = i then c else x) s)
          (Gen.int_range 0 (String.length s - 1))
          char)

let prop_object_path_matches_reference =
  let valid_gen =
    Gen.map
      (fun h ->
        Printf.sprintf ".sinter/objects/%s/%s.json" (String.sub h 0 2) h)
      hex32_gen
  in
  let near_gen =
    Gen.oneof
      [
        valid_gen;
        one_char_edit valid_gen
          (Gen.oneof [ hex_char_gen; Gen.oneof_list [ '/'; '.'; 'A'; 'g' ] ]);
        Gen.map2
          (fun d h -> Printf.sprintf ".sinter/objects/%s/%s.json" d h)
          (Gen.string_size ~gen:hex_char_gen (Gen.int_range 0 3))
          (Gen.string_size ~gen:Gen.char (Gen.int_range 0 40));
        Gen.string_size ~gen:Gen.char (Gen.int_range 0 80);
      ]
  in
  property ~count:500
    ~name:"Object_path.of_string is total and matches reference grammar"
    ~print:String.escaped near_gen (fun s ->
      let expected = ref_is_object_path s in
      match Object_path.of_string s with
      | Some op ->
          expected
          && String.equal (Object_path.to_string op) s
          && String.equal (path_str (Object_path.to_path op)) s
          && String.length (Object_path.hex op) = 32
          && List.length (Object_path.names op) = 4
      | None -> not expected)

let prop_object_path_of_hash_roundtrip =
  let bytes_gen = Gen.string_size ~gen:Gen.char (Gen.int_range 0 128) in
  property ~count:300 ~name:"Object_path.of_hash round-trips and orders by text"
    ~print:(fun (a, b) -> Printf.sprintf "(%S, %S)" a b)
    (Gen.oneof
       [ Gen.pair bytes_gen bytes_gen; Gen.map (fun b -> (b, b)) bytes_gen ])
    (fun (b1, b2) ->
      let h1 = Hash.compute b1 in
      let h2 = Hash.compute b2 in
      let p1 = Object_path.of_hash h1 in
      let p2 = Object_path.of_hash h2 in
      let s1 = Object_path.to_string p1 in
      let s2 = Object_path.to_string p2 in
      let sign x = compare x 0 in
      Option.equal Object_path.equal (Object_path.of_string s1) (Some p1)
      && Option.equal Object_path.equal
           (Object_path.of_path (Object_path.to_path p1))
           (Some p1)
      && String.equal (Object_path.hex p1) (String.sub (h1 :> string) 0 32)
      && Object_path.equal p1 p2 = String.equal s1 s2
      && sign (Object_path.compare p1 p2) = sign (String.compare s1 s2))

let test_store_layout () =
  let check expected p =
    Alcotest.(check bool)
      ("area " ^ p) true
      (Store_layout.area (path_of p) = expected)
  in
  List.iter (check Store_layout.Store)
    [
      ".sinter/objects/a";
      ".sinter/objects/notes.txt";
      ".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json";
      ".sinter/objects/a/b/c/d";
    ];
  List.iter (check Store_layout.Local)
    [
      ".sinter/local/ev.json";
      ".sinter/local/sinter/cache.json";
      ".sinter/local/a/b/c";
    ];
  List.iter
    (check Store_layout.Outside)
    [
      ".sinter";
      ".sinter/objects";
      ".sinter/local";
      ".sinter/OBJECTS/a.json";
      ".sinter/LOCAL/a.json";
      ".SINTER/objects/a.json";
      ".SINTER/local/a.json";
      ".sinter/objects2/a.json";
      ".sinter/local2/a.json";
      ".sinter/plugins/acme/index.json";
      ".sinter/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json";
      "docs/.sinter/objects/a.json";
      "docs/.sinter/local/a.json";
      "a/b/c";
    ]

let prop_store_layout_matches_segments =
  let seg_gen =
    Gen.oneof_list
      [
        ".sinter";
        ".SINTER";
        "objects";
        "OBJECTS";
        "objects2";
        "local";
        "LOCAL";
        "local2";
        "plugins";
        "a.json";
        "sub";
      ]
  in
  let segs_gen = Gen.list_size (Gen.int_range 1 5) seg_gen in
  property ~count:300 ~name:"Store_layout.area matches path-segment definition"
    ~print:(String.concat "/") segs_gen (fun segs ->
      let p = path_of (String.concat "/" segs) in
      let expected =
        match segs with
        | ".sinter" :: "objects" :: _ :: _ -> Store_layout.Store
        | ".sinter" :: "local" :: _ :: _ -> Store_layout.Local
        | _ -> Store_layout.Outside
      in
      Store_layout.area p = expected)

let test_store_file_classification_priority () =
  let check_broken label expected_reason path bytes =
    match Store_file.classify path bytes with
    | Store_file.Broken { path = rp; reason } ->
        Alcotest.(check string) (label ^ " path") (path_str path) (path_str rp);
        Alcotest.(check bool) (label ^ " reason") true (reason = expected_reason)
    | Store_file.Valid _ ->
        Alcotest.failf "%s: expected Broken, got Valid" label
    | Store_file.Newer_form _ ->
        Alcotest.failf "%s: expected Broken, got Newer_form" label
  in
  let check_newer label expected_v path bytes =
    match Store_file.classify path bytes with
    | Store_file.Newer_form { path = rp; version } ->
        Alcotest.(check string) (label ^ " path") (path_str path) (path_str rp);
        Alcotest.(check int) (label ^ " version") expected_v version
    | Store_file.Valid _ ->
        Alcotest.failf "%s: expected Newer_form, got Valid" label
    | Store_file.Broken _ ->
        Alcotest.failf "%s: expected Newer_form, got Broken" label
  in
  check_broken "outside path" Store_file.Not_object_path (path_of "docs/a.md")
    "{\"v\":2}";
  check_broken "local path" Store_file.Not_object_path
    (path_of ".sinter/local/a.json")
    "{\"v\":2}";
  check_broken "non-object store path" Store_file.Not_object_path
    (path_of ".sinter/objects/notes.txt")
    "{\"v\":2}";
  let non_canon_v2_ext = "{ \"kind\": \"acme/review\", \"v\": 2 }\n" in
  check_newer "non-canonical v=2 extension at matching path" 2
    (hash_path non_canon_v2_ext)
    non_canon_v2_ext;
  Alcotest.(check bool)
    "non-canonical v=2 extension is not stored_object" true
    (Option.is_none
       (Store_file.stored_object (hash_path non_canon_v2_ext) non_canon_v2_ext));
  let canon_v2_ext = "{\"kind\":\"acme/review\",\"v\":2}" in
  (match Store_file.classify (hash_path canon_v2_ext) canon_v2_ext with
  | Store_file.Valid o ->
      Alcotest.(check string)
        "canonical v=2 extension is Valid" canon_v2_ext (Object.bytes o)
  | _ -> Alcotest.fail "canonical v=2 extension should be Valid");
  let v3_no_kind = "{\"v\":3}" in
  check_newer "v=3 without kind at matching path" 3 (hash_path v3_no_kind)
    v3_no_kind;
  let v2_with_id =
    "{\"id\":\"acme/review:00000000000000000000000000000000\",\"kind\":\"acme/review\",\"v\":2}"
  in
  check_newer "v=2 extension with id at matching path" 2 (hash_path v2_with_id)
    v2_with_id;
  let v2_reserved = "{\"kind\":\"sinter/review\",\"v\":2}" in
  check_newer "v=2 reserved namespace at matching path" 2
    (hash_path v2_reserved) v2_reserved;
  let max_v_core = "{\"kind\":\"approval\",\"v\":9007199254740991}" in
  check_newer "max_integer v on core kind is Newer_form" 9007199254740991
    (hash_path max_v_core) max_v_core;
  let max_v_ext =
    "{\"edges\":\"any\",\"kind\":\"acme/review\",\"v\":9007199254740991}"
  in
  (match Store_file.classify (hash_path max_v_ext) max_v_ext with
  | Store_file.Valid o ->
      Alcotest.(check string)
        "max_integer v on extension is Valid" max_v_ext (Object.bytes o)
  | _ -> Alcotest.fail "max_integer v on extension should be Valid");
  let over_max_v = "{\"kind\":\"approval\",\"v\":9007199254740992}" in
  check_broken "v above max_integer is Not_canonical_object"
    Store_file.Not_canonical_object (hash_path over_max_v) over_max_v;
  let str_v = "{\"kind\":\"approval\",\"v\":\"2\"}" in
  check_broken "string v is Not_store_object" Store_file.Not_store_object
    (hash_path str_v) str_v;
  let missing_v = "{\"kind\":\"approval\"}" in
  check_broken "missing v is Not_store_object" Store_file.Not_store_object
    (hash_path missing_v) missing_v;
  let missing_kind = "{\"v\":1}" in
  check_broken "missing kind is Not_store_object" Store_file.Not_store_object
    (hash_path missing_kind) missing_kind;
  let bom_v2 = "\xef\xbb\xbf{\"v\":2}" in
  check_broken "UTF-8 BOM before v=2 is Broken, not Newer_form"
    Store_file.Not_canonical_object (hash_path bom_v2) bom_v2;
  let escaped_v2 = "{\"kind\":\"\\u0061pproval\",\"v\":2}" in
  check_newer "non-minimal escape on v=2 at matching path is Newer_form" 2
    (hash_path escaped_v2) escaped_v2;
  let trailing_ws_v2 = "{\"v\":2}  \r\n\t" in
  check_newer "trailing whitespace on v=2 at matching path is Newer_form" 2
    (hash_path trailing_ws_v2) trailing_ws_v2;
  let non_canon_v1 = "{ \"kind\": \"approval\", \"v\": 1 }" in
  check_broken "non-canonical v=1 is Broken" Store_file.Not_canonical_object
    (hash_path non_canon_v1) non_canon_v1;
  let non_canon_v0 = "{ \"v\": 0 }" in
  check_broken "non-canonical v=0 is Broken" Store_file.Not_canonical_object
    (hash_path non_canon_v0) non_canon_v0;
  let arr_v2 = "[{\"v\":2}]" in
  check_broken "top-level array with v=2 object is Broken"
    Store_file.Not_canonical_object (hash_path arr_v2) arr_v2;
  let dummy_op =
    path_of ".sinter/objects/00/00000000000000000000000000000000.json"
  in
  check_broken "non-canonical v=2 at wrong path" Store_file.Not_canonical_object
    dummy_op non_canon_v2_ext;
  check_broken "non-UTF-8 bytes at object path" Store_file.Not_canonical_object
    (hash_path "\xff") "\xff";
  check_broken "top-level array at matching path"
    Store_file.Not_canonical_object (hash_path "[1]") "[1]";
  check_broken "v=2 with null at matching path" Store_file.Not_canonical_object
    (hash_path "{\"v\":2,\"x\":null}")
    "{\"v\":2,\"x\":null}";
  check_broken "v=2.0 float at matching path" Store_file.Not_canonical_object
    (hash_path "{\"v\":2.0}") "{\"v\":2.0}";
  check_broken "canonical v=2 at wrong path" Store_file.Hash_mismatch dummy_op
    canon_v2_ext;
  check_broken "valid approval at wrong path" Store_file.Hash_mismatch dummy_op
    (Object.bytes (approval_obj "Ada" req_id));
  let req_bytes = "{\"kind\":\"req\",\"v\":1}" in
  check_broken "disallowed kind at matching path" Store_file.Not_store_object
    (hash_path req_bytes) req_bytes;
  let id_bytes =
    "{\"id\":\"approval:00000000000000000000000000000000\",\"kind\":\"approval\",\"v\":1}"
  in
  check_broken "member id at matching path" Store_file.Not_store_object
    (hash_path id_bytes) id_bytes;
  let v0_bytes = "{\"kind\":\"approval\",\"v\":0}" in
  check_broken "v=0 at matching path" Store_file.Not_store_object
    (hash_path v0_bytes) v0_bytes;
  let minimal_approval = "{\"kind\":\"approval\",\"v\":1}" in
  Alcotest.(check bool)
    "minimal approval passes stored_object" true
    (Option.is_some
       (Store_file.stored_object (hash_path minimal_approval) minimal_approval));
  check_broken "minimal approval fails ontology object-kind"
    Store_file.Fails_object_kind
    (hash_path minimal_approval)
    minimal_approval;
  let empty_edges_ext = "{\"edges\":[],\"kind\":\"acme/review\",\"v\":1}" in
  Alcotest.(check bool)
    "v=1 extension with empty edges passes stored_object" true
    (Option.is_some
       (Store_file.stored_object (hash_path empty_edges_ext) empty_edges_ext));
  check_broken "v=1 extension with empty edges fails ontology object-kind"
    Store_file.Fails_object_kind
    (hash_path empty_edges_ext)
    empty_edges_ext

let prop_store_file_total_and_consistent =
  let content_gen =
    Gen.oneof
      [
        Gen.return "{\"kind\":\"approval\",\"v\":1}";
        Gen.return "{\"kind\":\"acme/review\",\"v\":2}";
        Gen.return "{ \"kind\": \"acme/review\", \"v\": 2 }\n";
        Gen.return "{\"v\":2}";
        Gen.return "{\"v\":2,\"x\":null}";
        Gen.return (Object.bytes (approval_obj "Ada" req_id));
        Gen.string_size ~gen:Gen.char (Gen.int_range 0 80);
      ]
  in
  let case_gen =
    Gen.bind content_gen (fun bytes ->
        Gen.oneof
          [
            Gen.return (hash_path bytes, bytes);
            Gen.return
              ( path_of
                  ".sinter/objects/00/00000000000000000000000000000000.json",
                bytes );
            Gen.return (path_of ".sinter/objects/notes.txt", bytes);
            Gen.return (path_of "docs/a.md", bytes);
          ])
  in
  property ~count:400
    ~name:"Store_file.classify and stored_object are total and consistent"
    ~print:(fun (p, b) -> Printf.sprintf "(%s, %S)" (path_str p) b)
    case_gen
    (fun (p, bytes) ->
      let st = Store_file.stored_object p bytes in
      let cl = Store_file.classify p bytes in
      match (st, cl) with
      | Some j, Store_file.Valid o ->
          Json.equal j (Object.json o)
          && Path.equal p (Object_path.to_path (Object_path.of_object o))
          && String.equal bytes (Object.bytes o)
      | ( Some _,
          Store_file.Broken { path; reason = Store_file.Fails_object_kind } ) ->
          Path.equal p path
      | None, Store_file.Newer_form { path; version } ->
          Path.equal p path && version > 1 && Path.equal p (hash_path bytes)
      | None, Store_file.Broken { path; reason } ->
          Path.equal p path && reason <> Store_file.Fails_object_kind
      | _ -> false)

let test_store_and_tree_store () =
  let name_obj =
    match Object.name (text_of "billing#cap") with
    | Some o -> o
    | None -> Alcotest.fail "name object"
  in
  let pin_obj =
    match Object.pin ~name:(text_of "billing#cap") ~label:(text_of "r1") with
    | Some o -> o
    | None -> Alcotest.fail "pin object"
  in
  let ext_ref_obj =
    match Object.ext ~external_ref:(text_of "rfc/3339") with
    | Some o -> o
    | None -> Alcotest.fail "ext object"
  in
  let req_obj =
    match
      Object.declared_item ~kind:Kw.Req ~name:(text_of "billing#cap")
        ~label:(Some (text_of "r1"))
        ~text:(text_of "Limit.") ~deprecated:false ~items:[] ~citations:[]
    with
    | Some o -> o
    | None -> Alcotest.fail "req object"
  in
  let ex_obj =
    match
      Object.example ~parent_name:(text_of "billing#cap") ~index:1
        ~text:(text_of "Ex.") ~cites:[]
    with
    | Some o -> o
    | None -> Alcotest.fail "example object"
  in
  let s0 =
    List.fold_left Store.add Store.empty
      [ name_obj; pin_obj; ext_ref_obj; req_obj; ex_obj ]
  in
  Alcotest.(check int)
    "Store.add ignores non-stored kinds" 0
    (List.length (Store.objects s0));
  let a = approval_obj "Ada" req_id in
  let d = decline_obj "Bo" req_id in
  let v = void_obj "Ada" "mistake" (Object.content_id a) in
  let e = ext_obj_v1 "acme/review" in
  let s1 = List.fold_left Store.add Store.empty [ v; d; a; e; a ] in
  let ids =
    List.map
      (fun o -> Content_id.to_string (Object.content_id o))
      (Store.objects s1)
  in
  Alcotest.(check (list string))
    "Store.objects sorted by content ID and deduplicated"
    (List.sort String.compare ids)
    ids;
  Alcotest.(check int) "four stored objects" 4 (List.length ids);
  Alcotest.(check bool)
    "Store.holds_file true for exact bytes" true
    (Store.holds_file s1 (Object_path.of_object a) (Object.bytes a));
  Alcotest.(check bool)
    "Store.holds_file false for altered bytes" false
    (Store.holds_file s1 (Object_path.of_object a) (Object.bytes a ^ "\n"));
  Alcotest.(check bool)
    "Store.holds_file false for absent path" false
    (Store.holds_file s1
       (opath_of ".sinter/objects/00/00000000000000000000000000000000.json")
       "{}");
  List.iter
    (fun (mode, expected) ->
      Alcotest.(check bool)
        ("entry_kind_of_mode " ^ mode)
        true
        (Tree_store.entry_kind_of_mode mode = expected))
    [
      ("40000", Some Tree_store.Tree_entry);
      ("100644", Some Tree_store.File_entry);
      ("100664", Some Tree_store.File_entry);
      ("100755", Some Tree_store.File_entry);
      ("120000", Some Tree_store.Symbolic_link_entry);
      ("160000", Some Tree_store.Submodule_entry);
      ("040000", None);
      ("0100644", None);
      ("100600", None);
      ("100777", None);
      ("", None);
      ("40000 ", None);
    ];
  let broken_early = path_of ".sinter/objects/00/broken.txt" in
  let newer_late_bytes = "{\"kind\":\"approval\",\"v\":2,\"z\":\"late\"}" in
  let newer_late = hash_path newer_late_bytes in
  let newer_late_2_bytes = "{\"kind\":\"approval\",\"v\":3,\"z\":\"other\"}" in
  let newer_late_2 = hash_path newer_late_2_bytes in
  let acc =
    ( ( ( ( ( Tree_store.empty |> fun acc ->
              Tree_store.add_file acc broken_early "bad" )
          |> fun acc -> Tree_store.add_file acc newer_late newer_late_bytes )
        |> fun acc -> Tree_store.add_file acc newer_late_2 newer_late_2_bytes )
      |> fun acc -> Tree_store.add_entry acc ".sinter" Tree_store.File_entry )
    |> fun acc ->
      Tree_store.add_entry acc ".sinter/objects/z"
        Tree_store.Symbolic_link_entry )
    |> fun acc ->
    Tree_store.add_entry acc ".sinter/objects/a" Tree_store.Submodule_entry
  in
  (match Tree_store.finish acc with
  | Ok _ -> Alcotest.fail "expected invalid store"
  | Error inv ->
      check_tree_store_report inv;
      let expected_first_newer =
        if Path.compare newer_late newer_late_2 <= 0 then newer_late
        else newer_late_2
      in
      (match inv.report with
      | Tree_store.Newer_release_required p ->
          Alcotest.(check string)
            "Newer_release_required beats Broken and Disallowed"
            (path_str expected_first_newer)
            (path_str p)
      | _ -> Alcotest.fail "expected Newer_release_required");
      Alcotest.(check (list string))
        "disallowed entries sorted"
        [ ".sinter"; ".sinter/objects/a"; ".sinter/objects/z" ]
        inv.disallowed_entries);
  let acc_broken_and_entry =
    (Tree_store.empty |> fun acc -> Tree_store.add_file acc broken_early "bad")
    |> fun acc -> Tree_store.add_entry acc ".sinter" Tree_store.File_entry
  in
  (match Tree_store.finish acc_broken_and_entry with
  | Error inv -> (
      check_tree_store_report inv;
      match inv.report with
      | Tree_store.Broken_store_file
          { path; reason = Store_file.Not_object_path } ->
          Alcotest.(check string)
            "Broken beats Disallowed" (path_str broken_early) (path_str path)
      | _ -> Alcotest.fail "expected Broken_store_file")
  | Ok _ -> Alcotest.fail "expected invalid store");
  let acc_utf8_entries =
    ( ( ( ( Tree_store.empty |> fun acc ->
            Tree_store.add_entry acc ".sinter/objects/\xf0\x9f\x98\x80"
              Tree_store.Symbolic_link_entry )
        |> fun acc ->
          Tree_store.add_entry acc ".sinter/objects/z"
            Tree_store.Submodule_entry )
      |> fun acc ->
        Tree_store.add_entry acc ".sinter/objects/\xc3\xa9"
          Tree_store.Symbolic_link_entry )
    |> fun acc ->
      Tree_store.add_entry acc ".sinter/objects2/link"
        Tree_store.Symbolic_link_entry )
    |> fun acc ->
    Tree_store.add_entry acc ".sinter/OBJECTS/link"
      Tree_store.Symbolic_link_entry
  in
  match Tree_store.finish acc_utf8_entries with
  | Error inv ->
      Alcotest.(check (list string))
        "UTF-8 disallowed entries sorted in code point order"
        [
          ".sinter/objects/z";
          ".sinter/objects/\xc3\xa9";
          ".sinter/objects/\xf0\x9f\x98\x80";
        ]
        inv.disallowed_entries;
      check_tree_store_report inv
  | Ok _ -> Alcotest.fail "expected invalid store for UTF-8 disallowed entries"

let prop_tree_store_order_independent =
  let a1 = approval_obj "Ada" req_id in
  let a2 = approval_obj "Bo" req_id in
  let newer_bytes = "{\"kind\":\"approval\",\"v\":2}" in
  let pool_files =
    [
      (Object_path.to_path (Object_path.of_object a1), Object.bytes a1);
      (Object_path.to_path (Object_path.of_object a2), Object.bytes a2);
      (hash_path newer_bytes, newer_bytes);
      (path_of ".sinter/objects/notes.txt", "broken");
      (path_of ".sinter/local/tmp.bin", "\xff\xfe");
      (path_of "docs/readme.md", "hi");
    ]
  in
  let pool_entries =
    [
      (".sinter", Tree_store.Tree_entry);
      (".sinter/objects", Tree_store.Tree_entry);
      (".sinter/objects/bad-link", Tree_store.Symbolic_link_entry);
      (".sinter/objects/sub", Tree_store.Submodule_entry);
      (".sinter/local/link", Tree_store.Symbolic_link_entry);
    ]
  in
  let subset_gen lst =
    Gen.bind
      (Gen.list_size (Gen.return (List.length lst)) Gen.bool)
      (fun mask ->
        let kept =
          List.filter_map
            (fun (keep, x) -> if keep then Some x else None)
            (List.combine mask lst)
        in
        Gen.pair (Gen.return kept) (Gen.shuffle_list kept))
  in
  property ~count:300
    ~name:"Tree_store.add_file and add_entry are permutation-invariant"
    ~print:(fun _ -> "subset")
    (Gen.pair (subset_gen pool_files) (subset_gen pool_entries))
    (fun ((f1, f2), (e1, e2)) ->
      let build fs es =
        let acc =
          List.fold_left
            (fun acc (p, b) -> Tree_store.add_file acc p b)
            Tree_store.empty fs
        in
        let acc =
          List.fold_left
            (fun acc (bp, k) -> Tree_store.add_entry acc bp k)
            acc es
        in
        Tree_store.finish acc
      in
      let kept_path p = List.exists (fun (q, _) -> Path.equal p q) f1 in
      let newer_path = hash_path newer_bytes in
      let notes_path = path_of ".sinter/objects/notes.txt" in
      let disallowed =
        List.filter
          (fun e -> List.mem_assoc e e1)
          [ ".sinter/objects/bad-link"; ".sinter/objects/sub" ]
      in
      let expected_report =
        if kept_path newer_path then
          Some (Tree_store.Newer_release_required newer_path)
        else if kept_path notes_path then
          Some
            (Tree_store.Broken_store_file
               { path = notes_path; reason = Store_file.Not_object_path })
        else
          match disallowed with
          | e :: _ -> Some (Tree_store.Disallowed_entry e)
          | [] -> None
      in
      let expected_objects =
        List.sort
          (fun x y ->
            Content_id.compare (Object.content_id x) (Object.content_id y))
          (List.filter
             (fun o ->
               kept_path (Object_path.to_path (Object_path.of_object o)))
             [ a1; a2 ])
      in
      match (build f1 e1, build f2 e2, expected_report) with
      | Ok s1, Ok s2, None ->
          List.equal Object.equal (Store.objects s1) (Store.objects s2)
          && List.equal Object.equal (Store.objects s1) expected_objects
      | Error i1, Error i2, Some report ->
          i1.failing_files = i2.failing_files
          && i1.disallowed_entries = i2.disallowed_entries
          && i1.report = i2.report && i1.report = report
          && i1.disallowed_entries = disallowed
      | _ -> false)

(* @verifies object-store#give-store-check-findings@r1
   Tests Store_checks with Persons.listed, single-tree checks, altered and
   withdrawn store files, void acceptance, unaccepted_statement, and
   statement_conflict. *)
let test_store_checks_unit () =
  let tree = slot_of "head" in
  let a1 = approval_obj "Ada" req_id in
  let a2 = approval_obj "Bo" req_id in
  let d1 = decline_obj ~revises:[ Object.content_id a1 ] "Bo" req_id in
  let v_ada = void_obj "Ada" "withdraw a1" (Object.content_id a1) in
  let v_bo = void_obj "Bo" "withdraw a2" (Object.content_id a2) in
  let v_d1_bad = void_obj "Bo" "missing revises" (Object.content_id d1) in
  let only_ada = Persons.listed [ text_of "Ada" ] in
  let nobody = Persons.listed [] in
  let base = List.fold_left Store.add Store.empty [ a1; a2 ] in
  let head = List.fold_left Store.add Store.empty [ v_ada; v_bo ] in
  let findings_ada =
    Store_checks.check ~tree ~persons:only_ada ~base:(Some base) ~head
  in
  List.iter (check_store_finding_invariants ~tree) findings_ada;
  Alcotest.(check (list (pair string string)))
    "void by unlisted person does not excuse deleting a2"
    [ ("altered-store-file", Object_path.to_string (Object_path.of_object a2)) ]
    (List.map
       (fun f ->
         ( Text.encode (Class_slug.to_text (Finding_parts.class_slug f)),
           Text.encode (Subject.to_text (Finding_parts.subject f)) ))
       findings_ada);
  Alcotest.(check bool)
    "deleted base file has no location" true
    (Option.is_none (Finding_parts.location (List.hd findings_ada)));
  let head_readd = List.fold_left Store.add Store.empty [ a2; v_bo ] in
  let findings_readd_nobody =
    Store_checks.check ~tree ~persons:nobody ~base:(Some Store.empty)
      ~head:head_readd
  in
  Alcotest.(check int)
    "non-counting void causes no withdrawn-store-file" 0
    (List.length findings_readd_nobody);
  let findings_readd_unbound =
    Store_checks.check ~tree ~persons:Persons.unbound ~base:(Some Store.empty)
      ~head:head_readd
  in
  Alcotest.(check (list (pair string string)))
    "counting void on newly added file reports withdrawn-store-file"
    [
      ("withdrawn-store-file", Object_path.to_string (Object_path.of_object a2));
    ]
    (List.map
       (fun f ->
         ( Text.encode (Class_slug.to_text (Finding_parts.class_slug f)),
           Text.encode (Subject.to_text (Finding_parts.subject f)) ))
       findings_readd_unbound);
  Alcotest.(check bool)
    "withdrawn-store-file has whole-file location" true
    (match Finding_parts.location (List.hd findings_readd_unbound) with
    | Some (Location.Whole_file p) ->
        Path.equal p (Object_path.to_path (Object_path.of_object a2))
    | _ -> false);
  let findings_no_base =
    Store_checks.check ~tree ~persons:Persons.unbound ~base:None
      ~head:head_readd
  in
  Alcotest.(check int)
    "base=None skips withdrawn-store-file and altered-store-file" 0
    (List.length findings_no_base);
  let head_bad_void = List.fold_left Store.add Store.empty [ d1; v_d1_bad ] in
  let findings_unaccepted_nobody =
    Store_checks.check ~tree ~persons:nobody ~base:None ~head:head_bad_void
  in
  Alcotest.(check (list (pair string string)))
    "void_acceptance reports unaccepted void regardless of persons"
    [
      ("unaccepted-statement", Content_id.to_string (Object.content_id v_d1_bad));
    ]
    (List.map
       (fun f ->
         ( Text.encode (Class_slug.to_text (Finding_parts.class_slug f)),
           Text.encode (Subject.to_text (Finding_parts.subject f)) ))
       findings_unaccepted_nobody);
  let f_unacc = Store_checks.unaccepted_statement ~tree a1 in
  check_store_finding_invariants ~tree f_unacc;
  Alcotest.(check string)
    "unaccepted_statement class" "unaccepted-statement"
    (Text.encode (Class_slug.to_text (Finding_parts.class_slug f_unacc)));
  Alcotest.(check string)
    "unaccepted_statement subject"
    (Content_id.to_string (Object.content_id a1))
    (Text.encode (Subject.to_text (Finding_parts.subject f_unacc)));
  Alcotest.(check bool)
    "unaccepted_statement location is object path" true
    (match Finding_parts.location f_unacc with
    | Some (Location.Whole_file p) ->
        Path.equal p (Object_path.to_path (Object_path.of_object a1))
    | _ -> false);
  let f_conf = Store_checks.statement_conflict ~tree req_id in
  check_store_finding_invariants ~tree f_conf;
  Alcotest.(check string)
    "statement_conflict class" "statement-conflict"
    (Text.encode (Class_slug.to_text (Finding_parts.class_slug f_conf)));
  Alcotest.(check string)
    "statement_conflict subject"
    (Content_id.to_string req_id)
    (Text.encode (Subject.to_text (Finding_parts.subject f_conf)));
  Alcotest.(check bool)
    "statement_conflict has no location" true
    (Option.is_none (Finding_parts.location f_conf))

let prop_store_checks_sorted_and_consistent =
  let a1 = approval_obj "Ada" req_id in
  let a2 = approval_obj "Bo" req_id in
  let d1 = decline_obj ~revises:[ Object.content_id a1 ] "Bo" req_id in
  let v1 = void_obj "Ada" "r" (Object.content_id a1) in
  let v2 = void_obj "Bo" "r" (Object.content_id a2) in
  let v_d1_ok =
    void_obj ~revises:[ Object.content_id a1 ] "Bo" "r" (Object.content_id d1)
  in
  let v_d1_bad = void_obj "Bo" "r" (Object.content_id d1) in
  let pool = [ a1; a2; d1; v1; v2; v_d1_ok; v_d1_bad ] in
  let store_gen =
    Gen.map
      (fun mask ->
        List.fold_left2
          (fun acc keep o -> if keep then Store.add acc o else acc)
          Store.empty mask pool)
      (Gen.list_size (Gen.return (List.length pool)) Gen.bool)
  in
  let persons_gen =
    Gen.oneof_list
      [
        Persons.unbound;
        Persons.listed [];
        Persons.listed [ text_of "Ada" ];
        Persons.listed [ text_of "Bo" ];
      ]
  in
  property ~count:300
    ~name:"Store_checks.check returns sorted findings agreeing with parts"
    ~print:(fun _ -> "store-check case")
    (Gen.triple persons_gen (Gen.option store_gen) store_gen)
    (fun (persons, base, head) ->
      let tree = slot_of "head" in
      let got = Store_checks.check ~tree ~persons ~base ~head in
      let keys =
        List.map
          (fun f ->
            ( Text.encode (Class_slug.to_text (Finding_parts.class_slug f)),
              Text.encode (Subject.to_text (Finding_parts.subject f)) ))
          got
      in
      let sorted_uniq =
        List.sort_uniq
          (fun (c1, s1) (c2, s2) ->
            let c = String.compare c1 c2 in
            if c <> 0 then c else String.compare s1 s2)
          keys
      in
      let st =
        Statements.evaluate ~persons ~objects:(Store.objects head)
          ~base:(Option.map Store.objects base)
      in
      let manual =
        match base with
        | None -> Store_checks.void_acceptance ~tree ~statements:st ~head
        | Some b ->
            Store_checks.altered_store_files ~tree ~statements:st ~base:b ~head
            @ Store_checks.void_acceptance ~tree ~statements:st ~head
            @ Store_checks.withdrawn_store_files ~tree ~statements:st ~base:b
                ~head
      in
      keys = sorted_uniq && List.equal Finding_parts.equal got manual)

let test_uncommitted_unit () =
  let store_p = path_of ".sinter/objects/notes.txt" in
  let local_p = path_of ".sinter/local/cache.json" in
  let outside_p = path_of "docs/a.md" in
  let f_empty = Uncommitted.empty in
  let f_non_store =
    Uncommitted.add (Uncommitted.add f_empty local_p "a") outside_p "b"
  in
  let f_one = Uncommitted.add f_empty store_p "\xff\x00" in
  let f_one_diff = Uncommitted.add f_empty store_p "\xff\x01" in
  Alcotest.(check bool)
    "head=None work=empty" false
    (Uncommitted.notice ~head:None ~work:f_empty);
  Alcotest.(check bool)
    "head=None work=non-store only" false
    (Uncommitted.notice ~head:None ~work:f_non_store);
  Alcotest.(check bool)
    "head=None work=one store file" true
    (Uncommitted.notice ~head:None ~work:f_one);
  Alcotest.(check bool)
    "head=Some empty work=empty" false
    (Uncommitted.notice ~head:(Some f_empty) ~work:f_empty);
  Alcotest.(check bool)
    "head=Some empty work=non-store" false
    (Uncommitted.notice ~head:(Some f_empty) ~work:f_non_store);
  Alcotest.(check bool)
    "head=Some f_one work=f_one" false
    (Uncommitted.notice ~head:(Some f_one) ~work:f_one);
  Alcotest.(check bool)
    "head=Some f_one work=f_one_diff" true
    (Uncommitted.notice ~head:(Some f_one) ~work:f_one_diff);
  Alcotest.(check bool)
    "head=Some f_one work=empty" true
    (Uncommitted.notice ~head:(Some f_one) ~work:f_empty)

let prop_uncommitted_matches_map =
  let paths =
    [|
      path_of ".sinter/objects/a";
      path_of ".sinter/objects/b";
      path_of ".sinter/objects/a0/a0000000000000000000000000000000.json";
      path_of ".sinter/local/x";
      path_of ".sinter/plugins/y";
      path_of "docs/z.md";
    |]
  in
  let bytes_gen = Gen.oneof_list [ "a"; "b"; "\xff\x00"; "" ] in
  let map_gen =
    Gen.map
      (fun opts ->
        List.filter_map Fun.id
          (Array.to_list
             (Array.mapi
                (fun i b_opt -> Option.map (fun b -> (paths.(i), b)) b_opt)
                opts)))
      (Gen.array_size (Gen.return (Array.length paths)) (Gen.option bytes_gen))
  in
  property ~count:300
    ~name:"Uncommitted.notice agrees with reference store-file set comparison"
    ~print:(fun _ -> "uncommitted pair")
    (Gen.pair (Gen.option map_gen) map_gen)
    (fun (head_opt, work_list) ->
      let build lst =
        List.fold_left
          (fun acc (p, b) -> Uncommitted.add acc p b)
          Uncommitted.empty lst
      in
      let only_store lst =
        List.sort
          (fun (p1, _) (p2, _) -> Path.compare p1 p2)
          (List.filter
             (fun (p, _) -> Store_layout.area p = Store_layout.Store)
             lst)
      in
      let expected =
        match head_opt with
        | None -> only_store work_list <> []
        | Some h -> only_store h <> only_store work_list
      in
      Uncommitted.notice
        ~head:(Option.map build head_opt)
        ~work:(build work_list)
      = expected)

let ref_is_valid_timestamp s =
  let is_digit c = c >= '0' && c <= '9' in
  let digit i = Char.code s.[i] - Char.code '0' in
  let two i = (digit i * 10) + digit (i + 1) in
  let four i = (two i * 100) + two (i + 2) in
  String.length s = 20
  && s.[4] = '-'
  && s.[7] = '-'
  && s.[10] = 'T'
  && s.[13] = ':'
  && s.[16] = ':'
  && s.[19] = 'Z'
  && List.for_all
       (fun i -> is_digit s.[i])
       [ 0; 1; 2; 3; 5; 6; 8; 9; 11; 12; 14; 15; 17; 18 ]
  &&
  let y = four 0 in
  let m = two 5 in
  let d = two 8 in
  let hh = two 11 in
  let mm = two 14 in
  let ss = two 17 in
  let leap = (y mod 4 = 0 && y mod 100 <> 0) || y mod 400 = 0 in
  let max_d =
    match m with
    | 1 | 3 | 5 | 7 | 8 | 10 | 12 -> 31
    | 4 | 6 | 9 | 11 -> 30
    | 2 -> if leap then 29 else 28
    | _ -> 0
  in
  m >= 1 && m <= 12 && d >= 1 && d <= max_d && hh >= 0 && hh <= 23 && mm >= 0
  && mm <= 59 && ss >= 0 && ss <= 59

(* @verifies object-store#write-only-accepted-records@r1
   Tests Timestamp.is_valid across normal, leap, and century years, all month
   lengths, boundary times, and rejected formats including lowercase t/z,
   numeric offsets, fractional seconds, and leap second 60. *)
let test_timestamp_unit () =
  List.iter
    (fun valid ->
      Alcotest.(check bool) ("valid " ^ valid) true (Timestamp.is_valid valid))
    [
      "0000-01-01T00:00:00Z";
      "0000-02-29T12:00:00Z";
      "0004-02-29T00:00:00Z";
      "1600-02-29T23:59:59Z";
      "2000-02-29T00:00:00Z";
      "2024-02-29T23:59:59Z";
      "2400-02-29T12:34:56Z";
      "2026-01-31T00:00:00Z";
      "2026-02-28T23:59:59Z";
      "2026-03-31T00:00:00Z";
      "2026-04-30T00:00:00Z";
      "2026-05-31T00:00:00Z";
      "2026-06-30T00:00:00Z";
      "2026-07-31T00:00:00Z";
      "2026-08-31T00:00:00Z";
      "2026-09-30T00:00:00Z";
      "2026-10-31T14:05:09Z";
      "2026-11-30T00:00:00Z";
      "2026-12-31T23:59:59Z";
      "9999-12-31T23:59:59Z";
    ];
  List.iter
    (fun invalid ->
      Alcotest.(check bool)
        ("invalid " ^ String.escaped invalid)
        false
        (Timestamp.is_valid invalid))
    [
      "";
      "2026-10-31T14:05:09";
      "2026-10-31T14:05:09Z ";
      " 2026-10-31T14:05:09Z";
      "2026-10-31T14:05:09Z\n";
      "2026-10-31t14:05:09Z";
      "2026-10-31T14:05:09z";
      "2026-10-31 14:05:09Z";
      "2026/10/31T14:05:09Z";
      "2026-10-31T14.05.09Z";
      "2026-10-31T14:05:09+00:00";
      "2026-10-31T14:05:09-00:00";
      "2026-10-31T14:05:09+02:00";
      "2026-10-31T14:05:09.0Z";
      "2026-10-31T14:05:09.000Z";
      "2016-12-31T23:59:60Z";
      "2026-10-31T14:05:60Z";
      "2026-00-10T00:00:00Z";
      "2026-13-10T00:00:00Z";
      "2026-01-00T00:00:00Z";
      "2026-01-32T00:00:00Z";
      "1900-02-29T00:00:00Z";
      "2100-02-29T00:00:00Z";
      "2026-02-29T00:00:00Z";
      "2024-02-30T00:00:00Z";
      "2026-04-31T00:00:00Z";
      "2026-06-31T00:00:00Z";
      "2026-09-31T00:00:00Z";
      "2026-11-31T00:00:00Z";
      "2026-10-31T24:00:00Z";
      "2026-10-31T14:60:00Z";
      "2026-10-31T14:05:99Z";
      "202a-10-31T14:05:09Z";
      "2026-10-31T14:05:0/Z";
      "2026-10-31T14:05:0:Z";
      "\xff\xfe-10-31T14:05:09Z";
    ]

let prop_timestamp_matches_reference =
  let well_formed_gen =
    Gen.map
      (fun ((y, m, d), (hh, mm, ss)) ->
        Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02dZ" y m d hh mm ss)
      (Gen.pair
         (Gen.triple (Gen.int_range 0 9999) (Gen.int_range 1 12)
            (Gen.int_range 1 28))
         (Gen.triple (Gen.int_range 0 23) (Gen.int_range 0 59)
            (Gen.int_range 0 59)))
  in
  let ts_gen =
    Gen.oneof
      [
        one_char_edit well_formed_gen
          (Gen.oneof_list
             [ '0'; '1'; '9'; '-'; ':'; 'T'; 't'; 'Z'; 'z'; '+'; '.'; ' ' ]);
        Gen.map
          (fun ((y, m, d), (hh, mm, ss)) ->
            Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02dZ" y m d hh mm ss)
          (Gen.pair
             (Gen.triple
                (Gen.oneof
                   [
                     Gen.oneof_list
                       [ 0; 100; 400; 1900; 2000; 2024; 2026; 2100; 9999 ];
                     Gen.int_range 0 9999;
                   ])
                (Gen.int_range 0 13) (Gen.int_range 0 32))
             (Gen.triple (Gen.int_range 0 25) (Gen.int_range 0 61)
                (Gen.int_range 0 61)));
        Gen.string_size ~gen:Gen.char (Gen.int_range 0 30);
      ]
  in
  property ~count:1000
    ~name:"Timestamp.is_valid agrees with RFC 3339 narrowed calendar reference"
    ~print:String.escaped ts_gen (fun s ->
      Timestamp.is_valid s = ref_is_valid_timestamp s)

(* @verifies object-store#write-no-agent-statements@r1
   Tests Agent_marker.is_agent_execution for unbound markers, empty markers,
   exact case-sensitive matches, and non-matching names. *)
let test_agent_marker_unit () =
  Alcotest.(check bool)
    "unbound markers with empty vars" false
    (Agent_marker.is_agent_execution ~markers:None ~variable_names:[]);
  Alcotest.(check bool)
    "unbound markers with vars" false
    (Agent_marker.is_agent_execution ~markers:None
       ~variable_names:[ "CLAUDECODE"; "AGENT" ]);
  Alcotest.(check bool)
    "empty marker set" false
    (Agent_marker.is_agent_execution ~markers:(Some [])
       ~variable_names:[ "CLAUDECODE" ]);
  let markers = Some [ "CLAUDECODE"; "AGENT_RUN" ] in
  Alcotest.(check bool)
    "no matching var" false
    (Agent_marker.is_agent_execution ~markers ~variable_names:[ "PATH"; "HOME" ]);
  Alcotest.(check bool)
    "exact match first" true
    (Agent_marker.is_agent_execution ~markers
       ~variable_names:[ "PATH"; "CLAUDECODE" ]);
  Alcotest.(check bool)
    "exact match second" true
    (Agent_marker.is_agent_execution ~markers ~variable_names:[ "AGENT_RUN" ]);
  Alcotest.(check bool)
    "case sensitive" false
    (Agent_marker.is_agent_execution ~markers
       ~variable_names:[ "claudecode"; "Agent_Run" ]);
  Alcotest.(check bool)
    "no prefix or suffix match" false
    (Agent_marker.is_agent_execution ~markers
       ~variable_names:[ "CLAUDECODE_1"; "MY_CLAUDECODE"; "CLAUDE" ]);
  Alcotest.(check bool)
    "empty string marker matches empty variable name" true
    (Agent_marker.is_agent_execution ~markers:(Some [ "" ])
       ~variable_names:[ "" ])

let prop_agent_marker_matches_reference =
  let name_gen =
    Gen.oneof_list [ "A"; "a"; "B"; "AGENT"; "CLAUDECODE"; "PATH"; ""; "é" ]
  in
  let list_gen = Gen.list_size (Gen.int_range 0 5) name_gen in
  property ~count:300
    ~name:"Agent_marker.is_agent_execution matches exact set intersection"
    ~print:(fun _ -> "agent marker case")
    (Gen.pair (Gen.option list_gen) list_gen)
    (fun (markers, variable_names) ->
      let expected =
        match markers with
        | None -> false
        | Some ms -> List.exists (fun v -> List.mem v ms) variable_names
      in
      Agent_marker.is_agent_execution ~markers ~variable_names = expected)

module Fake_fs = struct
  type node = Dir | Regular of string | Symlink | Other

  type call =
    | Inspect of string list
    | Ensure_dir of string list
    | Write_new_object of string list * string
    | Write_local_file of string list * string
    | Delete_regular_file of string list

  let nodes : (string list, node) Hashtbl.t = Hashtbl.create 32
  let log : call list ref = ref []

  let inspect_override :
      (string list -> (Store_fs.inspected, Store_fs.failure) result option) ref
      =
    ref (fun _ -> None)

  let write_override : (call -> (unit, Store_fs.write_error) result option) ref
      =
    ref (fun _ -> None)

  let reset ?(inspect_fault = fun _ -> None) ?(write_fault = fun _ -> None)
      entries =
    Hashtbl.clear nodes;
    log := [];
    inspect_override := inspect_fault;
    write_override := write_fault;
    List.iter (fun (k, v) -> Hashtbl.replace nodes k v) entries

  let calls () = List.rev !log

  let rec prefixes_rev = function
    | [] -> []
    | [ _ ] -> []
    | x :: xs ->
        let rest = prefixes_rev xs in
        [ x ] :: List.map (fun p -> x :: p) rest

  let proper_ancestors names = prefixes_rev names

  let inspect ~root:_ names =
    log := Inspect names :: !log;
    match !inspect_override names with
    | Some res -> res
    | None -> (
        let rec check_anc = function
          | [] -> None
          | anc :: rest -> (
              match Hashtbl.find_opt nodes anc with
              | Some Dir -> check_anc rest
              | None -> Some Store_fs.Missing
              | Some (Regular _ | Symlink | Other) ->
                  Some (Store_fs.Blocked_ancestor anc))
        in
        match check_anc (proper_ancestors names) with
        | Some r -> Ok r
        | None -> (
            match Hashtbl.find_opt nodes names with
            | None -> Ok Store_fs.Missing
            | Some Dir -> Ok Store_fs.Directory
            | Some (Regular s) -> Ok (Store_fs.Regular s)
            | Some Symlink -> Ok Store_fs.Symbolic_link
            | Some Other -> Ok Store_fs.Other_kind))

  let ensure_dir_internal names =
    let rec go prefix = function
      | [] -> Ok ()
      | seg :: rest -> (
          let cur = prefix @ [ seg ] in
          match Hashtbl.find_opt nodes cur with
          | Some Dir -> go cur rest
          | None ->
              Hashtbl.replace nodes cur Dir;
              go cur rest
          | Some (Regular _ | Symlink | Other) ->
              Error (Store_fs.Ancestor_not_directory cur))
    in
    go [] names

  let ensure_dir ~root:_ names =
    let c = Ensure_dir names in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> (
        match names with
        | ".sinter" :: _ -> ensure_dir_internal names
        | _ -> Error Store_fs.Not_in_store)

  let parent_of names =
    match List.rev names with
    | [] | [ _ ] -> []
    | _ :: rev_parent -> List.rev rev_parent

  let write_new_object ~root:_ names bytes =
    let c = Write_new_object (names, bytes) in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> (
        match names with
        | ".sinter" :: "objects" :: _ :: _ -> (
            match ensure_dir_internal (parent_of names) with
            | Error e -> Error e
            | Ok () -> (
                match Hashtbl.find_opt nodes names with
                | Some _ -> Error Store_fs.Target_exists
                | None ->
                    Hashtbl.replace nodes names (Regular bytes);
                    Ok ()))
        | _ -> Error Store_fs.Not_in_store)

  let write_local_file ~root:_ names bytes =
    let c = Write_local_file (names, bytes) in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> (
        match names with
        | ".sinter" :: "local" :: _ :: _ -> (
            match ensure_dir_internal (parent_of names) with
            | Error e -> Error e
            | Ok () -> (
                match Hashtbl.find_opt nodes names with
                | None | Some (Regular _) ->
                    Hashtbl.replace nodes names (Regular bytes);
                    Ok ()
                | Some (Dir | Symlink | Other) ->
                    Error Store_fs.Target_not_regular))
        | _ -> Error Store_fs.Not_in_store)

  let delete_regular_file ~root:_ names =
    let c = Delete_regular_file names in
    log := c :: !log;
    match !write_override c with
    | Some res -> res
    | None -> (
        match names with
        | ".sinter" :: _ :: _ -> (
            let rec check_anc = function
              | [] -> Ok ()
              | anc :: rest -> (
                  match Hashtbl.find_opt nodes anc with
                  | Some Dir -> check_anc rest
                  | None -> Error (Store_fs.Ancestor_missing anc)
                  | Some (Regular _ | Symlink | Other) ->
                      Error (Store_fs.Ancestor_not_directory anc))
            in
            match check_anc (proper_ancestors names) with
            | Error e -> Error e
            | Ok () -> (
                match Hashtbl.find_opt nodes names with
                | None -> Error Store_fs.Target_missing
                | Some (Regular _) ->
                    Hashtbl.remove nodes names;
                    Ok ()
                | Some (Dir | Symlink | Other) ->
                    Error Store_fs.Target_not_regular))
        | _ -> Error Store_fs.Not_in_store)
end

module Fake_write = Store_write.Make (Fake_fs)
module Posix_write = Store_write.Make (Store_fs.Posix)

let fake_object_entries o =
  let op = Object_path.of_object o in
  let names = Object_path.names op in
  let d = List.nth names 2 in
  [
    ([ ".sinter" ], Fake_fs.Dir);
    ([ ".sinter"; "objects" ], Fake_fs.Dir);
    ([ ".sinter"; "objects"; d ], Fake_fs.Dir);
    (names, Fake_fs.Regular (Object.bytes o));
  ]

let no_mutating_calls () =
  List.for_all
    (function Fake_fs.Inspect _ -> true | _ -> false)
    (Fake_fs.calls ())

let no_inspect_calls calls =
  List.for_all (function Fake_fs.Inspect _ -> false | _ -> true) calls

let show_step = function
  | Store_write.Create -> "Create"
  | Store_write.Unchanged -> "Unchanged"
  | Store_write.Replace -> "Replace"
  | Store_write.Delete -> "Delete"
  | Store_write.Already_absent -> "Already_absent"

let show_refusal = function
  | Store_write.Not_stored_kind id ->
      "Not_stored_kind " ^ Content_id.to_string id
  | Store_write.Agent_statement id ->
      "Agent_statement " ^ Content_id.to_string id
  | Store_write.Invalid_timestamp id ->
      "Invalid_timestamp " ^ Content_id.to_string id
  | Store_write.Void_not_accepted id ->
      "Void_not_accepted " ^ Content_id.to_string id
  | Store_write.Delete_not_withdrawn id ->
      "Delete_not_withdrawn " ^ Content_id.to_string id
  | Store_write.Not_local_path p -> "Not_local_path " ^ path_str p
  | Store_write.Conflict p -> "Conflict " ^ path_str p
  | Store_write.Blocked { path; at } ->
      Printf.sprintf "Blocked (%s, [%s])" (path_str path)
        (String.concat "; " at)
  | Store_write.Read_error { names } ->
      Printf.sprintf "Read_error [%s]" (String.concat "; " names)
  | Store_write.Limit { names; _ } ->
      Printf.sprintf "Limit [%s]" (String.concat "; " names)

let show_plan plan = List.map (fun (p, st) -> (path_str p, show_step st)) plan
let ( / ) = Filename.concat

type posix_node =
  | PDir of (string * posix_node) list
  | PFile of string
  | PLink of string
  | PFifo
  | PMode of int * posix_node

let rec build_posix path = function
  | PDir entries ->
      Unix.mkdir path 0o755;
      List.iter (fun (name, node) -> build_posix (path / name) node) entries
  | PFile content ->
      Out_channel.with_open_bin path (fun ch ->
          Out_channel.output_string ch content)
  | PLink target -> Unix.symlink target path
  | PFifo -> Unix.mkfifo path 0o644
  | PMode (mode, node) ->
      build_posix path node;
      Unix.chmod path mode

let rec remove_posix path =
  match Unix.lstat path with
  | { Unix.st_kind = Unix.S_DIR; _ } ->
      Unix.chmod path 0o700;
      Array.iter (fun name -> remove_posix (path / name)) (Sys.readdir path);
      Unix.rmdir path
  | _ -> Unix.unlink path
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()

let as_root = Unix.geteuid () = 0

let with_posix_tree ~tree ?(outside = PDir [ ("secret", PFile "outside") ]) f =
  let base = Filename.temp_dir "sinter-object-store" "" in
  Fun.protect
    ~finally:(fun () -> remove_posix base)
    (fun () ->
      build_posix (base / "outside") outside;
      build_posix (base / "tree") tree;
      f ~base ~root:(base / "tree"))

let read_file_bytes path = In_channel.with_open_bin path In_channel.input_all

let rec snapshot_posix ~skip path =
  if skip path then []
  else
    match Unix.lstat path with
    | { Unix.st_kind = Unix.S_DIR; st_perm; _ } ->
        let names =
          match Sys.readdir path with
          | arr -> List.sort String.compare (Array.to_list arr)
          | exception Sys_error _ -> []
        in
        (path, Printf.sprintf "dir %o" st_perm)
        :: List.concat_map (fun n -> snapshot_posix ~skip (path / n)) names
    | { Unix.st_kind = Unix.S_REG; st_perm; _ } ->
        let body =
          try read_file_bytes path with Sys_error _ -> "<unreadable>"
        in
        [ (path, Printf.sprintf "file %o %S" st_perm body) ]
    | { Unix.st_kind = Unix.S_LNK; _ } ->
        [ (path, "link " ^ Unix.readlink path) ]
    | { Unix.st_perm; _ } -> [ (path, Printf.sprintf "other %o" st_perm) ]

(* @verifies object-store#write-object-files@r1
   Tests writing new object files, no-op on existing equal regular files
   including on a 0555 read-only Posix store, blocking files and symlinks at
   every ancestor and target path, and system write errors. *)
let test_write_object_files () =
  let a = approval_obj ~ts:"2026-10-31T14:10:00Z" "Ada" req_id in
  let op = Object_path.of_object a in
  let p = Object_path.to_path op in
  let names = Object_path.names op in
  let d = List.nth names 2 in
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object a ]
   with
  | Error _ -> Alcotest.fail "new object write should prepare"
  | Ok prep ->
      Alcotest.(check bool)
        "prepare makes no writes" true (no_mutating_calls ());
      Alcotest.(check (list (pair string string)))
        "plan has Create"
        [ (path_str p, "Create") ]
        (show_plan (Fake_write.plan prep));
      Fake_fs.log := [];
      Alcotest.(check bool)
        "apply returns Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check bool)
        "apply makes no inspect" true
        (no_inspect_calls (Fake_fs.calls ()));
      Alcotest.(check bool)
        "exact canonical bytes written" true
        (Hashtbl.find_opt Fake_fs.nodes names
        = Some (Fake_fs.Regular (Object.bytes a))));
  Fake_fs.reset (fake_object_entries a);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object a ]
   with
  | Error _ -> Alcotest.fail "existing equal object should prepare"
  | Ok prep ->
      Alcotest.(check (list (pair string string)))
        "plan has Unchanged"
        [ (path_str p, "Unchanged") ]
        (show_plan (Fake_write.plan prep));
      Fake_fs.log := [];
      Alcotest.(check bool)
        "apply returns Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check int)
        "Unchanged makes zero Fs calls" 0
        (List.length (Fake_fs.calls ())));
  List.iter
    (fun (label, entries, expected_at) ->
      Fake_fs.reset entries;
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object a ]
      with
      | Error (Store_write.Blocked { path = bp; at }) ->
          Alcotest.(check string) (label ^ " path") (path_str p) (path_str bp);
          Alcotest.(check (list string)) (label ^ " at") expected_at at;
          Alcotest.(check bool)
            (label ^ " no writes") true (no_mutating_calls ())
      | _ -> Alcotest.failf "%s: expected Blocked" label)
    [
      ( "regular file at .sinter",
        [ ([ ".sinter" ], Fake_fs.Regular "x") ],
        [ ".sinter" ] );
      ("symlink at .sinter", [ ([ ".sinter" ], Fake_fs.Symlink) ], [ ".sinter" ]);
      ( "regular file at .sinter/objects",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Regular "x");
        ],
        [ ".sinter"; "objects" ] );
      ( "symlink at <2hex>",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d ], Fake_fs.Symlink);
        ],
        [ ".sinter"; "objects"; d ] );
      ( "different regular file at target",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d ], Fake_fs.Dir);
          (names, Fake_fs.Regular "different");
        ],
        names );
      ( "symlink at target",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d ], Fake_fs.Dir);
          (names, Fake_fs.Symlink);
        ],
        names );
      ( "directory at target",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d ], Fake_fs.Dir);
          (names, Fake_fs.Dir);
        ],
        names );
      ( "other kind at target",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d ], Fake_fs.Dir);
          (names, Fake_fs.Other);
        ],
        names );
    ];
  with_posix_tree ~tree:(PDir []) (fun ~base ~root ->
      let before_out =
        snapshot_posix ~skip:(String.equal (root / ".sinter")) base
      in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Write_object a ]
       with
      | Ok prep ->
          Alcotest.(check bool)
            "Posix apply new object Ok" true
            (Result.is_ok (Posix_write.apply prep));
          let on_disk = read_file_bytes (root / path_str p) in
          Alcotest.(check string)
            "Posix file bytes exact" (Object.bytes a) on_disk
      | Error _ -> Alcotest.fail "Posix new object prepare failed");
      let after_out =
        snapshot_posix ~skip:(String.equal (root / ".sinter")) base
      in
      Alcotest.(check (list (pair string string)))
        "nothing outside .sinter modified" before_out after_out);
  if not as_root then
    with_posix_tree
      ~tree:
        (PDir
           [
             ( ".sinter",
               PMode
                 ( 0o555,
                   PDir
                     [
                       ( "objects",
                         PMode
                           ( 0o555,
                             PDir
                               [
                                 ( d,
                                   PMode
                                     ( 0o555,
                                       PDir
                                         [
                                           ( Object_path.hex op ^ ".json",
                                             PFile (Object.bytes a) );
                                         ] ) );
                               ] ) );
                     ] ) );
           ])
      (fun ~base ~root ->
        let before = snapshot_posix ~skip:(fun _ -> false) base in
        (match
           Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
             ~agent_execution:false
             [ Store_write.Write_object a ]
         with
        | Ok prep ->
            Alcotest.(check (list (pair string string)))
              "read-only equal file is Unchanged"
              [ (path_str p, "Unchanged") ]
              (show_plan (Posix_write.plan prep));
            Alcotest.(check bool)
              "read-only equal file apply Ok" true
              (Result.is_ok (Posix_write.apply prep))
        | Error _ -> Alcotest.fail "read-only equal file should succeed");
        let after = snapshot_posix ~skip:(fun _ -> false) base in
        Alcotest.(check (list (pair string string)))
          "read-only store unchanged" before after);
  with_posix_tree
    ~tree:
      (PDir
         [
           ("real.json", PFile (Object.bytes a));
           ( ".sinter",
             PDir
               [
                 ( "objects",
                   PDir
                     [
                       ( d,
                         PDir
                           [
                             ( Object_path.hex op ^ ".json",
                               PLink "../../../real.json" );
                           ] );
                     ] );
               ] );
         ])
    (fun ~base ~root ->
      let before = snapshot_posix ~skip:(fun _ -> false) base in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Write_object a ]
       with
      | Error (Store_write.Blocked { path = bp; at }) ->
          Alcotest.(check string)
            "symlink to equal bytes path" (path_str p) (path_str bp);
          Alcotest.(check (list string)) "symlink to equal bytes at" names at
      | _ ->
          Alcotest.fail
            "symlink at object path pointing to equal bytes must be Blocked");
      let after = snapshot_posix ~skip:(fun _ -> false) base in
      Alcotest.(check (list (pair string string)))
        "symlink tree unchanged" before after);
  with_posix_tree
    ~tree:
      (PDir
         [
           ( ".sinter",
             PDir
               [
                 ( "objects",
                   PDir [ (d, PDir [ (Object_path.hex op ^ ".json", PFifo) ]) ]
                 );
               ] );
         ])
    (fun ~base ~root ->
      let before = snapshot_posix ~skip:(fun _ -> false) base in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Write_object a ]
       with
      | Error (Store_write.Blocked { path = bp; at }) ->
          Alcotest.(check string) "FIFO target path" (path_str p) (path_str bp);
          Alcotest.(check (list string)) "FIFO target at" names at
      | Ok _ -> Alcotest.fail "FIFO at object path must be Blocked"
      | Error r -> Alcotest.failf "FIFO at object path gave %s" (show_refusal r));
      let after = snapshot_posix ~skip:(fun _ -> false) base in
      Alcotest.(check (list (pair string string)))
        "FIFO tree unchanged" before after);
  if not as_root then
    with_posix_tree
      ~tree:(PDir [ (".sinter", PDir [ ("objects", PMode (0o555, PDir [])) ]) ])
      (fun ~base ~root ->
        let before = snapshot_posix ~skip:(fun _ -> false) base in
        (match
           Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
             ~agent_execution:false
             [ Store_write.Write_object a ]
         with
        | Ok prep -> (
            match Posix_write.apply prep with
            | Error
                {
                  path = fp;
                  error = Store_fs.System { error = Unix.EACCES; _ };
                  applied;
                } ->
                Alcotest.(check string)
                  "EACCES failing path" (path_str p) (path_str fp);
                Alcotest.(check int) "EACCES applied=0" 0 applied
            | _ ->
                Alcotest.fail
                  "read-only objects dir must fail apply with EACCES")
        | Error r ->
            Alcotest.failf "read-only new write prepare gave %s"
              (show_refusal r));
        let after = snapshot_posix ~skip:(fun _ -> false) base in
        Alcotest.(check (list (pair string string)))
          "read-only objects dir unchanged after EACCES" before after)

(* @verifies object-store#write-only-accepted-records@r1
   Tests refusal of non-stored kinds, invalid statement timestamps, missing or
   blocked void targets, and revises-edge mismatches, and acceptance of valid
   timestamps, arbitrary extension timestamps, base-store void targets, and v=2
   extension targets without revises. *)
let test_write_only_accepted_records () =
  let non_stored =
    [
      Option.get (Object.name (text_of "billing#cap"));
      Option.get
        (Object.pin ~name:(text_of "billing#cap") ~label:(text_of "r1"));
      Option.get (Object.ext ~external_ref:(text_of "rfc/3339"));
      Option.get
        (Object.declared_item ~kind:Kw.Req ~name:(text_of "billing#cap")
           ~label:(Some (text_of "r1"))
           ~text:(text_of "Cap.") ~deprecated:false ~items:[] ~citations:[]);
      Option.get
        (Object.example ~parent_name:(text_of "billing#cap") ~index:1
           ~text:(text_of "Ex.") ~cites:[]);
    ]
  in
  List.iter
    (fun o ->
      Fake_fs.reset [];
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object o ]
      with
      | Error (Store_write.Not_stored_kind id) ->
          Alcotest.(check string)
            "not stored kind ID"
            (Content_id.to_string (Object.content_id o))
            (Content_id.to_string id);
          Alcotest.(check int)
            "zero inspect calls" 0
            (List.length (Fake_fs.calls ()))
      | _ -> Alcotest.fail "expected Not_stored_kind")
    non_stored;
  let bad_ts_objs =
    [
      approval_obj ~ts:"2026-10-31t14:10:00Z" "Ada" req_id;
      decline_obj ~ts:"2026-10-31T14:10:00+00:00" "Bo" req_id;
      void_obj ~ts:"2026-02-29T00:00:00Z" "Ada" "r"
        (Object.content_id (approval_obj "Ada" req_id));
      approval_obj ~ts:"2026-10-31T23:59:60Z" "Ada" req_id;
    ]
  in
  List.iter
    (fun o ->
      Fake_fs.reset [];
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object o ]
      with
      | Error (Store_write.Invalid_timestamp id) ->
          Alcotest.(check string)
            "invalid ts ID"
            (Content_id.to_string (Object.content_id o))
            (Content_id.to_string id)
      | _ -> Alcotest.fail "expected Invalid_timestamp")
    bad_ts_objs;
  let ext_any_ts =
    ext_obj_v1 ~extra:[ ("ts", S.string "not-a-timestamp") ] "acme/note"
  in
  Fake_fs.reset [];
  Alcotest.(check bool)
    "extension allows arbitrary ts" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object ext_any_ts ]));
  let a1 = approval_obj "Ada" req_id in
  let d1 = decline_obj ~revises:[ Object.content_id a1 ] "Bo" req_id in
  let v_d1_ok =
    void_obj ~revises:[ Object.content_id a1 ] "Bo" "r" (Object.content_id d1)
  in
  let v_d1_bad = void_obj "Bo" "r" (Object.content_id d1) in
  let v_a1_extra =
    void_obj ~revises:[ Object.content_id d1 ] "Ada" "r" (Object.content_id a1)
  in
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_d1_ok ]
   with
  | Error (Store_write.Void_not_accepted id) ->
      Alcotest.(check string)
        "missing target refused"
        (Content_id.to_string (Object.content_id v_d1_ok))
        (Content_id.to_string id)
  | _ -> Alcotest.fail "void with missing target must be Void_not_accepted");
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object d1; Store_write.Write_object v_d1_ok ]
   with
  | Error (Store_write.Void_not_accepted _) -> ()
  | _ ->
      Alcotest.fail
        "void whose target is only in the same batch (not on disk or base) \
         must be Void_not_accepted");
  let base_d1 = Store.add Store.empty d1 in
  Fake_fs.reset [];
  Alcotest.(check bool)
    "void targeting file in base when absent on disk is accepted" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:(Some base_d1)
          ~persons:Persons.unbound ~agent_execution:false
          [ Store_write.Write_object v_d1_ok ]));
  Fake_fs.reset [];
  Alcotest.(check bool)
    "void write succeeds even when void author not in persons" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:(Some base_d1)
          ~persons:(Persons.listed []) ~agent_execution:false
          [ Store_write.Write_object v_d1_ok ]));
  let d1_names = Object_path.names (Object_path.of_object d1) in
  let d1_dir = List.nth d1_names 2 in
  List.iter
    (fun (label, entries) ->
      Fake_fs.reset entries;
      match
        Fake_write.prepare ~root:"r" ~base:(Some base_d1)
          ~persons:Persons.unbound ~agent_execution:false
          [ Store_write.Write_object v_d1_ok ]
      with
      | Error (Store_write.Void_not_accepted _) -> ()
      | _ ->
          Alcotest.failf
            "%s: base fallback must not apply when target or ancestor is \
             occupied on disk"
            label)
    [
      ( "non-directory ancestor at target <2hex>",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d1_dir ], Fake_fs.Regular "x");
        ] );
      ( "symlink at target path",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d1_dir ], Fake_fs.Dir);
          (d1_names, Fake_fs.Symlink);
        ] );
      ( "corrupt file at target path",
        [
          ([ ".sinter" ], Fake_fs.Dir);
          ([ ".sinter"; "objects" ], Fake_fs.Dir);
          ([ ".sinter"; "objects"; d1_dir ], Fake_fs.Dir);
          (d1_names, Fake_fs.Regular "corrupt");
        ] );
    ];
  Fake_fs.reset (fake_object_entries d1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_d1_bad ]
   with
  | Error (Store_write.Void_not_accepted _) -> ()
  | _ -> Alcotest.fail "void missing revises must be Void_not_accepted");
  Fake_fs.reset (fake_object_entries a1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_a1_extra ]
   with
  | Error (Store_write.Void_not_accepted _) -> ()
  | _ -> Alcotest.fail "void with extra revises must be Void_not_accepted");
  let e1 = ext_obj_v1 ~revises:[ Object.content_id a1 ] "acme/review" in
  let v_e1_bad = void_obj "Ada" "r" (Object.content_id e1) in
  let v_e1_ok =
    void_obj ~revises:[ Object.content_id a1 ] "Ada" "r" (Object.content_id e1)
  in
  Fake_fs.reset (fake_object_entries e1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_e1_bad ]
   with
  | Error (Store_write.Void_not_accepted _) -> ()
  | _ -> Alcotest.fail "v=1 extension void missing revises must be refused");
  Alcotest.(check bool)
    "v=1 extension void with matching revises accepted" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object v_e1_ok ]));
  let e2 =
    ext_obj_v2
      ~extra:
        [
          ( "edges",
            Json.array
              [
                S.object_
                  [
                    ("kind", S.string "revises");
                    ( "to",
                      S.string (Content_id.to_string (Object.content_id a1)) );
                  ];
              ] );
        ]
      "acme/review"
  in
  let v_e2 = void_obj "Ada" "r" (Object.content_id e2) in
  Fake_fs.reset (fake_object_entries e2);
  Alcotest.(check bool)
    "v=2 extension void without revises accepted" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object v_e2 ]));
  let e_mixed =
    ext_obj_v1
      ~extra:
        [
          ( "edges",
            Json.array
              [
                S.object_
                  [
                    ("kind", S.string "acme/checks");
                    ("to", S.string (Content_id.to_string req_id));
                  ];
                S.object_
                  [
                    ("kind", S.string "revises");
                    ( "to",
                      S.string (Content_id.to_string (Object.content_id a1)) );
                  ];
              ] );
        ]
      "acme/review"
  in
  let v_mixed_ok =
    void_obj
      ~revises:[ Object.content_id a1 ]
      "Ada" "r"
      (Object.content_id e_mixed)
  in
  let v_mixed_all =
    void_obj
      ~revises:[ Object.content_id a1; req_id ]
      "Ada" "r"
      (Object.content_id e_mixed)
  in
  Fake_fs.reset (fake_object_entries e_mixed);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_mixed_ok ]
   with
  | Ok prep ->
      Alcotest.(check (list (pair string string)))
        "void copying only the revises edge of a v=1 extension plans Create"
        [ (Object_path.to_string (Object_path.of_object v_mixed_ok), "Create") ]
        (show_plan (Fake_write.plan prep))
  | Error r ->
      Alcotest.failf "void copying only the revises edge gave %s"
        (show_refusal r));
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_mixed_all ]
   with
  | Error (Store_write.Void_not_accepted id) ->
      Alcotest.(check string)
        "void copying a non-revises edge target as revises refused"
        (Content_id.to_string (Object.content_id v_mixed_all))
        (Content_id.to_string id)
  | Ok _ ->
      Alcotest.fail
        "void that copies the acme/checks target as a revises edge must be \
         Void_not_accepted"
  | Error r ->
      Alcotest.failf "void copying every edge target gave %s" (show_refusal r));
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:(Some Store.empty)
       ~persons:Persons.unbound ~agent_execution:false
       [ Store_write.Write_object v_d1_ok ]
   with
  | Error (Store_write.Void_not_accepted id) ->
      Alcotest.(check string)
        "void target absent on disk and in the base store refused"
        (Content_id.to_string (Object.content_id v_d1_ok))
        (Content_id.to_string id);
      Alcotest.(check bool)
        "no writes after refused void" true (no_mutating_calls ())
  | Ok _ ->
      Alcotest.fail
        "void whose target is in neither the tree nor the base must be refused"
  | Error r ->
      Alcotest.failf "void target absent from the base gave %s" (show_refusal r));
  let wrong_kind_id =
    cid_of ("decline:" ^ Content_id.hex (Object.content_id a1))
  in
  let v_wrong_kind = void_obj "Ada" "wrong kind" wrong_kind_id in
  Fake_fs.reset (fake_object_entries a1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_wrong_kind ]
   with
  | Error (Store_write.Void_not_accepted _) -> ()
  | Ok _ ->
      Alcotest.fail
        "void naming wrong kind word for disk object must be Void_not_accepted"
  | Error r -> Alcotest.failf "void wrong kind word gave %s" (show_refusal r));
  let a2 = approval_obj "Bo" req_id in
  let d_multi =
    decline_obj
      ~revises:[ Object.content_id a1; Object.content_id a2 ]
      "Bo" req_id
  in
  let v_multi_ok =
    void_obj
      ~revises:[ Object.content_id a2; Object.content_id a1 ]
      "Bo" "r"
      (Object.content_id d_multi)
  in
  let v_multi_partial =
    void_obj
      ~revises:[ Object.content_id a1 ]
      "Bo" "r"
      (Object.content_id d_multi)
  in
  Fake_fs.reset (fake_object_entries d_multi);
  Alcotest.(check bool)
    "void with matching multi-element revises set accepted" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object v_multi_ok ]));
  match
    Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
      ~agent_execution:false
      [ Store_write.Write_object v_multi_partial ]
  with
  | Error (Store_write.Void_not_accepted _) -> ()
  | Ok _ -> Alcotest.fail "partial revises copy must be Void_not_accepted"
  | Error r -> Alcotest.failf "partial revises copy gave %s" (show_refusal r)

(* @verifies object-store#write-no-agent-statements@r1
   Tests that agent executions refuse approval, decline, and void writes even
   when equal files already exist on disk, while allowing extension records,
   local operations, and authorized deletions. *)
let test_write_no_agent_statements () =
  let a = approval_obj "Ada" req_id in
  let d = decline_obj "Bo" req_id in
  let v = void_obj "Ada" "r" (Object.content_id a) in
  let ext = ext_obj_v1 ~extra:[ ("agent", S.string "bot") ] "acme/note" in
  List.iter
    (fun stmt ->
      Fake_fs.reset (fake_object_entries stmt);
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:true
          [ Store_write.Write_object stmt ]
      with
      | Error (Store_write.Agent_statement id) ->
          Alcotest.(check string)
            "agent statement ID"
            (Content_id.to_string (Object.content_id stmt))
            (Content_id.to_string id);
          Alcotest.(check int)
            "refused before inspecting disk" 0
            (List.length (Fake_fs.calls ()))
      | _ -> Alcotest.fail "agent execution must refuse core statement")
    [ a; d; v ];
  let local_p = path_of ".sinter/local/state.json" in
  Fake_fs.reset (fake_object_entries a @ fake_object_entries v);
  match
    Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
      ~agent_execution:true
      [
        Store_write.Write_object ext;
        Store_write.Write_local { path = local_p; bytes = "{}" };
        Store_write.Delete_object
          { id = Object.content_id a; void = Object.content_id v };
      ]
  with
  | Ok prep ->
      Alcotest.(check bool)
        "agent execution allows extension, local, and authorized delete" true
        (Result.is_ok (Fake_write.apply prep))
  | Error _ ->
      Alcotest.fail
        "agent execution should allow extension record, local write, and \
         authorized delete"

(* @verifies object-store#{limit-store-writes@r1, keep-store-files-unchanged@r1}
   Tests that local operations reject non-local paths, symlink escapes outside
   .sinter are refused without modifying outside files, and existing store
   files are never modified. *)
let test_limit_writes_and_keep_unchanged () =
  List.iter
    (fun p_str ->
      let p = path_of p_str in
      Fake_fs.reset [];
      (match
         Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Write_local { path = p; bytes = "x" } ]
       with
      | Error (Store_write.Not_local_path rp) ->
          Alcotest.(check string) "write not local" p_str (path_str rp);
          Alcotest.(check int) "no fs calls" 0 (List.length (Fake_fs.calls ()))
      | _ -> Alcotest.failf "expected Not_local_path for write %s" p_str);
      Fake_fs.reset [];
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Delete_local p ]
      with
      | Error (Store_write.Not_local_path rp) ->
          Alcotest.(check string) "delete not local" p_str (path_str rp);
          Alcotest.(check int) "no fs calls" 0 (List.length (Fake_fs.calls ()))
      | _ -> Alcotest.failf "expected Not_local_path for delete %s" p_str)
    [
      "docs/a.md";
      ".sinter";
      ".sinter/local";
      ".sinter/LOCAL/a.json";
      ".sinter/plugins/a.json";
      ".sinter/objects/a0/a0000000000000000000000000000000.json";
    ];
  let a = approval_obj "Ada" req_id in
  let op = Object_path.of_object a in
  let d = List.nth (Object_path.names op) 2 in
  with_posix_tree
    ~tree:(PDir [ (".sinter", PLink "../outside") ])
    (fun ~base ~root ->
      let before = snapshot_posix ~skip:(fun _ -> false) base in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [
             Store_write.Write_local
               { path = path_of ".sinter/local/secret"; bytes = "pwned" };
           ]
       with
      | Error (Store_write.Blocked { at = [ ".sinter" ]; _ }) -> ()
      | _ -> Alcotest.fail "symlink .sinter must block local write");
      let after = snapshot_posix ~skip:(fun _ -> false) base in
      Alcotest.(check (list (pair string string)))
        "outside untouched on .sinter symlink" before after);
  with_posix_tree
    ~tree:
      (PDir
         [
           ( ".sinter",
             PDir
               [
                 ( "objects",
                   PDir
                     [
                       ( d,
                         PDir
                           [ (Object_path.hex op ^ ".json", PFile "existing") ]
                       );
                     ] );
               ] );
         ])
    (fun ~base ~root ->
      let before = snapshot_posix ~skip:(fun _ -> false) base in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Write_object a ]
       with
      | Error (Store_write.Blocked _) -> ()
      | _ -> Alcotest.fail "differing existing store file must be Blocked");
      let after = snapshot_posix ~skip:(fun _ -> false) base in
      Alcotest.(check (list (pair string string)))
        "existing store file unchanged" before after);
  with_posix_tree
    ~tree:
      (PDir [ (".sinter", PDir [ ("local", PDir [ ("f", PFile "old") ]) ]) ])
    (fun ~base ~root ->
      let before_out =
        snapshot_posix ~skip:(String.equal (root / ".sinter")) base
      in
      let lp = path_of ".sinter/local/f" in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Write_local { path = lp; bytes = "new" } ]
       with
      | Ok prep ->
          Alcotest.(check (list (pair string string)))
            "existing local file is Replace"
            [ (".sinter/local/f", "Replace") ]
            (show_plan (Posix_write.plan prep));
          Alcotest.(check bool)
            "local Replace apply Ok" true
            (Result.is_ok (Posix_write.apply prep));
          Alcotest.(check string)
            "local content replaced" "new"
            (read_file_bytes (root / ".sinter/local/f"))
      | Error _ -> Alcotest.fail "local replace prepare failed");
      let after_out =
        snapshot_posix ~skip:(String.equal (root / ".sinter")) base
      in
      Alcotest.(check (list (pair string string)))
        "nothing outside .sinter modified on local replace" before_out after_out);
  with_posix_tree
    ~tree:
      (PDir [ (".sinter", PDir [ ("local", PDir [ ("f", PFile "old") ]) ]) ])
    (fun ~base:_ ~root ->
      let nested = path_of ".sinter/local/sub/deep/file.json" in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Write_local { path = nested; bytes = "nested" } ]
       with
      | Ok prep ->
          Alcotest.(check bool)
            "nested local Create apply Ok" true
            (Result.is_ok (Posix_write.apply prep));
          Alcotest.(check string)
            "nested local content" "nested"
            (read_file_bytes (root / ".sinter/local/sub/deep/file.json"))
      | Error r ->
          Alcotest.failf "nested local prepare failed: %s" (show_refusal r));
      match
        Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [
            Store_write.Write_local
              { path = path_of ".sinter/local/f/child"; bytes = "x" };
          ]
      with
      | Error (Store_write.Blocked { at = [ ".sinter"; "local"; "f" ]; _ }) ->
          ()
      | Ok _ -> Alcotest.fail "regular file ancestor must block nested local"
      | Error r ->
          Alcotest.failf "expected Blocked at .sinter/local/f, got %s"
            (show_refusal r))

(* @verifies object-store#limit-store-deletions@r1
   Tests store and local deletions: authorized deletion with an existing or
   same-batch counting void, refusal when the target or void is missing,
   unaccepted, unlisted, or non-regular, and symlink refusal on Posix. Two
   counting voids of one object give one deletion, a batch whose second void
   of an object does not count is refused, and deletions of two objects or two
   local files each keep their own step. *)
let test_limit_store_deletions () =
  let a1 = approval_obj "Ada" req_id in
  let a2 = approval_obj "Bo" req_id in
  let d1 = decline_obj ~revises:[ Object.content_id a1 ] "Bo" req_id in
  let v_a1 = void_obj "Ada" "withdraw a1" (Object.content_id a1) in
  let v_d1_ok =
    void_obj ~revises:[ Object.content_id a1 ] "Bo" "r" (Object.content_id d1)
  in
  let v_d1_bad = void_obj "Bo" "r" (Object.content_id d1) in
  let a1_names = Object_path.names (Object_path.of_object a1) in
  let v_a1_names = Object_path.names (Object_path.of_object v_a1) in
  Fake_fs.reset (fake_object_entries a1 @ fake_object_entries v_a1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_object
           { id = Object.content_id a1; void = Object.content_id v_a1 };
       ]
   with
  | Ok prep ->
      Alcotest.(check (list (pair string string)))
        "delete with existing void plan"
        [ (Object_path.to_string (Object_path.of_object a1), "Delete") ]
        (show_plan (Fake_write.plan prep));
      Alcotest.(check bool)
        "apply Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check bool)
        "object deleted" true
        (Option.is_none (Hashtbl.find_opt Fake_fs.nodes a1_names))
  | Error _ -> Alcotest.fail "authorized delete should prepare");
  Fake_fs.reset (fake_object_entries a1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_object
           { id = Object.content_id a1; void = Object.content_id v_a1 };
         Store_write.Write_object v_a1;
       ]
   with
  | Ok prep ->
      Fake_fs.log := [];
      Alcotest.(check bool)
        "same-batch void + delete apply Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check bool)
        "write void happens BEFORE delete object" true
        (Fake_fs.calls ()
        = [
            Fake_fs.Write_new_object (v_a1_names, Object.bytes v_a1);
            Fake_fs.Delete_regular_file a1_names;
          ]);
      Alcotest.(check bool)
        "void exists and target deleted" true
        (Hashtbl.mem Fake_fs.nodes v_a1_names
        && not (Hashtbl.mem Fake_fs.nodes a1_names))
  | Error _ -> Alcotest.fail "same-batch void + delete should prepare");
  let expect_delete_refused label ~base ~persons entries op =
    Fake_fs.reset entries;
    match
      Fake_write.prepare ~root:"r" ~base ~persons ~agent_execution:false [ op ]
    with
    | Error (Store_write.Delete_not_withdrawn _) ->
        Alcotest.(check bool) (label ^ " no writes") true (no_mutating_calls ())
    | _ -> Alcotest.failf "%s: expected Delete_not_withdrawn" label
  in
  expect_delete_refused "missing target even when in base"
    ~base:(Some (Store.add Store.empty a1))
    ~persons:Persons.unbound (fake_object_entries v_a1)
    (Store_write.Delete_object
       { id = Object.content_id a1; void = Object.content_id v_a1 });
  expect_delete_refused "void only in base, not working tree"
    ~base:(Some (Store.add Store.empty v_a1))
    ~persons:Persons.unbound (fake_object_entries a1)
    (Store_write.Delete_object
       { id = Object.content_id a1; void = Object.content_id v_a1 });
  expect_delete_refused "void by unlisted person" ~base:None
    ~persons:(Persons.listed [ text_of "Bo" ])
    (fake_object_entries a1 @ fake_object_entries v_a1)
    (Store_write.Delete_object
       { id = Object.content_id a1; void = Object.content_id v_a1 });
  expect_delete_refused "void withdraws different target" ~base:None
    ~persons:Persons.unbound
    (fake_object_entries a2 @ fake_object_entries v_a1)
    (Store_write.Delete_object
       { id = Object.content_id a2; void = Object.content_id v_a1 });
  expect_delete_refused "non-void passed as void" ~base:None
    ~persons:Persons.unbound
    (fake_object_entries a1 @ fake_object_entries a2)
    (Store_write.Delete_object
       { id = Object.content_id a1; void = Object.content_id a2 });
  expect_delete_refused "unaccepted void missing revises" ~base:None
    ~persons:Persons.unbound
    (fake_object_entries d1 @ fake_object_entries v_d1_bad)
    (Store_write.Delete_object
       { id = Object.content_id d1; void = Object.content_id v_d1_bad });
  let a1_dir = List.nth a1_names 2 in
  expect_delete_refused "corrupt target bytes on disk" ~base:None
    ~persons:Persons.unbound
    (([ ".sinter" ], Fake_fs.Dir)
    :: ([ ".sinter"; "objects" ], Fake_fs.Dir)
    :: ([ ".sinter"; "objects"; a1_dir ], Fake_fs.Dir)
    :: (a1_names, Fake_fs.Regular "corrupt")
    :: fake_object_entries v_a1)
    (Store_write.Delete_object
       { id = Object.content_id a1; void = Object.content_id v_a1 });
  expect_delete_refused "symlink at target on disk" ~base:None
    ~persons:Persons.unbound
    (([ ".sinter" ], Fake_fs.Dir)
    :: ([ ".sinter"; "objects" ], Fake_fs.Dir)
    :: ([ ".sinter"; "objects"; a1_dir ], Fake_fs.Dir)
    :: (a1_names, Fake_fs.Symlink)
    :: fake_object_entries v_a1)
    (Store_write.Delete_object
       { id = Object.content_id a1; void = Object.content_id v_a1 });
  expect_delete_refused "mismatched kind word on Delete_object id" ~base:None
    ~persons:Persons.unbound
    (fake_object_entries a1 @ fake_object_entries v_a1)
    (Store_write.Delete_object
       {
         id = cid_of ("decline:" ^ Content_id.hex (Object.content_id a1));
         void = Object.content_id v_a1;
       });
  expect_delete_refused "mismatched kind word on Delete_object void" ~base:None
    ~persons:Persons.unbound
    (fake_object_entries a1 @ fake_object_entries v_a1)
    (Store_write.Delete_object
       {
         id = Object.content_id a1;
         void = cid_of ("approval:" ^ Content_id.hex (Object.content_id v_a1));
       });
  expect_delete_refused "wrong valid object bytes stored at target path"
    ~base:None ~persons:Persons.unbound
    (([ ".sinter" ], Fake_fs.Dir)
    :: ([ ".sinter"; "objects" ], Fake_fs.Dir)
    :: ([ ".sinter"; "objects"; a1_dir ], Fake_fs.Dir)
    :: (a1_names, Fake_fs.Regular (Object.bytes a2))
    :: fake_object_entries v_a1)
    (Store_write.Delete_object
       { id = Object.content_id a1; void = Object.content_id v_a1 });
  Fake_fs.reset (fake_object_entries d1 @ fake_object_entries v_d1_ok);
  Alcotest.(check bool)
    "delete decline with accepted counting void succeeds" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [
            Store_write.Delete_object
              { id = Object.content_id d1; void = Object.content_id v_d1_ok };
          ]));
  let e1 = ext_obj_v1 ~revises:[ Object.content_id a1 ] "acme/review" in
  let v_e1_ok =
    void_obj ~revises:[ Object.content_id a1 ] "Ada" "r" (Object.content_id e1)
  in
  let v_e1_bad = void_obj "Ada" "r" (Object.content_id e1) in
  Fake_fs.reset (fake_object_entries e1 @ fake_object_entries v_e1_ok);
  Alcotest.(check bool)
    "delete v=1 extension with matching revises void succeeds" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [
            Store_write.Delete_object
              { id = Object.content_id e1; void = Object.content_id v_e1_ok };
          ]));
  expect_delete_refused "delete v=1 extension with missing revises void"
    ~base:None ~persons:Persons.unbound
    (fake_object_entries e1 @ fake_object_entries v_e1_bad)
    (Store_write.Delete_object
       { id = Object.content_id e1; void = Object.content_id v_e1_bad });
  let e2 =
    ext_obj_v2
      ~extra:
        [
          ( "edges",
            Json.array
              [
                S.object_
                  [
                    ("kind", S.string "revises");
                    ( "to",
                      S.string (Content_id.to_string (Object.content_id a1)) );
                  ];
              ] );
        ]
      "acme/review"
  in
  let v_e2 = void_obj "Ada" "r" (Object.content_id e2) in
  Fake_fs.reset (fake_object_entries e2 @ fake_object_entries v_e2);
  Alcotest.(check bool)
    "delete v=2 extension without copied revises succeeds" true
    (Result.is_ok
       (Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [
            Store_write.Delete_object
              { id = Object.content_id e2; void = Object.content_id v_e2 };
          ]));
  Fake_fs.reset (fake_object_entries a1 @ fake_object_entries v_a1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Write_object v_a1;
         Store_write.Delete_object
           { id = Object.content_id a1; void = Object.content_id v_a1 };
       ]
   with
  | Ok prep ->
      Fake_fs.log := [];
      Alcotest.(check bool)
        "existing void Unchanged + target Delete apply Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check bool)
        "only delete_regular_file called when void Unchanged" true
        (Fake_fs.calls () = [ Fake_fs.Delete_regular_file a1_names ])
  | Error r ->
      Alcotest.failf "existing void + delete prepare failed: %s"
        (show_refusal r));
  let a1_op = Object_path.of_object a1 in
  let a1_dir = List.nth (Object_path.names a1_op) 2 in
  with_posix_tree
    ~tree:
      (PDir
         [
           ( ".sinter",
             PDir
               [
                 ( "objects",
                   PDir
                     [
                       ( a1_dir,
                         PDir
                           [
                             ( Object_path.hex a1_op ^ ".json",
                               PFile (Object.bytes a1) );
                           ] );
                     ] );
               ] );
         ])
    (fun ~base:_ ~root ->
      match
        Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [
            Store_write.Write_object v_a1;
            Store_write.Delete_object
              { id = Object.content_id a1; void = Object.content_id v_a1 };
          ]
      with
      | Ok prep ->
          Alcotest.(check bool)
            "Posix same-batch void + delete apply Ok" true
            (Result.is_ok (Posix_write.apply prep));
          Alcotest.(check bool)
            "Posix void written" true
            (Sys.file_exists
               (root / Object_path.to_string (Object_path.of_object v_a1)));
          Alcotest.(check bool)
            "Posix withdrawn object deleted" false
            (Sys.file_exists (root / Object_path.to_string a1_op))
      | Error r ->
          Alcotest.failf "Posix same-batch void + delete failed: %s"
            (show_refusal r));
  let v_a1_bo = void_obj "Bo" "withdraw a1 too" (Object.content_id a1) in
  let delete_a1_twice =
    [
      Store_write.Delete_object
        { id = Object.content_id a1; void = Object.content_id v_a1 };
      Store_write.Delete_object
        { id = Object.content_id a1; void = Object.content_id v_a1_bo };
    ]
  in
  List.iter
    (fun (label, ops) ->
      Fake_fs.reset
        (fake_object_entries a1 @ fake_object_entries v_a1
        @ fake_object_entries v_a1_bo);
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false ops
      with
      | Ok prep ->
          Alcotest.(check (list (pair string string)))
            (label ^ ": plan names the target once")
            [ (Object_path.to_string (Object_path.of_object a1), "Delete") ]
            (show_plan (Fake_write.plan prep));
          Fake_fs.log := [];
          Alcotest.(check bool)
            (label ^ ": apply Ok") true
            (Result.is_ok (Fake_write.apply prep));
          Alcotest.(check bool)
            (label ^ ": one unlink call")
            true
            (Fake_fs.calls () = [ Fake_fs.Delete_regular_file a1_names ]);
          Alcotest.(check bool)
            (label ^ ": both voids stay")
            true
            (Hashtbl.mem Fake_fs.nodes v_a1_names
            && Hashtbl.mem Fake_fs.nodes
                 (Object_path.names (Object_path.of_object v_a1_bo)))
      | Error r ->
          Alcotest.failf "%s: two counting voids gave %s" label (show_refusal r))
    [
      ("two counting voids", delete_a1_twice);
      ("two counting voids, reversed", List.rev delete_a1_twice);
    ];
  List.iter
    (fun (label, persons, ops) ->
      Fake_fs.reset
        (fake_object_entries a1 @ fake_object_entries v_a1
        @ fake_object_entries v_a1_bo
        @ fake_object_entries v_d1_ok);
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons ~agent_execution:false
          ops
      with
      | Error (Store_write.Delete_not_withdrawn id) ->
          Alcotest.(check string)
            (label ^ ": refused object")
            (Content_id.to_string (Object.content_id a1))
            (Content_id.to_string id);
          Alcotest.(check bool)
            (label ^ ": no writes") true (no_mutating_calls ())
      | Ok _ -> Alcotest.failf "%s: expected Delete_not_withdrawn, got Ok" label
      | Error r ->
          Alcotest.failf "%s: expected Delete_not_withdrawn, got %s" label
            (show_refusal r))
    [
      ( "only the void of Ada counts",
        Persons.listed [ text_of "Ada" ],
        delete_a1_twice );
      ( "only the void of Bo counts",
        Persons.listed [ text_of "Bo" ],
        delete_a1_twice );
      ( "second void withdraws another object",
        Persons.unbound,
        [
          Store_write.Delete_object
            { id = Object.content_id a1; void = Object.content_id v_a1 };
          Store_write.Delete_object
            { id = Object.content_id a1; void = Object.content_id v_d1_ok };
        ] );
    ];
  let a3 = approval_obj "Cy" req_id_2 in
  let v_a3 = void_obj "Cy" "withdraw a3" (Object.content_id a3) in
  let a3_names = Object_path.names (Object_path.of_object a3) in
  Fake_fs.reset
    (fake_object_entries a1 @ fake_object_entries v_a1 @ fake_object_entries a3
   @ fake_object_entries v_a3);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_object
           { id = Object.content_id a3; void = Object.content_id v_a3 };
         Store_write.Delete_object
           { id = Object.content_id a1; void = Object.content_id v_a1 };
       ]
   with
  | Ok prep ->
      Alcotest.(check (list (pair string string)))
        "two object deletions plan both paths in code point order"
        (List.sort compare
           [
             (Object_path.to_string (Object_path.of_object a1), "Delete");
             (Object_path.to_string (Object_path.of_object a3), "Delete");
           ])
        (show_plan (Fake_write.plan prep));
      Fake_fs.log := [];
      Alcotest.(check bool)
        "two object deletions apply Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check int)
        "two object deletions make two calls" 2
        (List.length (Fake_fs.calls ()));
      Alcotest.(check bool)
        "both objects deleted" true
        ((not (Hashtbl.mem Fake_fs.nodes a1_names))
        && not (Hashtbl.mem Fake_fs.nodes a3_names))
  | Error r -> Alcotest.failf "two object deletions gave %s" (show_refusal r));
  let la = [ ".sinter"; "local"; "a.json" ] in
  let lb = [ ".sinter"; "local"; "b.json" ] in
  Fake_fs.reset
    [
      ([ ".sinter" ], Fake_fs.Dir);
      ([ ".sinter"; "local" ], Fake_fs.Dir);
      (la, Fake_fs.Regular "a");
      (lb, Fake_fs.Regular "b");
    ];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_local (path_of ".sinter/local/b.json");
         Store_write.Delete_local (path_of ".sinter/local/a.json");
       ]
   with
  | Ok prep ->
      Alcotest.(check (list (pair string string)))
        "two local deletions plan both paths"
        [
          (".sinter/local/a.json", "Delete"); (".sinter/local/b.json", "Delete");
        ]
        (show_plan (Fake_write.plan prep));
      Fake_fs.log := [];
      Alcotest.(check bool)
        "two local deletions apply Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check bool)
        "two local deletions call in path order" true
        (Fake_fs.calls ()
        = [ Fake_fs.Delete_regular_file la; Fake_fs.Delete_regular_file lb ]);
      Alcotest.(check bool)
        "both local files deleted" true
        ((not (Hashtbl.mem Fake_fs.nodes la))
        && not (Hashtbl.mem Fake_fs.nodes lb))
  | Error r -> Alcotest.failf "two local deletions gave %s" (show_refusal r));
  let lp = path_of ".sinter/local/tmp.json" in
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Delete_local lp ]
   with
  | Ok prep ->
      Alcotest.(check (list (pair string string)))
        "missing local delete is Already_absent"
        [ (".sinter/local/tmp.json", "Already_absent") ]
        (show_plan (Fake_write.plan prep));
      Fake_fs.log := [];
      Alcotest.(check bool)
        "apply Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check int)
        "Already_absent makes zero calls" 0
        (List.length (Fake_fs.calls ()))
  | Error _ -> Alcotest.fail "missing local delete should prepare");
  Fake_fs.reset
    [
      ([ ".sinter" ], Fake_fs.Dir);
      ([ ".sinter"; "local" ], Fake_fs.Dir);
      ([ ".sinter"; "local"; "tmp.json" ], Fake_fs.Symlink);
    ];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Delete_local lp ]
   with
  | Error (Store_write.Blocked { at = [ ".sinter"; "local"; "tmp.json" ]; _ })
    ->
      ()
  | _ -> Alcotest.fail "symlink at local delete target must be Blocked");
  with_posix_tree
    ~tree:
      (PDir
         [
           ( ".sinter",
             PDir
               [
                 ( "local",
                   PDir
                     [
                       ("killme", PFile "bye");
                       ("link", PLink "../../../outside/secret");
                     ] );
               ] );
         ])
    (fun ~base ~root ->
      let before_out =
        snapshot_posix ~skip:(String.equal (root / ".sinter")) base
      in
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Delete_local (path_of ".sinter/local/link") ]
       with
      | Error (Store_write.Blocked _) -> ()
      | _ -> Alcotest.fail "Posix local symlink delete must be Blocked");
      (match
         Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
           ~agent_execution:false
           [ Store_write.Delete_local (path_of ".sinter/local/killme") ]
       with
      | Ok prep ->
          Alcotest.(check bool)
            "Posix local delete Ok" true
            (Result.is_ok (Posix_write.apply prep));
          Alcotest.(check bool)
            "local file removed" false
            (Sys.file_exists (root / ".sinter/local/killme"))
      | Error _ -> Alcotest.fail "Posix local delete should succeed");
      let after_out =
        snapshot_posix ~skip:(String.equal (root / ".sinter")) base
      in
      Alcotest.(check (list (pair string string)))
        "outside untouched after local deletes" before_out after_out)

(* @verifies object-store#{write-no-file-after-stop@r1, write-no-file-after-read-error@r1}
   Tests that inspection Read_error and Limit stops abort prepare with zero
   writes, and that a failure during apply stops immediately with the exact
   applied count and zero further filesystem calls. *)
let test_stop_and_read_error () =
  let a1 = approval_obj "Ada" req_id in
  let a2 = approval_obj "Bo" req_id in
  let a1_names = Object_path.names (Object_path.of_object a1) in
  let lp1 = path_of ".sinter/local/a.json" in
  let lp2 = path_of ".sinter/local/b.json" in
  let lp3 = path_of ".sinter/local/c.json" in
  List.iter
    (fun limit ->
      Fake_fs.reset
        ~inspect_fault:(fun names ->
          Some (Error (Store_fs.Stopped { limit; names })))
        [];
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object a1 ]
      with
      | Error (Store_write.Limit { limit = got; names }) ->
          Alcotest.(check bool) "limit matches" true (got = limit);
          Alcotest.(check (list string)) "names match" a1_names names;
          Alcotest.(check bool)
            "no writes after limit" true (no_mutating_calls ())
      | _ -> Alcotest.fail "expected Limit refusal")
    [
      Store_fs.Descriptors;
      Store_fs.Memory;
      Store_fs.File_size;
      Store_fs.Pathname_length;
    ];
  List.iter
    (fun (label, fault) ->
      Fake_fs.reset ~inspect_fault:(fun _ -> Some fault) [];
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false
          [ Store_write.Write_object a1 ]
      with
      | Error (Store_write.Read_error { names }) ->
          Alcotest.(check (list string)) (label ^ " names") a1_names names;
          Alcotest.(check bool)
            (label ^ " no writes") true (no_mutating_calls ())
      | _ -> Alcotest.failf "%s: expected Read_error" label)
    [
      ("Cannot_read", Ok Store_fs.Cannot_read);
      ( "Failed EIO",
        Error (Store_fs.Failed { names = a1_names; error = Unix.EIO }) );
      ("Invalid_names", Error Store_fs.Invalid_names);
    ];
  let v_a1 = void_obj "Ada" "r" (Object.content_id a1) in
  Fake_fs.reset
    ~inspect_fault:(fun names ->
      if names = a1_names then Some (Ok Store_fs.Cannot_read) else None)
    [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_object v_a1 ]
   with
  | Error (Store_write.Read_error { names }) ->
      Alcotest.(check (list string)) "void target read error" a1_names names
  | _ -> Alcotest.fail "read error on void target must give Read_error");
  let v_a1_names = Object_path.names (Object_path.of_object v_a1) in
  Fake_fs.reset
    ~inspect_fault:(fun names ->
      if names = v_a1_names then
        Some (Error (Store_fs.Stopped { limit = Store_fs.Descriptors; names }))
      else None)
    (fake_object_entries a1);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_object
           { id = Object.content_id a1; void = Object.content_id v_a1 };
       ]
   with
  | Error (Store_write.Limit { limit = Store_fs.Descriptors; names }) ->
      Alcotest.(check (list string)) "delete void limit" v_a1_names names
  | _ -> Alcotest.fail "limit on delete void inspection must give Limit");
  Fake_fs.reset ~inspect_fault:(fun _ -> Some (Ok Store_fs.Cannot_read)) [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Write_local { path = lp1; bytes = "1" } ]
   with
  | Error (Store_write.Read_error _) -> ()
  | _ -> Alcotest.fail "read error on Write_local must give Read_error");
  Fake_fs.reset ~inspect_fault:(fun _ -> Some (Ok Store_fs.Cannot_read)) [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [ Store_write.Delete_local lp1 ]
   with
  | Error (Store_write.Read_error _) -> ()
  | _ -> Alcotest.fail "read error on Delete_local must give Read_error");
  Fake_fs.reset
    [
      ([ ".sinter" ], Fake_fs.Dir);
      ([ ".sinter"; "local" ], Fake_fs.Dir);
      ([ ".sinter"; "local"; "c.json" ], Fake_fs.Regular "keep");
    ];
  let step2_err =
    Store_fs.System
      { names = [ ".sinter"; "local"; "b.json" ]; error = Unix.ENOSPC }
  in
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_local lp3;
         Store_write.Write_local { path = lp2; bytes = "2" };
         Store_write.Write_local { path = lp1; bytes = "1" };
       ]
   with
  | Error _ -> Alcotest.fail "batch should prepare"
  | Ok prep -> (
      Fake_fs.log := [];
      (Fake_fs.write_override :=
         function
         | Fake_fs.Write_local_file ([ ".sinter"; "local"; "b.json" ], _) ->
             Some (Error step2_err)
         | _ -> None);
      match Fake_write.apply prep with
      | Ok () -> Alcotest.fail "expected apply failure"
      | Error failure ->
          Alcotest.(check string)
            "failing path" ".sinter/local/b.json" (path_str failure.path);
          Alcotest.(check bool) "failing error" true (failure.error = step2_err);
          Alcotest.(check int) "applied count" 1 failure.applied;
          Alcotest.(check int)
            "stopped immediately after step 2" 2
            (List.length (Fake_fs.calls ()));
          Alcotest.(check bool)
            "c.json was NOT deleted after failure" true
            (Hashtbl.find_opt Fake_fs.nodes [ ".sinter"; "local"; "c.json" ]
            = Some (Fake_fs.Regular "keep"))));
  Fake_fs.reset
    [
      ([ ".sinter" ], Fake_fs.Dir);
      ([ ".sinter"; "local" ], Fake_fs.Dir);
      ([ ".sinter"; "local"; "c.json" ], Fake_fs.Regular "keep");
    ];
  let step3_err =
    Store_fs.System
      { names = [ ".sinter"; "local"; "c.json" ]; error = Unix.EIO }
  in
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_local lp3;
         Store_write.Write_local { path = lp2; bytes = "2" };
         Store_write.Write_local { path = lp1; bytes = "1" };
       ]
   with
  | Error _ -> Alcotest.fail "batch should prepare"
  | Ok prep -> (
      Fake_fs.log := [];
      (Fake_fs.write_override :=
         function
         | Fake_fs.Delete_regular_file [ ".sinter"; "local"; "c.json" ] ->
             Some (Error step3_err)
         | _ -> None);
      match Fake_write.apply prep with
      | Ok () -> Alcotest.fail "expected delete failure"
      | Error failure ->
          Alcotest.(check string)
            "failing delete path" ".sinter/local/c.json" (path_str failure.path);
          Alcotest.(check int)
            "applied count before delete failure" 2 failure.applied));
  let a2_names = Object_path.names (Object_path.of_object a2) in
  if not as_root then
    with_posix_tree
      ~tree:(PDir [ (".sinter", PDir [ ("objects", PMode (0o000, PDir [])) ]) ])
      (fun ~base:_ ~root ->
        match
          Posix_write.prepare ~root ~base:None ~persons:Persons.unbound
            ~agent_execution:false
            [ Store_write.Write_object a2 ]
        with
        | Error (Store_write.Read_error { names }) ->
            Alcotest.(check (list string))
              "Posix unreadable objects dir" a2_names names
        | _ -> Alcotest.fail "unreadable .sinter/objects must give Read_error")

let test_batch_dedup_conflicts_and_priority () =
  let a = approval_obj "Ada" req_id in
  let v = void_obj "Ada" "r" (Object.content_id a) in
  let lp = path_of ".sinter/local/a" in
  let lp_child = path_of ".sinter/local/a/b" in
  let lp_sibling = path_of ".sinter/local/ab" in
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false []
   with
  | Ok prep ->
      Alcotest.(check int) "empty plan" 0 (List.length (Fake_write.plan prep));
      Alcotest.(check int)
        "empty batch zero fs calls" 0
        (List.length (Fake_fs.calls ()));
      Alcotest.(check bool)
        "empty apply Ok" true
        (Result.is_ok (Fake_write.apply prep))
  | Error _ -> Alcotest.fail "empty batch should succeed");
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Write_object a;
         Store_write.Write_object a;
         Store_write.Write_local { path = lp; bytes = "v" };
         Store_write.Write_local { path = lp; bytes = "v" };
         Store_write.Write_local { path = lp_sibling; bytes = "s" };
       ]
   with
  | Ok prep ->
      Alcotest.(check int)
        "deduplicated plan length" 3
        (List.length (Fake_write.plan prep));
      let plan_paths =
        List.map (fun (p, _) -> path_str p) (Fake_write.plan prep)
      in
      Alcotest.(check (list string))
        "plan sorted in code point order"
        (List.sort String.compare plan_paths)
        plan_paths;
      Fake_fs.log := [];
      Alcotest.(check bool)
        "apply Ok" true
        (Result.is_ok (Fake_write.apply prep));
      Alcotest.(check int)
        "deduplicated apply calls" 3
        (List.length (Fake_fs.calls ()))
  | Error _ -> Alcotest.fail "deduplicated sibling batch should succeed");
  List.iter
    (fun (label, ops) ->
      Fake_fs.reset (fake_object_entries a @ fake_object_entries v);
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
          ~agent_execution:false ops
      with
      | Error (Store_write.Conflict _) ->
          Alcotest.(check int)
            (label ^ " conflict checked before inspect")
            0
            (List.length (Fake_fs.calls ()))
      | _ -> Alcotest.failf "%s: expected Conflict" label)
    [
      ( "write + delete same object",
        [
          Store_write.Write_object a;
          Store_write.Delete_object
            { id = Object.content_id a; void = Object.content_id v };
        ] );
      ( "two differing local writes",
        [
          Store_write.Write_local { path = lp; bytes = "1" };
          Store_write.Write_local { path = lp; bytes = "2" };
        ] );
      ( "local write + delete same path",
        [
          Store_write.Write_local { path = lp; bytes = "1" };
          Store_write.Delete_local lp;
        ] );
      ( "proper prefix local writes",
        [
          Store_write.Write_local { path = lp; bytes = "1" };
          Store_write.Write_local { path = lp_child; bytes = "2" };
        ] );
      ( "proper prefix reversed with delete",
        [
          Store_write.Delete_local lp_child;
          Store_write.Write_local { path = lp; bytes = "1" };
        ] );
    ];
  let req_obj =
    Option.get
      (Object.declared_item ~kind:Kw.Req ~name:(text_of "billing#cap")
         ~label:(Some (text_of "r1"))
         ~text:(text_of "Cap.") ~deprecated:false ~items:[] ~citations:[])
  in
  let bad_ts_approval = approval_obj ~ts:"bad" "Ada" req_id in
  let bad_local = path_of "docs/outside.md" in
  Fake_fs.reset (fake_object_entries a @ fake_object_entries v);
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Delete_object
           { id = Object.content_id a; void = Object.content_id v };
         Store_write.Delete_object
           { id = Object.content_id a; void = Object.content_id v };
         Store_write.Delete_local lp;
         Store_write.Delete_local lp;
       ]
   with
  | Ok prep ->
      Alcotest.(check int)
        "deduplicated delete plan length" 2
        (List.length (Fake_write.plan prep))
  | Error r -> Alcotest.failf "deduplicated deletes failed: %s" (show_refusal r));
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:true
       [
         Store_write.Write_local { path = bad_local; bytes = "x" };
         Store_write.Write_object req_obj;
       ]
   with
  | Error (Store_write.Not_stored_kind _) -> ()
  | Ok _ -> Alcotest.fail "expected Not_stored_kind, got Ok"
  | Error r ->
      Alcotest.failf "Not_stored_kind priority over Not_local_path: got %s"
        (show_refusal r));
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:true
       [
         Store_write.Write_local { path = bad_local; bytes = "x" };
         Store_write.Write_object bad_ts_approval;
       ]
   with
  | Error (Store_write.Agent_statement _) -> ()
  | Ok _ -> Alcotest.fail "expected Agent_statement, got Ok"
  | Error r ->
      Alcotest.failf "Agent_statement priority: got %s" (show_refusal r));
  Fake_fs.reset [];
  (match
     Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
       ~agent_execution:false
       [
         Store_write.Write_local { path = bad_local; bytes = "x" };
         Store_write.Write_object bad_ts_approval;
       ]
   with
  | Error (Store_write.Invalid_timestamp _) -> ()
  | Ok _ -> Alcotest.fail "expected Invalid_timestamp, got Ok"
  | Error r ->
      Alcotest.failf "Invalid_timestamp priority: got %s" (show_refusal r));
  Fake_fs.reset [];
  match
    Fake_write.prepare ~root:"r" ~base:None ~persons:Persons.unbound
      ~agent_execution:false
      [
        Store_write.Write_local { path = lp; bytes = "1" };
        Store_write.Write_local { path = lp; bytes = "2" };
        Store_write.Write_local { path = bad_local; bytes = "x" };
      ]
  with
  | Error (Store_write.Not_local_path _) -> ()
  | Ok _ -> Alcotest.fail "expected Not_local_path, got Ok"
  | Error r -> Alcotest.failf "Not_local_path priority: got %s" (show_refusal r)

let target_of_op op =
  let object_target hex =
    Printf.sprintf ".sinter/objects/%s/%s.json" (String.sub hex 0 2) hex
  in
  match op with
  | Store_write.Write_object o ->
      object_target (Content_id.hex (Object.content_id o))
  | Delete_object { id; _ } -> object_target (Content_id.hex id)
  | Write_local { path; _ } | Delete_local path -> path_str path

let prop_store_write_invariants =
  let a1 = approval_obj "Ada" req_id in
  let a2 = approval_obj "Bo" req_id_2 in
  let v1 = void_obj "Ada" "r" (Object.content_id a1) in
  let v1_bo = void_obj "Bo" "r2" (Object.content_id a1) in
  let v2 = void_obj "Bo" "r" (Object.content_id a2) in
  let e1 = ext_obj_v1 "acme/note" in
  let l1 = path_of ".sinter/local/k1" in
  let l2 = path_of ".sinter/local/k2" in
  let delete id void =
    Store_write.Delete_object
      { id = Object.content_id id; void = Object.content_id void }
  in
  let op_gen =
    Gen.oneof_list
      [
        Store_write.Write_object a1;
        Store_write.Write_object a2;
        Store_write.Write_object v1;
        Store_write.Write_object v2;
        Store_write.Write_object e1;
        delete a1 v1;
        delete a1 v1_bo;
        delete a2 v2;
        Store_write.Write_local { path = l1; bytes = "x" };
        Store_write.Write_local { path = l1; bytes = "y" };
        Store_write.Write_local { path = l2; bytes = "z" };
        Store_write.Delete_local l1;
        Store_write.Delete_local l2;
      ]
  in
  let persons_gen =
    Gen.oneof_list
      [
        Persons.unbound;
        Persons.listed [ text_of "Ada" ];
        Persons.listed [ text_of "Bo" ];
      ]
  in
  let init_gen =
    Gen.map
      (fun flags ->
        let has i = List.nth flags i in
        let objects =
          List.concat
            (List.mapi
               (fun i o -> if has i then fake_object_entries o else [])
               [ a1; v1; v1_bo; a2; v2 ])
        in
        let locals =
          List.concat
            (List.mapi
               (fun i name ->
                 if has (5 + i) then
                   [ ([ ".sinter"; "local"; name ], Fake_fs.Regular "old") ]
                 else [])
               [ "k1"; "k2" ])
        in
        objects
        @
        if locals = [] then []
        else
          [
            ([ ".sinter" ], Fake_fs.Dir); ([ ".sinter"; "local" ], Fake_fs.Dir);
          ]
          @ locals)
      (Gen.list_size (Gen.return 7) Gen.bool)
  in
  property ~count:300
    ~name:"Store_write.Make preserves ordering, safety, and immutability"
    ~print:(fun _ -> "store_write batch")
    (Gen.quad Gen.bool persons_gen init_gen
       (Gen.list_size (Gen.int_range 0 6) op_gen))
    (fun (agent_execution, persons, init_entries, ops) ->
      Fake_fs.reset init_entries;
      let existing_store_files =
        Hashtbl.fold
          (fun k v acc ->
            match (k, v) with
            | ".sinter" :: "objects" :: _ :: _, Fake_fs.Regular b ->
                (k, b) :: acc
            | _ -> acc)
          Fake_fs.nodes []
      in
      match
        Fake_write.prepare ~root:"r" ~base:None ~persons ~agent_execution ops
      with
      | Error _ -> no_mutating_calls ()
      | Ok prep ->
          let prep_clean = no_mutating_calls () in
          let plan = Fake_write.plan prep in
          let plan_paths = List.map (fun (p, _) -> path_str p) plan in
          let plan_is_targets =
            plan_paths
            = List.sort_uniq String.compare (List.map target_of_op ops)
          in
          Fake_fs.log := [];
          let applied_ok = Result.is_ok (Fake_write.apply prep) in
          let apply_calls = Fake_fs.calls () in
          let no_inspects = no_inspect_calls apply_calls in
          let writes_before_deletes =
            let rec check seen_delete = function
              | [] -> true
              | Fake_fs.Delete_regular_file _ :: rest -> check true rest
              | (Fake_fs.Write_new_object _ | Fake_fs.Write_local_file _)
                :: rest ->
                  (not seen_delete) && check false rest
              | _ :: rest -> check seen_delete rest
            in
            check false apply_calls
          in
          let store_files_never_altered =
            List.for_all
              (fun (k, old_b) ->
                match Hashtbl.find_opt Fake_fs.nodes k with
                | None -> true
                | Some (Fake_fs.Regular new_b) -> String.equal old_b new_b
                | _ -> false)
              existing_store_files
          in
          prep_clean && plan_is_targets && applied_ok && no_inspects
          && writes_before_deletes && store_files_never_altered)

let tests =
  Set_vectors.covers "object-store" object_store_set vector_groups
  :: Set_vectors.tests "object-store" vector_groups
  @ [
      Alcotest.test_case "Object_path constructors, accessors, and rejections"
        `Quick test_object_path_unit;
      prop_object_path_matches_reference;
      prop_object_path_of_hash_roundtrip;
      Alcotest.test_case "Store_layout.area classifies Store, Local, Outside"
        `Quick test_store_layout;
      prop_store_layout_matches_segments;
      Alcotest.test_case
        "Store_file.classify enforces Valid > Newer_form > Broken priority"
        `Quick test_store_file_classification_priority;
      prop_store_file_total_and_consistent;
      Alcotest.test_case
        "Store and Tree_store ignore non-stored kinds and prioritize reports"
        `Quick test_store_and_tree_store;
      prop_tree_store_order_independent;
      Alcotest.test_case
        "Store_checks handles persons, single-tree, unaccepted, and conflict"
        `Quick test_store_checks_unit;
      prop_store_checks_sorted_and_consistent;
      Alcotest.test_case "Uncommitted.notice handles head None/Some and areas"
        `Quick test_uncommitted_unit;
      prop_uncommitted_matches_map;
      Alcotest.test_case "Timestamp.is_valid checks calendar and RFC 3339 rules"
        `Quick test_timestamp_unit;
      prop_timestamp_matches_reference;
      Alcotest.test_case "Agent_marker.is_agent_execution matches exact names"
        `Quick test_agent_marker_unit;
      prop_agent_marker_matches_reference;
      Alcotest.test_case
        "Store_write writes new objects, keeps equal files, and refuses blocks"
        `Quick test_write_object_files;
      Alcotest.test_case
        "Store_write enforces accepted-record, timestamp, and void rules" `Quick
        test_write_only_accepted_records;
      Alcotest.test_case
        "Store_write blocks core statements in agent executions" `Quick
        test_write_no_agent_statements;
      Alcotest.test_case
        "Store_write limits writes to .sinter and keeps store files unchanged"
        `Quick test_limit_writes_and_keep_unchanged;
      Alcotest.test_case
        "Store_write limits deletions to withdrawn valid objects and local \
         files"
        `Quick test_limit_store_deletions;
      Alcotest.test_case
        "Store_write stops on resource limits, read errors, and apply failures"
        `Quick test_stop_and_read_error;
      Alcotest.test_case
        "Store_write deduplicates, detects conflicts, and orders refusals"
        `Quick test_batch_dedup_conflicts_and_priority;
      prop_store_write_invariants;
    ]
