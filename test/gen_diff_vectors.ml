(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_identifiers
open Sinter_markdown_limits
open Sinter_inline_citations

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

let compare_key_bytes a b =
  match (Text.decode a, Text.decode b) with
  | Ok a, Ok b -> Sinter_json.compare_keys a b
  | Error _, _ | _, Error _ ->
      invalid_arg "a key of a canonical vector line is not valid UTF-8"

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
        List.sort (fun (a, _) (b, _) -> compare_key_bytes a b) members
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

let utf16_encode ~big_endian s =
  let n = String.length s in
  let buf = Buffer.create (2 + (2 * n)) in
  Buffer.add_string buf (if big_endian then "\xFE\xFF" else "\xFF\xFE");
  let add_unit u =
    if big_endian then (
      Buffer.add_char buf (Char.chr ((u lsr 8) land 0xFF));
      Buffer.add_char buf (Char.chr (u land 0xFF)))
    else (
      Buffer.add_char buf (Char.chr (u land 0xFF));
      Buffer.add_char buf (Char.chr ((u lsr 8) land 0xFF)))
  in
  let rec loop i =
    if i < n then (
      let d = String.get_utf_8_uchar s i in
      let cp = Uchar.to_int (Uchar.utf_decode_uchar d) in
      (if cp <= 0xFFFF then add_unit cp
       else
         let v = cp - 0x10000 in
         add_unit (0xD800 + (v lsr 10));
         add_unit (0xDC00 + (v land 0x3FF)));
      loop (i + Uchar.utf_decode_length d))
  in
  loop 0;
  Buffer.contents buf

let ascii_name_starts =
  [|
    "a";
    "b";
    "c";
    "x";
    "z";
    "A";
    "M";
    "Z";
    "_";
    ":";
    "xmlns";
    "ns:tag";
    ":id";
    "a:b:c";
  |]

let ascii_name_conts =
  [| "a"; "z"; "A"; "Z"; "0"; "9"; "_"; "-"; "."; ":"; "x1"; "b-2" |]

let gen_ascii_name state =
  let head = pick state ascii_name_starts in
  let extra = Random.State.int state 3 in
  let buf = Buffer.create 16 in
  Buffer.add_string buf head;
  for _ = 1 to extra do
    Buffer.add_string buf (pick state ascii_name_conts)
  done;
  Buffer.contents buf

let xml_attr_fragments =
  [|
    "";
    "abc";
    "123";
    " ";
    "  ";
    "\t";
    "\n";
    "\r";
    "\r\n";
    "&#9;";
    "&#10;";
    "&#13;";
    "&#x9;";
    "&#xA;";
    "&#xD;";
    "&lt;";
    "&gt;";
    "&amp;";
    "&apos;";
    "&quot;";
    "&#65;";
    "&#x1F600;";
    "]]>";
    "\xC3\xA9";
    "\xE4\xB8\xAD";
    "\xF0\x9F\x98\x80";
  |]

let gen_attr_value state ~quote =
  let count = Random.State.int state 5 in
  let buf = Buffer.create 32 in
  for _ = 1 to count do
    Buffer.add_string buf (pick state xml_attr_fragments)
  done;
  let extra_quote = Random.State.int state 4 = 0 in
  if extra_quote then Buffer.add_char buf (if quote = '"' then '\'' else '"');
  Buffer.contents buf

let xml_text_fragments =
  [|
    "hello";
    " ";
    "\t";
    "\n";
    "\r";
    "\r\n";
    "&lt;";
    "&gt;";
    "&amp;";
    "&apos;";
    "&quot;";
    "&#65;";
    "&#13;";
    "&#x41;";
    "&#x1F600;";
    "]";
    "]]";
    "]]&gt;";
    "\xC3\xA9";
    "\xE4\xB8\xAD";
    "\xF0\x9F\x98\x80";
  |]

let xml_cdata_fragments =
  [|
    "plain";
    "<tag>&amp;&#65;'\"";
    " ] ]] ";
    "\r\nline\r";
    "]]]]><![CDATA[>";
    "";
    "\xC3\xA9\xF0\x9F\x98\x80";
  |]

let xml_comments =
  [|
    "<!---->"; "<!-- note -->"; "<!-- a - b \r\n c -->"; "<!-- <x>&y; ]]> -->";
  |]

let xml_pis =
  [|
    "<?pi?>";
    "<?pi   ?>";
    "<?target data ? > < & ?>";
    "<?xml-stylesheet type=\"text/xsl\"?>";
  |]

let rec gen_valid_element state depth =
  let name = gen_ascii_name state in
  let attr_count = Random.State.int state 4 in
  let seen = Hashtbl.create 8 in
  let buf = Buffer.create 64 in
  Buffer.add_char buf '<';
  Buffer.add_string buf name;
  for _ = 1 to attr_count do
    let attr_name = gen_ascii_name state in
    if not (Hashtbl.mem seen attr_name) then (
      Hashtbl.add seen attr_name ();
      let quote = if Random.State.bool state then '"' else '\'' in
      let ws = pick state [| " "; "\t"; "\n"; "\r\n" |] in
      let eq = pick state [| "="; " = "; "\t=\r\n" |] in
      Buffer.add_string buf ws;
      Buffer.add_string buf attr_name;
      Buffer.add_string buf eq;
      Buffer.add_char buf quote;
      Buffer.add_string buf (gen_attr_value state ~quote);
      Buffer.add_char buf quote)
  done;
  let empty_tag = depth <= 0 && Random.State.bool state in
  if empty_tag then (
    if Random.State.bool state then Buffer.add_char buf ' ';
    Buffer.add_string buf "/>")
  else (
    Buffer.add_char buf '>';
    let child_count = Random.State.int state 5 in
    for _ = 1 to child_count do
      match Random.State.int state 6 with
      | 0 | 1 -> Buffer.add_string buf (pick state xml_text_fragments)
      | 2 ->
          Buffer.add_string buf "<![CDATA[";
          Buffer.add_string buf (pick state xml_cdata_fragments);
          Buffer.add_string buf "]]>"
      | 3 -> Buffer.add_string buf (pick state xml_comments)
      | 4 -> Buffer.add_string buf (pick state xml_pis)
      | _ ->
          if depth > 0 then
            Buffer.add_string buf (gen_valid_element state (depth - 1))
          else Buffer.add_string buf (pick state xml_text_fragments)
    done;
    Buffer.add_string buf "</";
    Buffer.add_string buf name;
    if Random.State.bool state then Buffer.add_char buf ' ';
    Buffer.add_char buf '>');
  Buffer.contents buf

let gen_valid_xml state =
  let encoding_kind = Random.State.int state 4 in
  let with_decl = Random.State.bool state in
  let decl =
    if not with_decl then ""
    else
      let q = if Random.State.bool state then "\"" else "'" in
      let enc_part =
        if Random.State.bool state then
          let enc_name =
            match encoding_kind with
            | 0 | 1 -> pick state [| "UTF-8"; "utf-8"; "Utf-8" |]
            | _ -> pick state [| "UTF-16"; "utf-16"; "Utf-16" |]
          in
          " encoding=" ^ q ^ enc_name ^ q
        else ""
      in
      let sd_part =
        match Random.State.int state 3 with
        | 0 -> ""
        | 1 -> " standalone=" ^ q ^ "yes" ^ q
        | _ -> " standalone=" ^ q ^ "no" ^ q
      in
      "<?xml version=" ^ q ^ "1.0" ^ q ^ enc_part ^ sd_part ^ "?>"
  in
  let misc () =
    match Random.State.int state 4 with
    | 0 -> ""
    | 1 -> pick state [| " "; "\r\n"; "\r\t" |]
    | 2 -> pick state xml_comments
    | _ -> pick state xml_pis
  in
  let body = gen_valid_element state (1 + Random.State.int state 3) in
  let doc = decl ^ misc () ^ body ^ misc () in
  match encoding_kind with
  | 0 -> doc
  | 1 -> "\xEF\xBB\xBF" ^ doc
  | 2 -> utf16_encode ~big_endian:false doc
  | _ -> utf16_encode ~big_endian:true doc

let malformed_xml_samples =
  [|
    "";
    "   \t\r\n";
    "<!-- comment only -->";
    "<a>";
    "<a><b></a>";
    "<a></b>";
    "<a></A>";
    "<a><b></a></b>";
    "<a/><b/>";
    "<a/>trailing";
    "leading<a/>";
    "<a/></a>";
    "<!DOCTYPE a><a/>";
    "<?xml version=\"1.0\"?><!DOCTYPE a [<!ENTITY x \"1\">]><a/>";
    "<?xml?><a/>";
    "<?xml version=\"2.0\"?><a/>";
    "<?xml version=\"1.\"?><a/>";
    "<?xml encoding=\"UTF-8\" version=\"1.0\"?><a/>";
    "<?xml version=\"1.0\" standalone=\"maybe\"?><a/>";
    " <?xml version=\"1.0\"?><a/>";
    "<?XML version=\"1.0\"?><a/>";
    "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><a/>";
    "<?xml version=\"1.0\" encoding=\"UTF-16LE\"?><a/>";
    "<?xml version=\"1.0\" encoding=\"UTF-16\"?><a/>";
    "\xFF\xFE\x3C\x00\x3F\x00\x78\x00\x6D\x00\x6C\x00\x20\x00\x76\x00\x65\x00\x72\x00\x73\x00\x69\x00\x6F\x00\x6E\x00\x3D\x00\x22\x00\x31\x00\x2E\x00\x30\x00\x22\x00\x20\x00\x65\x00\x6E\x00\x63\x00\x6F\x00\x64\x00\x69\x00\x6E\x00\x67\x00\x3D\x00\x22\x00\x55\x00\x54\x00\x46\x00\x2D\x00\x38\x00\x22\x00\x3F\x00\x3E\x00\x3C\x00\x61\x00\x2F\x00\x3E\x00";
    "<a x=\"1\" x=\"2\"/>";
    "<a ns:x=\"1\" ns:x=\"2\"/>";
    "<a x=\"a<b\"/>";
    "<a x=\"a&b\"/>";
    "<a x=\"1\"y=\"2\"/>";
    "<a>&unknown;</a>";
    "<a>&LT;</a>";
    "<a>&#0;</a>";
    "<a>&#11;</a>";
    "<a>&#xD800;</a>";
    "<a>&#xFFFE;</a>";
    "<a>&#xFFFF;</a>";
    "<a>&#x110000;</a>";
    "<a>&#;</a>";
    "<a>&#x;</a>";
    "<a>&#X41;</a>";
    "<a>]]></a>";
    "<a>foo]]>bar</a>";
    "<![CDATA[x]]><a/>";
    "<a><![CDATA[unclosed</a>";
    "<!-- a -- b --><a/>";
    "<!-- a ---><a/>";
    "<!---><a/>";
    "<!-- unclosed";
    "<a>\x80</a>";
    "<a>\xC0\xAF</a>";
    "<a>\xED\xA0\x80</a>";
    "<a>\xF4\x90\x80\x80</a>";
    "<a/>\xE2\x82";
    "<a>\x00</a>";
    "<a>\x0B</a>";
    "<a>\xEF\xBF\xBE</a>";
    "<a>\xEF\xBF\xBF</a>";
    "\xFE\xFF\x00\x3C\x00\x61\x00\x3E\xD8\x00\x00\x41\x00\x3C\x00\x2F\x00\x61\x00\x3E";
    "\xFF\xFE\x3C\x00\x61\x00\x3E\x00\x00\xDC\x3C\x00\x2F\x00\x61\x00\x3E\x00";
    "\xFF\xFE\x3C\x00\x61\x00\x2F\x00\x3E\x00\x00";
    "\xFE\xFF\x00";
  |]

let mutate_xml state bytes =
  let n = String.length bytes in
  if n <= 1 then "<a"
  else
    match Random.State.int state 4 with
    | 0 ->
        let cut = 1 + Random.State.int state (n - 1) in
        String.sub bytes 0 cut
    | 1 ->
        let i = Random.State.int state n in
        String.sub bytes 0 i ^ "<" ^ String.sub bytes i (n - i)
    | 2 ->
        let i = Random.State.int state n in
        String.sub bytes 0 i ^ "\x00" ^ String.sub bytes i (n - i)
    | _ -> bytes ^ "junk"

let gen_malformed_xml state =
  if Random.State.int state 3 = 0 then mutate_xml state (gen_valid_xml state)
  else pick state malformed_xml_samples

let rec element_to_json (e : Sinter_xml.element) : Yojson.Basic.t =
  `Assoc
    [
      ("attrs", `Assoc (List.map (fun (k, v) -> (k, `String v)) e.attributes));
      ( "children",
        `List
          (List.map
             (function
               | Sinter_xml.Element child -> element_to_json child
               | Sinter_xml.Text s -> `String s)
             e.children) );
      ("name", `String e.name);
    ]

let xml_vector_of_bytes bytes : Yojson.Basic.t =
  let input = `Assoc [ ("bytes_hex", `String (hex_of_bytes bytes)) ] in
  match Sinter_xml.read bytes with
  | Ok root ->
      `Assoc
        [
          ("group", `String "xml-read");
          ("input", input);
          ("result", `String "valid");
          ("values", `Assoc [ ("root", element_to_json root) ]);
        ]
  | Error _ ->
      `Assoc
        [
          ("group", `String "xml-read");
          ("input", input);
          ("result", `String "invalid");
          ("values", `Assoc []);
        ]

let generate_xml ~count state =
  List.init count (fun i ->
      let bytes =
        if i mod 3 = 2 then gen_malformed_xml state else gen_valid_xml state
      in
      xml_vector_of_bytes bytes)

module Path = Sinter_paths.Path
module Glob = Sinter_paths.Glob
module Path_set = Sinter_paths.Path_set

let concat_picks state count pieces =
  String.concat "" (List.init count (fun _ -> pick state pieces))

let path_pieces =
  [|
    "a";
    "b";
    "A";
    "/";
    "/";
    ".";
    "..";
    "...";
    " ";
    "\t";
    "\n";
    "\r";
    "\000";
    "\\";
    "*";
    "\xc3\xa9";
    "e\xcc\x81";
    "\xf0\x9f\x92\xa1";
  |]

let glob_pieces =
  [|
    "a";
    "b";
    "*";
    "*";
    "**";
    "/";
    "/";
    ".";
    "..";
    "!";
    "?";
    "[";
    "]";
    "{";
    "}";
    "\\";
    "\000";
    "\n";
    " ";
    "\xc3\xa9";
  |]

let segment_names = [| "a"; "b"; "A"; ".x"; "..."; "\xc3\xa9"; "a b"; "x.md" |]

let random_valid_path state =
  String.concat "/"
    (List.init
       (1 + Random.State.int state 4)
       (fun _ -> pick state segment_names))

let glob_segment_pieces = [| "a"; "b"; "*"; "."; "x"; "\xc3\xa9"; "A" |]

let random_glob_segment state =
  match Random.State.int state 5 with
  | 0 -> "**"
  | _ ->
      let rec segment () =
        let text =
          concat_picks state (1 + Random.State.int state 4) glob_segment_pieces
        in
        let rec single_stars index =
          index + 1 >= String.length text
          || (not (text.[index] = '*' && text.[index + 1] = '*'))
             && single_stars (index + 1)
        in
        if text = "." || text = ".." || not (single_stars 0) then segment ()
        else text
      in
      segment ()

let random_valid_glob state =
  let segments =
    List.init
      (1 + Random.State.int state 4)
      (fun _ -> random_glob_segment state)
  in
  String.concat "/" segments ^ if Random.State.int state 4 = 0 then "/" else ""

let text_of_bytes bytes = decode_valid_text bytes

let string_line ~form ~group input result =
  `Assoc
    [
      ("form", `String form);
      ("group", `String group);
      ("input", input);
      ("result", `String result);
    ]

let path_line text =
  string_line ~form:"#path-vector@r1" ~group:"paths" (`String text)
    (match Path.of_text (text_of_bytes text) with
    | Ok _ -> "valid"
    | Error _ -> "invalid")

let glob_line text =
  string_line ~form:"#glob-vector@r1" ~group:"globs" (`String text)
    (match Glob.of_text (text_of_bytes text) with
    | Ok _ -> "valid"
    | Error _ -> "invalid")

let valid_glob text =
  match Glob.of_text (text_of_bytes text) with
  | Ok glob -> glob
  | Error _ -> invalid_arg "a generated glob is not valid"

let valid_path text =
  match Path.of_text (text_of_bytes text) with
  | Ok path -> path
  | Error _ -> invalid_arg "a generated path is not valid"

let match_line ~glob ~path =
  string_line ~form:"#glob-match-vector@r1" ~group:"matches"
    (`Assoc [ ("glob", `String glob); ("path", `String path) ])
    (if Glob.matches (valid_glob glob) (valid_path path) then "matches"
     else "does not match")

let path_set_of members =
  match Path_set.of_texts (List.map text_of_bytes members) with
  | Error _ -> None
  | Ok set -> Result.to_option (Path_set.validate set)

let members_json members = `List (List.map (fun m -> `String m) members)

let path_set_line members =
  string_line ~form:"#path-set-vector@r1" ~group:"path-sets"
    (members_json members)
    (match path_set_of members with Some _ -> "valid" | None -> "invalid")

let random_members state =
  let member () =
    let glob =
      if Random.State.int state 6 = 0 then
        concat_picks state (1 + Random.State.int state 4) glob_pieces
      else random_valid_glob state
    in
    if Random.State.int state 3 = 0 then "!" ^ glob else glob
  in
  let members = List.init (Random.State.int state 4) (fun _ -> member ()) in
  match members with
  | first :: _ when Random.State.int state 5 = 0 -> members @ [ first ]
  | _ -> members

let rec random_valid_members state =
  let members = random_members state in
  match path_set_of members with
  | Some _ -> members
  | None -> random_valid_members state

let membership_line ~members ~path =
  let set =
    match path_set_of members with
    | Some set -> set
    | None -> invalid_arg "a generated path set is not valid"
  in
  string_line ~form:"#membership-vector@r1" ~group:"memberships"
    (`Assoc [ ("path", `String path); ("path-set", members_json members) ])
    (if Path_set.mem set (valid_path path) then "in the set"
     else "not in the set")

type file =
  | Directory of { entries : (string * file) list; read : bool; search : bool }
  | Regular of { content : string; read : bool }
  | Link of string
  | Fifo

let file_names = [| "a"; "b"; "d"; "x.md"; "\xc3\xa9" |]

let contents =
  [| "hi"; ""; "\xff\xfe"; "\xc3\xa9"; "a\r\nb"; "\xef\xbb\xbfx"; "\xc3" |]

let references = [| "a"; "../a"; "d/a"; "/"; "missing" |]

let rec random_file state depth =
  match Random.State.int state (if depth = 0 then 3 else 4) with
  | 0 ->
      Regular
        { content = pick state contents; read = Random.State.int state 8 > 0 }
  | 1 -> Link (pick state references)
  | 2 -> Fifo
  | _ -> random_directory state (depth - 1)

and random_directory state depth =
  let entries =
    List.sort_uniq
      (fun (a, _) (b, _) -> String.compare a b)
      (List.init (Random.State.int state 4) (fun _ ->
           (pick state file_names, random_file state depth)))
  in
  Directory
    {
      entries;
      read = Random.State.int state 10 > 0;
      search = Random.State.int state 10 > 0;
    }

let payload bytes =
  if String.is_valid_utf_8 bytes then `String bytes
  else `Assoc [ ("hex", `String (hex_of_bytes bytes)) ]

let rec file_json = function
  | Directory { entries; read; search } ->
      `Assoc
        ([
           ("type", `String "directory");
           ( "entries",
             `List
               (List.map
                  (fun (name, file) ->
                    `Assoc [ ("name", payload name); ("file", file_json file) ])
                  entries) );
         ]
        @ (if read then [] else [ ("read", `Bool false) ])
        @ if search then [] else [ ("search", `Bool false) ])
  | Regular { content; read } ->
      `Assoc
        ([ ("type", `String "regular file"); ("content", payload content) ]
        @ if read then [] else [ ("read", `Bool false) ])
  | Link reference ->
      `Assoc
        [ ("type", `String "symbolic link"); ("reference", payload reference) ]
  | Fifo -> `Assoc [ ("type", `String "FIFO special file") ]

let rec needs_of = function
  | Directory { entries; read; search } ->
      List.concat_map
        (fun (name, file) ->
          (if String.exists (fun c -> Char.code c >= 0x80) name then
             [ "names-kept" ]
           else [])
          @ needs_of file)
        entries
      @ if read && search then [] else [ "no-privilege" ]
  | Regular { read; _ } -> if read then [] else [ "no-privilege" ]
  | Link _ | Fifo -> []

let rec store path = function
  | Directory { entries; read; search } ->
      Unix.mkdir path 0o700;
      List.iter
        (fun (name, file) -> store (Filename.concat path name) file)
        entries;
      Unix.chmod path
        ((if read then 0o400 else 0) lor 0o200 lor if search then 0o100 else 0)
  | Regular { content; read } ->
      Out_channel.with_open_bin path (fun channel ->
          Out_channel.output_string channel content);
      Unix.chmod path (if read then 0o600 else 0o200)
  | Link reference -> Unix.symlink reference path
  | Fifo -> Unix.mkfifo path 0o600

let rec remove path =
  match Unix.lstat path with
  | { Unix.st_kind = Unix.S_DIR; _ } ->
      Unix.chmod path 0o700;
      Array.iter
        (fun name -> remove (Filename.concat path name))
        (Sys.readdir path);
      Unix.rmdir path
  | _ -> Unix.unlink path
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()

let read_in_tree tree text =
  let base = Filename.temp_dir "gen-diff-files" "" in
  let root = Filename.concat base "root" in
  Fun.protect
    ~finally:(fun () -> remove base)
    (fun () ->
      store root tree;
      Sinter_file_read.read ~root (text_of_bytes text))

let outcome_json = function
  | Ok Sinter_file_read.Invalid -> ("invalid", `Assoc [])
  | Ok (Sinter_file_read.Found text) ->
      ("found", `Assoc [ ("text", `String (Text.encode text)) ])
  | Ok Sinter_file_read.No_file -> ("no file", `Assoc [])
  | Ok Sinter_file_read.Symbolic_link -> ("symbolic link", `Assoc [])
  | Ok Sinter_file_read.Not_a_regular_file -> ("not a regular file", `Assoc [])
  | Ok Sinter_file_read.Not_utf_8 -> ("not UTF-8", `Assoc [])
  | Ok Sinter_file_read.Cannot_read -> ("cannot read", `Assoc [])
  | Error _ -> invalid_arg "a generated file read gave no result"

let file_read_line state =
  let tree =
    match random_directory state 2 with
    | Directory directory ->
        Directory { directory with read = true; search = true }
    | other -> other
  in
  let text =
    match Random.State.int state 6 with
    | 0 -> concat_picks state (1 + Random.State.int state 4) path_pieces
    | _ ->
        String.concat "/"
          (List.init
             (1 + Random.State.int state 3)
             (fun _ -> pick state file_names))
  in
  let result, values = outcome_json (read_in_tree tree text) in
  let needs = List.sort_uniq String.compare (needs_of tree) in
  `Assoc
    ([
       ("form", `String "#file-read-vector@r1");
       ("group", `String "file-reads");
       ("input", `Assoc [ ("text", `String text); ("tree", file_json tree) ]);
       ("result", `String result);
       ("values", values);
     ]
    @
    if needs = [] then []
    else [ ("needs", `List (List.map (fun n -> `String n) needs)) ])

let generate_files ~count state =
  let rec go index left acc =
    if left <= 0 then List.rev acc
    else
      match index mod 6 with
      | 0 ->
          go (index + 1) (left - 1)
            (path_line
               (if Random.State.bool state then random_valid_path state
                else concat_picks state (Random.State.int state 6) path_pieces)
            :: acc)
      | 1 ->
          go (index + 1) (left - 1)
            (glob_line
               (if Random.State.bool state then random_valid_glob state
                else concat_picks state (Random.State.int state 6) glob_pieces)
            :: acc)
      | 2 when left >= 2 ->
          let glob = random_valid_glob state in
          let path = random_valid_path state in
          go (index + 1) (left - 2)
            (match_line ~glob ~path :: glob_line glob :: acc)
      | 3 ->
          go (index + 1) (left - 1) (path_set_line (random_members state) :: acc)
      | 4 when left >= 2 ->
          let members = random_valid_members state in
          let path = random_valid_path state in
          go (index + 1) (left - 2)
            (membership_line ~members ~path :: path_set_line members :: acc)
      | 5 -> go (index + 1) (left - 1) (file_read_line state :: acc)
      | _ ->
          go (index + 1) (left - 1) (path_line (random_valid_path state) :: acc)
  in
  go 0 count []

let id_unlimited =
  { Markdown_limits.size = max_int; brackets = max_int; containers = max_int }

let id_optional name = function Some v -> [ (name, `String v) ] | None -> []

let id_slug_fields slug =
  ("slug", `String slug)
  :: id_optional "custom-namespace" (Target.custom_namespace slug)

let id_target_fields = function
  | Target.Internal { kind_word; slug; part_name; revision } ->
      id_optional "kind-word" (Option.map Kind_word.to_string kind_word)
      @ (match slug with Some s -> id_slug_fields s | None -> [])
      @ id_optional "part-name" part_name
      @ [ ("revision", `String revision) ]
  | Target.External { kind_word; namespace_name; id; part_name } ->
      id_optional "kind-word" (Option.map Kind_word.to_string kind_word)
      @ [ ("namespace-name", `String namespace_name); ("id", `String id) ]
      @ id_optional "part-name" part_name

let id_tag_fields tag =
  let word =
    ("tag-word", `String (Tag_word.to_string (Tag_line.tag_word tag)))
  in
  let kind k = ("tag-line-kind", `String k) in
  let desc d = ("inline-description", `String d) in
  match tag with
  | Tag_line.Declaration { slug; part_name; revision; inline_description; _ } ->
      [ word; kind "declaration"; desc inline_description ]
      @ id_slug_fields slug
      @ id_optional "part-name" part_name
      @ id_optional "revision" revision
  | Tag_line.Citation { entries; inline_description; _ } ->
      [
        word;
        kind "citation";
        desc inline_description;
        ( "entries",
          `List (List.map (fun e -> `Assoc (id_target_fields e)) entries) );
      ]
  | Tag_line.Status_tag { inline_description; _ } ->
      [ word; kind "status tag"; desc inline_description ]
  | Tag_line.Extern { kind_word; part_name; inline_description } ->
      [
        word;
        kind "directive";
        ("kind-word", `String (Kind_word.to_string kind_word));
        ("part-name", `String part_name);
        desc inline_description;
      ]
  | Tag_line.Ack { slug; subject; hash_prefix } ->
      [ word; kind "directive" ]
      @ id_slug_fields slug
      @ [ ("subject", `String subject); ("hash-prefix", `String hash_prefix) ]
  | Tag_line.Example { inline_description } ->
      [ word; kind "example tag"; desc inline_description ]

let id_line_result_fields = function
  | Tag_line.Not_a_tag_line -> ("not a tag line", `Assoc [])
  | Tag_line.Other_tag_word word ->
      ("other tag word", `Assoc [ ("tag-word", `String word) ])
  | Tag_line.Invalid word ->
      ("invalid", `Assoc [ ("tag-word", `String (Tag_word.to_string word)) ])
  | Tag_line.Valid tag -> ("valid", `Assoc (id_tag_fields tag))

let id_link_json (link : Inline_citation.link) =
  match link.result with
  | Inline_citation.Not_an_inline_citation ->
      `Assoc
        [ ("result", `String "not an inline citation"); ("values", `Assoc []) ]
  | Inline_citation.Invalid ->
      `Assoc [ ("result", `String "invalid"); ("values", `Assoc []) ]
  | Inline_citation.Valid { target; link_text } ->
      `Assoc
        [
          ("result", `String "valid");
          ( "values",
            `Assoc (("link-text", `String link_text) :: id_target_fields target)
          );
        ]

let id_valid_binding state =
  let pool =
    [|
      [||];
      [| "gh" |];
      [| "gh"; "rfc" |];
      [| "gh"; "rfc"; "acme" |];
      [| "jira"; "my-tracker"; "sinter" |];
    |]
  in
  let names = Array.to_list (pick state pool) in
  match Binding.make names with
  | Ok binding -> (names, binding)
  | Error _ -> invalid_arg "generated valid binding failed"

let id_binding_json names = `List (List.map (fun s -> `String s) names)
let id_segments = [| "a"; "docs"; "size-limit"; "Catalog_1"; "v2.0"; "x-9" |]
let id_slugs = [| "docs"; "catalog"; "billing/auth"; "a/b/c"; "gh/42"; "Auth" |]
let id_labels = [| "r1"; "r2"; "v1"; "2026-01"; "draft-2"; "a^b" |]
let id_bad_labels = [| "r\"1"; "r\\1"; "r@1"; "r=1"; "r#1"; "r}1"; "*"; "" |]

let id_kinds =
  [| "atom"; "decision"; "design"; "req"; "schema"; "spec"; "term" |]

let id_indent state = pick state [| ""; ""; " "; "\t"; "  " |]
let id_gap state = pick state [| " "; "\t"; "  " |]

let id_desc state =
  pick state [| ""; ""; "A note."; "  keep  "; "x \xc3\xa9"; "{}" |]

let id_gen_binding_vector state =
  let valid_names =
    [| "gh"; "rfc"; "acme"; "my-tracker"; "z0-9z"; "sinter" |]
  in
  let invalid_names =
    [| "GH"; "my--tracker"; "9ns"; "a-"; "-a"; "a_b"; "a/b"; ""; "\xc3\xa9" |]
  in
  let n = Random.State.int state 4 in
  let seen = Hashtbl.create 8 in
  let items = ref [] in
  let make_invalid = Random.State.bool state in
  for i = 0 to n - 1 do
    let candidate =
      if make_invalid && i = 0 then pick state invalid_names
      else pick state valid_names
    in
    if not (Hashtbl.mem seen candidate) then (
      Hashtbl.add seen candidate ();
      items := candidate :: !items)
  done;
  let names = List.rev !items in
  let result =
    match Binding.make names with Ok _ -> "valid" | Error _ -> "invalid"
  in
  `Assoc
    [
      ("form", `String "#binding-vector@r1");
      ("group", `String "bindings");
      ("input", id_binding_json names);
      ("result", `String result);
      ("values", `Assoc []);
    ]

let id_one_line_vector ~group names binding line_text =
  let text = decode_valid_text line_text in
  match Tag_line.read binding text with
  | [ input ] ->
      let result, values = id_line_result_fields input.result in
      `Assoc
        [
          ("form", `String "#tag-line-vector@r1");
          ("group", `String group);
          ( "input",
            `Assoc
              [
                ("binding", id_binding_json names); ("text", `String line_text);
              ] );
          ("result", `String result);
          ("values", values);
        ]
  | _ -> invalid_arg ("expected one line input for " ^ group)

let id_gen_other_line_vector state =
  let names, binding = id_valid_binding state in
  let line =
    pick state
      [|
        "Plain prose line.";
        "   ";
        "\xc2\xa0@req a@r1";
        "x@req a@r1";
        "@param x The input.";
        "@Req a@r1";
        "@reqs a@r1";
        "@ alone";
        "@deferred Later.";
        "@rejected Replaced.";
        "@finding-class a@r1";
        "@req-x a@r1";
        "  @9 x";
      |]
  in
  id_one_line_vector ~group:"other-lines" names binding line

let id_gen_declaration_vector state =
  let names, binding = id_valid_binding state in
  let word =
    pick state
      [| "@atom"; "@decision"; "@design"; "@req"; "@schema"; "@spec"; "@term" |]
  in
  let indent = id_indent state in
  let gap = id_gap state in
  let slug = pick state id_slugs in
  let part = pick state id_segments in
  let label =
    if Random.State.int state 4 = 0 then pick state id_bad_labels
    else pick state id_labels
  in
  let target =
    match Random.State.int state 5 with
    | 0 -> slug ^ "@" ^ label
    | 1 -> slug ^ "#" ^ part ^ "@" ^ label
    | 2 -> slug
    | 3 -> slug ^ "=" ^ label
    | _ -> "#" ^ part ^ "@" ^ label
  in
  let desc = id_desc state in
  let tail = if desc = "" then "" else " " ^ desc in
  let line = indent ^ word ^ gap ^ target ^ tail in
  id_one_line_vector ~group:"declarations" names binding line

let id_gen_single_target state ~allow_star =
  let kw =
    if Random.State.int state 3 = 0 then pick state id_kinds ^ ":" else ""
  in
  let rev =
    if allow_star && Random.State.int state 3 = 0 then "*"
    else pick state id_labels
  in
  match Random.State.int state 10 with
  | 0 -> kw ^ pick state id_slugs ^ "@" ^ rev
  | 1 -> kw ^ pick state id_slugs ^ "#" ^ pick state id_segments ^ "@" ^ rev
  | 2 -> kw ^ "#" ^ pick state id_segments ^ "@" ^ rev
  | 3 -> kw ^ "gh/" ^ string_of_int (1 + Random.State.int state 99)
  | 4 -> kw ^ "rfc/8259#" ^ pick state id_segments
  | 5 -> kw ^ "gh/42@r1"
  | 6 -> kw ^ "gh@r1/x"
  | 7 -> kw ^ "gh#x/y"
  | 8 -> "req:0123456789abcdef0123456789abcdef"
  | _ -> pick state id_slugs ^ "[offsets]"

let id_gen_citation_vector state =
  let names, binding = id_valid_binding state in
  let word =
    pick state
      [| "@cites"; "@refines"; "@satisfies"; "@supersedes"; "@verifies" |]
  in
  let allow_star = Random.State.bool state in
  let indent = id_indent state in
  let gap = id_gap state in
  let target =
    match Random.State.int state 5 with
    | 0 -> id_gen_single_target state ~allow_star
    | 1 ->
        let a = id_gen_single_target state ~allow_star in
        let b = id_gen_single_target state ~allow_star in
        let trailing = if Random.State.bool state then "," else "" in
        "{" ^ a ^ ", " ^ b ^ trailing ^ "}"
    | 2 ->
        let prefix =
          if Random.State.bool state then pick state id_slugs else ""
        in
        let rev = if allow_star then "*" else pick state id_labels in
        prefix ^ "#{" ^ pick state id_segments ^ "@" ^ rev ^ ", "
        ^ pick state id_segments ^ "@r2}"
    | 3 -> pick state id_slugs ^ "{" ^ pick state id_segments ^ "@r1}"
    | _ -> "{#dup@r1, req:#dup@r2}"
  in
  let desc = id_desc state in
  let tail = if desc = "" then "" else " " ^ desc in
  let line = indent ^ word ^ gap ^ target ^ tail in
  id_one_line_vector ~group:"citations" names binding line

let id_gen_status_vector state =
  let names, binding = id_valid_binding state in
  let line =
    pick state
      [|
        "@deprecated";
        "  @deprecated\tReason.";
        "@deprecated  a  b  ";
        "@deprecated.";
        "@deprecated\r";
        "@deprecated\r\n";
      |]
  in
  id_one_line_vector ~group:"status-tags" names binding line

let id_gen_directive_vector state =
  let names, binding = id_valid_binding state in
  let line =
    if Random.State.bool state then
      pick state
        [|
          "@extern spec:descriptor";
          "@extern req:part-1 A description.";
          "@extern atom:gh";
          "@extern spec:descriptor@r1";
          "@extern descriptor";
          "@extern spec:a/b";
          "@extern finding-class:x";
          "@extern";
        |]
    else
      pick state
        [|
          "@ack retired docs#size@r2 3f2a9c1d";
          "@ack acme/retired x 3f2a9c1d  ";
          "@ack sinter x 01234567";
          "@ack sinter/retired x 3f2a9c1d";
          "@ack retired 3f2a9c1d";
          "@ack Retired x 3f2a9c1d";
          "@ack a/b/c x 3f2a9c1d";
          "@ack retired a \t b \t 3f2a9c1d\t";
          "@ack retired x 3F2A9C1D";
          "@ack retired x 3f2a9c";
          "@ack";
        |]
  in
  id_one_line_vector ~group:"directives" names binding line

let id_gen_example_vector state =
  let names, binding = id_valid_binding state in
  let line =
    pick state
      [|
        "@example";
        "@example\r\n";
        "@example A short example.  ";
        "  @example\tTabbed example.";
        "@example.";
        "@example: text";
      |]
  in
  id_one_line_vector ~group:"examples" names binding line

let id_gen_continuation_vector state =
  let names, binding = id_valid_binding state in
  let text_str =
    pick state
      [|
        "@cites {\n  #a@r1,\n  #b@r2,\n} note";
        "@cites catalog#{\n  size@r1,\n  descriptor@r2\n}\n@req x@r1";
        "@cites {docs@r1,\n@example text";
        "@example {\nx";
        "@cites {\n\n#a@r1}";
        "@verifies {#a@r1,\n  gh/42\n}\nplain";
        "@ack retired subj\n3f2a9c1d";
        "@cites {a@r1} {\n#b@r1}";
      |]
  in
  let inputs =
    List.map
      (fun (inp : Tag_line.input) ->
        let result, values = id_line_result_fields inp.result in
        `Assoc [ ("result", `String result); ("values", values) ])
      (Tag_line.read binding (decode_valid_text text_str))
  in
  `Assoc
    [
      ("form", `String "#continuation-line-vector@r1");
      ("group", `String "continuation-lines");
      ( "input",
        `Assoc
          [ ("binding", id_binding_json names); ("text", `String text_str) ] );
      ("values", `Assoc [ ("inputs", `List inputs) ]);
    ]

let id_gen_inline_target state =
  match Random.State.int state 5 with
  | 0 -> "sinter:" ^ id_gen_single_target state ~allow_star:true
  | 1 ->
      pick state
        [|
          "sinter:docs@r1";
          "sinter:req:catalog#size@r2";
          "sinter:gh/42";
          "sinter:rfc/8259#section-6";
          "sinter:billing/auth@*";
        |]
  | 2 ->
      pick state
        [|
          "sinter:gh@r1/x";
          "sinter:gh#x/y";
          "sinter:gh/42@r1";
          "sinter:docs=r1";
          "sinter:req:0123456789abcdef0123456789abcdef";
          "sinter:acme/review:0123456789abcdef0123456789abcdef";
        |]
  | 3 -> "https://example.com"
  | _ -> ""

let id_gen_inline_link_text state =
  pick state
    [|
      "the limit";
      "*the* limit";
      "`code`";
      "&nbsp;";
      "caf\xc3\xa9 \xf0\x9f\x98\x80";
      "b\x00";
      "\x00";
      "a\rb";
      "a\r\nb";
      "a\n    > b";
      "a\r\n    > b";
      "<https://example.com>";
    |]

let id_gen_inline_vector state =
  let names, binding = id_valid_binding state in
  let bom = if Random.State.int state 4 = 0 then "\xef\xbb\xbf" else "" in
  let lead =
    pick state
      [|
        "";
        "";
        "\x00\x00\x00 ";
        "\xf0\x9f\x98\x80\x00\xc3\xa9\x00";
        "See \xc3\xa9 ";
      |]
  in
  let dest1 = id_gen_inline_target state in
  let dest2 = id_gen_inline_target state in
  let body =
    match Random.State.int state 11 with
    | 0 ->
        lead ^ Printf.sprintf "[%s](%s)" (id_gen_inline_link_text state) dest1
    | 1 ->
        lead
        ^ Printf.sprintf "[%s](%s) \x00[%s](%s)"
            (id_gen_inline_link_text state)
            dest1
            (id_gen_inline_link_text state)
            dest2
    | 2 ->
        let alt = pick state [| "a"; " "; "\xc3\xa9"; "\x00" |] in
        lead ^ Printf.sprintf "[![%s](i.png)](%s)" alt dest1
    | 3 -> lead ^ Printf.sprintf "[a ![i](y\n) b](%s)" dest1
    | 4 ->
        let br = pick state [| "\n"; "\r\n"; "\r" |] in
        lead ^ Printf.sprintf "[a ![b][c%s    > d]](%s)\n\n[c > d]: i" br dest1
    | 5 ->
        let empty_dest = pick state [| "[x]()"; "[x](<>)" |] in
        lead
        ^ Printf.sprintf "%s [%s](%s)" empty_dest
            (id_gen_inline_link_text state)
            dest1
    | 6 ->
        let item = pick state [| "- "; "1. " |] in
        let br = pick state [| "\n  "; "\r\n  "; "\n      > " |] in
        Printf.sprintf "%s%s[the%slimit](%s)" item lead br dest1
    | 7 ->
        let inner =
          pick state [| "> [a\n> b]"; "> [a\n>     > b]"; "> [a\r> b]" |]
        in
        Printf.sprintf "%s(%s)" inner dest1
    | 8 ->
        let target = id_gen_single_target state ~allow_star:true in
        lead ^ Printf.sprintf "<sinter:%s>" target
    | 9 ->
        let ref_dest = if dest2 = "" then "<>" else dest2 in
        lead
        ^ Printf.sprintf "![img](%s) [%s][r]\n\n[r]: %s" dest1
            (id_gen_inline_link_text state)
            ref_dest
    | _ -> "```\n[x](sinter:docs@r1)\n```"
  in
  let text_str = bom ^ body in
  let links =
    match
      Inline_citation.read ~limits:id_unlimited binding
        (decode_valid_text text_str)
    with
    | Ok links -> List.map id_link_json links
    | Error _ -> invalid_arg "unlimited Markdown_limits failed"
  in
  `Assoc
    [
      ("form", `String "#inline-citation-vector@r1");
      ("group", `String "inline-citations");
      ( "input",
        `Assoc
          [ ("binding", id_binding_json names); ("text", `String text_str) ] );
      ("values", `Assoc [ ("links", `List links) ]);
    ]

let id_gen_canonical_vector state =
  let names = [ "gh"; "rfc" ] in
  let binding =
    match Binding.make names with
    | Ok b -> b
    | Error _ -> invalid_arg "standard binding failed"
  in
  let is_citation = Random.State.bool state in
  let text_str, targets =
    if is_citation then
      let line =
        pick state
          [|
            "@cites #notation@r1";
            "@cites req:catalog#size@r2";
            "@cites spec:catalog#size@*";
            "@cites catalog#{size@r1, descriptor@r2}";
            "@cites {gh/42, spec:rfc/8259#section-6}";
            "@supersedes billing/auth@r3";
          |]
      in
      match Tag_line.read binding (decode_valid_text line) with
      | [ { result = Tag_line.Valid (Tag_line.Citation { entries; _ }); _ } ] ->
          (line, entries)
      | _ -> invalid_arg "expected valid citation for canonical vector"
    else
      let md =
        pick state
          [|
            "[the notation](sinter:#notation@r1)";
            "[the size](sinter:spec:catalog#size@*)";
            "<sinter:spec:rfc/8259#section-6>";
            "See [issue](sinter:gh/42).";
          |]
      in
      match
        Inline_citation.read ~limits:id_unlimited binding (decode_valid_text md)
      with
      | Ok [ { result = Inline_citation.Valid { target; _ }; _ } ] ->
          (md, [ target ])
      | _ -> invalid_arg "expected one valid inline citation"
  in
  let slug =
    if Random.State.bool state then
      Some (pick state [| "docs"; "billing/auth" |])
    else None
  in
  let entry_kinds =
    List.map
      (fun _ ->
        if Random.State.bool state then
          Some (pick state (Array.of_list Kind_word.all))
        else None)
      targets
  in
  let forms =
    List.map2
      (fun target kind_word -> Canonical.entry ?slug ?kind_word target)
      targets entry_kinds
  in
  let entries_json =
    `List
      (List.map
         (function
           | Some kw ->
               `Assoc [ ("kind-word", `String (Kind_word.to_string kw)) ]
           | None -> `Assoc [])
         entry_kinds)
  in
  let input_fields =
    [
      ("binding", id_binding_json names);
      ("entries", entries_json);
      ("text", `String text_str);
    ]
    @ match slug with Some s -> [ ("slug", `String s) ] | None -> []
  in
  `Assoc
    [
      ("form", `String "#canonical-entry-vector@r1");
      ("group", `String "canonical-entries");
      ("input", `Assoc input_fields);
      ( "values",
        `Assoc [ ("forms", `List (List.map (fun s -> `String s) forms)) ] );
    ]

let generate_identifiers ~count state =
  List.init count (fun index ->
      match index mod 10 with
      | 0 -> id_gen_binding_vector state
      | 1 -> id_gen_other_line_vector state
      | 2 -> id_gen_declaration_vector state
      | 3 -> id_gen_citation_vector state
      | 4 -> id_gen_status_vector state
      | 5 -> id_gen_directive_vector state
      | 6 -> id_gen_example_vector state
      | 7 -> id_gen_continuation_vector state
      | 8 -> id_gen_inline_vector state
      | _ -> id_gen_canonical_vector state)

module Json = Sinter_json
module Toml_doc = Sinter_data_forms_toml.Data_forms_toml
module Hash = Sinter_hashes.Hash
module Vector_set = Sinter_test_vectors.Test_vector_set

let rec yojson_of_json : Json.t -> Yojson.Basic.t = function
  | Json.String text -> `String (Text.encode text)
  | Json.Integer number -> `Int number
  | Json.Boolean value -> `Bool value
  | Json.Array elements -> `List (List.map yojson_of_json elements)
  | Json.Object members ->
      `Assoc
        (List.map
           (fun (key, value) -> (Text.encode key, yojson_of_json value))
           members)

let df_line ~form ~group ~input ?result ?values () : Yojson.Basic.t =
  `Assoc
    (List.filter_map Fun.id
       [
         Some ("form", `String form);
         Some ("group", `String group);
         Some ("input", input);
         Option.map (fun result -> ("result", `String result)) result;
         Option.map (fun values -> ("values", values)) values;
       ])

let json_edge_points =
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
    0x2F;
    0x41;
    0x5C;
    0x61;
    0x7F;
    0xE9;
    0x301;
    0x2028;
    0xD7FF;
    0xE000;
    0xFEFF;
    0xFFFF;
    0x10000;
    0x1F600;
    0x10FFFF;
  |]

let json_text_bytes state =
  utf8_of_uchars
    (List.init (Random.State.int state 4) (fun _ ->
         Uchar.of_int
           (if Random.State.int state 3 = 0 then random_scalar state
            else pick state json_edge_points)))

let json_integers =
  [|
    0;
    1;
    -1;
    7;
    -42;
    1000;
    Json.max_integer;
    Json.min_integer;
    Json.max_integer - 1;
    4294967296;
  |]

let rec random_json state depth =
  match Random.State.int state (if depth >= 3 then 3 else 5) with
  | 0 -> Json.string (decode_valid_text (json_text_bytes state))
  | 1 -> (
      match
        Json.integer
          (if Random.State.bool state then pick state json_integers
           else Random.State.int state 2000 - 1000)
      with
      | Some value -> value
      | None -> Json.boolean true)
  | 2 -> Json.boolean (Random.State.bool state)
  | 3 ->
      Json.array
        (List.init (Random.State.int state 4) (fun _ ->
             random_json state (depth + 1)))
  | _ -> (
      let members =
        List.init (Random.State.int state 4) (fun _ ->
            ( decode_valid_text
                (if Random.State.bool state then
                   pick state [| "a"; "b"; "ab"; "" |]
                 else json_text_bytes state),
              random_json state (depth + 1) ))
      in
      match Json.object_ members with
      | Some value -> value
      | None -> Json.array [])

let json_space state =
  match Random.State.int state 8 with
  | 0 -> " "
  | 1 -> "\t"
  | 2 -> "\n"
  | 3 -> "\r\n "
  | _ -> ""

let hex_case state digits =
  if Random.State.bool state then String.uppercase_ascii digits else digits

let spell_string state text =
  let buffer = Buffer.create 16 in
  Buffer.add_char buffer '"';
  let escape_unit unit =
    Buffer.add_string buffer
      ("\\u" ^ hex_case state (Printf.sprintf "%04x" unit))
  in
  let rec go i =
    if i < String.length text then (
      let decoded = String.get_utf_8_uchar text i in
      let point = Uchar.to_int (Uchar.utf_decode_uchar decoded) in
      let length = Uchar.utf_decode_length decoded in
      let as_escape = Random.State.int state 4 = 0 in
      (match point with
      | 0x22 -> Buffer.add_string buffer "\\\""
      | 0x5C -> Buffer.add_string buffer "\\\\"
      | 0x08 ->
          Buffer.add_string buffer (if as_escape then "\\u0008" else "\\b")
      | 0x09 ->
          Buffer.add_string buffer (if as_escape then "\\u0009" else "\\t")
      | 0x0A ->
          Buffer.add_string buffer (if as_escape then "\\u000A" else "\\n")
      | 0x0C ->
          Buffer.add_string buffer (if as_escape then "\\u000c" else "\\f")
      | 0x0D ->
          Buffer.add_string buffer (if as_escape then "\\u000d" else "\\r")
      | 0x2F when as_escape -> Buffer.add_string buffer "\\/"
      | point when point < 0x20 -> escape_unit point
      | point when as_escape && point >= 0x10000 ->
          let offset = point - 0x10000 in
          escape_unit (0xD800 + (offset lsr 10));
          escape_unit (0xDC00 + (offset land 0x3FF))
      | point when as_escape -> escape_unit point
      | _ -> Buffer.add_string buffer (String.sub text i length));
      go (i + length))
  in
  go 0;
  Buffer.add_char buffer '"';
  Buffer.contents buffer

let shuffle state list =
  List.map snd
    (List.sort compare (List.map (fun x -> (Random.State.bits state, x)) list))

let rec spell_json state (value : Json.t) =
  let around text = json_space state ^ text ^ json_space state in
  match value with
  | Json.String text -> spell_string state (Text.encode text)
  | Json.Integer 0 when Random.State.int state 4 = 0 -> "-0"
  | Json.Integer number -> Int.to_string number
  | Json.Boolean b -> if b then "true" else "false"
  | Json.Array elements ->
      "["
      ^ String.concat ","
          (List.map (fun element -> around (spell_json state element)) elements)
      ^ json_space state ^ "]"
  | Json.Object members ->
      "{"
      ^ String.concat ","
          (List.map
             (fun (key, value) ->
               around (spell_string state (Text.encode key))
               ^ ":"
               ^ around (spell_json state value))
             (shuffle state members))
      ^ json_space state ^ "}"

let spelled_json state =
  json_space state ^ spell_json state (random_json state 0) ^ json_space state

let write_json_line state =
  let text = spelled_json state in
  match Json.read_json_text text with
  | Some value ->
      Some
        (df_line ~form:"#write-json-vector@r1" ~group:"write-json"
           ~input:(`String text)
           ~values:
             (`Assoc
                [
                  ( "canonical-byte-sequence",
                    `String (hex_of_bytes (Json.canonical_byte_sequence value))
                  );
                ])
           ())
  | None -> None

let json_samples =
  [|
    "null";
    "[null]";
    "1.0";
    "1e2";
    "-0";
    "01";
    "-";
    "9007199254740992";
    "-9007199254740991";
    "\"\\ud800\"";
    "\"\\udc00\\ud800\"";
    "\"\\ud83d\\ude00\"";
    "\"\\uD83D\\uDE00\"";
    "[1,]";
    "{\"a\":1,\"a\":2}";
    "{\"a\":1,\"\\u0061\":2}";
    " ";
    "";
    "\"\xff\"";
    "\"\xed\xa0\x80\"";
    "true false";
    "tru";
    "\"a\nb\"";
    "\"\x7f\"";
    "\xef\xbb\xbf{}";
    "{}\n";
    "{\"\xc3\xa9\":1,\"e\xcc\x81\":2}";
    "\"\\u00e9\"";
    "\"\\/\"";
    "\"\\x41\"";
    "\"\\u12\"";
    "\"\\u123G\"";
    "[[[]]]";
    "{\"a\":{\"b\":[true,false]}}";
  |]

let corrupt state bytes =
  let length = String.length bytes in
  let at = if length = 0 then 0 else Random.State.int state (length + 1) in
  let byte () =
    if Random.State.bool state then
      pick state
        [|
          '"'; '\\'; '{'; '}'; '['; ']'; ','; ':'; '='; '\n'; '#'; '.'; 'u'; '0';
        |]
    else Char.chr (Random.State.int state 256)
  in
  match Random.State.int state 3 with
  | 0 ->
      String.sub bytes 0 at
      ^ String.make 1 (byte ())
      ^ String.sub bytes at (length - at)
  | 1 when at < length ->
      String.sub bytes 0 at ^ String.sub bytes (at + 1) (length - at - 1)
  | _ when at < length ->
      String.sub bytes 0 at
      ^ String.make 1 (byte ())
      ^ String.sub bytes (at + 1) (length - at - 1)
  | _ -> bytes ^ String.make 1 (byte ())

let read_json_line state =
  let bytes =
    match Random.State.int state 4 with
    | 0 -> pick state json_samples
    | 1 -> corrupt state (spelled_json state)
    | _ -> spelled_json state
  in
  let result, values =
    match Json.read_json_text bytes with
    | Some value -> ("valid", `Assoc [ ("json-value", yojson_of_json value) ])
    | None -> ("invalid", `Assoc [])
  in
  df_line ~form:"#read-json-vector@r1" ~group:"read-json"
    ~input:(`String (hex_of_bytes bytes))
    ~result ~values ()

let toml_keys =
  [|
    "a"; "b"; "c-d"; "e_1"; "\"b c\""; "'lit'"; "\"\xc3\xa9\""; "\"\""; "1"; "x";
  |]

let toml_values =
  [|
    "1";
    "-17";
    "+5";
    "0";
    "-0";
    "1_000";
    "0x1f";
    "0o17";
    "0b101";
    "9223372036854775807";
    "-9223372036854775808";
    "9223372036854775808";
    "0x7fffffffffffffff";
    "0x8000000000000000";
    "1.5";
    "-0.0";
    "0.1";
    "6.02e23";
    "1e-3";
    "inf";
    "-inf";
    "nan";
    "+nan";
    "3.14159";
    "1e300";
    "99999999999999999999.0";
    "true";
    "false";
    "\"s\"";
    "\"tab\\tq\\\"\"";
    "\"\\u00e9\\U0001F600\"";
    "\"\\e\\x41\"";
    "'lit\\n'";
    "\"\"\"\nml\r\nx\"\"\"";
    "'''\nraw'''";
    "1979-05-27T07:32:00Z";
    "1979-05-27T07:32:00-00:00";
    "1979-05-27T00:32:00.999999999123-07:00";
    "1979-05-27T07:32:00";
    "1979-05-27";
    "07:32:00";
    "23:59:60";
    "00:00:00.5";
    "2000-02-29";
    "1900-02-29";
    "2026-04-31";
    "0000-01-01";
    "[]";
    "[1, 2]";
    "[1, \"a\", [true]]";
    "[\n  1,\n  2,\n]";
    "{}";
    "{ x = 1, y.z = \"s\" }";
    "{ a = { b = [ 1 ] } }";
    "1__0";
    "01";
    "1.";
    ".5";
    "\"\\uD800\"";
    "\"a";
    "\"\x7f\"";
  |]

let toml_space state = pick state [| ""; " "; " "; "\t"; "  " |]
let toml_newline state = if Random.State.int state 5 = 0 then "\r\n" else "\n"

let toml_key state =
  let parts =
    1 + Random.State.int state (if Random.State.bool state then 1 else 3)
  in
  String.concat
    (pick state [| "."; "."; " . "; ".\t" |])
    (List.init parts (fun _ -> pick state toml_keys))

let toml_line state =
  match Random.State.int state 10 with
  | 0 -> "[" ^ toml_space state ^ toml_key state ^ toml_space state ^ "]"
  | 1 -> "[[" ^ pick state [| "arr"; "list"; "\"q r\"" |] ^ "]]"
  | 2 -> "# comment \xc3\xa9"
  | 3 -> ""
  | _ ->
      toml_key state ^ toml_space state ^ "=" ^ toml_space state
      ^ pick state toml_values
      ^ if Random.State.int state 4 = 0 then " # c" else ""

let random_toml state =
  let lines = List.init (Random.State.int state 6) (fun _ -> toml_line state) in
  (if Random.State.int state 8 = 0 then "\xef\xbb\xbf" else "")
  ^ String.concat "" (List.map (fun line -> line ^ toml_newline state) lines)
  ^ if Random.State.int state 6 = 0 then pick state toml_values else ""

let toml_defects =
  [
    "[[a.b]]\n[a]\nb.c.y = 2\n";
    "x = { a\n= 1 }\n";
    "a = 1e309\n";
    "a = -1e309\n";
  ]

let toml_bytes state =
  let bytes = random_toml state in
  let bytes =
    if Random.State.int state 4 = 0 then corrupt state bytes else bytes
  in
  if List.mem bytes toml_defects then "a = 1\n" else bytes

let trim_fraction digits =
  let rec last i = if i > 0 && digits.[i - 1] = '0' then last (i - 1) else i in
  match String.index_opt digits '.' with
  | None -> digits
  | Some point ->
      let stop = last (String.length digits) in
      if stop = point + 1 then String.sub digits 0 point
      else String.sub digits 0 stop

let float_form number =
  if Float.is_nan number then "nan"
  else if Float.is_integer number && Float.abs number = 0. then
    if Float.sign_bit number then "-0" else "0"
  else if number = Float.infinity then "inf"
  else if number = Float.neg_infinity then "-inf"
  else trim_fraction (Printf.sprintf "%.1100f" number)

let two = Printf.sprintf "%02d"

let date_form (date : Sinter_toml.date) =
  Printf.sprintf "%04d-%s-%s" date.year (two date.month) (two date.day)

let time_form (time : Sinter_toml.time) =
  Printf.sprintf "%s:%s:%s%s" (two time.hour) (two time.minute)
    (two time.second)
    (if time.nanosecond = 0 then ""
     else
       let digits = Printf.sprintf "%09d" time.nanosecond in
       let rec last i = if digits.[i - 1] = '0' then last (i - 1) else i in
       "." ^ String.sub digits 0 (last 9))

let offset_form = function
  | Sinter_toml.Unknown_local -> "-00:00"
  | Sinter_toml.Minutes minutes ->
      Printf.sprintf "%s%s:%s"
        (if minutes < 0 then "-" else "+")
        (two (abs minutes / 60))
        (two (abs minutes mod 60))

let rec toml_value_form (value : Toml_doc.value) : Yojson.Basic.t =
  let kind name form = `Assoc [ (name, form) ] in
  match value with
  | Toml_doc.String text -> kind "string" (`String text)
  | Toml_doc.Integer number -> kind "integer" (`String (Int64.to_string number))
  | Toml_doc.Float number -> kind "float" (`String (float_form number))
  | Toml_doc.Boolean b -> kind "boolean" (`Bool b)
  | Toml_doc.Local_date date -> kind "local-date" (`String (date_form date))
  | Toml_doc.Local_time time -> kind "local-time" (`String (time_form time))
  | Toml_doc.Local_date_time (date, time) ->
      kind "local-date-time" (`String (date_form date ^ "T" ^ time_form time))
  | Toml_doc.Offset_date_time (date, time, offset) ->
      kind "offset-date-time"
        (`String (date_form date ^ "T" ^ time_form time ^ offset_form offset))
  | Toml_doc.Array values ->
      kind "array" (`List (List.map toml_value_form values))
  | Toml_doc.Table table -> kind "table" (toml_table_form table)

and toml_table_form table : Yojson.Basic.t =
  `Assoc (List.map (fun (key, value) -> (key, toml_value_form value)) table)

let toml_document_line state =
  let bytes = toml_bytes state in
  let group, result, values =
    match Toml_doc.read bytes with
    | Toml_doc.Valid document ->
        ( "give-root-table",
          "valid",
          `Assoc [ ("root-table", toml_table_form document.root_table) ] )
    | Toml_doc.Invalid | Toml_doc.No_result ->
        ("reject-byte-sequence", "invalid", `Assoc [])
  in
  df_line ~form:"#toml-document-vector@r1" ~group
    ~input:(`String (hex_of_bytes bytes))
    ~result ~values ()

let location_form location : Yojson.Basic.t =
  `List
    (List.map
       (function
         | Toml_doc.Text text -> `String text
         | Toml_doc.Index index -> `Int index)
       (Toml_doc.steps location))

let subject_members = function
  | Toml_doc.Toml_value -> [ ("of", `String "toml-value") ]
  | Toml_doc.Key -> [ ("of", `String "key") ]
  | Toml_doc.Toml_key index ->
      [ ("index", `Int index); ("of", `String "toml-key") ]

let rec table_locations prefix table =
  List.concat_map
    (fun (key, value) ->
      let here = prefix @ [ `String key ] in
      match value with
      | Toml_doc.Table inner -> here :: table_locations here inner
      | Toml_doc.Array values ->
          here
          :: List.concat
               (List.mapi
                  (fun index value ->
                    let at = here @ [ `Int (index + 1) ] in
                    match value with
                    | Toml_doc.Table inner -> at :: table_locations at inner
                    | _ -> [ at ])
                  values)
      | _ -> [ here ])
    table

let has_value_span (document : Toml_doc.document) location =
  List.exists
    (fun (subject, at, _) ->
      subject = Toml_doc.Toml_value && location_form at = `List location)
    document.spans

let toml_span_line state =
  let bytes = random_toml state in
  let bytes = if List.mem bytes toml_defects then "a = 1\n" else bytes in
  let document_input members =
    `Assoc (("document", `String (hex_of_bytes bytes)) :: members)
  in
  match Toml_doc.read bytes with
  | Toml_doc.Invalid | Toml_doc.No_result ->
      if Random.State.bool state then
        df_line ~form:"#toml-span-vector@r1" ~group:"give-span"
          ~input:
            (document_input
               [ ("location", `List [ `String "a" ]); ("of", `String "key") ])
          ~result:"invalid" ~values:(`Assoc []) ()
      else
        df_line ~form:"#toml-span-vector@r1" ~group:"omit-span"
          ~input:(document_input [ ("location", `List [ `String "a" ]) ])
          ~result:"invalid" ~values:(`Assoc []) ()
  | Toml_doc.Valid document -> (
      let locations = [] :: table_locations [] document.root_table in
      let without_span =
        List.filter
          (fun location -> not (has_value_span document location))
          locations
      in
      match (document.spans, Random.State.int state 3) with
      | _ :: _, (0 | 1) ->
          let subject, location, (span : Toml_doc.span) =
            List.nth document.spans
              (Random.State.int state (List.length document.spans))
          in
          df_line ~form:"#toml-span-vector@r1" ~group:"give-span"
            ~input:
              (document_input
                 (("location", location_form location)
                 :: subject_members subject))
            ~result:"valid"
            ~values:
              (`Assoc
                 [
                   ("end", position_json span.end_);
                   ("start", position_json span.start);
                 ])
            ()
      | _ ->
          let location = pick state (Array.of_list without_span) in
          if Random.State.bool state then
            df_line ~form:"#toml-span-vector@r1" ~group:"omit-span"
              ~input:(document_input [ ("location", `List location) ])
              ~result:"valid" ~values:(`Assoc []) ()
          else
            df_line ~form:"#toml-span-vector@r1" ~group:"give-span"
              ~input:
                (document_input
                   [
                     ("location", `List location); ("of", `String "toml-value");
                   ])
              ~result:"valid" ~values:(`Assoc []) ())

let hash_lengths = [| 0; 1; 3; 55; 56; 57; 63; 64; 65; 119; 120; 128; 200 |]

let compute_line state =
  let bytes =
    String.init (pick state hash_lengths) (fun _ ->
        Char.chr (Random.State.int state 256))
  in
  df_line ~form:"#compute-hash-vector@r1" ~group:"compute"
    ~input:(`String (hex_of_bytes bytes))
    ~values:(`Assoc [ ("hash", `String (Hash.compute bytes :> string)) ])
    ()

let validate_line state =
  let hash =
    (Hash.compute (String.make (Random.State.int state 9) 'x') :> string)
  in
  let text =
    match Random.State.int state 6 with
    | 0 -> hash
    | 1 -> String.uppercase_ascii hash
    | 2 -> String.sub hash 0 63
    | 3 -> hash ^ pick state [| "0"; "\n"; " "; "\xc3\xa9" |]
    | 4 ->
        let at = Random.State.int state 64 in
        String.mapi
          (fun index char ->
            if index = at then
              pick state [| 'g'; 'G'; 'A'; 'F'; '/'; ':'; '`'; '@'; ' ' |]
            else char)
          hash
    | _ -> pick state [| ""; "abc"; "\xc3\xa9" |]
  in
  df_line ~form:"#validate-hash-vector@r1" ~group:"validate"
    ~input:(`String text)
    ~result:
      (match Hash.validate text with Some _ -> "valid" | None -> "invalid")
    ()

let set_segments =
  [| "a"; "read-set-vector"; "A1_b.c-2"; "09Zz"; "a--b"; ""; "a{" |]

let set_labels =
  [|
    "r1";
    "v1";
    "2026-11_rc+1";
    "!$)+-.0<>?AZ^z|~";
    "a\"b";
    "a\\b";
    "v1=v2";
    "v1@v2";
    "";
    " ";
  |]

let set_groups = [| "a"; "b"; "a-1"; "ab"; "z09"; "A"; "a--b"; "1a"; "" |]

let set_object state =
  let text bytes = Json.string (decode_valid_text bytes) in
  let form =
    "#" ^ pick state set_segments
    ^ (if Random.State.int state 10 = 0 then "=" else "@")
    ^ pick state set_labels
  in
  let needs =
    List.sort_uniq compare
      (List.init (Random.State.int state 3) (fun _ -> pick state set_groups))
  in
  let members =
    List.filter_map Fun.id
      [
        Some ("form", text form);
        Some ("group", text (pick state set_groups));
        (if Random.State.int state 10 = 0 then None
         else Some ("input", random_json state 1));
        (if Random.State.int state 3 = 0 then None
         else Some ("result", text (pick state [| "valid"; "invalid"; "" |])));
        (if Random.State.int state 3 = 0 then None
         else Some ("values", random_json state 1));
        (if Random.State.int state 3 = 0 then
           Some ("needs", Json.array (List.map text (shuffle state needs)))
         else None);
        (if Random.State.int state 4 = 0 then Some ("note", text "n") else None);
        (if Random.State.int state 15 = 0 then Some ("rev", text "v1") else None);
      ]
  in
  match
    Json.object_
      (List.map (fun (key, value) -> (decode_valid_text key, value)) members)
  with
  | Some value -> value
  | None -> Json.array []

let read_set_line state =
  let lines =
    List.init (Random.State.int state 4) (fun _ ->
        Json.canonical_byte_sequence (set_object state) ^ "\n")
  in
  let bytes = String.concat "" lines in
  let bytes =
    match Random.State.int state 5 with
    | 0 -> corrupt state bytes
    | 1 ->
        pick state [| ""; "\n"; "{}\n"; "1\n"; "\xef\xbb\xbf"; bytes ^ "\n" |]
    | _ -> bytes
  in
  let result, values =
    match Vector_set.read bytes with
    | Ok set ->
        ( "valid",
          `Assoc [ ("objects", `List (List.map yojson_of_json set.objects)) ] )
    | Error _ -> ("invalid", `Assoc [])
  in
  df_line ~form:"#read-set-vector@r1" ~group:"read-set"
    ~input:(`String (hex_of_bytes bytes))
    ~result ~values ()

let rec retry state make =
  match make state with Some line -> line | None -> retry state make

let data_forms_groups =
  [|
    (fun state -> retry state write_json_line);
    read_json_line;
    toml_document_line;
    toml_document_line;
    toml_span_line;
    compute_line;
    validate_line;
    read_set_line;
  |]

let toml_fixed_groups state =
  [
    toml_document_line state;
    df_line ~form:"#toml-document-vector@r1" ~group:"reject-byte-sequence"
      ~input:(`String (hex_of_bytes "a = \n"))
      ~result:"invalid" ~values:(`Assoc []) ();
    df_line ~form:"#toml-document-vector@r1" ~group:"give-root-table"
      ~input:(`String (hex_of_bytes "a = 1\n"))
      ~result:"valid"
      ~values:
        (`Assoc
           [
             ( "root-table",
               `Assoc [ ("a", `Assoc [ ("integer", `String "1") ]) ] );
           ])
      ();
    df_line ~form:"#toml-span-vector@r1" ~group:"give-span"
      ~input:
        (`Assoc
           [
             ("document", `String (hex_of_bytes "a = 1\n"));
             ("location", `List [ `String "a" ]);
             ("of", `String "toml-value");
           ])
      ~result:"valid"
      ~values:
        (`Assoc
           [
             ("end", `Assoc [ ("column", `Int 6); ("line", `Int 1) ]);
             ("start", `Assoc [ ("column", `Int 5); ("line", `Int 1) ]);
           ])
      ();
    df_line ~form:"#toml-span-vector@r1" ~group:"omit-span"
      ~input:
        (`Assoc
           [
             ("document", `String (hex_of_bytes "[a]\n"));
             ("location", `List [ `String "a" ]);
           ])
      ~result:"valid" ~values:(`Assoc []) ();
  ]

let generate_data_forms ~count state =
  let fixed = toml_fixed_groups state in
  let others =
    List.init
      (max 0 (count - List.length fixed))
      (fun index ->
        let make =
          data_forms_groups.(index mod Array.length data_forms_groups)
        in
        make state)
  in
  List.filteri (fun index _ -> index < count) (fixed @ others)

let findings_class_word state =
  let first_char = Char.chr (Char.code 'a' + Random.State.int state 26) in
  let alnum () =
    let k = Random.State.int state 36 in
    if k < 26 then Char.chr (Char.code 'a' + k)
    else Char.chr (Char.code '0' + (k - 26))
  in
  let buffer = Buffer.create 16 in
  Buffer.add_char buffer first_char;
  for _ = 1 to Random.State.int state 4 do
    Buffer.add_char buffer (alnum ())
  done;
  for _ = 1 to Random.State.int state 3 do
    Buffer.add_char buffer '-';
    for _ = 1 to 1 + Random.State.int state 4 do
      Buffer.add_char buffer (alnum ())
    done
  done;
  Buffer.contents buffer

let findings_class state =
  let open Sinter_findings in
  let rec generate () =
    let raw =
      if Random.State.int state 3 = 0 then
        let ns = findings_class_word state in
        let word = findings_class_word state in
        ns ^ "/" ^ word
      else findings_class_word state
    in
    match Text.decode raw with
    | Ok text -> (
        match Class_slug.of_text text with
        | Some slug -> slug
        | None -> generate ())
    | Error _ -> generate ()
  in
  generate ()

let findings_edge_chars =
  [|
    "a";
    "b";
    "0";
    ":";
    "#";
    "@";
    "%";
    "/";
    " ";
    "\t";
    "\r";
    "\x00";
    "\xc3\xa9";
    "\xe2\x80\xa8";
    "\xee\x80\x80";
    "\xf0\x9f\x98\x80";
  |]

let findings_edge_non_wsp =
  [|
    "a";
    "z";
    "0";
    ":";
    "#";
    "@";
    "%";
    "\r";
    "\x00";
    "\xc3\xa9";
    "\xee\x80\x80";
    "\xf0\x9f\x98\x80";
  |]

let findings_subject state =
  let open Sinter_findings in
  let raw =
    match Random.State.int state 5 with
    | 0 -> (
        let parts =
          List.init
            (1 + Random.State.int state 3)
            (fun _ ->
              pick state
                [|
                  "docs";
                  "a.md";
                  "100%.md";
                  "a b";
                  "c\td.md";
                  "é.txt";
                  "billing#due-date";
                |])
        in
        let joined = String.concat "/" parts in
        match Text.decode joined with
        | Ok text -> (
            match Sinter_paths.Path.of_text text with
            | Ok path -> Subject.of_path path
            | Error _ -> invalid_arg "findings_subject")
        | Error _ -> invalid_arg "findings_subject")
    | 1 -> (
        let inner_cls = Class_slug.to_text (findings_class state) in
        let text =
          match Text.decode ("finding:" ^ Text.encode inner_cls ^ ":x:y") with
          | Ok t -> t
          | Error _ -> invalid_arg "findings_subject"
        in
        match Subject.of_text text with
        | Ok subj -> subj
        | Error _ -> invalid_arg "findings_subject")
    | _ -> (
        let n = Random.State.int state 6 in
        let s =
          if n = 0 then pick state findings_edge_non_wsp
          else
            let mid =
              String.concat ""
                (List.init (n - 1) (fun _ -> pick state findings_edge_chars))
            in
            pick state findings_edge_non_wsp
            ^ mid
            ^ pick state findings_edge_non_wsp
        in
        match Text.decode s with
        | Ok text -> (
            match Subject.of_text text with
            | Ok subj -> subj
            | Error _ -> invalid_arg "findings_subject")
        | Error _ -> invalid_arg "findings_subject")
  in
  raw

let findings_finding_id_vector state =
  let open Sinter_findings in
  let cls = findings_class state in
  let subj = findings_subject state in
  let id = Finding_id.make cls subj in
  `Assoc
    [
      ("form", `String "#finding-id-vector@r1");
      ("group", `String "finding-ids");
      ( "input",
        `Assoc
          [
            ("class", `String (Text.encode (Class_slug.to_text cls)));
            ("subject", `String (Text.encode (Subject.to_text subj)));
          ] );
      ( "values",
        `Assoc [ ("finding-id", `String (Text.encode (Finding_id.to_text id))) ]
      );
    ]

let findings_text_piece state =
  pick state
    [|
      "a";
      "bc";
      "\n";
      "\r\n";
      "\r";
      "\t";
      " ";
      "\xc3\xa9";
      "\xe2\x80\xa8";
      "\xee\x80\x80";
      "\xf0\x9f\x98\x80";
    |]

let findings_text state =
  let bom = if Random.State.int state 4 = 0 then "\xef\xbb\xbf" else "" in
  let pieces =
    List.init (Random.State.int state 8) (fun _ -> findings_text_piece state)
  in
  let raw = bom ^ String.concat "" pieces in
  match Text.decode raw with
  | Ok text -> text
  | Error _ -> invalid_arg "findings_text"

let findings_dummy_path =
  match Text.decode "file.md" with
  | Ok text -> (
      match Sinter_paths.Path.of_text text with
      | Ok path -> path
      | Error _ -> invalid_arg "findings_dummy_path")
  | Error _ -> invalid_arg "findings_dummy_path"

let findings_valid_boundaries text =
  let raw = Text.encode text in
  let byte_len = String.length raw in
  let chars = ref [] in
  let i = ref 0 in
  while !i < byte_len do
    let dec = String.get_utf_8_uchar raw !i in
    chars := Uchar.utf_decode_uchar dec :: !chars;
    i := !i + Uchar.utf_decode_length dec
  done;
  let arr = Array.of_list (List.rev !chars) in
  let n = Array.length arr in
  let body_from = if n > 0 && Uchar.to_int arr.(0) = 0xFEFF then 1 else 0 in
  let acc = ref [] in
  for b = body_from to n do
    let inside_crlf =
      b > body_from && b < n
      && Uchar.to_int arr.(b - 1) = 0x0D
      && Uchar.to_int arr.(b) = 0x0A
    in
    if not inside_crlf then acc := b :: !acc
  done;
  Array.of_list (List.rev !acc)

let findings_location_position_vector state =
  let open Sinter_findings in
  let text = findings_text state in
  if Random.State.int state 6 = 0 then
    let loc = Location.whole_file findings_dummy_path in
    let values =
      match Location.positions loc with
      | None -> `Assoc []
      | Some _ -> invalid_arg "findings_location_position_vector"
    in
    `Assoc
      [
        ("form", `String "#location-position-vector@r1");
        ("group", `String "location-positions");
        ("input", `Assoc [ ("text", `String (Text.encode text)) ]);
        ("values", values);
      ]
  else
    let lines = Lines.of_text text in
    let boundaries = findings_valid_boundaries text in
    let i = Random.State.int state (Array.length boundaries) in
    let j = Random.State.int state (Array.length boundaries) in
    let from = boundaries.(min i j) in
    let to_ = boundaries.(max i j) in
    match Location.of_slice findings_dummy_path lines { Text.from; to_ } with
    | Error _ -> invalid_arg "findings_location_position_vector"
    | Ok loc -> (
        match (Location.start loc, Location.after loc) with
        | Some start, Some after ->
            `Assoc
              [
                ("form", `String "#location-position-vector@r1");
                ("group", `String "location-positions");
                ( "input",
                  `Assoc
                    [
                      ("span", `Assoc [ ("from", `Int from); ("to", `Int to_) ]);
                      ("text", `String (Text.encode text));
                    ] );
                ( "values",
                  `Assoc
                    [
                      ( "after",
                        `Assoc
                          [
                            ("column", `Int after.column);
                            ("line", `Int after.line);
                          ] );
                      ( "start",
                        `Assoc
                          [
                            ("column", `Int start.column);
                            ("line", `Int start.line);
                          ] );
                    ] );
              ]
        | _ -> invalid_arg "findings_location_position_vector")

let generate_findings ~count state =
  List.init count (fun index ->
      if index mod 2 = 0 then findings_location_position_vector state
      else findings_finding_id_vector state)

let rec yojson_of_sinter_json (value : Sinter_json.t) : Yojson.Basic.t =
  match value with
  | Sinter_json.Boolean b -> `Bool b
  | Sinter_json.Integer k -> `Int k
  | Sinter_json.String t -> `String (Text.encode t)
  | Sinter_json.Array items -> `List (List.map yojson_of_sinter_json items)
  | Sinter_json.Object members ->
      `Assoc
        (List.map
           (fun (k, v) -> (Text.encode k, yojson_of_sinter_json v))
           members)

let os_content_json bytes : Yojson.Basic.t =
  match Text.decode bytes with
  | Ok _ -> `String bytes
  | Error _ -> `Assoc [ ("hex", `String (hex_of_bytes bytes)) ]

let os_valid_path str =
  match Path.of_text (decode_valid_text str) with
  | Ok p -> p
  | Error _ -> invalid_arg ("os_valid_path: " ^ str)

let os_hash_path_str bytes =
  let hex = String.sub (Sinter_hashes.Hash.compute bytes :> string) 0 32 in
  Printf.sprintf ".sinter/objects/%s/%s.json" (String.sub hex 0 2) hex

let os_hex32 state =
  String.init 32 (fun _ -> hex_digits.[Random.State.int state 16])

let os_object_path_vector state =
  let h = os_hex32 state in
  let d = String.sub h 0 2 in
  let path =
    match Random.State.int state 12 with
    | 0 | 1 | 2 | 3 -> Printf.sprintf ".sinter/objects/%s/%s.json" d h
    | 4 ->
        let other = if d = "00" then "01" else "00" in
        Printf.sprintf ".sinter/objects/%s/%s.json" other h
    | 5 ->
        Printf.sprintf ".sinter/objects/%s/%s.json" (String.uppercase_ascii d) h
    | 6 -> Printf.sprintf ".sinter/objects/%s/%s.jsonl" d h
    | 7 -> Printf.sprintf ".sinter/objects/%s/%s" d h
    | 8 -> Printf.sprintf ".sinter/objects/%s/approval:%s.json" d h
    | 9 -> Printf.sprintf "/.sinter/objects/%s/%s.json" d h
    | 10 -> Printf.sprintf ".sinter/objects/%s/%s.json " d h
    | _ ->
        pick state
          [|
            ".sinter/objects/readme.txt";
            ".sinter/objects";
            ".sinter/local/" ^ h ^ ".json";
            ".sinter/OBJECTS/" ^ d ^ "/" ^ h ^ ".json";
            ".sinter/" ^ d ^ "/" ^ h ^ ".json";
            "docs/.sinter/objects/" ^ d ^ "/" ^ h ^ ".json";
            Printf.sprintf ".sinter/objects/%s/%s0.json" d h;
            Printf.sprintf ".sinter/objects/%s/%s.json" d (String.sub h 0 31);
          |]
  in
  let result =
    match Sinter_object_store.Object_path.of_string path with
    | Some _ -> "valid"
    | None -> "invalid"
  in
  `Assoc
    [
      ("form", `String "#object-path-vector@r1");
      ("group", `String "object-paths");
      ("input", `Assoc [ ("path", `String path) ]);
      ("result", `String result);
    ]

let os_sample_store_contents =
  [|
    "{\"kind\":\"approval\",\"v\":1}";
    "{\"kind\":\"decline\",\"v\":1}";
    "{\"kind\":\"void\",\"v\":1}";
    "{\"by\":\"Ada Lovelace \
     <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}";
    "{\"kind\":\"acme/review\",\"v\":1}";
    "{\"edges\":[],\"kind\":\"acme/review\",\"summary\":\"v2\",\"v\":2}";
    "{\"kind\":\"my-org/check-2\",\"v\":1}";
    "{\"kind\":\"sinter/review\",\"v\":1}";
    "{\"kind\":\"Acme/review\",\"v\":1}";
    "{\"kind\":\"req\",\"v\":1}";
    "{\"kind\":\"name\",\"name\":\"billing#cap\",\"v\":1}";
    "{\"kind\":\"task\",\"v\":1}";
    "{\"kind\":\"approval\",\"v\":1}\n";
    "\xef\xbb\xbf{\"kind\":\"approval\",\"v\":1}";
    "\xff\xfe";
    "{\"v\":1,\"kind\":\"approval\"}";
    "{\"kind\": \"approval\", \"v\": 1}";
    "{\"kind\":\"approval\",\"v\":1,\"x\":null}";
    "{\"kind\":\"approval\",\"v\":1,\"x\":1.0}";
    "{\"kind\":\"approval\",\"kind\":\"approval\",\"v\":1}";
    "[1]";
    "{\"id\":\"approval:00000000000000000000000000000000\",\"kind\":\"approval\",\"v\":1}";
    "{\"kind\":\"approval\",\"v\":2}";
    "{\"kind\":\"approval\",\"v\":0}";
    "{\"kind\":\"acme/review\",\"v\":0}";
    "{\"kind\":\"approval\"}";
    "{\"v\":1}";
    "{ \"kind\": \"approval\", \"v\": 2 }\n";
  |]

let os_store_object_file_vector state =
  let content = pick state os_sample_store_contents in
  let path_str =
    match Random.State.int state 5 with
    | 0 | 1 | 2 -> os_hash_path_str content
    | 3 -> ".sinter/objects/00/00000000000000000000000000000000.json"
    | _ -> pick state [| ".sinter/objects/notes.txt"; ".sinter/objects/sub" |]
  in
  let p = os_valid_path path_str in
  let result =
    match Sinter_object_store.Store_file.stored_object p content with
    | Some _ -> "valid"
    | None -> "invalid"
  in
  `Assoc
    [
      ("form", `String "#store-object-file-vector@r1");
      ("group", `String "store-object-files");
      ( "input",
        `Assoc
          [ ("content", os_content_json content); ("path", `String path_str) ]
      );
      ("result", `String result);
    ]

let os_valid_canonical_objects =
  let open Sinter_ontology in
  let req =
    match Content_id.of_string "req:f6259f147d032738f64394a0796087a3" with
    | Some id -> id
    | None -> invalid_arg "os_valid_canonical_objects"
  in
  let mk = function
    | Some o -> o
    | None -> invalid_arg "os_valid_canonical_objects"
  in
  let a1 =
    mk
      (Object.approval
         ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
         ~judges:req ~revises:[]
         ~subject:(decode_valid_text "billing#cap")
         ~ts:(decode_valid_text "2026-10-31T14:10:00Z")
         ())
  in
  let a2 =
    mk
      (Object.approval
         ~by:(decode_valid_text "Bo Chen <bo@example.com>")
         ~judges:req ~revises:[] ())
  in
  let d1 =
    mk
      (Object.decline
         ~by:(decode_valid_text "Bo Chen <bo@example.com>")
         ~judges:req
         ~revises:[ Object.content_id a1 ]
         ~reason:(decode_valid_text "needs cap")
         ())
  in
  let v_a1 =
    mk
      (Object.void
         ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
         ~reason:(decode_valid_text "mistake")
         ~withdraws:(Object.content_id a1) ~revises:[] ())
  in
  let v_d1_ok =
    mk
      (Object.void
         ~by:(decode_valid_text "Bo Chen <bo@example.com>")
         ~reason:(decode_valid_text "withdrawn")
         ~withdraws:(Object.content_id d1)
         ~revises:[ Object.content_id a1 ]
         ())
  in
  let v_d1_bad =
    mk
      (Object.void
         ~by:(decode_valid_text "Bo Chen <bo@example.com>")
         ~reason:(decode_valid_text "missing revises")
         ~withdraws:(Object.content_id d1) ~revises:[] ())
  in
  let v_a1_extra =
    mk
      (Object.void
         ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
         ~reason:(decode_valid_text "extra revises")
         ~withdraws:(Object.content_id a1)
         ~revises:[ Object.content_id a2 ]
         ())
  in
  let e1 =
    mk
      (Object.of_bytes
         (Printf.sprintf
            "{\"edges\":[{\"kind\":\"revises\",\"to\":\"%s\"}],\"kind\":\"acme/review\",\"score\":9,\"v\":1}"
            (Content_id.to_string (Object.content_id a1))))
  in
  let v_e1_ok =
    mk
      (Object.void
         ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
         ~reason:(decode_valid_text "bad review")
         ~withdraws:(Object.content_id e1)
         ~revises:[ Object.content_id a1 ]
         ())
  in
  let v_e1_bad =
    mk
      (Object.void
         ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
         ~reason:(decode_valid_text "missing review revises")
         ~withdraws:(Object.content_id e1) ~revises:[] ())
  in
  let e2 =
    mk
      (Object.of_bytes
         "{\"edges\":[{\"kind\":\"revises\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"acme/review\",\"summary\":\"v2\",\"v\":2}")
  in
  let v_e2 =
    mk
      (Object.void
         ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
         ~reason:(decode_valid_text "withdraw v2")
         ~withdraws:(Object.content_id e2) ~revises:[] ())
  in
  [|
    a1;
    a2;
    d1;
    v_a1;
    v_d1_ok;
    v_d1_bad;
    v_a1_extra;
    e1;
    v_e1_ok;
    v_e1_bad;
    e2;
    v_e2;
  |]

let os_tree_store_file_pool =
  let valid_entries =
    Array.to_list
      (Array.map
         (fun o ->
           ( os_hash_path_str (Sinter_ontology.Object.bytes o),
             Sinter_ontology.Object.bytes o ))
         os_valid_canonical_objects)
  in
  let extra_contents =
    [
      "{\"kind\":\"approval\",\"v\":2}";
      "{ \"kind\": \"approval\", \"v\": 2 }\n";
      "{\"kind\":\"acme/review\",\"v\":2}\n";
      "{\"v\":2,\"x\":null}";
      "{\"v\":2.0}";
      "{\"kind\":\"approval\",\"v\":1}";
      "{\"edges\":[],\"kind\":\"acme/review\",\"v\":1}";
      "{\"agent\":\"bot\",\"by\":\"Ada\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"v\":1}";
      "{\"kind\":\"req\",\"v\":2}";
      "\xff\xfe";
    ]
  in
  let extra_entries =
    List.map (fun b -> (os_hash_path_str b, b)) extra_contents
    @ [
        (".sinter/objects/notes.txt", "{\"v\":2}");
        (".sinter/local/ev.json", "{broken");
        (".sinter/local/bin.dat", "\xff\xfe\x00");
        (".sinter/plugins/acme/index.json", "{\"ok\":true}");
        (".sinter/OBJECTS/a.json", "{}");
        ("docs/a.md", "# Title\n");
      ]
  in
  Array.of_list (valid_entries @ extra_entries)

let os_random_file_map state pool max_n =
  let count = Random.State.int state (max_n + 1) in
  let seen = Hashtbl.create 8 in
  let rec loop i acc =
    if i >= count then acc
    else
      let p, b = pick state pool in
      if Hashtbl.mem seen p then loop (i + 1) acc
      else (
        Hashtbl.add seen p ();
        loop (i + 1) ((p, b) :: acc))
  in
  loop 0 []

let os_tree_store_vector state =
  let raw_files = os_random_file_map state os_tree_store_file_pool 5 in
  let files = List.map (fun (p, b) -> (os_valid_path p, b)) raw_files in
  let input_files =
    `Assoc (List.map (fun (p, b) -> (p, os_content_json b)) raw_files)
  in
  let result, values =
    match Sinter_object_store.Tree_store.of_files files with
    | Ok store ->
        let objects =
          `Assoc
            (List.map
               (fun o ->
                 ( Sinter_ontology.Content_id.to_string
                     (Sinter_ontology.Object.content_id o),
                   yojson_of_sinter_json (Sinter_ontology.Object.json o) ))
               (Sinter_object_store.Store.objects store))
        in
        ("ok", `Assoc [ ("objects", objects) ])
    | Error inv ->
        let failing =
          List.map
            (function
              | Sinter_object_store.Store_file.Newer_form { path; _ } ->
                  `Assoc
                    [
                      ("newer-form", `Bool true);
                      ("path", `String (Text.encode (Path.to_text path)));
                    ]
              | Sinter_object_store.Store_file.Broken { path; _ } ->
                  `Assoc
                    [
                      ("newer-form", `Bool false);
                      ("path", `String (Text.encode (Path.to_text path)));
                    ]
              | Sinter_object_store.Store_file.Valid _ ->
                  invalid_arg "Valid in failing_files")
            inv.failing_files
        in
        ("failed", `Assoc [ ("failing", `List failing) ])
  in
  `Assoc
    [
      ("form", `String "#tree-store-vector@r1");
      ("group", `String "tree-stores");
      ("input", `Assoc [ ("files", input_files) ]);
      ("result", `String result);
      ("values", values);
    ]

type os_tree_node =
  | Os_leaf of string * string
  | Os_dir of string * os_tree_node list

let rec os_node_to_json = function
  | Os_leaf (name, mode) ->
      `Assoc [ ("mode", `String mode); ("name", `String name) ]
  | Os_dir (name, children) ->
      `Assoc
        [
          ("entries", `List (List.map os_node_to_json children));
          ("mode", `String "40000");
          ("name", `String name);
        ]

let rec os_flatten_nodes prefix nodes =
  List.concat_map
    (fun node ->
      match node with
      | Os_leaf (name, mode) ->
          let bp = if prefix = "" then name else prefix ^ "/" ^ name in
          [ (bp, mode) ]
      | Os_dir (name, children) ->
          let bp = if prefix = "" then name else prefix ^ "/" ^ name in
          (bp, "40000") :: os_flatten_nodes bp children)
    nodes

let os_store_entry_vector state =
  let leaf_mode () =
    pick state [| "100644"; "100664"; "100755"; "120000"; "160000" |]
  in
  let sinter_node =
    match Random.State.int state 5 with
    | 0 -> Os_leaf (".sinter", leaf_mode ())
    | _ ->
        let objects_node =
          match Random.State.int state 5 with
          | 0 -> Os_leaf ("objects", leaf_mode ())
          | _ ->
              let inner =
                match Random.State.int state 4 with
                | 0 -> [ Os_leaf ("item", leaf_mode ()) ]
                | 1 ->
                    [
                      Os_dir
                        ( "a0",
                          [
                            Os_leaf
                              ( "a0000000000000000000000000000000.json",
                                leaf_mode () );
                          ] );
                    ]
                | 2 ->
                    [
                      Os_leaf ("bad-a", leaf_mode ());
                      Os_dir ("0f", [ Os_leaf ("bad-b", leaf_mode ()) ]);
                    ]
                | _ -> []
              in
              Os_dir ("objects", inner)
        in
        let siblings =
          if Random.State.bool state then
            [
              Os_dir ("plugins", [ Os_leaf ("p", leaf_mode ()) ]);
              Os_leaf ("local-link", leaf_mode ());
            ]
          else []
        in
        Os_dir (".sinter", objects_node :: siblings)
  in
  let outside =
    if Random.State.bool state then [ Os_leaf ("outside", leaf_mode ()) ]
    else []
  in
  let roots = sinter_node :: outside in
  let flat = os_flatten_nodes "" roots in
  let acc =
    List.fold_left
      (fun acc (bp, mode) ->
        match Sinter_object_store.Tree_store.entry_kind_of_mode mode with
        | Some k -> Sinter_object_store.Tree_store.add_entry acc bp k
        | None -> invalid_arg ("os_store_entry_vector bad mode " ^ mode))
      Sinter_object_store.Tree_store.empty flat
  in
  let base_fields =
    [
      ("form", `String "#store-entry-vector@r1");
      ("group", `String "store-entries");
      ("input", `Assoc [ ("entries", `List (List.map os_node_to_json roots)) ]);
    ]
  in
  match Sinter_object_store.Tree_store.finish acc with
  | Ok _ -> `Assoc (("result", `String "ok") :: base_fields)
  | Error inv ->
      let failing =
        List.map
          (fun bp -> `Assoc [ ("path", `String bp) ])
          inv.disallowed_entries
      in
      `Assoc
        (("result", `String "failed")
        :: ("values", `Assoc [ ("failing", `List failing) ])
        :: base_fields)

let os_store_check_vector state =
  let valid_pool =
    Array.append
      (Array.map
         (fun o ->
           ( os_hash_path_str (Sinter_ontology.Object.bytes o),
             Sinter_ontology.Object.bytes o ))
         os_valid_canonical_objects)
      [|
        (".sinter/plugins/acme/index.json", "{\"v\":1}");
        (".sinter/local/cache.json", "{}");
      |]
  in
  let head_raw = os_random_file_map state valid_pool 5 in
  let base_raw_opt =
    if Random.State.int state 4 = 0 then None
    else Some (os_random_file_map state valid_pool 5)
  in
  let to_store raw =
    match
      Sinter_object_store.Tree_store.of_files
        (List.map (fun (p, b) -> (os_valid_path p, b)) raw)
    with
    | Ok s -> s
    | Error _ -> invalid_arg "os_store_check_vector expected valid store"
  in
  let head = to_store head_raw in
  let base = Option.map to_store base_raw_opt in
  let tree =
    match Sinter_findings.Slot_name.of_text (decode_valid_text "head") with
    | Some s -> s
    | None -> invalid_arg "slot head"
  in
  let findings =
    Sinter_object_store.Store_checks.check ~tree
      ~persons:Sinter_ontology.Persons.unbound ~base ~head
  in
  let finding_json f =
    let fields =
      [
        ( "class",
          `String
            (Text.encode
               (Sinter_findings.Class_slug.to_text
                  (Sinter_findings.Finding_parts.class_slug f))) );
        ( "subject",
          `String
            (Text.encode
               (Sinter_findings.Subject.to_text
                  (Sinter_findings.Finding_parts.subject f))) );
      ]
    in
    let fields =
      match Sinter_findings.Finding_parts.location f with
      | None -> fields
      | Some (Sinter_findings.Location.Whole_file p) ->
          ( "location",
            `Assoc [ ("path", `String (Text.encode (Path.to_text p))) ] )
          :: fields
      | Some (Sinter_findings.Location.Span _) ->
          invalid_arg "unexpected span in store check"
    in
    `Assoc fields
  in
  let map_json raw =
    `Assoc (List.map (fun (p, b) -> (p, os_content_json b)) raw)
  in
  let input_fields =
    match base_raw_opt with
    | None -> [ ("head", map_json head_raw) ]
    | Some b -> [ ("base", map_json b); ("head", map_json head_raw) ]
  in
  `Assoc
    [
      ("form", `String "#store-check-vector@r1");
      ("group", `String "store-checks");
      ("input", `Assoc input_fields);
      ("values", `Assoc [ ("findings", `List (List.map finding_json findings)) ]);
    ]

let os_uncommitted_store_vector state =
  let paths =
    [|
      ".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json";
      ".sinter/objects/notes.txt";
      ".sinter/local/cache.json";
      ".sinter/plugins/acme/index.json";
      "docs/a.md";
    |]
  in
  let contents = [| "same"; "modified"; "\xff\x00"; "{}" |] in
  let gen_tree () =
    List.filter_map Fun.id
      (Array.to_list
         (Array.map
            (fun p ->
              if Random.State.bool state then Some (p, pick state contents)
              else None)
            paths))
  in
  let head_raw_opt =
    if Random.State.int state 3 = 0 then None else Some (gen_tree ())
  in
  let work_raw =
    match (head_raw_opt, Random.State.int state 3) with
    | Some h, 0 -> h
    | _ -> gen_tree ()
  in
  let to_uncommitted raw =
    List.fold_left
      (fun acc (p, b) ->
        Sinter_object_store.Uncommitted.add acc (os_valid_path p) b)
      Sinter_object_store.Uncommitted.empty raw
  in
  let notice =
    Sinter_object_store.Uncommitted.notice
      ~head:(Option.map to_uncommitted head_raw_opt)
      ~work:(to_uncommitted work_raw)
  in
  let map_json raw =
    `Assoc (List.map (fun (p, b) -> (p, os_content_json b)) raw)
  in
  let input_fields =
    match head_raw_opt with
    | None -> [ ("work", map_json work_raw) ]
    | Some h -> [ ("head", map_json h); ("work", map_json work_raw) ]
  in
  `Assoc
    [
      ("form", `String "#uncommitted-store-vector@r1");
      ("group", `String "uncommitted-store");
      ("input", `Assoc input_fields);
      ("values", `Assoc [ ("notice", `Bool notice) ]);
    ]

let generate_object_store ~count state =
  List.init count (fun index ->
      match index mod 6 with
      | 0 -> os_object_path_vector state
      | 1 -> os_store_object_file_vector state
      | 2 -> os_tree_store_vector state
      | 3 -> os_store_entry_vector state
      | 4 -> os_store_check_vector state
      | _ -> os_uncommitted_store_vector state)

let packs_toml_string text =
  let buffer = Buffer.create (String.length text + 2) in
  Buffer.add_char buffer '"';
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string buffer "\\\""
      | '\\' -> Buffer.add_string buffer "\\\\"
      | c when Char.code c < 0x20 || c = '\x7f' ->
          Buffer.add_string buffer (Printf.sprintf "\\u%04X" (Char.code c))
      | c -> Buffer.add_char buffer c)
    text;
  Buffer.add_char buffer '"';
  Buffer.contents buffer

let packs_strings list =
  "[" ^ String.concat ", " (List.map packs_toml_string list) ^ "]"

let packs_chance state n = Random.State.int state n = 0

let packs_list state ~max make =
  List.init (Random.State.int state (max + 1)) (fun _ -> make state)

let packs_field state ~bad key good wrong =
  if bad && packs_chance state 6 then
    if packs_chance state 4 then None else Some (key ^ " = " ^ pick state wrong)
  else Some (key ^ " = " ^ packs_toml_string (pick state good))

let packs_zero_hash = String.make 64 '0'

let packs_example_hash =
  "778025db5a8be0e70f8ccc3671e486dfeddd048c25d9e8a70c26de2e1bf6f97d"

let packs_good_globs =
  [|
    "*.x";
    "*";
    "**";
    "Makefile";
    "*.ts";
    "*.tsx";
    "a*b";
    "*.\xc3\xa9";
    "**/a.x";
    "src/*.x";
    "[ab].x";
    "?.x";
  |]

let packs_bad_globs = [| "*.[ch"; "a//b"; ""; "x/"; "/x"; "***" |]

let packs_grammar_table state ~bad ~name ~hash =
  let names =
    packs_list state ~max:3 (fun state ->
        if bad && packs_chance state 8 then pick state packs_bad_globs
        else pick state packs_good_globs)
  in
  let lines =
    [
      (if bad && packs_chance state 10 then
         Some
           ("name = "
           ^ packs_toml_string
               (pick state [| "Rust"; "c-sharp"; ""; "_x"; "1x" |]))
       else if bad && packs_chance state 20 then None
       else Some ("name = " ^ packs_toml_string name));
      (if bad && packs_chance state 10 then
         Some
           ("sha256 = "
           ^ packs_toml_string
               (pick state
                  [|
                    String.make 64 'A';
                    String.make 63 '0';
                    String.make 65 '0';
                    "";
                  |]))
       else if bad && packs_chance state 20 then None
       else Some ("sha256 = " ^ packs_toml_string hash));
      (if bad && packs_chance state 12 then Some "license = 1"
       else if bad && packs_chance state 20 then None
       else
         Some
           ("license = "
           ^ packs_toml_string (pick state [| "MIT"; ""; "Apache-2.0 OR MIT" |])
           ));
      (if bad && packs_chance state 12 then Some "names = \"*.x\""
       else if bad && packs_chance state 20 then None
       else Some ("names = " ^ packs_strings names));
      (if bad && packs_chance state 15 then Some "file = \"x.wasm\"" else None);
    ]
  in
  "[[grammar]]\n" ^ String.concat "\n" (List.filter_map Fun.id lines) ^ "\n"

let packs_comments state ~bad =
  let line =
    if packs_chance state 3 then None
    else if bad && packs_chance state 8 then Some "line = \"//\""
    else
      Some
        ("line = "
        ^ packs_strings
            (packs_list state ~max:3 (fun state ->
                 pick state [| "//"; "#"; ""; "--"; "\xc3\xa9" |])))
  in
  let block =
    if packs_chance state 3 then None
    else
      Some
        ("block = ["
        ^ String.concat ", "
            (packs_list state ~max:3 (fun state ->
                 if bad && packs_chance state 8 then
                   packs_strings
                     (pick state [| [ "/*" ]; [ "/*"; "*/"; "*" ]; [] |])
                 else
                   packs_strings
                     (pick state
                        [|
                          [ "/*"; "*/" ];
                          [ "/**"; "*/" ];
                          [ "(*"; "*)" ];
                          [ ""; "" ];
                        |])))
        ^ "]")
  in
  let inner =
    if packs_chance state 2 then None
    else
      Some
        ("inner = "
        ^ packs_strings
            (packs_list state ~max:2 (fun state -> pick state [| "*"; "" |])))
  in
  let extra =
    if bad && packs_chance state 12 then Some "doc = [\"///\"]" else None
  in
  "[comments]\n"
  ^ String.concat "\n" (List.filter_map Fun.id [ line; block; inner; extra ])
  ^ "\n"

let packs_descriptor_bytes ?(grammars = []) state ~bad =
  let grammars =
    match grammars with
    | [] ->
        let count = 1 + Random.State.int state 3 in
        let names = [| "x"; "y"; "tsx"; "ocaml_interface"; "z9" |] in
        List.init count (fun _ ->
            ( pick state names,
              if packs_chance state 3 then packs_example_hash
              else packs_zero_hash ))
    | given -> given
  in
  let grammars =
    if bad then grammars
    else
      List.fold_left
        (fun kept (name, hash) ->
          if List.mem_assoc name kept then kept else kept @ [ (name, hash) ])
        [] grammars
  in
  let root =
    [
      packs_field state ~bad "sinter-spec"
        [| "1.0"; "0.0"; "10.20" |]
        [| "1.0"; "\"1.0.0\""; "\"01.0\""; "\"1\"" |];
      packs_field state ~bad "name"
        [| "x"; "a-b2"; "typescript" |]
        [| "\"Type\""; "\"a--b\""; "\"2a\""; "\"a-\""; "\"\"" |];
      packs_field state ~bad "version"
        [| "0.1.0"; "10.20.30"; "1.0.0" |]
        [| "\"1.0\""; "\"1.00.0\""; "\"1.0.0.0\""; "1" |];
      packs_field state ~bad "license"
        [| "MIT"; ""; "Apache-2.0" |]
        [| "true" |];
      packs_field state ~bad "name-separator" [| "."; "::"; " > " |]
        [| "\"\""; "1" |];
      (if packs_chance state 2 then None
       else
         Some
           ("foreign-tags = "
           ^ packs_strings
               (packs_list state ~max:3 (fun state ->
                    if bad && packs_chance state 6 then
                      pick state [| "@param"; ""; "a.b"; "\xc3\xa9" |]
                    else
                      pick state [| "param"; "see-also"; "Param2"; "returns" |]))
           ));
      (if bad && packs_chance state 15 then Some "extra = 1" else None);
    ]
  in
  let comments =
    if bad && packs_chance state 15 then "" else packs_comments state ~bad
  in
  let tables =
    if bad && packs_chance state 15 then "grammar = []\n"
    else
      String.concat "\n"
        (List.map
           (fun (name, hash) -> packs_grammar_table state ~bad ~name ~hash)
           grammars)
  in
  String.concat "\n" (List.filter_map Fun.id root)
  ^ "\n\n" ^ comments ^ "\n" ^ tables

let packs_mutate state bytes =
  let length = String.length bytes in
  if length = 0 then bytes
  else
    let index = Random.State.int state length in
    match Random.State.int state 3 with
    | 0 ->
        String.sub bytes 0 index
        ^ String.sub bytes (index + 1) (length - index - 1)
    | 1 ->
        String.sub bytes 0 index
        ^ String.make 1 (Char.chr (Random.State.int state 256))
        ^ String.sub bytes index (length - index)
    | _ ->
        String.mapi
          (fun k c ->
            if k = index then Char.chr (Random.State.int state 256) else c)
          bytes

let packs_descriptor_input state =
  match Random.State.int state 10 with
  | 0 | 1 | 2 | 3 -> packs_descriptor_bytes state ~bad:false
  | 4 | 5 | 6 -> packs_descriptor_bytes state ~bad:true
  | 7 | 8 -> packs_mutate state (packs_descriptor_bytes state ~bad:false)
  | _ ->
      String.init (Random.State.int state 24) (fun _ ->
          Char.chr (Random.State.int state 256))

let packs_texts list = `List (List.map (fun text -> `String text) list)

let packs_values descriptor : Yojson.Basic.t =
  let open Sinter_pack_descriptor in
  let module D = Descriptor in
  `Assoc
    [
      ( "block-pairs",
        `List
          (List.map
             (fun (a, b) -> `List [ `String a; `String b ])
             (D.block_pairs descriptor)) );
      ("foreign-tag-words", packs_texts (D.foreign_tag_words descriptor));
      ( "grammars",
        `List
          (List.map
             (fun (g : D.grammar) ->
               `Assoc
                 [
                   ( "globs",
                     packs_texts
                       (List.map
                          (fun glob ->
                            Text.encode (Sinter_paths.Glob.to_text glob))
                          g.globs) );
                   ("hash", `String (g.hash :> string));
                   ("license", `String g.license);
                   ("name", `String (g.grammar_name :> string));
                 ])
             (D.grammars descriptor)) );
      ("inner-sigils", packs_texts (D.inner_sigils descriptor));
      ("license", `String (D.license descriptor));
      ("line-sigils", packs_texts (D.line_sigils descriptor));
      ("name", `String (D.name descriptor :> string));
      ("name-separator", `String (D.name_separator descriptor));
      ("release", `String (D.release descriptor :> string));
      ("spec-version", `String (D.spec_version descriptor :> string));
    ]

let packs_descriptor_vector state =
  let bytes = packs_descriptor_input state in
  let result, values =
    match Sinter_pack_descriptor.Descriptor.read bytes with
    | Some descriptor -> ("valid", packs_values descriptor)
    | None -> ("invalid", `Assoc [])
  in
  `Assoc
    [
      ("form", `String "#descriptor-vector@r1");
      ("group", `String "descriptors");
      ("input", `String (hex_of_bytes bytes));
      ("result", `String result);
      ("values", values);
    ]

let packs_path_texts =
  [|
    "a.x";
    "src/a.x";
    "a.ts";
    "A.TS";
    "App.tsx";
    "x.tsx.bak";
    "Makefile";
    "sub/Makefile";
    "a\xc3\xa9";
    "a.\xc3\xa9";
    "ab";
    "aab";
    "...";
    ".x";
    "a";
    "a/b c";
    "x/a.x";
    "a/b/c/d.ts";
    "\xc3\xa9.x";
  |]

let packs_file_grammar_vector state =
  let rec valid_descriptor () =
    let bytes = packs_descriptor_bytes state ~bad:false in
    match Sinter_pack_descriptor.Descriptor.read bytes with
    | Some descriptor -> (bytes, descriptor)
    | None -> valid_descriptor ()
  in
  let bytes, descriptor = valid_descriptor () in
  let rec valid_path () =
    let text = pick state packs_path_texts in
    match Text.decode text with
    | Ok t -> (
        match Sinter_paths.Path.of_text t with
        | Ok path -> (text, path)
        | Error _ -> valid_path ())
    | Error _ -> valid_path ()
  in
  let text, path = valid_path () in
  let values =
    match Sinter_pack_descriptor.Descriptor.file_grammar descriptor path with
    | Some g -> `Assoc [ ("grammar", `String (g.grammar_name :> string)) ]
    | None -> `Assoc []
  in
  `Assoc
    [
      ("form", `String "#file-grammar-vector@r1");
      ("group", `String "file-grammars");
      ( "input",
        `Assoc
          [
            ("descriptor", `String (hex_of_bytes bytes)); ("path", `String text);
          ] );
      ("values", values);
    ]

let packs_core =
  lazy
    (match Sinter_grammars.Core.create () with
    | Ok core -> core
    | Error message -> failwith ("no core: " ^ message))

type packs_entry = Regular of string | Folder | Link | Other

let packs_payload bytes : Yojson.Basic.t =
  match Text.decode bytes with
  | Ok _ -> `String bytes
  | Error _ -> `Assoc [ ("hex", `String (hex_of_bytes bytes)) ]

let packs_entry_json = function
  | Regular bytes ->
      `Assoc
        [ ("content", packs_payload bytes); ("status", `String "regular-file") ]
  | Folder -> `Assoc [ ("status", `String "directory") ]
  | Link -> `Assoc [ ("status", `String "symbolic-link") ]
  | Other -> `Assoc [ ("status", `String "not-a-regular-file") ]

let packs_queries =
  [|
    "(comment) @comment\n";
    "(comment) @comment";
    "((comment) @comment (#eq? @comment \"x\"))\n";
    "\xff\xfe";
    "((comment) @comment (#eq? @comment \"a\nb\"))\n";
    "(comment)\n";
    "";
    "(comment) @comment @other\n";
  |]

let packs_minimal_module = "\x00asm\x01\x00\x00\x00"

let packs_wrong_sig_module =
  "\x00asm\x01\x00\x00\x00\x01\x04\x01\x60\x00\x00\x03\x02\x01\x00\x07\x11\x01\x0dtree_sitter_x\x00\x00\x0a\x04\x01\x02\x00\x0b"

let packs_invalid_pack_vector state =
  let wasm =
    pick state
      [|
        "not wasm";
        packs_minimal_module;
        packs_minimal_module ^ "\x00";
        packs_wrong_sig_module;
      |]
  in
  let wasm_hash = (Sinter_hashes.Hash.compute wasm :> string) in
  let names = [| "x"; "y"; "tsx" |] in
  let declared =
    ref
      (List.sort_uniq compare
         (List.init (1 + Random.State.int state 2) (fun _ -> pick state names)))
  in
  let descriptor_valid = ref false in
  let files = ref [] in
  let add path entry = files := (path, entry) :: !files in
  (match Random.State.int state 10 with
  | 0 -> ()
  | 1 -> add "pack.toml" Link
  | 2 -> add "pack.toml" Other
  | 3 -> add "pack.toml" Folder
  | 4 ->
      let bytes = packs_descriptor_input state in
      (match Sinter_pack_descriptor.Descriptor.read bytes with
      | Some descriptor ->
          descriptor_valid := true;
          declared :=
            List.map
              (fun (g : Sinter_pack_descriptor.Descriptor.grammar) ->
                (g.grammar_name :> string))
              (Sinter_pack_descriptor.Descriptor.grammars descriptor)
      | None -> ());
      add "pack.toml" (Regular bytes)
  | _ ->
      let bytes =
        packs_descriptor_bytes state ~bad:false
          ~grammars:(List.map (fun g -> (g, wasm_hash)) !declared)
      in
      descriptor_valid :=
        Option.is_some (Sinter_pack_descriptor.Descriptor.read bytes);
      add "pack.toml" (Regular bytes));
  let grammars =
    if !descriptor_valid && packs_chance state 2 then
      List.filter (fun _ -> packs_chance state 2) !declared |> function
      | [] -> [ List.hd !declared ]
      | some -> some
    else if (not !descriptor_valid) && packs_chance state 3 then [ "x" ]
    else []
  in
  let matched =
    if grammars = [] && !descriptor_valid then !declared else grammars
  in
  let grammars_link = packs_chance state 12 in
  if grammars_link then
    add "grammars" (pick state [| Link; Regular ""; Other |]);
  let queries_link = packs_chance state 12 in
  if queries_link then add "queries" (pick state [| Link; Regular ""; Other |]);
  List.iter
    (fun g ->
      if not grammars_link then
        begin match Random.State.int state 7 with
        | 0 -> ()
        | 1 -> add ("grammars/" ^ g ^ ".wasm") Link
        | 2 -> add ("grammars/" ^ g ^ ".wasm") Other
        | 3 -> add ("grammars/" ^ g ^ ".wasm") Folder
        | 4 -> add ("grammars/" ^ g ^ ".wasm") (Regular (wasm ^ "\x01"))
        | _ -> add ("grammars/" ^ g ^ ".wasm") (Regular wasm)
        end;
      if not queries_link then begin
        let dir_link = packs_chance state 10 in
        if dir_link then add ("queries/" ^ g) Link
        else
          List.iter
            (fun file ->
              match Random.State.int state 6 with
              | 0 -> ()
              | 1 -> add ("queries/" ^ g ^ "/" ^ file) Link
              | 2 -> add ("queries/" ^ g ^ "/" ^ file) Other
              | _ ->
                  add
                    ("queries/" ^ g ^ "/" ^ file)
                    (Regular (pick state packs_queries)))
            [ "tags.scm"; "definitions.scm"; "tests.scm" ]
      end)
    matched;
  List.iter
    (fun (path, entry) -> if packs_chance state 3 then add path entry)
    [
      ("README.md", Regular "");
      ("readme.md", Regular "x");
      ("fifo", Other);
      ("link", Link);
      ("sub/link", Link);
    ];
  let files = List.rev !files in
  let source =
    match
      Sinter_packs.Source.of_map
        (List.map
           (fun (path, entry) ->
             let path =
               match
                 Sinter_paths.Path.of_text (Result.get_ok (Text.decode path))
               with
               | Ok p -> p
               | Error _ -> invalid_arg "packs_invalid_pack_vector: path"
             in
             ( path,
               match entry with
               | Regular bytes -> Sinter_packs.Source.File bytes
               | Folder -> Directory
               | Link -> Symlink
               | Other -> Not_regular ))
           files)
    with
    | Ok source -> source
    | Error message -> invalid_arg ("packs_invalid_pack_vector: " ^ message)
  in
  let result =
    match
      Sinter_packs.Pack.validate_source (Lazy.force packs_core) source
        (List.map
           (fun g ->
             Option.get (Sinter_pack_descriptor.Grammar_name.of_string g))
           grammars)
    with
    | Ok _ -> "valid"
    | Error (Invalid _) -> "invalid"
    | Error _ -> invalid_arg "packs_invalid_pack_vector: no result"
  in
  `Assoc
    [
      ("form", `String "#invalid-pack-vector@r1");
      ("group", `String "invalid-packs");
      ( "input",
        `Assoc
          [
            ( "files",
              `Assoc
                (List.map
                   (fun (path, entry) -> (path, packs_entry_json entry))
                   files) );
            ("grammars", packs_texts grammars);
          ] );
      ("result", `String result);
    ]

let generate_packs ~count state =
  List.init count (fun index ->
      match index mod 3 with
      | 0 -> packs_descriptor_vector state
      | 1 -> packs_file_grammar_vector state
      | _ -> packs_invalid_pack_vector state)

let designs : design list =
  [
    { name = "text"; generate = generate_text };
    { name = "xml"; generate = generate_xml };
    { name = "files"; generate = generate_files };
    { name = "identifiers"; generate = generate_identifiers };
    { name = "data-forms"; generate = generate_data_forms };
    { name = "findings"; generate = generate_findings };
    { name = "object-store"; generate = generate_object_store };
    { name = "packs"; generate = generate_packs };
  ]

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
