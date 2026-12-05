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

let designs : design list =
  [
    { name = "text"; generate = generate_text };
    { name = "xml"; generate = generate_xml };
    { name = "files"; generate = generate_files };
    { name = "identifiers"; generate = generate_identifiers };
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
