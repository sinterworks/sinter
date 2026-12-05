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

let is_hex_code c = (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66)

let is_full_name_text t =
  match split_on 0x23 [] [] t with
  | [ slug_part; part_name ] ->
      is_slug_text slug_part && is_segment_text part_name
  | _ -> false

let is_name_text t =
  match t with
  | u :: rest when Uchar.to_int u = 0x23 -> is_segment_text rest
  | _ -> is_slug_text t || is_full_name_text t

let is_label_text t =
  t <> [] && List.for_all (fun u -> is_label_code (Uchar.to_int u)) t

let is_id_text t =
  t <> [] && List.for_all (fun u -> is_id_code (Uchar.to_int u)) t

let is_external_ref_text text =
  match String.index_opt text '/' with
  | None -> false
  | Some i -> (
      let ns = uchars_of_string (String.sub text 0 i) in
      let rest = String.sub text (i + 1) (String.length text - i - 1) in
      if not (is_lower_name_text ns) then false
      else
        match String.index_opt rest '#' with
        | None -> is_id_text (uchars_of_string rest)
        | Some j ->
            let id = uchars_of_string (String.sub rest 0 j) in
            let part =
              uchars_of_string
                (String.sub rest (j + 1) (String.length rest - j - 1))
            in
            is_id_text id && is_segment_text part)

let split_object_kind_ref text =
  match String.index_opt text '/' with
  | None ->
      if is_lower_name_text (uchars_of_string text) then Some (None, text)
      else None
  | Some i ->
      let ns = String.sub text 0 i in
      let bare = String.sub text (i + 1) (String.length text - i - 1) in
      if
        (not (String.equal ns "sinter"))
        && is_lower_name_text (uchars_of_string ns)
        && is_lower_name_text (uchars_of_string bare)
      then Some (Some ns, bare)
      else None

let parse_content_id_ref text =
  match String.index_opt text ':' with
  | None -> None
  | Some colon ->
      let kind = String.sub text 0 colon in
      let hex = String.sub text (colon + 1) (String.length text - colon - 1) in
      let hex_uchars = uchars_of_string hex in
      if
        Option.is_some (split_object_kind_ref kind)
        && List.length hex_uchars = 32
        && List.for_all (fun u -> is_hex_code (Uchar.to_int u)) hex_uchars
      then Some (kind, hex)
      else None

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

let lower_name_candidate_gen =
  Gen.oneof
    [
      Gen.oneof_list Content_id.core_object_kinds;
      Gen.oneof_list
        [
          "sinter";
          "gh";
          "acme";
          "a-1";
          "GH";
          "1a";
          "-a";
          "a-";
          "a--b";
          "a_b";
          "";
        ];
      text_gen;
    ]

let object_kind_candidate_gen =
  Gen.oneof
    [
      lower_name_candidate_gen;
      Gen.map2
        (fun a b -> a ^ "/" ^ b)
        lower_name_candidate_gen lower_name_candidate_gen;
      text_gen;
    ]

let hex32_gen =
  let hex_char =
    Gen.oneof_list
      [
        "0";
        "1";
        "2";
        "3";
        "4";
        "5";
        "6";
        "7";
        "8";
        "9";
        "a";
        "b";
        "c";
        "d";
        "e";
        "f";
      ]
  in
  Gen.map (String.concat "") (Gen.list_size (Gen.return 32) hex_char)

let content_id_candidate_gen =
  let open Gen in
  oneof
    [
      map2 (fun k h -> k ^ ":" ^ h) object_kind_candidate_gen hex32_gen;
      map2
        (fun k h -> k ^ ":" ^ String.uppercase_ascii h)
        object_kind_candidate_gen hex32_gen;
      map2
        (fun k h -> k ^ ":" ^ String.sub h 0 31)
        object_kind_candidate_gen hex32_gen;
      map2 (fun k h -> k ^ ":" ^ h ^ "0") object_kind_candidate_gen hex32_gen;
      map2 (fun k h -> k ^ h) object_kind_candidate_gen hex32_gen;
      text_gen;
    ]

let full_name_candidate_gen =
  Gen.oneof
    [
      text_gen;
      Gen.map2 (fun a b -> a ^ "#" ^ b) text_gen text_gen;
      Gen.map (fun a -> "#" ^ a) text_gen;
    ]

let external_ref_candidate_gen =
  let open Gen in
  oneof
    [
      text_gen;
      map2 (fun ns id -> ns ^ "/" ^ id) lower_name_candidate_gen text_gen;
      map3
        (fun ns id part -> ns ^ "/" ^ id ^ "#" ^ part)
        lower_name_candidate_gen text_gen text_gen;
    ]

let is_full_name_follows_the_production =
  property
    ~name:"is_full_name holds when, and only when, the text matches full-name"
    ~print:String.escaped full_name_candidate_gen (fun text ->
      Bool.equal
        (Slug_form.is_full_name text)
        (is_full_name_text (uchars_of_string text)))

let is_name_follows_the_production =
  property ~name:"is_name holds when, and only when, the text matches name"
    ~print:String.escaped full_name_candidate_gen (fun text ->
      Bool.equal (Slug_form.is_name text) (is_name_text (uchars_of_string text)))

let is_revision_follows_the_production =
  property
    ~name:"is_revision holds when, and only when, the text matches revision"
    ~print:String.escaped
    (Gen.oneof [ Gen.return "*"; Gen.return "**"; text_gen ])
    (fun text ->
      let expected =
        String.equal text "*" || is_label_text (uchars_of_string text)
      in
      Bool.equal (Slug_form.is_revision text) expected)

let is_external_ref_follows_the_production =
  property
    ~name:
      "is_external_ref holds when, and only when, the text matches external-ref"
    ~print:String.escaped external_ref_candidate_gen (fun text ->
      Bool.equal (Slug_form.is_external_ref text) (is_external_ref_text text))

let is_ack_class_follows_the_production =
  property
    ~name:"is_ack_class holds when, and only when, the text matches ack-class"
    ~print:String.escaped object_kind_candidate_gen (fun text ->
      Bool.equal
        (Slug_form.is_ack_class text)
        (Option.is_some (split_object_kind_ref text)))

let content_id_object_kind_predicates_follow_the_productions =
  property
    ~name:
      "Content_id object-kind predicates and splitter follow the productions"
    ~print:String.escaped object_kind_candidate_gen (fun text ->
      let ref_split = split_object_kind_ref text in
      Bool.equal
        (Content_id.is_bare_kind_word text)
        (is_lower_name_text (uchars_of_string text))
      && Bool.equal
           (Content_id.is_core_object_kind text)
           (List.mem text Content_id.core_object_kinds)
      && Bool.equal
           (Content_id.is_extension_object_kind text)
           (match ref_split with Some (Some _, _) -> true | _ -> false)
      && Bool.equal
           (Content_id.is_object_kind_word text)
           (Option.is_some ref_split)
      && Content_id.split_object_kind_word text = ref_split)

let content_id_parse_and_predicates_follow_the_production =
  property
    ~name:"Content_id.is_content_id, parse, and has_kind follow content-id"
    ~print:(fun (kind, text) -> Printf.sprintf "kind=%S text=%S" kind text)
    (Gen.pair object_kind_candidate_gen content_id_candidate_gen)
    (fun (kind, text) ->
      let ref_parsed = parse_content_id_ref text in
      Bool.equal (Content_id.is_content_id text) (Option.is_some ref_parsed)
      && Content_id.parse text = ref_parsed
      && Bool.equal
           (Content_id.has_kind ~kind text)
           (match ref_parsed with
           | Some (k, _) -> String.equal k kind
           | None -> false))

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
      ("Gh/42", false);
      ("1h/42", false);
      ("-h/42", false);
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
  Alcotest.(check bool)
    "has_kind rejects malformed content id" false
    (Content_id.has_kind ~kind:"req" "req:xyz");
  Alcotest.(check bool)
    "has_kind rejects reserved sinter extension content id" false
    (Content_id.has_kind ~kind:"sinter/req" ("sinter/req:" ^ hex));
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("invalid content id " ^ bad)
        false
        (Content_id.is_content_id bad);
      Alcotest.(check (option (pair string string)))
        ("parse rejects " ^ bad) None (Content_id.parse bad);
      Alcotest.(check bool)
        ("has_kind rejects " ^ bad)
        false
        (Content_id.has_kind ~kind:"req" bad))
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
    is_full_name_follows_the_production;
    is_name_follows_the_production;
    is_namespace_name_follows_the_production;
    is_label_follows_the_production;
    is_revision_follows_the_production;
    is_external_id_follows_the_production;
    is_external_ref_follows_the_production;
    is_ack_class_follows_the_production;
    content_id_object_kind_predicates_follow_the_productions;
    content_id_parse_and_predicates_follow_the_production;
    is_slug_refuses_bytes_that_are_not_ascii;
    Alcotest.test_case "lexical forms answer the examples of the productions"
      `Quick examples;
    Alcotest.test_case "object kind words and content IDs follow identifiers@r1"
      `Quick content_id_and_object_kind_examples;
  ]
