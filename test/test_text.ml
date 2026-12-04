(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Gen = QCheck2.Gen

let property ?(count = 300) ~name ~print generator check =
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

let string_of_uchars uchars =
  let buffer = Buffer.create 16 in
  List.iter (Buffer.add_utf_8_uchar buffer) uchars;
  Buffer.contents buffer

let text_of string =
  match Text.decode string with
  | Ok text -> text
  | Error (Text.Invalid_utf_8 { place }) ->
      Alcotest.failf "expected valid UTF-8, invalid at byte %d" place

let text_of_uchars uchars = text_of (string_of_uchars uchars)
let uchars_of_text text = uchars_of_string (Text.encode text)
let string_of_text text = Text.encode text

let hex bytes =
  String.concat ""
    (List.map
       (fun char -> Printf.sprintf "%02x" (Char.code char))
       (List.of_seq (String.to_seq bytes)))

let of_hex digits =
  String.init
    (String.length digits / 2)
    (fun index ->
      Char.chr (int_of_string ("0x" ^ String.sub digits (2 * index) 2)))

let json_string = function
  | `String text -> text
  | other ->
      Alcotest.failf "not a JSON string: %s" (Yojson.Basic.to_string other)

let json_member name = function
  | `Assoc fields -> (
      match List.assoc_opt name fields with
      | Some value -> value
      | None -> Alcotest.failf "no member %s" name)
  | other ->
      Alcotest.failf "not a JSON object: %s" (Yojson.Basic.to_string other)

let json_int value =
  match value with
  | `Int number -> number
  | other ->
      Alcotest.failf "not a JSON number: %s" (Yojson.Basic.to_string other)

let json_slice value : Text.slice =
  {
    from = json_int (json_member "from" value);
    to_ = json_int (json_member "to" value);
  }

let slice_json (slice : Text.slice) =
  `Assoc [ ("from", `Int slice.from); ("to", `Int slice.to_) ]

let position_json (position : Lines.position) =
  `Assoc [ ("column", `Int position.column); ("line", `Int position.line) ]

let text_set = Vectors.read "text"

let give_decode (vector : Vectors.vector) =
  match Text.decode (of_hex (json_string vector.input)) with
  | Ok text ->
      `Assoc
        [
          ("result", `String "valid");
          ("values", `Assoc [ ("text", `String (string_of_text text)) ]);
        ]
  | Error (Text.Invalid_utf_8 _) ->
      `Assoc [ ("result", `String "invalid"); ("values", `Assoc []) ]

let give_encode (vector : Vectors.vector) =
  let text = text_of (json_string vector.input) in
  `Assoc
    [ ("values", `Assoc [ ("encoding", `String (hex (Text.encode text))) ]) ]

let give_lines (vector : Vectors.vector) =
  let text = text_of (json_string vector.input) in
  let slices = Lines.all (Lines.of_text text) in
  let texts =
    List.map
      (fun slice ->
        match Text.sub text slice with
        | Some line -> `String (string_of_text line)
        | None -> `Null)
      slices
  in
  `Assoc
    [
      ( "values",
        `Assoc
          [
            ("slices", `List (List.map slice_json slices));
            ("texts", `List texts);
          ] );
    ]

let give_character_position (vector : Vectors.vector) =
  let text = text_of (json_string (json_member "text" vector.input)) in
  let index = json_int (json_member "index" vector.input) in
  match Lines.character_position (Lines.of_text text) index with
  | Ok position ->
      `Assoc [ ("values", `Assoc [ ("position", position_json position) ]) ]
  | Error Lines.Byte_order_mark -> `Assoc [ ("values", `Assoc []) ]
  | Error Lines.Not_an_index -> `Assoc [ ("values", `String "not an index") ]

let give_span (vector : Vectors.vector) =
  let text = text_of (json_string (json_member "text" vector.input)) in
  let slice = json_slice (json_member "slice" vector.input) in
  match Lines.span (Lines.of_text text) slice with
  | Ok (start, stop) ->
      `Assoc
        [
          ( "values",
            `Assoc
              [ ("end", position_json stop); ("start", position_json start) ] );
        ]
  | Error Lines.Not_a_span -> `Assoc [ ("values", `Assoc []) ]
  | Error Lines.Not_a_slice -> `Assoc [ ("values", `String "not a slice") ]

(* @verifies text#decode-vector@r1
   Passes the byte sequence of each vector in group decode to Text.decode and
   fails when the validity result or decoded text differs from the vector. *)
let decode_vectors =
  Vectors.group text_set ~name:"decode" ~form:"#decode-vector@r1" give_decode

(* @verifies text#encode-vector@r1
   Passes the text of each vector in group encode to Text.encode and fails when
   the UTF-8 byte sequence differs from the vector. *)
let encode_vectors =
  Vectors.group text_set ~name:"encode" ~form:"#encode-vector@r1" give_encode

(* @verifies text#line-vector@r1
   Passes the text of each vector in group lines to Lines.of_text and Lines.all
   and fails when the line slices or line texts differ from the vector. *)
let lines_vectors =
  Vectors.group text_set ~name:"lines" ~form:"#line-vector@r1" give_lines

(* @verifies text#character-position-vector@r1
   Passes the text and 1-based character index of each vector in group
   character-positions to Lines.character_position and fails when the line
   number or column differs from the vector. *)
let character_position_vectors =
  Vectors.group text_set ~name:"character-positions"
    ~form:"#character-position-vector@r1" give_character_position

(* @verifies text#span-vector@r1
   Passes the text and slice of each vector in group spans to Lines.span and
   fails when the start or end position differs from the vector. *)
let span_vectors =
  Vectors.group text_set ~name:"spans" ~form:"#span-vector@r1" give_span

let invalid_place bytes =
  match Text.decode bytes with
  | Ok _ -> None
  | Error (Text.Invalid_utf_8 { place }) -> Some place

let decode_names_the_place_of_the_first_bad_byte () =
  List.iter
    (fun (bytes, place) ->
      Alcotest.(check (option int))
        (Printf.sprintf "the place in %s" (hex bytes))
        (Some place) (invalid_place bytes))
    [
      ("\xff", 1);
      ("a\xc3", 2);
      ("ab\xff", 3);
      ("\xc0\xaf", 1);
      ("a\xed\xa0\x80", 2);
      ("\xe0\x80\xaf", 1);
      ("\xf8\x88\x80\x80\x80", 1);
      ("\xe2\x82", 1);
      ("\xc3\xa9\x80", 3);
      ("\xf4\x90\x80\x80", 1);
    ]

let empty_is_the_text_of_no_characters () =
  Alcotest.(check (option string))
    "the empty slice of the empty text" (Some "")
    (Option.map string_of_text (Text.sub Text.empty { from = 0; to_ = 0 }));
  Alcotest.(check int) "the length" 0 (Text.length Text.empty);
  Alcotest.(check int) "the byte length" 0 (Text.byte_length Text.empty);
  Alcotest.(check bool) "is ascii" true (Text.is_ascii Text.empty);
  Alcotest.(check string) "the encoding" "" (Text.encode Text.empty);
  Alcotest.(check bool)
    "the same text as decode empty" true
    (Text.equal Text.empty (text_of ""))

let is_ascii_and_byte_length_check_utf_8_bytes () =
  let cases =
    [
      ("", true, 0, 0);
      ("abc", true, 3, 3);
      ("\x00\x7f", true, 2, 2);
      ("\xc2\x80", false, 2, 1);
      ("\xc2\x81", false, 2, 1);
      ("a\xc3\xa9b", false, 4, 3);
      ("\xf0\x9f\x98\x80", false, 4, 1);
    ]
  in
  List.iter
    (fun (bytes, ascii, byte_len, char_len) ->
      let t = text_of bytes in
      Alcotest.(check bool)
        (Printf.sprintf "is_ascii %s" (hex bytes))
        ascii (Text.is_ascii t);
      Alcotest.(check int)
        (Printf.sprintf "byte_length %s" (hex bytes))
        byte_len (Text.byte_length t);
      Alcotest.(check int)
        (Printf.sprintf "length %s" (hex bytes))
        char_len (Text.length t))
    cases

let sub_gives_no_text_for_a_pair_that_is_not_a_slice () =
  let text = text_of "abc" in
  List.iter
    (fun (from, to_) ->
      Alcotest.(check bool)
        (Printf.sprintf "no text for %d to %d" from to_)
        true
        (Option.is_none (Text.sub text { from; to_ })))
    [ (-1, 1); (2, 1); (0, 4); (4, 4); (-1, -1) ];
  Alcotest.(check (option string))
    "the text of 1 to 3" (Some "bc")
    (Option.map string_of_text (Text.sub text { from = 1; to_ = 3 }));
  Alcotest.(check (option string))
    "the empty slice at 3" (Some "")
    (Option.map string_of_text (Text.sub text { from = 3; to_ = 3 }))

let equal_and_compare_order_texts_by_code_point () =
  let check_eq name want a b =
    Alcotest.(check bool) name want (Text.equal (text_of a) (text_of b))
  in
  check_eq "one text" true "ab" "ab";
  check_eq "case matters" false "a" "A";
  check_eq "normalization matters" false "\xc3\xa9" "e\xcc\x81";
  check_eq "a longer text" false "ab" "abc";
  check_eq "a byte order mark matters" false "\xef\xbb\xbfa" "a";
  let ordered =
    [
      "";
      "\x00";
      "A";
      "a";
      "ab";
      "\x7f";
      "\xc2\x80";
      "\xdf\xbf";
      "\xe0\xa0\x80";
      "\xed\x9f\xbf";
      "\xee\x80\x80";
      "\xef\xbb\xbf";
      "\xef\xbf\xbf";
      "\xf0\x90\x80\x80";
      "\xf0\x9f\x98\x80";
      "\xf4\x8f\xbf\xbf";
    ]
  in
  let rec check_pairs = function
    | [] -> ()
    | x :: rest ->
        let tx = text_of x in
        Alcotest.(check int) ("compare self " ^ hex x) 0 (Text.compare tx tx);
        List.iter
          (fun y ->
            let ty = text_of y in
            Alcotest.(check bool)
              (Printf.sprintf "%s < %s" (hex x) (hex y))
              true
              (Text.compare tx ty < 0);
            Alcotest.(check bool)
              (Printf.sprintf "%s > %s" (hex y) (hex x))
              true
              (Text.compare ty tx > 0))
          rest;
        check_pairs rest
  in
  check_pairs ordered

let body_starts_after_a_byte_order_mark () =
  let body string = Text.body (text_of string) in
  Alcotest.(check (list (pair int int)))
    "the bodies"
    [ (0, 0); (1, 1); (1, 2); (0, 2); (1, 2) ]
    (List.map
       (fun string ->
         let slice = body string in
         (slice.from, slice.to_))
       [
         "";
         "\xef\xbb\xbf";
         "\xef\xbb\xbfx";
         "x\xef\xbb\xbf";
         "\xef\xbb\xbf\xef\xbb\xbf";
       ]);
  Alcotest.(check (list bool))
    "which texts have a byte order mark"
    [ false; true; false; true ]
    (List.map
       (fun string -> Text.has_byte_order_mark (text_of string))
       [ ""; "\xef\xbb\xbf"; "x\xef\xbb\xbf"; "\xef\xbb\xbf\xef\xbb\xbf" ])

let lines_keep_their_text () =
  let text = text_of "a\nb" in
  Alcotest.(check bool)
    "the same text" true
    (Text.equal text (Lines.text (Lines.of_text text)));
  let utf8_lines = Lines.of_text (text_of "\xc2\x80\xc2\x81\na") in
  Alcotest.(check (list (pair int int)))
    "multi-byte continuation bytes do not count as characters"
    [ (0, 2); (3, 4) ]
    (List.map (fun (s : Text.slice) -> (s.from, s.to_)) (Lines.all utf8_lines))

let line_gives_no_slice_outside_the_line_numbers () =
  let lines = Lines.of_text (text_of "a\n\nb\n") in
  Alcotest.(check int) "the count" 3 (Lines.count lines);
  Alcotest.(check (list (option (pair int int))))
    "the lines 0 to 4"
    [ None; Some (0, 1); Some (2, 2); Some (3, 4); None ]
    (List.map
       (fun number ->
         Option.map
           (fun (slice : Text.slice) -> (slice.from, slice.to_))
           (Lines.line lines number))
       [ 0; 1; 2; 3; 4 ]);
  Alcotest.(check bool)
    "no line -1" true
    (Option.is_none (Lines.line lines (-1)))

let boundary_position_handles_body_and_out_of_range () =
  let bom_lines = Lines.of_text (text_of "\xef\xbb\xbfa\r\nb") in
  Alcotest.(check bool)
    "before body is None" true
    (Option.is_none (Lines.boundary_position bom_lines 0));
  Alcotest.(check bool)
    "past end is None" true
    (Option.is_none (Lines.boundary_position bom_lines 6));
  Alcotest.(check bool)
    "at body start" true
    (Lines.boundary_position bom_lines 1 = Some { line = 1; column = 1 });
  Alcotest.(check bool)
    "between cr and lf" true
    (Lines.boundary_position bom_lines 3 = Some { line = 1; column = 2 });
  Alcotest.(check bool)
    "after crlf" true
    (Lines.boundary_position bom_lines 4 = Some { line = 2; column = 1 });
  Alcotest.(check bool)
    "at body end" true
    (Lines.boundary_position bom_lines 5 = Some { line = 2; column = 2 })

let character_position_refuses_what_is_not_an_index () =
  let lines = Lines.of_text (text_of "ab") in
  List.iter
    (fun index ->
      Alcotest.(check bool)
        (Printf.sprintf "index %d" index)
        true
        (Lines.character_position lines index = Error Lines.Not_an_index))
    [ -1; 0; 3 ];
  Alcotest.(check bool)
    "no index in the empty text" true
    (Lines.character_position (Lines.of_text Text.empty) 1
    = Error Lines.Not_an_index);
  Alcotest.(check bool)
    "leading byte order mark gives Byte_order_mark" true
    (Lines.character_position (Lines.of_text (text_of "\xef\xbb\xbfa")) 1
    = Error Lines.Byte_order_mark)

let span_refuses_what_is_not_a_slice () =
  let lines = Lines.of_text (text_of "ab") in
  List.iter
    (fun (from, to_) ->
      Alcotest.(check bool)
        (Printf.sprintf "%d to %d" from to_)
        true
        (Lines.span lines { from; to_ } = Error Lines.Not_a_slice))
    [ (-1, 0); (2, 1); (0, 3); (3, 3) ];
  Alcotest.(check bool)
    "a text with a byte order mark refuses a pair past its end" true
    (Lines.span (Lines.of_text (text_of "\xef\xbb\xbf")) { from = 0; to_ = 2 }
    = Error Lines.Not_a_slice);
  Alcotest.(check bool)
    "a text with a byte order mark refuses a slice starting at 0" true
    (Lines.span (Lines.of_text (text_of "\xef\xbb\xbfa")) { from = 0; to_ = 2 }
    = Error Lines.Not_a_span)

let indexed_block_edge_cases =
  [
    ("empty", "", true, false);
    ("ascii no nul", "hello world", true, false);
    ("ascii with nul", "ab\x00cd", true, true);
    ("ascii 64 bytes", String.make 64 'a', true, false);
    ("utf8 63 bytes", String.make 61 'a' ^ "\xc3\xa9", false, false);
    ("utf8 64 bytes", String.make 62 'a' ^ "\xc3\xa9", false, false);
    ("utf8 65 bytes", String.make 63 'a' ^ "\xc3\xa9", false, false);
    ( "utf8 straddle 4-byte trailing empty block",
      String.make 62 'a' ^ "\xf0\x9f\x98\x80",
      false,
      false );
    ( "utf8 straddle 4-byte with more after",
      String.make 62 'a' ^ "\xf0\x9f\x98\x80" ^ "\xc2\x81" ^ String.make 65 'z',
      false,
      false );
    ( "utf8 nul in ascii prefix block before non-ascii in block 1",
      "\x00" ^ String.make 63 'a' ^ "\xc3\xa9" ^ "b",
      false,
      true );
    ( "utf8 nul after non-ascii",
      String.make 64 'a' ^ "\xc3\xa9\x00x",
      false,
      true );
    ( "utf8 leading 2-byte at bit 0 and multi-block",
      "\xc3\xa9" ^ String.make 60 'b' ^ "\xe2\x82\xac" ^ String.make 70 'c'
      ^ "\xf0\x9f\x98\x80",
      false,
      false );
    ( "utf8 two full ascii prefix blocks before non-ascii",
      String.make 130 'a' ^ "\xc2\x80\xc2\x81\xf0\x9f\x98\x80",
      false,
      false );
  ]

let indexed_is_ascii_checks_ascii_bytes () =
  List.iter
    (fun (label, bytes, want_ascii, _) ->
      let idx = Text.Indexed.of_text (text_of bytes) in
      Alcotest.(check bool)
        (label ^ " is_ascii") want_ascii
        (Text.Indexed.is_ascii idx))
    indexed_block_edge_cases

let indexed_has_nul_detects_nul_in_ascii_and_utf8 () =
  List.iter
    (fun (label, bytes, _, want_nul) ->
      let idx = Text.Indexed.of_text (text_of bytes) in
      Alcotest.(check bool)
        (label ^ " has_nul") want_nul (Text.Indexed.has_nul idx))
    indexed_block_edge_cases

let indexed_body_matches_text_body () =
  List.iter
    (fun bytes ->
      let t = text_of bytes in
      let idx = Text.Indexed.of_text t in
      let want = Text.body t in
      let got = Text.Indexed.body idx in
      Alcotest.(check (pair int int))
        ("indexed body " ^ hex bytes)
        (want.from, want.to_) (got.from, got.to_))
    [
      "";
      "abc";
      "\xef\xbb\xbf";
      "\xef\xbb\xbfx";
      "x\xef\xbb\xbf";
      "\xef\xbb\xbf\xef\xbb\xbf";
      "\xef\xbb\xbf" ^ String.make 70 'a' ^ "\xc3\xa9";
    ]

let indexed_conversions_agree_at_block_edges () =
  List.iter
    (fun (label, bytes, _, _) ->
      let t = text_of bytes in
      let idx = Text.Indexed.of_text t in
      Alcotest.(check bool)
        (label ^ " text") true
        (Text.equal t (Text.Indexed.text idx));
      Alcotest.(check int)
        (label ^ " byte_length") (String.length bytes)
        (Text.Indexed.byte_length idx);
      let uchars = uchars_of_string bytes in
      let n_chars = List.length uchars in
      Alcotest.(check int) (label ^ " length") n_chars (Text.Indexed.length idx);
      let expected_offsets =
        let arr = Array.make (n_chars + 1) 0 in
        let rec fill i b =
          arr.(i) <- b;
          if i < n_chars then
            let step =
              Uchar.utf_decode_length (String.get_utf_8_uchar bytes b)
            in
            fill (i + 1) (b + step)
        in
        fill 0 0;
        arr
      in
      for b = -1 to n_chars + 1 do
        let want =
          if b < 0 || b > n_chars then None else Some expected_offsets.(b)
        in
        Alcotest.(check (option int))
          (Printf.sprintf "%s byte_of_boundary %d" label b)
          want
          (Text.Indexed.byte_of_boundary idx b)
      done;
      let boundary_by_byte = Hashtbl.create (n_chars + 1) in
      Array.iteri
        (fun boundary byte -> Hashtbl.replace boundary_by_byte byte boundary)
        expected_offsets;
      for byte = -1 to String.length bytes + 1 do
        let want = Hashtbl.find_opt boundary_by_byte byte in
        Alcotest.(check (option int))
          (Printf.sprintf "%s boundary_of_byte %d" label byte)
          want
          (Text.Indexed.boundary_of_byte idx byte)
      done)
    indexed_block_edge_cases

let indexed_sub_checks_slice_bounds_across_blocks () =
  List.iter
    (fun (label, bytes, _, _) ->
      let idx = Text.Indexed.of_text (text_of bytes) in
      let n_chars = Text.Indexed.length idx in
      Alcotest.(check bool)
        (label ^ " sub invalid reversed")
        true
        (Option.is_none (Text.Indexed.sub idx { from = 1; to_ = 0 }));
      Alcotest.(check bool)
        (label ^ " sub invalid negative")
        true
        (Option.is_none (Text.Indexed.sub idx { from = -1; to_ = 0 }));
      Alcotest.(check bool)
        (label ^ " sub invalid past end")
        true
        (Option.is_none (Text.Indexed.sub idx { from = 0; to_ = n_chars + 1 }));
      Alcotest.(check (option string))
        (label ^ " sub full") (Some bytes)
        (Option.map Text.encode
           (Text.Indexed.sub idx { from = 0; to_ = n_chars })))
    indexed_block_edge_cases

let allocated_bytes f =
  let before = Gc.allocated_bytes () in
  let result = f () in
  let after = Gc.allocated_bytes () in
  (result, after -. before)

let make_utf8_lines count =
  let line_lf = "abc\xc3\xa9def\xf0\x9f\x98\x80\n" in
  let line_crlf = "0123456789\xe2\x82\xac\r\n" in
  let buf = Buffer.create (count * 16) in
  for i = 0 to count - 1 do
    Buffer.add_string buf (if i mod 2 = 0 then line_lf else line_crlf)
  done;
  Buffer.contents buf

let decode_does_not_copy_ascii_bytes () =
  let s1 = String.make 10_000 'a' in
  let s4 = String.make 40_000 'a' in
  let _, dec1 = allocated_bytes (fun () -> text_of s1) in
  let _, dec4 = allocated_bytes (fun () -> text_of s4) in
  Alcotest.(check bool)
    "Text.decode does not copy ASCII bytes" true
    (dec1 < 1024.0 && dec4 < 1024.0)

let decode_does_not_copy_non_ascii_bytes () =
  let s1 = make_utf8_lines 1_000 in
  let s4 = make_utf8_lines 4_000 in
  let _, dec1 = allocated_bytes (fun () -> text_of s1) in
  let _, dec4 = allocated_bytes (fun () -> text_of s4) in
  Alcotest.(check bool)
    "Text.decode does not copy non-ASCII bytes" true
    (dec1 < 1024.0 && dec4 < 1024.0)

let indexed_ascii_allocates_constant_space () =
  let t1 = text_of (String.make 10_000 'a') in
  let t4 = text_of (String.make 40_000 'a') in
  let _, idx1 = allocated_bytes (fun () -> Text.Indexed.of_text t1) in
  let _, idx4 = allocated_bytes (fun () -> Text.Indexed.of_text t4) in
  Alcotest.(check bool)
    "pure-ASCII Text.Indexed.of_text allocates constant space" true
    (idx1 < 1024.0 && idx4 < 1024.0)

let indexed_utf8_footprint_is_within_16_bytes_per_block () =
  let s1 = make_utf8_lines 1_000 in
  let s4 = make_utf8_lines 4_000 in
  let t1 = text_of s1 in
  let t4 = text_of s4 in
  let _, idx1 = allocated_bytes (fun () -> Text.Indexed.of_text t1) in
  let _, idx4 = allocated_bytes (fun () -> Text.Indexed.of_text t4) in
  let bound1 = float_of_int ((String.length s1 / 4) + 512) in
  let bound4 = float_of_int ((String.length s4 / 4) + 512) in
  Alcotest.(check bool)
    "non-ASCII Text.Indexed.of_text stays within 16 bytes per 64-byte block"
    true
    (idx1 <= bound1 && idx4 <= bound4 && idx4 /. Float.max 1.0 idx1 <= 6.0)

let lines_of_text_scales_linearly () =
  let t1 = text_of (make_utf8_lines 1_000) in
  let t4 = text_of (make_utf8_lines 4_000) in
  let l1, alloc1 = allocated_bytes (fun () -> Lines.of_text t1) in
  let l4, alloc4 = allocated_bytes (fun () -> Lines.of_text t4) in
  Alcotest.(check int) "1000 lines" 1_000 (Lines.count l1);
  Alcotest.(check int) "4000 lines" 4_000 (Lines.count l4);
  Alcotest.(check bool)
    "Lines.of_text grows linearly" true
    (alloc4 /. Float.max 1.0 alloc1 <= 6.0)

let byte_of_boundary_allocates_only_option_results () =
  let t = text_of (make_utf8_lines 1_000) in
  let idx = Text.Indexed.of_text t in
  let n = Text.Indexed.length idx in
  let calls = 2_000 in
  let _, total =
    allocated_bytes (fun () ->
        let acc = ref 0 in
        for i = 0 to calls - 1 do
          match Text.Indexed.byte_of_boundary idx (i * 7 mod n) with
          | Some offset -> acc := !acc + offset
          | None -> ()
        done;
        !acc)
  in
  let bytes_per_call = total /. float_of_int calls in
  Alcotest.(check bool)
    (Printf.sprintf
       "byte_of_boundary allocates at most 32 bytes per call (got %.1f)"
       bytes_per_call)
    true (bytes_per_call <= 32.0)

let edge_uchar =
  Gen.map Uchar.of_int
    (Gen.oneof_list
       [
         0x61;
         0x62;
         0x20;
         0x09;
         0x0A;
         0x0A;
         0x0D;
         0x0D;
         0xFEFF;
         0x2028;
         0x85;
         0x0B;
         0xE9;
         0x1F600;
         0x0;
       ])

let any_uchar =
  Gen.map Uchar.of_int
    (Gen.oneof
       [
         Gen.int_range 0 0x7F;
         Gen.int_range 0x80 0x7FF;
         Gen.int_range 0x800 0xD7FF;
         Gen.int_range 0xE000 0xFFFF;
         Gen.int_range 0x10000 0x10FFFF;
         Gen.oneof_list
           [ 0xD7FF; 0xE000; 0xFFFF; 0x10000; 0x10FFFF; 0x7FF; 0x800 ];
       ])

let uchars_gen element =
  Gen.oneof
    [
      Gen.list_size (Gen.int_range 0 14) element;
      Gen.map
        (fun rest -> Uchar.of_int 0xFEFF :: rest)
        (Gen.list_size (Gen.int_range 0 14) element);
    ]

let print_uchars uchars =
  String.concat " "
    (List.map
       (fun uchar -> Printf.sprintf "U+%04X" (Uchar.to_int uchar))
       uchars)

let decode_gives_back_the_encoded_text =
  property ~name:"decode gives back the text that encode encodes"
    ~print:print_uchars (uchars_gen any_uchar) (fun uchars ->
      let text = text_of_uchars uchars in
      match Text.decode (Text.encode text) with
      | Ok back -> Text.equal back text && uchars_of_text back = uchars
      | Error _ -> false)

(* @verifies text#encode-utf-8@r1
   Encodes generated sequences of Unicode scalar values and fails when
   Text.encode returns bytes other than the RFC 3629 UTF-8 encoding. *)
let encode_gives_the_bytes_of_each_character =
  property ~name:"encode gives the UTF-8 bytes of each character in order"
    ~print:print_uchars (uchars_gen any_uchar) (fun uchars ->
      String.equal
        (Text.encode (text_of_uchars uchars))
        (string_of_uchars uchars))

let sub_gives_the_characters_of_the_slice =
  property ~name:"sub gives the characters from from + 1 to to_"
    ~print:(fun (uchars, (from, to_)) ->
      Printf.sprintf "%s; %d to %d" (print_uchars uchars) from to_)
    Gen.(
      pair (uchars_gen edge_uchar)
        (pair (int_range (-1) 16) (int_range (-1) 16)))
    (fun (uchars, (from, to_)) ->
      let text = text_of_uchars uchars in
      match Text.sub text { from; to_ } with
      | None -> not (0 <= from && from <= to_ && to_ <= List.length uchars)
      | Some slice ->
          0 <= from && from <= to_
          && to_ <= List.length uchars
          && uchars_of_text slice
             = List.filteri (fun index _ -> index >= from && index < to_) uchars)

let equal_and_compare_follow_code_point_order =
  property ~name:"equal and compare agree with Unicode scalar-value order"
    ~print:(fun (a, b) -> print_uchars a ^ " / " ^ print_uchars b)
    Gen.(
      pair
        (list_size (int_range 0 5) any_uchar)
        (list_size (int_range 0 5) any_uchar))
    (fun (a, b) ->
      let ta = text_of_uchars a and tb = text_of_uchars b in
      let expected_cmp = List.compare Uchar.compare a b in
      let actual_cmp = Text.compare ta tb in
      let sign n = if n < 0 then -1 else if n > 0 then 1 else 0 in
      Text.equal ta tb = (expected_cmp = 0)
      && sign actual_cmp = sign expected_cmp)

let concat_joins_the_characters_in_order =
  property ~name:"concat gives the characters of each text in order"
    ~print:(fun texts -> String.concat " | " (List.map print_uchars texts))
    Gen.(list_size (int_range 0 5) (uchars_gen edge_uchar))
    (fun texts ->
      let joined = Text.concat (List.map text_of_uchars texts) in
      uchars_of_text joined = List.concat texts
      && Text.length joined = List.length (List.concat texts))

let concat_of_no_text_is_empty () =
  Alcotest.(check bool)
    "concat of no text" true
    (Text.equal (Text.concat []) Text.empty)

let any_bytes =
  Gen.oneof
    [
      Gen.string_size ~gen:Gen.char (Gen.int_range 0 12);
      Gen.string_size ~gen:(Gen.char_range '\x7f' '\xf5') (Gen.int_range 0 8);
      Gen.map
        (fun (uchars, (index, byte)) ->
          let bytes = string_of_uchars uchars in
          let index =
            if bytes = "" then 0 else index mod (String.length bytes + 1)
          in
          String.sub bytes 0 index ^ String.make 1 byte
          ^ String.sub bytes index (String.length bytes - index))
        Gen.(pair (list_size (int_range 0 6) any_uchar) (pair nat char));
    ]

let is_ascii_checks_every_character =
  let ascii_or_any_uchars =
    Gen.oneof
      [
        Gen.list_size (Gen.int_range 0 20)
          (Gen.map Uchar.of_int (Gen.int_range 0 0x7F));
        uchars_gen any_uchar;
      ]
  in
  property ~name:"Text.is_ascii holds when every character is at most U+007F"
    ~print:print_uchars ascii_or_any_uchars (fun uchars ->
      let text = text_of_uchars uchars in
      Text.is_ascii text = List.for_all (fun u -> Uchar.to_int u <= 0x7F) uchars)

let byte_length_and_length_count_utf_8_bytes_and_characters =
  property
    ~name:"Text.byte_length and Text.length count UTF-8 bytes and characters"
    ~print:print_uchars (uchars_gen any_uchar) (fun uchars ->
      let bytes = string_of_uchars uchars in
      let text = text_of bytes in
      Text.byte_length text = String.length bytes
      && Text.length text = List.length uchars)

(* @verifies text#decode-utf-8@r1
   Passes generated byte sequences to Text.decode and fails when Text.decode
   rejects valid UTF-8, accepts invalid UTF-8, or returns a text that differs
   from the RFC 3629 UTF-8 text. *)
let decode_answers_every_byte_sequence =
  property ~count:1000
    ~name:"decode accepts exactly the valid UTF-8 and names the first bad byte"
    ~print:hex any_bytes (fun bytes ->
      match Text.decode bytes with
      | Ok text ->
          String.is_valid_utf_8 bytes && String.equal (Text.encode text) bytes
      | Error (Text.Invalid_utf_8 { place }) ->
          (not (String.is_valid_utf_8 bytes))
          && place >= 1
          && place <= String.length bytes
          && String.is_valid_utf_8 (String.sub bytes 0 (place - 1))
          && not
               (Uchar.utf_decode_is_valid
                  (String.get_utf_8_uchar bytes (place - 1))))

let corrupted_encoding =
  Gen.map
    (fun ((uchars, at), damage) ->
      let pieces = List.map (fun uchar -> string_of_uchars [ uchar ]) uchars in
      let count = List.length pieces in
      let at = if count = 0 then 0 else at mod (count + 1) in
      let before = String.concat "" (List.filteri (fun i _ -> i < at) pieces) in
      let after = String.concat "" (List.filteri (fun i _ -> i >= at) pieces) in
      before ^ damage ^ after)
    Gen.(
      pair
        (pair (list_size (int_range 0 6) any_uchar) nat)
        (oneof_list
           [
             "\x80";
             "\xbf";
             "\xc0";
             "\xc1\xbf";
             "\xf5\x80\x80\x80";
             "\xff";
             "\xc3";
             "\xe2\x82";
             "\xf0\x9f\x98";
             "\xed\xa0\x80";
             "\xed\xbf\xbf";
             "\xe0\x9f\xbf";
             "\xf0\x8f\xbf\xbf";
             "\xf4\x90\x80\x80";
           ]))

let decode_refuses_corrupted_encodings =
  property ~count:500 ~name:"decode gives no text for a damaged encoding"
    ~print:hex corrupted_encoding (fun bytes ->
      match Text.decode bytes with Ok _ -> false | Error _ -> true)

let long_uchars_gen =
  Gen.oneof
    [
      Gen.list_size (Gen.int_range 0 140)
        (Gen.map Uchar.of_int (Gen.int_range 0 0x7F));
      Gen.list_size (Gen.int_range 0 100) any_uchar;
      Gen.map
        (fun (prefix_len, suffix) ->
          List.init prefix_len (fun _ -> Uchar.of_char 'a') @ suffix)
        Gen.(pair (int_range 58 135) (list_size (int_range 1 30) any_uchar));
    ]

let indexed_round_trips_across_blocks =
  property ~count:300
    ~name:"Text.Indexed converts boundaries and bytes accurately across blocks"
    ~print:print_uchars long_uchars_gen (fun uchars ->
      let bytes = string_of_uchars uchars in
      let text = text_of bytes in
      let idx = Text.Indexed.of_text text in
      let n_chars = List.length uchars in
      let n_bytes = String.length bytes in
      let ascii = List.for_all (fun u -> Uchar.to_int u < 0x80) uchars in
      let nul = List.exists (fun u -> Uchar.to_int u = 0) uchars in
      Text.Indexed.length idx = n_chars
      && Text.Indexed.byte_length idx = n_bytes
      && Text.Indexed.is_ascii idx = ascii
      && Text.Indexed.has_nul idx = nul
      && Text.Indexed.byte_of_boundary idx (-1) = None
      && Text.Indexed.byte_of_boundary idx (n_chars + 1) = None
      && Text.Indexed.boundary_of_byte idx (-1) = None
      && Text.Indexed.boundary_of_byte idx (n_bytes + 1) = None
      &&
      let ok = ref true in
      let b = ref 0 in
      let byte = ref 0 in
      while !ok && !b <= n_chars do
        if Text.Indexed.byte_of_boundary idx !b <> Some !byte then ok := false;
        if Text.Indexed.boundary_of_byte idx !byte <> Some !b then ok := false;
        if !b < n_chars then (
          let step =
            Uchar.utf_decode_length (String.get_utf_8_uchar bytes !byte)
          in
          for mid = !byte + 1 to !byte + step - 1 do
            if Text.Indexed.boundary_of_byte idx mid <> None then ok := false
          done;
          byte := !byte + step);
        incr b
      done;
      !ok)

let indexed_sub_agrees_with_text_sub =
  let gen =
    Gen.bind long_uchars_gen (fun uchars ->
        let n = List.length uchars in
        let bound = Gen.int_range (-1) (n + 1) in
        Gen.map (fun (from, to_) -> (uchars, from, to_)) (Gen.pair bound bound))
  in
  property ~count:300
    ~name:"Text.Indexed.sub agrees with Text.sub on slices and non-slices"
    ~print:(fun (uchars, from, to_) ->
      Printf.sprintf "%s; %d to %d" (print_uchars uchars) from to_)
    gen
    (fun (uchars, from, to_) ->
      let text = text_of_uchars uchars in
      let idx = Text.Indexed.of_text text in
      let slice = { Text.from; to_ } in
      Option.map Text.encode (Text.Indexed.sub idx slice)
      = Option.map Text.encode (Text.sub text slice))

let indexed_body_agrees_with_text_body =
  property ~name:"Text.Indexed.body agrees with Text.body" ~print:print_uchars
    (Gen.oneof [ uchars_gen edge_uchar; long_uchars_gen ])
    (fun uchars ->
      let text = text_of_uchars uchars in
      let idx = Text.Indexed.of_text text in
      Text.Indexed.body idx = Text.body text)

let body_and_byte_order_mark_agree =
  property ~name:"the body starts at boundary 1 only after a byte order mark"
    ~print:print_uchars (uchars_gen edge_uchar) (fun uchars ->
      let text = text_of_uchars uchars in
      let bom =
        match uchars with
        | first :: _ -> Uchar.to_int first = 0xFEFF
        | [] -> false
      in
      let body = Text.body text in
      Text.has_byte_order_mark text = bom
      && (body.from = if bom then 1 else 0)
      && body.to_ = List.length uchars)

let lf = Uchar.of_int 0x0A
let cr = Uchar.of_int 0x0D
let at uchars index = List.nth uchars (index - 1)

let lines_divide_the_body uchars =
  let text = text_of_uchars uchars in
  let lines = Lines.of_text text in
  let slices = Lines.all lines in
  let body = Text.body text in
  let char index = at uchars index in
  let ending_after (slice : Text.slice) =
    if slice.to_ < body.to_ && Uchar.equal (char (slice.to_ + 1)) lf then Some 1
    else if
      slice.to_ + 1 < body.to_
      && Uchar.equal (char (slice.to_ + 1)) cr
      && Uchar.equal (char (slice.to_ + 2)) lf
    then Some 2
    else None
  in
  let no_line_feed (slice : Text.slice) =
    List.for_all
      (fun index -> not (Uchar.equal (char index) lf))
      (List.init (slice.to_ - slice.from) (fun index -> slice.from + index + 1))
  in
  let not_ending_in_cr_before_lf (slice : Text.slice) =
    not
      (slice.to_ > slice.from
      && Uchar.equal (char slice.to_) cr
      && slice.to_ < body.to_
      && Uchar.equal (char (slice.to_ + 1)) lf)
  in
  let rec walk from = function
    | [] -> from = body.to_
    | (slice : Text.slice) :: rest -> (
        slice.from = from && slice.to_ >= slice.from && no_line_feed slice
        && not_ending_in_cr_before_lf slice
        &&
        match ending_after slice with
        | Some width -> walk (slice.to_ + width) rest
        | None -> rest = [] && slice.to_ = body.to_ && slice.to_ > slice.from)
  in
  Lines.count lines = List.length slices
  && walk body.from slices
  && List.for_all2
       (fun number slice -> Lines.line lines number = Some slice)
       (List.init (List.length slices) (fun index -> index + 1))
       slices
  && Option.is_none (Lines.line lines 0)
  && Option.is_none (Lines.line lines (List.length slices + 1))

(* @verifies text#give-lines@r1
   Checks Lines.all and Lines.line on generated texts and fails when the
   returned slices do not match the lines of the body in 1-based line-number
   order or when Lines.line returns a slice for a number outside 1 to count. *)
let lines_cover_the_body_in_order =
  property ~count:1000
    ~name:"the lines and their line endings cover the body in order"
    ~print:print_uchars (uchars_gen edge_uchar) lines_divide_the_body

let boundary_position_ref uchars slices boundary : Lines.position =
  let numbered = List.mapi (fun index slice -> (index + 1, slice)) slices in
  match
    List.find_opt
      (fun (_, (slice : Text.slice)) ->
        slice.from <= boundary && boundary <= slice.to_)
      numbered
  with
  | Some (number, slice) ->
      { line = number; column = boundary - slice.from + 1 }
  | None -> (
      match
        List.find_opt
          (fun (_, (slice : Text.slice)) ->
            boundary = slice.to_ + 1
            && boundary <= List.length uchars
            && Uchar.equal (at uchars boundary) cr)
          numbered
      with
      | Some (number, slice) ->
          { line = number; column = slice.to_ - slice.from + 1 }
      | None -> { line = List.length slices + 1; column = 1 })

(* @verifies text#give-character-positions@r1
   Checks Lines.character_position and Lines.boundary_position at every index
   and boundary of generated texts and fails when the line number or column
   differs from the body position rules. *)
let character_positions_follow_the_lines =
  property ~count:500
    ~name:"each index of the body has the position of the boundary before it"
    ~print:print_uchars (uchars_gen edge_uchar) (fun uchars ->
      let text = text_of_uchars uchars in
      let lines = Lines.of_text text in
      let slices = Lines.all lines in
      let body = Text.body text in
      let length = List.length uchars in
      List.for_all
        (fun index ->
          let have = Lines.character_position lines index in
          if index < 1 || index > length then have = Error Lines.Not_an_index
          else if index <= body.from then have = Error Lines.Byte_order_mark
          else have = Ok (boundary_position_ref uchars slices (index - 1)))
        (List.init (length + 3) (fun index -> index - 1))
      && List.for_all
           (fun b ->
             let have = Lines.boundary_position lines b in
             if b < body.from || b > length then have = None
             else have = Some (boundary_position_ref uchars slices b))
           (List.init (length + 3) (fun index -> index - 1)))

(* @verifies text#give-span-positions@r1
   Checks Lines.span on every pair of boundaries of generated texts and fails
   when the start or end position differs from the span rules or when Lines.span
   accepts a non-span slice. *)
let spans_follow_the_lines =
  property ~count:300
    ~name:"each slice that starts in the body has the start and end of a span"
    ~print:print_uchars (uchars_gen edge_uchar) (fun uchars ->
      let text = text_of_uchars uchars in
      let lines = Lines.of_text text in
      let slices = Lines.all lines in
      let body = Text.body text in
      let length = List.length uchars in
      let in_a_line index =
        List.exists
          (fun (slice : Text.slice) -> slice.from < index && index <= slice.to_)
          slices
      in
      let check from to_ =
        let have = Lines.span lines { from; to_ } in
        if from < 0 || to_ < from || to_ > length then
          have = Error Lines.Not_a_slice
        else if from < body.from then have = Error Lines.Not_a_span
        else
          let start = boundary_position_ref uchars slices from in
          let last =
            List.find_opt in_a_line
              (List.rev
                 (List.init (to_ - from) (fun index -> from + index + 1)))
          in
          let stop =
            match last with
            | Some index -> boundary_position_ref uchars slices index
            | None -> start
          in
          have = Ok (start, stop)
      in
      let bounds = List.init (length + 3) (fun index -> index - 1) in
      List.for_all (fun from -> List.for_all (check from) bounds) bounds)

let large_text_has_its_lines () =
  let line = String.make 99 'x' ^ "\n" in
  let string = String.concat "" (List.init 5000 (fun _ -> line)) in
  match Text.decode string with
  | Error _ -> Alcotest.fail "the text is valid UTF-8"
  | Ok text ->
      let lines = Lines.of_text text in
      Alcotest.(check int) "the count" 5000 (Lines.count lines);
      Alcotest.(check bool)
        "the position of the last character" true
        (Lines.character_position lines (Text.length text)
        = Ok { line = 5000; column = 100 })

let vector_groups =
  [
    decode_vectors;
    encode_vectors;
    lines_vectors;
    character_position_vectors;
    span_vectors;
  ]

let tests =
  Vectors.tests "text" vector_groups
  @ [
      Vectors.covers "text" text_set vector_groups;
      Alcotest.test_case "decode names the place of the first bad byte" `Quick
        decode_names_the_place_of_the_first_bad_byte;
      Alcotest.test_case "empty is the text of no characters" `Quick
        empty_is_the_text_of_no_characters;
      Alcotest.test_case "is_ascii and byte_length check UTF-8 bytes" `Quick
        is_ascii_and_byte_length_check_utf_8_bytes;
      Alcotest.test_case "sub gives no text for a pair that is not a slice"
        `Quick sub_gives_no_text_for_a_pair_that_is_not_a_slice;
      Alcotest.test_case "equal and compare order texts by code point" `Quick
        equal_and_compare_order_texts_by_code_point;
      Alcotest.test_case "the body starts after a byte order mark" `Quick
        body_starts_after_a_byte_order_mark;
      Alcotest.test_case "the lines keep their text" `Quick
        lines_keep_their_text;
      Alcotest.test_case "line gives no slice outside the line numbers" `Quick
        line_gives_no_slice_outside_the_line_numbers;
      Alcotest.test_case "boundary_position handles body and out of range"
        `Quick boundary_position_handles_body_and_out_of_range;
      Alcotest.test_case "character_position refuses what is not an index"
        `Quick character_position_refuses_what_is_not_an_index;
      Alcotest.test_case "span refuses what is not a slice" `Quick
        span_refuses_what_is_not_a_slice;
      Alcotest.test_case
        "Text.Indexed.is_ascii reports whether every byte is ASCII" `Quick
        indexed_is_ascii_checks_ascii_bytes;
      Alcotest.test_case
        "Text.Indexed.has_nul detects U+0000 in ASCII and UTF-8 texts" `Quick
        indexed_has_nul_detects_nul_in_ascii_and_utf8;
      Alcotest.test_case "Text.Indexed.body matches Text.body" `Quick
        indexed_body_matches_text_body;
      Alcotest.test_case
        "Text.Indexed conversions agree with UTF-8 decoding at block edges"
        `Quick indexed_conversions_agree_at_block_edges;
      Alcotest.test_case
        "Text.Indexed.sub checks slice bounds and slices full texts across \
         blocks"
        `Quick indexed_sub_checks_slice_bounds_across_blocks;
      Alcotest.test_case "Text.decode does not copy ASCII bytes" `Quick
        decode_does_not_copy_ascii_bytes;
      Alcotest.test_case "Text.decode does not copy non-ASCII bytes" `Quick
        decode_does_not_copy_non_ascii_bytes;
      Alcotest.test_case
        "Text.Indexed.of_text allocates constant space on ASCII text" `Quick
        indexed_ascii_allocates_constant_space;
      Alcotest.test_case
        "Text.Indexed.of_text allocates at most 16 bytes per 64-byte block on \
         non-ASCII text"
        `Quick indexed_utf8_footprint_is_within_16_bytes_per_block;
      Alcotest.test_case "Lines.of_text allocates linearly with text length"
        `Quick lines_of_text_scales_linearly;
      Alcotest.test_case
        "Text.Indexed.byte_of_boundary allocates at most its option result on \
         non-ASCII text"
        `Quick byte_of_boundary_allocates_only_option_results;
      Alcotest.test_case "a large text has its lines and positions" `Quick
        large_text_has_its_lines;
      decode_gives_back_the_encoded_text;
      encode_gives_the_bytes_of_each_character;
      is_ascii_checks_every_character;
      byte_length_and_length_count_utf_8_bytes_and_characters;
      sub_gives_the_characters_of_the_slice;
      equal_and_compare_follow_code_point_order;
      concat_joins_the_characters_in_order;
      Alcotest.test_case "concat of no text is the empty text" `Quick
        concat_of_no_text_is_empty;
      decode_answers_every_byte_sequence;
      decode_refuses_corrupted_encodings;
      indexed_round_trips_across_blocks;
      indexed_sub_agrees_with_text_sub;
      indexed_body_agrees_with_text_body;
      body_and_byte_order_mark_agree;
      lines_cover_the_body_in_order;
      character_positions_follow_the_lines;
      spans_follow_the_lines;
    ]
