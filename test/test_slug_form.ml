(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Gen = QCheck2.Gen
module Slug_form = Sinter_identifiers.Slug_form
module Content_id = Sinter_identifiers.Content_id

let property ?(count = 1000) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let uchars_of_string string =
  let rec go index acc =
    if index >= String.length string then List.rev acc
    else
      let decode = String.get_utf_8_uchar string index in
      go
        (index + Uchar.utf_decode_length decode)
        (Uchar.utf_decode_uchar decode :: acc)
  in
  go 0 []

let is_alnum u =
  let c = Uchar.to_int u in
  (c >= 0x30 && c <= 0x39)
  || (c >= 0x41 && c <= 0x5A)
  || (c >= 0x61 && c <= 0x7A)

let is_joiner u =
  let c = Uchar.to_int u in
  c = 0x2D || c = 0x5F || c = 0x2E

let rec split_on char_code current acc = function
  | [] -> List.rev (List.rev current :: acc)
  | u :: rest when Uchar.to_int u = char_code ->
      split_on char_code [] (List.rev current :: acc) rest
  | u :: rest -> split_on char_code (u :: current) acc rest

let is_segment_text t =
  let rec after_alnum = function
    | [] -> true
    | u :: rest when is_alnum u -> after_alnum rest
    | u :: next :: rest when is_joiner u && is_alnum next -> after_alnum rest
    | _ -> false
  in
  match t with u :: rest when is_alnum u -> after_alnum rest | _ -> false

let is_slug_text t = List.for_all is_segment_text (split_on 0x2F [] [] t)

let is_lower_name_text t =
  let is_lower c = c >= 0x61 && c <= 0x7A in
  let is_lower_alnum c = is_lower c || (c >= 0x30 && c <= 0x39) in
  let rec after = function
    | [] -> true
    | u :: rest when is_lower_alnum (Uchar.to_int u) -> after rest
    | u :: next :: rest
      when Uchar.to_int u = 0x2D && is_lower_alnum (Uchar.to_int next) ->
        after rest
    | _ -> false
  in
  match t with
  | u :: rest when is_lower (Uchar.to_int u) -> after rest
  | _ -> false

let is_label_code c =
  c = 0x21
  || (c >= 0x24 && c <= 0x29)
  || c = 0x2B
  || (c >= 0x2D && c <= 0x2E)
  || (c >= 0x30 && c <= 0x3C)
  || (c >= 0x3E && c <= 0x3F)
  || (c >= 0x41 && c <= 0x5A)
  || (c >= 0x5E && c <= 0x7A)
  || c = 0x7C || c = 0x7E

let is_id_code c =
  c = 0x21
  || (c >= 0x24 && c <= 0x2B)
  || (c >= 0x2D && c <= 0x2E)
  || (c >= 0x30 && c <= 0x3C)
  || (c >= 0x3E && c <= 0x3F)
  || (c >= 0x41 && c <= 0x5A)
  || (c >= 0x5F && c <= 0x7A)
  || c = 0x7C || c = 0x7E

let pieces =
  [
    (6, Gen.return "a");
    (3, Gen.return "Z");
    (3, Gen.return "0");
    (2, Gen.return "-");
    (2, Gen.return "_");
    (2, Gen.return ".");
    (2, Gen.return "/");
    (1, Gen.return ":");
    (1, Gen.return " ");
    (1, Gen.return "#");
    (1, Gen.return "@");
    (1, Gen.return "\"");
    (1, Gen.return "\\");
    (1, Gen.return "*");
    (1, Gen.return "\xc3\xa9");
    (1, Gen.return "\x00");
  ]

let text_gen =
  Gen.map (String.concat "")
    (Gen.list_size (Gen.int_range 0 8) (Gen.oneof_weighted pieces))

let is_segment_follows_the_production =
  property
    ~name:"is_segment holds when, and only when, the text matches segment"
    ~print:String.escaped text_gen (fun text ->
      Bool.equal
        (Slug_form.is_segment text)
        (is_segment_text (uchars_of_string text)))

let is_slug_follows_the_production =
  property ~name:"is_slug holds when, and only when, the text matches slug"
    ~print:String.escaped text_gen (fun text ->
      Bool.equal (Slug_form.is_slug text) (is_slug_text (uchars_of_string text)))

let is_namespace_name_follows_the_production =
  property
    ~name:
      "is_namespace_name holds when, and only when, the text matches \
       namespace-name" ~print:String.escaped text_gen (fun text ->
      Bool.equal
        (Slug_form.is_namespace_name text)
        (is_lower_name_text (uchars_of_string text)))

let is_label_follows_the_production =
  property ~name:"is_label holds when, and only when, the text matches label"
    ~print:String.escaped text_gen (fun text ->
      let uchars = uchars_of_string text in
      let expected =
        uchars <> []
        && List.for_all (fun u -> is_label_code (Uchar.to_int u)) uchars
      in
      Bool.equal (Slug_form.is_label text) expected)

let is_external_id_follows_the_production =
  property
    ~name:
      "is_external_id holds when, and only when, the text matches external-id"
    ~print:String.escaped text_gen (fun text ->
      let expected =
        match String.index_opt text '/' with
        | None -> false
        | Some i ->
            let ns = uchars_of_string (String.sub text 0 i) in
            let id =
              uchars_of_string
                (String.sub text (i + 1) (String.length text - i - 1))
            in
            is_lower_name_text ns && id <> []
            && List.for_all (fun u -> is_id_code (Uchar.to_int u)) id
      in
      Bool.equal (Slug_form.is_external_id text) expected)

let bytes_gen = Gen.string_size ~gen:Gen.char (Gen.int_range 0 8)

let is_slug_refuses_bytes_that_are_not_ascii =
  property ~name:"is_slug refuses every byte sequence with a byte above 0x7F"
    ~print:String.escaped bytes_gen (fun bytes ->
      (not (String.exists (fun c -> Char.code c > 0x7F) bytes))
      || not (Slug_form.is_slug bytes))

let examples () =
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("segment " ^ String.escaped text)
        expected
        (Slug_form.is_segment text))
    [
      ("head", true);
      ("a.b_c-d", true);
      ("Late-Fee", true);
      ("a/b", false);
      ("", false);
      ("-a", false);
      ("a--b", false);
    ];
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("slug " ^ String.escaped text)
        expected (Slug_form.is_slug text))
    [
      ("late-fee", true);
      ("billing/late-fee", true);
      ("Late-Fee", true);
      ("a.b_c-d", true);
      ("", false);
      ("a--b", false);
      ("-a", false);
      ("a/", false);
      ("/a", false);
      ("a//b", false);
      ("a:b", false);
    ];
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("full_name " ^ String.escaped text)
        expected
        (Slug_form.is_full_name text))
    [
      ("docs#part", true);
      ("a/b#c.d", true);
      ("docs", false);
      ("#part", false);
      ("docs#", false);
      ("docs#a/b", false);
      ("docs#a#b", false);
    ];
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("name " ^ String.escaped text)
        expected (Slug_form.is_name text))
    [
      ("docs", true);
      ("a/b#c", true);
      ("#part", true);
      ("#", false);
      ("#a/b", false);
      ("", false);
      ("docs#a#b", false);
    ];
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("label " ^ String.escaped text)
        expected (Slug_form.is_label text))
    [
      ("r1", true);
      ("2026-01", true);
      ("a^b", true);
      ("", false);
      ("*", false);
      ("a\"b", false);
      ("a\\b", false);
      ("a@b", false);
      ("a=b", false);
      ("a#b", false);
    ];
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("revision " ^ String.escaped text)
        expected
        (Slug_form.is_revision text))
    [ ("r1", true); ("*", true); ("**", false); ("", false); ("a\"b", false) ];
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("external_ref " ^ String.escaped text)
        expected
        (Slug_form.is_external_ref text))
    [
      ("gh/42", true);
      ("rfc/8259#section-6", true);
      ("acme/review:0123", true);
      ("gh/42#", false);
      ("gh/42#a/b", false);
      ("gh/a\"b", false);
      ("gh/a\\b", false);
      ("gh/a^b", false);
      ("GH/42", false);
      ("gh", false);
    ];
  List.iter
    (fun (text, expected) ->
      Alcotest.(check bool)
        ("ack_class " ^ String.escaped text)
        expected
        (Slug_form.is_ack_class text))
    [
      ("retired", true);
      ("sinter", true);
      ("acme/retired", true);
      ("sinter/retired", false);
      ("a/b/c", false);
      ("Retired", false);
      ("acme/Retired", false);
      ("a_b", false);
    ]

let content_id_and_object_kind_examples () =
  let hex = "0123456789abcdef0123456789abcdef" in
  Alcotest.(check int)
    "14 core object kinds" 14
    (List.length Content_id.core_object_kinds);
  List.iter
    (fun k ->
      Alcotest.(check bool)
        ("core kind " ^ k) true
        (Content_id.is_core_object_kind k);
      Alcotest.(check bool)
        ("bare kind " ^ k) true
        (Content_id.is_bare_kind_word k);
      Alcotest.(check bool)
        ("object kind " ^ k) true
        (Content_id.is_object_kind_word k);
      Alcotest.(check bool)
        ("not extension " ^ k) false
        (Content_id.is_extension_object_kind k);
      let id = k ^ ":" ^ hex in
      Alcotest.(check bool)
        ("content id " ^ id) true
        (Content_id.is_content_id id);
      Alcotest.(check (option (pair string string)))
        ("parse " ^ id)
        (Some (k, hex))
        (Content_id.parse id);
      Alcotest.(check bool)
        ("has_kind " ^ k) true
        (Content_id.has_kind ~kind:k id);
      Alcotest.(check bool)
        ("has_kind mismatch " ^ k) false
        (Content_id.has_kind ~kind:"other" id))
    Content_id.core_object_kinds;
  Alcotest.(check bool)
    "non-core bare word is not core" false
    (Content_id.is_core_object_kind "custom-node");
  Alcotest.(check bool)
    "non-core bare word is an object kind word" true
    (Content_id.is_object_kind_word "custom-node");
  Alcotest.(check bool)
    "extension kind is valid" true
    (Content_id.is_extension_object_kind "acme/review");
  Alcotest.(check bool)
    "sinter extension kind is rejected" false
    (Content_id.is_extension_object_kind "sinter/req");
  Alcotest.(check bool)
    "sinter extension is not an object kind word" false
    (Content_id.is_object_kind_word "sinter/req");
  Alcotest.(check bool)
    "bare sinter is an object kind word" true
    (Content_id.is_object_kind_word "sinter");
  Alcotest.(check (option (pair (option string) string)))
    "split bare word"
    (Some (None, "file-reader"))
    (Content_id.split_object_kind_word "file-reader");
  Alcotest.(check (option (pair (option string) string)))
    "split extension word"
    (Some (Some "acme", "lint"))
    (Content_id.split_object_kind_word "acme/lint");
  Alcotest.(check (option (pair (option string) string)))
    "split reserved sinter extension" None
    (Content_id.split_object_kind_word "sinter/lint");
  Alcotest.(check (option (pair string string)))
    "parse extension content id"
    (Some ("acme/review", hex))
    (Content_id.parse ("acme/review:" ^ hex));
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("invalid content id " ^ bad)
        false
        (Content_id.is_content_id bad);
      Alcotest.(check (option (pair string string)))
        ("parse rejects " ^ bad) None (Content_id.parse bad))
    [
      "sinter/req:" ^ hex;
      "Req:" ^ hex;
      "req:" ^ String.sub hex 0 31;
      "req:" ^ hex ^ "0";
      "req:" ^ String.uppercase_ascii hex;
      "req:" ^ String.sub hex 0 31 ^ "g";
      "a/b/c:" ^ hex;
      ":" ^ hex;
      "req" ^ hex;
    ]

let tests =
  [
    is_segment_follows_the_production;
    is_slug_follows_the_production;
    is_namespace_name_follows_the_production;
    is_label_follows_the_production;
    is_external_id_follows_the_production;
    is_slug_refuses_bytes_that_are_not_ascii;
    Alcotest.test_case "lexical forms answer the examples of the productions"
      `Quick examples;
    Alcotest.test_case "object kind words and content IDs follow identifiers@r1"
      `Quick content_id_and_object_kind_examples;
  ]
