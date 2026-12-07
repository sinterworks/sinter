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

let df_sinter_json_of_yojson (y : Yojson.Basic.t) : Sinter_json.t =
  match Sinter_json.read_json_text (canonical_json_line y) with
  | Some j -> j
  | None -> invalid_arg "df_sinter_json_of_yojson"

let df_hex_payload bytes : Yojson.Basic.t =
  `Assoc [ ("hex", `String (hex_of_bytes bytes)) ]

let df_random_bytes state max_len =
  let len = Random.State.int state (max_len + 1) in
  String.init len (fun _ -> Char.chr (Random.State.int state 256))

let df_req_cid_str = "req:442f852e381c18d89738bdf874e3c83b"

let df_req_cid =
  match Sinter_ontology.Content_id.of_string df_req_cid_str with
  | Some id -> id
  | None -> invalid_arg "df_req_cid"

let df_mk_opt = function Some x -> x | None -> invalid_arg "df_mk_opt"

let df_appr_1 =
  df_mk_opt
    (Sinter_ontology.Object.approval
       ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
       ~judges:df_req_cid ~revises:[]
       ~subject:(decode_valid_text "billing#cap")
       ~ts:(decode_valid_text "2026-10-31T14:05:09Z")
       ())

let df_appr_2 =
  df_mk_opt
    (Sinter_ontology.Object.approval
       ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
       ~judges:df_req_cid
       ~revises:[ Sinter_ontology.Object.content_id df_appr_1 ]
       ~subject:(decode_valid_text "billing#cap")
       ~ts:(decode_valid_text "2026-11-01T00:00:00Z")
       ())

let df_decl_1 =
  df_mk_opt
    (Sinter_ontology.Object.decline
       ~by:(decode_valid_text "Bo Chen <bo@example.com>")
       ~judges:df_req_cid
       ~revises:[ Sinter_ontology.Object.content_id df_appr_1 ]
       ~reason:(decode_valid_text "needs lower cap")
       ())

let df_void_a1_ada =
  df_mk_opt
    (Sinter_ontology.Object.void
       ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
       ~reason:(decode_valid_text "mistake")
       ~withdraws:(Sinter_ontology.Object.content_id df_appr_1)
       ~revises:[] ())

let df_void_a1_bo =
  df_mk_opt
    (Sinter_ontology.Object.void
       ~by:(decode_valid_text "Bo Chen <bo@example.com>")
       ~reason:(decode_valid_text "withdrawn by reviewer")
       ~withdraws:(Sinter_ontology.Object.content_id df_appr_1)
       ~revises:[] ())

let df_void_d1_ok =
  df_mk_opt
    (Sinter_ontology.Object.void
       ~by:(decode_valid_text "Bo Chen <bo@example.com>")
       ~reason:(decode_valid_text "withdrawn with copied revises")
       ~withdraws:(Sinter_ontology.Object.content_id df_decl_1)
       ~revises:[ Sinter_ontology.Object.content_id df_appr_1 ]
       ())

let df_void_d1_bad =
  df_mk_opt
    (Sinter_ontology.Object.void
       ~by:(decode_valid_text "Bo Chen <bo@example.com>")
       ~reason:(decode_valid_text "missing copied revises")
       ~withdraws:(Sinter_ontology.Object.content_id df_decl_1)
       ~revises:[] ())

let df_ext_acme =
  df_mk_opt
    (Sinter_ontology.Object.of_bytes
       "{\"kind\":\"acme/note\",\"note\":\"hello\",\"v\":1}")

let df_ext_acme_v2 =
  df_mk_opt
    (Sinter_ontology.Object.of_bytes
       "{\"edges\":[],\"kind\":\"acme/note\",\"v\":2}")

let df_ext_other =
  df_mk_opt
    (Sinter_ontology.Object.of_bytes "{\"kind\":\"other/note\",\"v\":1}")

let df_void_ext_acme =
  df_mk_opt
    (Sinter_ontology.Object.void
       ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
       ~reason:(decode_valid_text "remove note")
       ~withdraws:(Sinter_ontology.Object.content_id df_ext_acme)
       ~revises:[] ())

let df_name_obj =
  df_mk_opt (Sinter_ontology.Object.name (decode_valid_text "billing#cap"))

let df_pin_obj =
  df_mk_opt
    (Sinter_ontology.Object.pin
       ~name:(decode_valid_text "billing#unit")
       ~label:(decode_valid_text "r1"))

let df_obj_json o = yojson_of_sinter_json (Sinter_ontology.Object.json o)

let df_cid_str o =
  Sinter_ontology.Content_id.to_string (Sinter_ontology.Object.content_id o)

let df_obj_path_str o =
  Sinter_object_store.Object_path.to_string
    (Sinter_object_store.Object_path.of_object o)

let df_record_vector state =
  let kind_str, record =
    match Random.State.int state 8 with
    | 0 ->
        let v =
          pick state
            [|
              `Int 0;
              `Int (-9007199254740991);
              `Int 9007199254740991;
              `Bool true;
              `String "plain";
              `List [ `Int 1; `Bool false; `Assoc [ ("hex", `String "fffe") ] ];
              `Assoc [ ("a", `Int 1); ("b", `List []) ];
            |]
        in
        ("json-value", v)
    | 1 ->
        let v =
          match Random.State.int state 7 with
          | 0 -> `Assoc [ ("streams", `List []) ]
          | 1 ->
              `Assoc
                [
                  ( "streams",
                    `List
                      [
                        `String "acme/notes";
                        `String "finding";
                        `String "raw-finding";
                      ] );
                ]
          | 2 -> `Assoc [ ("streams", `List [ `String "b"; `String "a" ]) ]
          | 3 -> `Assoc [ ("streams", `List [ `String "a"; `String "a" ]) ]
          | 4 -> `Assoc [ ("streams", `List [ `String "active-streams" ]) ]
          | 5 -> `Assoc [ ("streams", `List [ `String "sinter/bad" ]) ]
          | _ -> `Assoc [ ("extra", `Int 1); ("streams", `List []) ]
        in
        ("active-streams", v)
    | 2 ->
        let src =
          pick state [| "head"; "work_1.a-2"; "base"; "a/b"; ""; "bad slot" |]
        in
        let p =
          pick state
            [| "docs/a.md"; "a/.../b.txt"; "../secret"; "/abs"; "a\x00b"; "" |]
        in
        let base = [ ("path", `String p); ("source", `String src) ] in
        let fields =
          if Random.State.int state 5 = 0 then ("extra", `Int 1) :: base
          else base
        in
        ("read-intent", `Assoc fields)
    | 3 ->
        let src = pick state [| "head"; "work"; "bad/slot" |] in
        let p = pick state [| "a.bin"; "docs/a.md"; "../bad" |] in
        let v =
          match Random.State.int state 9 with
          | 0 | 1 ->
              `Assoc
                [
                  ("content", df_hex_payload (df_random_bytes state 8));
                  ("path", `String p);
                  ("source", `String src);
                  ("status", `String "found");
                ]
          | 2 ->
              `Assoc
                [
                  ("path", `String p);
                  ("source", `String src);
                  ( "status",
                    `String
                      (pick state
                         [| "no-file"; "symbolic-link"; "not-a-regular-file" |])
                  );
                ]
          | 3 ->
              `Assoc
                [
                  ("path", `String p);
                  ("source", `String src);
                  ("status", `String "cannot-read");
                ]
          | 4 ->
              `Assoc
                [
                  ("path", `String p);
                  ("source", `String src);
                  ("status", `String "found");
                ]
          | 5 ->
              `Assoc
                [
                  ("content", df_hex_payload "");
                  ("path", `String p);
                  ("source", `String src);
                  ("status", `String "no-file");
                ]
          | 6 ->
              `Assoc
                [
                  ( "content",
                    `Assoc
                      [ ("hex", `String (pick state [| "FF"; "abc"; "0g" |])) ]
                  );
                  ("path", `String p);
                  ("source", `String src);
                  ("status", `String "found");
                ]
          | 7 ->
              `Assoc
                [
                  ("content", `String "fffe");
                  ("path", `String p);
                  ("source", `String src);
                  ("status", `String "found");
                ]
          | _ ->
              `Assoc
                [
                  ("extra", `Int 1);
                  ("path", `String p);
                  ("source", `String src);
                  ("status", `String "no-file");
                ]
        in
        ("file-content", v)
    | 4 ->
        let obj =
          pick state
            [|
              df_name_obj; df_pin_obj; df_appr_1; df_ext_acme; df_ext_acme_v2;
            |]
        in
        let cid = df_cid_str obj in
        let v =
          match Random.State.int state 7 with
          | 0 | 1 -> `Assoc [ ("id", `String cid); ("object", df_obj_json obj) ]
          | 2 ->
              `Assoc
                [
                  ("id", `String cid);
                  ("object", df_obj_json obj);
                  ("tree", `String (pick state [| "head"; "work"; "bad/slot" |]));
                ]
          | 3 ->
              `Assoc
                [
                  ("id", `String "name:00000000000000000000000000000000");
                  ("object", df_obj_json obj);
                ]
          | 4 ->
              `Assoc
                [
                  ("id", `String cid);
                  ( "object",
                    `Assoc [ ("kind", `String "sinter/note"); ("v", `Int 1) ] );
                ]
          | 5 ->
              `Assoc
                [
                  ("extra", `Int 1);
                  ("id", `String cid);
                  ("object", df_obj_json obj);
                ]
          | _ ->
              `Assoc
                [
                  ("id", `String cid);
                  ( "object",
                    `Assoc
                      [
                        ("edges", `List []);
                        ("kind", `String "acme/note");
                        ("v", `Int 1);
                      ] );
                ]
        in
        ("canonical-object", v)
    | 5 ->
        let cls =
          pick state
            [|
              "no-test"; "acme/warn"; "my-ns/check"; "sinter/bad"; "my--ns/a";
            |]
        in
        let subj = pick state [| "billing#cap"; "a.md"; " leading"; "a\t" |] in
        let msg = pick state [| "missing test"; "bad\nline"; "" |] in
        let ack = Random.State.bool state in
        let v =
          match Random.State.int state 8 with
          | 0 | 1 ->
              `Assoc
                [
                  ("ackable", `Bool ack);
                  ("class", `String cls);
                  ("message", `String msg);
                  ("related", `List []);
                  ("subject", `String subj);
                ]
          | 2 ->
              `Assoc
                [
                  ("ackable", `Bool ack);
                  ("class", `String cls);
                  ("location", `Assoc [ ("path", `String "docs/a.md") ]);
                  ("message", `String msg);
                  ("related", `List [ `Assoc [ ("message", `String "note") ] ]);
                  ("subject", `String subj);
                  ("tree", `String "head");
                ]
          | 3 ->
              let m_end = pick state [| 5; 6 |] in
              `Assoc
                [
                  ("ackable", `Bool ack);
                  ("class", `String cls);
                  ( "location",
                    `Assoc
                      [
                        ("path", `String "a.md");
                        ( "span",
                          `Assoc
                            [
                              ( "after",
                                `Assoc [ ("column", `Int 5); ("line", `Int 1) ]
                              );
                              ( "start",
                                `Assoc [ ("column", `Int 1); ("line", `Int 1) ]
                              );
                            ] );
                      ] );
                  ( "mark",
                    `Assoc
                      [
                        ("message", `String "here");
                        ( "span",
                          `Assoc
                            [
                              ( "after",
                                `Assoc
                                  [ ("column", `Int m_end); ("line", `Int 1) ]
                              );
                              ( "start",
                                `Assoc [ ("column", `Int 1); ("line", `Int 1) ]
                              );
                            ] );
                      ] );
                  ("message", `String msg);
                  ("related", `List []);
                  ("subject", `String subj);
                  ("tree", `String "head");
                ]
          | 4 ->
              `Assoc
                [
                  ("ackable", `Bool ack);
                  ("class", `String "no-test");
                  ("location", `Assoc [ ("path", `String "a.md") ]);
                  ("message", `String "no tree with location");
                  ("related", `List []);
                  ("subject", `String "a");
                ]
          | 5 ->
              `Assoc
                [
                  ("ackable", `Bool ack);
                  ("class", `String "no-test");
                  ("message", `String "unsorted related");
                  ( "related",
                    `List
                      [
                        `Assoc [ ("message", `String "b") ];
                        `Assoc [ ("message", `String "a") ];
                      ] );
                  ("subject", `String "a");
                ]
          | 6 ->
              `Assoc
                [
                  ("ackable", `Bool ack);
                  ("class", `String "no-test");
                  ("message", `String "related missing tree");
                  ( "related",
                    `List
                      [
                        `Assoc
                          [
                            ("location", `Assoc [ ("path", `String "a.md") ]);
                            ("message", `String "x");
                          ];
                      ] );
                  ("subject", `String "a");
                ]
          | _ ->
              `Assoc
                [
                  ("ackable", `Bool ack);
                  ("class", `String "no-test");
                  ("extra", `Int 1);
                  ("message", `String "extra");
                  ("related", `List []);
                  ("subject", `String "a");
                ]
        in
        ("finding", v)
    | 6 ->
        let kind =
          pick state [| "meta"; "acme/summary"; "sinter/bad"; "Bad" |]
        in
        let msg = pick state [| "two items checked"; ""; "a\nb" |] in
        let base = [ ("kind", `String kind); ("message", `String msg) ] in
        let fields =
          match Random.State.int state 5 with
          | 0 -> base
          | 1 -> ("tree", `String (pick state [| "work"; "a/b" |])) :: base
          | 2 -> ("details", `Assoc [ ("count", `Int 2) ]) :: base
          | 3 -> ("details", `List [ `Int 1 ]) :: base
          | _ -> ("extra", `Int 1) :: base
        in
        ("report", `Assoc fields)
    | _ ->
        let v =
          match Random.State.int state 9 with
          | 0 ->
              `Assoc
                [
                  ("confirm", `List [ `String "approves cap" ]);
                  ("object", df_obj_json df_appr_1);
                  ("op", `String "object-write");
                ]
          | 1 ->
              `Assoc
                [
                  ("confirm", `List []);
                  ("object", df_obj_json df_appr_1);
                  ("op", `String "object-write");
                ]
          | 2 ->
              `Assoc
                [
                  ( "object",
                    df_obj_json (pick state [| df_ext_acme; df_name_obj |]) );
                  ("op", `String "object-write");
                ]
          | 3 ->
              `Assoc
                [
                  ( "id",
                    `String
                      (df_cid_str (pick state [| df_appr_1; df_void_a1_ada |]))
                  );
                  ("op", `String "object-delete");
                  ( "void",
                    `String
                      (df_cid_str (pick state [| df_void_a1_ada; df_appr_1 |]))
                  );
                ]
          | 4 ->
              `Assoc
                [
                  ("content", df_hex_payload (df_random_bytes state 6));
                  ("op", `String "local-write");
                  ("path", `String (pick state [| "ev.json"; "../escape" |]));
                  ("slot", `String (pick state [| "sinter"; "acme"; "a/b" |]));
                ]
          | 5 ->
              `Assoc
                [
                  ("op", `String "local-delete");
                  ("path", `String (pick state [| "cache.bin"; "/abs" |]));
                  ("slot", `String (pick state [| "sinter"; "acme"; "" |]));
                ]
          | 6 ->
              `Assoc
                [
                  ("content", `String "00");
                  ("op", `String "local-write");
                  ("path", `String "a.bin");
                  ("slot", `String "sinter");
                ]
          | 7 -> `Assoc [ ("op", `String "rename"); ("path", `String "a.bin") ]
          | _ ->
              `Assoc
                [
                  ("extra", `Int 1);
                  ("op", `String "local-delete");
                  ("path", `String "a.bin");
                  ("slot", `String "sinter");
                ]
        in
        ("store-write", v)
  in
  let sk = df_mk_opt (Sinter_dataflow.Stream_kind.of_string kind_str) in
  let valid =
    Sinter_dataflow.Record.validate sk (df_sinter_json_of_yojson record)
  in
  `Assoc
    [
      ("form", `String "#record-vector@r1");
      ("group", `String "records");
      ("input", `Assoc [ ("kind", `String kind_str); ("record", record) ]);
      ("result", `String (if valid then "valid" else "invalid"));
    ]

let df_node_json ~name ~role ~req ~opt ~out : Yojson.Basic.t =
  `Assoc
    [
      ("name", `String name);
      ("optional-inputs", `List (List.map (fun s -> `String s) opt));
      ("outputs", `List (List.map (fun s -> `String s) out));
      ("required-inputs", `List (List.map (fun s -> `String s) req));
      ("role", `String role);
    ]

let df_graph_vector state =
  let graph : Yojson.Basic.t =
    match Random.State.int state 16 with
    | 0 ->
        `Assoc
          [ ("nodes", `List []); ("sources", `List []); ("streams", `Assoc []) ]
    | 1 ->
        let n = 2 + Random.State.int state 3 in
        let streams =
          List.init n (fun i -> (Printf.sprintf "s-%d" i, `String "json-value"))
        in
        let nodes =
          List.init (n - 1) (fun i ->
              df_node_json ~name:(Printf.sprintf "n-%d" i) ~role:"transform"
                ~req:[ Printf.sprintf "s-%d" i ]
                ~opt:(if i = 0 then [ "active-streams" ] else [])
                ~out:[ Printf.sprintf "s-%d" (i + 1) ])
        in
        `Assoc
          [
            ( "nodes",
              `List (if Random.State.bool state then List.rev nodes else nodes)
            );
            ("sources", `List [ `String "s-0" ]);
            ("streams", `Assoc streams);
          ]
    | 2 ->
        let out_kind =
          pick state
            [|
              "json-value";
              "read-intent";
              "file-content";
              "canonical-object";
              "finding";
            |]
        in
        let out_name =
          pick state [| "core-s"; "acme/s"; "beta/s"; "finding"; "report" |]
        in
        let streams =
          if out_name = "finding" || out_name = "report" then []
          else [ (out_name, `String out_kind) ]
        in
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"acme/lint" ~role:"transform" ~req:[]
                    ~opt:[] ~out:[ out_name ];
                ] );
            ("sources", `List []);
            ("streams", `Assoc streams);
          ]
    | 3 ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"files" ~role:"transform" ~req:[] ~opt:[]
                    ~out:[ "files" ];
                ] );
            ("sources", `List []);
            ("streams", `Assoc [ ("files", `String "file-content") ]);
          ]
    | 4 ->
        let via_opt = Random.State.bool state in
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"loop" ~role:"transform"
                    ~req:(if via_opt then [] else [ "s" ])
                    ~opt:(if via_opt then [ "s" ] else [])
                    ~out:[ "s" ];
                ] );
            ("sources", `List []);
            ("streams", `Assoc [ ("s", `String "json-value") ]);
          ]
    | 5 ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"a" ~role:"transform" ~req:[ "s2" ] ~opt:[]
                    ~out:[ "s1" ];
                  df_node_json ~name:"b" ~role:"transform" ~req:[ "s1" ] ~opt:[]
                    ~out:[ "s2" ];
                ] );
            ("sources", `List []);
            ( "streams",
              `Assoc
                [ ("s1", `String "json-value"); ("s2", `String "json-value") ]
            );
          ]
    | 6 ->
        let sink = pick state [| "finding"; "report"; "store-write" |] in
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"hr" ~role:"host-reader" ~req:[] ~opt:[]
                    ~out:[ sink ];
                ] );
            ("sources", `List []);
            ("streams", `Assoc []);
          ]
    | 7 ->
        let sink = pick state [| "finding"; "report"; "store-write" |] in
        let opt = Random.State.bool state in
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"r" ~role:"transform"
                    ~req:(if opt then [] else [ sink ])
                    ~opt:(if opt then [ sink ] else [])
                    ~out:[];
                ] );
            ("sources", `List []);
            ("streams", `Assoc []);
          ]
    | 8 ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"dup" ~role:"transform" ~req:[] ~opt:[]
                    ~out:[];
                  df_node_json ~name:"dup" ~role:"transform" ~req:[] ~opt:[]
                    ~out:[];
                ] );
            ("sources", `List []);
            ("streams", `Assoc []);
          ]
    | 9 ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"c" ~role:"transform" ~req:[ "missing" ]
                    ~opt:[] ~out:[];
                ] );
            ("sources", `List []);
            ("streams", `Assoc [ ("missing", `String "json-value") ]);
          ]
    | 10 ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"w" ~role:"transform" ~req:[] ~opt:[]
                    ~out:[ "cfg" ];
                ] );
            ("sources", `List [ `String "cfg" ]);
            ("streams", `Assoc [ ("cfg", `String "json-value") ]);
          ]
    | 11 ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"discover" ~role:"host-reader" ~req:[]
                    ~opt:[] ~out:[ "paths" ];
                  df_node_json ~name:"select" ~role:"transform" ~req:[ "paths" ]
                    ~opt:[] ~out:[ "intents" ];
                  df_node_json ~name:"fetch" ~role:"host-reader"
                    ~req:[ "intents" ] ~opt:[] ~out:[ "files" ];
                  df_node_json ~name:"check" ~role:"transform" ~req:[ "files" ]
                    ~opt:[ "absent" ] ~out:[ "finding" ];
                ] );
            ("sources", `List []);
            ( "streams",
              `Assoc
                [
                  ("files", `String "file-content");
                  ("intents", `String "read-intent");
                  ("paths", `String "json-value");
                ] );
          ]
    | 12 ->
        `Assoc
          [
            ("nodes", `List []);
            ("sources", `List []);
            ( "streams",
              `Assoc
                [
                  ( pick state [| "finding"; "active-streams"; "sinter/x" |],
                    `String "json-value" );
                ] );
          ]
    | 13 ->
        `Assoc
          [
            ("nodes", `List []);
            ("sources", `List []);
            ( "streams",
              `Assoc
                [
                  ( "s",
                    `String
                      (pick state
                         [| "report"; "store-write"; "active-streams" |]) );
                ] );
          ]
    | 14 ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"n" ~role:"transform" ~req:[ "s" ]
                    ~opt:[ "s" ] ~out:[];
                ] );
            ("sources", `List [ `String "s" ]);
            ("streams", `Assoc [ ("s", `String "json-value") ]);
          ]
    | _ ->
        `Assoc
          [
            ( "nodes",
              `List
                [
                  df_node_json ~name:"a" ~role:"transform" ~req:[ "in" ] ~opt:[]
                    ~out:[ "s1"; "s2" ];
                  df_node_json ~name:"b" ~role:"transform" ~req:[ "s1" ] ~opt:[]
                    ~out:[ "s3" ];
                  df_node_json ~name:"c" ~role:"transform" ~req:[ "s2" ] ~opt:[]
                    ~out:[ "s3" ];
                  df_node_json ~name:"d" ~role:"transform" ~req:[ "s3" ] ~opt:[]
                    ~out:[ "report" ];
                ] );
            ("sources", `List [ `String "in" ]);
            ( "streams",
              `Assoc
                [
                  ("in", `String "json-value");
                  ("s1", `String "json-value");
                  ("s2", `String "json-value");
                  ("s3", `String "json-value");
                ] );
          ]
  in
  let valid =
    Result.is_ok
      (Sinter_dataflow.Graph_descriptor.of_json
         (df_sinter_json_of_yojson graph))
  in
  `Assoc
    [
      ("form", `String "#graph-vector@r1");
      ("group", `String "graphs");
      ("input", graph);
      ("result", `String (if valid then "valid" else "invalid"));
    ]

let df_finding_sink_vector state =
  let count = Random.State.int state 5 in
  let make_em () =
    let prod =
      pick state
        [| "c1"; "c2"; "acme/lint"; "acme/other"; "beta/lint"; "sinter/bad" |]
    in
    let cls =
      pick state [| "no-test"; "stale-doc"; "acme/warn"; "beta/warn" |]
    in
    let subj = pick state [| "billing#cap"; "billing#due" |] in
    let msg = pick state [| "missing test"; "other message" |] in
    let ack = Random.State.bool state in
    let base =
      [
        ("ackable", `Bool ack);
        ("class", `String cls);
        ("message", `String msg);
        ("related", `List []);
        ("subject", `String subj);
      ]
    in
    let rec_json =
      match Random.State.int state 5 with
      | 0 -> `Assoc base
      | 1 | 2 -> `Assoc (("tree", `String "head") :: base)
      | 3 -> `Assoc (("tree", `String "base") :: base)
      | _ ->
          `Assoc
            [
              ("ackable", `Bool true);
              ("class", `String cls);
              ("message", `String msg);
              ("subject", `String subj);
            ]
    in
    `Assoc [ ("producer", `String prod); ("record", rec_json) ]
  in
  let emissions = List.init count (fun _ -> make_em ()) in
  let eval =
    List.fold_left
      (fun acc em ->
        match (acc, em) with
        | Error _, _ -> acc
        | Ok sink, `Assoc [ ("producer", `String p); ("record", r) ] -> (
            match
              ( Sinter_dataflow.Node_name.of_string p,
                Sinter_findings.Finding_parts.of_json
                  (df_sinter_json_of_yojson r) )
            with
            | Some producer, Ok f ->
                Sinter_dataflow.Finding_sink.add sink ~producer f
            | _ ->
                Error
                  (Sinter_dataflow.Run_fault.Invalid_input
                     { what = "emission"; detail = "bad" }))
        | _ -> invalid_arg "df_finding_sink_vector")
      (Ok Sinter_dataflow.Finding_sink.empty) emissions
  in
  let result, values =
    match eval with
    | Ok sink ->
        let fs =
          List.map
            (fun f ->
              yojson_of_sinter_json (Sinter_findings.Finding_parts.to_json f))
            (Sinter_dataflow.Finding_sink.findings sink)
        in
        ("ok", `Assoc [ ("findings", `List fs) ])
    | Error _ -> ("failed", `Assoc [])
  in
  `Assoc
    [
      ("form", `String "#finding-sink-vector@r1");
      ("group", `String "finding-sink");
      ("input", `Assoc [ ("emissions", `List emissions) ]);
      ("result", `String result);
      ("values", values);
    ]

module Df_fake_fs = struct
  type entry =
    | Regular of string
    | Dir
    | Symlink
    | Other
    | Read_error
    | Write_refused

  let nodes : (string list, entry) Hashtbl.t = Hashtbl.create 32
  let written_store : (string, string) Hashtbl.t = Hashtbl.create 16
  let written_local : (string, string) Hashtbl.t = Hashtbl.create 16
  let deleted_store : string list ref = ref []
  let deleted_local : string list ref = ref []

  let reset entries =
    Hashtbl.reset nodes;
    Hashtbl.reset written_store;
    Hashtbl.reset written_local;
    deleted_store := [];
    deleted_local := [];
    List.iter (fun (k, v) -> Hashtbl.replace nodes k v) entries

  let is_prefix a b =
    let rec go = function
      | [], _ :: _ -> true
      | x :: xs, y :: ys when String.equal x y -> go (xs, ys)
      | _ -> false
    in
    go (a, b)

  let is_implicit_dir names =
    Hashtbl.fold (fun k _ acc -> acc || is_prefix names k) nodes false

  let proper_ancestors names =
    let rec go pref = function
      | [] | [ _ ] -> []
      | x :: rest ->
          let next = pref @ [ x ] in
          next :: go next rest
    in
    go [] names

  let parent_of names =
    match List.rev names with [] | [ _ ] -> [] | _ :: rev -> List.rev rev

  let inspect ~root:_ names =
    let open Sinter_file_read.Store_fs in
    if names = [] then Error Invalid_names
    else
      let rec check_anc = function
        | [] -> `Continue
        | a :: rest -> (
            match Hashtbl.find_opt nodes a with
            | Some (Dir | Write_refused) -> check_anc rest
            | Some Read_error -> `Result (Ok Cannot_read)
            | Some (Regular _ | Symlink | Other) ->
                `Result (Ok (Blocked_ancestor a))
            | None ->
                if is_implicit_dir a then check_anc rest
                else `Result (Ok Missing))
      in
      match check_anc (proper_ancestors names) with
      | `Result r -> r
      | `Continue -> (
          match Hashtbl.find_opt nodes names with
          | Some (Regular b) -> Ok (Regular b)
          | Some Dir -> Ok Directory
          | Some Symlink -> Ok Symbolic_link
          | Some Other -> Ok Other_kind
          | Some Read_error -> Ok Cannot_read
          | Some Write_refused ->
              if is_implicit_dir names then Ok Directory else Ok (Regular "")
          | None -> if is_implicit_dir names then Ok Directory else Ok Missing)

  let ensure_dir ~root:_ names =
    let open Sinter_file_read.Store_fs in
    match names with
    | ".sinter" :: _ ->
        let rec step pref = function
          | [] -> Ok ()
          | x :: rest -> (
              let cur = pref @ [ x ] in
              match Hashtbl.find_opt nodes cur with
              | Some (Dir | Write_refused) -> step cur rest
              | Some (Regular _ | Symlink | Other | Read_error) ->
                  Error (Ancestor_not_directory cur)
              | None ->
                  if is_implicit_dir cur then (
                    Hashtbl.replace nodes cur Dir;
                    step cur rest)
                  else if
                    pref <> []
                    && Hashtbl.find_opt nodes pref = Some Write_refused
                  then Error (System { names = cur; error = Unix.EACCES })
                  else (
                    Hashtbl.replace nodes cur Dir;
                    step cur rest))
        in
        step [] names
    | _ -> Error Not_in_store

  let write_new_object ~root names bytes =
    let open Sinter_file_read.Store_fs in
    match names with
    | ".sinter" :: "objects" :: _ :: _ -> (
        let parent = parent_of names in
        match ensure_dir ~root parent with
        | Error e -> Error e
        | Ok () -> (
            if Hashtbl.find_opt nodes parent = Some Write_refused then
              Error (System { names; error = Unix.EACCES })
            else
              match Hashtbl.find_opt nodes names with
              | Some Write_refused ->
                  Error (System { names; error = Unix.EACCES })
              | Some _ -> Error Target_exists
              | None ->
                  if is_implicit_dir names then Error Target_exists
                  else (
                    Hashtbl.replace nodes names (Regular bytes);
                    Hashtbl.replace written_store (String.concat "/" names)
                      bytes;
                    Ok ())))
    | _ -> Error Not_in_store

  let write_local_file ~root names bytes =
    let open Sinter_file_read.Store_fs in
    match names with
    | ".sinter" :: "local" :: _ :: _ -> (
        let parent = parent_of names in
        match ensure_dir ~root parent with
        | Error e -> Error e
        | Ok () -> (
            if Hashtbl.find_opt nodes parent = Some Write_refused then
              Error (System { names; error = Unix.EACCES })
            else
              match Hashtbl.find_opt nodes names with
              | Some Write_refused ->
                  Error (System { names; error = Unix.EACCES })
              | Some (Dir | Symlink | Other | Read_error) ->
                  Error Target_not_regular
              | Some (Regular _) | None ->
                  if is_implicit_dir names then Error Target_not_regular
                  else (
                    Hashtbl.replace nodes names (Regular bytes);
                    Hashtbl.replace written_local (String.concat "/" names)
                      bytes;
                    Ok ())))
    | _ -> Error Not_in_store

  let delete_regular_file ~root:_ names =
    let open Sinter_file_read.Store_fs in
    match names with
    | ".sinter" :: area :: _ -> (
        let rec check_anc = function
          | [] -> Ok ()
          | a :: rest -> (
              match Hashtbl.find_opt nodes a with
              | Some (Dir | Write_refused) -> check_anc rest
              | Some (Regular _ | Symlink | Other | Read_error) ->
                  Error (Ancestor_not_directory a)
              | None ->
                  if is_implicit_dir a then check_anc rest
                  else Error (Ancestor_missing a))
        in
        let parent = parent_of names in
        match check_anc (proper_ancestors names) with
        | Error e -> Error e
        | Ok () -> (
            match Hashtbl.find_opt nodes names with
            | Some Write_refused ->
                Error (System { names; error = Unix.EACCES })
            | Some (Regular _) ->
                if Hashtbl.find_opt nodes parent = Some Write_refused then
                  Error (System { names; error = Unix.EACCES })
                else (
                  Hashtbl.remove nodes names;
                  let p = String.concat "/" names in
                  if String.equal area "objects" then
                    deleted_store := p :: !deleted_store
                  else if String.equal area "local" then
                    deleted_local := p :: !deleted_local;
                  Ok ())
            | Some (Dir | Symlink | Other | Read_error) ->
                Error Target_not_regular
            | None ->
                if is_implicit_dir names then Error Target_not_regular
                else Error Target_missing))
    | _ -> Error Not_in_store
end

module Df_sink = Sinter_dataflow.Store_write_sink.Make (Df_fake_fs)
module Df_run = Sinter_dataflow.Run.Make (Df_fake_fs)

let df_eval_execution (graph_y : Yojson.Basic.t) (sources_y : Yojson.Basic.t)
    (slots_y : Yojson.Basic.t) (transforms_y : Yojson.Basic.t) =
  let open Sinter_dataflow in
  let j_assoc = function
    | `Assoc xs -> xs
    | _ -> invalid_arg "expected assoc"
  in
  let j_list = function `List xs -> xs | _ -> invalid_arg "expected list" in
  let j_str = function `String s -> s | _ -> invalid_arg "expected string" in
  let fail = ("failed", `Assoc []) in
  match Graph_descriptor.of_json (df_sinter_json_of_yojson graph_y) with
  | Error _ -> fail
  | Ok gd -> (
      let parse_slot entry =
        let fields = j_assoc entry in
        match List.assoc_opt "error" fields with
        | Some (`String "read-error") ->
            Source_slot.make
              ~read:(fun p ->
                Error (Run_fault.Read_error { path = Some p; detail = "err" }))
              ~paths:(fun () ->
                Error (Run_fault.Read_error { path = None; detail = "err" }))
        | _ ->
            let tbl = Hashtbl.create 8 in
            let ps = ref [] in
            List.iter
              (fun (k, v) ->
                let p = os_valid_path k in
                ps := p :: !ps;
                let fs = j_assoc v in
                let st =
                  match j_str (List.assoc "status" fs) with
                  | "found" ->
                      let hex =
                        j_str
                          (List.assoc "hex" (j_assoc (List.assoc "content" fs)))
                      in
                      let b =
                        df_mk_opt
                          (Sinter_json.Hex_bytes.decode (decode_valid_text hex))
                      in
                      Ok (Record.Found b)
                  | "no-file" -> Ok Record.No_file
                  | "symbolic-link" -> Ok Record.Symbolic_link
                  | "not-a-regular-file" -> Ok Record.Not_a_regular_file
                  | "read-error" ->
                      Error
                        (Run_fault.Read_error { path = Some p; detail = "err" })
                  | _ -> invalid_arg "bad slot status"
                in
                Hashtbl.replace tbl k st)
              fields;
            let sorted = List.sort Path.compare !ps in
            Source_slot.make
              ~read:(fun p ->
                let k = Text.encode (Path.to_text p) in
                Option.value (Hashtbl.find_opt tbl k)
                  ~default:(Ok Record.No_file))
              ~paths:(fun () -> Ok sorted)
      in
      let parsed_slots =
        List.fold_left
          (fun acc (k, v) ->
            match
              (acc, Sinter_findings.Slot_name.of_text (decode_valid_text k))
            with
            | Ok lst, Some sl -> Ok ((sl, parse_slot v) :: lst)
            | _ -> Error ())
          (Ok []) (j_assoc slots_y)
      in
      let parsed_sources =
        List.fold_left
          (fun acc (k, v) ->
            match (acc, Stream_name.of_string k, v) with
            | Ok lst, Some sn, `List items ->
                Ok ((sn, List.map df_sinter_json_of_yojson items) :: lst)
            | _ -> Error ())
          (Ok []) (j_assoc sources_y)
      in
      match (parsed_slots, parsed_sources) with
      | Error (), _ | _, Error () -> fail
      | Ok slots, Ok sources -> (
          let transforms = j_assoc transforms_y in
          let nodes =
            List.map
              (fun nd ->
                match Node_descriptor.role nd with
                | Node_descriptor.Host_reader ->
                    let ins =
                      Node_descriptor.required_inputs nd
                      @ Node_descriptor.optional_inputs nd
                    in
                    let is_br =
                      List.exists
                        (fun s ->
                          Graph_descriptor.kind_of gd s
                          = Some Stream_kind.Read_intent)
                        ins
                    in
                    if is_br then Node.byte_reader nd
                    else
                      let out_s = List.hd (Node_descriptor.outputs nd) in
                      Node.discovery
                        (module struct
                          type state = unit

                          let descriptor = nd
                          let init () = Ok ()
                          let on_record () ~stream:_ _ ~emit:_ = Ok ()

                          let finish () ~paths ~emit =
                            List.iter
                              (fun (sl, ps) ->
                                let y =
                                  `Assoc
                                    [
                                      ( "paths",
                                        `List
                                          (List.map
                                             (fun p ->
                                               `String
                                                 (Text.encode (Path.to_text p)))
                                             (List.sort Path.compare ps)) );
                                      ( "source",
                                        `String
                                          (Text.encode
                                             (Sinter_findings.Slot_name.to_text
                                                sl)) );
                                    ]
                                in
                                emit out_s
                                  (Record.json (df_sinter_json_of_yojson y)))
                              paths;
                            Ok ()
                        end)
                | Node_descriptor.Transform ->
                    let n_str = Node_name.to_string (Node_descriptor.name nd) in
                    let cases =
                      match List.assoc_opt n_str transforms with
                      | None -> []
                      | Some obj -> j_list (List.assoc "cases" (j_assoc obj))
                    in
                    let decl_ins =
                      Node_descriptor.required_inputs nd
                      @ Node_descriptor.optional_inputs nd
                    in
                    Node.transform
                      (module struct
                        type state = (string, Sinter_json.t list) Hashtbl.t

                        let descriptor = nd

                        let init () =
                          let tbl = Hashtbl.create 4 in
                          List.iter
                            (fun s ->
                              Hashtbl.replace tbl (Stream_name.to_string s) [])
                            decl_ins;
                          Ok tbl

                        let on_record tbl ~stream r ~emit:_ =
                          let k = Stream_name.to_string stream in
                          let prev =
                            Option.value (Hashtbl.find_opt tbl k) ~default:[]
                          in
                          Hashtbl.replace tbl k (Record.to_json r :: prev);
                          Ok tbl

                        let finish tbl ~emit =
                          let sort_j =
                            List.sort Sinter_json.compare_canonical
                          in
                          let matches c =
                            let wh = j_assoc (List.assoc "when" (j_assoc c)) in
                            List.for_all
                              (fun s ->
                                let k = Stream_name.to_string s in
                                let got =
                                  sort_j
                                    (Option.value (Hashtbl.find_opt tbl k)
                                       ~default:[])
                                in
                                let exp =
                                  sort_j
                                    (List.map df_sinter_json_of_yojson
                                       (j_list (List.assoc k wh)))
                                in
                                List.equal Sinter_json.equal got exp)
                              decl_ins
                          in
                          match List.find_opt matches cases with
                          | None -> invalid_arg ("no case for " ^ n_str)
                          | Some c -> (
                              let cf = j_assoc c in
                              match List.assoc_opt "fault" cf with
                              | Some (`Bool true) ->
                                  Error
                                    (Run_fault.Invalid_input
                                       { what = "transform"; detail = "fault" })
                              | _ -> (
                                  match List.assoc_opt "emit" cf with
                                  | None -> Ok ()
                                  | Some e ->
                                      List.iter
                                        (fun (sn_str, items) ->
                                          let sn =
                                            df_mk_opt
                                              (Stream_name.of_string sn_str)
                                          in
                                          let kind =
                                            Option.value
                                              (Graph_descriptor.kind_of gd sn)
                                              ~default:Stream_kind.Json_value
                                          in
                                          List.iter
                                            (fun it ->
                                              let j =
                                                df_sinter_json_of_yojson it
                                              in
                                              let r =
                                                match Record.of_json kind j with
                                                | Some r -> r
                                                | None -> Record.json j
                                              in
                                              emit sn r)
                                            (j_list items))
                                        (j_assoc e);
                                      Ok ()))
                      end))
              (Graph_descriptor.nodes gd)
          in
          match
            Graph.make
              ~streams:(Graph_descriptor.streams gd)
              ~sources:(Graph_descriptor.sources gd)
              nodes
          with
          | Error _ -> fail
          | Ok g -> (
              match
                Df_run.run g ~sources:(List.rev sources) ~slots:(List.rev slots)
                  ~store:None
              with
              | Error _ -> fail
              | Ok outcome ->
                  let fs =
                    List.map
                      (fun f ->
                        yojson_of_sinter_json
                          (Sinter_findings.Finding_parts.to_json f))
                      outcome.findings
                  in
                  let rs =
                    List.map
                      (fun r -> yojson_of_sinter_json (Report_record.to_json r))
                      outcome.reports
                  in
                  ( "ok",
                    `Assoc [ ("findings", `List fs); ("reports", `List rs) ] )))
      )

let df_execution_vector state =
  let graph, sources, slots, transforms =
    match Random.State.int state 11 with
    | 0 ->
        let msg = pick state [| "missing test"; "stale" |] in
        let finding_y =
          `Assoc
            [
              ("ackable", `Bool true);
              ("class", `String "no-test");
              ("message", `String msg);
              ("related", `List []);
              ("subject", `String "billing#cap");
              ("tree", `String "head");
            ]
        in
        let rep_y =
          `Assoc [ ("kind", `String "meta"); ("message", `String "ok") ]
        in
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"check" ~role:"transform" ~req:[ "cfg" ]
                      ~opt:[] ~out:[ "finding"; "report" ];
                  ] );
              ("sources", `List [ `String "cfg" ]);
              ("streams", `Assoc [ ("cfg", `String "json-value") ]);
            ]
        in
        let src_val = `Assoc [ ("enabled", `Bool (Random.State.bool state)) ] in
        let t =
          `Assoc
            [
              ( "check",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ("finding", `List [ finding_y; finding_y ]);
                                    ("report", `List [ rep_y ]);
                                  ] );
                              ("when", `Assoc [ ("cfg", `List [ src_val ]) ]);
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [ ("cfg", `List [ src_val ]) ], `Assoc [], t)
    | 1 ->
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"p1" ~role:"transform" ~req:[ "src" ]
                      ~opt:[] ~out:[ "items" ];
                    df_node_json ~name:"p2" ~role:"transform" ~req:[ "src" ]
                      ~opt:[] ~out:[ "items" ];
                    df_node_json ~name:"c" ~role:"transform" ~req:[ "items" ]
                      ~opt:[] ~out:[ "report" ];
                  ] );
              ("sources", `List [ `String "src" ]);
              ( "streams",
                `Assoc
                  [
                    ("items", `String "json-value");
                    ("src", `String "json-value");
                  ] );
            ]
        in
        let item = `Assoc [ ("k", `Int (Random.State.int state 5)) ] in
        let t =
          `Assoc
            [
              ( "c",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "report",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("kind", `String "count");
                                              ("message", `String "two");
                                            ];
                                        ] );
                                  ] );
                              ( "when",
                                `Assoc [ ("items", `List [ item; item ]) ] );
                            ];
                        ] );
                  ] );
              ( "p1",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ("emit", `Assoc [ ("items", `List [ item ]) ]);
                              ("when", `Assoc [ ("src", `List [ `Int 1 ]) ]);
                            ];
                        ] );
                  ] );
              ( "p2",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ("emit", `Assoc [ ("items", `List [ item ]) ]);
                              ("when", `Assoc [ ("src", `List [ `Int 1 ]) ]);
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [ ("src", `List [ `Int 1 ]) ], `Assoc [], t)
    | 2 ->
        let b = df_random_bytes state 4 in
        let file_status =
          match Random.State.int state 5 with
          | 0 ->
              `Assoc
                [ ("content", df_hex_payload b); ("status", `String "found") ]
          | 1 -> `Assoc [ ("status", `String "symbolic-link") ]
          | 2 -> `Assoc [ ("status", `String "not-a-regular-file") ]
          | 3 -> `Assoc [ ("status", `String "read-error") ]
          | _ -> `Assoc [ ("status", `String "no-file") ]
        in
        let expected_fc =
          match file_status with
          | `Assoc [ ("content", c); ("status", `String "found") ] ->
              `Assoc
                [
                  ("content", c);
                  ("path", `String "a.bin");
                  ("source", `String "head");
                  ("status", `String "found");
                ]
          | `Assoc [ ("status", `String st) ] ->
              `Assoc
                [
                  ("path", `String "a.bin");
                  ("source", `String "head");
                  ("status", `String st);
                ]
          | _ -> invalid_arg "unexpected status"
        in
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"hr" ~role:"host-reader" ~req:[ "ri" ]
                      ~opt:[] ~out:[ "fc" ];
                    df_node_json ~name:"c" ~role:"transform" ~req:[ "fc" ]
                      ~opt:[] ~out:[ "report" ];
                  ] );
              ("sources", `List [ `String "ri" ]);
              ( "streams",
                `Assoc
                  [
                    ("fc", `String "file-content"); ("ri", `String "read-intent");
                  ] );
            ]
        in
        let intent =
          `Assoc [ ("path", `String "a.bin"); ("source", `String "head") ]
        in
        let t =
          `Assoc
            [
              ( "c",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "report",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("kind", `String "read");
                                              ("message", `String "done");
                                            ];
                                        ] );
                                  ] );
                              ("when", `Assoc [ ("fc", `List [ expected_fc ]) ]);
                            ];
                        ] );
                  ] );
            ]
        in
        ( g,
          `Assoc [ ("ri", `List [ intent; intent ]) ],
          `Assoc [ ("head", `Assoc [ ("a.bin", file_status) ]) ],
          t )
    | 3 ->
        let select_bad = Random.State.bool state in
        let chosen = if select_bad then "secret.bin" else "docs/a.md" in
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"discover" ~role:"host-reader" ~req:[]
                      ~opt:[] ~out:[ "paths" ];
                    df_node_json ~name:"select" ~role:"transform"
                      ~req:[ "paths" ] ~opt:[] ~out:[ "intents" ];
                    df_node_json ~name:"fetch" ~role:"host-reader"
                      ~req:[ "intents" ] ~opt:[] ~out:[ "files" ];
                    df_node_json ~name:"check" ~role:"transform"
                      ~req:[ "files" ] ~opt:[] ~out:[ "report" ];
                  ] );
              ("sources", `List []);
              ( "streams",
                `Assoc
                  [
                    ("files", `String "file-content");
                    ("intents", `String "read-intent");
                    ("paths", `String "json-value");
                  ] );
            ]
        in
        let slots =
          `Assoc
            [
              ( "work",
                `Assoc
                  [
                    ( "docs/a.md",
                      `Assoc
                        [
                          ("content", df_hex_payload "hi");
                          ("status", `String "found");
                        ] );
                    ("secret.bin", `Assoc [ ("status", `String "read-error") ]);
                  ] );
            ]
        in
        let t =
          `Assoc
            [
              ( "check",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "report",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("kind", `String "ok");
                                              ("message", `String "read good");
                                            ];
                                        ] );
                                  ] );
                              ( "when",
                                `Assoc
                                  [
                                    ( "files",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("content", df_hex_payload "hi");
                                              ("path", `String "docs/a.md");
                                              ("source", `String "work");
                                              ("status", `String "found");
                                            ];
                                        ] );
                                  ] );
                            ];
                        ] );
                  ] );
              ( "select",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "intents",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("path", `String chosen);
                                              ("source", `String "work");
                                            ];
                                        ] );
                                  ] );
                              ( "when",
                                `Assoc
                                  [
                                    ( "paths",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ( "paths",
                                                `List
                                                  [
                                                    `String "docs/a.md";
                                                    `String "secret.bin";
                                                  ] );
                                              ("source", `String "work");
                                            ];
                                        ] );
                                  ] );
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [], slots, t)
    | 4 ->
        let cls = pick state [| "acme/warn"; "no-test"; "beta/warn" |] in
        let f =
          `Assoc
            [
              ("ackable", `Bool true);
              ("class", `String cls);
              ("message", `String "m");
              ("related", `List []);
              ("subject", `String "s");
              ("tree", `String "head");
            ]
        in
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"acme/lint" ~role:"transform" ~req:[]
                      ~opt:[] ~out:[ "raw" ];
                    df_node_json ~name:"fwd" ~role:"transform" ~req:[ "raw" ]
                      ~opt:[] ~out:[ "finding" ];
                  ] );
              ("sources", `List []);
              ("streams", `Assoc [ ("raw", `String "finding") ]);
            ]
        in
        let t =
          `Assoc
            [
              ( "acme/lint",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ("emit", `Assoc [ ("raw", `List [ f ]) ]);
                              ("when", `Assoc []);
                            ];
                        ] );
                  ] );
              ( "fwd",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ("emit", `Assoc [ ("finding", `List [ f ]) ]);
                              ("when", `Assoc [ ("raw", `List [ f ]) ]);
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [], `Assoc [], t)
    | 5 ->
        let kind = pick state [| "acme/info"; "meta"; "beta/info" |] in
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"acme/lint" ~role:"transform" ~req:[]
                      ~opt:[] ~out:[ "report" ];
                  ] );
              ("sources", `List []);
              ("streams", `Assoc []);
            ]
        in
        let t =
          `Assoc
            [
              ( "acme/lint",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "report",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("kind", `String kind);
                                              ("message", `String "hi");
                                            ];
                                        ] );
                                  ] );
                              ("when", `Assoc []);
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [], `Assoc [], t)
    | 6 ->
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"c" ~role:"transform"
                      ~req:[ "active-streams" ] ~opt:[ "opt" ] ~out:[ "report" ];
                  ] );
              ("sources", `List []);
              ("streams", `Assoc []);
            ]
        in
        let t =
          `Assoc
            [
              ( "c",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "report",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("kind", `String "meta");
                                              ("message", `String "seen");
                                            ];
                                        ] );
                                  ] );
                              ( "when",
                                `Assoc
                                  [
                                    ( "active-streams",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ( "streams",
                                                `List [ `String "report" ] );
                                            ];
                                        ] );
                                    ("opt", `List []);
                                  ] );
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [], `Assoc [], t)
    | 7 ->
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"good" ~role:"transform" ~req:[] ~opt:[]
                      ~out:[ "report" ];
                    df_node_json ~name:"bad" ~role:"transform" ~req:[] ~opt:[]
                      ~out:[];
                  ] );
              ("sources", `List []);
              ("streams", `Assoc []);
            ]
        in
        let t =
          `Assoc
            [
              ( "bad",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc [ ("fault", `Bool true); ("when", `Assoc []) ];
                        ] );
                  ] );
              ( "good",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "report",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("kind", `String "meta");
                                              ("message", `String "withheld");
                                            ];
                                        ] );
                                  ] );
                              ("when", `Assoc []);
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [], `Assoc [], t)
    | 8 ->
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"w" ~role:"transform" ~req:[] ~opt:[]
                      ~out:[ "store-write" ];
                  ] );
              ("sources", `List []);
              ("streams", `Assoc []);
            ]
        in
        let t =
          `Assoc
            [
              ( "w",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "store-write",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("op", `String "local-delete");
                                              ("path", `String "a.txt");
                                              ("slot", `String "sinter");
                                            ];
                                        ] );
                                  ] );
                              ("when", `Assoc []);
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [], `Assoc [], t)
    | 9 ->
        let o = pick state [| df_ext_acme; df_ext_other; df_name_obj |] in
        let envelope =
          `Assoc [ ("id", `String (df_cid_str o)); ("object", df_obj_json o) ]
        in
        let g =
          `Assoc
            [
              ( "nodes",
                `List
                  [
                    df_node_json ~name:"acme/lint" ~role:"transform" ~req:[]
                      ~opt:[] ~out:[ "objs" ];
                    df_node_json ~name:"fwd" ~role:"transform" ~req:[ "objs" ]
                      ~opt:[] ~out:[ "report" ];
                  ] );
              ("sources", `List []);
              ("streams", `Assoc [ ("objs", `String "canonical-object") ]);
            ]
        in
        let t =
          `Assoc
            [
              ( "acme/lint",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ("emit", `Assoc [ ("objs", `List [ envelope ]) ]);
                              ("when", `Assoc []);
                            ];
                        ] );
                  ] );
              ( "fwd",
                `Assoc
                  [
                    ( "cases",
                      `List
                        [
                          `Assoc
                            [
                              ( "emit",
                                `Assoc
                                  [
                                    ( "report",
                                      `List
                                        [
                                          `Assoc
                                            [
                                              ("kind", `String "seen");
                                              ("message", `String "object");
                                            ];
                                        ] );
                                  ] );
                              ("when", `Assoc [ ("objs", `List [ envelope ]) ]);
                            ];
                        ] );
                  ] );
            ]
        in
        (g, `Assoc [], `Assoc [], t)
    | _ ->
        let g =
          `Assoc
            [
              ("nodes", `List []);
              ("sources", `List [ `String "cfg" ]);
              ("streams", `Assoc [ ("cfg", `String "read-intent") ]);
            ]
        in
        let sources =
          match Random.State.int state 4 with
          | 0 -> `Assoc []
          | 1 -> `Assoc [ ("cfg", `Int 1) ]
          | 2 ->
              `Assoc
                [
                  ( "cfg",
                    `List
                      [
                        `Assoc
                          [
                            ("path", `String "/abs"); ("source", `String "head");
                          ];
                      ] );
                ]
          | _ -> `Assoc [ ("cfg", `List []); ("extra", `List []) ]
        in
        (g, sources, `Assoc [], `Assoc [])
  in
  let result, values = df_eval_execution graph sources slots transforms in
  `Assoc
    [
      ("form", `String "#execution-vector@r1");
      ("group", `String "execution");
      ( "input",
        `Assoc
          [
            ("graph", graph);
            ("source-slots", slots);
            ("sources", sources);
            ("transforms", transforms);
          ] );
      ("result", `String result);
      ("values", values);
    ]

let df_run_after_read_error target emissions =
  let open Sinter_dataflow in
  let name s = df_mk_opt (Stream_name.of_string s) in
  let ri = name "ri" in
  let fc = name "fc" in
  let transform node_name outputs finish =
    Node.transform
      (module struct
        type state = unit

        let descriptor =
          df_mk_opt
            (Node_descriptor.make ~name:node_name ~role:Transform
               ~required_inputs:[] ~optional_inputs:[] ~outputs)

        let init () = Ok ()
        let on_record () ~stream:_ _ ~emit:_ = Ok ()

        let finish () ~emit =
          finish emit;
          Ok ()
      end)
  in
  let producers = List.sort_uniq Node_name.compare (List.map fst emissions) in
  let emitters =
    List.map
      (fun producer ->
        transform producer [ Stream_name.store_write ] (fun emit ->
            List.iter
              (fun (p, intent) ->
                if Node_name.equal p producer then
                  emit Stream_name.store_write (Record.store_write intent))
              emissions))
      producers
  in
  let work =
    df_mk_opt (Sinter_findings.Slot_name.of_text (decode_valid_text "work"))
  in
  let trigger =
    transform
      (df_mk_opt (Node_name.of_string "read-trigger"))
      [ ri ]
      (fun emit ->
        emit ri (Record.read_intent ~source:work (os_valid_path "a.md")))
  in
  let fetch =
    Node.byte_reader
      (df_mk_opt
         (Node_descriptor.make
            ~name:(df_mk_opt (Node_name.of_string "fetch"))
            ~role:Host_reader ~required_inputs:[ ri ] ~optional_inputs:[]
            ~outputs:[ fc ]))
  in
  let slot =
    Source_slot.make
      ~read:(fun path ->
        Error
          (Run_fault.Read_error
             { path = Some path; detail = "the system cannot read the file" }))
      ~paths:(fun () -> Ok [])
  in
  match
    Graph.make
      ~streams:[ (ri, Stream_kind.Read_intent); (fc, Stream_kind.File_content) ]
      ~sources:[]
      (emitters @ [ trigger; fetch ])
  with
  | Error _ -> ("ok", `Assoc [])
  | Ok g -> (
      match
        Df_run.run g ~sources:[] ~slots:[ (work, slot) ] ~store:(Some target)
      with
      | Error (Run_fault.Read_error _) -> ("failed", `Assoc [])
      | _ -> ("ok", `Assoc []))

let df_store_write_sink_vector state =
  let ( files_y,
        base_y,
        persons_y,
        agent_exec,
        person_confirmed,
        prior_read_err,
        emissions_y ) =
    match Random.State.int state 11 with
    | 0 -> (`Assoc [], None, None, false, false, false, [])
    | 1 ->
        let confirmed = Random.State.bool state in
        let agent = Random.State.bool state in
        let existing_same = Random.State.bool state in
        let files =
          if existing_same then
            `Assoc
              [
                ( df_obj_path_str df_appr_1,
                  `Assoc
                    [
                      ( "content",
                        `String (Sinter_ontology.Object.bytes df_appr_1) );
                      ("status", `String "found");
                    ] );
              ]
          else `Assoc []
        in
        let ems =
          [
            `Assoc
              [
                ( "intent",
                  `Assoc
                    [
                      ("confirm", `List [ `String "approves cap" ]);
                      ( "object",
                        df_obj_json
                          (if existing_same then df_appr_1
                           else pick state [| df_appr_1; df_appr_2 |]) );
                      ("op", `String "object-write");
                    ] );
                ("producer", `String "writer");
              ];
          ]
        in
        (files, None, None, agent, confirmed, false, ems)
    | 2 ->
        let ts =
          pick state
            [|
              "2024-02-29T00:00:00Z";
              "2000-02-29T23:59:59Z";
              "2026-02-29T12:00:00Z";
              "1900-02-29T12:00:00Z";
              "2026-10-31t14:05:09Z";
              "2026-10-31T14:05:60Z";
              "2026-04-31T00:00:00Z";
            |]
        in
        let o =
          df_mk_opt
            (Sinter_ontology.Object.approval
               ~by:(decode_valid_text "Ada Lovelace <ada@example.com>")
               ~judges:df_req_cid ~revises:[] ~ts:(decode_valid_text ts) ())
        in
        ( `Assoc [],
          None,
          None,
          false,
          true,
          false,
          [
            `Assoc
              [
                ( "intent",
                  `Assoc
                    [
                      ("object", df_obj_json o); ("op", `String "object-write");
                    ] );
                ("producer", `String "writer");
              ];
          ] )
    | 3 ->
        let prod = pick state [| "acme/w"; "other/w"; "writer" |] in
        let target_obj = pick state [| df_ext_acme; df_ext_other |] in
        let with_confirm = Random.State.bool state in
        let confirmed = Random.State.bool state in
        let base_fields =
          [ ("object", df_obj_json target_obj); ("op", `String "object-write") ]
        in
        let fields =
          if with_confirm then
            ("confirm", `List [ `String "ext item" ]) :: base_fields
          else base_fields
        in
        ( `Assoc [],
          None,
          None,
          Random.State.bool state,
          confirmed,
          false,
          [ `Assoc [ ("intent", `Assoc fields); ("producer", `String prod) ] ]
        )
    | 4 ->
        let in_base = Random.State.bool state in
        let good_void = Random.State.bool state in
        let v = if good_void then df_void_d1_ok else df_void_d1_bad in
        let files =
          if in_base then `Assoc []
          else
            `Assoc
              [
                ( df_obj_path_str df_decl_1,
                  `Assoc
                    [
                      ( "content",
                        `String (Sinter_ontology.Object.bytes df_decl_1) );
                      ("status", `String "found");
                    ] );
              ]
        in
        let base =
          if in_base then
            Some
              (`Assoc
                 [
                   ( df_obj_path_str df_decl_1,
                     `String (Sinter_ontology.Object.bytes df_decl_1) );
                   ( ".sinter/objects/aa/aa000000000000000000000000000000.json",
                     `String "corrupt unrelated" );
                 ])
          else None
        in
        ( files,
          base,
          None,
          false,
          true,
          false,
          [
            `Assoc
              [
                ( "intent",
                  `Assoc
                    [
                      ("object", df_obj_json v); ("op", `String "object-write");
                    ] );
                ("producer", `String "writer");
              ];
          ] )
    | 5 ->
        let same_batch = Random.State.bool state in
        let persons =
          match Random.State.int state 3 with
          | 0 -> None
          | 1 -> Some (`List [ `String "Ada Lovelace <ada@example.com>" ])
          | _ -> Some (`List [ `String "Bo Chen <bo@example.com>" ])
        in
        let files =
          let a1_entry =
            ( df_obj_path_str df_appr_1,
              `Assoc
                [
                  ("content", `String (Sinter_ontology.Object.bytes df_appr_1));
                  ("status", `String "found");
                ] )
          in
          if same_batch then `Assoc [ a1_entry ]
          else
            `Assoc
              [
                a1_entry;
                ( df_obj_path_str df_void_a1_ada,
                  `Assoc
                    [
                      ( "content",
                        `String (Sinter_ontology.Object.bytes df_void_a1_ada) );
                      ("status", `String "found");
                    ] );
              ]
        in
        let del =
          `Assoc
            [
              ( "intent",
                `Assoc
                  [
                    ("id", `String (df_cid_str df_appr_1));
                    ("op", `String "object-delete");
                    ("void", `String (df_cid_str df_void_a1_ada));
                  ] );
              ("producer", `String "writer");
            ]
        in
        let ems =
          if same_batch then
            [
              `Assoc
                [
                  ( "intent",
                    `Assoc
                      [
                        ("object", df_obj_json df_void_a1_ada);
                        ("op", `String "object-write");
                      ] );
                  ("producer", `String "writer");
                ];
              del;
            ]
          else if Random.State.bool state then
            [
              del;
              `Assoc
                [
                  ( "intent",
                    `Assoc
                      [
                        ("id", `String (df_cid_str df_appr_1));
                        ("op", `String "object-delete");
                        ("void", `String (df_cid_str df_void_a1_bo));
                      ] );
                  ("producer", `String "w2");
                ];
            ]
          else [ del ]
        in
        let files =
          if same_batch then files
          else
            match files with
            | `Assoc xs ->
                `Assoc
                  (( df_obj_path_str df_void_a1_bo,
                     `Assoc
                       [
                         ( "content",
                           `String (Sinter_ontology.Object.bytes df_void_a1_bo)
                         );
                         ("status", `String "found");
                       ] )
                  :: xs)
            | other -> other
        in
        (files, None, persons, false, true, false, ems)
    | 6 ->
        let prod = pick state [| "writer"; "acme/w" |] in
        let slot = pick state [| "sinter"; "acme"; "other" |] in
        let bytes = df_random_bytes state 6 in
        let conflict = Random.State.int state 4 in
        let em1 =
          `Assoc
            [
              ( "intent",
                `Assoc
                  [
                    ("content", df_hex_payload bytes);
                    ("op", `String "local-write");
                    ("path", `String "dir");
                    ("slot", `String slot);
                  ] );
              ("producer", `String prod);
            ]
        in
        let ems =
          match conflict with
          | 0 -> [ em1 ]
          | 1 ->
              [
                em1;
                `Assoc
                  [
                    ( "intent",
                      `Assoc
                        [
                          ("op", `String "local-delete");
                          ("path", `String "dir");
                          ("slot", `String slot);
                        ] );
                    ("producer", `String prod);
                  ];
              ]
          | 2 ->
              [
                em1;
                `Assoc
                  [
                    ( "intent",
                      `Assoc
                        [
                          ("content", df_hex_payload "xx");
                          ("op", `String "local-write");
                          ("path", `String "dir/child");
                          ("slot", `String slot);
                        ] );
                    ("producer", `String prod);
                  ];
              ]
          | _ ->
              [
                em1;
                `Assoc
                  [
                    ( "intent",
                      `Assoc
                        [
                          ("content", df_hex_payload (bytes ^ "diff"));
                          ("op", `String "local-write");
                          ("path", `String "dir");
                          ("slot", `String slot);
                        ] );
                    ("producer", `String prod);
                  ];
              ]
        in
        (`Assoc [], None, None, true, false, false, ems)
    | 7 ->
        let exists = Random.State.bool state in
        let refused_parent = Random.State.bool state in
        let files =
          let l =
            (if refused_parent then
               [
                 ( ".sinter/local/sinter",
                   `Assoc [ ("status", `String "write-refused") ] );
               ]
             else [])
            @
            if exists then
              [
                ( ".sinter/local/sinter/f.txt",
                  `Assoc
                    [ ("content", `String "old"); ("status", `String "found") ]
                );
              ]
            else []
          in
          `Assoc l
        in
        let ems =
          [
            `Assoc
              [
                ( "intent",
                  `Assoc
                    [
                      ("op", `String "local-delete");
                      ("path", `String "f.txt");
                      ("slot", `String "sinter");
                    ] );
                ("producer", `String "writer");
              ];
          ]
        in
        (files, None, None, false, false, false, ems)
    | 8 ->
        let blocker =
          pick state
            [|
              (".sinter", `Assoc [ ("status", `String "symbolic-link") ]);
              ( ".sinter/objects",
                `Assoc [ ("content", `String "f"); ("status", `String "found") ]
              );
              (".sinter/objects", `Assoc [ ("status", `String "read-error") ]);
              (".sinter/objects", `Assoc [ ("status", `String "write-refused") ]);
              ( df_obj_path_str df_appr_1,
                `Assoc
                  [ ("content", `String "diff"); ("status", `String "found") ]
              );
            |]
        in
        ( `Assoc [ blocker ],
          None,
          None,
          false,
          true,
          false,
          [
            `Assoc
              [
                ( "intent",
                  `Assoc
                    [
                      ("object", df_obj_json df_appr_1);
                      ("op", `String "object-write");
                    ] );
                ("producer", `String "writer");
              ];
          ] )
    | 9 ->
        let files =
          `Assoc
            [
              ( df_obj_path_str df_ext_acme,
                `Assoc
                  [
                    ( "content",
                      `String (Sinter_ontology.Object.bytes df_ext_acme) );
                    ("status", `String "found");
                  ] );
              ( df_obj_path_str df_void_ext_acme,
                `Assoc
                  [
                    ( "content",
                      `String (Sinter_ontology.Object.bytes df_void_ext_acme) );
                    ("status", `String "found");
                  ] );
            ]
        in
        let prod = pick state [| "acme/w"; "other/w" |] in
        ( files,
          None,
          None,
          false,
          false,
          false,
          [
            `Assoc
              [
                ( "intent",
                  `Assoc
                    [
                      ("id", `String (df_cid_str df_ext_acme));
                      ("op", `String "object-delete");
                      ("void", `String (df_cid_str df_void_ext_acme));
                    ] );
                ("producer", `String prod);
              ];
          ] )
    | _ ->
        let prod, slot =
          pick state [| ("writer", "sinter"); ("acme/w", "acme") |]
        in
        let ems =
          List.init (Random.State.int state 3) (fun i ->
              `Assoc
                [
                  ( "intent",
                    `Assoc
                      [
                        ("content", df_hex_payload (df_random_bytes state 4));
                        ("op", `String "local-write");
                        ("path", `String (Printf.sprintf "f%d" i));
                        ("slot", `String slot);
                      ] );
                  ("producer", `String prod);
                ])
        in
        (`Assoc [], None, None, false, false, true, ems)
  in
  let decode_bytes_y = function
    | `String s -> s
    | `Assoc [ ("hex", `String h) ] ->
        df_mk_opt (Sinter_json.Hex_bytes.decode (decode_valid_text h))
    | _ -> invalid_arg "decode_bytes_y"
  in
  let j_assoc = function
    | `Assoc xs -> xs
    | _ -> invalid_arg "expected assoc"
  in
  let j_str = function `String s -> s | _ -> invalid_arg "expected str" in
  let fake_entries =
    List.map
      (fun (k, v) ->
        let fs = j_assoc v in
        let e =
          match j_str (List.assoc "status" fs) with
          | "found" ->
              Df_fake_fs.Regular (decode_bytes_y (List.assoc "content" fs))
          | "directory" -> Df_fake_fs.Dir
          | "symbolic-link" -> Df_fake_fs.Symlink
          | "not-a-regular-file" -> Df_fake_fs.Other
          | "read-error" -> Df_fake_fs.Read_error
          | "write-refused" -> Df_fake_fs.Write_refused
          | _ -> invalid_arg "bad status"
        in
        (String.split_on_char '/' k, e))
      (j_assoc files_y)
  in
  let base_store =
    Option.map
      (fun by ->
        List.fold_left
          (fun acc (k, v) ->
            match
              Sinter_object_store.Store_file.classify (os_valid_path k)
                (decode_bytes_y v)
            with
            | Sinter_object_store.Store_file.Valid o ->
                Sinter_object_store.Store.add acc o
            | _ -> acc)
          Sinter_object_store.Store.empty (j_assoc by))
      base_y
  in
  let persons =
    match persons_y with
    | None -> Sinter_ontology.Persons.unbound
    | Some (`List ps) ->
        Sinter_ontology.Persons.listed
          (List.map (fun p -> decode_valid_text (j_str p)) ps)
    | _ -> invalid_arg "bad persons"
  in
  let target : Sinter_dataflow.Store_write_sink.target =
    {
      root = "r";
      base = base_store;
      persons;
      agent_execution = agent_exec;
      confirm = (fun _ -> person_confirmed);
    }
  in
  Df_fake_fs.reset fake_entries;
  let parsed_ems =
    List.fold_left
      (fun acc em ->
        match (acc, em) with
        | Ok lst, `Assoc [ ("intent", iy); ("producer", `String p) ] -> (
            match
              ( Sinter_dataflow.Node_name.of_string p,
                Sinter_dataflow.Store_write_intent.of_json
                  (df_sinter_json_of_yojson iy) )
            with
            | Some pn, Some intent -> Ok ((pn, intent) :: lst)
            | _ -> Error ())
        | _ -> Error ())
      (Ok []) emissions_y
  in
  let result, values =
    match parsed_ems with
    | Ok rev_ems when prior_read_err ->
        df_run_after_read_error target (List.rev rev_ems)
    | _ -> (
        match parsed_ems with
        | Error () -> ("failed", `Assoc [])
        | Ok rev_ems -> (
            match Df_sink.evaluate target (List.rev rev_ems) with
            | Error _ -> ("failed", `Assoc [])
            | Ok outcome ->
                let ws = ref [] in
                let ds = ref [] in
                let wl = ref [] in
                let dl = ref [] in
                List.iter
                  (fun (p, st) ->
                    let ps = Text.encode (Path.to_text p) in
                    match (Sinter_object_store.Store_layout.area p, st) with
                    | ( Sinter_object_store.Store_layout.Store,
                        Sinter_object_store.Store_write.Create ) ->
                        ws :=
                          ( ps,
                            df_hex_payload
                              (Hashtbl.find Df_fake_fs.written_store ps) )
                          :: !ws
                    | ( Sinter_object_store.Store_layout.Store,
                        Sinter_object_store.Store_write.Delete ) ->
                        ds := `String ps :: !ds
                    | ( Sinter_object_store.Store_layout.Local,
                        ( Sinter_object_store.Store_write.Create
                        | Sinter_object_store.Store_write.Replace ) ) ->
                        wl :=
                          ( ps,
                            df_hex_payload
                              (Hashtbl.find Df_fake_fs.written_local ps) )
                          :: !wl
                    | ( Sinter_object_store.Store_layout.Local,
                        Sinter_object_store.Store_write.Delete ) ->
                        dl := `String ps :: !dl
                    | _ -> ())
                  outcome.steps;
                let conf =
                  List.map
                    (fun m ->
                      `String (Text.encode (Sinter_findings.Message.to_text m)))
                    outcome.confirm_items
                in
                ( "ok",
                  `Assoc
                    [
                      ("confirm", `List conf);
                      ("deleted-local-files", `List (List.rev !dl));
                      ("deleted-store-files", `List (List.rev !ds));
                      ("written-local-files", `Assoc !wl);
                      ("written-store-files", `Assoc !ws);
                    ] )))
  in
  let input_fields =
    [ ("emissions", `List emissions_y); ("files", files_y) ]
    @ (match base_y with Some b -> [ ("base", b) ] | None -> [])
    @ (match persons_y with Some p -> [ ("persons", p) ] | None -> [])
    @ (if agent_exec then [ ("agent-execution", `Bool true) ] else [])
    @ (if person_confirmed then [ ("person-confirmed", `Bool true) ] else [])
    @ if prior_read_err then [ ("read-error", `Bool true) ] else []
  in
  `Assoc
    [
      ("form", `String "#store-write-sink-vector@r1");
      ("group", `String "store-write-sink");
      ("input", `Assoc input_fields);
      ("result", `String result);
      ("values", values);
    ]

let generate_dataflow ~count state =
  List.init count (fun index ->
      match index mod 5 with
      | 0 -> df_record_vector state
      | 1 -> df_graph_vector state
      | 2 -> df_execution_vector state
      | 3 -> df_finding_sink_vector state
      | _ -> df_store_write_sink_vector state)

let ap_persons_pool =
  [|
    "Ada Lovelace <ada@example.com>";
    "Bo Chen <bo@example.com>";
    "Cy Park <cy@example.com>";
    "Dana Lee <dana@example.com>";
    "Zo\xC3\xAB";
  |]

let ap_reasons_pool =
  [|
    "needs a clearer bound";
    "missing security clause";
    "entered by mistake";
    "a\tb\x0Bc";
    "out of scope";
  |]

let ap_hashes_pool =
  [|
    "7692c3ad3540bb803c020b3aee66cd8887123234ea0c6e7143c0add73ff431ed";
    "3fc4ccfe745870e2c0d99f71f30ff0656c8dedd41cc1d7d3d376b0dbe685e2f3";
    "8b5b9db0c13db24256c829aa364aa90c6d2eba318b9232a4ab9313b954d3555f";
    "04efaf080f5a3e74e1c29d1ca6a48569382cbbcd324e8d59d2b83ef21c039f00";
    "1111111111111111111111111111111111111111111111111111111111111111";
    "2222222222222222222222222222222222222222222222222222222222222222";
  |]

let ap_absent_judgment_ids =
  [|
    "approval:00000000000000000000000000000000";
    "approval:11111111111111111111111111111111";
    "decline:ffffffffffffffffffffffffffffffff";
    "decline:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
  |]

let ap_ext_record_ids =
  [|
    "acme/review:22222222222222222222222222222222";
    "acme/audit:33333333333333333333333333333333";
  |]

let ap_sort_dedup_strings xs =
  let cmp a b = Text.compare (decode_valid_text a) (decode_valid_text b) in
  let rec dedup = function
    | [] -> []
    | [ x ] -> [ x ]
    | a :: (b :: _ as rest) ->
        if String.equal a b then dedup rest else a :: dedup rest
  in
  dedup (List.sort cmp xs)

let ap_cid s =
  match Sinter_ontology.Content_id.of_string s with
  | Some id -> id
  | None -> invalid_arg ("ap_cid: " ^ s)

let ap_hash state =
  if Random.State.int state 3 < 2 then pick state ap_hashes_pool
  else String.init 64 (fun _ -> hex_digits.[Random.State.int state 16])

let ap_cid_of_kind_hash kind hash_str =
  match Sinter_hashes.Hash.validate hash_str with
  | None -> invalid_arg "ap_cid_of_kind_hash"
  | Some h ->
      Sinter_ontology.Content_id.of_hash
        (Sinter_ontology.Object_kind.core
           (Sinter_ontology.Object_kind.of_kind_word kind))
        h

let ap_gen_persons state =
  match Random.State.int state 5 with
  | 0 | 1 -> None
  | 2 -> Some []
  | _ ->
      let count = 1 + Random.State.int state 3 in
      let picked = List.init count (fun _ -> pick state ap_persons_pool) in
      Some (ap_sort_dedup_strings picked)

let ap_persons_value = function
  | None -> Sinter_ontology.Persons.unbound
  | Some ps -> Sinter_ontology.Persons.listed (List.map decode_valid_text ps)

let ap_gen_binding state =
  let all_arr = Array.of_list Kind_word.all in
  let words =
    match Random.State.int state 6 with
    | 0 -> []
    | 1 -> Kind_word.all
    | _ ->
        let n = 1 + Random.State.int state 4 in
        List.init n (fun _ -> pick state all_arr)
  in
  Sinter_plugin_approval.Approval_kinds.of_kind_words words

let ap_with_unlisted_member state obj =
  if Random.State.int state 4 = 0 then
    match Sinter_ontology.Object.json obj with
    | Sinter_json.Object members -> (
        let extra =
          ( decode_valid_text "note",
            Sinter_json.string (decode_valid_text "an unlisted member") )
        in
        match Sinter_json.object_ (extra :: members) with
        | Some value -> (
            match Sinter_ontology.Object.of_json value with
            | Some extended -> extended
            | None -> invalid_arg "ap_with_unlisted_member: not an object")
        | None -> obj)
    | _ -> obj
  else obj

let ap_gen_judgments_and_voids state ~persons_opt ~targets =
  let targets_arr = Array.of_list targets in
  let seen = Hashtbl.create 16 in
  let judgments = ref [] in
  let polarity = Random.State.int state 4 in
  let pick_author () =
    match persons_opt with
    | Some (_ :: _ as ps) when Random.State.int state 3 < 2 ->
        let arr = Array.of_list ps in
        decode_valid_text (pick state arr)
    | _ -> decode_valid_text (pick state ap_persons_pool)
  in
  let j_count =
    if Random.State.int state 8 = 0 then 0 else 1 + Random.State.int state 5
  in
  for _ = 1 to j_count do
    let by = pick_author () in
    let judges =
      if Random.State.int state 3 < 2 then targets_arr.(0)
      else pick state targets_arr
    in
    let prev = List.rev !judgments in
    let same_target_prev =
      List.filter
        (fun o ->
          match Sinter_ontology.Object.view o with
          | Sinter_ontology.Object.Approval { judges = j; _ }
          | Sinter_ontology.Object.Decline { judges = j; _ } ->
              Sinter_ontology.Content_id.equal j judges
          | _ -> false)
        prev
    in
    let rev_count =
      if prev = [] then if Random.State.int state 5 = 0 then 1 else 0
      else
        match Random.State.int state 6 with
        | 0 | 1 | 2 -> 0
        | 3 | 4 -> 1
        | _ -> 2
    in
    let revises =
      List.init rev_count (fun _ ->
          if same_target_prev <> [] && Random.State.int state 4 < 3 then
            Sinter_ontology.Object.content_id
              (pick state (Array.of_list same_target_prev))
          else if prev <> [] && Random.State.bool state then
            Sinter_ontology.Object.content_id (pick state (Array.of_list prev))
          else ap_cid (pick state ap_absent_judgment_ids))
    in
    let subject =
      if Random.State.int state 4 = 0 then
        Some (decode_valid_text "billing#limit")
      else None
    in
    let ts =
      if Random.State.int state 4 = 0 then
        Some (decode_valid_text "2026-10-31T14:10:00Z")
      else None
    in
    let is_approval =
      match polarity with
      | 0 -> true
      | 1 -> false
      | _ -> Random.State.bool state
    in
    let obj_opt =
      if is_approval then
        Sinter_ontology.Object.approval ~by ~judges ~revises ?subject ?ts ()
      else
        let reason =
          if Random.State.bool state then
            Some (decode_valid_text (pick state ap_reasons_pool))
          else None
        in
        Sinter_ontology.Object.decline ~by ~judges ~revises ?reason ?subject ?ts
          ()
    in
    match Option.map (ap_with_unlisted_member state) obj_opt with
    | None -> ()
    | Some obj ->
        let key = Sinter_ontology.Object.bytes obj in
        if not (Hashtbl.mem seen key) then (
          Hashtbl.add seen key ();
          judgments := obj :: !judgments)
  done;
  let judgments_list = List.rev !judgments in
  let voids = ref [] in
  let v_count =
    if Random.State.int state 2 = 0 then 0 else 1 + Random.State.int state 2
  in
  for _ = 1 to v_count do
    let by = pick_author () in
    let reason = decode_valid_text (pick state ap_reasons_pool) in
    let withdraws, revises =
      match Random.State.int state 4 with
      | 0 when judgments_list <> [] ->
          let j = pick state (Array.of_list judgments_list) in
          let j_revs =
            match Sinter_ontology.Object.view j with
            | Sinter_ontology.Object.Approval { revises; _ }
            | Sinter_ontology.Object.Decline { revises; _ } ->
                revises
            | _ -> []
          in
          let chosen_revs =
            if Random.State.int state 3 < 2 then j_revs
            else if j_revs <> [] then []
            else [ ap_cid (pick state ap_absent_judgment_ids) ]
          in
          (Sinter_ontology.Object.content_id j, chosen_revs)
      | 1 ->
          let w = ap_cid (pick state ap_absent_judgment_ids) in
          let revs =
            if judgments_list <> [] && Random.State.bool state then
              [
                Sinter_ontology.Object.content_id
                  (pick state (Array.of_list judgments_list));
              ]
            else []
          in
          (w, revs)
      | 2 ->
          let w = ap_cid (pick state ap_ext_record_ids) in
          let revs =
            if judgments_list <> [] && Random.State.bool state then
              [
                Sinter_ontology.Object.content_id
                  (pick state (Array.of_list judgments_list));
              ]
            else []
          in
          (w, revs)
      | _ -> (ap_cid (pick state ap_absent_judgment_ids), [])
    in
    let ts =
      if Random.State.int state 3 = 0 then
        Some (decode_valid_text "2026-11-02T09:30:00Z")
      else None
    in
    match
      Option.map
        (ap_with_unlisted_member state)
        (Sinter_ontology.Object.void ~by ~reason ~withdraws ~revises ?ts ())
    with
    | None -> ()
    | Some v ->
        let key = Sinter_ontology.Object.bytes v in
        if not (Hashtbl.mem seen key) then (
          Hashtbl.add seen key ();
          voids := v :: !voids)
  done;
  (judgments_list, List.rev !voids)

let ap_head_slot =
  match Sinter_findings.Slot_name.of_text (decode_valid_text "head") with
  | Some s -> s
  | None -> invalid_arg "ap_head_slot"

let ap_acceptance_vector state =
  let kinds_arr = Array.of_list Kind_word.all in
  let target_count = 1 + Random.State.int state 2 in
  let targets =
    List.init target_count (fun _ ->
        ap_cid_of_kind_hash (pick state kinds_arr) (ap_hash state))
  in
  let persons_opt = ap_gen_persons state in
  let judgments, voids =
    ap_gen_judgments_and_voids state ~persons_opt ~targets
  in
  let persons = ap_persons_value persons_opt in
  let statements =
    Sinter_ontology.Statements.evaluate ~persons ~objects:(judgments @ voids)
      ~base:None
  in
  let accepted =
    List.map
      (fun j ->
        match Sinter_plugin_approval.Judgments.acceptance statements j with
        | Sinter_plugin_approval.Judgments.Accepted -> `Bool true
        | Sinter_plugin_approval.Judgments.Not_accepted -> `Bool false)
      judgments
  in
  let input_fields =
    [ ("judgments", `List (List.map df_obj_json judgments)) ]
    @ (match persons_opt with
      | None -> []
      | Some ps -> [ ("persons", `List (List.map (fun s -> `String s) ps)) ])
    @
    match voids with
    | [] -> []
    | vs -> [ ("voids", `List (List.map df_obj_json vs)) ]
  in
  `Assoc
    [
      ("form", `String "#acceptance-vector@r1");
      ("group", `String "acceptance");
      ("input", `Assoc input_fields);
      ("values", `Assoc [ ("accepted", `List accepted) ]);
    ]

let ap_checks_vector state =
  let kinds_arr = Array.of_list Kind_word.all in
  let target_count = 1 + Random.State.int state 2 in
  let targets =
    List.init target_count (fun _ ->
        ap_cid_of_kind_hash (pick state kinds_arr) (ap_hash state))
  in
  let persons_opt = ap_gen_persons state in
  let judgments, voids =
    ap_gen_judgments_and_voids state ~persons_opt ~targets
  in
  let persons = ap_persons_value persons_opt in
  let objects = judgments @ voids in
  let statements =
    Sinter_ontology.Statements.evaluate ~persons ~objects ~base:None
  in
  let findings =
    Sinter_plugin_approval.Judgments.check_findings ~tree:ap_head_slot
      statements ~objects
  in
  let conflicts = ref [] in
  let unaccepted = ref [] in
  List.iter
    (fun f ->
      let cls =
        Text.encode
          (Sinter_findings.Class_slug.to_text
             (Sinter_findings.Finding_parts.class_slug f))
      in
      let subj =
        Text.encode
          (Sinter_findings.Subject.to_text
             (Sinter_findings.Finding_parts.subject f))
      in
      match cls with
      | "statement-conflict" -> conflicts := `String subj :: !conflicts
      | "unaccepted-statement" -> unaccepted := `String subj :: !unaccepted
      | _ -> invalid_arg ("unexpected check finding class " ^ cls))
    findings;
  let input_fields =
    [ ("judgments", `List (List.map df_obj_json judgments)) ]
    @ (match persons_opt with
      | None -> []
      | Some ps -> [ ("persons", `List (List.map (fun s -> `String s) ps)) ])
    @
    match voids with
    | [] -> []
    | vs -> [ ("voids", `List (List.map df_obj_json vs)) ]
  in
  `Assoc
    [
      ("form", `String "#checks-vector@r1");
      ("group", `String "checks");
      ("input", `Assoc input_fields);
      ( "values",
        `Assoc
          [
            ("conflicts", `List (List.rev !conflicts));
            ("unaccepted", `List (List.rev !unaccepted));
          ] );
    ]

let ap_subject_name state kind =
  match kind with
  | Kind_word.Design -> pick state [| "billing"; "auth"; "ledger" |]
  | Kind_word.Decision -> pick state [| "store-ref"; "use-json"; "flat-keys" |]
  | Kind_word.Spec ->
      pick state [| "billing#auth"; "billing#fees"; "auth"; "core#io" |]
  | Kind_word.Req ->
      pick state [| "billing#limit"; "billing#fee"; "billing#cap"; "auth#tok" |]
  | Kind_word.Schema ->
      pick state [| "billing#record"; "billing#cap"; "core#msg" |]
  | Kind_word.Atom -> pick state [| "billing#valid"; "core#ok" |]
  | Kind_word.Term -> pick state [| "billing#rate"; "core#slot" |]

let ap_states_vector state =
  let persons_opt = ap_gen_persons state in
  let persons = ap_persons_value persons_opt in
  let root_kind =
    pick state
      [|
        Kind_word.Design;
        Kind_word.Spec;
        Kind_word.Spec;
        Kind_word.Req;
        Kind_word.Req;
        Kind_word.Schema;
        Kind_word.Atom;
        Kind_word.Term;
        Kind_word.Decision;
      |]
  in
  let kinds =
    let base = ap_gen_binding state in
    if Random.State.int state 3 < 2 then
      Sinter_plugin_approval.Approval_kinds.of_kind_words
        (root_kind :: Sinter_plugin_approval.Approval_kinds.to_kind_words base)
    else base
  in
  let root_name = ap_subject_name state root_kind in
  let root_subj = Kind_word.to_string root_kind ^ ":" ^ root_name in
  let root_hash = ap_hash state in
  let root_cid = ap_cid_of_kind_hash root_kind root_hash in
  let held_entries =
    match root_kind with
    | (Kind_word.Design | Kind_word.Spec) when Random.State.int state 3 < 2 ->
        let pool =
          match root_kind with
          | Kind_word.Design ->
              [|
                Kind_word.Spec;
                Kind_word.Req;
                Kind_word.Schema;
                Kind_word.Atom;
                Kind_word.Term;
              |]
          | _ ->
              [|
                Kind_word.Req; Kind_word.Schema; Kind_word.Atom; Kind_word.Term;
              |]
        in
        let seen_h = Hashtbl.create 8 in
        Hashtbl.add seen_h (root_subj, root_hash) ();
        let acc = ref [] in
        let n = 1 + Random.State.int state 3 in
        for _ = 1 to n do
          let hk = pick state pool in
          let hs = Kind_word.to_string hk ^ ":" ^ ap_subject_name state hk in
          let hh = ap_hash state in
          if not (Hashtbl.mem seen_h (hs, hh)) then (
            Hashtbl.add seen_h (hs, hh) ();
            acc := (hs, hh, ap_cid_of_kind_hash hk hh) :: !acc)
        done;
        List.rev !acc
    | _ -> []
  in
  let targets = root_cid :: List.map (fun (_, _, c) -> c) held_entries in
  let judgments, voids =
    ap_gen_judgments_and_voids state ~persons_opt ~targets
  in
  let statements =
    Sinter_ontology.Statements.evaluate ~persons ~objects:(judgments @ voids)
      ~base:None
  in
  let items =
    Array.of_list
      ({
         Sinter_plugin_approval.Subject_states.content_id = root_cid;
         design = None;
         specification = None;
       }
      :: List.map
           (fun (_, _, c) ->
             match root_kind with
             | Kind_word.Design ->
                 {
                   Sinter_plugin_approval.Subject_states.content_id = c;
                   design = Some 0;
                   specification = None;
                 }
             | _ ->
                 {
                   Sinter_plugin_approval.Subject_states.content_id = c;
                   design = None;
                   specification = Some 0;
                 })
           held_entries)
  in
  let computed =
    Sinter_plugin_approval.Subject_states.compute kinds statements items
  in
  let binding_json =
    List.map
      (fun k -> `String (Kind_word.to_string k))
      (Sinter_plugin_approval.Approval_kinds.to_kind_words kinds)
  in
  let input_fields =
    [
      ("binding", `List binding_json);
      ("hash", `String root_hash);
      ("judgments", `List (List.map df_obj_json judgments));
      ("subject", `String root_subj);
    ]
    @ (match held_entries with
      | [] -> []
      | hs ->
          [
            ( "held",
              `List
                (List.map
                   (fun (s, h, _) ->
                     `Assoc [ ("hash", `String h); ("subject", `String s) ])
                   hs) );
          ])
    @ (match persons_opt with
      | None -> []
      | Some ps -> [ ("persons", `List (List.map (fun s -> `String s) ps)) ])
    @
    match voids with
    | [] -> []
    | vs -> [ ("voids", `List (List.map df_obj_json vs)) ]
  in
  `Assoc
    [
      ("form", `String "#states-vector@r1");
      ("group", `String "states");
      ("input", `Assoc input_fields);
      ( "result",
        `String (Sinter_ontology.Approval_state.to_string computed.(0).state) );
    ]

let ap_findings_vector state =
  let kinds =
    let base = ap_gen_binding state in
    if Random.State.bool state then
      Sinter_plugin_approval.Approval_kinds.of_kind_words
        (Kind_word.Req
        :: Sinter_plugin_approval.Approval_kinds.to_kind_words base)
    else base
  in
  let pick_state kind =
    if not (Sinter_plugin_approval.Approval_kinds.needs_approval kinds kind)
    then Sinter_ontology.Approval_state.Approved
    else
      pick state
        [|
          Sinter_ontology.Approval_state.Approved;
          Sinter_ontology.Approval_state.Declined;
          Sinter_ontology.Approval_state.Neither;
        |]
  in
  let subjects_rev = ref [] in
  let add_subj kind name own_state in_force specification design =
    let idx = List.length !subjects_rev in
    subjects_rev :=
      {
        Sinter_plugin_approval.Approval_findings.kind;
        name = decode_valid_text name;
        own_state;
        in_force;
        specification;
        design;
        location = None;
      }
      :: !subjects_rev;
    idx
  in
  let design_idx =
    if Random.State.bool state then
      Some
        (add_subj Kind_word.Design
           (ap_subject_name state Kind_word.Design)
           (pick_state Kind_word.Design)
           (Random.State.int state 4 < 3)
           None None)
    else None
  in
  let design_in_force () =
    match design_idx with
    | None -> true
    | Some i ->
        let arr = Array.of_list (List.rev !subjects_rev) in
        arr.(i).in_force
  in
  let spec_indices = ref [] in
  let spec_count = Random.State.int state 3 in
  for _ = 1 to spec_count do
    let d_opt =
      match design_idx with
      | Some d when Random.State.bool state -> Some d
      | _ -> None
    in
    let parent_ok =
      match d_opt with Some _ -> design_in_force () | None -> true
    in
    let in_force = parent_ok && Random.State.int state 4 < 3 in
    let idx =
      add_subj Kind_word.Spec
        (ap_subject_name state Kind_word.Spec)
        (pick_state Kind_word.Spec)
        in_force None d_opt
    in
    spec_indices := (idx, in_force, d_opt) :: !spec_indices
  done;
  let specs_arr = Array.of_list (List.rev !spec_indices) in
  let leaf_count = 1 + Random.State.int state 4 in
  for _ = 1 to leaf_count do
    let lk =
      pick state
        [|
          Kind_word.Req;
          Kind_word.Req;
          Kind_word.Schema;
          Kind_word.Atom;
          Kind_word.Term;
          Kind_word.Decision;
        |]
    in
    let spec_opt, d_opt, parent_ok =
      match lk with
      | Kind_word.Decision -> (None, None, true)
      | _ -> (
          if Array.length specs_arr > 0 && Random.State.int state 3 < 2 then
            let s_idx, s_if, s_d = pick state specs_arr in
            (Some s_idx, s_d, s_if)
          else
            match design_idx with
            | Some d when Random.State.bool state ->
                (None, Some d, design_in_force ())
            | _ -> (None, None, true))
    in
    let in_force = parent_ok && Random.State.int state 4 < 3 in
    ignore
      (add_subj lk (ap_subject_name state lk) (pick_state lk) in_force spec_opt
         d_opt)
  done;
  let subjects_arr = Array.of_list (List.rev !subjects_rev) in
  let req_schema_indices =
    let acc = ref [] in
    Array.iteri
      (fun i (s : Sinter_plugin_approval.Approval_findings.subject) ->
        match s.kind with
        | Kind_word.Req | Kind_word.Schema -> acc := i :: !acc
        | _ -> ())
      subjects_arr;
    Array.of_list (List.rev !acc)
  in
  let edge_at_pool =
    [|
      "src/limit.ml@L3C4";
      "src/fee.ml@L5C4";
      "test/limit.ml@L8C4";
      "test/record.ml@L9C4";
      "docs/notes.md@L5C9";
    |]
  in
  let edge_word = function
    | Sinter_ontology.Citation.Cites -> "cites"
    | Sinter_ontology.Citation.Satisfies -> "satisfies"
    | Sinter_ontology.Citation.Verifies -> "verifies"
    | Sinter_ontology.Citation.Refines -> "refines"
    | Sinter_ontology.Citation.Supersedes -> "supersedes"
  in
  let edge_count = Random.State.int state 6 in
  let edges =
    List.init edge_count (fun i ->
        let kind =
          pick state
            [|
              Sinter_ontology.Citation.Satisfies;
              Sinter_ontology.Citation.Satisfies;
              Sinter_ontology.Citation.Verifies;
              Sinter_ontology.Citation.Verifies;
              Sinter_ontology.Citation.Cites;
              Sinter_ontology.Citation.Refines;
              Sinter_ontology.Citation.Supersedes;
            |]
        in
        let fits = Random.State.int state 4 < 3 in
        let cited =
          if Array.length req_schema_indices > 0 && Random.State.int state 5 < 4
          then Some (pick state req_schema_indices)
          else None
        in
        let at_str =
          match Random.State.int state 6 with
          | 0 | 1 -> pick state edge_at_pool
          | 2 ->
              Printf.sprintf
                "req:0dc878fd2dc3c179e4b8fa1829666011 %s \
                 pin:7692c3ad3540bb803c020b3aee66cd88"
                (edge_word kind)
          | _ -> Printf.sprintf "src/f%d.ml@L%dC4" (1 + (i mod 3)) (2 + i)
        in
        let subject =
          match Sinter_findings.Subject.of_text (decode_valid_text at_str) with
          | Ok s -> s
          | Error _ -> invalid_arg ("bad subject " ^ at_str)
        in
        {
          Sinter_plugin_approval.Approval_findings.kind;
          fits;
          subject;
          cited;
          location = None;
        })
  in
  let computed =
    Sinter_plugin_approval.Approval_findings.compute ~tree:ap_head_slot kinds
      subjects_arr edges
  in
  let awaiting = ref [] in
  let declined = ref [] in
  let unapproved = ref [] in
  List.iter
    (fun f ->
      let cls =
        Text.encode
          (Sinter_findings.Class_slug.to_text
             (Sinter_findings.Finding_parts.class_slug f))
      in
      let subj =
        Text.encode
          (Sinter_findings.Subject.to_text
             (Sinter_findings.Finding_parts.subject f))
      in
      match cls with
      | "awaiting-approval" -> awaiting := `String subj :: !awaiting
      | "declined" -> declined := `String subj :: !declined
      | "unapproved-req" -> unapproved := `String subj :: !unapproved
      | _ -> invalid_arg ("unexpected approval finding class " ^ cls))
    computed;
  let subject_to_json (s : Sinter_plugin_approval.Approval_findings.subject) =
    let fields =
      [
        ("in-force", `Bool s.in_force);
        ("state", `String (Sinter_ontology.Approval_state.to_string s.own_state));
        ( "subject",
          `String (Kind_word.to_string s.kind ^ ":" ^ Text.encode s.name) );
      ]
      @ (match s.specification with
        | Some i -> [ ("spec", `Int (i + 1)) ]
        | None -> [])
      @
      match s.design with
      | Some i -> [ ("design", `Int (i + 1)) ]
      | None -> []
    in
    `Assoc fields
  in
  let edge_to_json (e : Sinter_plugin_approval.Approval_findings.edge) =
    let k =
      match e.kind with
      | Sinter_ontology.Citation.Cites -> "cites"
      | Sinter_ontology.Citation.Satisfies -> "satisfies"
      | Sinter_ontology.Citation.Verifies -> "verifies"
      | Sinter_ontology.Citation.Refines -> "refines"
      | Sinter_ontology.Citation.Supersedes -> "supersedes"
    in
    let fields =
      [
        ("at", `String (Text.encode (Sinter_findings.Subject.to_text e.subject)));
        ("fits", `Bool e.fits);
        ("kind", `String k);
      ]
      @ match e.cited with Some i -> [ ("cited", `Int (i + 1)) ] | None -> []
    in
    `Assoc fields
  in
  let binding_json =
    List.map
      (fun k -> `String (Kind_word.to_string k))
      (Sinter_plugin_approval.Approval_kinds.to_kind_words kinds)
  in
  `Assoc
    [
      ("form", `String "#findings-vector@r1");
      ("group", `String "findings");
      ( "input",
        `Assoc
          [
            ("binding", `List binding_json);
            ("edges", `List (List.map edge_to_json edges));
            ( "subjects",
              `List (Array.to_list (Array.map subject_to_json subjects_arr)) );
          ] );
      ( "values",
        `Assoc
          [
            ( "findings",
              `Assoc
                [
                  ("awaiting-approval", `List (List.rev !awaiting));
                  ("declined", `List (List.rev !declined));
                  ("unapproved-req", `List (List.rev !unapproved));
                ] );
          ] );
    ]

let generate_approval ~count state =
  List.init count (fun index ->
      match index mod 4 with
      | 0 -> ap_acceptance_vector state
      | 1 -> ap_checks_vector state
      | 2 -> ap_states_vector state
      | _ -> ap_findings_vector state)

let documents_chance state n = Random.State.int state n = 0
let documents_slugs = [| "d"; "e"; "s"; "top"; "D"; "dec" |]
let documents_parts = [| "r"; "a"; "t"; "R"; "x" |]
let documents_labels = [| "v1"; "v2"; "r1" |]

let documents_name state =
  match Random.State.int state 4 with
  | 0 -> pick state documents_slugs
  | 1 -> pick state documents_slugs ^ "#" ^ pick state documents_parts
  | _ -> pick state documents_parts

let documents_target state =
  let label = pick state documents_labels in
  match Random.State.int state 11 with
  | 0 -> pick state documents_slugs ^ "@" ^ label
  | 1 ->
      pick state documents_slugs ^ "#" ^ pick state documents_parts ^ "@"
      ^ label
  | 2 -> "#" ^ pick state documents_parts ^ "@" ^ label
  | 3 -> pick state documents_slugs ^ "@*"
  | 4 -> "gh/" ^ string_of_int (Random.State.int state 50)
  | 5 -> pick state [| "term:"; "spec:"; "schema:"; "req:" |] ^ "gh/7"
  | 6 ->
      pick state [| "req:"; "design:"; "spec:"; "term:"; "atom:"; "schema:" |]
      ^ pick state documents_slugs ^ "#" ^ pick state documents_parts ^ "@"
      ^ label
  | 7 -> "{" ^ pick state documents_slugs ^ "@" ^ label ^ ", gh/1}"
  | 8 ->
      pick state documents_slugs ^ "#{" ^ pick state documents_parts ^ "@"
      ^ label ^ ", " ^ pick state documents_parts ^ "@" ^ label ^ "}"
  | 9 -> pick state [| "!!"; "jira/1"; "a b"; "#@v1" |]
  | _ -> pick state documents_parts ^ "@" ^ label

let documents_kind state =
  pick state
    [|
      "design";
      "spec";
      "req";
      "req";
      "req";
      "term";
      "schema";
      "atom";
      "decision";
    |]

let documents_tag_line state =
  match Random.State.int state 16 with
  | 0 | 1 | 2 ->
      "@" ^ documents_kind state ^ " " ^ documents_name state ^ "@"
      ^ pick state documents_labels
      ^ if documents_chance state 4 then " An inline description." else ""
  | 3 -> "@term " ^ pick state documents_parts
  | 4 | 5 ->
      "@"
      ^ pick state
          [|
            "cites"; "cites"; "satisfies"; "verifies"; "refines"; "supersedes";
          |]
      ^ " " ^ documents_target state
  | 6 -> "@deprecated"
  | 7 ->
      "@extern "
      ^ pick state [| "req"; "spec"; "term"; "schema"; "atom" |]
      ^ ":" ^ pick state documents_parts
  | 8 ->
      "@ack "
      ^ pick state [| "dangling"; "duplicate"; "retired" |]
      ^ " README.md@L1C1 3f2a9c1d"
  | 9 ->
      pick state
        [|
          "@reqq x@v1";
          "@citse d@v1";
          "@deprecatd";
          "@exmaple";
          "@rq a@v1";
          "@frob";
        |]
  | 10 ->
      "@example"
      ^
      if documents_chance state 2 then " An example [r](sinter:#r@v1)." else ""
  | 11 -> "See [the rule](sinter:" ^ documents_target state ^ ")."
  | 12 -> "See <sinter:" ^ documents_target state ^ "> too."
  | 13 ->
      "Text with *emphasis*, `code`, and a [link](https://example.com \"t\")."
  | 14 ->
      "@req " ^ documents_name state ^ "@v1 A description @cites d@v1 inside."
  | _ -> "Plain prose."

let documents_paragraph state =
  String.concat ""
    (List.init
       (1 + Random.State.int state 4)
       (fun _ -> documents_tag_line state ^ "\n"))

let documents_heading state level =
  String.make level '#' ^ " "
  ^ (if documents_chance state 4 then "1.2 " else "")
  ^ pick state [| "Title"; "Rules"; "Notes"; "Limits" |]
  ^ "\n"

let documents_block state =
  match Random.State.int state 13 with
  | 0 | 1 | 2 | 3 ->
      documents_heading state (1 + Random.State.int state 3)
      ^ documents_paragraph state
  | 4 -> documents_paragraph state
  | 5 ->
      "- "
      ^ (if documents_chance state 3 then
           pick state [| "[x] "; "[ ] "; "[X] " |]
         else "")
      ^ documents_tag_line state ^ "\n  Item text.\n"
      ^
      if documents_chance state 2 then "  - " ^ documents_tag_line state ^ "\n"
      else ""
  | 6 -> "> " ^ documents_tag_line state ^ "\n"
  | 7 -> "```\n" ^ documents_tag_line state ^ "\n```\n"
  | 8 ->
      pick state [| "Setext"; "@req st@v1" |]
      ^ "\n"
      ^ pick state [| "==="; "---" |]
      ^ "\n" ^ documents_paragraph state
  | 9 -> "Prose first.\n\n" ^ documents_paragraph state
  | 10 -> "    @req indented@v1\n"
  | 11 ->
      "# "
      ^ pick state [| "D"; "S" |]
      ^ "\n@"
      ^ pick state [| "design"; "spec" |]
      ^ " " ^ pick state documents_slugs ^ "@v1\n@extern "
      ^ pick state [| "req"; "spec"; "term"; "schema"; "atom" |]
      ^ ":" ^ pick state documents_parts ^ "\n"
  | _ ->
      documents_heading state 2 ^ documents_paragraph state ^ "\n" ^ "@example "
      ^ documents_tag_line state ^ "\n"

let documents_markdown_file state =
  let body =
    String.concat "\n"
      (List.init
         (1 + Random.State.int state 5)
         (fun _ -> documents_block state))
  in
  let body =
    match Random.State.int state 12 with
    | 0 -> "---\ntitle: x\n---\n" ^ body
    | 1 -> "+++\n" ^ body
    | 2 -> "\xef\xbb\xbf" ^ body
    | _ -> body
  in
  let join_mixed_endings text =
    let parts = String.split_on_char '\n' text in
    let rec go buf = function
      | [] -> Buffer.contents buf
      | [ last ] ->
          Buffer.add_string buf last;
          Buffer.contents buf
      | line :: rest ->
          Buffer.add_string buf line;
          let ending =
            match Random.State.int state 3 with
            | 0 -> "\n"
            | 1 -> "\r\n"
            | _ -> "\r"
          in
          Buffer.add_string buf ending;
          go buf rest
    in
    go (Buffer.create (String.length text + 16)) parts
  in
  match Random.State.int state 14 with
  | 0 -> String.concat "\r\n" (String.split_on_char '\n' body)
  | 1 -> String.concat "\r" (String.split_on_char '\n' body)
  | 2 -> body ^ "\xff"
  | 3 | 4 -> join_mixed_endings body
  | _ -> body

let documents_content_json bytes =
  if String.is_valid_utf_8 bytes then `String bytes
  else `Assoc [ ("hex", `String (hex_of_bytes bytes)) ]

let documents_files state paths make =
  let chosen =
    List.sort_uniq String.compare
      (List.init
         (1 + Random.State.int state (Array.length paths))
         (fun _ -> pick state paths))
  in
  List.map (fun p -> (p, make state p)) chosen

let documents_vector_of ~group ~form ~input =
  let line = canonical_json_line input in
  match Sinter_json.read line with
  | None -> None
  | Some json -> (
      match Documents_vectors.run group json with
      | Error _ -> None
      | Ok values ->
          Some
            (`Assoc
               [
                 ("form", `String form);
                 ( "group",
                   `String
                     (match group with
                     | Documents_vectors.Markdown -> "markdown"
                     | Code -> "code") );
                 ("input", input);
                 ( "values",
                   Yojson.Basic.from_string
                     (Sinter_json.canonical_byte_sequence values) );
               ]))

let documents_namespaces state =
  `List
    (List.map
       (fun s -> `String s)
       (if documents_chance state 3 then [ "gh"; "jira" ] else [ "gh" ]))

let documents_markdown_paths =
  [|
    "README.md";
    "docs/d.md";
    "docs/old/o.md";
    "docs/s.md";
    "top.md";
    ".sinter/x.md";
    ".sinter";
    "notes/n.md";
  |]

let documents_markdown_sets =
  [|
    [ "**" ];
    [ "docs/"; "!docs/old/" ];
    [ "*.md" ];
    [ "docs/**/*.md" ];
    [ "README.md" ];
    [ "**/*.md" ];
  |]

let rec documents_markdown_vector state =
  let files =
    documents_files state documents_markdown_paths (fun s _ ->
        documents_markdown_file s)
  in
  let pairs =
    List.init
      (1 + Random.State.int state 3)
      (fun _ ->
        `List
          (List.map (fun s -> `String s) (pick state documents_markdown_sets)))
  in
  let input =
    `Assoc
      [
        ("external-namespaces", documents_namespaces state);
        ("file-readers", `List pairs);
        ( "files",
          `Assoc (List.map (fun (p, c) -> (p, documents_content_json c)) files)
        );
      ]
  in
  match
    documents_vector_of ~group:Documents_vectors.Markdown
      ~form:"#markdown-vector@r1" ~input
  with
  | Some line -> line
  | None -> documents_markdown_vector state

type documents_node = {
  doc_from : int;
  mutable doc_to : int;
  doc_members : (string * Yojson.Basic.t) list;
}

let documents_name_json path =
  `List
    (List.map
       (fun own ->
         `List
           (List.map
              (function
                | `T t -> `Assoc [ ("text", `String t) ]
                | `P p -> `Assoc [ ("placeholder", `String p) ])
              own))
       path)

let documents_code_file state =
  let buffer = Buffer.create 256 and nodes = ref [] in
  let add node = nodes := node :: !nodes in
  let line indent text =
    Buffer.add_string buffer (String.make indent ' ');
    let from = Buffer.length buffer in
    Buffer.add_string buffer text;
    let to_ = Buffer.length buffer in
    Buffer.add_char buffer '\n';
    (from, to_)
  in
  let rec units depth suites count =
    for _ = 1 to count do
      unit depth suites
    done
  and unit depth suites =
    let indent = 2 * depth in
    match Random.State.int state 12 with
    | 0 | 1 | 2 | 3 ->
        for _ = 1 to 1 + Random.State.int state 3 do
          let tagged = not (documents_chance state 6) in
          let from, to_ = line indent ("// " ^ documents_tag_line state) in
          add
            {
              doc_from = from;
              doc_to = to_;
              doc_members =
                [
                  ("comment", `String (if tagged then "tagged" else "untagged"));
                ];
            }
        done
    | 4 ->
        let from, _ = line indent ("/* " ^ documents_tag_line state) in
        ignore (line indent (" * " ^ documents_tag_line state));
        let _, to_ = line indent " */" in
        add
          {
            doc_from = from;
            doc_to = to_;
            doc_members = [ ("comment", `String "tagged") ];
          }
    | 5 -> Buffer.add_char buffer '\n'
    | 6 ->
        let from, to_ = line indent "#[test]" in
        add
          {
            doc_from = from;
            doc_to = to_;
            doc_members = [ ("decoration", `Bool true) ];
          }
    | 7 ->
        let from, to_ =
          line indent ("fn " ^ pick state documents_parts ^ "() {}")
        in
        add
          {
            doc_from = from;
            doc_to = to_;
            doc_members = [ ("definition", `Bool true) ];
          }
    | 8 | 9 ->
        let own, text =
          if documents_chance state 3 then
            ([ `T "adds "; `P "${n}" ], "it(`adds ${n}`) {}")
          else
            let n = pick state documents_parts in
            ([ `T n ], "it(\"" ^ n ^ "\") {}")
        in
        let from, to_ = line indent text in
        let members =
          [ ("test", documents_name_json (List.rev (own :: suites))) ]
        in
        let members =
          if documents_chance state 3 then ("definition", `Bool true) :: members
          else members
        in
        add { doc_from = from; doc_to = to_; doc_members = members }
    | _ when depth < 2 ->
        let n = pick state [| "math"; "suite"; "s" |] in
        let from, _ = line indent ("describe(\"" ^ n ^ "\") {") in
        let own = [ `T n ] in
        let node =
          {
            doc_from = from;
            doc_to = from;
            doc_members =
              [
                ("test", documents_name_json (List.rev (own :: suites)));
                ("test-kind", `String "test suite");
              ];
          }
        in
        add node;
        units (depth + 1) (own :: suites) (1 + Random.State.int state 4);
        let _, to_ = line indent "}" in
        node.doc_to <- to_
    | _ -> ignore (line indent "let x = 1;")
  in
  units 0 [] (1 + Random.State.int state 6);
  let parse =
    match Random.State.int state 14 with
    | 0 -> `Assoc [ ("result", `String "no grammar") ]
    | 1 -> `Assoc [ ("result", `String "parse failure") ]
    | _ ->
        `Assoc
          [
            ("result", `String "parsed");
            ( "nodes",
              `List
                (List.rev_map
                   (fun n ->
                     `Assoc
                       (( "slice",
                          `Assoc
                            [ ("from", `Int n.doc_from); ("to", `Int n.doc_to) ]
                        )
                       :: n.doc_members))
                   !nodes) );
          ]
  in
  let content = Buffer.contents buffer in
  if documents_chance state 15 then (content ^ "\xff", parse)
  else (content, parse)

let documents_code_paths =
  [| "src/a.rs"; "src/b.rs"; "tests/t.rs"; ".sinter/c.rs" |]

let rec documents_code_vector state =
  let md_files =
    documents_files state [| "docs/d.md"; "docs/s.md"; "README.md" |]
      (fun s _ -> documents_markdown_file s)
  in
  let code_files =
    documents_files state documents_code_paths (fun s _ ->
        documents_code_file s)
  in
  let foreign =
    if documents_chance state 3 then [ "@param"; "@example" ] else []
  in
  let parses =
    List.filter_map
      (fun (p, (content, parse)) ->
        if
          String.is_valid_utf_8 content
          && not (String.starts_with ~prefix:".sinter/" p)
        then Some (p, parse)
        else None)
      code_files
  in
  let pack =
    `Assoc
      [
        ("line", `List [ `String "//" ]);
        ("block", `List [ `List [ `String "/*"; `String "*/" ] ]);
        ("inner", `List [ `String "*" ]);
        ("foreign-tags", `List (List.map (fun s -> `String s) foreign));
        ("parses", `Assoc parses);
      ]
  in
  let pairs =
    [
      `Assoc
        [ ("paths", `List [ `String "docs/" ]); ("reader", `String "markdown") ];
      `Assoc
        [
          ( "paths",
            `List [ `String "src/"; `String "tests/"; `String ".sinter/" ] );
          ("reader", pack);
        ];
    ]
    @
    if documents_chance state 2 then
      [
        `Assoc
          [ ("paths", `List [ `String "**" ]); ("reader", `String "markdown") ];
      ]
    else []
  in
  let files =
    List.map (fun (p, c) -> (p, documents_content_json c)) md_files
    @ List.map (fun (p, (c, _)) -> (p, documents_content_json c)) code_files
  in
  let input =
    `Assoc
      [
        ("external-namespaces", documents_namespaces state);
        ("file-readers", `List pairs);
        ("files", `Assoc files);
      ]
  in
  match
    documents_vector_of ~group:Documents_vectors.Code ~form:"#code-vector@r1"
      ~input
  with
  | Some line -> line
  | None -> documents_code_vector state

let generate_documents ~count state =
  List.init count (fun index ->
      if index mod 2 = 0 then documents_markdown_vector state
      else documents_code_vector state)

let revisions_finding_json (f : Sinter_revisions.Revision_findings.t) :
    Yojson.Basic.t =
  let cls =
    Text.encode
      (Sinter_findings.Class_slug.to_text
         (Sinter_revisions.Revision_findings.class_slug f.class_))
  in
  let subj = Text.encode (Sinter_findings.Subject.to_text f.subject) in
  let loc =
    match f.location with
    | None -> []
    | Some { path; span; _ } ->
        [
          ( "location",
            `Assoc
              [
                ("path", `String (Text.encode (Sinter_paths.Path.to_text path)));
                ( "span",
                  `Assoc [ ("from", `Int span.from); ("to", `Int span.to_) ] );
              ] );
        ]
  in
  `Assoc (("class", `String cls) :: ("subject", `String subj) :: loc)

let revisions_analyze_tree ~binding ~readers files =
  let module Fe = Sinter_documents_extract.File_extraction in
  let module Tree = Sinter_documents.Tree in
  let rec extract acc = function
    | [] -> Ok (List.rev acc)
    | (path_str, bytes) :: rest -> (
        match Text.decode path_str with
        | Error _ -> Error ()
        | Ok path_text -> (
            match Sinter_paths.Path.of_text path_text with
            | Error _ -> Error ()
            | Ok path -> (
                match
                  Fe.extract
                    ~limits:Sinter_markdown_limits.Markdown_limits.default
                    ~binding ~readers ~path ~bytes
                with
                | Error _ -> Error ()
                | Ok None -> extract acc rest
                | Ok (Some ext) -> extract (ext :: acc) rest)))
  in
  match extract [] files with
  | Error () -> None
  | Ok extractions -> (
      match Tree.analyze extractions with
      | Ok tree -> Some tree
      | Error _ -> None)

let revisions_vector_of ~namespaces ~reader_sets ~base_files ~tree_files =
  let module Fr = Sinter_documents_extract.File_readers in
  let binding =
    match Binding.make namespaces with Ok b -> Some b | Error _ -> None
  in
  let readers =
    let pairs =
      List.filter_map
        (fun pats ->
          let decoded =
            List.filter_map
              (fun p ->
                match Text.decode p with Ok t -> Some t | Error _ -> None)
              pats
          in
          if List.length decoded = List.length pats then
            Some (Fr.Markdown, decoded)
          else None)
        reader_sets
    in
    if List.length pairs <> List.length reader_sets then None
    else match Fr.make pairs with Ok r -> Some r | Error _ -> None
  in
  match (binding, readers) with
  | Some binding, Some readers -> (
      match
        ( revisions_analyze_tree ~binding ~readers base_files,
          revisions_analyze_tree ~binding ~readers tree_files )
      with
      | Some base_tree, Some target_tree ->
          let findings =
            Sinter_revisions.Revision_findings.of_trees ~tree:target_tree
              ~base:(Some base_tree)
          in
          let input =
            `Assoc
              [
                ( "base",
                  `Assoc
                    (List.map
                       (fun (p, c) -> (p, documents_content_json c))
                       base_files) );
                ( "external-namespaces",
                  `List (List.map (fun s -> `String s) namespaces) );
                ( "file-readers",
                  `List
                    (List.map
                       (fun pats -> `List (List.map (fun s -> `String s) pats))
                       reader_sets) );
                ( "tree",
                  `Assoc
                    (List.map
                       (fun (p, c) -> (p, documents_content_json c))
                       tree_files) );
              ]
          in
          let values =
            `Assoc
              [ ("findings", `List (List.map revisions_finding_json findings)) ]
          in
          Some
            (`Assoc
               [
                 ("form", `String "#trees-vector@r1");
                 ("group", `String "trees");
                 ("input", input);
                 ("values", values);
               ])
      | _ -> None)
  | _ -> None

let revisions_bump_label = function
  | "v1" -> "v2"
  | "v2" -> "v3"
  | "v3" -> "v1"
  | _ -> "v2"

let revisions_structured_pair state =
  let owner_slug = pick state [| "billing"; "auth"; "core" |] in
  let owner_kind_base = pick state [| "design"; "design"; "spec" |] in
  let owner_kind_tree =
    if documents_chance state 6 then
      match owner_kind_base with
      | "design" -> pick state [| "spec"; "decision" |]
      | _ -> "design"
    else owner_kind_base
  in
  let owner_label_base = pick state [| "v1"; "v2" |] in
  let owner_label_tree =
    if documents_chance state 5 then revisions_bump_label owner_label_base
    else owner_label_base
  in
  let owner_body_base = "Owner rules." in
  let owner_body_tree =
    match Random.State.int state 5 with
    | 0 -> "Updated owner rules."
    | 1 -> "Owner\nrules."
    | _ -> owner_body_base
  in
  let has_nested_spec =
    String.equal owner_kind_base "design"
    && String.equal owner_kind_tree "design"
    && documents_chance state 2
  in
  let spec_label_base = "v1" in
  let spec_label_tree = if documents_chance state 4 then "v2" else "v1" in
  let req_a_label_base = pick state [| "v1"; "v2" |] in
  let req_a_label_tree =
    if documents_chance state 2 then revisions_bump_label req_a_label_base
    else req_a_label_base
  in
  let req_a_body_base = "At most 100." in
  let req_a_body_tree =
    match Random.State.int state 4 with
    | 0 -> "At most 200."
    | 1 -> "At most\n100."
    | _ -> req_a_body_base
  in
  let req_a_dep_tree =
    if documents_chance state 5 then "@deprecated\n" else ""
  in
  let req_a_example_base =
    if documents_chance state 2 then "\n@example Old example text.\n" else ""
  in
  let req_a_example_tree =
    if String.length req_a_example_base > 0 then
      if documents_chance state 2 then "\n@example Updated example text.\n"
      else req_a_example_base
    else ""
  in
  let term_labelled_base = documents_chance state 3 in
  let term_labelled_tree = documents_chance state 3 in
  let term_kind_tree =
    if documents_chance state 5 && term_labelled_base && term_labelled_tree then
      "atom"
    else "term"
  in
  let term_body_base = "A sum." in
  let term_body_tree =
    if documents_chance state 2 then "A sum of money." else term_body_base
  in
  let cite_kind =
    pick state [| "cites"; "satisfies"; "verifies"; "refines"; "supersedes" |]
  in
  let cite_target_rev =
    match Random.State.int state 5 with
    | 0 -> "*"
    | 1 -> "v0"
    | 2 -> req_a_label_base
    | 3 -> req_a_label_tree
    | _ -> "v1"
  in
  let use_extra_inline =
    if documents_chance state 3 then
      Printf.sprintf "See [a](sinter:#a@%s).\n" cite_target_rev
    else ""
  in
  let use_example =
    match Random.State.int state 4 with
    | 0 -> Printf.sprintf "\n@example Uses [a](sinter:#a@%s).\n" cite_target_rev
    | 1 ->
        Printf.sprintf
          "\n@example Uses [a](sinter:#a@%s) and [a](sinter:#a@%s).\n"
          cite_target_rev cite_target_rev
    | 2 -> "\n@example Uses [t](sinter:#t@v1).\n"
    | _ -> ""
  in
  let cite_line_base =
    if documents_chance state 4 then
      Printf.sprintf "@%s {gh/12, #a@%s, #ghost@v1}\n" cite_kind cite_target_rev
    else Printf.sprintf "@%s #a@%s\n" cite_kind cite_target_rev
  in
  let cite_line_tree =
    if documents_chance state 5 then
      Printf.sprintf "@%s #a@%s\n" cite_kind
        (revisions_bump_label cite_target_rev)
    else cite_line_base
  in
  let add_child_tree = documents_chance state 3 in
  let list_item_decl = documents_chance state 4 in
  let render_main ~is_tree =
    let okind = if is_tree then owner_kind_tree else owner_kind_base in
    let olabel = if is_tree then owner_label_tree else owner_label_base in
    let obody = if is_tree then owner_body_tree else owner_body_base in
    let slabel = if is_tree then spec_label_tree else spec_label_base in
    let alabel = if is_tree then req_a_label_tree else req_a_label_base in
    let abody = if is_tree then req_a_body_tree else req_a_body_base in
    let adep = if is_tree then req_a_dep_tree else "" in
    let aex = if is_tree then req_a_example_tree else req_a_example_base in
    let tkind = if is_tree then term_kind_tree else "term" in
    let tlabel =
      if if is_tree then term_labelled_tree else term_labelled_base then "@v1"
      else ""
    in
    let tbody = if is_tree then term_body_tree else term_body_base in
    let cline = if is_tree then cite_line_tree else cite_line_base in
    let buf = Buffer.create 512 in
    Buffer.add_string buf
      (Printf.sprintf "# Main\n@%s %s@%s\n%s\n\n" okind owner_slug olabel obody);
    if has_nested_spec then (
      Buffer.add_string buf
        (Printf.sprintf "## 1. Part\n@spec part@%s\n\n" slabel);
      if list_item_decl then
        Buffer.add_string buf
          (Printf.sprintf "- @req a@%s\n  %s%s\n" alabel adep abody)
      else
        Buffer.add_string buf
          (Printf.sprintf "### 1.1 A\n@req a@%s\n%s%s\n%s\n" alabel adep abody
             aex);
      if is_tree && add_child_tree then
        Buffer.add_string buf "### 1.2 Extra\n@req extra@v1\nAdded.\n\n")
    else (
      if list_item_decl then
        Buffer.add_string buf
          (Printf.sprintf "- @req a@%s\n  %s%s\n\n" alabel adep abody)
      else
        Buffer.add_string buf
          (Printf.sprintf "## A\n@req a@%s\n%s%s\n%s\n" alabel adep abody aex);
      if is_tree && add_child_tree && String.equal okind "spec" then
        Buffer.add_string buf "## Extra\n@req extra@v1\nAdded.\n\n");
    Buffer.add_string buf
      (Printf.sprintf "## T\n@%s t%s\n%s\n\n" tkind tlabel tbody);
    Buffer.add_string buf
      (Printf.sprintf "## U\n@req u@v1\n%s%sUse.\n%s" cline use_extra_inline
         use_example);
    let content = Buffer.contents buf in
    match Random.State.int state 10 with
    | 0 -> String.concat "\r\n" (String.split_on_char '\n' content)
    | 1 -> "\xef\xbb\xbf" ^ content
    | _ -> content
  in
  let main_path_base =
    if documents_chance state 2 then "docs/" ^ owner_slug ^ ".md"
    else owner_slug ^ ".md"
  in
  let main_path_tree =
    if documents_chance state 5 then owner_slug ^ ".md" else main_path_base
  in
  let base_files = ref [ (main_path_base, render_main ~is_tree:false) ] in
  let tree_files = ref [ (main_path_tree, render_main ~is_tree:true) ] in
  if documents_chance state 3 then (
    let site_content =
      Printf.sprintf "# Notes\n\n@cites %s#a@%s\n@satisfies %s#t@v1\n"
        owner_slug cite_target_rev owner_slug
    in
    base_files := ("notes.md", site_content) :: !base_files;
    tree_files := ("notes.md", site_content) :: !tree_files);
  if documents_chance state 3 then (
    let dec_base = "# Dec\n@decision d1@v1\nOld decision.\n" in
    let dec_tree =
      match Random.State.int state 3 with
      | 0 -> "# Dec\n@decision d1@v1\nNew decision.\n"
      | 1 -> "# Dec\n@decision d1@v2\nNew decision.\n"
      | _ -> dec_base
    in
    base_files := ("docs/dec.md", dec_base) :: !base_files;
    tree_files :=
      ((if documents_chance state 4 then "dec.md" else "docs/dec.md"), dec_tree)
      :: !tree_files);
  if documents_chance state 5 then (
    let dup_content =
      match Random.State.int state 3 with
      | 0 ->
          Printf.sprintf "# Dup\n@req %s#a@%s\nDup.\n" owner_slug
            req_a_label_tree
      | 1 ->
          Printf.sprintf "# DupOwner\n@%s %s@v1\nDup owner.\n"
            (pick state [| "design"; "spec" |])
            owner_slug
      | _ -> Printf.sprintf "# Full\n@schema %s#sc@v1\nSchema.\n" owner_slug
    in
    tree_files := ("extra.md", dup_content) :: !tree_files;
    if documents_chance state 2 then
      base_files := ("extra.md", dup_content) :: !base_files);
  if documents_chance state 4 then (
    let cyc_base =
      "# Cyc\n\
       @design cyc@v1\n\n\
       ## X\n\
       @req x@v1\n\
       @cites #y@v1\n\n\
       ## Y\n\
       @req y@v1\n\
       @cites #x@v1\n"
    in
    let cyc_tree =
      if documents_chance state 2 then
        "# Cyc\n\
         @design cyc@v1\n\n\
         ## X\n\
         @req x@v2\n\
         @cites #y@v1\n\n\
         ## Y\n\
         @req y@v1\n\
         @cites #x@v1\n"
      else cyc_base
    in
    base_files := ("cyc.md", cyc_base) :: !base_files;
    tree_files := ("cyc.md", cyc_tree) :: !tree_files);
  (if documents_chance state 5 then
     let sinter_ignored =
       Printf.sprintf "# Ignored\n@design %s@v1\nIgnored.\n" owner_slug
     in
     tree_files := (".sinter/ignored.md", sinter_ignored) :: !tree_files);
  if documents_chance state 8 then
    tree_files := ("bad.md", "\xff\xfe") :: !tree_files;
  let dedup_files fs =
    let module Path_set = Set.Make (String) in
    List.rev
      (snd
         (List.fold_left
            (fun (seen, kept) ((p, _) as file) ->
              if Path_set.mem p seen then (seen, kept)
              else (Path_set.add p seen, file :: kept))
            (Path_set.empty, []) fs))
  in
  (dedup_files !base_files, dedup_files !tree_files)

let rec revisions_vector state =
  let namespaces =
    if documents_chance state 3 then [ "gh"; "jira" ]
    else if documents_chance state 5 then []
    else [ "gh" ]
  in
  let reader_sets =
    match Random.State.int state 5 with
    | 0 -> [ [ "**/*.md"; "*.md" ] ]
    | 1 -> [ [ "docs/"; "!docs/old/" ]; [ "*.md" ] ]
    | 2 -> [ [ "*.md" ]; [ "**/*.md" ] ]
    | 3 -> [ [ "**" ] ]
    | _ -> [ [ "*.md" ]; [ "*.md" ]; [ "docs/**/*.md" ] ]
  in
  let base_files, tree_files =
    if Random.State.int state 4 = 0 then
      let base =
        documents_files state documents_markdown_paths (fun s _ ->
            documents_markdown_file s)
      in
      let tree =
        List.map
          (fun (p, c) ->
            if documents_chance state 2 then (p, documents_markdown_file state)
            else (p, c))
          base
      in
      (base, tree)
    else revisions_structured_pair state
  in
  match
    revisions_vector_of ~namespaces ~reader_sets ~base_files ~tree_files
  with
  | Some line -> line
  | None -> revisions_vector state

let generate_revisions ~count state =
  List.init count (fun _ -> revisions_vector state)

let junit_chance state n = Random.State.int state n = 0

let junit_text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "junit_text: invalid UTF-8"

let junit_path s =
  match Sinter_paths.Path.of_text (junit_text s) with
  | Ok p -> p
  | Error _ -> invalid_arg "junit_path: invalid path"

let junit_sinter_json_of_yojson y =
  match Sinter_json.read (canonical_json_line y) with
  | Some j -> j
  | None -> invalid_arg "junit_sinter_json_of_yojson: invalid canonical JSON"

let junit_utf16_bytes ~big_endian s =
  let buf = Buffer.create (2 + (2 * String.length s)) in
  if big_endian then (
    Buffer.add_char buf '\xfe';
    Buffer.add_char buf '\xff')
  else (
    Buffer.add_char buf '\xff';
    Buffer.add_char buf '\xfe');
  String.iter
    (fun c ->
      let code = Char.code c in
      if big_endian then (
        Buffer.add_char buf '\x00';
        Buffer.add_char buf (Char.chr code))
      else (
        Buffer.add_char buf (Char.chr code);
        Buffer.add_char buf '\x00'))
    s;
  Buffer.contents buf

let junit_xml_escape s =
  let buf = Buffer.create (String.length s + 8) in
  String.iter
    (function
      | '&' -> Buffer.add_string buf "&amp;"
      | '<' -> Buffer.add_string buf "&lt;"
      | '>' -> Buffer.add_string buf "&gt;"
      | '"' -> Buffer.add_string buf "&quot;"
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let junit_runner_json ~allow_invalid state =
  if allow_invalid && junit_chance state 4 then
    match Random.State.int state 11 with
    | 0 -> `Assoc [ ("anchor", `String "tail") ]
    | 1 -> `Assoc [ ("path", `List []) ]
    | 2 -> `Assoc [ ("path", `List [ `Int 1 ]) ]
    | 3 ->
        `Assoc
          [ ("path", `List [ `String "name" ]); ("anchor", `String "other") ]
    | 4 ->
        `Assoc
          [ ("path", `List [ `String "name" ]); ("prefix", `String "file") ]
    | 5 -> `Assoc [ ("path", `List [ `String "name" ]); ("line-base", `Int 2) ]
    | 6 ->
        `Assoc
          [
            ("path", `List [ `String "name" ]);
            ("not-run", `List [ `String "skipped" ]);
          ]
    | 7 ->
        `Assoc
          [
            ("path", `List [ `String "name" ]);
            ("recognize", `List [ `String "testsuites@name" ]);
          ]
    | 8 ->
        `Assoc
          [
            ("path", `List [ `String "name" ]);
            ("placeholders", `List [ `String "[z-a]" ]);
          ]
    | 9 ->
        `Assoc
          [
            ("path", `List [ `String "name" ]);
            ("rewrite", `List [ `List [ `String "a" ] ]);
          ]
    | _ ->
        `Assoc
          [ ("path", `List [ `String "name" ]); ("extra-key", `String "x") ]
  else
    let path_v =
      pick state
        [|
          [ "name" ];
          [ "classname"; "name" ];
          [ "suites"; "name" ];
          [ "suites"; "classname"; "name" ];
        |]
    in
    let fields =
      ref [ ("path", `List (List.map (fun s -> `String s) path_v)) ]
    in
    if junit_chance state 2 then
      fields :=
        ("anchor", `String (pick state [| "whole"; "tail" |])) :: !fields;
    if junit_chance state 2 then
      fields :=
        ("prefix", `String (pick state [| "none"; "path"; "directories" |]))
        :: !fields;
    if junit_chance state 2 then
      fields :=
        ("prefix-separator", `String (pick state [| "."; "/"; "::" |]))
        :: !fields;
    if junit_chance state 2 then
      fields :=
        ("suite-separator", `String (pick state [| " > "; "."; "/" |]))
        :: !fields;
    if junit_chance state 2 then
      fields :=
        ("test-separator", `String (pick state [| " > "; "."; "/"; "::"; "" |]))
        :: !fields;
    if junit_chance state 3 then
      fields :=
        ("lead", `List [ `String (pick state [| "test: "; "L-*:" |]) ])
        :: !fields;
    if junit_chance state 3 then
      fields :=
        ("suite-suffixes", `List [ `String (pick state [| "[*]"; "!" |]) ])
        :: !fields;
    if junit_chance state 3 then
      fields :=
        ("name-suffixes", `List [ `String (pick state [| "[*]"; " (*)" |]) ])
        :: !fields;
    if junit_chance state 3 then
      fields :=
        ( "placeholders",
          `List
            (List.map
               (fun s -> `String s)
               (pick state
                  [|
                    [ "%[sdif]" ];
                    [ "a|ab"; "[0-9]+" ];
                    [ "\\p{Nd}+" ];
                    [ "[$][A-Za-z_]+" ];
                  |])) )
        :: !fields;
    if junit_chance state 3 then
      fields :=
        ( "rewrite",
          `List
            (List.map
               (fun (a, b) -> `List [ `String a; `String b ])
               (pick state
                  [|
                    [ ("'", "&apos;") ];
                    [ ("", "x"); ("_", "-") ];
                    [ ("aa", "X") ];
                  |])) )
        :: !fields;
    if junit_chance state 2 then
      fields :=
        ( "file",
          `List
            (List.map
               (fun s -> `String s)
               (pick state
                  [|
                    [ "file" ];
                    [ "classname" ];
                    [ "file"; "suite:file"; "document:file" ];
                    [ "suite:filepath"; "file" ];
                  |])) )
        :: !fields;
    if junit_chance state 3 then (
      fields := ("line", `String "line") :: !fields;
      if junit_chance state 2 then
        fields :=
          ("line-base", `Int (if junit_chance state 2 then 0 else 1)) :: !fields);
    if junit_chance state 3 then
      fields :=
        ( "not-run",
          `List [ `String (pick state [| "status=disabled"; "reason=a=b" |]) ]
        )
        :: !fields;
    if junit_chance state 2 then
      fields :=
        ( "recognize",
          `List
            (List.map
               (fun s -> `String s)
               (pick state
                  [|
                    [];
                    [ "testsuite" ];
                    [ "testsuites@name=vitest tests" ];
                    [ "testsuite"; "testsuites@name=pytest tests" ];
                  |])) )
        :: !fields;
    `Assoc !fields

let junit_recognition_report state =
  match Random.State.int state 12 with
  | 0 ->
      "<testsuites name=\"vitest tests\"><testsuite name=\"a\"/></testsuites>"
  | 1 ->
      "<testsuites name=\"pytest tests\"><testsuite name=\"a\"/></testsuites>"
  | 2 -> "<testsuite name=\"s\"><testcase name=\"t\"/></testsuite>"
  | 3 -> "<?xml version=\"1.0\" encoding=\"utf-8\"?><testsuite/>"
  | 4 -> "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><testsuite/>"
  | 5 -> "<!DOCTYPE testsuite><testsuite/>"
  | 6 -> "<results><testsuite/></results>"
  | 7 -> "<testsuite><unclosed></testsuite>"
  | 8 -> junit_utf16_bytes ~big_endian:false "<testsuite name=\"u16\"/>"
  | 9 ->
      junit_utf16_bytes ~big_endian:true
        "<?xml version=\"1.0\" encoding=\"UTF-16\"?><testsuites name=\"vitest \
         tests\"/>"
  | 10 -> "\xef\xbb\xbf<testsuite/>"
  | _ -> "<testsuite name=\"\xff\"/>"

let rec junit_recognition_vector state =
  let runner_y = junit_runner_json ~allow_invalid:true state in
  let report_bytes = junit_recognition_report state in
  let runner_j = junit_sinter_json_of_yojson runner_y in
  let input =
    `Assoc
      [ ("report", documents_content_json report_bytes); ("runner", runner_y) ]
  in
  match Sinter_plugin_junit.Runner_data.of_json runner_j with
  | Error (Sinter_plugin_junit.Runner_data.Limit _) ->
      junit_recognition_vector state
  | Error (Sinter_plugin_junit.Runner_data.Invalid _) ->
      `Assoc
        [
          ("form", `String "#recognition-vector@r1");
          ("group", `String "recognitions");
          ("input", input);
          ("values", `Assoc []);
        ]
  | Ok runner ->
      let res =
        match
          Sinter_plugin_junit.Report_reader.recognize runner report_bytes
        with
        | Sinter_plugin_junit.Report_reader.Recognized -> "recognized"
        | Sinter_plugin_junit.Report_reader.Not_recognized -> "not recognized"
      in
      `Assoc
        [
          ("form", `String "#recognition-vector@r1");
          ("group", `String "recognitions");
          ("input", input);
          ("result", `String res);
          ("values", `Assoc []);
        ]

let junit_reading_paths =
  [|
    "a.ts";
    "src/math.test.ts";
    "lib/math.test.ts";
    "tests/test_math.py";
    "pkg/tests/test_utils.py";
    ".env";
  |]

let junit_reading_test_entries state =
  let count = Random.State.int state 5 in
  let entries =
    List.init count (fun i ->
        let p = pick state junit_reading_paths in
        let id = Printf.sprintf "%s#%d" p (i + 1) in
        let suite = junit_chance state 4 in
        let depth = 1 + Random.State.int state 3 in
        let names =
          List.init depth (fun d ->
              if d = depth - 1 && junit_chance state 3 then
                [
                  Sinter_plugin_junit.Test_entry.Text_piece
                    (junit_text (pick state [| "adds "; "row "; "it's " |]));
                  Sinter_plugin_junit.Test_entry.Placeholder_piece
                    (junit_text "${n}");
                ]
              else
                [
                  Sinter_plugin_junit.Test_entry.Text_piece
                    (junit_text
                       (pick state
                          [|
                            "outer";
                            "inner";
                            "adds";
                            "each %d";
                            "test_one";
                            "it's";
                            "row 42";
                            "xabY";
                          |]));
                ])
        in
        {
          Sinter_plugin_junit.Test_entry.id = junit_text id;
          path = junit_path p;
          suite;
          names;
        })
  in
  List.sort
    (fun (a : Sinter_plugin_junit.Test_entry.t)
         (b : Sinter_plugin_junit.Test_entry.t) -> Text.compare a.id b.id)
    entries

let junit_reading_entry_json (e : Sinter_plugin_junit.Test_entry.t) =
  let names_json =
    `List
      (List.map
         (fun pieces ->
           `List
             (List.map
                (function
                  | Sinter_plugin_junit.Test_entry.Text_piece t ->
                      `Assoc [ ("text", `String (Text.encode t)) ]
                  | Sinter_plugin_junit.Test_entry.Placeholder_piece t ->
                      `Assoc [ ("placeholder", `String (Text.encode t)) ])
                pieces))
         e.names)
  in
  `Assoc
    [
      ("id", `String (Text.encode e.id));
      ("names", names_json);
      ("path", `String (Text.encode (Sinter_paths.Path.to_text e.path)));
      ("suite", `Bool e.suite);
    ]

let junit_reading_report state =
  if junit_chance state 7 then
    pick state
      [|
        "<testsuite><testcase name=\"a\"></testsuite>";
        "<!DOCTYPE testsuite><testsuite/>";
        "not xml";
      |]
  else
    let n_cases = Random.State.int state 4 in
    let case_names =
      [|
        "adds";
        "outer > adds";
        "outer > each 1";
        "test_one[1]";
        "test: it&apos;s";
        "row 99";
        "a.b::adds";
        "inner/adds";
        "xQY";
      |]
    in
    let classnames =
      [|
        "src/math.test.ts"; "tests.test_math.TestAdd"; "math.test.ts"; ""; "/";
      |]
    in
    let files =
      [|
        "src/math.test.ts";
        "math.test.ts";
        "..\\src\\.\\math.test.ts";
        "../test_utils.py";
        "other.ts";
        "/";
      |]
    in
    let times = [| "0"; "0.001"; "0.0019"; "1.005"; "1.5"; "bad"; "" |] in
    let lines = [| "0"; "1"; "12"; "x"; "" |] in
    let cases_xml =
      String.concat ""
        (List.init n_cases (fun _ ->
             let attrs = Buffer.create 64 in
             if not (junit_chance state 8) then
               Buffer.add_string attrs
                 (Printf.sprintf " name=\"%s\""
                    (junit_xml_escape (pick state case_names)));
             if junit_chance state 2 then
               Buffer.add_string attrs
                 (Printf.sprintf " classname=\"%s\""
                    (junit_xml_escape (pick state classnames)));
             if junit_chance state 2 then
               Buffer.add_string attrs
                 (Printf.sprintf " file=\"%s\""
                    (junit_xml_escape (pick state files)));
             if junit_chance state 2 then
               Buffer.add_string attrs
                 (Printf.sprintf " line=\"%s\"" (pick state lines));
             if junit_chance state 2 then
               Buffer.add_string attrs
                 (Printf.sprintf " time=\"%s\"" (pick state times));
             if junit_chance state 4 then
               Buffer.add_string attrs
                 (pick state [| " status=\"disabled\""; " reason=\"a=b\"" |]);
             let body =
               match Random.State.int state 6 with
               | 0 -> "<failure message=\"bad\"/>"
               | 1 -> "<error/>"
               | 2 -> "<skipped/>"
               | 3 -> "<failure/><skipped/>"
               | 4 -> "<error/><failure/>"
               | _ -> ""
             in
             if body = "" then
               Printf.sprintf "<testcase%s/>" (Buffer.contents attrs)
             else
               Printf.sprintf "<testcase%s>%s</testcase>"
                 (Buffer.contents attrs) body))
    in
    let suite_attr =
      if junit_chance state 2 then " name=\"outer\" file=\"src/math.test.ts\""
      else " name=\"outer\""
    in
    let xml =
      if junit_chance state 2 then
        Printf.sprintf
          "<testsuites name=\"vitest \
           tests\"><testsuite%s>%s</testsuite></testsuites>"
          suite_attr cases_xml
      else Printf.sprintf "<testsuite%s>%s</testsuite>" suite_attr cases_xml
    in
    if junit_chance state 10 then junit_utf16_bytes ~big_endian:false xml
    else xml

let junit_reading_matched_case state =
  match Random.State.int state 5 with
  | 0 ->
      let runner =
        `Assoc
          [
            ("file", `List [ `String "classname" ]);
            ("path", `List [ `String "name" ]);
            ("placeholders", `List [ `String "%[sdif]" ]);
            ("suite-separator", `String " > ");
            ("test-separator", `String " > ");
          ]
      in
      let tests =
        [
          {
            Sinter_plugin_junit.Test_entry.id = junit_text "src/math.test.ts#1";
            path = junit_path "src/math.test.ts";
            suite = true;
            names =
              [
                [
                  Sinter_plugin_junit.Test_entry.Text_piece (junit_text "math");
                ];
              ];
          };
          {
            Sinter_plugin_junit.Test_entry.id = junit_text "src/math.test.ts#2";
            path = junit_path "src/math.test.ts";
            suite = false;
            names =
              [
                [
                  Sinter_plugin_junit.Test_entry.Text_piece (junit_text "math");
                ];
                [
                  Sinter_plugin_junit.Test_entry.Text_piece
                    (junit_text "adds %d + %d");
                ];
              ];
          };
        ]
      in
      let report =
        "<testsuites name=\"vitest tests\"><testsuite \
         name=\"src/math.test.ts\"><testcase classname=\"src/math.test.ts\" \
         name=\"math &gt; adds 1 + 2\" time=\"0.002\"/><testcase \
         classname=\"math.test.ts\" name=\"math\" \
         time=\"0.001\"><failure/></testcase></testsuite></testsuites>"
      in
      (runner, tests, report)
  | 1 ->
      let runner =
        `Assoc
          [
            ( "anchor",
              `String (if junit_chance state 2 then "tail" else "whole") );
            ("name-suffixes", `List [ `String "[*]" ]);
            ("path", `List [ `String "classname"; `String "name" ]);
            ("prefix", `String "path");
            ("prefix-separator", `String ".");
            ("suite-separator", `String ".");
          ]
      in
      let tests =
        [
          {
            Sinter_plugin_junit.Test_entry.id =
              junit_text "tests/test_math.py#1";
            path = junit_path "tests/test_math.py";
            suite = false;
            names =
              [
                [
                  Sinter_plugin_junit.Test_entry.Text_piece
                    (junit_text "TestAdd");
                ];
                [
                  Sinter_plugin_junit.Test_entry.Text_piece
                    (junit_text "test_row");
                ];
              ];
          };
        ]
      in
      let report =
        "<testsuite><testcase classname=\"tests.test_math.TestAdd\" \
         name=\"test_row[3]\" time=\"1.005\"/><testcase \
         classname=\"test_math.TestAdd\" name=\"test_row\" \
         time=\"0.5\"><skipped/></testcase></testsuite>"
      in
      (runner, tests, report)
  | 2 ->
      let runner =
        `Assoc
          [
            ("lead", `List [ `String "test: " ]);
            ("path", `List [ `String "name" ]);
            ("rewrite", `List [ `List [ `String "'"; `String "&apos;" ] ]);
          ]
      in
      let tests =
        [
          {
            Sinter_plugin_junit.Test_entry.id = junit_text "a.ts#1";
            path = junit_path "a.ts";
            suite = false;
            names =
              [
                [
                  Sinter_plugin_junit.Test_entry.Text_piece (junit_text "it's ");
                  Sinter_plugin_junit.Test_entry.Placeholder_piece
                    (junit_text "${x}");
                ];
              ];
          };
        ]
      in
      let report =
        "<testsuite><testcase name=\"test: it&amp;apos;s ok\"/><testcase \
         name=\"it&amp;apos;s fine\"><error/></testcase></testsuite>"
      in
      (runner, tests, report)
  | 3 ->
      let runner =
        `Assoc
          [
            ( "file",
              `List
                [
                  `String "file"; `String "suite:file"; `String "document:file";
                ] );
            ("line", `String "line");
            ("line-base", `Int (if junit_chance state 2 then 0 else 1));
            ("not-run", `List [ `String "status=disabled" ]);
            ("path", `List [ `String "suites"; `String "name" ]);
          ]
      in
      let tests =
        [
          {
            Sinter_plugin_junit.Test_entry.id = junit_text "lib/a.ts#1";
            path = junit_path "lib/a.ts";
            suite = false;
            names =
              [
                [ Sinter_plugin_junit.Test_entry.Text_piece (junit_text "s") ];
                [ Sinter_plugin_junit.Test_entry.Text_piece (junit_text "t") ];
              ];
          };
          {
            Sinter_plugin_junit.Test_entry.id = junit_text "src/a.ts#1";
            path = junit_path "src/a.ts";
            suite = false;
            names =
              [
                [ Sinter_plugin_junit.Test_entry.Text_piece (junit_text "s") ];
                [ Sinter_plugin_junit.Test_entry.Text_piece (junit_text "t") ];
              ];
          };
        ]
      in
      let report =
        "<testsuites><testsuite name=\"s\" file=\"a.ts\"><testcase name=\"t\" \
         line=\"0\" status=\"disabled\"/><testcase name=\"t\" \
         file=\"../src/./a.ts\" line=\"12\"/></testsuite></testsuites>"
      in
      (runner, tests, report)
  | _ ->
      let runner =
        `Assoc
          [
            ("path", `List [ `String "classname"; `String "name" ]);
            ("prefix", `String "directories");
            ("prefix-separator", `String ".");
            ("suite-separator", `String ".");
            ("suite-suffixes", `List [ `String "!" ]);
          ]
      in
      let tests =
        [
          {
            Sinter_plugin_junit.Test_entry.id = junit_text "com/ex/Foo.java#1";
            path = junit_path "com/ex/Foo.java";
            suite = false;
            names =
              [
                [ Sinter_plugin_junit.Test_entry.Text_piece (junit_text "Foo") ];
                [ Sinter_plugin_junit.Test_entry.Text_piece (junit_text "bar") ];
              ];
          };
        ]
      in
      let report =
        "<testsuite><testcase classname=\"com.ex.Foo!\" \
         name=\"bar\"/></testsuite>"
      in
      (runner, tests, report)

let rec junit_reading_vector state =
  let runner_y, tests, report_bytes =
    if junit_chance state 2 then junit_reading_matched_case state
    else
      ( junit_runner_json ~allow_invalid:true state,
        junit_reading_test_entries state,
        junit_reading_report state )
  in
  let input =
    `Assoc
      [
        ("report", documents_content_json report_bytes);
        ("runner", runner_y);
        ("tests", `List (List.map junit_reading_entry_json tests));
      ]
  in
  let runner_j = junit_sinter_json_of_yojson runner_y in
  match Sinter_plugin_junit.Runner_data.of_json runner_j with
  | Error (Sinter_plugin_junit.Runner_data.Limit _) ->
      junit_reading_vector state
  | Error (Sinter_plugin_junit.Runner_data.Invalid _) ->
      `Assoc
        [
          ("form", `String "#reading-vector@r1");
          ("group", `String "readings");
          ("input", input);
          ("values", `Assoc []);
        ]
  | Ok runner -> (
      match Sinter_plugin_junit.Report_reader.entries runner tests with
      | Error _ -> junit_reading_vector state
      | Ok entries -> (
          match Sinter_plugin_junit.Report_reader.read entries report_bytes with
          | Error _ -> junit_reading_vector state
          | Ok Sinter_plugin_junit.Report_reader.Unreadable ->
              `Assoc
                [
                  ("form", `String "#reading-vector@r1");
                  ("group", `String "readings");
                  ("input", input);
                  ("result", `String "unreadable");
                  ("values", `Assoc []);
                ]
          | Ok (Sinter_plugin_junit.Report_reader.Bound { results; links }) ->
              let results_y =
                `List
                  (List.map
                     (fun (r : Sinter_plugin_junit.Test_result.t) ->
                       let fs =
                         [
                           ("name", `String (Text.encode r.name));
                           ( "status",
                             `String
                               (Sinter_plugin_junit.Status.to_string r.status)
                           );
                         ]
                         @ (match r.file with
                           | Some f -> [ ("file", `String (Text.encode f)) ]
                           | None -> [])
                         @ (match r.line with
                           | Some l -> [ ("line", `Int l) ]
                           | None -> [])
                         @
                         match r.duration with
                         | Some ms -> [ ("ms", `Int ms) ]
                         | None -> []
                       in
                       `Assoc fs)
                     results)
              in
              let links_y =
                `List
                  (List.map
                     (fun (n, id) -> `List [ `Int n; `String (Text.encode id) ])
                     links)
              in
              `Assoc
                [
                  ("form", `String "#reading-vector@r1");
                  ("group", `String "readings");
                  ("input", input);
                  ("result", `String "bound");
                  ( "values",
                    `Assoc [ ("links", links_y); ("results", results_y) ] );
                ]))

let junit_hash_of_int n = Printf.sprintf "%064x" (n + 1)

let junit_outcome_vector state =
  let n_tests =
    if junit_chance state 3 then 1 else 2 + Random.State.int state 4
  in
  let paths = [| "a.ts"; "b.ts"; "src/a.ts"; "lib/a.ts" |] in
  let names = [| [ "a" ]; [ "b" ]; [ "s"; "a" ]; [ "s"; "b" ]; [ "s" ] |] in
  let raw_tests =
    Array.init n_tests (fun _ ->
        let p = pick state paths in
        let name = pick state names in
        let suite = junit_chance state 3 in
        (p, name, suite, ref []))
  in
  for i = 0 to n_tests - 1 do
    let pi, _, _, enc_i = raw_tests.(i) in
    let candidates =
      List.filter
        (fun j ->
          let pj, _, sj, _ = raw_tests.(j) in
          sj && String.equal pi pj)
        (List.init i Fun.id)
    in
    let direct =
      match candidates with
      | [] -> []
      | _ ->
          if junit_chance state 2 then
            [
              List.nth candidates
                (Random.State.int state (List.length candidates));
            ]
          else []
    in
    let closure =
      List.fold_left
        (fun acc parent ->
          let _, _, _, enc_p = raw_tests.(parent) in
          parent :: (!enc_p @ acc))
        [] direct
    in
    enc_i := List.sort_uniq Int.compare closure
  done;
  let tests_arr =
    Array.map
      (fun (p, name, suite, enc) ->
        {
          Sinter_plugin_junit.Outcomes.path = junit_path p;
          name =
            junit_sinter_json_of_yojson
              (`List (List.map (fun s -> `String s) name));
          suite;
          enclosing = !enc;
        })
      raw_tests
  in
  let tests_y =
    `List
      (Array.to_list
         (Array.map
            (fun (p, name, suite, enc) ->
              `Assoc
                [
                  ("name", `List (List.map (fun s -> `String s) name));
                  ("path", `String p);
                  ("suite", `Bool suite);
                  ("suites", `List (List.map (fun i -> `Int i) !enc));
                ])
            raw_tests))
  in
  let n_imports = Random.State.int state 4 in
  let statuses =
    [|
      Sinter_plugin_junit.Status.Pass;
      Sinter_plugin_junit.Status.Fail;
      Sinter_plugin_junit.Status.Error;
      Sinter_plugin_junit.Status.Skip;
    |]
  in
  let imports_pairs =
    List.init n_imports (fun imp_i ->
        let n_files = 1 + Random.State.int state 2 in
        let files_pairs =
          List.init n_files (fun file_i ->
              let h_str = junit_hash_of_int ((imp_i * 4) + file_i) in
              let hash =
                match Sinter_hashes.Hash.validate h_str with
                | Some h -> h
                | None -> invalid_arg "junit hash"
              in
              if junit_chance state 5 then
                ( {
                    Sinter_plugin_junit.Outcomes.hash;
                    reading = Sinter_plugin_junit.Outcomes.Unreadable;
                  },
                  `Assoc
                    [
                      ("hash", `String h_str); ("reading", `String "unreadable");
                    ] )
              else
                let n_res = Random.State.int state 4 in
                let res_pairs =
                  List.init n_res (fun r_i ->
                      let rname = Printf.sprintf "r%d" (r_i + 1) in
                      let status = pick state statuses in
                      let file =
                        if junit_chance state 3 then
                          Some
                            (pick state [| "a.ts"; "b.ts"; "other.ts"; "." |])
                        else None
                      in
                      let base_links =
                        List.sort_uniq Int.compare
                          (List.init (Random.State.int state 4) (fun _ ->
                               Random.State.int state n_tests))
                      in
                      let raw_links =
                        let alike i j =
                          let pi, ni, si, _ = raw_tests.(i) in
                          let pj, nj, sj, _ = raw_tests.(j) in
                          String.equal pi pj && ni = nj && si = sj
                        in
                        List.sort_uniq Int.compare
                          (List.concat_map
                             (fun i ->
                               List.filter (alike i) (List.init n_tests Fun.id))
                             base_links)
                      in
                      let r_val =
                        {
                          Sinter_plugin_junit.Outcomes.name = junit_text rname;
                          status;
                          file = Option.map junit_text file;
                          links = raw_links;
                        }
                      in
                      let r_y =
                        `Assoc
                          ([
                             ( "links",
                               `List (List.map (fun x -> `Int x) raw_links) );
                             ("name", `String rname);
                             ( "status",
                               `String
                                 (Sinter_plugin_junit.Status.to_string status)
                             );
                           ]
                          @
                          match file with
                          | Some f -> [ ("file", `String f) ]
                          | None -> [])
                      in
                      (r_val, r_y))
                in
                ( {
                    Sinter_plugin_junit.Outcomes.hash;
                    reading =
                      Sinter_plugin_junit.Outcomes.Bound
                        (List.map fst res_pairs);
                  },
                  `Assoc
                    [
                      ("hash", `String h_str);
                      ("reading", `String "bound");
                      ("results", `List (List.map snd res_pairs));
                    ] ))
        in
        let narrowing =
          if junit_chance state 2 then
            let is_non_empty_suite idx =
              let _, _, is_suite, _ = raw_tests.(idx) in
              (not is_suite)
              || Array.exists
                   (fun (_, _, _, enc) -> List.mem idx !enc)
                   raw_tests
            in
            let is_linked (r : Sinter_plugin_junit.Outcomes.report_result) ti =
              is_non_empty_suite ti
              &&
              match r.file with
              | None -> true
              | Some f ->
                  Option.is_some
                    (Sinter_plugin_junit.Report_path.match_length f
                       tests_arr.(ti).path)
            in
            let alike i j =
              let pi, ni, si, _ = raw_tests.(i) in
              let pj, nj, sj, _ = raw_tests.(j) in
              String.equal pi pj && ni = nj && si = sj
            in
            let valid_candidates =
              List.concat
                (List.mapi
                   (fun fi (rep, _) ->
                     match rep.Sinter_plugin_junit.Outcomes.reading with
                     | Sinter_plugin_junit.Outcomes.Unreadable -> []
                     | Sinter_plugin_junit.Outcomes.Bound rs ->
                         List.concat
                           (List.mapi
                              (fun ri
                                   (r :
                                     Sinter_plugin_junit.Outcomes.report_result)
                                 ->
                                let linked =
                                  List.filter (is_linked r) r.links
                                in
                                let has_non_alike ti =
                                  List.exists
                                    (fun tj -> not (alike ti tj))
                                    linked
                                in
                                List.filter_map
                                  (fun ti ->
                                    if has_non_alike ti then
                                      Some
                                        {
                                          Sinter_plugin_junit.Outcomes.report =
                                            fi + 1;
                                          result = ri + 1;
                                          test = ti;
                                        }
                                    else None)
                                  linked)
                              rs))
                   files_pairs)
            in
            if valid_candidates <> [] && not (junit_chance state 4) then
              [
                List.nth valid_candidates
                  (Random.State.int state (List.length valid_candidates));
              ]
            else if junit_chance state 3 then
              let n_triples = 1 + Random.State.int state 2 in
              List.sort_uniq
                (fun (a : Sinter_plugin_junit.Outcomes.triple)
                     (b : Sinter_plugin_junit.Outcomes.triple) ->
                  compare
                    (a.report, a.result, a.test)
                    (b.report, b.result, b.test))
                (List.init n_triples (fun _ ->
                     {
                       Sinter_plugin_junit.Outcomes.report =
                         1 + Random.State.int state n_files;
                       result = 1 + Random.State.int state 4;
                       test = Random.State.int state n_tests;
                     }))
            else []
          else []
        in
        let imp_val =
          {
            Sinter_plugin_junit.Outcomes.reports = List.map fst files_pairs;
            narrowing;
          }
        in
        let imp_y =
          `Assoc
            ([ ("files", `List (List.map snd files_pairs)) ]
            @
            match narrowing with
            | [] -> []
            | ts ->
                [
                  ( "narrowing",
                    `List
                      (List.map
                         (fun (t : Sinter_plugin_junit.Outcomes.triple) ->
                           `List [ `Int t.report; `Int t.result; `Int t.test ])
                         ts) );
                ])
        in
        (imp_val, imp_y))
  in
  let target = Random.State.int state n_tests in
  let input =
    `Assoc
      [
        ("imports", `List (List.map snd imports_pairs));
        ("test", `Int target);
        ("tests", tests_y);
      ]
  in
  match
    Sinter_plugin_junit.Outcomes.evaluate tests_arr (List.map fst imports_pairs)
  with
  | Error (Sinter_plugin_junit.Outcomes.Invalid_narrowing _) ->
      `Assoc
        [
          ("form", `String "#outcome-vector@r1");
          ("group", `String "outcomes");
          ("input", input);
          ("values", `Assoc []);
        ]
  | Ok eval ->
      let out = Sinter_plugin_junit.Outcomes.outcome eval target in
      let amb = Sinter_plugin_junit.Outcomes.ambiguous eval target in
      let srcs = Sinter_plugin_junit.Outcomes.sources eval target in
      let srcs_y =
        `List
          (List.map
             (fun (s : Sinter_plugin_junit.Outcomes.source) ->
               `Assoc
                 [
                   ( "files",
                     `List
                       (List.map
                          (fun ((h : Sinter_hashes.Hash.t), bound) ->
                            `Assoc
                              [
                                ("hash", `String (h :> string));
                                ( "reading",
                                  `String
                                    (if bound then "bound" else "unreadable") );
                              ])
                          s.files) );
                   ( "narrowing",
                     `List
                       (List.map
                          (fun (t : Sinter_plugin_junit.Outcomes.triple) ->
                            `List [ `Int t.report; `Int t.result; `Int t.test ])
                          s.narrowing) );
                   ( "outcome",
                     `String
                       (Sinter_plugin_junit.Outcomes.outcome_to_string s.outcome)
                   );
                   ( "results",
                     `List
                       (List.map
                          (fun (c : Sinter_plugin_junit.Outcomes.contributing)
                             ->
                            `Assoc
                              [
                                ("n", `Int c.n);
                                ("name", `String (Text.encode c.name));
                                ("report", `String (c.report :> string));
                                ("report-number", `Int c.report_number);
                                ( "status",
                                  `String
                                    (Sinter_plugin_junit.Status.to_string
                                       c.status) );
                              ])
                          s.results) );
                 ])
             srcs)
      in
      `Assoc
        [
          ("form", `String "#outcome-vector@r1");
          ("group", `String "outcomes");
          ("input", input);
          ( "result",
            `String (Sinter_plugin_junit.Outcomes.outcome_to_string out) );
          ("values", `Assoc [ ("ambiguous", `Bool amb); ("sources", srcs_y) ]);
        ]

let junit_finding_vector state =
  let has_evidence = Random.State.bool state in
  let n_tests =
    if junit_chance state 3 then 1 else 2 + Random.State.int state 4
  in
  let outcomes =
    Array.init n_tests (fun _ ->
        match Random.State.int state 4 with
        | 0 -> Some Sinter_plugin_junit.Outcomes.Passed
        | 1 -> Some Sinter_plugin_junit.Outcomes.Failed
        | 2 -> Some Sinter_plugin_junit.Outcomes.Not_run
        | _ -> None)
  in
  let tests_y =
    `List
      (Array.to_list
         (Array.map
            (function
              | None -> `Assoc []
              | Some o ->
                  `Assoc
                    [
                      ( "outcome",
                        `String
                          (Sinter_plugin_junit.Outcomes.outcome_to_string o) );
                    ])
            outcomes))
  in
  let n_edges = Random.State.int state 6 in
  let cited_choices =
    [|
      ("requirement", Sinter_plugin_junit.Evidence_findings.Requirement);
      ("schema", Sinter_plugin_junit.Evidence_findings.Schema);
      ("other", Sinter_plugin_junit.Evidence_findings.Other_kind);
      ("none", Sinter_plugin_junit.Evidence_findings.No_item);
    |]
  in
  let edge_pairs =
    List.init n_edges (fun idx ->
        let source = Random.State.int state n_tests in
        let cited_str, cited = pick state cited_choices in
        let subj_str = Printf.sprintf "t.py@L%dC3" ((idx * 3) + 1) in
        let subject =
          match Sinter_findings.Subject.of_text (junit_text subj_str) with
          | Ok s -> s
          | Error _ -> invalid_arg "junit subject"
        in
        let edge_val =
          {
            Sinter_plugin_junit.Evidence_findings.source;
            subject;
            cited;
            location = None;
          }
        in
        let edge_y =
          `Assoc
            [
              ("cited", `Assoc [ ("kind", `String cited_str) ]);
              ("source", `Int source);
              ("subject", `String subj_str);
            ]
        in
        (edge_val, edge_y))
  in
  let tree =
    match Sinter_findings.Slot_name.of_text (junit_text "head") with
    | Some s -> s
    | None -> invalid_arg "junit slot"
  in
  let findings =
    Sinter_plugin_junit.Evidence_findings.compute ~tree ~has_evidence ~outcomes
      ~edges:(List.map fst edge_pairs) ~ambiguous:[]
  in
  let findings_y =
    `List
      (List.map
         (fun f ->
           `List
             [
               `String
                 (Text.encode
                    (Sinter_findings.Class_slug.to_text
                       (Sinter_findings.Finding_parts.class_slug f)));
               `String
                 (Text.encode
                    (Sinter_findings.Subject.to_text
                       (Sinter_findings.Finding_parts.subject f)));
             ])
         findings)
  in
  let input =
    `Assoc
      [
        ("edges", `List (List.map snd edge_pairs));
        ("evidence", `Bool has_evidence);
        ("tests", tests_y);
      ]
  in
  `Assoc
    [
      ("form", `String "#finding-vector@r1");
      ("group", `String "findings");
      ("input", input);
      ("values", `Assoc [ ("findings", findings_y) ]);
    ]

let generate_junit ~count state =
  List.init count (fun index ->
      match index mod 4 with
      | 0 -> junit_recognition_vector state
      | 1 -> junit_reading_vector state
      | 2 -> junit_outcome_vector state
      | _ -> junit_finding_vector state)

let ch_byte_payload_json bytes =
  match Text.decode bytes with
  | Ok _ -> `String bytes
  | Error _ -> `Assoc [ ("hex", `String (hex_of_bytes bytes)) ]

let ch_compare_text_bytes a b =
  Text.compare (decode_valid_text a) (decode_valid_text b)

let ch_sort_unique_text_bytes xs = List.sort_uniq ch_compare_text_bytes xs

let ch_branch_of s =
  match Sinter_changes.Branch_name.of_text (decode_valid_text s) with
  | Ok b -> b
  | Error _ -> invalid_arg ("invalid generated branch name: " ^ s)

let ch_branch_names_vector state =
  let candidates =
    [|
      "main";
      "release/2.0";
      "topic/sub-1";
      "@";
      "refs";
      "HEADx";
      "x-";
      "a/-b";
      "a./b";
      "café";
      "";
      "HEAD";
      "-x";
      "-";
      "refs/x";
      "refs/heads/main";
      "/a";
      "a/";
      "a//b";
      ".hidden";
      "a/.hidden";
      "topic.lock";
      "a.lock/b";
      "a..b";
      "a@{0}";
      "a.";
      "a b";
      "a~1";
      "a^2";
      "a:b";
      "a?b";
      "a*b";
      "a[b";
      "a\\b";
      "a\x01b";
      "a\x7fb";
    |]
  in
  let raw =
    if Random.State.int state 3 = 0 then
      let segs =
        [| "main"; "dev"; "feat"; "v1"; "a-b"; "HEADx"; "refs"; "x." |]
      in
      let n = 1 + Random.State.int state 3 in
      String.concat "/" (List.init n (fun _ -> pick state segs))
    else pick state candidates
  in
  let result =
    match Sinter_changes.Branch_name.of_text (decode_valid_text raw) with
    | Ok _ -> "valid"
    | Error _ -> "invalid"
  in
  `Assoc
    [
      ("form", `String "#branch-name-vector@r1");
      ("group", `String "branch-names");
      ("input", `String raw);
      ("result", `String result);
    ]

let ch_parents_vector state =
  let pool = [| "a"; "b"; "c"; "d"; "e" |] in
  let n = Random.State.int state 4 in
  let named =
    let rec take k acc =
      if k = 0 then List.rev acc
      else
        let c = pick state pool in
        if List.mem c acc then take k acc else take (k - 1) (c :: acc)
    in
    take n []
  in
  let shallow = Random.State.bool state in
  let module G = Sinter_changes.Commit_graph.Make (String) in
  let parents = G.parents ~named ~shallow in
  `Assoc
    [
      ("form", `String "#parent-vector@r1");
      ("group", `String "parents");
      ( "input",
        `Assoc
          [
            ("named", `List (List.map (fun s -> `String s) named));
            ("shallow", `Bool shallow);
          ] );
      ( "values",
        `Assoc [ ("parents", `List (List.map (fun s -> `String s) parents)) ] );
    ]

let ch_ref_commits_vector state =
  let ref_pool =
    [|
      "refs/heads/main";
      "refs/heads/dev";
      "refs/heads/alias1";
      "refs/heads/alias2";
      "refs/heads/dangling";
      "refs/tags/v1";
      "refs/remotes/origin/main";
    |]
  in
  let commits = [| "c1"; "c2"; "c3" |] in
  let table =
    Array.to_list ref_pool
    |> List.filter_map (fun name ->
        match Random.State.int state 5 with
        | 0 -> None
        | 1 | 2 ->
            Some (name, Sinter_changes.Ref_commit.Commit (pick state commits))
        | 3 -> Some (name, Sinter_changes.Ref_commit.Other)
        | _ ->
            let target =
              if Random.State.int state 4 = 0 then "refs/heads/gone"
              else pick state ref_pool
            in
            Some (name, Sinter_changes.Ref_commit.Ref target))
  in
  let query = pick state ref_pool in
  let refs name = Ok (List.assoc_opt name table) in
  let values =
    match Sinter_changes.Ref_commit.commit refs query with
    | Ok (Some c) -> `Assoc [ ("commit", `String c) ]
    | Ok None -> `Assoc []
    | Error () -> assert false
  in
  let refs_json =
    `Assoc
      (List.map
         (fun (name, target) ->
           let v =
             match target with
             | Sinter_changes.Ref_commit.Commit c ->
                 `Assoc [ ("commit", `String c) ]
             | Sinter_changes.Ref_commit.Ref r -> `Assoc [ ("ref", `String r) ]
             | Sinter_changes.Ref_commit.Other ->
                 `Assoc [ ("other", `String "t") ]
           in
           (name, v))
         table)
  in
  `Assoc
    [
      ("form", `String "#ref-commit-vector@r1");
      ("group", `String "ref-commits");
      ("input", `Assoc [ ("ref", `String query); ("refs", refs_json) ]);
      ("values", values);
    ]

let ch_head_commits_vector state =
  let ref_pool =
    [| "refs/heads/main"; "refs/heads/feature"; "refs/remotes/origin/main" |]
  in
  let commits = [| "c1"; "c2"; "c3" |] in
  let table =
    Array.to_list ref_pool
    |> List.filter_map (fun name ->
        if Random.State.bool state then Some (name, pick state commits)
        else None)
  in
  let head_target, head_json =
    if Random.State.int state 3 = 0 then
      let c = pick state commits in
      (Sinter_changes.Ref_commit.Commit c, `Assoc [ ("commit", `String c) ])
    else
      let r = pick state ref_pool in
      (Sinter_changes.Ref_commit.Ref r, `Assoc [ ("ref", `String r) ])
  in
  let refs name =
    Ok
      (Option.map
         (fun c -> Sinter_changes.Ref_commit.Commit c)
         (List.assoc_opt name table))
  in
  let values =
    match Sinter_changes.Ref_commit.head_commit refs head_target with
    | Ok (Some c) -> `Assoc [ ("commit", `String c) ]
    | Ok None -> `Assoc []
    | Error () -> assert false
  in
  `Assoc
    [
      ("form", `String "#head-commit-vector@r1");
      ("group", `String "head-commits");
      ( "input",
        `Assoc
          [
            ("head", head_json);
            ("refs", `Assoc (List.map (fun (k, v) -> (k, `String v)) table));
          ] );
      ("values", values);
    ]

let ch_default_branch_commits_vector state =
  let b_name = pick state [| "main"; "trunk"; "release/2.0" |] in
  let binding = ch_branch_of b_name in
  let pick_slot tag =
    match Random.State.int state 4 with
    | 0 -> None
    | 1 -> Some (`Assoc [])
    | _ -> Some (`String tag)
  in
  let up_v = pick_slot "u" in
  let loc_v = pick_slot "l" in
  let rem_v = pick_slot "r" in
  let up_ref = "refs/remotes/up/" ^ b_name in
  let loc_ref = "refs/heads/" ^ b_name in
  let rem_ref = "refs/remotes/origin/" ^ b_name in
  let target_of = function
    | `String c -> Sinter_changes.Ref_commit.Commit c
    | _ -> Sinter_changes.Ref_commit.Other
  in
  let upstream, entries =
    match up_v with
    | Some v ->
        (Sinter_changes.Upstream.Upstream up_ref, [ (up_ref, target_of v) ])
    | None -> (Sinter_changes.Upstream.No_upstream, [])
  in
  let entries =
    match loc_v with
    | Some v -> (loc_ref, target_of v) :: entries
    | None -> entries
  in
  let entries =
    match rem_v with
    | Some v -> (rem_ref, target_of v) :: entries
    | None -> entries
  in
  let refs name = Ok (List.assoc_opt name entries) in
  let values =
    match Sinter_changes.Default_branch.commit ~upstream ~refs binding with
    | Ok (Some c) -> `Assoc [ ("commit", `String c) ]
    | Ok None -> `Assoc []
    | Error () -> assert false
  in
  let input_members =
    ("binding", `String b_name)
    :: (match up_v with Some v -> [ ("upstream", v) ] | None -> [])
    @ (match loc_v with Some v -> [ ("local", v) ] | None -> [])
    @ match rem_v with Some v -> [ ("remote", v) ] | None -> []
  in
  `Assoc
    [
      ("form", `String "#default-branch-commit-vector@r1");
      ("group", `String "default-branch-commits");
      ("input", `Assoc input_members);
      ("values", values);
    ]

let ch_upstreams_vector state =
  let b_name = pick state [| "main"; "trunk"; "release/2.0" |] in
  let binding = ch_branch_of b_name in
  let mode = Random.State.int state 6 in
  let settings_list =
    match mode with
    | 0 -> []
    | 1 ->
        [
          ("branch." ^ b_name ^ ".remote", [ "." ]);
          ("branch." ^ b_name ^ ".merge", [ "refs/heads/dev" ]);
        ]
    | 2 ->
        [
          ("branch." ^ b_name ^ ".remote", [ "up" ]);
          ("branch." ^ b_name ^ ".merge", [ "refs/heads/" ^ b_name ]);
          ("remote.up.fetch", [ "+refs/heads/*:refs/remotes/up/*" ]);
          ("remote.up.url", [ "/nowhere" ]);
        ]
    | 3 ->
        [
          ("branch." ^ b_name ^ ".remote", [ "up" ]);
          ("branch." ^ b_name ^ ".merge", [ "refs/heads/" ^ b_name ]);
          ( "remote.up.fetch",
            [
              "+refs/heads/*:refs/remotes/up/*";
              ("^refs/heads/"
              ^ if Random.State.bool state then b_name else "other");
            ] );
          ("remote.up.url", [ "/nowhere" ]);
        ]
    | 4 ->
        [
          ("branch." ^ b_name ^ ".remote", [ "up" ]);
          ("branch." ^ b_name ^ ".merge", [ "refs/heads/" ^ b_name ]);
          ("remote.up.fetch", [ "refs/heads/" ^ b_name ^ ":refs/custom/trunk" ]);
          ("remote.up.url", [ "/nowhere" ]);
        ]
    | _ ->
        [
          ("branch." ^ b_name ^ ".remote", [ "up" ]);
          ("branch." ^ b_name ^ ".merge", [ "refs/heads/" ^ b_name ]);
          ("remote.up.fetch", [ "refs/heads/" ^ b_name ]);
          ("remote.up.url", [ "/nowhere" ]);
        ]
  in
  let possible_refs =
    [
      ("refs/heads/" ^ b_name, "l");
      ("refs/heads/dev", "d");
      ("refs/remotes/up/" ^ b_name, "u");
      ("refs/remotes/origin/" ^ b_name, "r");
      ("refs/custom/trunk", "c");
    ]
  in
  let refs_list =
    List.filter (fun _ -> Random.State.bool state) possible_refs
  in
  let setting_entries =
    List.concat_map
      (fun (k, vs) -> List.map (fun v -> (k, Some v)) vs)
      settings_list
  in
  let settings = Sinter_changes.Settings.of_entries setting_entries in
  let upstream = Sinter_changes.Upstream.of_settings settings binding in
  let refs name =
    Ok
      (Option.map
         (fun c -> Sinter_changes.Ref_commit.Commit c)
         (List.assoc_opt name refs_list))
  in
  let values =
    match Sinter_changes.Default_branch.commit ~upstream ~refs binding with
    | Ok (Some c) -> `Assoc [ ("commit", `String c) ]
    | Ok None -> `Assoc []
    | Error () -> assert false
  in
  `Assoc
    [
      ("form", `String "#upstream-vector@r1");
      ("group", `String "upstreams");
      ( "input",
        `Assoc
          [
            ("binding", `String b_name);
            ("refs", `Assoc (List.map (fun (k, v) -> (k, `String v)) refs_list));
            ( "settings",
              `Assoc
                (List.map
                   (fun (k, vs) ->
                     (k, `List (List.map (fun v -> `String v) vs)))
                   settings_list) );
          ] );
      ("values", values);
    ]

let ch_changes_vector state =
  let n = 1 + Random.State.int state 7 in
  let names =
    Array.init n (fun i -> String.make 1 (Char.chr (Char.code 'a' + i)))
  in
  let commits =
    List.init n (fun i ->
        let parents =
          if i = 0 then []
          else
            let max_p = min 2 i in
            let k = Random.State.int state (max_p + 1) in
            let rec pick_p rem acc =
              if rem = 0 then List.rev acc
              else
                let idx = Random.State.int state i in
                let p = names.(idx) in
                if List.mem p acc then pick_p rem acc
                else pick_p (rem - 1) (p :: acc)
            in
            pick_p k []
        in
        (names.(i), parents))
  in
  let last = names.(Random.State.int state n) in
  let default =
    if Random.State.int state 5 = 0 then None
    else Some names.(Random.State.int state n)
  in
  let module G = Sinter_changes.Commit_graph.Make (String) in
  let graph id =
    match List.assoc_opt id commits with Some ps -> Ok ps | None -> Error ()
  in
  let base = Result.get_ok (G.change_base graph ~default last) in
  let values_members =
    (match base with Some b -> [ ("base", `String b) ] | None -> [])
    @
    match default with
    | None -> []
    | Some d ->
        let mbs = Result.get_ok (G.merge_bases graph last d) in
        [ ("merge-bases", `List (List.map (fun s -> `String s) mbs)) ]
  in
  let input_members =
    [
      ( "commits",
        `Assoc
          (List.map
             (fun (k, ps) -> (k, `List (List.map (fun s -> `String s) ps)))
             commits) );
      ("last", `String last);
    ]
    @ match default with Some d -> [ ("default", `String d) ] | None -> []
  in
  `Assoc
    [
      ("form", `String "#change-vector@r1");
      ("group", `String "changes");
      ("input", `Assoc input_members);
      ("values", `Assoc values_members);
    ]

let ch_commit_files_vector state =
  let name_pool =
    [|
      "a.md";
      "b.md";
      "run";
      "link";
      "sub";
      "docs";
      "empty";
      "café.md";
      "\x63\x61\x66\xe9\x2e\x6d\x64";
      "\x64\xff";
    |]
  in
  let rec gen_entries depth =
    let count = Random.State.int state 4 in
    let rec loop k used acc_json acc_model =
      if k = 0 then (List.rev acc_json, List.rev acc_model)
      else
        let name = pick state name_pool in
        if List.mem name used then loop (k - 1) used acc_json acc_model
        else
          let mode =
            if depth > 0 && Random.State.int state 3 = 0 then "40000"
            else
              pick state [| "100644"; "100664"; "100755"; "120000"; "160000" |]
          in
          let j, m =
            match mode with
            | "40000" ->
                let sub_j, sub_m = gen_entries (depth - 1) in
                ( `Assoc
                    [
                      ("entries", `List sub_j);
                      ("mode", `String mode);
                      ("name", ch_byte_payload_json name);
                    ],
                  Sinter_changes.Commit_files.Tree { name; entries = sub_m } )
            | "100644" | "100664" | "100755" ->
                ( `Assoc
                    [
                      ("mode", `String mode); ("name", ch_byte_payload_json name);
                    ],
                  Sinter_changes.Commit_files.Regular_file { name; blob = () }
                )
            | _ ->
                ( `Assoc
                    [
                      ("mode", `String mode); ("name", ch_byte_payload_json name);
                    ],
                  Sinter_changes.Commit_files.Other { name } )
          in
          loop (k - 1) (name :: used) (j :: acc_json) (m :: acc_model)
    in
    loop count [] [] []
  in
  let entries_json, entries_model = gen_entries 2 in
  let paths =
    Sinter_changes.Commit_files.files entries_model
    |> List.map (fun (p, ()) ->
        `String (Text.encode (Sinter_paths.Path.to_text p)))
  in
  `Assoc
    [
      ("form", `String "#commit-file-vector@r1");
      ("group", `String "commit-files");
      ("input", `Assoc [ ("entries", `List entries_json) ]);
      ("values", `Assoc [ ("paths", `List paths) ]);
    ]

type ch_dt_file =
  | Dt_dir of (string * ch_dt_file) list
  | Dt_reg of string
  | Dt_link of string
  | Dt_fifo

let ch_working_tree_files_vector state =
  let name_pool =
    [|
      ".git";
      ".jj";
      "a.md";
      "b.md";
      "build";
      "docs";
      "lib";
      "link";
      "fifo";
      "café.md";
      "\x63\x61\x66\xe9\x2e\x6d\x64";
    |]
  in
  let needs_kept = ref false in
  let needs_non_utf8 = ref false in
  let record_name name =
    match Text.decode name with
    | Error _ -> needs_non_utf8 := true
    | Ok _ ->
        if String.exists (fun c -> Char.code c >= 0x80) name then
          needs_kept := true
  in
  let rec gen_dir ~at_root depth =
    let count = 1 + Random.State.int state 4 in
    let rec loop k acc =
      if k = 0 then acc
      else
        let name = pick state name_pool in
        if List.mem_assoc name acc then loop (k - 1) acc
        else (
          record_name name;
          let file =
            if String.equal name ".git" then
              if Random.State.bool state then Dt_dir [] else Dt_reg ""
            else if depth > 0 && Random.State.int state 3 = 0 then
              Dt_dir (gen_dir ~at_root:false (depth - 1))
            else
              match Random.State.int state 6 with
              | 0 -> Dt_link "elsewhere"
              | 1 -> Dt_fifo
              | _ -> Dt_reg ""
          in
          loop (k - 1) ((name, file) :: acc))
    in
    let entries = loop count [] in
    let entries =
      if at_root && not (List.mem_assoc "a.md" entries) then
        ("a.md", Dt_reg "") :: entries
      else entries
    in
    List.sort (fun (a, _) (b, _) -> String.compare a b) entries
  in
  let root_entries = gen_dir ~at_root:true 2 in
  let rec collect_regular_valid prefix entries acc =
    let has_git = prefix <> "" && List.mem_assoc ".git" entries in
    if has_git then acc
    else
      List.fold_left
        (fun acc (name, file) ->
          let full = if prefix = "" then name else prefix ^ "/" ^ name in
          match file with
          | Dt_reg _ -> (
              match Text.decode full with
              | Ok t -> (
                  match Sinter_paths.Path.of_text t with
                  | Ok _ when not (String.equal name ".git") -> full :: acc
                  | _ -> acc)
              | Error _ -> acc)
          | Dt_dir sub
            when (not (String.equal name ".git"))
                 && not (prefix = "" && String.equal name ".jj") ->
              collect_regular_valid full sub acc
          | _ -> acc)
        acc entries
  in
  let reg_paths =
    ch_sort_unique_text_bytes (collect_regular_valid "" root_entries [])
  in
  let ignored = List.filter (fun _ -> Random.State.int state 3 = 0) reg_paths in
  let tracked =
    let base = List.filter (fun _ -> Random.State.bool state) reg_paths in
    let extras = if Random.State.int state 3 = 0 then [ "gone.md" ] else [] in
    ch_sort_unique_text_bytes (base @ extras)
  in
  let rec dt_to_json = function
    | Dt_dir entries ->
        `Assoc
          [
            ( "entries",
              `List
                (List.map
                   (fun (name, file) ->
                     `Assoc
                       [
                         ("file", dt_to_json file);
                         ("name", ch_byte_payload_json name);
                       ])
                   entries) );
            ("type", `String "directory");
          ]
    | Dt_reg content ->
        `Assoc
          [
            ("content", ch_byte_payload_json content);
            ("type", `String "regular file");
          ]
    | Dt_link reference ->
        `Assoc
          [
            ("reference", ch_byte_payload_json reference);
            ("type", `String "symbolic link");
          ]
    | Dt_fifo -> `Assoc [ ("type", `String "FIFO special file") ]
  in
  let rec dt_to_wt prefix = function
    | Dt_dir entries ->
        Sinter_changes.Working_tree.Directory
          (fun () ->
            Ok
              (List.map
                 (fun (name, file) ->
                   let full =
                     if prefix = "" then name else prefix ^ "/" ^ name
                   in
                   let node = dt_to_wt full file in
                   let is_dir =
                     match node with
                     | Sinter_changes.Working_tree.Directory _ -> true
                     | _ -> false
                   in
                   let is_ign =
                     List.mem full ignored
                     || (is_dir && List.mem (full ^ "/") ignored)
                   in
                   { Sinter_changes.Working_tree.name; ignored = is_ign; node })
                 entries))
    | Dt_reg content ->
        Sinter_changes.Working_tree.Regular_file
          { executable = false; content = (fun () -> Ok content) }
    | Dt_link reference ->
        Sinter_changes.Working_tree.Symbolic_link (fun () -> Ok reference)
    | Dt_fifo -> Sinter_changes.Working_tree.Other_kind
  in
  let root = dt_to_wt "" (Dt_dir root_entries) in
  let paths =
    Result.get_ok (Sinter_changes.Working_tree_files.paths ~root ~tracked)
    |> List.map (fun p -> `String (Text.encode (Sinter_paths.Path.to_text p)))
  in
  let needs =
    (if !needs_kept then [ `String "names-kept" ] else [])
    @ if !needs_non_utf8 then [ `String "non-utf-8-names" ] else []
  in
  let members =
    [
      ("form", `String "#working-tree-file-vector@r1");
      ("group", `String "working-tree-files");
      ( "input",
        `Assoc
          [
            ("directory-tree", dt_to_json (Dt_dir root_entries));
            ("ignored", `List (List.map (fun s -> `String s) ignored));
            ("tracked", `List (List.map (fun s -> `String s) tracked));
          ] );
      ("values", `Assoc [ ("paths", `List paths) ]);
    ]
    @ if needs <> [] then [ ("needs", `List needs) ] else []
  in
  `Assoc members

let ch_ignore_files_vector state =
  let name_pool =
    [| "a.md"; "b.md"; "c.log"; "d.log"; "keep.log"; "tmp.txt"; "README.md" |]
  in
  let names =
    Array.to_list name_pool
    |> List.filter (fun _ -> Random.State.int state 3 <> 0)
    |> ch_sort_unique_text_bytes
  in
  let lines_pool =
    [|
      "a.md";
      "b.md";
      "b.md\r";
      "c.log  ";
      "keep.log";
      "tmp.txt";
      "README.md";
      "# comment";
      "# *.md";
      "";
    |]
  in
  let k = 1 + Random.State.int state 4 in
  let body =
    String.concat "\n" (List.init k (fun _ -> pick state lines_pool)) ^ "\n"
  in
  let gitignore =
    if Random.State.int state 3 = 0 then "\xef\xbb\xbf" ^ body else body
  in
  let source =
    Option.get (Sinter_changes.Ignore.of_content ~base:"" gitignore)
  in
  let matcher =
    Sinter_changes.Ignore.push
      (Sinter_changes.Ignore.empty ~case_fold:false)
      source
  in
  let entries =
    {
      Sinter_changes.Working_tree.name = ".git";
      ignored = false;
      node = Sinter_changes.Working_tree.Directory (fun () -> Ok []);
    }
    :: {
         Sinter_changes.Working_tree.name = ".gitignore";
         ignored =
           Sinter_changes.Ignore.ignored matcher ".gitignore"
             ~is_directory:false;
         node =
           Sinter_changes.Working_tree.Regular_file
             { executable = false; content = (fun () -> Ok gitignore) };
       }
    :: List.map
         (fun name ->
           {
             Sinter_changes.Working_tree.name;
             ignored =
               Sinter_changes.Ignore.ignored matcher name ~is_directory:false;
             node =
               Sinter_changes.Working_tree.Regular_file
                 { executable = false; content = (fun () -> Ok "") };
           })
         names
  in
  let root = Sinter_changes.Working_tree.Directory (fun () -> Ok entries) in
  let paths =
    Result.get_ok (Sinter_changes.Working_tree_files.paths ~root ~tracked:[])
    |> List.map (fun p -> `String (Text.encode (Sinter_paths.Path.to_text p)))
  in
  `Assoc
    [
      ("form", `String "#ignore-file-vector@r1");
      ("group", `String "ignore-files");
      ( "input",
        `Assoc
          [
            ("gitignore", `String gitignore);
            ("names", `List (List.map (fun s -> `String s) names));
          ] );
      ("values", `Assoc [ ("paths", `List paths) ]);
    ]

let ch_uncommitted_work_vector state =
  let unborn = Random.State.int state 6 = 0 in
  let file_mode = Random.State.int state 4 <> 0 in
  let head_entries = ref [] in
  let index_entries = ref [] in
  let wt_entries = ref [] in
  let ignored = ref [] in
  let excluded = ref [] in
  let needs_non_utf8 = ref false in
  let add_reg_entry path head_c idx_c wt_c ~head_mode ~idx_mode ~wt_exec ~stage
      ~skip ~assume ~converted ~clean_filtered ~present_in_head ~present_in_idx
      ~present_in_wt =
    if (not unborn) && present_in_head then
      head_entries :=
        ( `Assoc
            [
              ("content", ch_byte_payload_json head_c);
              ("mode", `String head_mode);
              ("path", ch_byte_payload_json path);
            ],
          {
            Sinter_changes.Uncommitted_work.path;
            mode =
              Option.get
                (Sinter_changes.Uncommitted_work.mode_of_text head_mode);
            id = head_c;
          } )
        :: !head_entries;
    (if present_in_idx then
       let j_fields =
         [
           ("content", ch_byte_payload_json idx_c);
           ("mode", `String idx_mode);
           ("path", ch_byte_payload_json path);
         ]
         @ (if stage <> 0 then [ ("stage", `Int stage) ] else [])
         @ (if skip && stage = 0 then [ ("skip-worktree", `Bool true) ] else [])
         @
         if assume && stage = 0 then [ ("assume-unchanged", `Bool true) ]
         else []
       in
       index_entries :=
         ( `Assoc j_fields,
           {
             Sinter_changes.Uncommitted_work.path;
             mode =
               Option.get
                 (Sinter_changes.Uncommitted_work.mode_of_text idx_mode);
             id = idx_c;
             stage;
             skip_worktree = skip && stage = 0;
             assume_unchanged = assume && stage = 0;
           } )
         :: !index_entries);
    if present_in_wt then (
      if Result.is_error (Text.decode path) then needs_non_utf8 := true;
      let kind_s = if wt_exec then "executable" else "regular" in
      let j_fields =
        [
          ("content", ch_byte_payload_json wt_c);
          ("kind", `String kind_s);
          ("path", ch_byte_payload_json path);
        ]
        @
        if clean_filtered then [ ("clean-filtered", `Bool true) ]
        else
          match converted with
          | Some cv -> [ ("converted-content", ch_byte_payload_json cv) ]
          | None -> []
      in
      let outcome =
        if clean_filtered then Sinter_changes.Checkin.Clean_filter
        else
          Sinter_changes.Checkin.Converted
            (Option.value converted ~default:wt_c)
      in
      wt_entries :=
        ( `Assoc j_fields,
          ( path,
            Sinter_changes.Working_tree.Regular_file
              { executable = wt_exec; content = (fun () -> Ok outcome) },
            None ) )
        :: !wt_entries)
  in
  let scenario = Random.State.int state 9 in
  (match scenario with
  | 8 ->
      add_reg_entry "a.md" "a" "a" "b" ~head_mode:"100644" ~idx_mode:"100644"
        ~wt_exec:false ~stage:1 ~skip:false ~assume:false ~converted:None
        ~clean_filtered:false ~present_in_head:true ~present_in_idx:true
        ~present_in_wt:true;
      add_reg_entry "a.md" "a" "b" "b" ~head_mode:"100644" ~idx_mode:"100644"
        ~wt_exec:false ~stage:2 ~skip:false ~assume:false ~converted:None
        ~clean_filtered:false ~present_in_head:false ~present_in_idx:true
        ~present_in_wt:false
  | 0 ->
      add_reg_entry "a.md" "a" "a"
        (if Random.State.bool state then "a" else "b")
        ~head_mode:"100644" ~idx_mode:"100644"
        ~wt_exec:(Random.State.int state 3 = 0)
        ~stage:0 ~skip:false ~assume:false ~converted:None ~clean_filtered:false
        ~present_in_head:true ~present_in_idx:true
        ~present_in_wt:(Random.State.int state 4 <> 0)
  | 1 ->
      add_reg_entry "run.bat" "hi\n" "hi\n" "hi\r\n" ~head_mode:"100644"
        ~idx_mode:"100644" ~wt_exec:false ~stage:0 ~skip:false ~assume:false
        ~converted:(Some "hi\n") ~clean_filtered:false ~present_in_head:true
        ~present_in_idx:true ~present_in_wt:true
  | 2 ->
      add_reg_entry "x.sec" "CLEAN\n"
        (if Random.State.bool state then "CLEAN\n" else "STAGED\n")
        "raw\n" ~head_mode:"100644" ~idx_mode:"100644"
        ~wt_exec:(Random.State.bool state) ~stage:0 ~skip:false ~assume:false
        ~converted:None ~clean_filtered:true ~present_in_head:true
        ~present_in_idx:true ~present_in_wt:true
  | 3 ->
      add_reg_entry "a.md" "a" "a" "modified" ~head_mode:"100644"
        ~idx_mode:"100644" ~wt_exec:false ~stage:0
        ~skip:(Random.State.bool state) ~assume:(Random.State.bool state)
        ~converted:None ~clean_filtered:false ~present_in_head:true
        ~present_in_idx:true ~present_in_wt:(Random.State.bool state)
  | 4 -> (
      let head_c = "c1" in
      let wt_c = if Random.State.bool state then "c1" else "c2" in
      let dirty = Random.State.bool state in
      if not unborn then
        head_entries :=
          ( `Assoc
              [
                ("commit", `String head_c);
                ("mode", `String "160000");
                ("path", `String "sub");
              ],
            {
              Sinter_changes.Uncommitted_work.path = "sub";
              mode = Sinter_changes.Uncommitted_work.Submodule;
              id = head_c;
            } )
          :: !head_entries;
      index_entries :=
        ( `Assoc
            [
              ("commit", `String head_c);
              ("mode", `String "160000");
              ("path", `String "sub");
            ],
          {
            Sinter_changes.Uncommitted_work.path = "sub";
            mode = Sinter_changes.Uncommitted_work.Submodule;
            id = head_c;
            stage = 0;
            skip_worktree = false;
            assume_unchanged = false;
          } )
        :: !index_entries;
      match Random.State.int state 3 with
      | 0 ->
          wt_entries :=
            ( `Assoc
                [ ("kind", `String "empty-directory"); ("path", `String "sub") ],
              ( "sub",
                Sinter_changes.Working_tree.Directory (fun () -> Ok []),
                None ) )
            :: !wt_entries
      | 1 ->
          let j_fields =
            [
              ("commit", `String wt_c);
              ("kind", `String "submodule");
              ("path", `String "sub");
            ]
            @ if dirty then [ ("dirty", `Bool true) ] else []
          in
          wt_entries :=
            ( `Assoc j_fields,
              ( "sub",
                Sinter_changes.Working_tree.Directory
                  (fun () ->
                    Ok
                      [
                        {
                          Sinter_changes.Working_tree.name = ".git";
                          ignored = false;
                          node =
                            Sinter_changes.Working_tree.Regular_file
                              {
                                executable = false;
                                content =
                                  (fun () ->
                                    Ok (Sinter_changes.Checkin.Converted ""));
                              };
                        };
                      ]),
                Some (wt_c, dirty) ) )
            :: !wt_entries
      | _ -> ())
  | 5 ->
      add_reg_entry "a.md" "a" "a" "a" ~head_mode:"100644" ~idx_mode:"100644"
        ~wt_exec:false ~stage:0 ~skip:false ~assume:false ~converted:None
        ~clean_filtered:false ~present_in_head:true ~present_in_idx:true
        ~present_in_wt:true;
      let path =
        if Random.State.bool state then "build/out.log"
        else ".sinter/local/out.json"
      in
      add_reg_entry path "" "" "tmp" ~head_mode:"100644" ~idx_mode:"100644"
        ~wt_exec:false ~stage:0 ~skip:false ~assume:false ~converted:None
        ~clean_filtered:false ~present_in_head:false ~present_in_idx:false
        ~present_in_wt:true;
      if Random.State.bool state then ignored := [ "build/" ];
      if Random.State.bool state then excluded := [ ".sinter/local" ]
  | 6 ->
      if not unborn then
        head_entries :=
          ( `Assoc
              [
                ("mode", `String "120000");
                ("path", `String "lnk");
                ("target", `String "a.md");
              ],
            {
              Sinter_changes.Uncommitted_work.path = "lnk";
              mode = Sinter_changes.Uncommitted_work.Symbolic_link;
              id = "a.md";
            } )
          :: !head_entries;
      index_entries :=
        ( `Assoc
            [
              ("mode", `String "120000");
              ("path", `String "lnk");
              ("target", `String "a.md");
            ],
          {
            Sinter_changes.Uncommitted_work.path = "lnk";
            mode = Sinter_changes.Uncommitted_work.Symbolic_link;
            id = "a.md";
            stage = 0;
            skip_worktree = false;
            assume_unchanged = false;
          } )
        :: !index_entries;
      let tgt = if Random.State.bool state then "a.md" else "b.md" in
      wt_entries :=
        ( `Assoc
            [
              ("kind", `String "symbolic-link");
              ("path", `String "lnk");
              ("target", `String tgt);
            ],
          ( "lnk",
            Sinter_changes.Working_tree.Symbolic_link (fun () -> Ok tgt),
            None ) )
        :: !wt_entries
  | _ -> (
      add_reg_entry "a.md" "a" "a" "a" ~head_mode:"100664" ~idx_mode:"100644"
        ~wt_exec:false ~stage:0 ~skip:false ~assume:false ~converted:None
        ~clean_filtered:false ~present_in_head:true ~present_in_idx:true
        ~present_in_wt:true;
      match Random.State.int state 4 with
      | 0 ->
          wt_entries :=
            ( `Assoc [ ("kind", `String "other"); ("path", `String "fifo") ],
              ("fifo", Sinter_changes.Working_tree.Other_kind, None) )
            :: !wt_entries
      | 1 ->
          wt_entries :=
            ( `Assoc
                [ ("kind", `String "nested-git"); ("path", `String "nested") ],
              ( "nested",
                Sinter_changes.Working_tree.Directory
                  (fun () ->
                    Ok
                      [
                        {
                          Sinter_changes.Working_tree.name = ".git";
                          ignored = false;
                          node =
                            Sinter_changes.Working_tree.Directory
                              (fun () -> Ok []);
                        };
                      ]),
                None ) )
            :: !wt_entries
      | 2 ->
          wt_entries :=
            ( `Assoc
                [
                  ("kind", `String "empty-directory"); ("path", `String "empty");
                ],
              ( "empty",
                Sinter_changes.Working_tree.Directory (fun () -> Ok []),
                None ) )
            :: !wt_entries
      | _ ->
          let bad = "\x63\x61\x66\xe9\x2e\x6d\x64" in
          add_reg_entry bad "" "" "x" ~head_mode:"100644" ~idx_mode:"100644"
            ~wt_exec:false ~stage:0 ~skip:false ~assume:false ~converted:None
            ~clean_filtered:false ~present_in_head:false ~present_in_idx:false
            ~present_in_wt:true));
  let head_json, head_model = List.split (List.rev !head_entries) in
  let idx_json, idx_model = List.split (List.rev !index_entries) in
  let wt_json, wt_specs = List.split (List.rev !wt_entries) in
  let submodules = Hashtbl.create 4 in
  let rec build_dir prefix items =
    let groups = Hashtbl.create 8 in
    List.iter
      (fun (parts, node, sub_info) ->
        match parts with
        | [] -> ()
        | [ name ] ->
            (match sub_info with
            | Some info ->
                let full = if prefix = "" then name else prefix ^ "/" ^ name in
                Hashtbl.replace submodules full info
            | None -> ());
            Hashtbl.replace groups name (`Leaf node)
        | dir :: rest ->
            let existing =
              match Hashtbl.find_opt groups dir with
              | Some (`Sub acc) -> acc
              | _ -> []
            in
            Hashtbl.replace groups dir
              (`Sub ((rest, node, sub_info) :: existing)))
      items;
    Sinter_changes.Working_tree.Directory
      (fun () ->
        Ok
          (Hashtbl.fold
             (fun name item acc ->
               let full = if prefix = "" then name else prefix ^ "/" ^ name in
               let node =
                 match item with
                 | `Leaf n -> n
                 | `Sub sub_items -> build_dir full sub_items
               in
               let is_dir =
                 match node with
                 | Sinter_changes.Working_tree.Directory _ -> true
                 | _ -> false
               in
               let is_ign =
                 List.mem full !ignored
                 || (is_dir && List.mem (full ^ "/") !ignored)
               in
               { Sinter_changes.Working_tree.name; ignored = is_ign; node }
               :: acc)
             groups []))
  in
  let root =
    build_dir ""
      (List.map
         (fun (path, node, sub_info) ->
           (String.split_on_char '/' path, node, sub_info))
         wt_specs)
  in
  let submodule path =
    match Hashtbl.find_opt submodules path with
    | Some (commit, dirty) ->
        {
          Sinter_changes.Uncommitted_work.head = (fun () -> Ok (Some commit));
          dirty = (fun () -> Ok dirty);
        }
    | None ->
        {
          Sinter_changes.Uncommitted_work.head = (fun () -> Ok None);
          dirty = (fun () -> Ok false);
        }
  in
  let dirty =
    Result.get_ok
      (Sinter_changes.Uncommitted_work.check ~head:head_model ~index:idx_model
         ~file_mode ~excluded:!excluded ~equal_id:String.equal
         ~same_blob:(fun a b -> Ok (String.equal a b))
         ~submodule ~root)
  in
  let input_members =
    (if unborn then [] else [ ("head", `List head_json) ])
    @ [ ("index", `List idx_json); ("working-tree", `List wt_json) ]
    @ (if !ignored <> [] then
         [ ("ignored", `List (List.map ch_byte_payload_json !ignored)) ]
       else [])
    @ (if !excluded <> [] then
         [
           ( "excluded-untracked-prefixes",
             `List (List.map ch_byte_payload_json !excluded) );
         ]
       else [])
    @ if not file_mode then [ ("file-mode", `Bool false) ] else []
  in
  let members =
    [
      ("form", `String "#uncommitted-work-vector@r1");
      ("group", `String "uncommitted-work");
      ("input", `Assoc input_members);
      ("values", `Assoc [ ("uncommitted-work", `Bool dirty) ]);
    ]
    @
    if !needs_non_utf8 then [ ("needs", `List [ `String "non-utf-8-names" ]) ]
    else []
  in
  `Assoc members

let generate_changes ~count state =
  List.init count (fun index ->
      match index mod 11 with
      | 0 -> ch_branch_names_vector state
      | 1 -> ch_parents_vector state
      | 2 -> ch_ref_commits_vector state
      | 3 -> ch_head_commits_vector state
      | 4 -> ch_default_branch_commits_vector state
      | 5 -> ch_upstreams_vector state
      | 6 -> ch_changes_vector state
      | 7 -> ch_commit_files_vector state
      | 8 -> ch_working_tree_files_vector state
      | 9 -> ch_ignore_files_vector state
      | _ -> ch_uncommitted_work_vector state)

let lc_text bytes =
  match Text.decode bytes with
  | Ok t -> t
  | Error _ -> invalid_arg ("lifecycle generator text: " ^ bytes)

let lc_head =
  match Sinter_findings.Slot_name.of_text (lc_text "head") with
  | Some s -> s
  | None -> invalid_arg "lifecycle generator slot"

let lc_path bytes =
  match Sinter_paths.Path.of_text (lc_text bytes) with
  | Ok p -> p
  | Error _ -> invalid_arg ("lifecycle generator path: " ^ bytes)

let lc_subject bytes =
  match Sinter_findings.Subject.of_text (lc_text bytes) with
  | Ok s -> s
  | Error _ -> invalid_arg ("lifecycle generator subject: " ^ bytes)

let lc_historical members =
  match
    Sinter_plugin_lifecycle.Historical_paths.of_texts (List.map lc_text members)
  with
  | Ok h -> h
  | Error _ -> invalid_arg "lifecycle generator historical-paths"

let lc_hex32 state =
  String.init 32 (fun _ -> hex_digits.[Random.State.int state 16])

let lc_chance state n = Random.State.int state n = 0

let lc_subject_string f =
  Text.encode
    (Sinter_findings.Subject.to_text (Sinter_findings.Finding_parts.subject f))

let lc_kind_string = function
  | Sinter_ontology.Citation.Cites -> "cites"
  | Sinter_ontology.Citation.Satisfies -> "satisfies"
  | Sinter_ontology.Citation.Verifies -> "verifies"
  | Sinter_ontology.Citation.Refines -> "refines"
  | Sinter_ontology.Citation.Supersedes -> "supersedes"

let lc_successors_vector state =
  let n = 1 + Random.State.int state 7 in
  let in_force = Array.init n (fun _ -> Random.State.bool state) in
  let n_edges = Random.State.int state ((2 * n) + 1) in
  let edges =
    List.init n_edges (fun _ ->
        {
          Sinter_plugin_lifecycle.Successors.source = Random.State.int state n;
          cited = Random.State.int state n;
          effective = not (lc_chance state 5);
        })
  in
  let reach = Array.make_matrix n n false in
  List.iter
    (fun (e : Sinter_plugin_lifecycle.Successors.edge) ->
      if e.effective then reach.(e.source).(e.cited) <- true)
    edges;
  for k = 0 to n - 1 do
    for i = 0 to n - 1 do
      for j = 0 to n - 1 do
        if reach.(i).(k) && reach.(k).(j) then reach.(i).(j) <- true
      done
    done
  done;
  List.iter
    (fun (e : Sinter_plugin_lifecycle.Successors.edge) ->
      if e.effective && not reach.(e.cited).(e.cited) then
        in_force.(e.cited) <- false)
    edges;
  let replaced =
    List.filter_map
      (fun (e : Sinter_plugin_lifecycle.Successors.edge) ->
        if e.effective then Some e.cited else None)
      edges
  in
  let target =
    match replaced with
    | _ :: _ when not (lc_chance state 4) ->
        List.nth replaced (Random.State.int state (List.length replaced))
    | _ -> Random.State.int state n
  in
  let graph = Sinter_plugin_lifecycle.Successors.compute ~in_force ~edges in
  let successors = Sinter_plugin_lifecycle.Successors.of_item graph target in
  let items =
    List.init n (fun i ->
        `Assoc
          [
            ("in-force", `Bool in_force.(i));
            ("kind", `String "decision");
            ("name", `String (Printf.sprintf "d%d" (i + 1)));
          ])
  in
  let edges_y =
    List.map
      (fun (e : Sinter_plugin_lifecycle.Successors.edge) ->
        `Assoc
          [
            ("cited", `Int (e.cited + 1));
            ("effective", `Bool e.effective);
            ("source", `Int (e.source + 1));
          ])
      edges
  in
  `Assoc
    [
      ("form", `String "#successors-vector@r1");
      ("group", `String "successors");
      ( "input",
        `Assoc
          [
            ("edges", `List edges_y);
            ("items", `List items);
            ("target", `Int (target + 1));
          ] );
      ( "values",
        `Assoc
          [
            ("successors", `List (List.map (fun i -> `Int (i + 1)) successors));
          ] );
    ]

let lc_retired_paths =
  [|
    "docs/a.md";
    "docs/archive/b.md";
    "docs/archive/live.md";
    "docs/old/c.md";
    "notes/v1.md";
    "src/x.ml";
    "test/t.ml";
  |]

let lc_historical_pool =
  [|
    [];
    [ "docs/archive/**" ];
    [ "docs/archive/**"; "!docs/archive/live.md" ];
    [ "docs/old/"; "notes/*.md" ];
    [ "**" ];
  |]

type lc_template = {
  lt_source : [ `Declared | `Example | `Other ];
  lt_source_in_force : bool;
  lt_kind : Sinter_ontology.Citation.kind;
  lt_fits : bool;
  lt_cited : Sinter_plugin_lifecycle.Retired_findings.cited;
  lt_subject : string option;
}

let lc_template state =
  let source =
    pick state [| `Declared; `Declared; `Example; `Other; `Other |]
  in
  let fits = not (lc_chance state 5) in
  let kind =
    match source with
    | `Example -> Sinter_ontology.Citation.Cites
    | `Declared when fits ->
        pick state
          Sinter_ontology.Citation.
            [| Cites; Cites; Satisfies; Refines; Supersedes |]
    | `Other when fits ->
        pick state
          Sinter_ontology.Citation.[| Cites; Cites; Satisfies; Verifies |]
    | _ ->
        pick state
          Sinter_ontology.Citation.
            [| Cites; Satisfies; Verifies; Refines; Supersedes |]
  in
  let cited =
    match Random.State.int state 5 with
    | 0 -> Sinter_plugin_lifecycle.Retired_findings.Cited_other
    | 1 ->
        Sinter_plugin_lifecycle.Retired_findings.Cited_declared
          { in_force = true; has_successor = false }
    | _ ->
        Sinter_plugin_lifecycle.Retired_findings.Cited_declared
          { in_force = false; has_successor = Random.State.bool state }
  in
  let target =
    match cited with
    | Sinter_plugin_lifecycle.Retired_findings.Cited_other ->
        "ext:" ^ lc_hex32 state
    | _ -> pick state [| "pin:"; "pin:"; "name:" |] ^ lc_hex32 state
  in
  let subject =
    match source with
    | `Declared ->
        Some
          (Printf.sprintf "%s:%s %s %s"
             (pick state [| "req"; "decision"; "design"; "schema" |])
             (lc_hex32 state) (lc_kind_string kind) target)
    | `Example ->
        Some (Printf.sprintf "example:%s cites %s" (lc_hex32 state) target)
    | `Other -> None
  in
  {
    lt_source = source;
    lt_source_in_force = not (lc_chance state 4);
    lt_kind = kind;
    lt_fits = fits;
    lt_cited = cited;
    lt_subject = subject;
  }

let lc_retired_vector state =
  let templates =
    Array.init (1 + Random.State.int state 4) (fun _ -> lc_template state)
  in
  let n_edges = 1 + Random.State.int state 6 in
  let occurrences =
    List.init n_edges (fun index ->
        let t = pick state templates in
        let file = pick state lc_retired_paths in
        let subject =
          match t.lt_subject with
          | Some s -> s
          | None -> Printf.sprintf "%s@L%dC1" file (index + 1)
        in
        (t, file, subject))
  in
  let hist = pick state lc_historical_pool in
  let edges =
    List.map
      (fun (t, file, subject) ->
        let source =
          match t.lt_source with
          | `Declared ->
              Sinter_plugin_lifecycle.Retired_findings.Declared
                { in_force = t.lt_source_in_force }
          | `Example ->
              Sinter_plugin_lifecycle.Retired_findings.Example
                { parent_in_force = t.lt_source_in_force }
          | `Other -> Sinter_plugin_lifecycle.Retired_findings.Other
        in
        {
          Sinter_plugin_lifecycle.Retired_findings.kind = t.lt_kind;
          fits = t.lt_fits;
          source;
          cited = t.lt_cited;
          path = lc_path file;
          subject = lc_subject subject;
          location = None;
        })
      occurrences
  in
  let findings =
    Sinter_plugin_lifecycle.Retired_findings.compute ~tree:lc_head
      ~historical_paths:(lc_historical hist) edges
  in
  let edges_y =
    List.map
      (fun (t, file, subject) ->
        let source_members =
          match t.lt_source with
          | `Declared ->
              [
                ("source-in-force", `Bool t.lt_source_in_force);
                ("source-kind", `String "declared");
              ]
          | `Example ->
              [
                ("source-in-force", `Bool t.lt_source_in_force);
                ("source-kind", `String "example");
              ]
          | `Other -> [ ("source-kind", `String "other") ]
        in
        let cited_members =
          match t.lt_cited with
          | Sinter_plugin_lifecycle.Retired_findings.Cited_other ->
              [ ("cited-kind", `String "external") ]
          | Sinter_plugin_lifecycle.Retired_findings.Cited_declared
              { in_force; has_successor } ->
              [
                ("cited-has-successor", `Bool has_successor);
                ("cited-in-force", `Bool in_force);
                ("cited-kind", `String "declared");
              ]
        in
        `Assoc
          ([
             ("fits", `Bool t.lt_fits);
             ("kind", `String (lc_kind_string t.lt_kind));
             ("path", `String file);
             ("subject", `String subject);
           ]
          @ source_members @ cited_members))
      occurrences
  in
  `Assoc
    [
      ("form", `String "#retired-vector@r1");
      ("group", `String "retired");
      ( "input",
        `Assoc
          [
            ("edges", `List edges_y);
            ("historical-paths", `List (List.map (fun m -> `String m) hist));
          ] );
      ( "values",
        `Assoc
          [
            ( "findings",
              `List
                (List.map
                   (fun f ->
                     `Assoc
                       [
                         ( "ackable",
                           `Bool (Sinter_findings.Finding_parts.ackable f) );
                         ("subject", `String (lc_subject_string f));
                       ])
                   findings) );
          ] );
    ]

let lc_cycle_names = [| "a"; "b"; "c"; "d1"; "d2"; "m"; "x-y"; "z" |]

let lc_cycles_vector state =
  let n = 1 + Random.State.int state 6 in
  let names =
    let pool = Array.copy lc_cycle_names in
    for i = Array.length pool - 1 downto 1 do
      let j = Random.State.int state (i + 1) in
      let tmp = pool.(i) in
      pool.(i) <- pool.(j);
      pool.(j) <- tmp
    done;
    Array.sub pool 0 n
  in
  let use_hist = lc_chance state 3 in
  let hist = if use_hist then [ "docs/old/**" ] else [] in
  let items =
    Array.map
      (fun name ->
        let file =
          (if lc_chance state 3 then "docs/old/" else "docs/") ^ name ^ ".md"
        in
        let line = 1 + Random.State.int state 20 in
        let column = 1 + Random.State.int state 3 in
        (name, file, line, column, "decision:" ^ lc_hex32 state))
      names
  in
  let n_edges = Random.State.int state ((2 * n) + 2) in
  let edges =
    List.init n_edges (fun _ ->
        {
          Sinter_plugin_lifecycle.Cycle_findings.kind =
            (if Random.State.bool state then Sinter_ontology.Citation.Supersedes
             else Sinter_ontology.Citation.Refines);
          fits = not (lc_chance state 5);
          source = Random.State.int state n;
          cited = Random.State.int state n;
        })
  in
  let cycle_items =
    Array.map
      (fun (name, file, line, column, _) ->
        let location =
          match
            Sinter_findings.Location.of_positions (lc_path file)
              ~start:{ Lines.line; column }
              ~after:{ Lines.line; column = column + 1 }
          with
          | Ok l -> l
          | Error _ -> invalid_arg "lifecycle generator location"
        in
        {
          Sinter_plugin_lifecycle.Cycle_findings.name = lc_text name;
          path = lc_path file;
          location = Some location;
        })
      items
  in
  let findings =
    Sinter_plugin_lifecycle.Cycle_findings.compute ~tree:lc_head
      ~historical_paths:(lc_historical hist) cycle_items edges
  in
  let findings_y =
    List.map
      (fun f ->
        match Sinter_findings.Finding_parts.location f with
        | Some l -> (
            match Sinter_findings.Location.start l with
            | Some (p : Lines.position) ->
                `Assoc
                  [
                    ("column", `Int p.column);
                    ("line", `Int p.line);
                    ( "path",
                      `String
                        (Text.encode
                           (Sinter_paths.Path.to_text
                              (Sinter_findings.Location.path l))) );
                    ("subject", `String (lc_subject_string f));
                  ]
            | None -> invalid_arg "lifecycle generator cycle span")
        | None -> invalid_arg "lifecycle generator cycle location")
      findings
  in
  let items_y =
    Array.to_list
      (Array.map
         (fun (name, file, line, column, id) ->
           `Assoc
             [
               ("column", `Int column);
               ("id", `String id);
               ("kind", `String "decision");
               ("line", `Int line);
               ("name", `String name);
               ("path", `String file);
             ])
         items)
  in
  let edges_y =
    List.map
      (fun (e : Sinter_plugin_lifecycle.Cycle_findings.edge) ->
        `Assoc
          [
            ("cited", `Int (e.cited + 1));
            ("fits", `Bool e.fits);
            ("kind", `String (lc_kind_string e.kind));
            ("source", `Int (e.source + 1));
          ])
      edges
  in
  `Assoc
    [
      ("form", `String "#cycles-vector@r1");
      ("group", `String "cycles");
      ( "input",
        `Assoc
          [
            ("edges", `List edges_y);
            ("historical-paths", `List (List.map (fun m -> `String m) hist));
            ("items", `List items_y);
          ] );
      ("values", `Assoc [ ("findings", `List findings_y) ]);
    ]

let lc_deleted_templates =
  [|
    ("decision", "rust-bridge", Some "shared");
    ("decision", "parser", Some "shared");
    ("decision", "x", Some "shared");
    ("decision", "dup", Some "shared");
    ("design", "parser", Some "shared");
    ("design", "billing", Some "shared");
    ("req", "x", Some "shared");
    ("spec", "rust-bridge", Some "shared");
    ("req", "billing#limit", Some "design:billing");
    ("req", "billing#x", Some "design:billing");
    ("req", "parser#rust-bridge", None);
  |]

let lc_deleted_vector state =
  let items () =
    let chosen =
      List.init (Random.State.int state 5) (fun _ ->
          pick state lc_deleted_templates)
    in
    if
      List.exists (fun (_, _, set) -> set = Some "design:billing") chosen
      && not
           (List.exists
              (fun (kind, name, _) -> kind = "design" && name = "billing")
              chosen)
    then chosen @ [ ("design", "billing", Some "shared") ]
    else chosen
  in
  let base = items () in
  let tree = items () in
  let hist = if lc_chance state 4 then [ "**" ] else [] in
  let to_item (kind, name, set) =
    {
      Sinter_plugin_lifecycle.Deleted_decision_findings.kind =
        (match Kind_word.of_string kind with
        | Some k -> k
        | None -> invalid_arg "lifecycle generator kind");
      name = lc_text name;
      in_shared_set = set = Some "shared";
    }
  in
  ignore (lc_historical hist);
  let findings =
    Sinter_plugin_lifecycle.Deleted_decision_findings.compute ~tree:lc_head
      ~base:(List.map to_item base) ~tree_items:(List.map to_item tree)
  in
  let item_y (kind, name, set) =
    `Assoc
      ([ ("kind", `String kind); ("name", `String name) ]
      @ match set with Some s -> [ ("set", `String s) ] | None -> [])
  in
  `Assoc
    [
      ("form", `String "#deleted-decisions-vector@r1");
      ("group", `String "deleted-decisions");
      ( "input",
        `Assoc
          [
            ("base", `List (List.map item_y base));
            ("historical-paths", `List (List.map (fun m -> `String m) hist));
            ("tree", `List (List.map item_y tree));
          ] );
      ( "values",
        `Assoc
          [
            ( "findings",
              `List (List.map (fun f -> `String (lc_subject_string f)) findings)
            );
          ] );
    ]

let generate_lifecycle ~count state =
  List.init count (fun index ->
      match index mod 4 with
      | 0 -> lc_successors_vector state
      | 1 -> lc_retired_vector state
      | 2 -> lc_cycles_vector state
      | _ -> lc_deleted_vector state)

let pv_text s = decode_valid_text s

let pv_path s =
  match Path.of_text (pv_text s) with
  | Ok p -> p
  | Error _ -> invalid_arg ("invalid generated vector path: " ^ s)

let pv_slot =
  match Sinter_findings.Slot_name.of_text (decode_valid_text "head") with
  | Some s -> s
  | None -> invalid_arg "invalid head slot"

let pv_file_payload bytes =
  match Text.decode bytes with
  | Ok _ -> `String bytes
  | Error _ -> `Assoc [ ("hex", `String (hex_of_bytes bytes)) ]

let pv_dedup_files files =
  let seen = Hashtbl.create 8 in
  List.filter
    (fun (p, _) ->
      if Hashtbl.mem seen p then false
      else (
        Hashtbl.add seen p ();
        true))
    files

let pv_vector_line ?(group = "g") ?(input = "x") ?(result = "valid") form =
  canonical_json_line
    (`Assoc
       [
         ("form", `String form);
         ("group", `String group);
         ("input", `String input);
         ("result", `String result);
       ])
  ^ "\n"

let pv_random_vec_bytes state ~allow_invalid ~parts ~labels =
  if allow_invalid && Random.State.int state 3 = 0 then
    match Random.State.int state 6 with
    | 0 -> "\xff\xfe"
    | 1 ->
        "{\"group\":\"g\",\"form\":\"#q@v1\",\"input\":\"x\",\"result\":\"ok\"}\n"
    | 2 ->
        "{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"ok\"}"
    | 3 -> pv_vector_line ~group:"g" "#a@v1" ^ pv_vector_line ~group:"g" "#b@v1"
    | 4 ->
        "{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":null,\"result\":\"ok\"}\n"
    | _ -> "not json\n"
  else
    let n =
      if Random.State.int state 5 = 0 then 0 else 1 + Random.State.int state 4
    in
    let inputs = [| "x"; "y"; "é"; "中"; "𐀀"; "ok" |] in
    String.concat ""
      (List.init n (fun i ->
           let part = pick state parts in
           let label = pick state labels in
           let inp = pick state inputs in
           let grp = Printf.sprintf "g%d" (i + 1) in
           pv_vector_line ~group:grp ~input:inp ("#" ^ part ^ "@" ^ label)))

let pv_extract_items ~namespaces ~readers files =
  let binding =
    match Sinter_identifiers.Binding.make namespaces with
    | Ok b -> b
    | Error _ -> invalid_arg "invalid external-namespaces"
  in
  let file_readers =
    match
      Sinter_documents_extract.File_readers.make
        (List.map
           (fun pats ->
             ( Sinter_documents_extract.File_readers.Markdown,
               List.map pv_text pats ))
           readers)
    with
    | Ok r -> r
    | Error _ -> invalid_arg "invalid file-readers"
  in
  let extractions =
    List.filter_map
      (fun (p_str, bytes) ->
        match
          Sinter_documents_extract.File_extraction.extract
            ~limits:Sinter_markdown_limits.Markdown_limits.default ~binding
            ~readers:file_readers ~path:(pv_path p_str) ~bytes
        with
        | Ok opt -> opt
        | Error _ -> invalid_arg "extraction failed in gen_diff_vectors")
      files
  in
  let analysis =
    match Sinter_documents.Tree.analyze extractions with
    | Ok t -> t
    | Error _ -> invalid_arg "tree analyze failed in gen_diff_vectors"
  in
  let tree_items = Array.of_list (Sinter_documents.Tree.items analysis) in
  Array.map
    (fun (it : Sinter_documents.Tree.declared_item) ->
      {
        Sinter_plugin_vectors.Item.kind = it.kind;
        name = it.name;
        design = Option.map (fun i -> tree_items.(i - 1).name) it.design;
        specification =
          Option.map (fun i -> tree_items.(i - 1).name) it.specification;
        slug_owner = it.slug_owner;
        label = it.label;
        in_force = true;
      })
    tree_items

let pv_make_binding pairs =
  let seen_k = Hashtbl.create 8 in
  let seen_p = Hashtbl.create 8 in
  let clean =
    List.filter
      (fun (k, p) ->
        if Hashtbl.mem seen_k k || Hashtbl.mem seen_p p then false
        else (
          Hashtbl.add seen_k k ();
          Hashtbl.add seen_p p ();
          true))
      pairs
  in
  let binding =
    match
      Sinter_plugin_vectors.Vector_files.make
        (List.map (fun (k, p) -> (pv_text k, pv_text p)) clean)
    with
    | Ok b -> b
    | Error _ -> invalid_arg "invalid generated vector-files binding"
  in
  (clean, binding)

let pv_span_loc_json (loc : Sinter_findings.Location.t) =
  match loc with
  | Sinter_findings.Location.Whole_file _ ->
      invalid_arg "expected span location"
  | Sinter_findings.Location.Span { path; slice = Some { from; to_ }; _ } ->
      `Assoc
        [
          ("path", `String (Text.encode (Path.to_text path)));
          ("span", `Assoc [ ("from", `Int from); ("to", `Int to_) ]);
        ]
  | Sinter_findings.Location.Span { slice = None; _ } ->
      invalid_arg "expected span location with slice"

let pv_files_vector state =
  let namespaces = [ "gh" ] in
  let readers = [ [ "*.md" ] ] in
  let labels = [| "v1"; "v2"; "r1.2-rc+1" |] in
  let parts = [| "q"; "r"; "missing" |] in
  let md_case = Random.State.int state 12 in
  let md_files =
    match md_case with
    | 0 ->
        [
          ( "d.md",
            "# D\n\
             @design d@v1\n\n\
             ## Q\n\
             @schema q@v1\n\
             Shape.\n\n\
             ## R\n\
             @req r@v1\n\
             Req.\n" );
        ]
    | 1 ->
        [
          ( "d.md",
            "# D\n\
             @design d@v1\n\n\
             ## S\n\
             @spec s@v1\n\n\
             ### Q\n\
             @schema q@v1\n\
             Shape.\n" );
        ]
    | 2 ->
        [
          ("s.md", "# S\n@spec s@v1\n\n## Q\n@schema q@v1\nShape.\n");
          ("dec.md", "# Dec\n@decision dec@v1\nChoice.\n");
        ]
    | 3 ->
        [
          ("a.md", "# D1\n@design d@v1\n\n## S\n@spec s@v1\n");
          ("b.md", "# D2\n@design d@v1\n");
        ]
    | 4 -> [ ("d.md", "# D\n@design d@v1\n") ]
    | 5 ->
        [
          ( "s.md",
            "# S1\n\
             @spec s1@v1\n\n\
             ## S2\n\
             @spec s2@v1\n\n\
             ### Q\n\
             @schema q@v1\n\
             S.\n" );
        ]
    | 6 ->
        [
          ( "d.md",
            "# D\n@design d@v1\n\n## AB\n@spec a/b@v1\n\n## S\n@spec s@v1\n" );
        ]
    | 7 -> [ ("g.md", "# G\n@spec ghost#s1@v1\n\n## S2\n@spec s2@v1\n") ]
    | 8 ->
        [
          ( "d.md",
            "# D\n@design d@v1\n\n## S\n@spec s@v1\n\n## S again\n@spec s@v1\n"
          );
        ]
    | 9 ->
        [
          ( "d.md",
            "# D\n@design d@v1\n\n## S\n@spec s@v1\n\n## R\n@req s@v1\nR.\n" );
        ]
    | 10 ->
        [
          ( "o.md",
            "# OD\n\
             @design org/d@v1\n\n\
             ## S\n\
             @spec s@v1\n\n\
             ### Q\n\
             @schema q@v1\n\
             S.\n" );
        ]
    | _ ->
        [
          ( "d.md",
            "# D\n\
             @design d@v1\n\n\
             ## S1\n\
             @spec s1@v1\n\n\
             ### Q\n\
             @schema q@v1\n\
             S.\n" );
          ("s.md", "# Top\n@spec top@v1\n");
        ]
  in
  let extra_files = ref [] in
  let add_file p b = extra_files := (p, b) :: !extra_files in
  let candidate_pairs = ref [] in
  let add_pair k p = candidate_pairs := (k, p) :: !candidate_pairs in
  (match md_case with
  | 5 | 7 -> add_pair "s2" "docs/inner.test-vectors.jsonl"
  | 6 -> add_pair "a/b" "docs/inner.test-vectors.jsonl"
  | _ -> ());
  if md_case >= 5 && md_case <= 7 then
    add_file "docs/inner.test-vectors.jsonl" (pv_vector_line "#q@v1");
  let n_pairs = Random.State.int state 4 in
  let target_pool =
    [|
      "d";
      "d#s";
      "d#s1";
      "s";
      "top";
      "dec";
      "d#q";
      "ghost";
      "s1";
      "s2";
      "a/b";
      "ghost#s1";
      "org/d";
      "org/d#s";
    |]
  in
  let path_pool =
    [|
      "d.test-vectors.jsonl";
      "d.s.test-vectors.jsonl";
      "s.test-vectors.jsonl";
      "docs/missing.test-vectors.jsonl";
      "ghost.test-vectors.jsonl";
      "docs/v.test-vectors.jsonl";
      "docs/.sinter/inner.test-vectors.jsonl";
      "solo.test-vectors.jsonl";
    |]
  in
  for _ = 1 to n_pairs do
    let k = pick state target_pool in
    let p = pick state path_pool in
    add_pair k p;
    if Random.State.int state 4 <> 0 then
      add_file p (pv_random_vec_bytes state ~allow_invalid:true ~parts ~labels)
  done;
  if Random.State.bool state then
    add_file "docs/orphan.test-vectors.jsonl" (pv_vector_line "#q@v1");
  if Random.State.int state 3 = 0 then
    add_file ".sinter/ignored.test-vectors.jsonl" (pv_vector_line "#q@v1");
  if Random.State.int state 3 = 0 then
    add_file ".sinter/local/ignored2.test-vectors.jsonl"
      (pv_vector_line "#q@v1");
  if Random.State.int state 3 = 0 then
    add_file ".sinter-extra/extra.test-vectors.jsonl" (pv_vector_line "#q@v1");
  if Random.State.int state 3 = 0 then
    add_file "docs/notes.jsonl" (pv_vector_line "#q@v1");
  if Random.State.int state 3 = 0 then
    add_file "docs/.sinter/orphan.test-vectors.jsonl" (pv_vector_line "#q@v1");
  if Random.State.int state 3 = 0 then
    add_file "lone.test-vectors.jsonl" (pv_vector_line "#q@v1");
  let files = pv_dedup_files (md_files @ List.rev !extra_files) in
  let unbound = Random.State.int state 5 = 0 in
  let vf_pairs_opt, binding =
    if unbound then (None, Sinter_plugin_vectors.Vector_files.empty)
    else
      let clean, b = pv_make_binding (List.rev !candidate_pairs) in
      (Some clean, b)
  in
  let items = pv_extract_items ~namespaces ~readers files in
  let paths = List.map (fun (p, _) -> pv_path p) files in
  let owners = Sinter_plugin_vectors.Bindings.owners items binding ~paths in
  let owner_files =
    List.map
      (fun (idx, path) ->
        let p_str = Text.encode (Path.to_text path) in
        let bytes = List.assoc_opt p_str files in
        (idx, Sinter_plugin_vectors.Vector_file.read path bytes))
      owners
  in
  let bound_y =
    `List
      (List.map
         (fun (idx, (vf : Sinter_plugin_vectors.Vector_file.t)) ->
           let base =
             [
               ("owner", `String (Text.encode items.(idx).name));
               ("path", `String (Text.encode (Path.to_text vf.path)));
             ]
           in
           let content =
             match vf.content with
             | Sinter_plugin_vectors.Vector_file.Vector_set { lines; _ } ->
                 [ ("lines", `Int lines); ("valid-set", `Bool true) ]
             | Sinter_plugin_vectors.Vector_file.Not_a_vector_set ->
                 [ ("valid-set", `Bool false) ]
           in
           `Assoc (base @ content))
         owner_files)
  in
  let findings =
    Sinter_plugin_vectors.Bindings.findings ~tree:pv_slot items binding ~paths
      ~files:(List.map snd owner_files)
  in
  let findings_y =
    `List
      (List.map
         (fun f ->
           let path_field =
             match Sinter_findings.Finding_parts.location f with
             | None -> []
             | Some (Sinter_findings.Location.Whole_file p) ->
                 [ ("path", `String (Text.encode (Path.to_text p))) ]
             | Some (Sinter_findings.Location.Span _) ->
                 invalid_arg "unexpected span on file finding"
           in
           `Assoc
             ([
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
             @ path_field))
         findings)
  in
  let input_members =
    [
      ("external-namespaces", `List (List.map (fun s -> `String s) namespaces));
      ( "file-readers",
        `List
          (List.map
             (fun pats -> `List (List.map (fun s -> `String s) pats))
             readers) );
      ("files", `Assoc (List.map (fun (p, b) -> (p, pv_file_payload b)) files));
    ]
    @
    match vf_pairs_opt with
    | None -> []
    | Some pairs ->
        [
          ( "vector-files",
            `List
              (List.map (fun (k, p) -> `List [ `String k; `String p ]) pairs) );
        ]
  in
  `Assoc
    [
      ("form", `String "#vector-files-vector@r1");
      ("group", `String "files");
      ("input", `Assoc input_members);
      ("values", `Assoc [ ("bound", bound_y); ("findings", findings_y) ]);
    ]

let pv_form_pins_vector state =
  let namespaces = [ "gh" ] in
  let readers = [ [ "*.md" ] ] in
  let labels = [| "v1"; "v2"; "r1.2-rc+1"; "r1.0-rc+0" |] in
  let parts = [| "ok"; "old"; "r"; "t"; "dup"; "missing"; "q" |] in
  let md_files, targets =
    match Random.State.int state 5 with
    | 0 ->
        ( [
            ( "d.md",
              "# D\n\
               @design d@v1\n\n\
               ## Ok\n\
               @schema ok@v1\n\
               One.\n\n\
               ## Old\n\
               @schema old@v2\n\
               Two.\n\n\
               ## R\n\
               @req r@v2\n\
               Req.\n\n\
               ## T\n\
               @term t\n\
               Term.\n" );
          ],
          [ ("d", "d.test-vectors.jsonl") ] )
    | 1 ->
        ( [
            ( "d.md",
              "# D\n\
               @design d@v1\n\n\
               ## S1\n\
               @spec s1@v1\n\n\
               ### Q\n\
               @schema q@r1.2-rc+1\n\
               Shape.\n\n\
               ## S2\n\
               @spec s2@v1\n" );
          ],
          [
            ("d", "d.test-vectors.jsonl");
            ("d#s1", "d.s1.test-vectors.jsonl");
            ("d#s2", "d.s2.test-vectors.jsonl");
          ] )
    | 2 ->
        ( [
            ( "s.md",
              "# S\n\
               @spec s@v1\n\n\
               ## Q\n\
               @schema q@v1\n\
               Shape.\n\n\
               ## R\n\
               @req r@v1\n\
               Req.\n" );
          ],
          [ ("s", "s.test-vectors.jsonl") ] )
    | 3 ->
        ( [
            ( "d.md",
              "# D\n\
               @design d@v1\n\n\
               ## Dup1\n\
               @schema dup@v1\n\
               A.\n\n\
               ## Dup2\n\
               @schema dup@v1\n\
               B.\n\n\
               ## Ok\n\
               @schema ok@v2\n\
               C.\n" );
          ],
          [ ("d", "d.test-vectors.jsonl") ] )
    | _ ->
        ( [ ("d.md", "# D\n@design d@v1\n\n## Q\n@schema q@v2\nShape.\n") ],
          [ ("d", "d.test-vectors.jsonl") ] )
  in
  let vec_files =
    List.map
      (fun (_, p) ->
        (p, pv_random_vec_bytes state ~allow_invalid:true ~parts ~labels))
      targets
  in
  let files = pv_dedup_files (md_files @ vec_files) in
  let unbound = Random.State.int state 6 = 0 in
  let vf_pairs_opt, binding =
    if unbound then (None, Sinter_plugin_vectors.Vector_files.empty)
    else
      let clean, b = pv_make_binding targets in
      (Some clean, b)
  in
  let items = pv_extract_items ~namespaces ~readers files in
  let paths = List.map (fun (p, _) -> pv_path p) files in
  let owners = Sinter_plugin_vectors.Bindings.owners items binding ~paths in
  let owner_files =
    List.map
      (fun (idx, path) ->
        let p_str = Text.encode (Path.to_text path) in
        ( idx,
          Sinter_plugin_vectors.Vector_file.read path
            (List.assoc_opt p_str files) ))
      owners
  in
  let pins = Sinter_plugin_vectors.Form_pins.resolve items owner_files in
  let findings =
    Sinter_plugin_vectors.Form_pins.findings ~tree:pv_slot items pins
  in
  let findings_y =
    `List
      (List.map
         (fun f ->
           let loc =
             match Sinter_findings.Finding_parts.location f with
             | Some l -> pv_span_loc_json l
             | None -> invalid_arg "form-pin finding missing location"
           in
           `Assoc
             [
               ( "class",
                 `String
                   (Text.encode
                      (Sinter_findings.Class_slug.to_text
                         (Sinter_findings.Finding_parts.class_slug f))) );
               ("location", loc);
               ( "subject",
                 `String
                   (Text.encode
                      (Sinter_findings.Subject.to_text
                         (Sinter_findings.Finding_parts.subject f))) );
             ])
         findings)
  in
  let input_members =
    [
      ("external-namespaces", `List (List.map (fun s -> `String s) namespaces));
      ( "file-readers",
        `List
          (List.map
             (fun pats -> `List (List.map (fun s -> `String s) pats))
             readers) );
      ("files", `Assoc (List.map (fun (p, b) -> (p, pv_file_payload b)) files));
    ]
    @
    match vf_pairs_opt with
    | None -> []
    | Some pairs ->
        [
          ( "vector-files",
            `List
              (List.map (fun (k, p) -> `List [ `String k; `String p ]) pairs) );
        ]
  in
  `Assoc
    [
      ("form", `String "#form-pins-vector@r1");
      ("group", `String "form-pins");
      ("input", `Assoc input_members);
      ("values", `Assoc [ ("findings", findings_y) ]);
    ]

let pv_item_json (it : Sinter_plugin_vectors.Item.t) =
  `Assoc
    ([
       ("in-force", `Bool it.in_force);
       ("kind", `String (Sinter_identifiers.Kind_word.to_string it.kind));
       ("name", `String (Text.encode it.name));
     ]
    @ (match it.design with
      | Some d -> [ ("design", `String (Text.encode d)) ]
      | None -> [])
    @
    match it.specification with
    | Some s -> [ ("spec", `String (Text.encode s)) ]
    | None -> [])

let pv_mk_item ?design ?spec ~in_force kind name =
  {
    Sinter_plugin_vectors.Item.kind;
    name = pv_text name;
    design = Option.map pv_text design;
    specification = Option.map pv_text spec;
    slug_owner =
      (match kind with
      | Sinter_identifiers.Kind_word.Design -> true
      | Sinter_identifiers.Kind_word.Spec ->
          Option.is_none design && Sinter_identifiers.Slug_form.is_slug name
      | _ -> false);
    label = None;
    in_force;
  }

let pv_retired_forms_vector state =
  let d_live = Random.State.int state 4 <> 0 in
  let s1_live = d_live && Random.State.int state 3 <> 0 in
  let s2_live = d_live && Random.State.int state 3 <> 0 in
  let q1_live = s1_live && Random.State.bool state in
  let q2_live = d_live && Random.State.bool state in
  let r_live = d_live && Random.State.bool state in
  let top_live = Random.State.int state 3 <> 0 in
  let top_q_live = top_live && Random.State.bool state in
  let items_list, targets =
    match Random.State.int state 3 with
    | 0 ->
        ( [
            pv_mk_item ~in_force:d_live Kind_word.Design "d";
            pv_mk_item ~design:"d" ~in_force:s1_live Kind_word.Spec "d#s1";
            pv_mk_item ~design:"d" ~in_force:s2_live Kind_word.Spec "d#s2";
            pv_mk_item ~design:"d" ~spec:"d#s1" ~in_force:q1_live
              Kind_word.Schema "d#q1";
            pv_mk_item ~design:"d" ~in_force:q2_live Kind_word.Schema "d#q2";
            pv_mk_item ~design:"d" ~in_force:r_live Kind_word.Req "d#r";
          ],
          [
            ( "d",
              pick state
                [|
                  "docs/d.test-vectors.jsonl";
                  "archive/d.test-vectors.jsonl";
                  "archive/live.test-vectors.jsonl";
                |] );
            ("d#s1", "docs/d.s1.test-vectors.jsonl");
            ("d#s2", "docs/d.s2.test-vectors.jsonl");
          ] )
    | 1 ->
        ( [
            pv_mk_item ~in_force:top_live Kind_word.Spec "s";
            pv_mk_item ~spec:"s" ~in_force:top_q_live Kind_word.Schema "s#q1";
            pv_mk_item ~spec:"s" ~in_force:false Kind_word.Req "s#r";
          ],
          [
            ( "s",
              pick state
                [|
                  "docs/s.test-vectors.jsonl";
                  "archive/live.test-vectors.jsonl";
                  "archive/old.test-vectors.jsonl";
                |] );
          ] )
    | _ ->
        ( [
            pv_mk_item ~in_force:d_live Kind_word.Design "d";
            pv_mk_item ~design:"d" ~in_force:q2_live Kind_word.Schema "d#q1";
          ],
          [
            ( "d",
              pick state
                [|
                  "docs/d.test-vectors.jsonl"; "archive/d.test-vectors.jsonl";
                |] );
          ] )
  in
  let items = Array.of_list items_list in
  let parts = [| "q1"; "q2"; "r"; "missing" |] in
  let labels = [| "v1"; "v2" |] in
  let files =
    pv_dedup_files
      (List.map
         (fun (_, p) ->
           (p, pv_random_vec_bytes state ~allow_invalid:true ~parts ~labels))
         targets)
  in
  let unbound = Random.State.int state 6 = 0 in
  let vf_pairs_opt, binding =
    if unbound then (None, Sinter_plugin_vectors.Vector_files.empty)
    else
      let clean, b = pv_make_binding targets in
      (Some clean, b)
  in
  let hist_opt =
    match Random.State.int state 4 with
    | 0 -> None
    | 1 -> Some [ "archive/**" ]
    | 2 -> Some [ "archive/**"; "!archive/live.test-vectors.jsonl" ]
    | _ -> Some [ "docs/**" ]
  in
  let hist_valid =
    Option.map
      (fun pats ->
        let ps =
          match Path_set.of_texts (List.map pv_text pats) with
          | Ok s -> s
          | Error _ -> invalid_arg "invalid generated historical-paths"
        in
        match Path_set.validate ps with
        | Ok v -> v
        | Error _ -> invalid_arg "invalid generated historical-paths set")
      hist_opt
  in
  let paths = List.map (fun (p, _) -> pv_path p) files in
  let owners = Sinter_plugin_vectors.Bindings.owners items binding ~paths in
  let owner_files =
    List.map
      (fun (idx, path) ->
        let p_str = Text.encode (Path.to_text path) in
        ( idx,
          Sinter_plugin_vectors.Vector_file.read path
            (List.assoc_opt p_str files) ))
      owners
  in
  let pins = Sinter_plugin_vectors.Form_pins.resolve items owner_files in
  let findings =
    Sinter_plugin_vectors.Form_pins.retired_findings ~tree:pv_slot items
      ~historical:(Sinter_plugin_vectors.Form_pins.historical hist_valid)
      pins
  in
  let findings_y =
    `List
      (List.map
         (fun f ->
           let loc =
             match Sinter_findings.Finding_parts.location f with
             | Some l -> pv_span_loc_json l
             | None -> invalid_arg "retired-form finding missing location"
           in
           `Assoc
             [
               ("ackable", `Bool (Sinter_findings.Finding_parts.ackable f));
               ("location", loc);
               ( "subject",
                 `String
                   (Text.encode
                      (Sinter_findings.Subject.to_text
                         (Sinter_findings.Finding_parts.subject f))) );
             ])
         findings)
  in
  let input_members =
    [
      ("files", `Assoc (List.map (fun (p, b) -> (p, pv_file_payload b)) files));
      ("items", `List (List.map pv_item_json items_list));
    ]
    @ (match vf_pairs_opt with
      | None -> []
      | Some pairs ->
          [
            ( "vector-files",
              `List
                (List.map (fun (k, p) -> `List [ `String k; `String p ]) pairs)
            );
          ])
    @
    match hist_opt with
    | None -> []
    | Some pats ->
        [ ("historical-paths", `List (List.map (fun s -> `String s) pats)) ]
  in
  `Assoc
    [
      ("form", `String "#retired-forms-vector@r1");
      ("group", `String "retired-forms");
      ("input", `Assoc input_members);
      ("values", `Assoc [ ("findings", findings_y) ]);
    ]

let pv_coverage_vector state =
  let has_evidence = Random.State.int state 5 <> 0 in
  let q1_live = Random.State.int state 4 <> 0 in
  let q2_live = Random.State.int state 4 <> 0 in
  let items_list, targets =
    match Random.State.int state 3 with
    | 0 ->
        ( [
            pv_mk_item ~in_force:true Kind_word.Design "d";
            pv_mk_item ~design:"d" ~in_force:true Kind_word.Spec "d#s";
            pv_mk_item ~design:"d" ~spec:"d#s" ~in_force:q1_live
              Kind_word.Schema "d#q1";
            pv_mk_item ~design:"d" ~in_force:q2_live Kind_word.Schema "d#q2";
            pv_mk_item ~design:"d" ~in_force:true Kind_word.Req "d#r";
          ],
          [
            ("d", "docs/d.test-vectors.jsonl");
            ("d#s", "docs/d.s.test-vectors.jsonl");
          ] )
    | 1 ->
        ( [
            pv_mk_item ~in_force:true Kind_word.Spec "s";
            pv_mk_item ~spec:"s" ~in_force:q1_live Kind_word.Schema "s#q1";
            pv_mk_item ~spec:"s" ~in_force:q2_live Kind_word.Schema "s#q2";
          ],
          [ ("s", "docs/s.test-vectors.jsonl") ] )
    | _ ->
        ( [
            pv_mk_item ~in_force:true Kind_word.Design "d";
            pv_mk_item ~design:"d" ~in_force:q1_live Kind_word.Schema "d#q1";
          ],
          [ ("d", "docs/d.test-vectors.jsonl") ] )
  in
  let items = Array.of_list items_list in
  let parts = [| "q1"; "q2"; "r"; "missing" |] in
  let labels = [| "v1"; "v2" |] in
  let files =
    pv_dedup_files
      (List.map
         (fun (_, p) ->
           (p, pv_random_vec_bytes state ~allow_invalid:true ~parts ~labels))
         targets)
  in
  let unbound = Random.State.int state 6 = 0 in
  let vf_pairs_opt, binding =
    if unbound then (None, Sinter_plugin_vectors.Vector_files.empty)
    else
      let clean, b = pv_make_binding targets in
      (Some clean, b)
  in
  let n_tests = Random.State.int state 5 in
  let outcomes =
    Array.init n_tests (fun _ ->
        match Random.State.int state 4 with
        | 0 -> Some Sinter_plugin_vectors.Coverage.Passed
        | 1 -> Some Sinter_plugin_vectors.Coverage.Failed
        | 2 -> Some Sinter_plugin_vectors.Coverage.Not_run
        | _ -> None)
  in
  let tests_y =
    `List
      (Array.to_list
         (Array.map
            (function
              | None -> `Assoc []
              | Some Sinter_plugin_vectors.Coverage.Passed ->
                  `Assoc [ ("outcome", `String "passed") ]
              | Some Sinter_plugin_vectors.Coverage.Failed ->
                  `Assoc [ ("outcome", `String "failed") ]
              | Some Sinter_plugin_vectors.Coverage.Not_run ->
                  `Assoc [ ("outcome", `String "not run") ])
            outcomes))
  in
  let schema_indices =
    Array.of_list
      (List.filter_map
         (fun (i, (it : Sinter_plugin_vectors.Item.t)) ->
           if it.kind = Kind_word.Schema then Some i else None)
         (List.mapi (fun i it -> (i, it)) items_list))
  in
  let n_edges = if n_tests = 0 then 0 else Random.State.int state 6 in
  let verifies =
    List.init n_edges (fun _ ->
        let cited =
          if Array.length schema_indices > 0 && Random.State.int state 4 <> 0
          then pick state schema_indices
          else Random.State.int state (Array.length items)
        in
        {
          Sinter_plugin_vectors.Coverage.source = Random.State.int state n_tests;
          cited;
          fits = Random.State.int state 4 <> 0;
        })
  in
  let verifies_y =
    `List
      (List.map
         (fun (e : Sinter_plugin_vectors.Coverage.verifies) ->
           `Assoc
             [
               ("cited", `Int e.cited);
               ("fits", `Bool e.fits);
               ("source", `Int e.source);
             ])
         verifies)
  in
  let paths = List.map (fun (p, _) -> pv_path p) files in
  let owners = Sinter_plugin_vectors.Bindings.owners items binding ~paths in
  let owner_files =
    List.map
      (fun (idx, path) ->
        let p_str = Text.encode (Path.to_text path) in
        ( idx,
          Sinter_plugin_vectors.Vector_file.read path
            (List.assoc_opt p_str files) ))
      owners
  in
  let pins = Sinter_plugin_vectors.Form_pins.resolve items owner_files in
  let findings =
    Sinter_plugin_vectors.Coverage.findings ~tree:pv_slot ~has_evidence items
      pins ~outcomes verifies
  in
  let findings_y =
    `List
      (List.map
         (fun f ->
           let path_field =
             match Sinter_findings.Finding_parts.location f with
             | None -> []
             | Some (Sinter_findings.Location.Whole_file p) ->
                 [ ("path", `String (Text.encode (Path.to_text p))) ]
             | Some (Sinter_findings.Location.Span _) ->
                 invalid_arg "unexpected span on coverage finding"
           in
           `Assoc
             (( "subject",
                `String
                  (Text.encode
                     (Sinter_findings.Subject.to_text
                        (Sinter_findings.Finding_parts.subject f))) )
             :: path_field))
         findings)
  in
  let input_members =
    [
      ("evidence", `Bool has_evidence);
      ("files", `Assoc (List.map (fun (p, b) -> (p, pv_file_payload b)) files));
      ("items", `List (List.map pv_item_json items_list));
      ("tests", tests_y);
      ("verifies", verifies_y);
    ]
    @
    match vf_pairs_opt with
    | None -> []
    | Some pairs ->
        [
          ( "vector-files",
            `List
              (List.map (fun (k, p) -> `List [ `String k; `String p ]) pairs) );
        ]
  in
  `Assoc
    [
      ("form", `String "#coverage-vector@r1");
      ("group", `String "coverage");
      ("input", `Assoc input_members);
      ("values", `Assoc [ ("findings", findings_y) ]);
    ]

let generate_vectors ~count state =
  List.init count (fun index ->
      match index mod 4 with
      | 0 -> pv_files_vector state
      | 1 -> pv_form_pins_vector state
      | 2 -> pv_retired_forms_vector state
      | _ -> pv_coverage_vector state)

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
    { name = "dataflow"; generate = generate_dataflow };
    { name = "approval"; generate = generate_approval };
    { name = "documents"; generate = generate_documents };
    { name = "revisions"; generate = generate_revisions };
    { name = "junit"; generate = generate_junit };
    { name = "changes"; generate = generate_changes };
    { name = "lifecycle"; generate = generate_lifecycle };
    { name = "vectors"; generate = generate_vectors };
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
