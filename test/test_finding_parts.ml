(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
module Gen = QCheck2.Gen
module Path = Sinter_paths.Path
module Json = Sinter_json
module M = Findings_model
module S = Set_vectors

let property ?(count = 500) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text_of string =
  match Text.decode string with
  | Ok text -> text
  | Error _ -> invalid_arg "text_of"

let string_of text = Text.encode text

let path_of string =
  match Path.of_text (text_of string) with
  | Ok path -> path
  | Error _ -> invalid_arg "path_of"

let ok = function Ok value -> value | Error _ -> invalid_arg "ok"
let some = function Some value -> value | None -> invalid_arg "some"
let slot string = some (Slot_name.of_text (text_of string))
let message string = ok (Message.of_text (text_of string))
let subject string = ok (Subject.of_text (text_of string))
let class_slug string = some (Class_slug.of_text (text_of string))

let equal_slice (a : Text.slice) (b : Text.slice) =
  a.from = b.from && a.to_ = b.to_

let findings_set = S.read "findings"

let give_finding_ids (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let slug = Class_slug.of_text (S.to_text (S.member "class" vector.input)) in
  let subject = Subject.of_text (S.to_text (S.member "subject" vector.input)) in
  match (slug, subject) with
  | Some slug, Ok subject ->
      {
        S.result = None;
        values =
          S.object_
            [
              ( "finding-id",
                S.text (Finding_id.to_text (Finding_id.make slug subject)) );
            ];
      }
  | None, _ -> Alcotest.fail "the class is a valid finding class"
  | _, Error _ -> Alcotest.fail "the subject is a valid finding subject"

(* @verifies findings#{finding-id-vector@r1, give-finding-ids@r1}
   Each vector gives a finding class name, a subject, and the expected finding
   ID; the test fails when Finding_id.to_text returns another text. *)
let finding_id_vectors =
  S.group findings_set ~name:"finding-ids" ~form:"#finding-id-vector@r1"
    give_finding_ids

let position_json (pos : Lines.position) =
  S.object_ [ ("line", S.integer pos.line); ("column", S.integer pos.column) ]

let give_location_positions
    (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let text = S.to_text (S.member "text" vector.input) in
  let path = path_of "file.md" in
  match S.member_opt "span" vector.input with
  | None -> (
      let loc = Location.whole_file path in
      match
        (Location.start loc, Location.after loc, Location.positions loc)
      with
      | None, None, None -> { S.result = None; values = S.object_ [] }
      | _ -> Alcotest.fail "a whole-file location must have no positions")
  | Some span -> (
      let from = S.to_int (S.member "from" span) in
      let to_ = S.to_int (S.member "to" span) in
      let lines = Lines.of_text text in
      let slice = { Text.from; to_ } in
      match Location.of_slice path lines slice with
      | Error _ -> Alcotest.fail "the vector span must form a valid location"
      | Ok loc -> (
          match (Location.start loc, Location.after loc) with
          | Some start, Some after ->
              let round_trip =
                Location.from_positions path lines ~start ~after
              in
              (match round_trip with
              | Ok recovered
                when Location.equal recovered loc
                     && Option.equal equal_slice (Location.slice recovered)
                          (Some slice) ->
                  ()
              | _ ->
                  Alcotest.fail "from_positions did not recover the vector span");
              {
                S.result = None;
                values =
                  S.object_
                    [
                      ("start", position_json start);
                      ("after", position_json after);
                    ];
              }
          | _ -> Alcotest.fail "a spanned location must have both positions"))

(* @verifies findings#{location-position-vector@r1, give-location-positions@r1}
   Each vector gives a text and an optional span; the test fails when Location
   does not return the expected start position and position after the location,
   or returns positions for a location without a span. *)
let location_position_vectors =
  S.group findings_set ~name:"location-positions"
    ~form:"#location-position-vector@r1" give_location_positions

let class_word_gen =
  Gen.oneof_list
    [
      "a";
      "x";
      "no-test";
      "old-word";
      "parse-error";
      "late-fee";
      "out-of-cone-kill";
      "rule1-check2";
    ]

let namespace_gen = Gen.oneof_list [ "billing"; "assay"; "acme"; "x1-y2" ]

let class_slug_gen =
  Gen.oneof
    [
      class_word_gen;
      Gen.map2 (fun ns w -> ns ^ "/" ^ w) namespace_gen class_word_gen;
    ]

let slot_name_gen =
  Gen.oneof_list [ "head"; "base"; "work"; "reports"; "tree-1"; "a_b.c" ]

let character_gen =
  Gen.oneof_weighted
    [
      (5, Gen.return "a");
      (2, Gen.return ":");
      (2, Gen.return " ");
      (2, Gen.return "\t");
      (2, Gen.return "\n");
      (2, Gen.return "\r");
      (1, Gen.return "\x00");
      (1, Gen.return "\xc3\xa9");
      (1, Gen.return "\xe2\x80\xa8");
      (1, Gen.return "\xee\x80\x80");
      (1, Gen.return "\xf0\x9f\x98\x80");
      (1, Gen.return "#");
    ]

let free_text_gen =
  Gen.map (String.concat "") (Gen.list_size (Gen.int_range 0 6) character_gen)

let trim_sp_ht s =
  let len = String.length s in
  let is_wsp c = c = ' ' || c = '\t' in
  let i = ref 0 in
  while !i < len && is_wsp s.[!i] do
    incr i
  done;
  let j = ref (len - 1) in
  while !j >= !i && is_wsp s.[!j] do
    decr j
  done;
  if !i > !j then "" else String.sub s !i (!j - !i + 1)

let subject_gen =
  Gen.map
    (fun text ->
      let no_lf = String.map (fun c -> if c = '\n' then 'x' else c) text in
      let trimmed = trim_sp_ht no_lf in
      if trimmed = "" then "\r" else trimmed)
    free_text_gen

let message_gen =
  Gen.map
    (fun text ->
      let cleaned =
        String.map (fun c -> if c = '\n' || c = '\r' then 'x' else c) text
      in
      if cleaned = "" then "msg" else cleaned)
    free_text_gen

let path_segment_gen =
  Gen.oneof_list
    [
      "a";
      "docs";
      "billing.md";
      "100%.md";
      "a b";
      "c\td.md";
      "é.txt";
      "...";
      "a:b";
    ]

let valid_path_gen =
  Gen.map (String.concat "/")
    (Gen.list_size (Gen.int_range 1 3) path_segment_gen)

let split_finding_id text =
  let prefix = "finding:" in
  let length = String.length prefix in
  if String.length text < length || String.sub text 0 length <> prefix then None
  else
    let rest = String.sub text length (String.length text - length) in
    match String.index_opt rest ':' with
    | None -> None
    | Some colon ->
        Some
          ( String.sub rest 0 colon,
            String.sub rest (colon + 1) (String.length rest - colon - 1) )

(* @verifies findings#give-finding-ids@r1
   For generated core and namespaced finding classes and subjects, the test
   verifies that Finding_id.to_text joins finding:, the class, :, and the
   subject injectively and that the first : after finding: ends the class. *)
let finding_id_is_the_class_and_the_subject =
  property ~count:1000
    ~name:"the finding ID is finding:, the class, :, and the subject"
    ~print:(fun (cls, subj) -> Printf.sprintf "%s %S" cls subj)
    (Gen.pair class_slug_gen subject_gen)
    (fun (cls, subject_text) ->
      let id = Finding_id.make (class_slug cls) (subject subject_text) in
      let text = string_of (Finding_id.to_text id) in
      text = "finding:" ^ cls ^ ":" ^ subject_text
      && split_finding_id text = Some (cls, subject_text)
      && string_of (Class_slug.to_text (Finding_id.class_slug id)) = cls
      && string_of (Subject.to_text (Finding_id.subject id)) = subject_text)

let finding_ids_compare_and_equal =
  property ~count:1000
    ~name:"finding ID equality and compare follow class, subject, and text"
    ~print:(fun ((a, b), (c, d)) -> Printf.sprintf "%s %S / %s %S" a b c d)
    Gen.(
      pair
        (pair
           (oneof_list [ "a"; "a-b"; "ns/a" ])
           (oneof_list [ "x"; "y"; "x:y" ]))
        (pair
           (oneof_list [ "a"; "a-b"; "ns/a" ])
           (oneof_list [ "x"; "y"; "x:y" ])))
    (fun ((a, b), (c, d)) ->
      let id1 = Finding_id.make (class_slug a) (subject b) in
      let id2 = Finding_id.make (class_slug c) (subject d) in
      Bool.equal (Finding_id.equal id1 id2) (a = c && b = d)
      && Finding_id.compare id1 id2
         = Text.compare (Finding_id.to_text id1) (Finding_id.to_text id2)
      && Bool.equal (Finding_id.compare id1 id2 = 0) (Finding_id.equal id1 id2))

let slot_names_follow_segment =
  property ~count:1000 ~name:"Slot_name.of_text matches Slug_form.is_segment"
    ~print:String.escaped
    (Gen.oneof [ slot_name_gen; free_text_gen; class_slug_gen ])
    (fun text ->
      match Slot_name.of_text (text_of text) with
      | Some s ->
          Sinter_identifiers.Slug_form.is_segment text
          && string_of (Slot_name.to_text s) = text
          && Slot_name.equal s s
          && Slot_name.compare s s = 0
      | None -> not (Sinter_identifiers.Slug_form.is_segment text))

let slot_name_order_and_invalid () =
  let a = slot "base" and b = slot "head" in
  Alcotest.(check bool) "equal same" true (Slot_name.equal a a);
  Alcotest.(check bool) "not equal" false (Slot_name.equal a b);
  Alcotest.(check bool) "base < head" true (Slot_name.compare a b < 0);
  Alcotest.(check bool) "head > base" true (Slot_name.compare b a > 0);
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("reject " ^ String.escaped bad)
        true
        (Slot_name.of_text (text_of bad) = None))
    [ ""; "a/b"; "-a"; "a-"; "a b"; "a:b"; "é" ]

let class_slugs_follow_ack_class =
  property ~count:1000 ~name:"Class_slug.of_text matches Slug_form.is_ack_class"
    ~print:String.escaped
    (Gen.oneof
       [
         class_slug_gen;
         free_text_gen;
         Gen.oneof_list
           [
             "sinter/no-test";
             "Sinter/no-test";
             "No-test";
             "a_b";
             "a.b";
             "a/b/c";
             "a:b";
           ];
       ])
    (fun text ->
      match Class_slug.of_text (text_of text) with
      | Some slug ->
          Sinter_identifiers.Slug_form.is_ack_class text
          && string_of (Class_slug.to_text slug) = text
          && Class_slug.equal slug slug
          && Class_slug.compare slug slug = 0
          &&
          let expected_ns =
            match String.index_opt text '/' with
            | None -> None
            | Some i -> Some (String.sub text 0 i)
          in
          Option.map string_of (Class_slug.namespace slug) = expected_ns
      | None -> not (Sinter_identifiers.Slug_form.is_ack_class text))

let class_slug_reserved_and_order () =
  Alcotest.(check bool)
    "sinter namespace rejected" true
    (Class_slug.of_text (text_of "sinter/rule") = None);
  Alcotest.(check bool)
    "core namespace is None" true
    (Class_slug.namespace (class_slug "no-test") = None);
  Alcotest.(check (option string))
    "extension namespace" (Some "assay")
    (Option.map string_of
       (Class_slug.namespace (class_slug "assay/out-of-cone-kill")));
  Alcotest.(check bool)
    "compare order" true
    (Class_slug.compare (class_slug "assay/a") (class_slug "no-test") < 0)

let message_error = function
  | Message.Empty -> "Empty"
  | Message.Line_break { place } -> Printf.sprintf "Line_break %d" place

let messages_hold_no_line_break =
  property ~count:1000
    ~name:"Message.of_text accepts non-empty texts with no CR or LF"
    ~print:String.escaped free_text_gen (fun text ->
      let characters = M.of_string text in
      let lowest =
        List.find_index
          (fun u -> Uchar.to_int u = 0x0A || Uchar.to_int u = 0x0D)
          characters
      in
      match (Message.of_text (M.to_text characters), lowest) with
      | Ok msg, None ->
          M.is_message characters && string_of (Message.to_text msg) = text
      | Error error, Some index when characters <> [] ->
          message_error error = Printf.sprintf "Line_break %d" (index + 1)
      | Error Message.Empty, _ -> characters = []
      | _ -> false)

let message_equal_and_compare =
  property
    ~name:"Message.equal and compare follow text equality and code point order"
    ~print:(fun (a, b) -> a ^ " / " ^ b)
    Gen.(pair (oneof_list [ "a"; "b"; "a b" ]) (oneof_list [ "a"; "b"; "a b" ]))
    (fun (a, b) ->
      let ma = message a and mb = message b in
      Bool.equal (Message.equal ma mb) (a = b)
      && Message.compare ma mb = String.compare a b)

let blank u = Uchar.to_int u = 0x20 || Uchar.to_int u = 0x09

let subjects_follow_the_production =
  property ~count:1000
    ~name:"Subject.of_text matches the ack-line subject production"
    ~print:String.escaped free_text_gen (fun text ->
      let characters = M.of_string text in
      let expected =
        match (characters, List.rev characters) with
        | [], _ | _, [] -> Error Subject.Empty
        | first :: _, _ when blank first -> Error Subject.Blank_start
        | _, last :: _ when blank last -> Error Subject.Blank_end
        | _ -> (
            match
              List.find_index (fun u -> Uchar.to_int u = 0x0A) characters
            with
            | Some index -> Error (Subject.Line_feed { place = index + 1 })
            | None -> Ok text)
      in
      match (Subject.of_text (M.to_text characters), expected) with
      | Ok subj, Ok text ->
          M.is_subject characters
          && string_of (Subject.to_text subj) = text
          && Subject.equal subj subj
          && Subject.compare subj subj = 0
      | Error have, Error want -> have = want && not (M.is_subject characters)
      | _ -> false)

let path_finding_subjects_are_identity =
  property ~count:500
    ~name:"Subject.of_path uses every valid path directly as a subject"
    ~print:Fun.id valid_path_gen (fun path_str ->
      let path = path_of path_str in
      let subj = Subject.of_path path in
      Text.equal (Subject.to_text subj) (Path.to_text path)
      &&
      match Subject.of_text (Path.to_text path) with
      | Ok parsed -> Subject.equal parsed subj
      | Error _ -> false)

let subject_examples_and_order () =
  List.iter
    (fun text ->
      Alcotest.(check bool)
        (String.escaped text) true
        (Result.is_ok (Subject.of_text (text_of text))))
    [ "a\rb"; "\x00"; "\r"; "a:b"; "finding:y:z"; "100%.md"; "a b/c\td.md" ];
  List.iter
    (fun p ->
      let path = path_of p in
      Alcotest.(check string)
        ("path-finding-subject " ^ String.escaped p)
        p
        (string_of (Subject.to_text (Subject.of_path path))))
    [ "docs/a.md"; "100%.md"; "a b/c\td.md" ];
  Alcotest.(check bool)
    "subject compare" true
    (Subject.compare (subject "a") (subject "b") < 0)

let text_with_endings_gen =
  Gen.map
    (fun (bom, parts) ->
      M.of_string ((if bom then "\xef\xbb\xbf" else "") ^ String.concat "" parts))
    (Gen.pair Gen.bool
       (Gen.list_size (Gen.int_range 0 6)
          (Gen.oneof_list [ "a"; "b"; "\xc3\xa9"; "\n"; "\r\n"; "\r" ])))

let location_case_gen =
  Gen.(
    text_with_endings_gen >>= fun t ->
    let n = List.length t in
    map
      (fun (from, to_) -> (t, from, to_))
      (pair (int_range (-1) (n + 1)) (int_range (-1) (n + 1))))

let print_location_case (t, from, to_) =
  Printf.sprintf "%s; slice (%d, %d)" (M.print t) from to_

let location_error_name = function
  | Location.Not_a_slice -> "Not_a_slice"
  | Location.Not_a_span -> "Not_a_span"
  | Location.Inside_line_ending -> "Inside_line_ending"
  | Location.Invalid_position -> "Invalid_position"
  | Location.Inverted_positions -> "Inverted_positions"

(* @verifies findings#give-location-positions@r1
   For generated texts with BOM, LF, CRLF, lone CR, and multi-byte characters,
   verifies that Location.of_slice rejects non-slices, non-spans before BOM,
   and CRLF-interior boundaries, computes exact start and after positions, and
   round-trips with Location.from_positions. *)
let location_of_slice_matches_model =
  property ~count:2000
    ~name:"Location.of_slice validates BOM/CRLF and computes exact positions"
    ~print:print_location_case location_case_gen (fun (t, from, to_) ->
      let n = List.length t in
      let b0 = M.body_start t in
      let lines = Lines.of_text (M.to_text t) in
      let path = path_of "doc.md" in
      let slice = { Text.from; to_ } in
      let expected =
        if from < 0 || to_ < from || to_ > n then Error "Not_a_slice"
        else if from < b0 then Error "Not_a_span"
        else if M.inside_line_ending t from || M.inside_line_ending t to_ then
          Error "Inside_line_ending"
        else
          let sl, sc = M.position t from in
          let al, ac = M.position t to_ in
          Ok ({ Lines.line = sl; column = sc }, { Lines.line = al; column = ac })
      in
      match (Location.of_slice path lines slice, expected) with
      | Error err, Error want -> location_error_name err = want
      | Ok loc, Ok (start, after) -> (
          Path.equal (Location.path loc) path
          && Option.equal equal_slice (Location.slice loc) (Some slice)
          && Location.start loc = Some start
          && Location.after loc = Some after
          && Location.positions loc = Some (start, after)
          && (match Location.from_positions path lines ~start ~after with
            | Ok recovered ->
                Location.equal recovered loc
                && Option.equal equal_slice (Location.slice recovered)
                     (Some slice)
            | Error _ -> false)
          && (match Location.slice_of_positions lines ~start ~after with
            | Ok resolved -> equal_slice resolved slice
            | Error _ -> false)
          &&
          match Location.of_positions path ~start ~after with
          | Ok pos_loc ->
              Location.equal loc pos_loc && Location.compare loc pos_loc = 0
          | Error _ -> false)
      | _ -> false)

let position_lookup_case_gen =
  Gen.(
    text_with_endings_gen >>= fun t ->
    let line_count = List.length (M.lines t) in
    let pos_gen =
      map2
        (fun line column -> { Lines.line; column })
        (int_range 0 (line_count + 3))
        (int_range 0 8)
    in
    map2 (fun s a -> (t, s, a)) pos_gen pos_gen)

let print_position_lookup_case (t, (s : Lines.position), (a : Lines.position)) =
  Printf.sprintf "%s; (%d,%d)->(%d,%d)" (M.print t) s.line s.column a.line
    a.column

(* @verifies findings#give-location-positions@r1
   Verifies that Location.from_positions recovers the unique valid location from
   start to after when one exists and rejects invalid or inverted positions. *)
let location_from_positions_matches_model =
  property ~count:2000
    ~name:"Location.from_positions matches the model boundary lookup"
    ~print:print_position_lookup_case position_lookup_case_gen
    (fun (t, start, after) ->
      let lines = Lines.of_text (M.to_text t) in
      let path = path_of "doc.md" in
      let expected =
        if
          start.line < 1 || start.column < 1 || after.line < 1
          || after.column < 1
        then Error "Invalid_position"
        else if
          start.line > after.line
          || (start.line = after.line && start.column > after.column)
        then Error "Inverted_positions"
        else
          match
            ( M.boundary_of_position t (start.line, start.column),
              M.boundary_of_position t (after.line, after.column) )
          with
          | Some from, Some to_ -> Ok { Text.from; to_ }
          | _ -> Error "Invalid_position"
      in
      match (Location.from_positions path lines ~start ~after, expected) with
      | Error err, Error want -> location_error_name err = want
      | Ok loc, Ok slice ->
          Option.equal equal_slice (Location.slice loc) (Some slice)
          && Location.positions loc = Some (start, after)
      | _ -> false)

let location_of_positions_and_compare () =
  let p1 = path_of "a.md" and p2 = path_of "b.md" in
  let wf1 = Location.whole_file p1 and wf2 = Location.whole_file p2 in
  let s1 = { Lines.line = 1; column = 1 } in
  let s2 = { Lines.line = 1; column = 3 } in
  let s3 = { Lines.line = 2; column = 1 } in
  let loc1 = ok (Location.of_positions p1 ~start:s1 ~after:s2) in
  let loc2 =
    ok
      (Location.from_positions p1
         (Lines.of_text (text_of "abcd"))
         ~start:s1 ~after:s2)
  in
  let loc3 = ok (Location.of_positions p1 ~start:s1 ~after:s3) in
  let loc4 = ok (Location.of_positions p1 ~start:s2 ~after:s3) in
  Alcotest.(check bool) "whole_file equal" true (Location.equal wf1 wf1);
  Alcotest.(check bool)
    "whole_file slice is None" true
    (Option.is_none (Location.slice wf1));
  Alcotest.(check int) "whole_file compare equal" 0 (Location.compare wf1 wf1);
  Alcotest.(check bool)
    "span compare by start" true
    (Location.compare loc1 loc4 < 0);
  Alcotest.(check bool)
    "location of_json whole_file" true
    (match Location.of_json (Location.to_json wf1) with
    | Ok decoded -> Location.equal wf1 decoded
    | Error _ -> false);
  Alcotest.(check bool)
    "location of_json span" true
    (match Location.of_json (Location.to_json loc1) with
    | Ok decoded -> Location.equal loc1 decoded
    | Error _ -> false);
  Alcotest.(check bool) "whole_file vs span" false (Location.equal wf1 loc1);
  Alcotest.(check bool) "span vs whole_file" false (Location.equal loc1 wf1);
  Alcotest.(check bool)
    "with/without slice equal" true (Location.equal loc1 loc2);
  Alcotest.(check bool) "whole_file < span" true (Location.compare wf1 loc1 < 0);
  Alcotest.(check bool) "span > whole_file" true (Location.compare loc1 wf1 > 0);
  Alcotest.(check bool) "whole_file compare" true (Location.compare wf1 wf2 < 0);
  Alcotest.(check bool) "span compare" true (Location.compare loc1 loc3 < 0);
  Alcotest.(check bool)
    "slice present" true
    (Option.equal equal_slice (Location.slice loc2)
       (Some { Text.from = 0; to_ = 2 }));
  Alcotest.(check bool)
    "slice absent" true
    (Option.is_none (Location.slice loc1));
  Alcotest.(check bool)
    "bad line 0" true
    (match
       Location.of_positions p1 ~start:{ line = 0; column = 1 } ~after:s2
     with
    | Error Location.Invalid_position -> true
    | _ -> false);
  Alcotest.(check bool)
    "bad col > max_integer" true
    (match
       Location.of_positions p1
         ~start:{ line = 1; column = Json.max_integer + 1 }
         ~after:{ line = 2; column = 1 }
     with
    | Error Location.Invalid_position -> true
    | _ -> false);
  let max_pos = { Lines.line = Json.max_integer; column = Json.max_integer } in
  let loc_max = ok (Location.of_positions p1 ~start:max_pos ~after:max_pos) in
  Alcotest.(check bool)
    "max_integer and empty span round-trip JSON" true
    (match Location.of_json (Location.to_json loc_max) with
    | Ok decoded -> Location.equal loc_max decoded
    | Error _ -> false);
  Alcotest.(check bool)
    "inverted" true
    (match Location.of_positions p1 ~start:s3 ~after:s1 with
    | Error Location.Inverted_positions -> true
    | _ -> false)

let mark_case_gen =
  Gen.(
    text_with_endings_gen >>= fun t ->
    let n = List.length t in
    map
      (fun (s, m) -> (t, s, m))
      (pair
         (option (pair (int_range 0 n) (int_range 0 n)))
         (pair (int_range (-1) (n + 1)) (int_range (-1) (n + 1)))))

let print_mark_case (t, s, (mf, mt)) =
  Printf.sprintf "%s; loc %s; mark %d to %d" (M.print t)
    (match s with None -> "-" | Some (f, u) -> Printf.sprintf "%d to %d" f u)
    mf mt

let mark_error_name = function
  | Mark.No_span -> "No_span"
  | Mark.No_line -> "No_line"
  | Mark.Invalid_location _ -> "Invalid_location"
  | Mark.Outside -> "Outside"

(* @verifies findings#give-finding-parts@r1
   Verifies that Mark.make accepts a mark only when the marked location has a
   span starting on a line and both mark boundaries stay within the marked
   location's span and that start line. *)
let marks_lie_in_the_location_and_its_start_line =
  property ~count:2000
    ~name:"Mark.make accepts only marks inside the location and its start line"
    ~print:print_mark_case mark_case_gen (fun (t, loc_run, (mf, mt)) ->
      let lines = Lines.of_text (M.to_text t) in
      let path = path_of "a.md" in
      let loc =
        match loc_run with
        | None -> Ok (Location.whole_file path)
        | Some (from, to_) -> Location.of_slice path lines { from; to_ }
      in
      match loc with
      | Error _ -> true
      | Ok loc -> (
          let note = message "here" in
          let mark_slice = { Text.from = mf; to_ = mt } in
          let have = Mark.make loc lines mark_slice note in
          let expected =
            match loc_run with
            | None -> Error "No_span"
            | Some (sf, st) -> (
                match M.line_of_boundary t sf with
                | None -> Error "No_line"
                | Some (ls, le) -> (
                    match Location.of_slice path lines mark_slice with
                    | Error _ -> Error "Invalid_location"
                    | Ok _ ->
                        if sf <= mf && mt <= st && ls <= mf && mt <= le then
                          Ok ()
                        else Error "Outside"))
          in
          match (have, expected) with
          | Ok mark, Ok () -> (
              Location.equal (Mark.marked mark) loc
              && Option.equal equal_slice
                   (Location.slice (Mark.location mark))
                   (Some mark_slice)
              && Location.equal (Mark.location mark)
                   (ok (Location.of_slice path lines mark_slice))
              && Message.equal (Mark.message mark) note
              &&
              match
                (Location.positions loc, Location.positions (Mark.location mark))
              with
              | Some (ls, la), Some (ms, ma) -> (
                  let pos_loc =
                    ok (Location.of_positions path ~start:ls ~after:la)
                  in
                  let from_pos_loc =
                    ok (Location.from_positions path lines ~start:ls ~after:la)
                  in
                  match
                    ( Mark.make pos_loc lines mark_slice note,
                      Mark.make from_pos_loc lines mark_slice note )
                  with
                  | Ok mark_from_pos, Ok mark_from_resolved -> (
                      Mark.equal mark mark_from_pos
                      && Mark.equal mark mark_from_resolved
                      &&
                      match
                        Mark.of_positions pos_loc ~start:ms ~after:ma note
                      with
                      | Ok mark_pos -> Mark.equal mark mark_pos
                      | Error _ -> false)
                  | _ -> false)
              | _ -> false)
          | Error (Mark.Invalid_location err), Error "Invalid_location" -> (
              match Location.of_slice path lines mark_slice with
              | Error e -> e = err
              | Ok _ -> false)
          | Error error, Error want -> mark_error_name error = want
          | _ -> false))

let mark_soundness_case_gen =
  let open Gen in
  let* t1 = text_with_endings_gen in
  let* same_text = bool in
  let* t2_other = text_with_endings_gen in
  let t2 = if same_text then t1 else t2_other in
  let n1 = List.length t1 in
  let n2 = List.length t2 in
  let* ctor = int_range 0 2 in
  let* sf = int_range 0 n1 in
  let* st = int_range 0 n1 in
  let* l1 = int_range 1 5 in
  let* c1 = int_range 1 6 in
  let* l2 = int_range 1 5 in
  let* c2 = int_range 1 6 in
  let* mf = int_range 0 n2 in
  let* mt = int_range 0 n2 in
  let* ml1 = int_range 1 5 in
  let* mc1 = int_range 1 6 in
  let* ml2 = int_range 1 5 in
  let* mc2 = int_range 1 6 in
  let* use_mark_positions = bool in
  return
    ( t1,
      t2,
      ctor,
      (sf, st),
      ({ Lines.line = l1; column = c1 }, { Lines.line = l2; column = c2 }),
      (mf, mt),
      ({ Lines.line = ml1; column = mc1 }, { Lines.line = ml2; column = mc2 }),
      use_mark_positions )

let finding_with_mark_round_trips_json =
  property ~count:2000
    ~name:
      "every accepted finding built through any Location and Mark constructor \
       round-trips JSON"
    ~print:(fun (t1, t2, ctor, (sf, st), _, (mf, mt), _, use_pos) ->
      Printf.sprintf "t1=%s t2=%s ctor=%d loc=(%d,%d) mark=(%d,%d) pos=%b"
        (M.print t1) (M.print t2) ctor sf st mf mt use_pos)
    mark_soundness_case_gen
    (fun (t1, t2, ctor, (sf, st), (ps, pa), (mf, mt), (ms, ma), use_pos) ->
      let lines1 = Lines.of_text (M.to_text t1) in
      let lines2 = Lines.of_text (M.to_text t2) in
      let path = path_of "a.md" in
      let loc_res =
        match ctor with
        | 0 -> Location.of_slice path lines1 { Text.from = sf; to_ = st }
        | 1 -> Location.from_positions path lines1 ~start:ps ~after:pa
        | _ -> Location.of_positions path ~start:ps ~after:pa
      in
      match loc_res with
      | Error _ -> true
      | Ok loc -> (
          let mark_res =
            if use_pos then
              Mark.of_positions loc ~start:ms ~after:ma (message "mark")
            else
              Mark.make loc lines2 { Text.from = mf; to_ = mt } (message "mark")
          in
          match mark_res with
          | Error _ -> true
          | Ok m -> (
              match
                Finding_parts.make
                  ~tree:(Some (slot "head"))
                  ~class_slug:(class_slug "no-test") ~subject:(subject "s")
                  ~message:(message "m") ~location:(Some loc) ~mark:(Some m)
                  ~related:[] ~ackable:true
              with
              | Error _ -> true
              | Ok f -> (
                  let json = Finding_parts.to_json f in
                  match Finding_parts.of_json json with
                  | Ok decoded ->
                      Finding_parts.equal f decoded
                      && Json.equal json (Finding_parts.to_json decoded)
                  | Error _ -> false))))

let mark_make_rejects_cross_file_lines () =
  let p = path_of "a.md" in
  let msg = message "m" in
  let check_invalid_pos name res =
    Alcotest.(check bool)
      name true
      (match res with
      | Error (Mark.Invalid_location Location.Invalid_position) -> true
      | _ -> false)
  in
  let bom_lines = Lines.of_text (text_of "\xef\xbb\xbfabcdef") in
  let plain_lines = Lines.of_text (text_of "abcdef") in
  let bom_loc = ok (Location.of_slice p bom_lines { from = 1; to_ = 3 }) in
  check_invalid_pos "BOM location with plain lines rejected"
    (Mark.make bom_loc plain_lines { from = 2; to_ = 3 } msg);
  let bom_lf = Lines.of_text (text_of "\xef\xbb\xbfab\ncd") in
  let crlf = Lines.of_text (text_of "ab\r\ncd") in
  let lf = Lines.of_text (text_of "ab\ncd") in
  let loc_bom_lf = ok (Location.of_slice p bom_lf { from = 1; to_ = 4 }) in
  let loc_crlf = ok (Location.of_slice p crlf { from = 0; to_ = 4 }) in
  let loc_lf = ok (Location.of_slice p lf { from = 0; to_ = 3 }) in
  check_invalid_pos "stored.from > resolved.from with equal to_"
    (Mark.make loc_bom_lf crlf { from = 0; to_ = 2 } msg);
  check_invalid_pos "stored.from < resolved.from with equal to_"
    (Mark.make loc_crlf bom_lf { from = 1; to_ = 3 } msg);
  check_invalid_pos "equal from with stored.to_ < resolved.to_"
    (Mark.make loc_lf crlf { from = 0; to_ = 2 } msg);
  check_invalid_pos "equal from with stored.to_ > resolved.to_"
    (Mark.make loc_crlf lf { from = 0; to_ = 2 } msg)

let mark_of_positions_and_json () =
  let p = path_of "docs/a.md" in
  let wf = Location.whole_file p in
  let single_line =
    ok
      (Location.of_positions p ~start:{ line = 2; column = 3 }
         ~after:{ line = 2; column = 10 })
  in
  let multi_line =
    ok
      (Location.of_positions p ~start:{ line = 2; column = 3 }
         ~after:{ line = 4; column = 1 })
  in
  let msg = message "at fault" in
  Alcotest.(check bool)
    "whole file rejected" true
    (match
       Mark.of_positions wf ~start:{ line = 1; column = 1 }
         ~after:{ line = 1; column = 2 } msg
     with
    | Error Mark.No_span -> true
    | _ -> false);
  Alcotest.(check bool)
    "inverted mark rejected" true
    (match
       Mark.of_positions single_line ~start:{ line = 2; column = 5 }
         ~after:{ line = 2; column = 4 } msg
     with
    | Error (Mark.Invalid_location Location.Inverted_positions) -> true
    | _ -> false);
  Alcotest.(check bool)
    "wrong start line rejected" true
    (match
       Mark.of_positions single_line ~start:{ line = 1; column = 3 }
         ~after:{ line = 2; column = 5 } msg
     with
    | Error Mark.Outside -> true
    | _ -> false);
  Alcotest.(check bool)
    "wrong after line rejected" true
    (match
       Mark.of_positions multi_line ~start:{ line = 2; column = 3 }
         ~after:{ line = 3; column = 1 } msg
     with
    | Error Mark.Outside -> true
    | _ -> false);
  Alcotest.(check bool)
    "before start column rejected" true
    (match
       Mark.of_positions single_line ~start:{ line = 2; column = 2 }
         ~after:{ line = 2; column = 5 } msg
     with
    | Error Mark.Outside -> true
    | _ -> false);
  Alcotest.(check bool)
    "past single-line after column rejected" true
    (match
       Mark.of_positions single_line ~start:{ line = 2; column = 4 }
         ~after:{ line = 2; column = 11 } msg
     with
    | Error Mark.Outside -> true
    | _ -> false);
  let m_multi =
    ok
      (Mark.of_positions multi_line ~start:{ line = 2; column = 5 }
         ~after:{ line = 2; column = 99 } msg)
  in
  Alcotest.(check bool)
    "mark json round-trip" true
    (match Mark.of_json multi_line (Mark.to_json m_multi) with
    | Ok decoded -> Mark.equal m_multi decoded
    | Error _ -> false);
  Alcotest.(check bool)
    "mark json rejected for whole-file" true
    (Result.is_error (Mark.of_json wf (Mark.to_json m_multi)));
  Alcotest.(check bool)
    "mark json rejected outside single line" true
    (Result.is_error (Mark.of_json single_line (Mark.to_json m_multi)));
  Alcotest.(check bool)
    "mark json rejected empty message" true
    (Result.is_error
       (Mark.of_json multi_line
          (some
             (Json.read_json_text
                {|{"message":"","span":{"after":{"column":4,"line":2},"start":{"column":3,"line":2}}}|}))));
  let short_lines = Lines.of_text (text_of "ab\ncd") in
  let out_of_range =
    ok
      (Location.of_positions p ~start:{ line = 1; column = 99 }
         ~after:{ line = 1; column = 100 })
  in
  Alcotest.(check bool)
    "mark make with position-only location outside lines rejected" true
    (match Mark.make out_of_range short_lines { from = 0; to_ = 1 } msg with
    | Error (Mark.Invalid_location Location.Invalid_position) -> true
    | _ -> false)

let mark_equal_cases () =
  let lines = Lines.of_text (text_of "abc\ndef") in
  let loc1 =
    ok (Location.of_slice (path_of "a.md") lines { from = 0; to_ = 3 })
  in
  let loc2 =
    ok (Location.of_slice (path_of "a.md") lines { from = 0; to_ = 2 })
  in
  let m = ok (Mark.make loc1 lines { from = 1; to_ = 2 } (message "fault")) in
  Alcotest.(check bool)
    "same mark" true
    (Mark.equal m
       (ok (Mark.make loc1 lines { from = 1; to_ = 2 } (message "fault"))));
  Alcotest.(check bool)
    "other span" false
    (Mark.equal m
       (ok (Mark.make loc1 lines { from = 0; to_ = 2 } (message "fault"))));
  Alcotest.(check bool)
    "other marked location" false
    (Mark.equal m
       (ok (Mark.make loc2 lines { from = 1; to_ = 2 } (message "fault"))));
  Alcotest.(check bool)
    "other message" false
    (Mark.equal m
       (ok (Mark.make loc1 lines { from = 1; to_ = 2 } (message "other"))))

let content_lines = Lines.of_text (text_of "abc\ndef")
let head_slot = slot "head"
let base_slot = slot "base"

let loc_a from to_ =
  ok (Location.of_slice (path_of "a.md") content_lines { from; to_ })

let mark_a loc from to_ =
  ok (Mark.make loc content_lines { from; to_ } (message "at fault"))

type choice = { tree : int; location : int; mark : int; ackable : bool }

let choice_gen =
  Gen.map
    (fun ((tree, location), (mark, ackable)) ->
      { tree; location; mark; ackable })
    Gen.(
      pair (pair (int_range 0 1) (int_range 0 2)) (pair (int_range 0 2) bool))

let print_choice c =
  Printf.sprintf "tree %d location %d mark %d ackable %b" c.tree c.location
    c.mark c.ackable

let location_of_choice c =
  match c.location with
  | 0 -> None
  | 1 -> Some (loc_a 0 3)
  | _ -> Some (Location.whole_file (path_of "a.md"))

let mark_of_choice c =
  match c.mark with
  | 0 -> None
  | 1 -> Some (mark_a (loc_a 0 3) 1 2)
  | _ -> Some (mark_a (loc_a 0 2) 1 2)

let related_pool =
  [|
    Related_message.make (message "declared here") None;
    Related_message.make (message "declared here") (Some (head_slot, loc_a 0 3));
    Related_message.make (message "declared here") (Some (base_slot, loc_a 0 3));
    Related_message.make (message "used here") None;
    Related_message.make (message "\xee\x80\x80") None;
    Related_message.make (message "\xf0\x9f\x98\x80") None;
  |]

let build ?(related = []) c =
  Finding_parts.make
    ~tree:(if c.tree = 1 then Some head_slot else None)
    ~class_slug:(class_slug "no-test")
    ~subject:(subject "billing#due-date")
    ~message:(message "no test cites this requirement")
    ~location:(location_of_choice c) ~mark:(mark_of_choice c)
    ~related:(List.map (fun index -> related_pool.(index)) related)
    ~ackable:c.ackable

let parts_error_name = function
  | Finding_parts.Location_without_tree -> "Location_without_tree"
  | Finding_parts.Mark_of_other_location -> "Mark_of_other_location"

let expected_parts c =
  if c.location <> 0 && c.tree = 0 then Error "Location_without_tree"
  else if c.mark <> 0 && (c.location <> 1 || c.mark = 2) then
    Error "Mark_of_other_location"
  else Ok ()

(* @verifies findings#give-finding-parts@r1
   For each combination of tree, location, mark, and ackable, verifies that
   Finding_parts.make enforces tree/location/mark invariants and returns each
   part through its accessor (and None when absent). *)
let findings_have_their_parts_and_no_other =
  property ~count:1000
    ~name:"Finding_parts.make enforces invariants and returns exact parts"
    ~print:print_choice choice_gen (fun c ->
      match (build c, expected_parts c) with
      | Error err, Error want -> parts_error_name err = want
      | Ok finding, Ok () ->
          Option.equal Slot_name.equal
            (Finding_parts.tree finding)
            (if c.tree = 1 then Some head_slot else None)
          && Class_slug.equal
               (Finding_parts.class_slug finding)
               (class_slug "no-test")
          && Subject.equal
               (Finding_parts.subject finding)
               (subject "billing#due-date")
          && Finding_id.equal (Finding_parts.id finding)
               (Finding_id.make (class_slug "no-test")
                  (subject "billing#due-date"))
          && Message.equal
               (Finding_parts.message finding)
               (message "no test cites this requirement")
          && Option.equal Location.equal
               (Finding_parts.location finding)
               (location_of_choice c)
          && Option.equal Mark.equal
               (Finding_parts.mark finding)
               (mark_of_choice c)
          && List.is_empty (Finding_parts.related finding)
          && Bool.equal (Finding_parts.ackable finding) c.ackable
          && (c.tree = 1 || Option.is_none (Finding_parts.location finding))
          && (c.location = 1 || Option.is_none (Finding_parts.mark finding))
      | _ -> false)

let valid_choice = { tree = 1; location = 1; mark = 1; ackable = true }

let related_messages_are_canonical_set =
  property ~count:500
    ~name:"related messages are deduplicated and sorted by compare_canonical"
    ~print:(fun indexes -> String.concat " " (List.map string_of_int indexes))
    (Gen.list_size (Gen.int_range 0 8) (Gen.int_range 0 5))
    (fun indexes ->
      let finding = ok (build ~related:indexes valid_choice) in
      let reversed = ok (build ~related:(List.rev indexes) valid_choice) in
      let given = Finding_parts.related finding in
      let rec strictly_canonical = function
        | [] | [ _ ] -> true
        | a :: (b :: _ as rest) ->
            Json.compare_canonical
              (Related_message.to_json a)
              (Related_message.to_json b)
            < 0
            && strictly_canonical rest
      in
      strictly_canonical given
      && Finding_parts.equal finding reversed
      && List.for_all
           (fun index ->
             List.exists (Related_message.equal related_pool.(index)) given)
           indexes
      && List.for_all
           (fun item ->
             List.exists
               (fun index -> Related_message.equal related_pool.(index) item)
               indexes)
           given)

let related_message_code_point_order_and_json () =
  let u_e000 = related_pool.(4) in
  let u_1f600 = related_pool.(5) in
  Alcotest.(check bool)
    "U+E000 sorts before U+1F600 in canonical code point order" true
    (Related_message.compare u_e000 u_1f600 < 0);
  Alcotest.(check bool)
    "message accessor" true
    (Message.equal
       (Related_message.message related_pool.(3))
       (message "used here"));
  Alcotest.(check bool)
    "place accessor none" true
    (Option.is_none (Related_message.place related_pool.(0)));
  Alcotest.(check bool)
    "place accessor some" true
    (Option.is_some (Related_message.place related_pool.(1)));
  Alcotest.(check bool)
    "same message, different place" false
    (Related_message.equal related_pool.(0) related_pool.(1));
  Alcotest.(check bool)
    "different message, same place" false
    (Related_message.equal related_pool.(0) related_pool.(3));
  Alcotest.(check bool)
    "same message, same location, different tree" false
    (Related_message.equal related_pool.(1) related_pool.(2));
  Alcotest.(check bool)
    "same message, same tree, different location" false
    (Related_message.equal related_pool.(1)
       (Related_message.make (message "declared here")
          (Some (head_slot, loc_a 0 2))));
  Array.iter
    (fun rm ->
      Alcotest.(check bool)
        "related json round-trip" true
        (match Related_message.of_json (Related_message.to_json rm) with
        | Ok decoded -> Related_message.equal rm decoded
        | Error _ -> false))
    related_pool;
  let decode_str s = Related_message.of_json (some (Json.read_json_text s)) in
  Alcotest.(check bool)
    "tree without location rejected" true
    (Result.is_error (decode_str {|{"message":"hi","tree":"head"}|}));
  Alcotest.(check bool)
    "location without tree rejected" true
    (Result.is_error
       (decode_str {|{"location":{"path":"a.md"},"message":"hi"}|}));
  Alcotest.(check bool)
    "extra key rejected" true
    (Result.is_error (decode_str {|{"extra":1,"message":"hi"}|}));
  Alcotest.(check bool)
    "invalid slot rejected" true
    (Result.is_error
       (decode_str
          {|{"location":{"path":"a.md"},"message":"hi","tree":"bad/slot"}|}));
  Alcotest.(check bool)
    "invalid message rejected" true
    (Result.is_error (decode_str {|{"message":""}|}))

let finding_gen =
  let open Gen in
  let* has_tree = bool in
  let* tree_s = slot_name_gen in
  let* cls = class_slug_gen in
  let* subj = subject_gen in
  let* msg = message_gen in
  let* loc_kind = int_range 0 2 in
  let* has_mark = bool in
  let* rel_idx = list_size (int_range 0 5) (int_range 0 5) in
  let* ackable = bool in
  let tree = if has_tree then Some (slot tree_s) else None in
  let location =
    if not has_tree then None
    else
      match loc_kind with
      | 0 -> None
      | 1 -> Some (Location.whole_file (path_of "a.md"))
      | _ -> Some (loc_a 0 3)
  in
  let mark =
    match (location, has_mark) with
    | Some (Location.Span _ as loc), true -> Some (mark_a loc 1 2)
    | _ -> None
  in
  let related = List.map (fun i -> related_pool.(i)) rel_idx in
  return
    (ok
       (Finding_parts.make ~tree ~class_slug:(class_slug cls)
          ~subject:(subject subj) ~message:(message msg) ~location ~mark
          ~related ~ackable))

let finding_json_round_trip =
  property ~count:1000
    ~name:"Finding_parts.to_json and of_json round-trip every valid finding"
    ~print:(fun f -> Json.canonical_byte_sequence (Finding_parts.to_json f))
    finding_gen
    (fun finding ->
      let json = Finding_parts.to_json finding in
      let bytes = Json.canonical_byte_sequence json in
      match Json.read bytes with
      | None -> false
      | Some parsed -> (
          match Finding_parts.of_json parsed with
          | Ok decoded ->
              Finding_parts.equal finding decoded
              && Json.equal json (Finding_parts.to_json decoded)
          | Error _ -> false))

let finding_parts_equal_compares_every_part () =
  let f = ok (build ~related:[ 0; 1 ] valid_choice) in
  let check name want other =
    Alcotest.(check bool) name want (Finding_parts.equal f (ok other))
  in
  check "identical parts" true (build ~related:[ 1; 0 ] valid_choice);
  check "different ackable" false
    (build ~related:[ 0; 1 ] { valid_choice with ackable = false });
  check "different mark" false
    (build ~related:[ 0; 1 ] { valid_choice with mark = 0 });
  let f_no_mark = ok (build ~related:[ 0; 1 ] { valid_choice with mark = 0 }) in
  Alcotest.(check bool)
    "different location only" false
    (Finding_parts.equal f_no_mark
       (ok
          (build ~related:[ 0; 1 ] { valid_choice with location = 2; mark = 0 })));
  check "different related" false (build ~related:[ 0; 3 ] valid_choice);
  check "different message" false
    (Finding_parts.make ~tree:(Some head_slot)
       ~class_slug:(class_slug "no-test")
       ~subject:(subject "billing#due-date")
       ~message:(message "other")
       ~location:(location_of_choice valid_choice)
       ~mark:(mark_of_choice valid_choice)
       ~related:[ related_pool.(0); related_pool.(1) ]
       ~ackable:true);
  check "different id" false
    (Finding_parts.make ~tree:(Some head_slot)
       ~class_slug:(class_slug "old-word")
       ~subject:(subject "billing#due-date")
       ~message:(message "no test cites this requirement")
       ~location:(location_of_choice valid_choice)
       ~mark:(mark_of_choice valid_choice)
       ~related:[ related_pool.(0); related_pool.(1) ]
       ~ackable:true);
  check "different tree" false
    (Finding_parts.make ~tree:(Some base_slot)
       ~class_slug:(class_slug "no-test")
       ~subject:(subject "billing#due-date")
       ~message:(message "no test cites this requirement")
       ~location:(location_of_choice valid_choice)
       ~mark:(mark_of_choice valid_choice)
       ~related:[ related_pool.(0); related_pool.(1) ]
       ~ackable:true)

let finding_json_decodes_literal_canonical_record () =
  let literal =
    {|{"ackable":true,"class":"billing/late-fee","location":{"path":"docs/a.md","span":{"after":{"column":5,"line":2},"start":{"column":2,"line":1}}},"mark":{"message":"bad token","span":{"after":{"column":4,"line":1},"start":{"column":2,"line":1}}},"message":"missing late fee","related":[{"location":{"path":"docs/b.md","span":{"after":{"column":3,"line":1},"start":{"column":1,"line":1}}},"message":"declared here","tree":"base"},{"message":"see policy"}],"subject":"billing#due-date","tree":"head"}|}
  in
  let parsed =
    match Json.read literal with
    | Some value -> value
    | None -> Alcotest.fail "literal record must be canonical JSON"
  in
  let finding =
    match Finding_parts.of_json parsed with
    | Ok f -> f
    | Error _ -> Alcotest.fail "literal finding record must decode"
  in
  Alcotest.(check bool)
    "tree" true
    (Option.equal Slot_name.equal (Finding_parts.tree finding) (Some head_slot));
  Alcotest.(check bool)
    "class" true
    (Class_slug.equal
       (Finding_parts.class_slug finding)
       (class_slug "billing/late-fee"));
  Alcotest.(check bool)
    "subject" true
    (Subject.equal (Finding_parts.subject finding) (subject "billing#due-date"));
  Alcotest.(check bool)
    "id" true
    (Finding_id.equal (Finding_parts.id finding)
       (Finding_id.make
          (class_slug "billing/late-fee")
          (subject "billing#due-date")));
  Alcotest.(check bool)
    "message" true
    (Message.equal (Finding_parts.message finding) (message "missing late fee"));
  Alcotest.(check bool) "ackable" true (Finding_parts.ackable finding);
  let loc =
    match Finding_parts.location finding with
    | Some loc -> loc
    | None -> Alcotest.fail "expected location"
  in
  Alcotest.(check bool)
    "location path" true
    (Path.equal (Location.path loc) (path_of "docs/a.md"));
  Alcotest.(check bool)
    "location slice absent" true
    (Option.is_none (Location.slice loc));
  Alcotest.(check bool)
    "location positions" true
    (Location.positions loc
    = Some ({ Lines.line = 1; column = 2 }, { Lines.line = 2; column = 5 }));
  let m =
    match Finding_parts.mark finding with
    | Some m -> m
    | None -> Alcotest.fail "expected mark"
  in
  Alcotest.(check bool)
    "mark marked location" true
    (Location.equal (Mark.marked m) loc);
  Alcotest.(check bool)
    "mark message" true
    (Message.equal (Mark.message m) (message "bad token"));
  Alcotest.(check bool)
    "mark positions" true
    (Location.positions (Mark.location m)
    = Some ({ Lines.line = 1; column = 2 }, { Lines.line = 1; column = 4 }));
  (match Finding_parts.related finding with
  | [ r1; r2 ] ->
      Alcotest.(check bool)
        "related 1 message" true
        (Message.equal (Related_message.message r1) (message "declared here"));
      (match Related_message.place r1 with
      | Some (t1, l1) ->
          Alcotest.(check bool)
            "related 1 tree" true
            (Slot_name.equal t1 base_slot);
          Alcotest.(check bool)
            "related 1 path" true
            (Path.equal (Location.path l1) (path_of "docs/b.md"));
          Alcotest.(check bool)
            "related 1 positions" true
            (Location.positions l1
            = Some
                ({ Lines.line = 1; column = 1 }, { Lines.line = 1; column = 3 })
            )
      | None -> Alcotest.fail "expected place on first related element");
      Alcotest.(check bool)
        "related 2 message" true
        (Message.equal (Related_message.message r2) (message "see policy"));
      Alcotest.(check bool)
        "related 2 place absent" true
        (Option.is_none (Related_message.place r2))
  | _ -> Alcotest.fail "expected two related elements");
  Alcotest.(check string)
    "re-encoded canonical bytes match literal" literal
    (Json.canonical_byte_sequence (Finding_parts.to_json finding))

let finding_json_rejects_invalid_records () =
  let decode_str s = Finding_parts.of_json (some (Json.read_json_text s)) in
  let bad_cases =
    [
      ( "extra key",
        {|{"ackable":true,"class":"no-test","extra":1,"message":"m","related":[],"subject":"s"}|}
      );
      ( "missing related",
        {|{"ackable":true,"class":"no-test","message":"m","subject":"s"}|} );
      ( "missing ackable",
        {|{"class":"no-test","message":"m","related":[],"subject":"s"}|} );
      ( "non-boolean ackable",
        {|{"ackable":"true","class":"no-test","message":"m","related":[],"subject":"s"}|}
      );
      ( "reserved sinter class",
        {|{"ackable":true,"class":"sinter/bad","message":"m","related":[],"subject":"s"}|}
      );
      ( "invalid subject",
        {|{"ackable":true,"class":"no-test","message":"m","related":[],"subject":" s"}|}
      );
      ( "invalid message",
        {|{"ackable":true,"class":"no-test","message":"a\nb","related":[],"subject":"s"}|}
      );
      ( "invalid tree",
        {|{"ackable":true,"class":"no-test","message":"m","related":[],"subject":"s","tree":"a/b"}|}
      );
      ( "location without tree",
        {|{"ackable":true,"class":"no-test","location":{"path":"a.md"},"message":"m","related":[],"subject":"s"}|}
      );
      ( "mark without location",
        {|{"ackable":true,"class":"no-test","mark":{"message":"x","span":{"after":{"column":2,"line":1},"start":{"column":1,"line":1}}},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
      ( "mark on whole-file location",
        {|{"ackable":true,"class":"no-test","location":{"path":"a.md"},"mark":{"message":"x","span":{"after":{"column":2,"line":1},"start":{"column":1,"line":1}}},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
      ( "mark outside location",
        {|{"ackable":true,"class":"no-test","location":{"path":"a.md","span":{"after":{"column":3,"line":1},"start":{"column":2,"line":1}}},"mark":{"message":"x","span":{"after":{"column":4,"line":1},"start":{"column":2,"line":1}}},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
      ( "extra member inside mark",
        {|{"ackable":true,"class":"no-test","location":{"path":"a.md","span":{"after":{"column":3,"line":1},"start":{"column":1,"line":1}}},"mark":{"extra":1,"message":"x","span":{"after":{"column":2,"line":1},"start":{"column":1,"line":1}}},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
      ( "extra member inside position",
        {|{"ackable":true,"class":"no-test","location":{"path":"a.md","span":{"after":{"column":3,"line":1},"start":{"column":1,"extra":1,"line":1}}},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
      ( "extra member inside related element",
        {|{"ackable":true,"class":"no-test","message":"m","related":[{"extra":1,"message":"a"}],"subject":"s"}|}
      );
      ( "unsorted related",
        {|{"ackable":true,"class":"no-test","message":"m","related":[{"message":"b"},{"message":"a"}],"subject":"s"}|}
      );
      ( "duplicate related",
        {|{"ackable":true,"class":"no-test","message":"m","related":[{"message":"a"},{"message":"a"}],"subject":"s"}|}
      );
      ( "invalid location path",
        {|{"ackable":true,"class":"no-test","location":{"path":"../a.md"},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
      ( "inverted location span",
        {|{"ackable":true,"class":"no-test","location":{"path":"a.md","span":{"after":{"column":1,"line":1},"start":{"column":2,"line":1}}},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
      ( "zero line in span",
        {|{"ackable":true,"class":"no-test","location":{"path":"a.md","span":{"after":{"column":1,"line":1},"start":{"column":1,"line":0}}},"message":"m","related":[],"subject":"s","tree":"head"}|}
      );
    ]
  in
  List.iter
    (fun (name, raw) ->
      Alcotest.(check bool) name true (Result.is_error (decode_str raw)))
    bad_cases

type pick = { id : int; scope : int; words : int; ack : bool; loc_mark : int }

let pick_gen =
  Gen.map
    (fun (((id, scope), (words, ack)), loc_mark) ->
      { id; scope; words; ack; loc_mark })
    Gen.(
      pair
        (pair
           (pair (int_range 0 1) (int_range 0 2))
           (pair (int_range 0 1) bool))
        (int_range 0 4))

let finding_of pick =
  let tree =
    match pick.scope with
    | 0 -> None
    | 1 -> Some head_slot
    | _ -> Some base_slot
  in
  let location, mark =
    if pick.scope = 0 then (None, None)
    else
      match pick.loc_mark with
      | 0 -> (None, None)
      | 1 -> (Some (loc_a 0 3), None)
      | 2 -> (Some (loc_a 0 2), None)
      | 3 -> (Some (loc_a 0 3), Some (mark_a (loc_a 0 3) 1 2))
      | _ -> (Some (loc_a 0 3), Some (mark_a (loc_a 0 3) 0 2))
  in
  ok
    (Finding_parts.make ~tree ~class_slug:(class_slug "no-test")
       ~subject:(subject (if pick.id = 0 then "a" else "b"))
       ~message:(message (if pick.words = 0 then "one" else "two"))
       ~location ~mark ~related:[] ~ackable:pick.ack)

let print_pick p =
  Printf.sprintf "id %d scope %d words %d ack %b loc_mark %d" p.id p.scope
    p.words p.ack p.loc_mark

(* @verifies findings#give-consistent-findings@r1
   Findings with the same identity and scope (both of no tree, or both of the
   same tree slot) must agree on every part; Finding_set.add rejects any
   disagreement and deduplicates identical findings. *)
let finding_sets_hold_one_set_of_parts =
  property ~count:1000
    ~name:"Finding_set holds at most one consistent finding per ID and scope"
    ~print:(fun picks -> String.concat "; " (List.map print_pick picks))
    (Gen.list_size (Gen.int_range 0 6) pick_gen)
    (fun picks ->
      let rec go set kept = function
        | [] ->
            let elements = Finding_set.elements set in
            List.length elements = List.length kept
            && List.for_all2
                 (fun element pick ->
                   Finding_parts.equal element (finding_of pick))
                 elements (List.rev kept)
            && List.for_all
                 (fun pick ->
                   Option.equal Finding_parts.equal
                     (Finding_set.find set
                        (Finding_parts.tree (finding_of pick))
                        (Finding_parts.id (finding_of pick)))
                     (Some (finding_of pick)))
                 kept
        | pick :: rest -> (
            let same =
              List.find_opt
                (fun other -> other.id = pick.id && other.scope = pick.scope)
                kept
            in
            match (Finding_set.add (finding_of pick) set, same) with
            | Ok set, None -> go set (pick :: kept) rest
            | Ok set, Some other ->
                Finding_parts.equal (finding_of other) (finding_of pick)
                && go set kept rest
            | Error (Finding_set.Conflict found), Some other ->
                (not (Finding_parts.equal (finding_of other) (finding_of pick)))
                && Finding_parts.equal found (finding_of other)
            | Error _, None -> false)
      in
      go Finding_set.empty [] picks)

let find_gives_no_finding_of_another_scope () =
  let f =
    finding_of { id = 0; scope = 1; words = 0; ack = true; loc_mark = 0 }
  in
  let set = ok (Finding_set.add f Finding_set.empty) in
  let id = Finding_parts.id f in
  let other_id =
    Finding_parts.id
      (finding_of { id = 1; scope = 1; words = 0; ack = true; loc_mark = 0 })
  in
  Alcotest.(check bool)
    "no tree" true
    (Option.is_none (Finding_set.find set None id));
  Alcotest.(check bool)
    "another tree" true
    (Option.is_none (Finding_set.find set (Some base_slot) id));
  Alcotest.(check bool)
    "another id" true
    (Option.is_none (Finding_set.find set (Some head_slot) other_id));
  Alcotest.(check bool)
    "same tree" true
    (Option.is_some (Finding_set.find set (Some head_slot) id));
  Alcotest.(check int)
    "the empty set" 0
    (List.length (Finding_set.elements Finding_set.empty));
  let f_loc1 =
    finding_of { id = 0; scope = 1; words = 0; ack = true; loc_mark = 1 }
  in
  let f_loc2 =
    finding_of { id = 0; scope = 1; words = 0; ack = true; loc_mark = 2 }
  in
  let f_mark1 =
    finding_of { id = 0; scope = 1; words = 0; ack = true; loc_mark = 3 }
  in
  let f_mark2 =
    finding_of { id = 0; scope = 1; words = 0; ack = true; loc_mark = 4 }
  in
  let check_conflict name a b =
    let s = ok (Finding_set.add a Finding_set.empty) in
    Alcotest.(check bool)
      name true
      (match Finding_set.add b s with
      | Error (Finding_set.Conflict found) -> Finding_parts.equal found a
      | Ok _ -> false)
  in
  check_conflict "conflict differing only in location presence" f f_loc1;
  check_conflict "conflict differing only in location span" f_loc1 f_loc2;
  check_conflict "conflict differing only in mark presence" f_loc1 f_mark1;
  check_conflict "conflict differing only in mark span" f_mark1 f_mark2

let vector_groups = [ finding_id_vectors; location_position_vectors ]

let tests =
  S.tests "findings" vector_groups
  @ [
      S.covers "findings" findings_set vector_groups;
      slot_names_follow_segment;
      Alcotest.test_case "slot name ordering and rejections" `Quick
        slot_name_order_and_invalid;
      class_slugs_follow_ack_class;
      Alcotest.test_case "class slug reserved sinter and namespace" `Quick
        class_slug_reserved_and_order;
      finding_id_is_the_class_and_the_subject;
      finding_ids_compare_and_equal;
      messages_hold_no_line_break;
      message_equal_and_compare;
      subjects_follow_the_production;
      path_finding_subjects_are_identity;
      Alcotest.test_case "subject examples, path-finding subjects, and order"
        `Quick subject_examples_and_order;
      location_of_slice_matches_model;
      location_from_positions_matches_model;
      Alcotest.test_case "location of_positions, ordering, and error cases"
        `Quick location_of_positions_and_compare;
      marks_lie_in_the_location_and_its_start_line;
      finding_with_mark_round_trips_json;
      Alcotest.test_case "mark make rejects cross-file lines mismatch" `Quick
        mark_make_rejects_cross_file_lines;
      Alcotest.test_case "mark of_positions and JSON validation" `Quick
        mark_of_positions_and_json;
      Alcotest.test_case "mark equal compares marked, location, and message"
        `Quick mark_equal_cases;
      findings_have_their_parts_and_no_other;
      related_messages_are_canonical_set;
      Alcotest.test_case
        "related message canonical ordering and JSON validation" `Quick
        related_message_code_point_order_and_json;
      finding_json_round_trip;
      Alcotest.test_case "finding parts equal compares every part" `Quick
        finding_parts_equal_compares_every_part;
      Alcotest.test_case "finding JSON decodes literal canonical record" `Quick
        finding_json_decodes_literal_canonical_record;
      Alcotest.test_case "finding JSON rejects invalid finding records" `Quick
        finding_json_rejects_invalid_records;
      finding_sets_hold_one_set_of_parts;
      Alcotest.test_case
        "find gives no finding of another scope or id and conflicts on \
         location or mark"
        `Quick find_gives_no_finding_of_another_scope;
    ]
