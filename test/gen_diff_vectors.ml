(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type design = {
  name : string;
  generate : count:int -> Random.State.t -> Yojson.Basic.t list;
}

let hex_digits = "0123456789abcdef"

let hex_of_bytes bytes =
  String.init
    (2 * String.length bytes)
    (fun i ->
      let byte = Char.code bytes.[i / 2] in
      hex_digits.[if i mod 2 = 0 then byte / 16 else byte mod 16])

let add_canonical_string buffer text =
  Buffer.add_char buffer '"';
  String.iter
    (fun char ->
      match Char.code char with
      | 0x22 -> Buffer.add_string buffer "\\\""
      | 0x5C -> Buffer.add_string buffer "\\\\"
      | 0x08 -> Buffer.add_string buffer "\\b"
      | 0x09 -> Buffer.add_string buffer "\\t"
      | 0x0A -> Buffer.add_string buffer "\\n"
      | 0x0C -> Buffer.add_string buffer "\\f"
      | 0x0D -> Buffer.add_string buffer "\\r"
      | code when code < 0x20 ->
          Buffer.add_string buffer (Printf.sprintf "\\u00%02x" code)
      | _ -> Buffer.add_char buffer char)
    text;
  Buffer.add_char buffer '"'

let rec add_canonical_json buffer (json : Yojson.Basic.t) =
  match json with
  | `Bool true -> Buffer.add_string buffer "true"
  | `Bool false -> Buffer.add_string buffer "false"
  | `Int value -> Buffer.add_string buffer (string_of_int value)
  | `String text -> add_canonical_string buffer text
  | `List items ->
      Buffer.add_char buffer '[';
      List.iteri
        (fun index item ->
          if index > 0 then Buffer.add_char buffer ',';
          add_canonical_json buffer item)
        items;
      Buffer.add_char buffer ']'
  | `Assoc members ->
      Buffer.add_char buffer '{';
      let sorted =
        List.sort (fun (a, _) (b, _) -> String.compare a b) members
      in
      List.iteri
        (fun index (key, value) ->
          if index > 0 then Buffer.add_char buffer ',';
          add_canonical_string buffer key;
          Buffer.add_char buffer ':';
          add_canonical_json buffer value)
        sorted;
      Buffer.add_char buffer '}'
  | `Null | `Float _ ->
      invalid_arg "canonical vector line cannot hold null or float"

let canonical_json_line json =
  let buffer = Buffer.create 128 in
  add_canonical_json buffer json;
  Buffer.contents buffer

let pick state arr = arr.(Random.State.int state (Array.length arr))

let edge_code_points =
  [|
    0x00;
    0x08;
    0x09;
    0x0A;
    0x0B;
    0x0C;
    0x0D;
    0x1F;
    0x20;
    0x22;
    0x5C;
    0x61;
    0x62;
    0x7F;
    0x80;
    0x85;
    0xE9;
    0x301;
    0x7FF;
    0x800;
    0x2028;
    0x2029;
    0xD7FF;
    0xE000;
    0xFEFF;
    0xFFFF;
    0x10000;
    0x1F600;
    0x10FFFF;
  |]

let line_code_points =
  [|
    0x61;
    0x62;
    0x20;
    0x09;
    0x0A;
    0x0A;
    0x0A;
    0x0D;
    0x0D;
    0x0D;
    0x0B;
    0x0C;
    0x85;
    0xE9;
    0x301;
    0x2028;
    0x2029;
    0xFEFF;
    0x1F600;
    0x00;
  |]

let invalid_byte_fragments =
  [|
    "\x80";
    "\xbf";
    "\xc0\x80";
    "\xc0\xaf";
    "\xc1\xbf";
    "\xc2";
    "\xc2\x7f";
    "\xc2\xc0";
    "\xc3";
    "\xe0\x80\x80";
    "\xe0\x9f\xbf";
    "\xe0\xc0\x80";
    "\xe2\x82";
    "\xed\xa0\x80";
    "\xed\xbf\xbf";
    "\xf0\x80\x80\x80";
    "\xf0\x8f\xbf\xbf";
    "\xf0\xc0\x80\x80";
    "\xf0\x9f\x98";
    "\xf0\x90\x80\x7f";
    "\xf4\x90\x80\x80";
    "\xf5\x80\x80\x80";
    "\xfe";
    "\xff";
    "\xff\xfe";
  |]

let random_scalar state =
  match Random.State.int state 7 with
  | 0 | 1 -> pick state edge_code_points
  | 2 -> Random.State.int state 0x80
  | 3 -> 0x80 + Random.State.int state (0x7FF - 0x80 + 1)
  | 4 -> 0x800 + Random.State.int state (0xD7FF - 0x800 + 1)
  | 5 -> 0xE000 + Random.State.int state (0xFFFF - 0xE000 + 1)
  | _ -> 0x10000 + Random.State.int state (0x10FFFF - 0x10000 + 1)

let utf8_of_uchars uchars =
  let buffer = Buffer.create 32 in
  List.iter (Buffer.add_utf_8_uchar buffer) uchars;
  Buffer.contents buffer

let random_text_bytes state ~line_heavy ~non_empty_body =
  let has_bom = Random.State.int state 4 = 0 in
  let min_body = if non_empty_body then 1 else 0 in
  let body_len = min_body + Random.State.int state 16 in
  let body =
    List.init body_len (fun _ ->
        let cp =
          if line_heavy then pick state line_code_points
          else random_scalar state
        in
        Uchar.of_int cp)
  in
  let uchars = if has_bom then Uchar.of_int 0xFEFF :: body else body in
  utf8_of_uchars uchars

let random_decode_bytes state =
  match Random.State.int state 5 with
  | 0 | 1 -> random_text_bytes state ~line_heavy:false ~non_empty_body:false
  | 2 ->
      let prefix =
        random_text_bytes state ~line_heavy:false ~non_empty_body:false
      in
      let suffix =
        random_text_bytes state ~line_heavy:false ~non_empty_body:false
      in
      prefix ^ pick state invalid_byte_fragments ^ suffix
  | 3 -> pick state invalid_byte_fragments
  | _ ->
      let len = Random.State.int state 10 in
      String.init len (fun _ ->
          Char.chr (0x7F + Random.State.int state (0xFF - 0x7F + 1)))

let decode_valid_text bytes =
  match Text.decode bytes with
  | Ok text -> text
  | Error _ -> invalid_arg "generated bytes are not valid UTF-8"

let position_json (pos : Lines.position) =
  `Assoc [ ("column", `Int pos.column); ("line", `Int pos.line) ]

let slice_json (slice : Text.slice) =
  `Assoc [ ("from", `Int slice.from); ("to", `Int slice.to_) ]

let gen_decode_vector state =
  let bytes = random_decode_bytes state in
  let result, values =
    match Text.decode bytes with
    | Ok text -> ("valid", `Assoc [ ("text", `String (Text.encode text)) ])
    | Error (Text.Invalid_utf_8 _) -> ("invalid", `Assoc [])
  in
  `Assoc
    [
      ("form", `String "#decode-vector@r1");
      ("group", `String "decode");
      ("input", `String (hex_of_bytes bytes));
      ("result", `String result);
      ("values", values);
    ]

let gen_encode_vector state =
  let bytes = random_text_bytes state ~line_heavy:false ~non_empty_body:false in
  let text = decode_valid_text bytes in
  `Assoc
    [
      ("form", `String "#encode-vector@r1");
      ("group", `String "encode");
      ("input", `String (Text.encode text));
      ( "values",
        `Assoc [ ("encoding", `String (hex_of_bytes (Text.encode text))) ] );
    ]

let gen_lines_vector state =
  let bytes = random_text_bytes state ~line_heavy:true ~non_empty_body:false in
  let text = decode_valid_text bytes in
  let slices = Lines.all (Lines.of_text text) in
  let texts =
    List.map
      (fun slice ->
        match Text.sub text slice with
        | Some line -> `String (Text.encode line)
        | None -> invalid_arg "line slice out of range")
      slices
  in
  `Assoc
    [
      ("form", `String "#line-vector@r1");
      ("group", `String "lines");
      ("input", `String (Text.encode text));
      ( "values",
        `Assoc
          [
            ("slices", `List (List.map slice_json slices));
            ("texts", `List texts);
          ] );
    ]

let gen_character_position_vector state =
  let bytes = random_text_bytes state ~line_heavy:true ~non_empty_body:true in
  let text = decode_valid_text bytes in
  let body = Text.body text in
  let body_len = body.to_ - body.from in
  let index = body.from + 1 + Random.State.int state body_len in
  let pos =
    match Lines.character_position (Lines.of_text text) index with
    | Ok pos -> pos
    | Error _ -> invalid_arg "character index out of body"
  in
  `Assoc
    [
      ("form", `String "#character-position-vector@r1");
      ("group", `String "character-positions");
      ( "input",
        `Assoc [ ("index", `Int index); ("text", `String (Text.encode text)) ]
      );
      ("values", `Assoc [ ("position", position_json pos) ]);
    ]

let gen_span_vector state =
  let bytes = random_text_bytes state ~line_heavy:true ~non_empty_body:false in
  let text = decode_valid_text bytes in
  let body = Text.body text in
  let span_len = body.to_ - body.from + 1 in
  let a = body.from + Random.State.int state span_len in
  let b = body.from + Random.State.int state span_len in
  let slice = { Text.from = min a b; to_ = max a b } in
  let start, stop =
    match Lines.span (Lines.of_text text) slice with
    | Ok pair -> pair
    | Error _ -> invalid_arg "slice out of body"
  in
  `Assoc
    [
      ("form", `String "#span-vector@r1");
      ("group", `String "spans");
      ( "input",
        `Assoc
          [ ("slice", slice_json slice); ("text", `String (Text.encode text)) ]
      );
      ( "values",
        `Assoc [ ("end", position_json stop); ("start", position_json start) ]
      );
    ]

let generate_text ~count state =
  List.init count (fun index ->
      match index mod 5 with
      | 0 -> gen_decode_vector state
      | 1 -> gen_encode_vector state
      | 2 -> gen_lines_vector state
      | 3 -> gen_character_position_vector state
      | _ -> gen_span_vector state)

let designs : design list = [ { name = "text"; generate = generate_text } ]

let usage =
  "Usage: gen_diff_vectors --list\n\
  \       gen_diff_vectors DESIGN --count N --seed S -o PATH"

let fail message =
  prerr_endline ("gen_diff_vectors: " ^ message);
  prerr_endline usage;
  exit 2

let available () =
  match designs with
  | [] -> "no design has a generator"
  | designs ->
      "the designs with a generator are "
      ^ String.concat ", " (List.map (fun design -> design.name) designs)

let write ~design ~count ~seed ~output =
  let state = Random.State.make [| seed |] in
  match
    Out_channel.with_open_bin output (fun channel ->
        List.iter
          (fun line ->
            Out_channel.output_string channel (canonical_json_line line);
            Out_channel.output_char channel '\n')
          (design.generate ~count state))
  with
  | () -> ()
  | exception Sys_error message -> fail ("cannot write the vectors: " ^ message)

let () =
  let list = ref false
  and count = ref None
  and seed = ref None
  and output = ref None
  and names = ref [] in
  let positive text =
    match int_of_string_opt text with
    | Some n when n > 0 -> count := Some n
    | _ -> fail ("the count " ^ text ^ " is not a positive integer")
  and integer text =
    match int_of_string_opt text with
    | Some n -> seed := Some n
    | None -> fail ("the seed " ^ text ^ " is not an integer")
  in
  let specs =
    [
      ("--list", Arg.Set list, " Print the designs that have a generator.");
      ("--count", Arg.String positive, "N The number of vector lines.");
      ("--seed", Arg.String integer, "S The seed of the random state.");
      ( "-o",
        Arg.String (fun path -> output := Some path),
        "PATH The file to write." );
    ]
  in
  (match
     Arg.parse_argv Sys.argv (Arg.align specs)
       (fun name -> names := name :: !names)
       usage
   with
  | () -> ()
  | exception Arg.Bad message ->
      prerr_string message;
      exit 2
  | exception Arg.Help message ->
      print_string message;
      exit 0);
  match (!list, List.rev !names) with
  | true, [] when !count = None && !seed = None && !output = None ->
      List.iter (fun design -> print_endline design.name) designs
  | true, [] -> fail "--list takes no --count, --seed, or -o"
  | true, _ -> fail "--list takes no design"
  | false, [] -> fail ("name a design; " ^ available ())
  | false, [ name ] -> (
      match
        List.find_opt (fun design -> String.equal design.name name) designs
      with
      | None ->
          fail ("the design " ^ name ^ " has no generator; " ^ available ())
      | Some design -> (
          match (!count, !seed, !output) with
          | Some count, Some seed, Some output ->
              write ~design ~count ~seed ~output
          | None, _, _ -> fail "name the number of vector lines with --count"
          | _, None, _ -> fail "name the seed with --seed"
          | _, _, None -> fail "name the file to write with -o"))
  | false, _ -> fail "name one design"
