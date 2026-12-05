(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
module Kw = Sinter_identifiers.Kind_word
module Id_cid = Sinter_identifiers.Content_id
module Hash = Sinter_hashes.Hash
module Json = Sinter_json
module Gen = QCheck2.Gen

let property ?(count = 300) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> Alcotest.failf "invalid UTF-8 text: %S" s

let jstr s = Json.string (text s)

let jint n =
  match Json.integer n with
  | Some v -> v
  | None -> Alcotest.failf "integer out of range: %d" n

let jbool = Json.boolean
let jarr = Json.array

let jobj pairs =
  match Json.object_ (List.map (fun (k, v) -> (text k, v)) pairs) with
  | Some v -> v
  | None -> Alcotest.fail "duplicate key in test JSON object"

let jedge kind to_ = jobj [ ("kind", jstr kind); ("to", jstr to_) ]

let cid s =
  match Content_id.of_string s with
  | Some id -> id
  | None -> Alcotest.failf "invalid content ID: %S" s

let okind s =
  match Object_kind.of_string s with
  | Some k -> k
  | None -> Alcotest.failf "invalid object kind: %S" s

let edge_other s =
  match Edge.other s with
  | Some k -> k
  | None -> Alcotest.failf "invalid extension edge kind: %S" s

let unwrap_some msg = function
  | Some x -> x
  | None -> Alcotest.failf "expected Some: %s" msg

let obj_of_bytes s = unwrap_some ("of_bytes " ^ s) (Object.of_bytes s)

let obj_of_json j =
  unwrap_some ("of_json " ^ Json.canonical_byte_sequence j) (Object.of_json j)

let name_obj s = unwrap_some ("name " ^ s) (Object.name (text s))
let name_id s = Object.content_id (name_obj s)

let pin_obj n l =
  unwrap_some ("pin " ^ n ^ "@" ^ l) (Object.pin ~name:(text n) ~label:(text l))

let pin_id n l = Object.content_id (pin_obj n l)
let ext_obj r = unwrap_some ("ext " ^ r) (Object.ext ~external_ref:(text r))
let ext_id r = Object.content_id (ext_obj r)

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

let hex_zero = "00000000000000000000000000000000"
let hex_one = "0123456789abcdef0123456789abcdef"
let hex_two = "fedcba9876543210fedcba9876543210"
let sign n = compare n 0

let assert_invalid_arg msg f =
  match f () with
  | exception Invalid_argument _ -> ()
  | _ -> Alcotest.failf "expected Invalid_argument: %s" msg

let test_object_kind_core_and_predicates () =
  let expected_core =
    [
      (Object_kind.Design, "design", Some Kw.Design, true, false, false, false);
      (Object_kind.Spec, "spec", Some Kw.Spec, true, false, false, false);
      (Object_kind.Schema, "schema", Some Kw.Schema, true, false, false, false);
      (Object_kind.Req, "req", Some Kw.Req, true, false, false, false);
      (Object_kind.Atom, "atom", Some Kw.Atom, true, false, false, false);
      (Object_kind.Term, "term", Some Kw.Term, true, false, false, false);
      ( Object_kind.Decision,
        "decision",
        Some Kw.Decision,
        true,
        false,
        false,
        false );
      (Object_kind.Example, "example", None, false, false, false, false);
      (Object_kind.Name, "name", None, false, true, false, false);
      (Object_kind.Pin, "pin", None, false, true, false, false);
      (Object_kind.Ext, "ext", None, false, true, false, false);
      (Object_kind.Approval, "approval", None, false, false, true, true);
      (Object_kind.Decline, "decline", None, false, false, true, true);
      (Object_kind.Void, "void", None, false, false, false, true);
    ]
  in
  Alcotest.(check int)
    "all_core has 14 kinds" 14
    (List.length Object_kind.all_core);
  let all_core_words =
    List.sort String.compare
      (List.map
         (fun c -> Object_kind.to_string (Object_kind.core c))
         Object_kind.all_core)
  in
  let expected_words =
    List.sort String.compare
      (List.map (fun (_, w, _, _, _, _, _) -> w) expected_core)
  in
  Alcotest.(check (list string))
    "all_core contains each of the 14 core kinds once" expected_words
    all_core_words;
  List.iter
    (fun (c, word, kw_opt, is_decl, is_ci, is_wd, is_st) ->
      let k = Object_kind.core c in
      Alcotest.(check string)
        ("to_string " ^ word) word (Object_kind.to_string k);
      Alcotest.(check bool)
        ("of_string round-trip " ^ word)
        true
        (match Object_kind.of_string word with
        | Some k' -> Object_kind.equal k k'
        | None -> false);
      Alcotest.(check bool)
        ("to_kind_word " ^ word) true
        (Object_kind.to_kind_word c = kw_opt);
      (match kw_opt with
      | Some kw ->
          Alcotest.(check bool)
            ("of_kind_word " ^ word) true
            (Object_kind.of_kind_word kw = c)
      | None -> ());
      Alcotest.(check bool)
        ("is_declared_item " ^ word)
        is_decl
        (Object_kind.is_declared_item k);
      Alcotest.(check bool)
        ("is_computed_identity " ^ word)
        is_ci
        (Object_kind.is_computed_identity k);
      Alcotest.(check bool)
        ("is_withdrawable " ^ word)
        is_wd
        (Object_kind.is_withdrawable k);
      Alcotest.(check bool)
        ("is_stored " ^ word) is_st (Object_kind.is_stored k))
    expected_core

let test_object_kind_extensions_and_rejections () =
  let valid_exts =
    [
      ("acme/review", "acme", "review");
      ("my-org/check-2", "my-org", "check-2");
      ("a/b", "a", "b");
      ("a0-b1/c2-d3", "a0-b1", "c2-d3");
      ("sinter-ext/review", "sinter-ext", "review");
      ("acme/approval", "acme", "approval");
      ("acme/sinter", "acme", "sinter");
    ]
  in
  List.iter
    (fun (word, ns, nm) ->
      let k = okind word in
      Alcotest.(check string)
        ("to_string " ^ word) word (Object_kind.to_string k);
      (match k with
      | Object_kind.Extension { namespace; name } ->
          Alcotest.(check string) "namespace" ns namespace;
          Alcotest.(check string) "name" nm name
      | Object_kind.Core _ -> Alcotest.failf "expected Extension for %S" word);
      Alcotest.(check bool)
        ("ext not declared " ^ word)
        false
        (Object_kind.is_declared_item k);
      Alcotest.(check bool)
        ("ext not computed identity " ^ word)
        false
        (Object_kind.is_computed_identity k);
      Alcotest.(check bool)
        ("ext withdrawable " ^ word)
        true
        (Object_kind.is_withdrawable k);
      Alcotest.(check bool)
        ("ext stored " ^ word) true (Object_kind.is_stored k))
    valid_exts;
  let invalid =
    [
      "";
      "task";
      "delivered";
      "aproval";
      "sinter";
      "sinter/review";
      "sinter/approval";
      "sinter/a";
      "Acme/review";
      "acme/Review";
      "REQ";
      "Design";
      "acme/a/b";
      "/review";
      "acme/";
      "/";
      "1acme/review";
      "acme/1review";
      "-acme/review";
      "acme/-review";
      "acme-/review";
      "acme/review-";
      "acme--b/review";
      "acme/rev--iew";
      "acme_b/review";
      "acme/rev_iew";
      "acme.b/review";
      "acme/review ";
      " acme/review";
    ]
  in
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("reject object kind " ^ bad)
        true
        (Option.is_none (Object_kind.of_string bad)))
    invalid;
  let sample_kinds =
    List.map Object_kind.core Object_kind.all_core
    @ [ okind "acme-2/a"; okind "acme/b"; okind "req-ext/a"; okind "req/a" ]
  in
  List.iter
    (fun a ->
      List.iter
        (fun b ->
          Alcotest.(check int)
            ("compare " ^ Object_kind.to_string a ^ " vs "
           ^ Object_kind.to_string b)
            (sign
               (String.compare (Object_kind.to_string a)
                  (Object_kind.to_string b)))
            (sign (Object_kind.compare a b));
          Alcotest.(check bool)
            ("equal " ^ Object_kind.to_string a ^ " vs "
           ^ Object_kind.to_string b)
            (String.equal (Object_kind.to_string a) (Object_kind.to_string b))
            (Object_kind.equal a b))
        sample_kinds)
    sample_kinds

let test_content_id () =
  let id_task = cid ("task:" ^ hex_one) in
  Alcotest.(check string)
    "task to_string" ("task:" ^ hex_one)
    (Content_id.to_string id_task);
  Alcotest.(check string) "task kind_word" "task" (Content_id.kind_word id_task);
  Alcotest.(check bool)
    "task object_kind is None" true
    (Option.is_none (Content_id.object_kind id_task));
  Alcotest.(check string) "task hex" hex_one (Content_id.hex id_task);
  Alcotest.(check string)
    "task object_path_string"
    (".sinter/objects/01/" ^ hex_one ^ ".json")
    (Content_id.object_path_string id_task);
  let id_sinter_bare = cid ("sinter:" ^ hex_one) in
  Alcotest.(check string)
    "bare sinter kind_word" "sinter"
    (Content_id.kind_word id_sinter_bare);
  Alcotest.(check bool)
    "bare sinter object_kind is None" true
    (Option.is_none (Content_id.object_kind id_sinter_bare));
  let id_ext = cid ("acme/review:" ^ hex_two) in
  Alcotest.(check string)
    "ext kind_word" "acme/review"
    (Content_id.kind_word id_ext);
  Alcotest.(check bool)
    "ext object_kind is Some" true
    (match Content_id.object_kind id_ext with
    | Some k -> Object_kind.equal k (okind "acme/review")
    | None -> false);
  Alcotest.(check string)
    "ext object_path_string omits kind word"
    (".sinter/objects/fe/" ^ hex_two ^ ".json")
    (Content_id.object_path_string id_ext);
  let id_name = cid "name:6b0304008f2b8f613ff8a27edbf38909" in
  Alcotest.(check bool)
    "name object_kind is Core Name" true
    (match Content_id.object_kind id_name with
    | Some k -> Object_kind.equal k (Object_kind.core Object_kind.Name)
    | None -> false);
  let h =
    Hash.compute "{\"kind\":\"name\",\"name\":\"billing#amount\",\"v\":1}"
  in
  let from_h = Content_id.of_hash (Object_kind.core Object_kind.Name) h in
  Alcotest.(check bool)
    "of_hash matches golden name ID" true
    (Content_id.equal from_h id_name);
  let h_ext = Content_id.of_hash (okind "acme/review") h in
  Alcotest.(check string)
    "of_hash with extension kind" "acme/review:6b0304008f2b8f613ff8a27edbf38909"
    (Content_id.to_string h_ext);
  Alcotest.(check bool)
    "to_json / of_json round-trip" true
    (match Content_id.of_json (Content_id.to_json id_task) with
    | Some id' -> Content_id.equal id' id_task
    | None -> false);
  Alcotest.(check bool)
    "of_json rejects non-string" true
    (Option.is_none (Content_id.of_json (jint 1))
    && Option.is_none (Content_id.of_json (jbool true))
    && Option.is_none (Content_id.of_json (jarr []))
    && Option.is_none (Content_id.of_json (jobj []))
    && Option.is_none (Content_id.of_json (jstr "not-a-content-id")));
  let invalid =
    [
      "";
      "req:";
      "req:0123456789abcdef0123456789abcde";
      "req:0123456789abcdef0123456789abcdef0";
      "req:" ^ hex_one ^ hex_one;
      "req:0123456789ABCDEF0123456789abcdef";
      "req:0123456789abcdef0123456789abcdeg";
      "Req:" ^ hex_one;
      "Acme/review:" ^ hex_one;
      "sinter/review:" ^ hex_one;
      "sinter/approval:" ^ hex_one;
      "acme/a/b:" ^ hex_one;
      "req:" ^ hex_one ^ " ";
      " req:" ^ hex_one;
      "req:" ^ hex_one ^ "\n";
      hex_one;
      ":" ^ hex_one;
    ]
  in
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("reject content_id " ^ bad)
        true
        (Option.is_none (Content_id.of_string bad)))
    invalid;
  let c_hyphen = cid ("a-b:" ^ hex_zero) in
  let c_slash = cid ("a/b:" ^ hex_zero) in
  let c_colon = cid ("a:" ^ hex_zero) in
  Alcotest.(check int)
    "hyphen before slash" (-1)
    (sign (Content_id.compare c_hyphen c_slash));
  Alcotest.(check int)
    "slash before colon" (-1)
    (sign (Content_id.compare c_slash c_colon));
  Alcotest.(check int)
    "hyphen before colon" (-1)
    (sign (Content_id.compare c_hyphen c_colon));
  Alcotest.(check bool)
    "equal false on distinct IDs" false
    (Content_id.equal c_hyphen c_colon)

let test_edge () =
  let core_edges =
    [
      ("cites", Edge.Cites);
      ("satisfies", Edge.Satisfies);
      ("verifies", Edge.Verifies);
      ("refines", Edge.Refines);
      ("supersedes", Edge.Supersedes);
      ("about", Edge.About);
      ("items", Edge.Items);
      ("judges", Edge.Judges);
      ("revises", Edge.Revises);
      ("withdraws", Edge.Withdraws);
    ]
  in
  List.iter
    (fun (word, k) ->
      Alcotest.(check bool)
        ("kind_of_string " ^ word) true
        (Edge.kind_of_string word = Some k);
      Alcotest.(check string)
        ("kind_to_string " ^ word) word (Edge.kind_to_string k))
    core_edges;
  List.iter
    (fun word ->
      let is_extension = function
        | Some (Edge.Other _ as k) -> String.equal (Edge.kind_to_string k) word
        | Some _ | None -> false
      in
      Alcotest.(check bool)
        ("other edge kind " ^ word)
        true
        (is_extension (Edge.kind_of_string word));
      Alcotest.(check bool)
        ("Edge.other " ^ word) true
        (is_extension (Edge.other word));
      Alcotest.(check bool)
        ("Edge.other equals kind_of_string " ^ word)
        true
        (Edge.other word = Edge.kind_of_string word))
    [ "acme/checks"; "my-org/link-2"; "custom"; "sinter"; "task" ];
  List.iter
    (fun (word, _) ->
      Alcotest.(check bool)
        ("Edge.other rejects core word " ^ word)
        true
        (Option.is_none (Edge.other word)))
    core_edges;
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("reject edge kind " ^ bad)
        true
        (Option.is_none (Edge.kind_of_string bad)))
    [
      "";
      "sinter/bad";
      "Acme/checks";
      "Cites";
      "a/b/c";
      "1a";
      "a_b";
      "a-";
      "-a";
      "BAD!";
      "\xff";
      "caf\xc3\xa9";
    ];
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("Edge.other rejects " ^ String.escaped bad)
        true
        (Option.is_none (Edge.other bad)))
    [ ""; "Cites"; "BAD!"; "\xff"; "sinter/bad"; "a/b/c" ];
  let target = cid ("req:" ^ hex_one) in
  let e1 = { Edge.kind = Edge.Cites; target } in
  let e2 = { Edge.kind = Edge.About; target } in
  Alcotest.(check string)
    "Edge.to_json canonical form"
    (Printf.sprintf "{\"kind\":\"cites\",\"to\":\"req:%s\"}" hex_one)
    (Json.canonical_byte_sequence (Edge.to_json e1));
  let e_a = { Edge.kind = edge_other "a"; target = cid ("a:" ^ hex_zero) } in
  let e_ab = { Edge.kind = edge_other "a-b"; target = cid ("a:" ^ hex_zero) } in
  let e_same_k_hyphen =
    { Edge.kind = Edge.Cites; target = cid ("a-b:" ^ hex_zero) }
  in
  let e_same_k_colon =
    { Edge.kind = Edge.Cites; target = cid ("a:" ^ hex_zero) }
  in
  Alcotest.(check int)
    "Edge.compare quote before hyphen on kind" (-1)
    (sign (Edge.compare e_a e_ab));
  Alcotest.(check int)
    "Edge.compare hyphen before colon on target" (-1)
    (sign (Edge.compare e_same_k_hyphen e_same_k_colon));
  Alcotest.(check int)
    "Edge.compare puts about before cites" (-1)
    (sign (Edge.compare e2 e1));
  Alcotest.(check int)
    "Edge.compare puts cites after about" 1
    (sign (Edge.compare e1 e2));
  Alcotest.(check int) "Edge.compare same edge" 0 (Edge.compare e1 e1);
  Alcotest.(check bool) "Edge.equal same" true (Edge.equal e1 e1);
  Alcotest.(check bool) "Edge.equal different" false (Edge.equal e1 e2)

let test_golden_hashes_and_content_ids () =
  let n_amount = name_obj "billing#amount" in
  Alcotest.(check string)
    "billing#amount bytes"
    "{\"kind\":\"name\",\"name\":\"billing#amount\",\"v\":1}"
    (Object.bytes n_amount);
  Alcotest.(check string)
    "billing#amount hash"
    "6b0304008f2b8f613ff8a27edbf389094c5ef0616e3df2103aae85792d67f093"
    (Object.content_hash n_amount :> string);
  Alcotest.(check string)
    "billing#amount content_id" "name:6b0304008f2b8f613ff8a27edbf38909"
    (Content_id.to_string (Object.content_id n_amount));
  let p_amount = pin_obj "billing#amount" "r1" in
  Alcotest.(check string)
    "billing#amount@r1 pin content_id" "pin:9a80a4483d702aa97fa88130c76ffd93"
    (Content_id.to_string (Object.content_id p_amount));
  let ex_ontology =
    unwrap_some "ontology.md example"
      (Object.example ~parent_name:(text "billing#amount") ~index:1
         ~text:(text "Amount 100 passes.")
         ~cites:[ Object.content_id p_amount ])
  in
  let ex_expected_bytes =
    "{\"edges\":[{\"kind\":\"about\",\"to\":\"name:6b0304008f2b8f613ff8a27edbf38909\"},{\"kind\":\"cites\",\"to\":\"pin:9a80a4483d702aa97fa88130c76ffd93\"}],\"index\":1,\"kind\":\"example\",\"text\":\"Amount \
     100 passes.\",\"v\":1}"
  in
  Alcotest.(check string)
    "ontology.md example canonical bytes" ex_expected_bytes
    (Object.bytes ex_ontology);
  let ex_parsed = obj_of_bytes ex_expected_bytes in
  Alcotest.(check bool)
    "example round-trip" true
    (Object.equal ex_ontology ex_parsed);
  let n_cap = name_obj "billing#cap" in
  Alcotest.(check string)
    "billing#cap name content_id" "name:0f17c8dd86ac60f052972d0be8ace0c2"
    (Content_id.to_string (Object.content_id n_cap));
  let p_cap = pin_obj "billing#cap" "v1" in
  Alcotest.(check string)
    "billing#cap@v1 pin content_id" "pin:a66adb2fee8d1e1c44ddbdc184dfdb2f"
    (Content_id.to_string (Object.content_id p_cap));
  let e_gh = ext_obj "gh/42" in
  Alcotest.(check string)
    "gh/42 ext content_id" "ext:3d27f8efc9a4d605a12376c30c79f328"
    (Content_id.to_string (Object.content_id e_gh));
  let req_cap = decl_obj Kw.Req "billing#cap" ~label:"v1" "Limit amounts." in
  Alcotest.(check string)
    "billing#cap req content_id" "req:f6259f147d032738f64394a0796087a3"
    (Content_id.to_string (Object.content_id req_cap));
  let appr =
    approval_obj ~subject:"billing#cap" ~ts:"2026-10-31T14:10:00Z"
      "Ada Lovelace <ada@example.com>"
      (Object.content_id req_cap)
  in
  Alcotest.(check string)
    "golden approval content_id" "approval:a0d922e6a5b4a9bbe4095e4f38888ca1"
    (Content_id.to_string (Object.content_id appr));
  let decl =
    decline_obj ~reason:"needs cap"
      ~revises:[ Object.content_id appr ]
      "Bo Chen <bo@example.com>"
      (Object.content_id req_cap)
  in
  Alcotest.(check string)
    "golden decline content_id" "decline:35c32fbebc90a4befce808bf093d3826"
    (Content_id.to_string (Object.content_id decl));
  let vd =
    void_obj "Ada Lovelace <ada@example.com>" "mistake" (Object.content_id appr)
  in
  Alcotest.(check string)
    "golden void content_id" "void:31c0e468b85c1721a3cbe632fff535b2"
    (Content_id.to_string (Object.content_id vd));
  let ext_v1 =
    obj_of_bytes
      "{\"edges\":[{\"kind\":\"acme/checks\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"acme/review\",\"score\":5,\"v\":1}"
  in
  Alcotest.(check string)
    "golden v1 ext content_id" "acme/review:6be642f3b023bc48b1f8043588cdce3b"
    (Content_id.to_string (Object.content_id ext_v1));
  let ext_v2 =
    obj_of_bytes
      "{\"edges\":[],\"kind\":\"acme/review\",\"summary\":\"v2 extension \
       record\",\"v\":2}"
  in
  Alcotest.(check string)
    "golden v2 ext content_id" "acme/review:199aac81a5ce4235a8cc462edc344656"
    (Content_id.to_string (Object.content_id ext_v2))

let test_object_schema_validation_valid () =
  let nid_billing = Content_id.to_string (name_id "billing") in
  let nid_cap = Content_id.to_string (name_id "billing#cap") in
  let pid_cap = Content_id.to_string (pin_id "billing#cap" "r1") in
  let eid_rfc = Content_id.to_string (ext_id "rfc/8259#section-6") in
  let d =
    obj_of_json
      (jobj
         [
           ("kind", jstr "design");
           ("v", jint 1);
           ("name", jstr "billing");
           ("label", jstr "r1");
           ("text", jstr "Billing design.");
           ("status", jarr [ jstr "deprecated" ]);
           ( "edges",
             jarr
               [
                 jedge "about" nid_billing;
                 jedge "cites" eid_rfc;
                 jedge "refines" nid_cap;
                 jedge "satisfies" pid_cap;
                 jedge "supersedes" nid_cap;
                 jedge "verifies" pid_cap;
               ] );
         ])
  in
  (match Object.view d with
  | Object.Declared_item
      { kind = Kw.Design; deprecated = true; items = []; citations; about; _ }
    ->
      Alcotest.(check bool)
        "about matches" true
        (Content_id.equal about (name_id "billing"));
      Alcotest.(check int) "5 citations" 5 (List.length citations)
  | _ -> Alcotest.fail "unexpected design view");
  List.iter
    (fun kw ->
      let _ = decl_obj kw "billing/sub" ~label:"r1" "Slug name." in
      let _ = decl_obj kw "billing#part" ~label:"r1" "Full name." in
      ())
    [ Kw.Spec; Kw.Schema; Kw.Req; Kw.Atom; Kw.Term ];
  let sp =
    obj_of_json
      (jobj
         [
           ("kind", jstr "spec");
           ("v", jint 1);
           ("name", jstr "billing#inv");
           ("label", jstr "r1");
           ("text", jstr "Spec.");
           ( "edges",
             jarr
               [
                 jedge "about" (Content_id.to_string (name_id "billing#inv"));
                 jedge "items" nid_cap;
               ] );
         ])
  in
  (match Object.view sp with
  | Object.Declared_item { kind = Kw.Spec; items; deprecated = false; _ } ->
      Alcotest.(check int) "spec has 1 item" 1 (List.length items)
  | _ -> Alcotest.fail "unexpected spec view");
  let tm_no_label =
    obj_of_json
      (jobj
         [
           ("kind", jstr "term");
           ("v", jint 1);
           ("name", jstr "billing#amt");
           ("text", jstr "");
           ( "edges",
             jarr
               [ jedge "about" (Content_id.to_string (name_id "billing#amt")) ]
           );
         ])
  in
  (match Object.view tm_no_label with
  | Object.Declared_item { kind = Kw.Term; label = None; _ } -> ()
  | _ -> Alcotest.fail "expected term without label");
  let tm_with_label = decl_obj Kw.Term "billing#amt" ~label:"r1" "Amount." in
  (match Object.view tm_with_label with
  | Object.Declared_item { kind = Kw.Term; label = Some l; _ } ->
      Alcotest.(check string) "term label" "r1" (Text.encode l)
  | _ -> Alcotest.fail "expected term with label");
  let _ = decl_obj Kw.Decision "use-sha256" ~label:"r1" "Use SHA-256." in
  let _ = name_obj "#local-part" in
  let _ = pin_obj "#local-part" "r1" in
  let _ = ext_obj "rfc/8259#section-6" in
  List.iter
    (fun kw ->
      let target = Kw.to_string kw ^ ":" ^ hex_one in
      let _ =
        obj_of_json
          (jobj
             [
               ("by", jstr "Ada");
               ("edges", jarr [ jedge "judges" target ]);
               ("kind", jstr "approval");
               ("v", jint 1);
             ])
      in
      let _ =
        obj_of_json
          (jobj
             [
               ("by", jstr "Ada");
               ("edges", jarr [ jedge "judges" target ]);
               ("kind", jstr "decline");
               ("v", jint 1);
             ])
      in
      ())
    Kw.all;
  let req_id = "req:" ^ hex_one in
  let appr_extra =
    obj_of_json
      (jobj
         [
           ("kind", jstr "approval");
           ("v", jint 1);
           ("by", jstr "Ada");
           ("reason", jint 123);
           ("tags", jarr [ jstr "b"; jstr "a"; jstr "a" ]);
           ("meta", jobj [ ("team", jstr "core") ]);
           ("edges", jarr [ jedge "judges" req_id ]);
         ])
  in
  (match Object.view appr_extra with
  | Object.Approval { by; judges; revises = [] } ->
      Alcotest.(check string) "by" "Ada" (Text.encode by);
      Alcotest.(check string) "judges" req_id (Content_id.to_string judges)
  | _ -> Alcotest.fail "expected approval view");
  let _ =
    obj_of_json
      (jobj
         [
           ("by", jstr "Ada");
           ("edges", jarr [ jedge "withdraws" ("decline:" ^ hex_one) ]);
           ("kind", jstr "void");
           ("reason", jstr "retract");
           ("v", jint 1);
         ])
  in
  let void_any_revises =
    obj_of_json
      (jobj
         [
           ("kind", jstr "void");
           ("v", jint 1);
           ("by", jstr "Ada");
           ("reason", jstr "cleanup");
           ("subject", jint 99);
           ("extra", jarr [ jint 3; jint 1; jint 2 ]);
           ( "edges",
             jarr
               [
                 jedge "revises" ("acme/review:" ^ hex_one);
                 jedge "revises" ("req:" ^ hex_one);
                 jedge "revises" ("task:" ^ hex_one);
                 jedge "withdraws" ("acme/review:" ^ hex_two);
               ] );
         ])
  in
  (match Object.view void_any_revises with
  | Object.Void { revises; _ } ->
      Alcotest.(check int)
        "void accepts any content ID in revises" 3 (List.length revises)
  | _ -> Alcotest.fail "expected void view");
  let ext_v1_agent =
    obj_of_json
      (jobj
         [
           ("kind", jstr "acme/note");
           ("v", jint 1);
           ("agent", jstr "helper-bot");
           ("by", jstr "Ada");
           ("unsorted", jarr [ jstr "z"; jstr "a" ]);
         ])
  in
  (match Object.view ext_v1_agent with
  | Object.Extension { v = 1; edges = Some []; _ } -> ()
  | _ -> Alcotest.fail "expected v1 extension with empty edges view");
  let _ =
    obj_of_json
      (jobj
         [
           ("kind", jstr "acme/note");
           ("v", jint 1);
           ( "edges",
             jarr
               [
                 jedge "acme/checks" ("task:" ^ hex_one);
                 jedge "custom" ("req:" ^ hex_one);
                 jedge "sinter" ("name:" ^ hex_one);
               ] );
         ])
  in
  let ext_v2_arb_edges =
    obj_of_json
      (jobj
         [
           ("kind", jstr "acme/review");
           ("v", jint 2);
           ("agent", jstr "helper-bot");
           ("edges", jstr "not-an-array");
         ])
  in
  (match Object.view ext_v2_arb_edges with
  | Object.Extension { v = 2; edges = None; _ } -> ()
  | _ -> Alcotest.fail "expected v2 extension with edges = None");
  let ext_v2_empty_edges =
    obj_of_json
      (jobj
         [
           ("kind", jstr "acme/review");
           ("v", jint Json.max_integer);
           ("edges", jarr []);
         ])
  in
  match Object.view ext_v2_empty_edges with
  | Object.Extension { v; edges = None; _ } ->
      Alcotest.(check int) "max_integer v accepted" Json.max_integer v
  | _ -> Alcotest.fail "expected v>=2 extension with empty edges allowed"

let test_object_schema_validation_rejections () =
  let nid_billing = Content_id.to_string (name_id "billing") in
  let nid_cap = Content_id.to_string (name_id "billing#cap") in
  let pid_cap = Content_id.to_string (pin_id "billing#cap" "r1") in
  let req_id = "req:" ^ hex_one in
  let appr_id = "approval:" ^ hex_one in
  let void_id = "void:" ^ hex_one in
  let reject_json label j =
    Alcotest.(check bool)
      ("reject json: " ^ label) true
      (Option.is_none (Object.of_json j))
  in
  let reject_bytes label s =
    Alcotest.(check bool)
      ("reject bytes: " ^ label) true
      (Option.is_none (Object.of_bytes s))
  in
  reject_json "array" (jarr []);
  reject_json "string" (jstr "x");
  reject_json "int" (jint 1);
  reject_json "bool" (jbool true);
  reject_json "missing kind" (jobj [ ("v", jint 1) ]);
  reject_json "non-string kind" (jobj [ ("kind", jint 1); ("v", jint 1) ]);
  reject_json "unknown bare kind"
    (jobj [ ("kind", jstr "task"); ("v", jint 1) ]);
  reject_json "sinter namespace"
    (jobj [ ("kind", jstr "sinter/review"); ("v", jint 1) ]);
  reject_json "missing v" (jobj [ ("kind", jstr "acme/review") ]);
  reject_json "string v"
    (jobj [ ("kind", jstr "acme/review"); ("v", jstr "1") ]);
  reject_json "core v=2"
    (jobj [ ("kind", jstr "name"); ("name", jstr "a"); ("v", jint 2) ]);
  reject_json "core v=0"
    (jobj [ ("kind", jstr "name"); ("name", jstr "a"); ("v", jint 0) ]);
  reject_json "ext v=0" (jobj [ ("kind", jstr "acme/review"); ("v", jint 0) ]);
  reject_json "ext v=-1"
    (jobj [ ("kind", jstr "acme/review"); ("v", jint (-1)) ]);
  reject_json "stray id on core"
    (jobj
       [
         ("id", jstr nid_billing);
         ("kind", jstr "name");
         ("name", jstr "billing");
         ("v", jint 1);
       ]);
  reject_json "stray id on ext v1"
    (jobj
       [
         ("id", jstr ("acme/r:" ^ hex_one));
         ("kind", jstr "acme/r");
         ("v", jint 1);
       ]);
  reject_json "stray id on ext v2"
    (jobj
       [
         ("id", jstr ("acme/r:" ^ hex_one));
         ("kind", jstr "acme/r");
         ("v", jint 2);
       ]);
  reject_json "agent on approval"
    (jobj
       [
         ("agent", jstr "bot");
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "agent on decline"
    (jobj
       [
         ("agent", jstr "bot");
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "decline");
         ("v", jint 1);
       ]);
  reject_json "agent on void"
    (jobj
       [
         ("agent", jstr "bot");
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "withdraws" appr_id ]);
         ("kind", jstr "void");
         ("reason", jstr "bad");
         ("v", jint 1);
       ]);
  reject_json "missing by on approval"
    (jobj
       [
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "non-string by on approval"
    (jobj
       [
         ("by", jint 1);
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "unexpected by on name"
    (jobj
       [
         ("by", jstr "Ada");
         ("kind", jstr "name");
         ("name", jstr "a");
         ("v", jint 1);
       ]);
  reject_json "unexpected by on req"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "extra member on name"
    (jobj
       [
         ("extra", jint 1);
         ("kind", jstr "name");
         ("name", jstr "a");
         ("v", jint 1);
       ]);
  reject_json "extra member on pin"
    (jobj
       [
         ("extra", jint 1);
         ("kind", jstr "pin");
         ("label", jstr "r1");
         ("name", jstr "a");
         ("v", jint 1);
       ]);
  reject_json "extra member on ext"
    (jobj
       [
         ("external-ref", jstr "gh/1");
         ("extra", jint 1);
         ("kind", jstr "ext");
         ("v", jint 1);
       ]);
  reject_json "extra member on example"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("extra", jint 1);
         ("index", jint 1);
         ("kind", jstr "example");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "extra member on req"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("extra", jint 1);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "edges on name"
    (jobj
       [
         ("edges", jarr [ jedge "cites" nid_billing ]);
         ("kind", jstr "name");
         ("name", jstr "billing");
         ("v", jint 1);
       ]);
  reject_json "empty edges on name"
    (jobj
       [
         ("edges", jarr []);
         ("kind", jstr "name");
         ("name", jstr "billing");
         ("v", jint 1);
       ]);
  reject_json "design with full-name"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "design");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "decision with full-name"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "decision");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  List.iter
    (fun kw ->
      let w = Kw.to_string kw in
      reject_json (w ^ " with #part name")
        (jobj
           [
             ( "edges",
               jarr [ jedge "about" (Content_id.to_string (name_id "#cap")) ] );
             ("kind", jstr w);
             ("label", jstr "r1");
             ("name", jstr "#cap");
             ("text", jstr "x");
             ("v", jint 1);
           ]);
      reject_json (w ^ " missing text")
        (jobj
           [
             ("edges", jarr [ jedge "about" nid_billing ]);
             ("kind", jstr w);
             ("label", jstr "r1");
             ("name", jstr "billing");
             ("v", jint 1);
           ]))
    Kw.all;
  List.iter
    (fun kw ->
      let w = Kw.to_string kw in
      reject_json (w ^ " missing label")
        (jobj
           [
             ("edges", jarr [ jedge "about" nid_billing ]);
             ("kind", jstr w);
             ("name", jstr "billing");
             ("text", jstr "x");
             ("v", jint 1);
           ]))
    [ Kw.Design; Kw.Spec; Kw.Schema; Kw.Req; Kw.Atom; Kw.Decision ];
  reject_json "req invalid label *"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "*");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "term invalid label *"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "term");
         ("label", jstr "*");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "empty status array"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("status", jarr []);
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "non-array status"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("status", jstr "deprecated");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "unknown status word"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("status", jarr [ jstr "draft" ]);
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "status word with leading @"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("status", jarr [ jstr "@deprecated" ]);
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "duplicate status word"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("status", jarr [ jstr "deprecated"; jstr "deprecated" ]);
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "declared item missing about"
    (jobj
       [
         ("edges", jarr [ jedge "cites" pid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "declared item two about edges"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap; jedge "about" nid_billing ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "declared item about mismatches name"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_billing ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "design with items edge"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_billing; jedge "items" nid_cap ]);
         ("kind", jstr "design");
         ("label", jstr "r1");
         ("name", jstr "billing");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "req with items edge"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap; jedge "items" nid_billing ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "spec items targeting pin"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap; jedge "items" pid_cap ]);
         ("kind", jstr "spec");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "citation edge targeting req"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap; jedge "cites" req_id ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "unsorted edges"
    (jobj
       [
         ("edges", jarr [ jedge "cites" pid_cap; jedge "about" nid_cap ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "duplicate edges"
    (jobj
       [
         ( "edges",
           jarr
             [
               jedge "about" nid_cap;
               jedge "cites" pid_cap;
               jedge "cites" pid_cap;
             ] );
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "edge with extra member"
    (jobj
       [
         ( "edges",
           jarr
             [
               jobj
                 [
                   ("extra", jint 1);
                   ("kind", jstr "about");
                   ("to", jstr nid_cap);
                 ];
             ] );
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "example index 0"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("index", jint 0);
         ("kind", jstr "example");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "example index negative"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap ]);
         ("index", jint (-1));
         ("kind", jstr "example");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "example satisfies edge"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap; jedge "satisfies" pid_cap ]);
         ("index", jint 1);
         ("kind", jstr "example");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "example about targeting pin"
    (jobj
       [
         ("edges", jarr [ jedge "about" pid_cap ]);
         ("index", jint 1);
         ("kind", jstr "example");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "approval relative subject #cap"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "approval");
         ("subject", jstr "#cap");
         ("v", jint 1);
       ]);
  reject_json "approval non-string ts"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "approval");
         ("ts", jint 123);
         ("v", jint 1);
       ]);
  reject_json "decline non-string reason"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "decline");
         ("reason", jint 123);
         ("v", jint 1);
       ]);
  reject_json "decline non-string ts"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id ]);
         ("kind", jstr "decline");
         ("ts", jbool true);
         ("v", jint 1);
       ]);
  reject_json "void non-string ts"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "withdraws" appr_id ]);
         ("kind", jstr "void");
         ("reason", jstr "r");
         ("ts", jint 1);
         ("v", jint 1);
       ]);
  reject_json "void non-string reason"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "withdraws" appr_id ]);
         ("kind", jstr "void");
         ("reason", jint 1);
         ("v", jint 1);
       ]);
  reject_json "approval judges computed identity"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" nid_cap ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "approval judges example"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" ("example:" ^ hex_one) ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "approval judges approval"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" appr_id ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "approval two judges edges"
    (jobj
       [
         ("by", jstr "Ada");
         ( "edges",
           jarr
             [
               jedge "judges" ("req:" ^ hex_one);
               jedge "judges" ("req:" ^ hex_two);
             ] );
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "approval missing edges"
    (jobj [ ("by", jstr "Ada"); ("kind", jstr "approval"); ("v", jint 1) ]);
  reject_json "approval revises void"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id; jedge "revises" void_id ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "approval revises extension"
    (jobj
       [
         ("by", jstr "Ada");
         ( "edges",
           jarr
             [
               jedge "judges" req_id; jedge "revises" ("acme/review:" ^ hex_one);
             ] );
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "void missing reason"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "withdraws" appr_id ]);
         ("kind", jstr "void");
         ("v", jint 1);
       ]);
  reject_json "void missing withdraws"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "revises" appr_id ]);
         ("kind", jstr "void");
         ("reason", jstr "r");
         ("v", jint 1);
       ]);
  reject_json "void two withdraws"
    (jobj
       [
         ("by", jstr "Ada");
         ( "edges",
           jarr
             [
               jedge "withdraws" ("approval:" ^ hex_one);
               jedge "withdraws" ("approval:" ^ hex_two);
             ] );
         ("kind", jstr "void");
         ("reason", jstr "r");
         ("v", jint 1);
       ]);
  reject_json "void with judges edge"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id; jedge "withdraws" appr_id ]);
         ("kind", jstr "void");
         ("reason", jstr "bad");
         ("v", jint 1);
       ]);
  List.iter
    (fun bad_target ->
      reject_json
        ("void withdraws " ^ bad_target)
        (jobj
           [
             ("by", jstr "Ada");
             ("edges", jarr [ jedge "withdraws" bad_target ]);
             ("kind", jstr "void");
             ("reason", jstr "bad");
             ("v", jint 1);
           ]))
    [
      void_id;
      req_id;
      "design:" ^ hex_one;
      "spec:" ^ hex_one;
      "example:" ^ hex_one;
      nid_cap;
      pid_cap;
      "ext:" ^ hex_one;
      "task:" ^ hex_one;
      "sinter/review:" ^ hex_one;
    ];
  reject_json "v1 ext empty edges"
    (jobj [ ("edges", jarr []); ("kind", jstr "acme/review"); ("v", jint 1) ]);
  reject_json "v1 ext non-array edges"
    (jobj
       [ ("edges", jstr "bad"); ("kind", jstr "acme/review"); ("v", jint 1) ]);
  reject_json "v1 ext unsorted edges"
    (jobj
       [
         ("edges", jarr [ jedge "b" req_id; jedge "a" req_id ]);
         ("kind", jstr "acme/review");
         ("v", jint 1);
       ]);
  reject_json "v1 ext duplicate edges"
    (jobj
       [
         ("edges", jarr [ jedge "a" req_id; jedge "a" req_id ]);
         ("kind", jstr "acme/review");
         ("v", jint 1);
       ]);
  reject_json "v1 ext reserved edge kind"
    (jobj
       [
         ("edges", jarr [ jedge "sinter/bad" req_id ]);
         ("kind", jstr "acme/review");
         ("v", jint 1);
       ]);
  reject_json "v1 ext non-content-id edge target"
    (jobj
       [
         ("edges", jarr [ jedge "acme/checks" "billing#cap" ]);
         ("kind", jstr "acme/review");
         ("v", jint 1);
       ]);
  List.iter
    (fun (label, edge) ->
      reject_json ("edge object " ^ label)
        (jobj
           [
             ("edges", jarr [ edge ]);
             ("kind", jstr "acme/review");
             ("v", jint 1);
           ]))
    [
      ( "with kind and a wrong second key",
        jobj [ ("kind", jstr "acme/checks"); ("other", jstr req_id) ] );
      ( "with a wrong first key and to",
        jobj [ ("a", jstr "acme/checks"); ("to", jstr req_id) ] );
      ("with non-string kind", jobj [ ("kind", jint 1); ("to", jstr req_id) ]);
      ( "with non-string to",
        jobj [ ("kind", jstr "acme/checks"); ("to", jint 1) ] );
      ("with kind only", jobj [ ("kind", jstr "acme/checks") ]);
      ("that is a string", jstr "acme/checks");
    ];
  let task_id = "task:" ^ hex_one in
  reject_json "cites edge to an unknown bare kind word"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap; jedge "cites" task_id ]);
         ("kind", jstr "req");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "items edge to an unknown bare kind word"
    (jobj
       [
         ("edges", jarr [ jedge "about" nid_cap; jedge "items" task_id ]);
         ("kind", jstr "spec");
         ("label", jstr "r1");
         ("name", jstr "billing#cap");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "example about edge to an unknown bare kind word"
    (jobj
       [
         ("edges", jarr [ jedge "about" task_id ]);
         ("index", jint 1);
         ("kind", jstr "example");
         ("text", jstr "x");
         ("v", jint 1);
       ]);
  reject_json "approval judges an unknown bare kind word"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" task_id ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_json "approval revises an unknown bare kind word"
    (jobj
       [
         ("by", jstr "Ada");
         ("edges", jarr [ jedge "judges" req_id; jedge "revises" task_id ]);
         ("kind", jstr "approval");
         ("v", jint 1);
       ]);
  reject_bytes "trailing LF" "{\"kind\":\"acme/review\",\"v\":1}\n";
  reject_bytes "non-canonical spaces" "{\"kind\": \"acme/review\", \"v\": 1}";
  reject_bytes "unsorted JSON keys" "{\"v\":1,\"kind\":\"acme/review\"}";
  reject_bytes "UTF-8 BOM" "\xef\xbb\xbf{\"kind\":\"acme/review\",\"v\":1}";
  reject_bytes "non-UTF-8" "\xff";
  reject_bytes "null member" "{\"kind\":\"acme/review\",\"v\":1,\"x\":null}"

let test_object_constructors () =
  Alcotest.(check bool)
    "name rejects empty" true
    (Option.is_none (Object.name (text "")));
  Alcotest.(check bool)
    "name rejects bad" true
    (Option.is_none (Object.name (text "a#b#c")));
  Alcotest.(check bool)
    "pin rejects *" true
    (Option.is_none (Object.pin ~name:(text "billing") ~label:(text "*")));
  Alcotest.(check bool)
    "ext rejects no slash" true
    (Option.is_none (Object.ext ~external_ref:(text "rfc8259")));
  let n1 = name_id "billing#a" in
  let n2 = name_id "billing#b" in
  let p1 = pin_id "billing#a" "r1" in
  let sp =
    unwrap_some "spec constructor dedup/sort"
      (Object.declared_item ~kind:Kw.Spec ~name:(text "billing#s")
         ~label:(Some (text "r1"))
         ~text:(text "Spec.") ~deprecated:false ~items:[ n2; n1; n2 ]
         ~citations:
           [
             { Edge.kind = Edge.Refines; target = n2 };
             { Edge.kind = Edge.Cites; target = p1 };
             { Edge.kind = Edge.Cites; target = p1 };
           ])
  in
  Alcotest.(check bool)
    "spec constructor round-trips of_bytes" true
    (match Object.of_bytes (Object.bytes sp) with
    | Some sp' -> Object.equal sp sp'
    | None -> false);
  (match Object.view sp with
  | Object.Declared_item { items; citations; _ } ->
      Alcotest.(check int) "items deduplicated" 2 (List.length items);
      Alcotest.(check int) "citations deduplicated" 2 (List.length citations)
  | _ -> Alcotest.fail "expected spec view");
  Alcotest.(check bool)
    "design constructor rejects items" true
    (Option.is_none
       (Object.declared_item ~kind:Kw.Design ~name:(text "billing")
          ~label:(Some (text "r1"))
          ~text:(text "x") ~deprecated:false ~items:[ n1 ] ~citations:[]));
  Alcotest.(check bool)
    "spec constructor rejects non-name item target" true
    (Option.is_none
       (Object.declared_item ~kind:Kw.Spec ~name:(text "billing#s")
          ~label:(Some (text "r1"))
          ~text:(text "x") ~deprecated:false ~items:[ p1 ] ~citations:[]));
  List.iter
    (fun bad_ek ->
      Alcotest.(check bool)
        ("declared_item rejects non-citation edge " ^ Edge.kind_to_string bad_ek)
        true
        (Option.is_none
           (Object.declared_item ~kind:Kw.Req ~name:(text "billing#r")
              ~label:(Some (text "r1"))
              ~text:(text "x") ~deprecated:false ~items:[]
              ~citations:[ { Edge.kind = bad_ek; target = n1 } ])))
    [
      Edge.About;
      Edge.Items;
      Edge.Judges;
      Edge.Revises;
      Edge.Withdraws;
      edge_other "acme/x";
    ];
  let spec_with ~items ~citations =
    Object.declared_item ~kind:Kw.Spec ~name:(text "billing#s")
      ~label:(Some (text "r1"))
      ~text:(text "x") ~deprecated:false ~items ~citations
  in
  Alcotest.(check bool)
    "spec accepts an items edge through items" true
    (Option.is_some (spec_with ~items:[ n1 ] ~citations:[]));
  Alcotest.(check bool)
    "spec rejects an items edge through citations" true
    (Option.is_none
       (spec_with ~items:[]
          ~citations:[ { Edge.kind = Edge.Items; target = n1 } ]));
  Alcotest.(check bool)
    "spec rejects an items edge through citations beside the same items edge"
    true
    (Option.is_none
       (spec_with ~items:[ n1 ]
          ~citations:[ { Edge.kind = Edge.Items; target = n1 } ]));
  List.iter
    (fun (kind, name) ->
      Alcotest.(check bool)
        ("declared_item rejects its own about edge through citations: " ^ name)
        true
        (Option.is_none
           (Object.declared_item ~kind ~name:(text name)
              ~label:(Some (text "r1"))
              ~text:(text "x") ~deprecated:false ~items:[]
              ~citations:[ { Edge.kind = Edge.About; target = name_id name } ])))
    [ (Kw.Spec, "billing#s"); (Kw.Req, "billing#r"); (Kw.Term, "billing#t") ];
  Alcotest.(check bool)
    "declared_item rejects an extension edge kind beside a valid citation" true
    (Option.is_none
       (Object.declared_item ~kind:Kw.Req ~name:(text "billing#r")
          ~label:(Some (text "r1"))
          ~text:(text "x") ~deprecated:false ~items:[]
          ~citations:
            [
              { Edge.kind = Edge.Cites; target = p1 };
              { Edge.kind = edge_other "acme/x"; target = p1 };
            ]));
  List.iter
    (fun kind ->
      List.iter
        (fun bad_name ->
          Alcotest.(check bool)
            ("declared_item rejects name " ^ String.escaped bad_name ^ " on "
           ^ Kw.to_string kind)
            true
            (Option.is_none
               (Object.declared_item ~kind ~name:(text bad_name)
                  ~label:(Some (text "r1"))
                  ~text:(text "x") ~deprecated:false ~items:[] ~citations:[])))
        [ ""; "not a name!"; "a#b#c" ])
    Kw.all;
  List.iter
    (fun bad_parent ->
      Alcotest.(check bool)
        ("example rejects parent_name " ^ String.escaped bad_parent)
        true
        (Option.is_none
           (Object.example ~parent_name:(text bad_parent) ~index:1
              ~text:(text "x") ~cites:[])))
    [ ""; "not a name!"; "a#b#c" ];
  Alcotest.(check bool)
    "example accepts a valid parent_name" true
    (Option.is_some
       (Object.example ~parent_name:(text "billing#a") ~index:1 ~text:(text "x")
          ~cites:[]));
  List.iter
    (fun (kind, name) ->
      match Object.view (decl_obj kind name ~label:"r7" "x") with
      | Object.Declared_item { label; _ } ->
          Alcotest.(check (option string))
            ("view label on " ^ Kw.to_string kind)
            (Some "r7")
            (Option.map Text.encode label)
      | _ -> Alcotest.failf "expected a declared item: %s" name)
    [
      (Kw.Design, "billing");
      (Kw.Spec, "billing#s");
      (Kw.Schema, "billing#sc");
      (Kw.Req, "billing#r");
      (Kw.Atom, "billing#a");
      (Kw.Term, "billing#t");
      (Kw.Decision, "use-cents");
    ];
  Alcotest.(check bool)
    "declared_item rejects non-computed-identity citation target" true
    (Option.is_none
       (Object.declared_item ~kind:Kw.Req ~name:(text "billing#r")
          ~label:(Some (text "r1"))
          ~text:(text "x") ~deprecated:false ~items:[]
          ~citations:
            [ { Edge.kind = Edge.Cites; target = cid ("req:" ^ hex_one) } ]));
  Alcotest.(check bool)
    "example rejects index 0" true
    (Option.is_none
       (Object.example ~parent_name:(text "billing") ~index:0 ~text:(text "x")
          ~cites:[]));
  Alcotest.(check bool)
    "example rejects index > max_integer" true
    (Option.is_none
       (Object.example ~parent_name:(text "billing")
          ~index:(Json.max_integer + 1) ~text:(text "x") ~cites:[]));
  Alcotest.(check bool)
    "example accepts max_integer" true
    (Option.is_some
       (Object.example ~parent_name:(text "billing") ~index:Json.max_integer
          ~text:(text "x") ~cites:[ p1; n1; p1 ]));
  let r_id = cid ("req:" ^ hex_one) in
  let a1 = cid ("approval:" ^ hex_one) in
  let a2 = cid ("decline:" ^ hex_two) in
  let ap =
    unwrap_some "approval dedup"
      (Object.approval ~by:(text "Ada") ~judges:r_id ~revises:[ a2; a1; a2 ]
         ~subject:(text "billing#r")
         ~ts:(text "2026-12-04T00:00:00Z")
         ())
  in
  (match Object.view ap with
  | Object.Approval { revises; _ } ->
      Alcotest.(check (list string))
        "revises sorted and deduped"
        [ Content_id.to_string a1; Content_id.to_string a2 ]
        (List.map Content_id.to_string revises)
  | _ -> Alcotest.fail "expected approval view");
  Alcotest.(check bool)
    "approval rejects non-declared judges" true
    (Option.is_none
       (Object.approval ~by:(text "Ada") ~judges:n1 ~revises:[] ()));
  Alcotest.(check bool)
    "approval rejects void in revises" true
    (Option.is_none
       (Object.approval ~by:(text "Ada") ~judges:r_id
          ~revises:[ cid ("void:" ^ hex_one) ]
          ()));
  Alcotest.(check bool)
    "approval rejects #part subject" true
    (Option.is_none
       (Object.approval ~by:(text "Ada") ~judges:r_id ~revises:[]
          ~subject:(text "#cap") ()));
  Alcotest.(check bool)
    "decline rejects #part subject" true
    (Option.is_none
       (Object.decline ~by:(text "Ada") ~judges:r_id ~revises:[]
          ~subject:(text "#cap") ()));
  Alcotest.(check bool)
    "void rejects non-withdrawable target" true
    (Option.is_none
       (Object.void ~by:(text "Ada") ~reason:(text "r")
          ~withdraws:(cid ("void:" ^ hex_one))
          ~revises:[] ()));
  Alcotest.(check bool)
    "void accepts task content ID in revises" true
    (Option.is_some
       (Object.void ~by:(text "Ada") ~reason:(text "r") ~withdraws:a1
          ~revises:[ cid ("task:" ^ hex_one); a2; cid ("task:" ^ hex_one) ]
          ~ts:(text "2026-12-04T00:00:00Z")
          ()))

let test_persons () =
  Alcotest.(check bool)
    "unbound includes Ada" true
    (Persons.includes Persons.unbound (text "Ada"));
  Alcotest.(check bool)
    "unbound includes empty" true
    (Persons.includes Persons.unbound (text ""));
  let empty = Persons.listed [] in
  Alcotest.(check bool)
    "listed [] excludes Ada" false
    (Persons.includes empty (text "Ada"));
  let some =
    Persons.listed [ text "Ada"; text "Bo"; text "Ada"; text "caf\xc3\xa9" ]
  in
  Alcotest.(check bool)
    "listed includes Ada" true
    (Persons.includes some (text "Ada"));
  Alcotest.(check bool)
    "listed includes Bo" true
    (Persons.includes some (text "Bo"));
  Alcotest.(check bool)
    "listed case-sensitive" false
    (Persons.includes some (text "ada"));
  Alcotest.(check bool)
    "listed no trimming" false
    (Persons.includes some (text "Ada "));
  Alcotest.(check bool)
    "listed no Unicode normalization" false
    (Persons.includes some (text "cafe\xcc\x81"))

let test_statements_void_acceptance_and_withdrawal () =
  let req = decl_obj Kw.Req "billing#cap" ~label:"r1" "Limit." in
  let rid = Object.content_id req in
  let a1 = approval_obj "Ada" rid in
  let a1_id = Object.content_id a1 in
  let a2 = approval_obj ~revises:[ a1_id ] "Bo" rid in
  let a2_id = Object.content_id a2 in
  let v_match = void_obj ~revises:[ a1_id ] "Cy" "oops" a2_id in
  let v_missing_rev = void_obj ~revises:[] "Cy" "oops" a2_id in
  let v_extra_rev = void_obj ~revises:[ a1_id; a2_id ] "Cy" "oops" a2_id in
  let st =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ a1; a2; v_match; v_missing_rev; v_extra_rev ]
      ~base:None
  in
  Alcotest.(check bool)
    "non-void void_accepted is false" false
    (Statements.void_accepted st a1);
  Alcotest.(check bool)
    "matching void accepted" true
    (Statements.void_accepted st v_match);
  Alcotest.(check bool)
    "missing revises void rejected" false
    (Statements.void_accepted st v_missing_rev);
  Alcotest.(check bool)
    "extra revises void rejected" false
    (Statements.void_accepted st v_extra_rev);
  let st_base_consulted =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ v_match; v_missing_rev ] ~base:(Some [ a2 ])
  in
  Alcotest.(check bool)
    "target only in base: matching revises accepted" true
    (Statements.void_accepted st_base_consulted v_match);
  Alcotest.(check bool)
    "target only in base: mismatched revises rejected" false
    (Statements.void_accepted st_base_consulted v_missing_rev);
  let st_target_in_both =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ a2; v_match; v_missing_rev ]
      ~base:(Some [ a1; a2 ])
  in
  Alcotest.(check bool)
    "target in T and B: matching revises accepted" true
    (Statements.void_accepted st_target_in_both v_match);
  Alcotest.(check bool)
    "target in T and B: mismatched revises rejected" false
    (Statements.void_accepted st_target_in_both v_missing_rev);
  let a3 = approval_obj ~revises:[ a2_id; a1_id ] "Eve" rid in
  let a3_id = Object.content_id a3 in
  let v_both = void_obj ~revises:[ a2_id; a1_id ] "Cy" "oops" a3_id in
  let v_first = void_obj ~revises:[ a1_id ] "Cy" "oops" a3_id in
  let v_second = void_obj ~revises:[ a2_id ] "Cy" "oops" a3_id in
  let st_two_revises =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ a1; a2; a3; v_both; v_first; v_second ]
      ~base:None
  in
  Alcotest.(check bool)
    "void copying both revises targets accepted" true
    (Statements.void_accepted st_two_revises v_both);
  Alcotest.(check bool)
    "void copying only the first revises target rejected" false
    (Statements.void_accepted st_two_revises v_first);
  Alcotest.(check bool)
    "void copying only the second revises target rejected" false
    (Statements.void_accepted st_two_revises v_second);
  let st_absent_both =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ v_match; v_missing_rev ] ~base:None
  in
  Alcotest.(check bool)
    "target absent from T and B: accepted with revises" true
    (Statements.void_accepted st_absent_both v_match);
  Alcotest.(check bool)
    "target absent from T and B: accepted without revises" true
    (Statements.void_accepted st_absent_both v_missing_rev);
  Alcotest.(check bool)
    "withdrawn true even when target absent from T" true
    (Statements.withdrawn st_absent_both a2_id);
  let st_void_only_in_base =
    Statements.evaluate ~persons:Persons.unbound ~objects:[ a1; a2 ]
      ~base:(Some [ v_match ])
  in
  Alcotest.(check bool)
    "void only in base not accepted in T" false
    (Statements.void_accepted st_void_only_in_base v_match);
  Alcotest.(check bool)
    "void only in base does not count in T" false
    (Statements.void_counts st_void_only_in_base v_match);
  Alcotest.(check bool)
    "void only in base withdraws nothing in T" false
    (Statements.withdrawn st_void_only_in_base a2_id);
  let st_unlisted =
    Statements.evaluate
      ~persons:(Persons.listed [ text "Ada" ])
      ~objects:[ a1; a2; v_match ] ~base:None
  in
  Alcotest.(check bool)
    "unlisted void still accepted" true
    (Statements.void_accepted st_unlisted v_match);
  Alcotest.(check bool)
    "unlisted void does not count" false
    (Statements.void_counts st_unlisted v_match);
  Alcotest.(check bool)
    "unlisted void withdraws nothing" false
    (Statements.withdrawn st_unlisted a2_id);
  let st_bad_void_only =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ a1; a2; v_missing_rev ] ~base:None
  in
  Alcotest.(check bool)
    "unaccepted void does not count" false
    (Statements.void_counts st_bad_void_only v_missing_rev);
  Alcotest.(check bool)
    "unaccepted void withdraws nothing" false
    (Statements.withdrawn st_bad_void_only a2_id);
  let ext_v1 =
    obj_of_json
      (jobj
         [
           ("kind", jstr "acme/review");
           ("v", jint 1);
           ( "edges",
             jarr
               [
                 jedge "acme/checks" (Content_id.to_string rid);
                 jedge "revises" (Content_id.to_string a1_id);
               ] );
         ])
  in
  let ext_v1_id = Object.content_id ext_v1 in
  let v_ext_ok = void_obj ~revises:[ a1_id ] "Ada" "bad" ext_v1_id in
  let v_ext_bad = void_obj ~revises:[ a1_id; rid ] "Ada" "bad" ext_v1_id in
  let v_ext_empty = void_obj ~revises:[] "Ada" "bad" ext_v1_id in
  let st_ext1 =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ a1; ext_v1; v_ext_ok; v_ext_bad; v_ext_empty ]
      ~base:None
  in
  Alcotest.(check bool)
    "v1 ext void matching revises accepted" true
    (Statements.void_accepted st_ext1 v_ext_ok);
  Alcotest.(check bool)
    "v1 ext void copying non-revises edge rejected" false
    (Statements.void_accepted st_ext1 v_ext_bad);
  Alcotest.(check bool)
    "v1 ext void empty revises rejected" false
    (Statements.void_accepted st_ext1 v_ext_empty);
  Alcotest.(check bool)
    "counting void withdrawing extension does NOT replace judgment a1" true
    (List.exists (Object.equal a1) (Statements.latest st_ext1 rid));
  let ext_v2 =
    obj_of_json
      (jobj
         [
           ("kind", jstr "acme/review");
           ("v", jint 2);
           ("edges", jarr [ jedge "revises" (Content_id.to_string a1_id) ]);
         ])
  in
  let ext_v2_id = Object.content_id ext_v2 in
  let v_ext2_empty = void_obj ~revises:[] "Ada" "bad" ext_v2_id in
  let v_ext2_rev = void_obj ~revises:[ a1_id ] "Ada" "bad" ext_v2_id in
  let st_ext2 =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ ext_v2; v_ext2_empty; v_ext2_rev ]
      ~base:None
  in
  Alcotest.(check bool)
    "v2 ext void ignores revises (empty)" true
    (Statements.void_accepted st_ext2 v_ext2_empty);
  Alcotest.(check bool)
    "v2 ext void ignores revises (non-empty)" true
    (Statements.void_accepted st_ext2 v_ext2_rev)

let test_statements_judgments_latest_and_conflict () =
  let req1 = decl_obj Kw.Req "billing#cap" ~label:"r1" "Limit 1." in
  let req2 = decl_obj Kw.Req "billing#floor" ~label:"r1" "Limit 2." in
  let r1 = Object.content_id req1 in
  let r2 = Object.content_id req2 in
  let a1 = approval_obj "Ada" r1 in
  let d1 = decline_obj ~reason:"no" "Bo" r1 in
  let other_a = approval_obj "Ada" r2 in
  let bad_cross_topic =
    approval_obj ~revises:[ Object.content_id other_a ] "Bo" r1
  in
  let bad_missing =
    approval_obj ~revises:[ cid ("approval:" ^ hex_zero) ] "Bo" r1
  in
  let withdrawn_missing_id = cid ("approval:" ^ hex_one) in
  let v_missing = void_obj "Ada" "deleted" withdrawn_missing_id in
  let ok_revises_withdrawn =
    approval_obj ~revises:[ withdrawn_missing_id ] "Bo" r1
  in
  let st =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:
        [
          a1;
          a1;
          d1;
          other_a;
          bad_cross_topic;
          bad_missing;
          v_missing;
          ok_revises_withdrawn;
        ]
      ~base:None
  in
  Alcotest.(check bool)
    "non-judgment accepted false" false
    (Statements.judgment_accepted st v_missing);
  Alcotest.(check bool)
    "a1 accepted (absent declared item)" true
    (Statements.judgment_accepted st a1);
  Alcotest.(check int)
    "duplicate object in input appears once in latest" 3
    (List.length (Statements.latest st r1));
  Alcotest.(check bool)
    "cross-topic revises not accepted" false
    (Statements.judgment_accepted st bad_cross_topic);
  Alcotest.(check bool)
    "cross-topic revises does not count" false
    (Statements.judgment_counts st bad_cross_topic);
  Alcotest.(check bool)
    "missing unwithdrawn revises not accepted" false
    (Statements.judgment_accepted st bad_missing);
  Alcotest.(check bool)
    "withdrawn missing revises accepted" true
    (Statements.judgment_accepted st ok_revises_withdrawn);
  Alcotest.(check bool)
    "conflict with approval and decline" true
    (Statements.conflict st r1);
  let v_other = void_obj "Ada" "withdraw other" (Object.content_id other_a) in
  let st_cross_withdrawn =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ other_a; v_other; bad_cross_topic ]
      ~base:None
  in
  Alcotest.(check bool)
    "revises naming withdrawn judgment is accepted via withdrawn disjunct" true
    (Statements.judgment_accepted st_cross_withdrawn bad_cross_topic);
  let settle =
    approval_obj
      ~revises:
        [
          Object.content_id a1;
          Object.content_id d1;
          Object.content_id ok_revises_withdrawn;
        ]
      "Cy" r1
  in
  let st_settled =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ a1; d1; v_missing; ok_revises_withdrawn; settle ]
      ~base:None
  in
  Alcotest.(check bool)
    "settled has no conflict" false
    (Statements.conflict st_settled r1);
  Alcotest.(check (list string))
    "settled latest is [settle]"
    [ Content_id.to_string (Object.content_id settle) ]
    (List.map
       (fun o -> Content_id.to_string (Object.content_id o))
       (Statements.latest st_settled r1));
  let v_d1 = void_obj "Ada" "retract decline" (Object.content_id d1) in
  let st_void_settled =
    Statements.evaluate ~persons:Persons.unbound ~objects:[ a1; d1; v_d1 ]
      ~base:None
  in
  Alcotest.(check bool)
    "withdrawn d1 still judgment_accepted" true
    (Statements.judgment_accepted st_void_settled d1);
  Alcotest.(check bool)
    "withdrawn d1 does not count" false
    (Statements.judgment_counts st_void_settled d1);
  Alcotest.(check bool)
    "voiding d1 settles conflict" false
    (Statements.conflict st_void_settled r1);
  Alcotest.(check (list string))
    "latest after voiding d1 is [a1]"
    [ Content_id.to_string (Object.content_id a1) ]
    (List.map
       (fun o -> Content_id.to_string (Object.content_id o))
       (Statements.latest st_void_settled r1));
  let b_revises_d = approval_obj ~revises:[ Object.content_id d1 ] "Ada" r1 in
  let v_b =
    void_obj
      ~revises:[ Object.content_id d1 ]
      "Cy" "retract B"
      (Object.content_id b_revises_d)
  in
  let st_ontology_ex =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ d1; b_revises_d; v_b ] ~base:None
  in
  Alcotest.(check int)
    "ontology.md worked example: D stays replaced when B is withdrawn" 0
    (List.length (Statements.latest st_ontology_ex r1));
  let st_deleted_b =
    Statements.evaluate ~persons:Persons.unbound ~objects:[ d1; v_b ]
      ~base:(Some [ b_revises_d ])
  in
  Alcotest.(check int)
    "void withdrawing deleted approval still replaces D via copied revises" 0
    (List.length (Statements.latest st_deleted_b r1));
  let st_unlisted_a =
    Statements.evaluate
      ~persons:(Persons.listed [ text "Bo" ])
      ~objects:[ a1; d1 ] ~base:None
  in
  Alcotest.(check bool)
    "unlisted a1 still accepted" true
    (Statements.judgment_accepted st_unlisted_a a1);
  Alcotest.(check bool)
    "unlisted a1 does not count" false
    (Statements.judgment_counts st_unlisted_a a1);
  Alcotest.(check bool)
    "unlisted a1 does not conflict with Bo's d1" false
    (Statements.conflict st_unlisted_a r1);
  let st_revises_unlisted =
    Statements.evaluate
      ~persons:(Persons.listed [ text "Ada" ])
      ~objects:[ d1; b_revises_d ] ~base:None
  in
  Alcotest.(check bool)
    "revising an unlisted same-topic judgment in T is accepted" true
    (Statements.judgment_accepted st_revises_unlisted b_revises_d);
  let st_base_only_target =
    Statements.evaluate ~persons:Persons.unbound ~objects:[ b_revises_d ]
      ~base:(Some [ d1 ])
  in
  Alcotest.(check bool)
    "revises target only in base without counting void in T is not accepted"
    false
    (Statements.judgment_accepted st_base_only_target b_revises_d);
  Alcotest.(check bool)
    "judgment only in base is not accepted in T" false
    (Statements.judgment_accepted st_base_only_target d1);
  let sample_j1 =
    obj_of_bytes
      "{\"by\":\"Ada Lovelace \
       <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:3fc4ccfe745870e2c0d99f71f30ff065\"}],\"kind\":\"approval\",\"v\":1}"
  in
  let sample_j2 =
    obj_of_bytes
      "{\"by\":\"Bo Chen \
       <bo@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:7692c3ad3540bb803c020b3aee66cd88\"},{\"kind\":\"revises\",\"to\":\"approval:78efa0652722999f6fe5fa9f83b40311\"}],\"kind\":\"approval\",\"v\":1}"
  in
  let sample_j3 =
    obj_of_bytes
      "{\"by\":\"Ada Lovelace \
       <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:7692c3ad3540bb803c020b3aee66cd88\"},{\"kind\":\"revises\",\"to\":\"approval:00000000000000000000000000000000\"}],\"kind\":\"approval\",\"v\":1}"
  in
  let st_sample =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ sample_j1; sample_j2; sample_j3 ]
      ~base:None
  in
  Alcotest.(check bool)
    "approval.md sample j1 accepted" true
    (Statements.judgment_accepted st_sample sample_j1);
  Alcotest.(check bool)
    "approval.md sample j2 rejected" false
    (Statements.judgment_accepted st_sample sample_j2);
  Alcotest.(check bool)
    "approval.md sample j3 rejected" false
    (Statements.judgment_accepted st_sample sample_j3)

let expected_citation_fits kind ~source ~cited =
  let req_or_schema = function
    | Citation.Declared_item (Kw.Req | Kw.Schema) -> true
    | _ -> false
  in
  let refines_group = function
    | Kw.Design | Kw.Spec | Kw.Req -> 0
    | Kw.Schema | Kw.Atom | Kw.Term -> 1
    | Kw.Decision -> 2
  in
  match kind with
  | Citation.Cites -> true
  | Citation.Satisfies -> (
      match source with
      | Citation.Example -> false
      | Citation.Declared _ | Citation.Test | Citation.Site ->
          req_or_schema cited)
  | Citation.Verifies -> (
      match source with
      | Citation.Test -> req_or_schema cited
      | Citation.Declared _ | Citation.Example | Citation.Site -> false)
  | Citation.Refines -> (
      match (source, cited) with
      | Citation.Declared s, Citation.Declared_item c ->
          refines_group s = refines_group c
      | _ -> false)
  | Citation.Supersedes -> (
      match (source, cited) with
      | Citation.Declared s, Citation.Declared_item c -> s = c
      | _ -> false)

let test_citation_matrix_and_suspect () =
  let edge_map =
    [
      (Edge.Cites, Some Citation.Cites);
      (Edge.Satisfies, Some Citation.Satisfies);
      (Edge.Verifies, Some Citation.Verifies);
      (Edge.Refines, Some Citation.Refines);
      (Edge.Supersedes, Some Citation.Supersedes);
      (Edge.About, None);
      (Edge.Items, None);
      (Edge.Judges, None);
      (Edge.Revises, None);
      (Edge.Withdraws, None);
      (edge_other "acme/checks", None);
      (edge_other "custom", None);
    ]
  in
  List.iter
    (fun (ek, expected) ->
      Alcotest.(check bool)
        ("of_edge_kind " ^ Edge.kind_to_string ek)
        true
        (Citation.of_edge_kind ek = expected))
    edge_map;
  let all_kinds =
    [
      Citation.Cites;
      Citation.Satisfies;
      Citation.Verifies;
      Citation.Refines;
      Citation.Supersedes;
    ]
  in
  let all_sources =
    List.map (fun kw -> Citation.Declared kw) Kw.all
    @ [ Citation.Example; Citation.Test; Citation.Site ]
  in
  let all_cited =
    List.map (fun kw -> Citation.Declared_item kw) Kw.all
    @ [ Citation.External ]
  in
  List.iter
    (fun kind ->
      List.iter
        (fun source ->
          List.iter
            (fun cited ->
              let exp = expected_citation_fits kind ~source ~cited in
              Alcotest.(check bool)
                "citation fits cell" exp
                (Citation.fits kind ~source ~cited))
            all_cited)
        all_sources)
    all_kinds;
  let l = text "r1" in
  Alcotest.(check bool)
    "suspect No_item is false" false
    (Citation.suspect ~label:l Citation.No_item);
  Alcotest.(check bool)
    "suspect Duplicates is true" true
    (Citation.suspect ~label:l Citation.Duplicates);
  Alcotest.(check bool)
    "suspect Current None is true" true
    (Citation.suspect ~label:l (Citation.Current None));
  Alcotest.(check bool)
    "suspect Current same label is false" false
    (Citation.suspect ~label:l (Citation.Current (Some (text "r1"))));
  Alcotest.(check bool)
    "suspect Current different label is true" true
    (Citation.suspect ~label:l (Citation.Current (Some (text "r2"))));
  Alcotest.(check bool)
    "suspect Current case-different label is true" true
    (Citation.suspect ~label:l (Citation.Current (Some (text "R1"))))

let test_tree_items () =
  let empty = unwrap_some "empty tree_items" (Tree_items.make []) in
  Alcotest.(check int) "empty length" 0 (Tree_items.length empty);
  assert_invalid_arg "get 0 on empty" (fun () ->
      ignore (Tree_items.get empty 0));
  assert_invalid_arg "kind 0 on empty" (fun () ->
      ignore (Tree_items.kind empty 0));
  assert_invalid_arg "deprecated 0 on empty" (fun () ->
      ignore (Tree_items.deprecated empty 0));
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Design." in
  let sp = decl_obj Kw.Spec "billing#inv" ~label:"r1" "Spec." in
  let r = decl_obj Kw.Req "billing#cap" ~label:"r1" ~deprecated:true "Req." in
  let sch = decl_obj Kw.Schema "billing#s" ~label:"r1" "Schema." in
  let at = decl_obj Kw.Atom "billing#a" ~label:"r1" "Atom." in
  let tm = decl_obj Kw.Term "billing#t" "Term." in
  let top_sp = decl_obj Kw.Spec "standalone" ~label:"r1" "Top spec." in
  let top_r = decl_obj Kw.Req "standalone#r" ~label:"r1" "Top req." in
  let dec = decl_obj Kw.Decision "use-sha" ~label:"r1" "Decision." in
  let valid =
    unwrap_some "full hierarchy"
      (Tree_items.make
         [
           { Tree_items.object_ = d; design = None; specification = None };
           { Tree_items.object_ = sp; design = Some 0; specification = None };
           { Tree_items.object_ = r; design = Some 0; specification = Some 1 };
           { Tree_items.object_ = sch; design = Some 0; specification = None };
           { Tree_items.object_ = at; design = Some 0; specification = Some 1 };
           { Tree_items.object_ = tm; design = None; specification = None };
           { Tree_items.object_ = top_sp; design = None; specification = None };
           { Tree_items.object_ = top_r; design = None; specification = Some 6 };
           { Tree_items.object_ = dec; design = None; specification = None };
           { Tree_items.object_ = r; design = Some 0; specification = Some 1 };
         ])
  in
  Alcotest.(check int)
    "length keeps duplicate objects" 10 (Tree_items.length valid);
  Alcotest.(check bool)
    "kind 0 is Design" true
    (Tree_items.kind valid 0 = Kw.Design);
  Alcotest.(check bool) "kind 2 is Req" true (Tree_items.kind valid 2 = Kw.Req);
  Alcotest.(check bool)
    "deprecated 0 is false" false
    (Tree_items.deprecated valid 0);
  Alcotest.(check bool)
    "deprecated 2 is true" true
    (Tree_items.deprecated valid 2);
  Alcotest.(check bool)
    "get 2 returns item" true
    (Object.equal (Tree_items.get valid 2).object_ r);
  assert_invalid_arg "get -1" (fun () -> ignore (Tree_items.get valid (-1)));
  assert_invalid_arg "get len" (fun () -> ignore (Tree_items.get valid 10));
  assert_invalid_arg "kind -1" (fun () -> ignore (Tree_items.kind valid (-1)));
  assert_invalid_arg "kind len" (fun () -> ignore (Tree_items.kind valid 10));
  assert_invalid_arg "deprecated -1" (fun () ->
      ignore (Tree_items.deprecated valid (-1)));
  assert_invalid_arg "deprecated len" (fun () ->
      ignore (Tree_items.deprecated valid 10));
  let reverse_valid =
    Tree_items.make
      [
        { Tree_items.object_ = r; design = Some 1; specification = None };
        { Tree_items.object_ = d; design = None; specification = None };
      ]
  in
  Alcotest.(check bool)
    "reverse order indices allowed" true
    (Option.is_some reverse_valid);
  let ex =
    unwrap_some "example"
      (Object.example ~parent_name:(text "billing") ~index:1 ~text:(text "x")
         ~cites:[])
  in
  let appr = approval_obj "Ada" (Object.content_id r) in
  let bad_cases =
    [
      ( "non-declared example",
        [ { Tree_items.object_ = ex; design = None; specification = None } ] );
      ( "non-declared approval",
        [ { Tree_items.object_ = appr; design = None; specification = None } ]
      );
      ( "non-declared name",
        [
          {
            Tree_items.object_ = name_obj "a";
            design = None;
            specification = None;
          };
        ] );
      ( "design index negative",
        [ { Tree_items.object_ = r; design = Some (-1); specification = None } ]
      );
      ( "design index out of bounds",
        [ { Tree_items.object_ = r; design = Some 1; specification = None } ] );
      ( "spec index negative",
        [ { Tree_items.object_ = r; design = None; specification = Some (-1) } ]
      );
      ( "spec index out of bounds",
        [ { Tree_items.object_ = r; design = None; specification = Some 1 } ] );
      ( "design points to spec",
        [
          { Tree_items.object_ = top_sp; design = None; specification = None };
          { Tree_items.object_ = r; design = Some 0; specification = None };
        ] );
      ( "specification points to design",
        [
          { Tree_items.object_ = d; design = None; specification = None };
          { Tree_items.object_ = r; design = None; specification = Some 0 };
        ] );
      ( "design with design holder",
        [
          { Tree_items.object_ = d; design = None; specification = None };
          { Tree_items.object_ = d; design = Some 0; specification = None };
        ] );
      ( "design with spec holder",
        [
          { Tree_items.object_ = top_sp; design = None; specification = None };
          { Tree_items.object_ = d; design = None; specification = Some 0 };
        ] );
      ( "decision with design holder",
        [
          { Tree_items.object_ = d; design = None; specification = None };
          { Tree_items.object_ = dec; design = Some 0; specification = None };
        ] );
      ( "decision with spec holder",
        [
          { Tree_items.object_ = top_sp; design = None; specification = None };
          { Tree_items.object_ = dec; design = None; specification = Some 0 };
        ] );
      ( "spec with spec holder",
        [
          { Tree_items.object_ = top_sp; design = None; specification = None };
          { Tree_items.object_ = sp; design = None; specification = Some 0 };
        ] );
      ( "spec child missing design of spec",
        [
          { Tree_items.object_ = d; design = None; specification = None };
          { Tree_items.object_ = sp; design = Some 0; specification = None };
          { Tree_items.object_ = r; design = None; specification = Some 1 };
        ] );
      ( "spec child wrong design of spec",
        [
          { Tree_items.object_ = d; design = None; specification = None };
          {
            Tree_items.object_ = decl_obj Kw.Design "other" ~label:"r1" "Other.";
            design = None;
            specification = None;
          };
          { Tree_items.object_ = sp; design = Some 0; specification = None };
          { Tree_items.object_ = r; design = Some 1; specification = Some 2 };
        ] );
      ( "top-level spec child carrying a design",
        [
          { Tree_items.object_ = d; design = None; specification = None };
          { Tree_items.object_ = top_sp; design = None; specification = None };
          { Tree_items.object_ = r; design = Some 0; specification = Some 1 };
        ] );
    ]
  in
  List.iter
    (fun (label, items) ->
      Alcotest.(check bool)
        ("Tree_items.make rejects: " ^ label)
        true
        (Option.is_none (Tree_items.make items)))
    bad_cases

let test_approval_state () =
  List.iter
    (fun (st, s) ->
      Alcotest.(check string) ("to_string " ^ s) s (Approval_state.to_string st);
      Alcotest.(check bool)
        ("of_string " ^ s) true
        (Approval_state.of_string s = Some st))
    [
      (Approval_state.Approved, "approved");
      (Approval_state.Declined, "declined");
      (Approval_state.Neither, "neither");
    ];
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("reject state " ^ bad) true
        (Option.is_none (Approval_state.of_string bad)))
    [ ""; "Approved"; "draft"; "approve"; "rejected" ];
  let empty_tree = unwrap_some "empty" (Tree_items.make []) in
  let empty_st =
    Statements.evaluate ~persons:Persons.unbound ~objects:[] ~base:None
  in
  Alcotest.(check int)
    "empty tree gives empty array" 0
    (Array.length
       (Approval_state.compute ~approval_kinds:Kw.all ~statements:empty_st
          empty_tree));
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Billing." in
  let sp = decl_obj Kw.Spec "billing#invoice" ~label:"r1" "Invoice." in
  let r = decl_obj Kw.Req "billing#limit-amount" ~label:"r1" "Limit." in
  let direct_r = decl_obj Kw.Req "billing#direct" ~label:"r1" "Direct." in
  let empty_d = decl_obj Kw.Design "solo" ~label:"r1" "Solo." in
  let items =
    unwrap_some "ontology.md hierarchy"
      (Tree_items.make
         [
           { Tree_items.object_ = d; design = None; specification = None };
           { Tree_items.object_ = sp; design = Some 0; specification = None };
           { Tree_items.object_ = r; design = Some 0; specification = Some 1 };
           {
             Tree_items.object_ = direct_r;
             design = Some 0;
             specification = None;
           };
           { Tree_items.object_ = empty_d; design = None; specification = None };
         ])
  in
  let appr_sp = approval_obj "Ada" (Object.content_id sp) in
  let appr_direct = approval_obj "Ada" (Object.content_id direct_r) in
  let st_draft =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ appr_sp; appr_direct ] ~base:None
  in
  let res_draft =
    Approval_state.compute ~approval_kinds:[ Kw.Spec; Kw.Req ]
      ~statements:st_draft items
  in
  Alcotest.(check bool)
    "ontology.md draft example" true
    (res_draft.(0) = { Approval_state.own = Approved; state = Neither }
    && res_draft.(1) = { Approval_state.own = Approved; state = Neither }
    && res_draft.(2) = { Approval_state.own = Neither; state = Neither }
    && res_draft.(3) = { Approval_state.own = Approved; state = Approved }
    && res_draft.(4) = { Approval_state.own = Approved; state = Approved });
  let appr_r = approval_obj "Ada" (Object.content_id r) in
  let st_direct_unappr =
    Statements.evaluate ~persons:Persons.unbound ~objects:[ appr_sp; appr_r ]
      ~base:None
  in
  let res_direct_unappr =
    Approval_state.compute ~approval_kinds:[ Kw.Spec; Kw.Req ]
      ~statements:st_direct_unappr items
  in
  Alcotest.(check bool)
    "unapproved direct child makes design Neither while spec is Approved" true
    (res_direct_unappr.(0) = { Approval_state.own = Approved; state = Neither }
    && res_direct_unappr.(1)
       = { Approval_state.own = Approved; state = Approved });
  let st_all_ok =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ appr_sp; appr_r; appr_direct ]
      ~base:None
  in
  let res_all_ok =
    Approval_state.compute ~approval_kinds:[ Kw.Spec; Kw.Req ]
      ~statements:st_all_ok items
  in
  Alcotest.(check bool)
    "ontology.md all approved" true
    (Array.for_all
       (fun s -> s = { Approval_state.own = Approved; state = Approved })
       res_all_ok);
  let decl_r = decline_obj ~reason:"no" "Bo" (Object.content_id r) in
  let st_child_declined =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ appr_sp; decl_r; appr_direct ]
      ~base:None
  in
  let res_child_declined =
    Approval_state.compute ~approval_kinds:[ Kw.Spec; Kw.Req ]
      ~statements:st_child_declined items
  in
  Alcotest.(check bool)
    "approval.md example: approved spec holding declined req is Neither" true
    (res_child_declined.(1) = { Approval_state.own = Approved; state = Neither }
    && res_child_declined.(2)
       = { Approval_state.own = Declined; state = Declined });
  let decl_d = decline_obj ~reason:"no" "Bo" (Object.content_id d) in
  let decl_sp = decline_obj ~reason:"no" "Bo" (Object.content_id sp) in
  let st_containers_declined =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ decl_d; decl_sp; appr_r; appr_direct ]
      ~base:None
  in
  let res_containers_declined =
    Approval_state.compute
      ~approval_kinds:[ Kw.Design; Kw.Spec; Kw.Req ]
      ~statements:st_containers_declined items
  in
  Alcotest.(check bool)
    "declined containers stay Declined even with approved children" true
    (res_containers_declined.(0)
     = { Approval_state.own = Declined; state = Declined }
    && res_containers_declined.(1)
       = { Approval_state.own = Declined; state = Declined }
    && res_containers_declined.(2)
       = { Approval_state.own = Approved; state = Approved }
    && res_containers_declined.(4)
       = { Approval_state.own = Neither; state = Neither });
  let res_empty_kinds =
    Approval_state.compute ~approval_kinds:[] ~statements:st_containers_declined
      items
  in
  Alcotest.(check bool)
    "empty approval_kinds approves everything directly despite declines" true
    (Array.for_all
       (fun s -> s = { Approval_state.own = Approved; state = Approved })
       res_empty_kinds);
  let st_conflict =
    Statements.evaluate ~persons:Persons.unbound
      ~objects:[ appr_r; decl_r; appr_direct ]
      ~base:None
  in
  let res_conflict =
    Approval_state.compute ~approval_kinds:[ Kw.Req ] ~statements:st_conflict
      items
  in
  Alcotest.(check bool)
    "conflict yields own Neither and makes containers Neither" true
    (res_conflict.(0) = { Approval_state.own = Approved; state = Neither }
    && res_conflict.(1) = { Approval_state.own = Approved; state = Neither }
    && res_conflict.(2) = { Approval_state.own = Neither; state = Neither })

let test_approval_state_record () =
  let req = decl_obj Kw.Req "billing#cap" ~label:"r1" "Limit." in
  let rec_ =
    {
      Approval_state.Record.tree = "head";
      content_id = Object.content_id req;
      kind = Kw.Req;
      name = text "billing#cap";
      own_state = Approval_state.Approved;
      state = Approval_state.Approved;
    }
  in
  let j = Approval_state.Record.to_json rec_ in
  Alcotest.(check string)
    "Record canonical bytes"
    (Printf.sprintf
       "{\"content-id\":\"%s\",\"kind\":\"req\",\"name\":\"billing#cap\",\"own-state\":\"approved\",\"state\":\"approved\",\"tree\":\"head\"}"
       (Content_id.to_string (Object.content_id req)))
    (Json.canonical_byte_sequence j);
  List.iter
    (fun (label, r) ->
      assert_invalid_arg ("Approval_state.Record.to_json rejects " ^ label)
        (fun () -> ignore (Approval_state.Record.to_json r)))
    [
      ("a tree that is not a segment", { rec_ with tree = "a/b" });
      ("an empty tree", { rec_ with tree = "" });
      ("a tree that is not UTF-8", { rec_ with tree = "\xff" });
      ( "a content ID of another kind",
        { rec_ with content_id = cid ("spec:" ^ hex_one) } );
      ("a name that does not fit the kind", { rec_ with name = text "#cap" });
      ( "a full name on a design",
        {
          rec_ with
          kind = Kw.Design;
          content_id = cid ("design:" ^ hex_one);
          name = text "billing#cap";
        } );
    ];
  Alcotest.(check bool)
    "Record of a design with a slug encodes" true
    (Option.is_some
       (Approval_state.Record.of_json
          (Approval_state.Record.to_json
             {
               rec_ with
               kind = Kw.Design;
               content_id = cid ("design:" ^ hex_one);
               name = text "billing";
               own_state = Approval_state.Declined;
               state = Approval_state.Neither;
             })));
  Alcotest.(check bool)
    "Record round-trip" true
    (match Approval_state.Record.of_json j with
    | Some r' ->
        String.equal r'.tree rec_.tree
        && Content_id.equal r'.content_id rec_.content_id
        && r'.kind = rec_.kind
        && Text.equal r'.name rec_.name
        && r'.own_state = rec_.own_state
        && r'.state = rec_.state
    | None -> false);
  let base_pairs =
    [
      ("tree", jstr "head");
      ("content-id", jstr (Content_id.to_string (Object.content_id req)));
      ("kind", jstr "req");
      ("name", jstr "billing#cap");
      ("own-state", jstr "approved");
      ("state", jstr "approved");
    ]
  in
  let replace k v =
    List.map
      (fun (k', v') -> if String.equal k k' then (k', v) else (k', v'))
      base_pairs
  in
  let drop k =
    List.filter (fun (k', _) -> not (String.equal k k')) base_pairs
  in
  let bad =
    [
      ("non-object", jarr []);
      ("missing tree", jobj (drop "tree"));
      ("missing content-id", jobj (drop "content-id"));
      ("missing kind", jobj (drop "kind"));
      ("missing name", jobj (drop "name"));
      ("missing own-state", jobj (drop "own-state"));
      ("missing state", jobj (drop "state"));
      ("extra member", jobj (("extra", jint 1) :: base_pairs));
      ("bad tree segment", jobj (replace "tree" (jstr "a/b")));
      ("empty tree", jobj (replace "tree" (jstr "")));
      ( "mismatched content-id kind",
        jobj (replace "content-id" (jstr ("spec:" ^ hex_one))) );
      ("non-declared kind", jobj (replace "kind" (jstr "approval")));
      ( "design with full-name",
        jobj
          [
            ("tree", jstr "head");
            ("content-id", jstr ("design:" ^ hex_one));
            ("kind", jstr "design");
            ("name", jstr "billing#cap");
            ("own-state", jstr "approved");
            ("state", jstr "approved");
          ] );
      ( "decision with full-name",
        jobj
          [
            ("tree", jstr "head");
            ("content-id", jstr ("decision:" ^ hex_one));
            ("kind", jstr "decision");
            ("name", jstr "billing#cap");
            ("own-state", jstr "approved");
            ("state", jstr "approved");
          ] );
      ("req with #part name", jobj (replace "name" (jstr "#cap")));
      ("bad own-state", jobj (replace "own-state" (jstr "draft")));
      ("bad state", jobj (replace "state" (jstr "Approved")));
    ]
  in
  List.iter
    (fun (label, jv) ->
      Alcotest.(check bool)
        ("Approval_state.Record rejects: " ^ label)
        true
        (Option.is_none (Approval_state.Record.of_json jv)))
    bad

let test_retirement_rules () =
  let d_dep = decl_obj Kw.Design "dep" ~label:"r1" ~deprecated:true "Dep." in
  let sp_in_dep = decl_obj Kw.Spec "dep#s" ~label:"r1" "Spec." in
  let r_in_dep = decl_obj Kw.Req "dep#r" ~label:"r1" "Req." in
  let r_target = decl_obj Kw.Req "live#target" ~label:"r1" "Target." in
  let r_mid = decl_obj Kw.Req "live#mid" ~label:"r1" "Mid." in
  let r_top = decl_obj Kw.Req "live#top" ~label:"r1" "Top." in
  let r_unappr = decl_obj Kw.Req "live#unappr" ~label:"r1" "Unappr." in
  let r_untouched = decl_obj Kw.Req "live#untouched" ~label:"r1" "Untouched." in
  let d_live = decl_obj Kw.Design "live-d" ~label:"r1" "Live design." in
  let sp_dep =
    decl_obj Kw.Spec "live-d#sdep" ~label:"r1" ~deprecated:true "Dep spec."
  in
  let r_in_sp_dep = decl_obj Kw.Req "live-d#rdep" ~label:"r1" "In dep spec." in
  let r_sibling = decl_obj Kw.Req "live-d#rsib" ~label:"r1" "Sibling." in
  let items =
    unwrap_some "retirement items"
      (Tree_items.make
         [
           { Tree_items.object_ = d_dep; design = None; specification = None };
           {
             Tree_items.object_ = sp_in_dep;
             design = Some 0;
             specification = None;
           };
           {
             Tree_items.object_ = r_in_dep;
             design = Some 0;
             specification = Some 1;
           };
           {
             Tree_items.object_ = r_target;
             design = None;
             specification = None;
           };
           { Tree_items.object_ = r_mid; design = None; specification = None };
           { Tree_items.object_ = r_top; design = None; specification = None };
           {
             Tree_items.object_ = r_unappr;
             design = None;
             specification = None;
           };
           {
             Tree_items.object_ = r_untouched;
             design = None;
             specification = None;
           };
           { Tree_items.object_ = d_live; design = None; specification = None };
           {
             Tree_items.object_ = sp_dep;
             design = Some 8;
             specification = None;
           };
           {
             Tree_items.object_ = r_in_sp_dep;
             design = Some 8;
             specification = Some 9;
           };
           {
             Tree_items.object_ = r_sibling;
             design = Some 8;
             specification = None;
           };
         ])
  in
  let approved i = i <> 6 in
  let supersedes =
    [ (2, 7); (6, 7); (1, 7); (7, 1); (10, 7); (5, 4); (4, 3); (5, 4) ]
  in
  let ret = Retirement.compute items ~approved ~supersedes in
  Alcotest.(check (list (pair int int)))
    "effective edges sorted without duplicates; excludes deprecated holder, \
     unapproved, non-fitting"
    [ (4, 3); (5, 4) ]
    (Retirement.effective ret);
  Alcotest.(check bool)
    "deprecated design status" true
    (Retirement.status ret 0
    = {
        deprecated_self = true;
        deprecated_effective = true;
        on_cycle = false;
        in_force = false;
      });
  Alcotest.(check bool)
    "spec inside deprecated design inherits deprecated_effective" true
    (Retirement.status ret 1
    = {
        deprecated_self = false;
        deprecated_effective = true;
        on_cycle = false;
        in_force = false;
      });
  Alcotest.(check bool)
    "req inside deprecated design inherits deprecated_effective" true
    (Retirement.status ret 2
    = {
        deprecated_self = false;
        deprecated_effective = true;
        on_cycle = false;
        in_force = false;
      });
  Alcotest.(check bool)
    "deprecated spec retires its child but leaves design and sibling in force"
    true
    ((Retirement.status ret 8).in_force
    && (not (Retirement.status ret 8).deprecated_effective)
    && (Retirement.status ret 9).deprecated_self
    && (not (Retirement.status ret 9).in_force)
    && (not (Retirement.status ret 10).deprecated_self)
    && (Retirement.status ret 10).deprecated_effective
    && (not (Retirement.status ret 10).in_force)
    && (Retirement.status ret 11).in_force);
  Alcotest.(check bool)
    "C -> B -> A retires both B and A" true
    ((not (Retirement.status ret 4).in_force)
    && (not (Retirement.status ret 3).in_force)
    && (Retirement.status ret 5).in_force);
  Alcotest.(check bool)
    "non-fitting cycle (1 <-> 7) sets on_cycle false and leaves r_untouched \
     in_force"
    true
    ((Retirement.status ret 7).in_force
    && not (Retirement.status ret 7).on_cycle);
  assert_invalid_arg "status -1" (fun () -> ignore (Retirement.status ret (-1)));
  assert_invalid_arg "status len" (fun () -> ignore (Retirement.status ret 12));
  assert_invalid_arg "supersedes source -1" (fun () ->
      ignore (Retirement.compute items ~approved ~supersedes:[ (-1, 0) ]));
  assert_invalid_arg "supersedes source len" (fun () ->
      ignore (Retirement.compute items ~approved ~supersedes:[ (12, 0) ]));
  assert_invalid_arg "supersedes cited -1" (fun () ->
      ignore (Retirement.compute items ~approved ~supersedes:[ (0, -1) ]));
  assert_invalid_arg "supersedes cited len" (fun () ->
      ignore (Retirement.compute items ~approved ~supersedes:[ (0, 12) ]))

let test_retirement_cycles_and_containers () =
  let mk_req n = decl_obj Kw.Req ("x#" ^ n) ~label:"r1" n in
  let d1 = decl_obj Kw.Design "d1" ~label:"r1" "D1." in
  let d2 = decl_obj Kw.Design "d2" ~label:"r1" "D2." in
  let sp1 = decl_obj Kw.Spec "d1#s1" ~label:"r1" "S1." in
  let r_in_d1 = decl_obj Kw.Req "d1#r1" ~label:"r1" "R1." in
  let r_a = mk_req "a" in
  let r_b = mk_req "b" in
  let r_c = mk_req "c" in
  let r_self = mk_req "self" in
  let r_in = mk_req "in" in
  let r_out = mk_req "out" in
  let r_unappr_cyc = mk_req "uc" in
  let r_appr_cyc = mk_req "ac" in
  let items =
    unwrap_some "cycles and containers"
      (Tree_items.make
         [
           { Tree_items.object_ = d1; design = None; specification = None };
           { Tree_items.object_ = d2; design = None; specification = None };
           { Tree_items.object_ = sp1; design = Some 0; specification = None };
           {
             Tree_items.object_ = r_in_d1;
             design = Some 0;
             specification = Some 2;
           };
           { Tree_items.object_ = r_a; design = None; specification = None };
           { Tree_items.object_ = r_b; design = None; specification = None };
           { Tree_items.object_ = r_c; design = None; specification = None };
           { Tree_items.object_ = r_self; design = None; specification = None };
           { Tree_items.object_ = r_in; design = None; specification = None };
           { Tree_items.object_ = r_out; design = None; specification = None };
           {
             Tree_items.object_ = r_unappr_cyc;
             design = None;
             specification = None;
           };
           {
             Tree_items.object_ = r_appr_cyc;
             design = None;
             specification = None;
           };
         ])
  in
  let approved i = i <> 10 in
  let supersedes =
    [
      (1, 0);
      (3, 3);
      (4, 5);
      (5, 6);
      (6, 4);
      (8, 4);
      (5, 9);
      (7, 7);
      (11, 10);
      (10, 11);
    ]
  in
  let ret = Retirement.compute items ~approved ~supersedes in
  Alcotest.(check bool)
    "retired design retires its spec and even a self-cycled child req" true
    ((not (Retirement.status ret 0).in_force)
    && (not (Retirement.status ret 2).in_force)
    && (not (Retirement.status ret 3).in_force)
    && (Retirement.status ret 3).on_cycle
    && not (Retirement.status ret 3).deprecated_effective);
  Alcotest.(check bool)
    "3-cycle A->B->C->A stays in force even with incoming effective D->A" true
    ((Retirement.status ret 4).on_cycle && (Retirement.status ret 4).in_force
   && (Retirement.status ret 5).on_cycle && (Retirement.status ret 5).in_force
   && (Retirement.status ret 6).on_cycle && (Retirement.status ret 6).in_force);
  Alcotest.(check bool)
    "outgoing effective edge B->E from cycle still retires E" true
    ((not (Retirement.status ret 9).on_cycle)
    && not (Retirement.status ret 9).in_force);
  Alcotest.(check bool)
    "self-edge puts item on cycle and keeps it in force" true
    ((Retirement.status ret 7).on_cycle && (Retirement.status ret 7).in_force
    && List.mem (7, 7) (Retirement.effective ret));
  Alcotest.(check bool)
    "cycle via non-effective (unapproved) edge keeps both items on cycle and \
     in force"
    true
    ((Retirement.status ret 10).on_cycle && (Retirement.status ret 10).in_force
   && (Retirement.status ret 11).on_cycle && (Retirement.status ret 11).in_force
    && List.mem (11, 10) (Retirement.effective ret)
    && not (List.mem (10, 11) (Retirement.effective ret)))

let test_retirement_deep_chain_stack_safety () =
  let n = 200_000 in
  let base_req = decl_obj Kw.Req "chain#r" ~label:"r1" "Chain." in
  let items_list =
    List.init n (fun _ ->
        { Tree_items.object_ = base_req; design = None; specification = None })
  in
  let items = unwrap_some "deep chain" (Tree_items.make items_list) in
  let supersedes = List.init (n - 1) (fun i -> (i, i + 1)) in
  let ret = Retirement.compute items ~approved:(fun _ -> true) ~supersedes in
  Alcotest.(check bool) "head in force" true (Retirement.status ret 0).in_force;
  Alcotest.(check bool)
    "tail retired" false (Retirement.status ret (n - 1)).in_force;
  Alcotest.(check int)
    "all n-1 edges effective" (n - 1)
    (List.length (Retirement.effective ret));
  Alcotest.(check bool)
    "no item of the chain is on a cycle" false
    (List.exists
       (fun i -> (Retirement.status ret i).on_cycle)
       (List.init n Fun.id));
  let cycle = (n - 1, 0) :: supersedes in
  let ret =
    Retirement.compute items ~approved:(fun _ -> true) ~supersedes:cycle
  in
  Alcotest.(check bool)
    "every item of the long cycle is on the cycle and in force" true
    (List.for_all
       (fun i ->
         let st = Retirement.status ret i in
         st.on_cycle && st.in_force)
       (List.init n Fun.id))

let test_retirement_cycle_search_edges () =
  let r name = decl_obj Kw.Req ("x#" ^ name) ~label:"r1" name in
  let items k =
    unwrap_some "cycle search items"
      (Tree_items.make
         (List.init k (fun i ->
              {
                Tree_items.object_ = r (string_of_int i);
                design = None;
                specification = None;
              })))
  in
  let on_cycle k supersedes =
    let ret =
      Retirement.compute (items k) ~approved:(fun _ -> true) ~supersedes
    in
    List.init k (fun i -> (Retirement.status ret i).on_cycle)
  in
  let check label k supersedes expected =
    Alcotest.(check (list bool)) label expected (on_cycle k supersedes)
  in
  check "no edges" 3 [] [ false; false; false ];
  check "edge from the first position" 2 [ (0, 1) ] [ false; false ];
  check "edge from the last position" 2 [ (1, 0) ] [ false; false ];
  check "chain toward the first position" 3
    [ (2, 1); (1, 0) ]
    [ false; false; false ];
  check "chain away from the first position" 3
    [ (0, 1); (1, 2) ]
    [ false; false; false ];
  check "two-cycle at the ends" 3 [ (0, 2); (2, 0) ] [ true; false; true ];
  check "self-edge at the first position" 2 [ (0, 0) ] [ true; false ];
  check "self-edge at the last position" 2 [ (1, 1) ] [ false; true ];
  check "self-edge beside a chain" 3
    [ (0, 1); (1, 1); (1, 2) ]
    [ false; true; false ];
  check "diamond without a cycle" 4
    [ (0, 1); (0, 2); (1, 3); (2, 3) ]
    [ false; false; false; false ];
  check "cycle reached from outside and leading outside" 5
    [ (0, 1); (1, 2); (2, 3); (3, 1); (3, 4) ]
    [ false; true; true; true; false ];
  check "two cycles joined by one edge" 4
    [ (0, 1); (1, 0); (1, 2); (2, 3); (3, 2) ]
    [ true; true; true; true ];
  check "edge into a cycle from a later position" 4
    [ (0, 1); (1, 0); (3, 0) ]
    [ true; true; false; false ]

let test_retirement_record () =
  let r1 = decl_obj Kw.Req "billing#r1" ~label:"r1" "R1." in
  let r2 = decl_obj Kw.Req "billing#r2" ~label:"r1" "R2." in
  let item_rec =
    Retirement.Record.Item
      {
        tree = "head";
        content_id = Object.content_id r1;
        kind = Kw.Req;
        name = text "billing#r1";
        state = Approval_state.Approved;
        deprecated = false;
        in_force = true;
      }
  in
  let eff_rec =
    Retirement.Record.Effective_supersedes
      {
        tree = "head";
        source_id = Object.content_id r2;
        cited_id = Object.content_id r1;
      }
  in
  Alcotest.(check string)
    "Item record canonical bytes"
    (Printf.sprintf
       "{\"content-id\":\"%s\",\"deprecated\":false,\"in-force\":true,\"kind\":\"req\",\"name\":\"billing#r1\",\"record\":\"item\",\"state\":\"approved\",\"tree\":\"head\"}"
       (Content_id.to_string (Object.content_id r1)))
    (Json.canonical_byte_sequence (Retirement.Record.to_json item_rec));
  Alcotest.(check string)
    "Effective_supersedes record canonical bytes"
    (Printf.sprintf
       "{\"cited-id\":\"%s\",\"record\":\"effective-supersedes\",\"source-id\":\"%s\",\"tree\":\"head\"}"
       (Content_id.to_string (Object.content_id r1))
       (Content_id.to_string (Object.content_id r2)))
    (Json.canonical_byte_sequence (Retirement.Record.to_json eff_rec));
  let item ~tree ~content_id ~kind ~name =
    Retirement.Record.Item
      {
        tree;
        content_id;
        kind;
        name = text name;
        state = Approval_state.Neither;
        deprecated = true;
        in_force = false;
      }
  in
  let edge ~tree ~source_id ~cited_id =
    Retirement.Record.Effective_supersedes { tree; source_id; cited_id }
  in
  let r1_id = Object.content_id r1 in
  let r2_id = Object.content_id r2 in
  List.iter
    (fun (label, r) ->
      assert_invalid_arg ("Retirement.Record.to_json rejects " ^ label)
        (fun () -> ignore (Retirement.Record.to_json r)))
    [
      ( "an item tree that is not a segment",
        item ~tree:"a/b" ~content_id:r1_id ~kind:Kw.Req ~name:"billing#r1" );
      ( "an item tree that is not UTF-8",
        item ~tree:"\xff" ~content_id:r1_id ~kind:Kw.Req ~name:"billing#r1" );
      ( "an item content ID of another kind",
        item ~tree:"head" ~content_id:r1_id ~kind:Kw.Spec ~name:"billing#r1" );
      ( "an item name that does not fit the kind",
        item ~tree:"head"
          ~content_id:(cid ("design:" ^ hex_one))
          ~kind:Kw.Design ~name:"billing#r1" );
      ( "an edge tree that is not a segment",
        edge ~tree:"" ~source_id:r2_id ~cited_id:r1_id );
      ( "an edge between two kinds",
        edge ~tree:"head" ~source_id:r2_id ~cited_id:(cid ("spec:" ^ hex_one))
      );
      ( "an edge from a non-declared kind",
        edge ~tree:"head"
          ~source_id:(cid ("approval:" ^ hex_one))
          ~cited_id:(cid ("approval:" ^ hex_two)) );
      ( "an edge to an unknown bare kind",
        edge ~tree:"head" ~source_id:r2_id ~cited_id:(cid ("task:" ^ hex_one))
      );
    ];
  Alcotest.(check bool)
    "Item record of a design with a slug encodes" true
    (Option.is_some
       (Retirement.Record.of_json
          (Retirement.Record.to_json
             (item ~tree:"base"
                ~content_id:(cid ("design:" ^ hex_one))
                ~kind:Kw.Design ~name:"billing"))));
  Alcotest.(check bool)
    "Item record round-trip" true
    (match Retirement.Record.of_json (Retirement.Record.to_json item_rec) with
    | Some
        (Retirement.Record.Item
           { tree; content_id; kind; name; state; deprecated; in_force }) ->
        String.equal tree "head"
        && Content_id.equal content_id (Object.content_id r1)
        && kind = Kw.Req
        && Text.equal name (text "billing#r1")
        && state = Approval_state.Approved
        && (not deprecated) && in_force
    | _ -> false);
  Alcotest.(check bool)
    "Effective_supersedes record round-trip" true
    (match Retirement.Record.of_json (Retirement.Record.to_json eff_rec) with
    | Some
        (Retirement.Record.Effective_supersedes { tree; source_id; cited_id })
      ->
        String.equal tree "head"
        && Content_id.equal source_id (Object.content_id r2)
        && Content_id.equal cited_id (Object.content_id r1)
    | _ -> false);
  let bad =
    [
      ("non-object", jstr "x");
      ( "unknown record tag",
        jobj [ ("record", jstr "other"); ("tree", jstr "head") ] );
      ("missing record tag", jobj [ ("tree", jstr "head") ]);
      ( "item missing in-force",
        jobj
          [
            ("record", jstr "item");
            ("tree", jstr "head");
            ("content-id", jstr (Content_id.to_string (Object.content_id r1)));
            ("kind", jstr "req");
            ("name", jstr "billing#r1");
            ("state", jstr "approved");
            ("deprecated", jbool false);
          ] );
      ( "item extra member",
        jobj
          [
            ("record", jstr "item");
            ("tree", jstr "head");
            ("content-id", jstr (Content_id.to_string (Object.content_id r1)));
            ("kind", jstr "req");
            ("name", jstr "billing#r1");
            ("state", jstr "approved");
            ("deprecated", jbool false);
            ("in-force", jbool true);
            ("extra", jint 1);
          ] );
      ( "item bad tree segment",
        jobj
          [
            ("record", jstr "item");
            ("tree", jstr "a/b");
            ("content-id", jstr (Content_id.to_string (Object.content_id r1)));
            ("kind", jstr "req");
            ("name", jstr "billing#r1");
            ("state", jstr "approved");
            ("deprecated", jbool false);
            ("in-force", jbool true);
          ] );
      ( "item content-id mismatches kind",
        jobj
          [
            ("record", jstr "item");
            ("tree", jstr "head");
            ("content-id", jstr ("spec:" ^ hex_one));
            ("kind", jstr "req");
            ("name", jstr "billing#r1");
            ("state", jstr "approved");
            ("deprecated", jbool false);
            ("in-force", jbool true);
          ] );
      ( "item design with full-name",
        jobj
          [
            ("record", jstr "item");
            ("tree", jstr "head");
            ("content-id", jstr ("design:" ^ hex_one));
            ("kind", jstr "design");
            ("name", jstr "billing#r1");
            ("state", jstr "approved");
            ("deprecated", jbool false);
            ("in-force", jbool true);
          ] );
      ( "item state that is no approval state",
        jobj
          [
            ("record", jstr "item");
            ("tree", jstr "head");
            ("content-id", jstr (Content_id.to_string (Object.content_id r1)));
            ("kind", jstr "req");
            ("name", jstr "billing#r1");
            ("state", jstr "pending");
            ("deprecated", jbool false);
            ("in-force", jbool true);
          ] );
      ( "item non-bool deprecated",
        jobj
          [
            ("record", jstr "item");
            ("tree", jstr "head");
            ("content-id", jstr (Content_id.to_string (Object.content_id r1)));
            ("kind", jstr "req");
            ("name", jstr "billing#r1");
            ("state", jstr "approved");
            ("deprecated", jstr "false");
            ("in-force", jbool true);
          ] );
      ( "effective-supersedes bad tree",
        jobj
          [
            ("record", jstr "effective-supersedes");
            ("tree", jstr "a/b");
            ("source-id", jstr ("req:" ^ hex_one));
            ("cited-id", jstr ("req:" ^ hex_two));
          ] );
      ( "effective-supersedes mismatched declared-item kinds",
        jobj
          [
            ("record", jstr "effective-supersedes");
            ("tree", jstr "head");
            ("source-id", jstr ("req:" ^ hex_one));
            ("cited-id", jstr ("spec:" ^ hex_two));
          ] );
      ( "effective-supersedes non-declared kinds",
        jobj
          [
            ("record", jstr "effective-supersedes");
            ("tree", jstr "head");
            ("source-id", jstr ("approval:" ^ hex_one));
            ("cited-id", jstr ("approval:" ^ hex_two));
          ] );
      ( "effective-supersedes unknown bare kind",
        jobj
          [
            ("record", jstr "effective-supersedes");
            ("tree", jstr "head");
            ("source-id", jstr ("task:" ^ hex_one));
            ("cited-id", jstr ("task:" ^ hex_two));
          ] );
      ( "effective-supersedes extra member",
        jobj
          [
            ("record", jstr "effective-supersedes");
            ("tree", jstr "head");
            ("source-id", jstr ("req:" ^ hex_one));
            ("cited-id", jstr ("req:" ^ hex_two));
            ("extra", jbool true);
          ] );
    ]
  in
  List.iter
    (fun (label, jv) ->
      Alcotest.(check bool)
        ("Retirement.Record rejects: " ^ label)
        true
        (Option.is_none (Retirement.Record.of_json jv)))
    bad

(* @verifies ontology#compute-states-from-artifacts@r1
   The test builds two isomorphic judgment and void graphs that differ only in
   ts, subject, reason, unlisted extra record members, input order, and person
   names with the same membership in persons, and checks that Approval_state
   and Retirement return identical results. *)
let test_compute_states_from_artifacts_invariance () =
  let d = decl_obj Kw.Design "billing" ~label:"r1" "Billing." in
  let sp = decl_obj Kw.Spec "billing#inv" ~label:"r1" "Invoice." in
  let r1 = decl_obj Kw.Req "billing#r1" ~label:"r1" "Req 1." in
  let r2 = decl_obj Kw.Req "billing#r2" ~label:"r1" "Req 2." in
  let r3 = decl_obj Kw.Req "billing#r3" ~label:"r1" "Req 3." in
  let items =
    unwrap_some "invariance items"
      (Tree_items.make
         [
           { Tree_items.object_ = d; design = None; specification = None };
           { Tree_items.object_ = sp; design = Some 0; specification = None };
           { Tree_items.object_ = r1; design = Some 0; specification = Some 1 };
           { Tree_items.object_ = r2; design = Some 0; specification = Some 1 };
           { Tree_items.object_ = r3; design = None; specification = None };
         ])
  in
  let id_sp = Object.content_id sp in
  let id_r1 = Object.content_id r1 in
  let id_r2 = Object.content_id r2 in
  let id_r3 = Object.content_id r3 in
  let build_graph ~extra ~ada ~bo ~outsider =
    let mk_appr ?(revises = []) by target =
      let edges =
        List.sort Json.compare_canonical
          (jedge "judges" (Content_id.to_string target)
          :: List.map
               (fun r -> jedge "revises" (Content_id.to_string r))
               revises)
      in
      let base =
        [
          ("by", jstr by);
          ("edges", jarr edges);
          ("kind", jstr "approval");
          ("v", jint 1);
        ]
      in
      let pairs =
        if extra then
          ("subject", jstr "billing#r1")
          :: ("ts", jstr "2026-12-04T00:00:00Z")
          :: ("note", jarr [ jstr "z"; jstr "a" ])
          :: base
        else base
      in
      obj_of_json (jobj pairs)
    in
    let mk_decl ?(revises = []) by target =
      let edges =
        List.sort Json.compare_canonical
          (jedge "judges" (Content_id.to_string target)
          :: List.map
               (fun r -> jedge "revises" (Content_id.to_string r))
               revises)
      in
      let base =
        [
          ("by", jstr by);
          ("edges", jarr edges);
          ("kind", jstr "decline");
          ("v", jint 1);
        ]
      in
      let pairs =
        if extra then
          ("reason", jstr "detailed reason")
          :: ("subject", jstr "billing")
          :: ("ts", jstr "2026-12-04T01:00:00Z")
          :: ("meta", jobj [ ("k", jint 42) ])
          :: base
        else base
      in
      obj_of_json (jobj pairs)
    in
    let mk_void ?(revises = []) by target =
      let edges =
        List.sort Json.compare_canonical
          (jedge "withdraws" (Content_id.to_string target)
          :: List.map
               (fun r -> jedge "revises" (Content_id.to_string r))
               revises)
      in
      let base =
        [
          ("by", jstr by);
          ("edges", jarr edges);
          ("kind", jstr "void");
          ("reason", jstr (if extra then "reason-B" else "reason-A"));
          ("v", jint 1);
        ]
      in
      let pairs =
        if extra then
          ("ts", jstr "2026-12-04T02:00:00Z")
          :: ("extra_flag", jbool true)
          :: base
        else base
      in
      obj_of_json (jobj pairs)
    in
    let j_sp = mk_appr ada id_sp in
    let j_r1_old = mk_decl bo id_r1 in
    let j_r1_new = mk_appr ~revises:[ Object.content_id j_r1_old ] ada id_r1 in
    let j_r1_outsider = mk_decl outsider id_r1 in
    let j_r2_a = mk_appr ada id_r2 in
    let j_r2_d = mk_decl bo id_r2 in
    let j_r3_a = mk_appr ada id_r3 in
    let j_r3_v = mk_void bo (Object.content_id j_r3_a) in
    let objs =
      [
        j_sp; j_r1_old; j_r1_new; j_r1_outsider; j_r2_a; j_r2_d; j_r3_a; j_r3_v;
      ]
    in
    if extra then List.rev objs else objs
  in
  let persons1 = Persons.listed [ text "Ada"; text "Bo" ] in
  let persons2 = Persons.listed [ text "Alice"; text "Bob" ] in
  let st1 =
    Statements.evaluate ~persons:persons1
      ~objects:(build_graph ~extra:false ~ada:"Ada" ~bo:"Bo" ~outsider:"Eve")
      ~base:None
  in
  let st2 =
    Statements.evaluate ~persons:persons2
      ~objects:
        (build_graph ~extra:true ~ada:"Alice" ~bo:"Bob" ~outsider:"Mallory")
      ~base:None
  in
  let appr1 =
    Approval_state.compute ~approval_kinds:[ Kw.Spec; Kw.Req ] ~statements:st1
      items
  in
  let appr2 =
    Approval_state.compute ~approval_kinds:[ Kw.Spec; Kw.Req ] ~statements:st2
      items
  in
  Alcotest.(check bool)
    "Approval_state identical across isomorphic graphs" true (appr1 = appr2);
  let supersedes = [ (2, 3); (4, 2) ] in
  let ret1 =
    Retirement.compute items
      ~approved:(fun i -> appr1.(i).state = Approval_state.Approved)
      ~supersedes
  in
  let ret2 =
    Retirement.compute items
      ~approved:(fun i -> appr2.(i).state = Approval_state.Approved)
      ~supersedes
  in
  Alcotest.(check (list (pair int int)))
    "Retirement effective identical"
    (Retirement.effective ret1)
    (Retirement.effective ret2);
  for i = 0 to Tree_items.length items - 1 do
    Alcotest.(check bool)
      ("Retirement status identical at " ^ string_of_int i)
      true
      (Retirement.status ret1 i = Retirement.status ret2 i)
  done

let lower_word_gen =
  let first = Gen.char_range 'a' 'z' in
  let rest =
    Gen.oneof_list
      (List.of_seq (String.to_seq "abcdefghijklmnopqrstuvwxyz0123456789"))
  in
  Gen.bind (Gen.int_range 1 3) (fun parts ->
      Gen.map (String.concat "-")
        (Gen.list_size (Gen.return parts)
           (Gen.map2
              (fun c s -> String.make 1 c ^ s)
              first
              (Gen.string_size ~gen:rest (Gen.int_range 0 4)))))

let hex32_gen =
  let hex_char =
    Gen.oneof_list (List.of_seq (String.to_seq "0123456789abcdef"))
  in
  Gen.string_size ~gen:hex_char (Gen.return 32)

let ext_kind_gen =
  Gen.map2
    (fun ns nm ->
      let ns = if String.equal ns "sinter" then "acme" else ns in
      okind (ns ^ "/" ^ nm))
    lower_word_gen lower_word_gen

let object_kind_gen =
  Gen.oneof
    [
      Gen.map Object_kind.core (Gen.oneof_list Object_kind.all_core);
      ext_kind_gen;
    ]

let content_id_gen =
  Gen.oneof
    [
      Gen.map2
        (fun k h -> cid (Object_kind.to_string k ^ ":" ^ h))
        object_kind_gen hex32_gen;
      Gen.map2 (fun bare h -> cid (bare ^ ":" ^ h)) lower_word_gen hex32_gen;
    ]

let slug_gen =
  Gen.map (String.concat "/") (Gen.list_size (Gen.int_range 1 2) lower_word_gen)

let full_name_gen = Gen.map2 (fun s p -> s ^ "#" ^ p) slug_gen lower_word_gen
let label_gen = lower_word_gen

let valid_object_gen =
  let kw_gen = Gen.oneof_list Kw.all in
  let text_gen = Gen.string_size ~gen:Gen.printable (Gen.int_range 0 24) in
  let computed_id_gen =
    Gen.oneof
      [
        Gen.map name_id (Gen.oneof [ slug_gen; full_name_gen ]);
        Gen.map2 pin_id (Gen.oneof [ slug_gen; full_name_gen ]) label_gen;
        Gen.map2
          (fun ns id -> ext_id (ns ^ "/" ^ id))
          lower_word_gen lower_word_gen;
      ]
  in
  let cit_kind_gen =
    Gen.oneof_list
      [
        Edge.Cites; Edge.Satisfies; Edge.Verifies; Edge.Refines; Edge.Supersedes;
      ]
  in
  let cit_edge_gen =
    Gen.map2
      (fun kind target -> { Edge.kind; target })
      cit_kind_gen computed_id_gen
  in
  let decl_cid_gen =
    Gen.map2 (fun kw h -> cid (Kw.to_string kw ^ ":" ^ h)) kw_gen hex32_gen
  in
  let judg_cid_gen =
    Gen.map2
      (fun k h -> cid (k ^ ":" ^ h))
      (Gen.oneof_list [ "approval"; "decline" ])
      hex32_gen
  in
  let withdrawable_cid_gen =
    Gen.oneof
      [
        judg_cid_gen;
        Gen.map2
          (fun k h -> cid (Object_kind.to_string k ^ ":" ^ h))
          ext_kind_gen hex32_gen;
      ]
  in
  Gen.oneof
    [
      Gen.map name_obj (Gen.oneof [ slug_gen; full_name_gen ]);
      Gen.map2 pin_obj (Gen.oneof [ slug_gen; full_name_gen ]) label_gen;
      Gen.map2
        (fun ns id -> ext_obj (ns ^ "/" ^ id))
        lower_word_gen lower_word_gen;
      Gen.bind kw_gen (fun kw ->
          let nm_gen =
            match kw with
            | Kw.Design | Kw.Decision -> slug_gen
            | _ -> Gen.oneof [ slug_gen; full_name_gen ]
          in
          let lbl_gen =
            match kw with
            | Kw.Term -> Gen.option label_gen
            | _ -> Gen.map Option.some label_gen
          in
          let items_gen =
            match kw with
            | Kw.Spec ->
                Gen.list_size (Gen.int_range 0 3)
                  (Gen.map name_id full_name_gen)
            | _ -> Gen.return []
          in
          Gen.map
            (fun (nm, (lbl, (body, (dep, (items, cits))))) ->
              unwrap_some "gen decl"
                (Object.declared_item ~kind:kw ~name:(text nm)
                   ~label:(Option.map text lbl) ~text:(text body)
                   ~deprecated:dep ~items ~citations:cits))
            (Gen.pair nm_gen
               (Gen.pair lbl_gen
                  (Gen.pair text_gen
                     (Gen.pair Gen.bool
                        (Gen.pair items_gen
                           (Gen.list_size (Gen.int_range 0 3) cit_edge_gen)))))));
      Gen.map
        (fun (pn, (idx, (body, cites))) ->
          unwrap_some "gen example"
            (Object.example ~parent_name:(text pn) ~index:idx ~text:(text body)
               ~cites))
        (Gen.pair full_name_gen
           (Gen.pair (Gen.int_range 1 10)
              (Gen.pair text_gen
                 (Gen.list_size (Gen.int_range 0 3) computed_id_gen))));
      Gen.map
        (fun (by, (j, (revs, (subj, ts)))) ->
          unwrap_some "gen approval"
            (Object.approval ~by:(text by) ~judges:j ~revises:revs
               ?subject:(Option.map text subj) ?ts:(Option.map text ts) ()))
        (Gen.pair text_gen
           (Gen.pair decl_cid_gen
              (Gen.pair
                 (Gen.list_size (Gen.int_range 0 3) judg_cid_gen)
                 (Gen.pair (Gen.option full_name_gen) (Gen.option text_gen)))));
      Gen.map
        (fun (by, (j, (revs, reason))) ->
          unwrap_some "gen decline"
            (Object.decline ~by:(text by) ~judges:j ~revises:revs
               ?reason:(Option.map text reason) ()))
        (Gen.pair text_gen
           (Gen.pair decl_cid_gen
              (Gen.pair
                 (Gen.list_size (Gen.int_range 0 3) judg_cid_gen)
                 (Gen.option text_gen))));
      Gen.map
        (fun (by, (reason, (wd, revs))) ->
          unwrap_some "gen void"
            (Object.void ~by:(text by) ~reason:(text reason) ~withdraws:wd
               ~revises:revs ()))
        (Gen.pair text_gen
           (Gen.pair text_gen
              (Gen.pair withdrawable_cid_gen
                 (Gen.list_size (Gen.int_range 0 3) content_id_gen))));
      Gen.map2
        (fun k v ->
          obj_of_json
            (jobj [ ("kind", jstr (Object_kind.to_string k)); ("v", jint v) ]))
        ext_kind_gen (Gen.int_range 1 3);
    ]

let prop_content_id_roundtrip =
  property ~name:"Content_id round-trips through string and JSON"
    ~print:Content_id.to_string content_id_gen (fun id ->
      let s = Content_id.to_string id in
      let p = Content_id.object_path_string id in
      let h = Content_id.hex id in
      let expected_path =
        ".sinter/objects/" ^ String.sub h 0 2 ^ "/" ^ h ^ ".json"
      in
      Option.equal Content_id.equal (Content_id.of_string s) (Some id)
      && Option.equal Content_id.equal
           (Content_id.of_json (Content_id.to_json id))
           (Some id)
      && String.equal p expected_path
      && String.equal s (Content_id.kind_word id ^ ":" ^ h))

let prop_content_id_compare =
  property ~name:"Content_id.compare uses code point order of text"
    ~print:(fun (a, b) ->
      Content_id.to_string a ^ " vs " ^ Content_id.to_string b)
    (Gen.pair content_id_gen content_id_gen)
    (fun (a, b) ->
      sign (Content_id.compare a b)
      = sign (String.compare (Content_id.to_string a) (Content_id.to_string b))
      && Content_id.equal a b = (Content_id.compare a b = 0))

let prop_content_id_of_string_total =
  property ~name:"Content_id.of_string matches identifiers#content-id@r1"
    ~print:String.escaped
    (Gen.string_size ~gen:Gen.char (Gen.int_range 0 60))
    (fun s ->
      match Content_id.of_string s with
      | Some id ->
          Id_cid.is_content_id s && String.equal (Content_id.to_string id) s
      | None -> not (Id_cid.is_content_id s))

let prop_object_canonical_roundtrip =
  property ~name:"Object round-trips bytes, json, content_hash, and content_id"
    ~print:Object.bytes valid_object_gen (fun o ->
      let b = Object.bytes o in
      let j = Object.json o in
      let h = Object.content_hash o in
      let id = Object.content_id o in
      Option.equal Object.equal (Object.of_bytes b) (Some o)
      && Option.equal Object.equal (Object.of_json j) (Some o)
      && String.equal (Json.canonical_byte_sequence j) b
      && String.equal (h :> string) (Hash.compute b :> string)
      && Content_id.equal id (Content_id.of_hash (Object.kind o) h))

let prop_object_compare =
  property ~name:"Object.compare is code point order of the canonical bytes"
    ~print:(fun (a, b) -> Object.bytes a ^ " vs " ^ Object.bytes b)
    (Gen.oneof
       [
         Gen.pair valid_object_gen valid_object_gen;
         Gen.map (fun o -> (o, o)) valid_object_gen;
       ])
    (fun (a, b) ->
      sign (Object.compare a b)
      = sign (String.compare (Object.bytes a) (Object.bytes b))
      && Object.equal a b = String.equal (Object.bytes a) (Object.bytes b))

let prop_object_of_bytes_total =
  property ~name:"Object.of_bytes never raises on arbitrary bytes"
    ~print:String.escaped
    (Gen.string_size ~gen:Gen.char (Gen.int_range 0 120))
    (fun s ->
      match Object.of_bytes s with
      | None -> true
      | Some o -> String.equal (Object.bytes o) s)

let prop_edge_compare_matches_json =
  let ek_gen =
    Gen.oneof
      [
        Gen.oneof_list
          [
            Edge.Cites;
            Edge.Satisfies;
            Edge.Verifies;
            Edge.Refines;
            Edge.Supersedes;
            Edge.About;
            Edge.Items;
            Edge.Judges;
            Edge.Revises;
            Edge.Withdraws;
          ];
        Gen.map (fun w -> edge_other ("x-" ^ w)) lower_word_gen;
        Gen.map (fun k -> edge_other (Object_kind.to_string k)) ext_kind_gen;
      ]
  in
  let edge_gen =
    Gen.map2 (fun kind target -> { Edge.kind; target }) ek_gen content_id_gen
  in
  let expected_bytes (e : Edge.t) =
    Printf.sprintf "{\"kind\":\"%s\",\"to\":\"%s\"}"
      (Edge.kind_to_string e.kind)
      (Content_id.to_string e.target)
  in
  property
    ~name:"Edge.compare is code point order of the canonical edge objects"
    ~print:(fun (a, b) -> expected_bytes a ^ " vs " ^ expected_bytes b)
    (Gen.oneof
       [
         Gen.pair edge_gen edge_gen;
         Gen.map (fun e -> (e, e)) edge_gen;
         Gen.map2
           (fun (e : Edge.t) target -> (e, { e with target }))
           edge_gen content_id_gen;
       ])
    (fun (a, b) ->
      String.equal
        (Json.canonical_byte_sequence (Edge.to_json a))
        (expected_bytes a)
      && sign (Edge.compare a b)
         = sign (String.compare (expected_bytes a) (expected_bytes b))
      && Edge.equal a b = String.equal (expected_bytes a) (expected_bytes b))

let prop_statements_order_independent_and_sound =
  let topic =
    Object.content_id (decl_obj Kw.Req "billing#r" ~label:"r1" "R.")
  in
  let person_gen = Gen.oneof_list [ "Ada"; "Bo"; "Cy"; "Eve" ] in
  let gen_objs =
    Gen.bind (Gen.int_range 1 8) (fun n ->
        let rec build i acc =
          if i = n then Gen.return (List.rev acc)
          else
            let existing_judg =
              List.filter_map
                (fun o ->
                  match Object.view o with
                  | Object.Approval _ | Object.Decline _ ->
                      Some (Object.content_id o)
                  | _ -> None)
                acc
            in
            let subset xs =
              Gen.bind
                (Gen.list_size (Gen.return (List.length xs)) Gen.bool)
                (fun bs ->
                  Gen.return
                    (List.filter_map
                       (fun (x, keep) -> if keep then Some x else None)
                       (List.combine xs bs)))
            in
            Gen.bind (Gen.int_range 0 2) (fun tag ->
                Gen.bind person_gen (fun by ->
                    match tag with
                    | 0 ->
                        Gen.bind (subset existing_judg) (fun revs ->
                            build (i + 1)
                              (approval_obj ~revises:revs by topic :: acc))
                    | 1 ->
                        Gen.bind (subset existing_judg) (fun revs ->
                            build (i + 1)
                              (decline_obj ~revises:revs by topic :: acc))
                    | _ ->
                        if existing_judg = [] then
                          build (i + 1) (approval_obj by topic :: acc)
                        else
                          Gen.bind (Gen.oneof_list existing_judg) (fun wd ->
                              Gen.bind (subset existing_judg) (fun revs ->
                                  build (i + 1)
                                    (void_obj ~revises:revs by "r" wd :: acc)))))
        in
        Gen.bind (build 0 []) (fun objs ->
            Gen.map2
              (fun use_listed shuffled -> (objs, use_listed, shuffled))
              Gen.bool (Gen.shuffle_list objs)))
  in
  property ~count:300
    ~name:
      "Statements is order-independent and latest/conflict satisfy invariants"
    ~print:(fun (objs, _, _) -> Printf.sprintf "n=%d" (List.length objs))
    gen_objs
    (fun (objs, use_listed, shuffled) ->
      let persons =
        if use_listed then Persons.listed [ text "Ada"; text "Bo" ]
        else Persons.unbound
      in
      let st1 = Statements.evaluate ~persons ~objects:objs ~base:None in
      let st2 = Statements.evaluate ~persons ~objects:shuffled ~base:None in
      let same_predicates =
        List.for_all
          (fun o ->
            let id = Object.content_id o in
            Statements.void_accepted st1 o = Statements.void_accepted st2 o
            && Statements.void_counts st1 o = Statements.void_counts st2 o
            && Statements.withdrawn st1 id = Statements.withdrawn st2 id
            && Statements.judgment_accepted st1 o
               = Statements.judgment_accepted st2 o
            && Statements.judgment_counts st1 o
               = Statements.judgment_counts st2 o)
          objs
      in
      let l1 = Statements.latest st1 topic in
      let l2 = Statements.latest st2 topic in
      let same_latest = List.equal Object.equal l1 l2 in
      let sorted_unique =
        let rec check = function
          | a :: (b :: _ as rest) ->
              Content_id.compare (Object.content_id a) (Object.content_id b) < 0
              && check rest
          | _ -> true
        in
        check l1
      in
      let all_count = List.for_all (Statements.judgment_counts st1) l1 in
      let has_appr =
        List.exists
          (fun o ->
            match Object.view o with Object.Approval _ -> true | _ -> false)
          l1
      in
      let has_decl =
        List.exists
          (fun o ->
            match Object.view o with Object.Decline _ -> true | _ -> false)
          l1
      in
      let conflict_ok =
        Statements.conflict st1 topic = (has_appr && has_decl)
        && Statements.conflict st1 topic = Statements.conflict st2 topic
      in
      same_predicates && same_latest && sorted_unique && all_count
      && conflict_ok)

let prop_citation_fits_invariants =
  let source_gen =
    Gen.oneof
      [
        Gen.map (fun kw -> Citation.Declared kw) (Gen.oneof_list Kw.all);
        Gen.oneof_list [ Citation.Example; Citation.Test; Citation.Site ];
      ]
  in
  let cited_gen =
    Gen.oneof
      [
        Gen.map (fun kw -> Citation.Declared_item kw) (Gen.oneof_list Kw.all);
        Gen.return Citation.External;
      ]
  in
  property ~name:"Citation.fits satisfies implication and symmetry invariants"
    ~print:(fun _ -> "citation pair")
    (Gen.pair source_gen cited_gen)
    (fun (source, cited) ->
      let cites = Citation.fits Citation.Cites ~source ~cited in
      let sat = Citation.fits Citation.Satisfies ~source ~cited in
      let ver = Citation.fits Citation.Verifies ~source ~cited in
      let ref_ = Citation.fits Citation.Refines ~source ~cited in
      let sup = Citation.fits Citation.Supersedes ~source ~cited in
      let sym =
        match (source, cited) with
        | Citation.Declared s, Citation.Declared_item c ->
            Citation.fits Citation.Refines ~source:(Citation.Declared c)
              ~cited:(Citation.Declared_item s)
            = ref_
            && Citation.fits Citation.Supersedes ~source:(Citation.Declared c)
                 ~cited:(Citation.Declared_item s)
               = sup
        | _ -> true
      in
      cites && ((not ver) || sat) && ((not sup) || ref_) && sym)

let reference_retirement items ~approved ~supersedes =
  let n = Tree_items.length items in
  let dep_self = Array.init n (Tree_items.deprecated items) in
  let dep_eff =
    Array.init n (fun i ->
        let it = Tree_items.get items i in
        dep_self.(i)
        || Option.fold ~none:false ~some:(fun d -> dep_self.(d)) it.design
        || Option.fold ~none:false
             ~some:(fun s -> dep_self.(s))
             it.specification)
  in
  let fitting =
    List.filter
      (fun (s, c) -> Tree_items.kind items s = Tree_items.kind items c)
      supersedes
  in
  let reachable from target =
    let visited = Array.make n false in
    let rec dfs u =
      List.exists
        (fun (x, y) ->
          x = u
          && (y = target
             || (not visited.(y))
                &&
                (visited.(y) <- true;
                 dfs y)))
        fitting
    in
    dfs from
  in
  let on_cycle = Array.init n (fun i -> reachable i i) in
  let eff =
    List.sort_uniq
      (fun (a1, b1) (a2, b2) ->
        let c = Int.compare a1 a2 in
        if c <> 0 then c else Int.compare b1 b2)
      (List.filter (fun (s, _) -> (not dep_eff.(s)) && approved s) fitting)
  in
  let retired_own =
    Array.init n (fun i ->
        dep_eff.(i)
        || ((not on_cycle.(i)) && List.exists (fun (_, c) -> c = i) eff))
  in
  let in_force =
    Array.init n (fun i ->
        let it = Tree_items.get items i in
        let holder_retired =
          Option.fold ~none:false ~some:(fun d -> retired_own.(d)) it.design
          || Option.fold ~none:false
               ~some:(fun s -> retired_own.(s))
               it.specification
        in
        not (retired_own.(i) || holder_retired))
  in
  (dep_self, dep_eff, on_cycle, in_force, eff)

let prop_retirement_matches_reference =
  let gen_scenario =
    Gen.bind (Gen.int_range 1 10) (fun n ->
        let kind_gen =
          Gen.oneof_weighted
            [ (3, Gen.return Kw.Req); (1, Gen.oneof_list Kw.all) ]
        in
        let item_gen idx =
          Gen.bind kind_gen (fun kw ->
              Gen.map2
                (fun dep name ->
                  let name =
                    match kw with
                    | Kw.Design | Kw.Decision ->
                        Printf.sprintf "d%d-%s" idx name
                    | _ -> Printf.sprintf "d%d#%s" idx name
                  in
                  decl_obj ~deprecated:dep kw name ~label:"r1" "body")
                Gen.bool lower_word_gen)
        in
        let rec build i acc =
          if i = n then Gen.return (List.rev acc)
          else
            Gen.bind (item_gen i) (fun obj ->
                let designs =
                  List.filter_map
                    (fun (j, it) ->
                      match Object.view it.Tree_items.object_ with
                      | Object.Declared_item { kind = Kw.Design; _ } -> Some j
                      | _ -> None)
                    acc
                in
                let specs =
                  List.filter_map
                    (fun (j, it) ->
                      match Object.view it.Tree_items.object_ with
                      | Object.Declared_item { kind = Kw.Spec; _ } ->
                          Some (j, it.Tree_items.design)
                      | _ -> None)
                    acc
                in
                let holder_gen =
                  match Object.view obj with
                  | Object.Declared_item { kind = Kw.Design | Kw.Decision; _ }
                    ->
                      Gen.return (None, None)
                  | Object.Declared_item { kind = Kw.Spec; _ } ->
                      if designs = [] then Gen.return (None, None)
                      else
                        Gen.oneof
                          [
                            Gen.return (None, None);
                            Gen.map
                              (fun d -> (Some d, None))
                              (Gen.oneof_list designs);
                          ]
                  | _ ->
                      let choices = [ Gen.return (None, None) ] in
                      let choices =
                        if designs = [] then choices
                        else
                          Gen.map
                            (fun d -> (Some d, None))
                            (Gen.oneof_list designs)
                          :: choices
                      in
                      let choices =
                        if specs = [] then choices
                        else
                          Gen.map
                            (fun (s, d) -> (d, Some s))
                            (Gen.oneof_list specs)
                          :: choices
                      in
                      Gen.oneof choices
                in
                Gen.bind holder_gen (fun (design, specification) ->
                    build (i + 1)
                      ((i, { Tree_items.object_ = obj; design; specification })
                      :: acc)))
        in
        Gen.bind (build 0 []) (fun indexed ->
            let raw_items = List.map snd indexed in
            let tree =
              unwrap_some "gen tree_items" (Tree_items.make raw_items)
            in
            let appr_gen = Gen.array_size (Gen.return n) Gen.bool in
            let sup_gen =
              Gen.list_size
                (Gen.int_range 0 (2 * n))
                (Gen.pair (Gen.int_range 0 (n - 1)) (Gen.int_range 0 (n - 1)))
            in
            Gen.map2 (fun appr sup -> (tree, appr, sup)) appr_gen sup_gen))
  in
  property ~count:400 ~name:"Retirement.compute matches reference specification"
    ~print:(fun (items, _, sup) ->
      Printf.sprintf "n=%d edges=%d" (Tree_items.length items) (List.length sup))
    gen_scenario
    (fun (items, appr, supersedes) ->
      let approved i = appr.(i) in
      let ret = Retirement.compute items ~approved ~supersedes in
      let dep_self, dep_eff, on_cycle, in_force, eff =
        reference_retirement items ~approved ~supersedes
      in
      let eff_ok = Retirement.effective ret = eff in
      let statuses_ok =
        let n = Tree_items.length items in
        let rec loop i =
          if i = n then true
          else
            let st = Retirement.status ret i in
            st.deprecated_self = dep_self.(i)
            && st.deprecated_effective = dep_eff.(i)
            && st.on_cycle = on_cycle.(i)
            && st.in_force = in_force.(i)
            && loop (i + 1)
        in
        loop 0
      in
      eff_ok && statuses_ok)

let prop_records_roundtrip =
  let state_gen =
    Gen.oneof_list
      [
        Approval_state.Approved; Approval_state.Declined; Approval_state.Neither;
      ]
  in
  let kw_gen = Gen.oneof_list Kw.all in
  let pair_gen =
    Gen.bind kw_gen (fun kw ->
        let nm_gen =
          match kw with
          | Kw.Design | Kw.Decision -> slug_gen
          | _ -> Gen.oneof [ slug_gen; full_name_gen ]
        in
        Gen.map
          (fun (tree, (nm, (h1, (h2, (own_state, (state, (dep, inf))))))) ->
            let id1 = cid (Kw.to_string kw ^ ":" ^ h1) in
            let id2 = cid (Kw.to_string kw ^ ":" ^ h2) in
            let ar =
              {
                Approval_state.Record.tree;
                content_id = id1;
                kind = kw;
                name = text nm;
                own_state;
                state;
              }
            in
            let ri =
              Retirement.Record.Item
                {
                  tree;
                  content_id = id1;
                  kind = kw;
                  name = text nm;
                  state;
                  deprecated = dep;
                  in_force = inf;
                }
            in
            let re =
              Retirement.Record.Effective_supersedes
                { tree; source_id = id1; cited_id = id2 }
            in
            (ar, ri, re))
          (Gen.pair lower_word_gen
             (Gen.pair nm_gen
                (Gen.pair hex32_gen
                   (Gen.pair hex32_gen
                      (Gen.pair state_gen
                         (Gen.pair state_gen (Gen.pair Gen.bool Gen.bool))))))))
  in
  property ~name:"Approval_state.Record and Retirement.Record round-trip JSON"
    ~print:(fun (ar, _, _) ->
      Json.canonical_byte_sequence (Approval_state.Record.to_json ar))
    pair_gen
    (fun (ar, ri, re) ->
      let ar_ok =
        match
          Approval_state.Record.of_json (Approval_state.Record.to_json ar)
        with
        | Some ar' ->
            String.equal ar'.tree ar.tree
            && Content_id.equal ar'.content_id ar.content_id
            && ar'.kind = ar.kind
            && Text.equal ar'.name ar.name
            && ar'.own_state = ar.own_state
            && ar'.state = ar.state
        | None -> false
      in
      let ri_ok =
        match Retirement.Record.of_json (Retirement.Record.to_json ri) with
        | Some ri' ->
            Json.equal
              (Retirement.Record.to_json ri')
              (Retirement.Record.to_json ri)
        | None -> false
      in
      let re_ok =
        match Retirement.Record.of_json (Retirement.Record.to_json re) with
        | Some re' ->
            Json.equal
              (Retirement.Record.to_json re')
              (Retirement.Record.to_json re)
        | None -> false
      in
      ar_ok && ri_ok && re_ok)

let tests =
  [
    Alcotest.test_case "Object_kind core kinds and predicates" `Quick
      test_object_kind_core_and_predicates;
    Alcotest.test_case "Object_kind extensions, rejections, and ordering" `Quick
      test_object_kind_extensions_and_rejections;
    Alcotest.test_case "Content_id parsing, paths, JSON, and ordering" `Quick
      test_content_id;
    Alcotest.test_case "Edge kinds, JSON, and canonical ordering" `Quick
      test_edge;
    Alcotest.test_case "Object golden hashes and content IDs" `Quick
      test_golden_hashes_and_content_ids;
    Alcotest.test_case
      "Object valid schemas across all 14 core and extension kinds" `Quick
      test_object_schema_validation_valid;
    Alcotest.test_case "Object rejects schema, edge, and canonical violations"
      `Quick test_object_schema_validation_rejections;
    Alcotest.test_case
      "Object pure constructors deduplicate, sort, and validate" `Quick
      test_object_constructors;
    Alcotest.test_case "Persons unbound and listed exact text matching" `Quick
      test_persons;
    Alcotest.test_case "Statements void acceptance, base U, and withdrawal"
      `Quick test_statements_void_acceptance_and_withdrawal;
    Alcotest.test_case "Statements judgments, replacement, latest, and conflict"
      `Quick test_statements_judgments_latest_and_conflict;
    Alcotest.test_case "Citation fits full matrix and suspect rules" `Quick
      test_citation_matrix_and_suspect;
    Alcotest.test_case "Tree_items hierarchy validation and bounds" `Quick
      test_tree_items;
    Alcotest.test_case "Approval_state computation and container conjunction"
      `Quick test_approval_state;
    Alcotest.test_case "Approval_state.Record JSON round-trip and rejections"
      `Quick test_approval_state_record;
    Alcotest.test_case
      "Retirement deprecation, effective supersedes, and bounds" `Quick
      test_retirement_rules;
    Alcotest.test_case "Retirement cycles and container propagation" `Quick
      test_retirement_cycles_and_containers;
    Alcotest.test_case "Retirement deep chain stack safety" `Quick
      test_retirement_deep_chain_stack_safety;
    Alcotest.test_case "Retirement cycle search at the ends of the positions"
      `Quick test_retirement_cycle_search_edges;
    Alcotest.test_case "Retirement.Record JSON round-trip and rejections" `Quick
      test_retirement_record;
    Alcotest.test_case
      "Approval_state and Retirement are invariant to non-semantic record \
       fields"
      `Quick test_compute_states_from_artifacts_invariance;
    prop_content_id_roundtrip;
    prop_content_id_compare;
    prop_content_id_of_string_total;
    prop_object_canonical_roundtrip;
    prop_object_compare;
    prop_object_of_bytes_total;
    prop_edge_compare_matches_json;
    prop_statements_order_independent_and_sound;
    prop_citation_fits_invariants;
    prop_retirement_matches_reference;
    prop_records_roundtrip;
  ]
