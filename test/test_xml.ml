(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module X = Sinter_xml
module Gen = QCheck2.Gen

let utf8_bom = "\xEF\xBB\xBF"
let utf16be_bom = "\xFE\xFF"
let utf16le_bom = "\xFF\xFE"

let utf8_of_codepoint cp =
  let buf = Buffer.create 4 in
  Buffer.add_utf_8_uchar buf (Uchar.of_int cp);
  Buffer.contents buf

let utf16_units_of_codepoint cp =
  if cp <= 0xFFFF then [ cp ]
  else
    let v = cp - 0x10000 in
    [ 0xD800 + (v lsr 10); 0xDC00 + (v land 0x3FF) ]

let utf16be_raw units =
  let buf = Buffer.create (2 * List.length units) in
  List.iter
    (fun u ->
      Buffer.add_char buf (Char.chr ((u lsr 8) land 0xFF));
      Buffer.add_char buf (Char.chr (u land 0xFF)))
    units;
  Buffer.contents buf

let utf16le_raw units =
  let buf = Buffer.create (2 * List.length units) in
  List.iter
    (fun u ->
      Buffer.add_char buf (Char.chr (u land 0xFF));
      Buffer.add_char buf (Char.chr ((u lsr 8) land 0xFF)))
    units;
  Buffer.contents buf

let utf16be_of_codepoints cps =
  utf16be_bom ^ utf16be_raw (List.concat_map utf16_units_of_codepoint cps)

let utf16le_of_codepoints cps =
  utf16le_bom ^ utf16le_raw (List.concat_map utf16_units_of_codepoint cps)

let codepoints_of_utf8 s =
  let n = String.length s in
  let rec loop i acc =
    if i >= n then List.rev acc
    else
      let d = String.get_utf_8_uchar s i in
      let cp = Uchar.to_int (Uchar.utf_decode_uchar d) in
      loop (i + Uchar.utf_decode_length d) (cp :: acc)
  in
  loop 0 []

let utf16be_of_utf8 s = utf16be_of_codepoints (codepoints_of_utf8 s)
let utf16le_of_utf8 s = utf16le_of_codepoints (codepoints_of_utf8 s)

let hex_nibble = function
  | '0' .. '9' as c -> Char.code c - Char.code '0'
  | 'a' .. 'f' as c -> 10 + Char.code c - Char.code 'a'
  | 'A' .. 'F' as c -> 10 + Char.code c - Char.code 'A'
  | c -> Alcotest.failf "invalid hex digit %C" c

let decode_hex s =
  let n = String.length s in
  if n mod 2 <> 0 then Alcotest.failf "odd hex length %d" n;
  String.init (n / 2) (fun i ->
      Char.chr ((hex_nibble s.[2 * i] lsl 4) lor hex_nibble s.[(2 * i) + 1]))

let error_name = function
  | X.Not_decodable -> "Not_decodable"
  | X.Not_a_character -> "Not_a_character"
  | X.Encoding_declaration -> "Encoding_declaration"
  | X.Document_type_declaration -> "Document_type_declaration"
  | X.Undeclared_entity -> "Undeclared_entity"
  | X.End_tag_mismatch -> "End_tag_mismatch"
  | X.Duplicate_attribute -> "Duplicate_attribute"
  | X.Syntax -> "Syntax"

let limit_name = function X.Depth -> "Depth"
let pp_error fmt e = Format.pp_print_string fmt (error_name e)

let pp_failure fmt = function
  | X.Invalid { error; offset } ->
      Format.fprintf fmt "Invalid(%s at %d)" (error_name error) offset
  | X.Limit_reached { limit; offset } ->
      Format.fprintf fmt "Limit_reached(%s at %d)" (limit_name limit) offset

let rec pp_element fmt (e : X.element) =
  Format.fprintf fmt "<%s" e.name;
  List.iter (fun (k, v) -> Format.fprintf fmt " %s=%S" k v) e.attributes;
  match e.children with
  | [] -> Format.pp_print_string fmt "/>"
  | children ->
      Format.pp_print_string fmt ">";
      List.iter (pp_node fmt) children;
      Format.fprintf fmt "</%s>" e.name

and pp_node fmt = function
  | X.Element e -> pp_element fmt e
  | X.Text s -> Format.fprintf fmt "Text(%S)" s

let error_testable = Alcotest.testable pp_error ( = )
let failure_testable = Alcotest.testable pp_failure ( = )
let element_testable = Alcotest.testable pp_element ( = )
let result_testable = Alcotest.result element_testable failure_testable

let el ?(attributes = []) ?(children = []) name : X.element =
  { X.name; attributes; children }

let expect_ok ?max_depth label expected bytes =
  Alcotest.check result_testable label (Ok expected) (X.read ?max_depth bytes)

let expect_invalid ?max_depth label ~error ~offset bytes =
  Alcotest.check result_testable label
    (Error (X.Invalid { error; offset }))
    (X.read ?max_depth bytes)

let expect_invalid_kind ?max_depth label ~error bytes =
  match X.read ?max_depth bytes with
  | Error (X.Invalid { error = got; offset }) ->
      Alcotest.check error_testable (label ^ " error") error got;
      Alcotest.(check bool)
        (label ^ " offset in bounds")
        true
        (offset >= 0 && offset <= String.length bytes)
  | Ok e ->
      Alcotest.failf "%s: expected Invalid(%s), got Ok %a" label
        (error_name error) pp_element e
  | Error (X.Limit_reached _ as f) ->
      Alcotest.failf "%s: expected Invalid(%s), got %a" label (error_name error)
        pp_failure f

let expect_limit ?max_depth label ~offset bytes =
  Alcotest.check result_testable label
    (Error (X.Limit_reached { limit = X.Depth; offset }))
    (X.read ?max_depth bytes)

let prolog_valid_declarations () =
  let cases =
    [
      ("version 1.0", "<?xml version=\"1.0\"?><a/>");
      ("version 1.1", "<?xml version=\"1.1\"?><a/>");
      ("version 1.9", "<?xml version=\"1.9\"?><a/>");
      ("version 1.00", "<?xml version=\"1.00\"?><a/>");
      ("version 1.1234567890", "<?xml version=\"1.1234567890\"?><a/>");
      ( "single quotes",
        "<?xml version='1.0' encoding='UTF-8' standalone='yes'?><a/>" );
      ( "mixed quotes",
        "<?xml version=\"1.0\" encoding='utf-8' standalone=\"no\"?><a/>" );
      ("encoding Utf-8", "<?xml version=\"1.0\" encoding=\"Utf-8\"?><a/>");
      ("encoding uTf-8", "<?xml version=\"1.0\" encoding=\"uTf-8\"?><a/>");
      ( "utf-8 BOM + UTF-8",
        utf8_bom ^ "<?xml version=\"1.0\" encoding=\"UTF-8\"?><a/>" );
      ( "utf-8 BOM + utf-8",
        utf8_bom ^ "<?xml version=\"1.0\" encoding=\"utf-8\"?><a/>" );
      ("standalone yes", "<?xml version=\"1.0\" standalone=\"yes\"?><a/>");
      ("standalone no", "<?xml version=\"1.0\" standalone='no'?><a/>");
      ( "whitespace around eq and before close",
        "<?xml\tversion = \"1.0\"\r\n\
         encoding\n\
         =\t'UTF-8'\rstandalone = 'no' \t\r\n\
         ?><a/>" );
      ( "utf-16be UTF-16",
        utf16be_of_utf8 "<?xml version=\"1.0\" encoding=\"UTF-16\"?><a/>" );
      ( "utf-16le utf-16",
        utf16le_of_utf8
          "<?xml version='1.0' encoding='utf-16' standalone='yes'?><a/>" );
      ( "utf-16be Utf-16",
        utf16be_of_utf8 "<?xml version=\"1.0\" encoding=\"Utf-16\"?><a/>" );
      ( "utf-16le without encoding decl",
        utf16le_of_utf8 "<?xml version=\"1.0\"?><a/>" );
    ]
  in
  List.iter (fun (label, bytes) -> expect_ok label (el "a") bytes) cases

let prolog_invalid_declarations () =
  let syntax_cases =
    [
      ("missing version", "<?xml?><a/>");
      ("encoding without version", "<?xml encoding=\"UTF-8\"?><a/>");
      ("standalone without version", "<?xml standalone=\"yes\"?><a/>");
      ("version 2.0", "<?xml version=\"2.0\"?><a/>");
      ("version 0.9", "<?xml version=\"0.9\"?><a/>");
      ("version 1.", "<?xml version=\"1.\"?><a/>");
      ("version 1", "<?xml version=\"1\"?><a/>");
      ("version 1.0.0", "<?xml version=\"1.0.0\"?><a/>");
      ("version 1.0a", "<?xml version=\"1.0a\"?><a/>");
      ("version empty", "<?xml version=\"\"?><a/>");
      ("version leading space", "<?xml version=\" 1.0\"?><a/>");
      ("version trailing space", "<?xml version=\"1.0 \"?><a/>");
      ( "wrong order encoding before version",
        "<?xml encoding=\"UTF-8\" version=\"1.0\"?><a/>" );
      ( "wrong order standalone before encoding",
        "<?xml version=\"1.0\" standalone=\"yes\" encoding=\"UTF-8\"?><a/>" );
      ("duplicate version", "<?xml version=\"1.0\" version=\"1.0\"?><a/>");
      ( "duplicate encoding",
        "<?xml version=\"1.0\" encoding=\"UTF-8\" encoding=\"UTF-8\"?><a/>" );
      ( "duplicate standalone",
        "<?xml version=\"1.0\" standalone=\"yes\" standalone=\"no\"?><a/>" );
      ("unknown pseudo-attribute", "<?xml version=\"1.0\" foo=\"bar\"?><a/>");
      ("standalone YES", "<?xml version=\"1.0\" standalone=\"YES\"?><a/>");
      ("standalone Yes", "<?xml version=\"1.0\" standalone=\"Yes\"?><a/>");
      ("standalone NO", "<?xml version=\"1.0\" standalone=\"NO\"?><a/>");
      ("standalone true", "<?xml version=\"1.0\" standalone=\"true\"?><a/>");
      ("standalone empty", "<?xml version=\"1.0\" standalone=\"\"?><a/>");
      ("no space before version", "<?xmlversion=\"1.0\"?><a/>");
      ( "no space before encoding",
        "<?xml version=\"1.0\"encoding=\"UTF-8\"?><a/>" );
      ( "no space before standalone",
        "<?xml version=\"1.0\"standalone=\"yes\"?><a/>" );
      ( "no space before standalone after encoding",
        "<?xml version=\"1.0\" encoding=\"UTF-8\"standalone=\"no\"?><a/>" );
      ("mismatched quotes", "<?xml version=\"1.0'?><a/>");
      ("unclosed xml decl", "<?xml version=\"1.0\"");
      ("invalid EncName empty", "<?xml version=\"1.0\" encoding=\"\"?><a/>");
      ( "invalid EncName leading digit",
        "<?xml version=\"1.0\" encoding=\"1UTF-8\"?><a/>" );
      ( "invalid EncName leading hyphen",
        "<?xml version=\"1.0\" encoding=\"-UTF-8\"?><a/>" );
      ( "invalid EncName trailing space after UTF-8",
        "<?xml version=\"1.0\" encoding=\"UTF-8 \"?><a/>" );
      ("leading space before xml decl", " <?xml version=\"1.0\"?><a/>");
      ("leading newline before xml decl", "\n<?xml version=\"1.0\"?><a/>");
      ("comment before xml decl", "<!-- c --><?xml version=\"1.0\"?><a/>");
      ("pi before xml decl", "<?pi?><?xml version=\"1.0\"?><a/>");
      ("uppercase XML decl", "<?XML version=\"1.0\"?><a/>");
      ("xml decl after root", "<a/><?xml version=\"1.0\"?>");
      ("xml decl inside element", "<a><?xml version=\"1.0\"?></a>");
    ]
  in
  List.iter
    (fun (label, bytes) -> expect_invalid_kind label ~error:X.Syntax bytes)
    syntax_cases

let prolog_malformed_encname_is_syntax () =
  let cases =
    [
      ("invalid EncName space", "<?xml version=\"1.0\" encoding=\"UTF 8\"?><a/>");
      ("invalid EncName slash", "<?xml version=\"1.0\" encoding=\"UTF/8\"?><a/>");
      ("unclosed encoding quote", "<?xml version=\"1.0\" encoding=\"ISO-8859-1");
      ( "mismatched encoding quotes",
        "<?xml version=\"1.0\" encoding=\"ISO-8859-1'?><a/>" );
    ]
  in
  let failures =
    List.filter_map
      (fun (label, bytes) ->
        match X.read bytes with
        | Error (X.Invalid { error = X.Syntax; offset })
          when offset >= 0 && offset <= String.length bytes ->
            None
        | Error failure ->
            Some
              (Printf.sprintf "%s (%S): expected Invalid(Syntax), got %s" label
                 bytes
                 (Format.asprintf "%a" pp_failure failure))
        | Ok _ ->
            Some
              (Printf.sprintf "%s (%S): expected Invalid(Syntax), got Ok" label
                 bytes))
      cases
  in
  if failures <> [] then Alcotest.fail (String.concat "\n" failures)

let prolog_encoding_declaration_errors () =
  let enc_prefix = "<?xml version=\"1.0\" encoding=\"" in
  let enc_off = String.length enc_prefix in
  List.iter
    (fun enc ->
      expect_invalid ("unsupported " ^ enc) ~error:X.Encoding_declaration
        ~offset:enc_off
        (enc_prefix ^ enc ^ "\"?><a/>"))
    [
      "ISO-8859-1";
      "UTF-16LE";
      "UTF-16BE";
      "US-ASCII";
      "UTF-32";
      "UTF8";
      "UTF_8";
    ];
  expect_invalid "unsupported encoding beats later bad standalone"
    ~error:X.Encoding_declaration ~offset:enc_off
    (enc_prefix ^ "ISO-8859-1\" standalone=\"maybe\"?><a/>");
  expect_invalid "utf-8 declares UTF-16" ~error:X.Encoding_declaration
    ~offset:enc_off
    (enc_prefix ^ "UTF-16\"?><a/>");
  expect_invalid "utf-8 BOM declares UTF-16" ~error:X.Encoding_declaration
    ~offset:(3 + enc_off)
    (utf8_bom ^ enc_prefix ^ "UTF-16\"?><a/>");
  expect_invalid "utf-16le declares UTF-8" ~error:X.Encoding_declaration
    ~offset:(2 + (2 * enc_off))
    (utf16le_of_utf8 (enc_prefix ^ "UTF-8\"?><a/>"));
  expect_invalid "utf-16be declares UTF-8" ~error:X.Encoding_declaration
    ~offset:(2 + (2 * enc_off))
    (utf16be_of_utf8 (enc_prefix ^ "UTF-8\"?><a/>"));
  expect_invalid "utf-16le declares UTF-16LE" ~error:X.Encoding_declaration
    ~offset:(2 + (2 * enc_off))
    (utf16le_of_utf8 (enc_prefix ^ "UTF-16LE\"?><a/>"));
  expect_invalid "utf-16be declares UTF-16BE" ~error:X.Encoding_declaration
    ~offset:(2 + (2 * enc_off))
    (utf16be_of_utf8 (enc_prefix ^ "UTF-16BE\"?><a/>"))

let encodings_and_bom () =
  let payload =
    "A" ^ utf8_of_codepoint 0x00E9 ^ utf8_of_codepoint 0x4E2D
    ^ utf8_of_codepoint 0x10000 ^ utf8_of_codepoint 0x1F600
    ^ utf8_of_codepoint 0x10FFFF
  in
  let doc = "<r k=\"" ^ payload ^ "\">" ^ payload ^ "</r>" in
  let expected =
    el ~attributes:[ ("k", payload) ] ~children:[ X.Text payload ] "r"
  in
  expect_ok "utf-8 no BOM" expected doc;
  expect_ok "utf-8 with BOM" expected (utf8_bom ^ doc);
  expect_ok "utf-16be with BOM" expected (utf16be_of_utf8 doc);
  expect_ok "utf-16le with BOM" expected (utf16le_of_utf8 doc);
  expect_ok "interior U+FEFF preserved"
    (el ~children:[ X.Text utf8_bom ] "r")
    (utf8_bom ^ "<r>" ^ utf8_bom ^ "</r>");
  expect_invalid_kind "double utf-8 BOM rejected as non-whitespace"
    ~error:X.Syntax
    (utf8_bom ^ utf8_bom ^ "<a/>");
  expect_invalid_kind "double utf-16le BOM rejected as non-whitespace"
    ~error:X.Syntax
    (utf16le_bom ^ utf16le_raw [ 0xFEFF; 0x003C; 0x0061; 0x002F; 0x003E ]);
  expect_invalid_kind "non-XML NBSP before root rejected" ~error:X.Syntax
    "\xC2\xA0<a/>";
  expect_invalid_kind "non-XML NEL before root rejected" ~error:X.Syntax
    "\xC2\x85<a/>";
  expect_invalid "utf-8 BOM followed by 0xFF" ~error:X.Not_decodable ~offset:3
    (utf8_bom ^ "\xFF\xFE");
  expect_invalid "utf-16be BOM followed by utf-8 bytes fails in pass 2"
    ~error:X.Syntax ~offset:2 (utf16be_bom ^ "<a/>");
  expect_invalid "single 0xFE byte" ~error:X.Not_decodable ~offset:0 "\xFE";
  expect_invalid "single 0xFF byte" ~error:X.Not_decodable ~offset:0 "\xFF";
  expect_invalid "utf-16be without BOM" ~error:X.Not_a_character ~offset:0
    (utf16be_raw [ 0x003C; 0x0061; 0x002F; 0x003E ]);
  expect_invalid "utf-16le without BOM" ~error:X.Not_a_character ~offset:1
    (utf16le_raw [ 0x003C; 0x0061; 0x002F; 0x003E ])

let utf16_invalid_sequences () =
  let open_a = [ 0x003C; 0x0061; 0x003E ] in
  let close_a = [ 0x003C; 0x002F; 0x0061; 0x003E ] in
  let check_both label units offset =
    expect_invalid ("utf-16be " ^ label) ~error:X.Not_decodable ~offset
      (utf16be_bom ^ utf16be_raw units);
    expect_invalid ("utf-16le " ^ label) ~error:X.Not_decodable ~offset
      (utf16le_bom ^ utf16le_raw units)
  in
  check_both "lone high surrogate before ASCII"
    (open_a @ [ 0xD800; 0x0041 ] @ close_a)
    (2 + (2 * 3));
  check_both "lone high surrogate 0xDBFF at EOF" (open_a @ [ 0xDBFF ])
    (2 + (2 * 3));
  check_both "high surrogate followed by high surrogate"
    (open_a @ [ 0xD800; 0xD801; 0xDC00 ] @ close_a)
    (2 + (2 * 3));
  check_both "high surrogate followed by 0xDBFF"
    (open_a @ [ 0xD800; 0xDBFF ] @ close_a)
    (2 + (2 * 3));
  check_both "lone low surrogate 0xDC00"
    (open_a @ [ 0xDC00 ] @ close_a)
    (2 + (2 * 3));
  check_both "lone low surrogate 0xDFFF"
    (open_a @ [ 0xDFFF ] @ close_a)
    (2 + (2 * 3));
  check_both "valid pair then lone low surrogate"
    (open_a @ [ 0xD83D; 0xDE00; 0xDC00 ] @ close_a)
    (2 + (2 * 5));
  expect_invalid "utf-16be odd 1 byte after BOM" ~error:X.Not_decodable
    ~offset:2 (utf16be_bom ^ "\x00");
  expect_invalid "utf-16le odd 1 byte after BOM" ~error:X.Not_decodable
    ~offset:2 (utf16le_bom ^ "\x3C");
  let valid_le = utf16le_of_utf8 "<a/>" in
  expect_invalid "utf-16le trailing odd byte" ~error:X.Not_decodable
    ~offset:(String.length valid_le) (valid_le ^ "\x00");
  let valid_be = utf16be_of_utf8 "<a/>" in
  expect_invalid "utf-16be trailing odd byte" ~error:X.Not_decodable
    ~offset:(String.length valid_be) (valid_be ^ "\x00");
  expect_invalid "utf-16be lone surrogate beats trailing odd byte"
    ~error:X.Not_decodable
    ~offset:(2 + (2 * 3))
    (utf16be_bom ^ utf16be_raw (open_a @ [ 0xD800; 0x0041 ]) ^ "\x00");
  expect_invalid "utf-16le lone low surrogate beats trailing odd byte"
    ~error:X.Not_decodable
    ~offset:(2 + (2 * 3))
    (utf16le_bom ^ utf16le_raw (open_a @ [ 0xDC00 ]) ^ "\x00")

let utf8_invalid_sequences () =
  let cases =
    [
      ("lone continuation 0x80", "<a>\x80</a>", 3);
      ("lone continuation 0xBF", "<a>\xBF</a>", 3);
      ("invalid lead 0xC0", "<a>\xC0\xAF</a>", 3);
      ("invalid lead 0xC1", "<a>\xC1\xBF</a>", 3);
      ("overlong 3-byte", "<a>\xE0\x80\xAF</a>", 3);
      ("overlong 3-byte boundary", "<a>\xE0\x9F\xBF</a>", 3);
      ("overlong 4-byte", "<a>\xF0\x80\x80\xAF</a>", 3);
      ("overlong 4-byte boundary", "<a>\xF0\x8F\xBF\xBF</a>", 3);
      ("utf-8 surrogate U+D800", "<a>\xED\xA0\x80</a>", 3);
      ("utf-8 surrogate U+DFFF", "<a>\xED\xBF\xBF</a>", 3);
      ("above U+10FFFF", "<a>\xF4\x90\x80\x80</a>", 3);
      ("lead 0xF5", "<a>\xF5\x80\x80\x80</a>", 3);
      ("byte 0xFE", "<a>\xFE</a>", 3);
      ("byte 0xFF", "<a>\xFF</a>", 3);
      ("truncated 2-byte at EOF", "<a/>\xC2", 4);
      ("truncated 3-byte 1 byte at EOF", "<a/>\xE2", 4);
      ("truncated 3-byte 2 bytes at EOF", "<a/>\xE2\x82", 4);
      ("truncated 4-byte 1 byte at EOF", "<a/>\xF0", 4);
      ("truncated 4-byte 3 bytes at EOF", "<a/>\xF0\x9F\x98", 4);
      ("lead 2-byte then ASCII", "<a>\xC2a</a>", 3);
      ("lead 3-byte then ASCII", "<a>\xE2\x82a</a>", 3);
      ("truncated utf-8 BOM", "\xEF\xBB", 0);
      ("invalid after utf-8 BOM", utf8_bom ^ "<a>\xFF</a>", 6);
    ]
  in
  List.iter
    (fun (label, bytes, offset) ->
      expect_invalid label ~error:X.Not_decodable ~offset bytes)
    cases

let xml_char_validity () =
  let forbidden_controls =
    [
      0x00;
      0x01;
      0x02;
      0x03;
      0x04;
      0x05;
      0x06;
      0x07;
      0x08;
      0x0B;
      0x0C;
      0x0E;
      0x0F;
      0x10;
      0x11;
      0x12;
      0x13;
      0x14;
      0x15;
      0x16;
      0x17;
      0x18;
      0x19;
      0x1A;
      0x1B;
      0x1C;
      0x1D;
      0x1E;
      0x1F;
    ]
  in
  List.iter
    (fun cp ->
      let label = Printf.sprintf "forbidden U+%04X in utf-8" cp in
      let bytes = "<a>" ^ String.make 1 (Char.chr cp) ^ "</a>" in
      expect_invalid label ~error:X.Not_a_character ~offset:3 bytes)
    forbidden_controls;
  List.iter
    (fun cp ->
      let label = Printf.sprintf "forbidden U+%04X" cp in
      expect_invalid (label ^ " utf-16be") ~error:X.Not_a_character
        ~offset:(2 + (2 * 3))
        (utf16be_of_codepoints [ 0x3C; 0x61; 0x3E; cp; 0x3C; 0x2F; 0x61; 0x3E ]);
      expect_invalid (label ^ " utf-16le") ~error:X.Not_a_character
        ~offset:(2 + (2 * 3))
        (utf16le_of_codepoints [ 0x3C; 0x61; 0x3E; cp; 0x3C; 0x2F; 0x61; 0x3E ]))
    [ 0x00; 0x01; 0x08; 0x0B; 0x0C; 0x0E; 0x1F; 0xFFFE; 0xFFFF ];
  expect_invalid "U+FFFE in utf-8" ~error:X.Not_a_character ~offset:3
    "<a>\xEF\xBF\xBE</a>";
  expect_invalid "U+FFFF in utf-8" ~error:X.Not_a_character ~offset:3
    "<a>\xEF\xBF\xBF</a>";
  expect_invalid "U+0000 in comment" ~error:X.Not_a_character ~offset:5
    "<!-- \x00 --><a/>";
  expect_invalid "U+0000 after utf-8 BOM" ~error:X.Not_a_character ~offset:6
    (utf8_bom ^ "<a>\x00</a>");
  let valid_chars =
    [
      0x0009;
      0x000A;
      0x0020;
      0x007F;
      0x0085;
      0x009F;
      0xD7FF;
      0xE000;
      0xFEFF;
      0xFFFD;
      0x10000;
      0x10FFFF;
    ]
  in
  List.iter
    (fun cp ->
      let s = utf8_of_codepoint cp in
      let doc = "<a>" ^ s ^ "</a>" in
      let expected = el ~children:[ X.Text s ] "a" in
      let label = Printf.sprintf "valid U+%04X" cp in
      expect_ok (label ^ " utf-8") expected doc;
      expect_ok (label ^ " utf-16be") expected (utf16be_of_utf8 doc);
      expect_ok (label ^ " utf-16le") expected (utf16le_of_utf8 doc))
    valid_chars;
  expect_ok "valid U+000D normalized to LF"
    (el ~children:[ X.Text "\n" ] "a")
    "<a>\r</a>"

let pass_one_precedence () =
  expect_invalid "Not_decodable beats earlier Syntax" ~error:X.Not_decodable
    ~offset:6 "bad<a/\xFF>";
  expect_invalid "Not_a_character beats earlier DOCTYPE"
    ~error:X.Not_a_character
    ~offset:(String.length "<!DOCTYPE a><a/>")
    "<!DOCTYPE a><a/>\x00";
  expect_invalid "Not_a_character before Not_decodable" ~error:X.Not_a_character
    ~offset:3 "<a>\x00\xFF</a>";
  expect_invalid "Not_decodable before Not_a_character" ~error:X.Not_decodable
    ~offset:3 "<a>\xFF\x00</a>";
  expect_invalid ~max_depth:0 "Not_a_character beats depth limit"
    ~error:X.Not_a_character ~offset:4 "<a/>\x00"

let forbidden_doctype () =
  expect_invalid "simple DOCTYPE at 0" ~error:X.Document_type_declaration
    ~offset:0 "<!DOCTYPE a><a/>";
  let prefix = "<?xml version=\"1.0\"?>\n<!-- c -->\n<?pi d?>\n" in
  expect_invalid "DOCTYPE after prolog misc" ~error:X.Document_type_declaration
    ~offset:(String.length prefix)
    (prefix ^ "<!DOCTYPE a><a/>");
  expect_invalid "DOCTYPE with internal subset"
    ~error:X.Document_type_declaration ~offset:0
    "<!DOCTYPE lolz [ <!ENTITY lol \"lol\"> ]><lolz/>";
  expect_invalid "DOCTYPE with SYSTEM" ~error:X.Document_type_declaration
    ~offset:0 "<!DOCTYPE a SYSTEM \"file:///etc/passwd\"><a/>";
  expect_invalid "DOCTYPE with PUBLIC" ~error:X.Document_type_declaration
    ~offset:0
    "<!DOCTYPE a PUBLIC \"-//W3C//DTD X//EN\" \"http://example.com/x.dtd\"><a/>";
  expect_invalid "DOCTYPE after utf-8 BOM" ~error:X.Document_type_declaration
    ~offset:3
    (utf8_bom ^ "<!DOCTYPE a><a/>");
  expect_invalid "DOCTYPE after utf-16be BOM" ~error:X.Document_type_declaration
    ~offset:2
    (utf16be_of_utf8 "<!DOCTYPE a><a/>");
  expect_invalid "DOCTYPE after utf-16le BOM" ~error:X.Document_type_declaration
    ~offset:2
    (utf16le_of_utf8 "<!DOCTYPE a><a/>");
  expect_invalid_kind "DOCTYPE inside element is Syntax" ~error:X.Syntax
    "<a><!DOCTYPE b></a>";
  expect_invalid_kind "DOCTYPE in epilog is Syntax" ~error:X.Syntax
    "<a/><!DOCTYPE b>";
  expect_invalid_kind "lowercase doctype is Syntax" ~error:X.Syntax
    "<!doctype a><a/>"

let comments_pis_and_cdata () =
  expect_ok "comments in prolog, content, and epilog"
    (el ~children:[ X.Text "ab" ] "r")
    "<!----><!-- prolog --><r>a<!-- - mid - -> <tag> &bad; ]]> -->b<!-- end \
     --></r><!-- epilog -->";
  expect_ok "comment only in element yields empty children" (el "r")
    "<r><!-- only --></r>";
  expect_ok "comment in element that starts with a hyphen" (el "r")
    "<r><!---x--></r>";
  List.iter
    (fun (label, bytes) -> expect_invalid_kind label ~error:X.Syntax bytes)
    [
      ("double hyphen in comment", "<!-- a -- b --><a/>");
      ("nested comment start has double hyphen", "<!-- <!-- --><a/>");
      ("triple hyphen end", "<!-- a ---><a/>");
      ("minimal invalid comment", "<!---><a/>");
      ("five hyphens comment", "<!-----><a/>");
      ("six hyphens comment", "<!------><a/>");
      ("unclosed comment", "<!-- unclosed");
      ("unclosed comment ending with --", "<!-- --");
      ("comment inside start tag", "<a <!-- c -->/>");
    ];
  expect_ok "PIs in prolog, content, and epilog"
    (el ~children:[ X.Text "xy" ] "r")
    ("<?xml-stylesheet type=\"text/xsl\"?><?xml_?><?xml:a?><?t?><?t   ?><?t ? \
      ?><?t ??>\r\n" ^ "<?" ^ utf8_of_codepoint 0x2070
   ^ " data?><r>x<?a:b.c-1_2 data ? > < & '\" ?>y</r><?xml1?>");
  expect_ok "PI only in element yields empty children" (el "r") "<r><?pi?></r>";
  List.iter
    (fun (label, bytes) -> expect_invalid_kind label ~error:X.Syntax bytes)
    [
      ("PI target xml in prolog after space", " <?xml?><a/>");
      ("PI target xmL", "<?xmL?><a/>");
      ("PI target xMl in epilog", "<a/><?xMl?>");
      ("PI target xML", "<?xML?><a/>");
      ("PI target Xml in content", "<a><?Xml data?></a>");
      ("PI target XmL", "<?XmL?><a/>");
      ("PI target XMl", "<?XMl?><a/>");
      ("PI target XML", "<?XML?><a/>");
      ("PI empty target", "<??><a/>");
      ("PI leading space before target", "<? t?><a/>");
      ("PI non-whitespace after target", "<?t=1?><a/>");
      ("PI double question mark without space", "<?t??><a/>");
      ("PI invalid name start", "<?1t?><a/>");
      ("PI hyphen name start", "<?-t?><a/>");
      ("unclosed PI", "<?t data");
    ];
  expect_ok "CDATA special characters and split close"
    (el ~children:[ X.Text "<tag>&amp;&#65;'\" ] ]] ]]>" ] "r")
    "<r><![CDATA[<tag>&amp;&#65;'\" ] ]] ]]]]><![CDATA[>]]></r>";
  expect_ok "CDATA ending with extra right brackets"
    (el ~children:[ X.Text "]]]a]]" ] "r")
    "<r><![CDATA[]]]]]><![CDATA[a]]]]></r>";
  expect_ok "empty CDATA yields no Text node" (el "r") "<r><![CDATA[]]></r>";
  expect_ok "comments, PIs, and empty CDATA yield no Text node" (el "r")
    "<r><!-- a --><!-- b --><?p?><![CDATA[]]></r>";
  expect_ok "CDATA merges with surrounding text and entities"
    (el ~children:[ X.Text "x&y<z" ] "r")
    "<r>x<![CDATA[&]]>y&lt;z<![CDATA[]]></r>";
  expect_ok "whitespace-only CDATA is preserved"
    (el ~children:[ X.Text "  \t\n" ] "r")
    "<r><![CDATA[  \t\n]]></r>";
  expect_ok "single and double brackets and escaped ]]> in text"
    (el ~children:[ X.Text "] ]] ]]a ]]>" ] "r")
    "<r>] ]] ]]a ]]&gt;</r>";
  expect_ok "]]> allowed in attribute value"
    (el ~attributes:[ ("b", "]]>") ] "r")
    "<r b=\"]]>\"/>";
  List.iter
    (fun (label, bytes) -> expect_invalid_kind label ~error:X.Syntax bytes)
    [
      ("CDATA in prolog", "<![CDATA[x]]><a/>");
      ("CDATA in epilog", "<a/><![CDATA[x]]>");
      ("lowercase cdata", "<a><![cdata[x]]></a>");
      ("space in CDATA start", "<a><![CDATA [x]]></a>");
      ("unclosed CDATA", "<a><![CDATA[hello</a>");
      ("unclosed CDATA with ]]", "<a><![CDATA[hello]]</a>");
      ("literal ]]> in text", "<a>]]></a>");
      ("literal ]]> in middle of text", "<a>foo]]>bar</a>");
      ("literal ]]]> in text", "<a>a]]]>b</a>");
    ]

let elements_attributes_entities_charrefs () =
  expect_ok "empty tag" (el "a") "<a/>";
  expect_ok "empty tag with whitespace" (el "a") "<a \t\n\r/>";
  expect_ok "start and end tag empty" (el "a") "<a ></a \t\n\r>";
  expect_ok "attribute order and quoting"
    (el
       ~attributes:
         [
           ("z", "1");
           ("a", "2");
           ("m", "");
           ("q1", "a\"b");
           ("q2", "c'd");
           ("gt", "a>b");
         ]
       "r")
    "<r z = \"1\" a='2' m=\"\" q1='a\"b' q2=\"c'd\" gt=\"a>b\"/>";
  expect_ok "mixed content and whitespace-only text"
    (el
       ~children:
         [
           X.Text " ";
           X.Element (el ~children:[ X.Text "1" ] "b");
           X.Text " \t\n";
           X.Element (el "c");
           X.Text " ";
         ]
       "a")
    "<a> <b>1</b> \t\n<c/> </a>";
  expect_ok "predefined entities in text and attributes"
    (el
       ~attributes:[ ("v", "<>&'\"&lt;&#65;") ]
       ~children:[ X.Text "<>&'\"&lt;&#65;" ]
       "r")
    "<r \
     v=\"&lt;&gt;&amp;&apos;&quot;&amp;lt;&amp;#65;\">&lt;&gt;&amp;&apos;&quot;&amp;lt;&amp;#65;</r>";
  expect_ok "decimal and hex char refs in text and attributes"
    (let expected_str =
       "AAA" ^ utf8_of_codepoint 0x1F600 ^ utf8_of_codepoint 0x1F600
       ^ utf8_of_codepoint 0x1F600 ^ utf8_of_codepoint 0xD7FF
       ^ utf8_of_codepoint 0xE000 ^ utf8_of_codepoint 0xFFFD
       ^ utf8_of_codepoint 0x10000 ^ utf8_of_codepoint 0x10FFFF
     in
     el
       ~attributes:[ ("v", expected_str) ]
       ~children:[ X.Text expected_str ] "r")
    "<r \
     v=\"&#65;&#000000000000000000000065;&#x0000000000000000000041;&#x1f600;&#x1F600;&#128512;&#xD7FF;&#xE000;&#xFFFD;&#x10000;&#x10FFFF;\">&#65;&#000000000000000000000065;&#x0000000000000000000041;&#x1f600;&#x1F600;&#128512;&#xD7FF;&#xE000;&#xFFFD;&#x10000;&#x10FFFF;</r>";
  expect_invalid "end tag mismatch simple" ~error:X.End_tag_mismatch ~offset:3
    "<a></b>";
  expect_invalid "end tag mismatch nested" ~error:X.End_tag_mismatch ~offset:6
    "<a><b></a></b>";
  expect_invalid "end tag mismatch case sensitive" ~error:X.End_tag_mismatch
    ~offset:3 "<a></A>";
  expect_invalid "end tag mismatch after utf-8 BOM" ~error:X.End_tag_mismatch
    ~offset:6 (utf8_bom ^ "<a></b>");
  expect_invalid "end tag mismatch in utf-16le" ~error:X.End_tag_mismatch
    ~offset:(2 + (2 * 3))
    (utf16le_of_utf8 "<a></b>");
  expect_invalid "duplicate attribute" ~error:X.Duplicate_attribute ~offset:9
    "<a x=\"1\" x=\"2\"/>";
  expect_invalid "duplicate attribute non-adjacent" ~error:X.Duplicate_attribute
    ~offset:15 "<a x=\"1\" y=\"2\" x=\"3\"/>";
  expect_invalid "duplicate attribute after utf-8 BOM"
    ~error:X.Duplicate_attribute ~offset:12
    (utf8_bom ^ "<a x=\"1\" x=\"2\"/>");
  expect_invalid "duplicate attribute in utf-16be" ~error:X.Duplicate_attribute
    ~offset:(2 + (2 * 9))
    (utf16be_of_utf8 "<a x=\"1\" x=\"2\"/>");
  expect_invalid "duplicate attr beats later undeclared entity"
    ~error:X.Duplicate_attribute ~offset:9 "<a x=\"1\" x=\"&bad;\"/>";
  expect_invalid "earlier undeclared entity beats later duplicate attr"
    ~error:X.Undeclared_entity ~offset:6 "<a x=\"&bad;\" x=\"2\"/>";
  expect_invalid "undeclared entity in text" ~error:X.Undeclared_entity
    ~offset:3 "<a>&foo;</a>";
  expect_invalid "undeclared Fifth Edition unicode entity"
    ~error:X.Undeclared_entity ~offset:3
    ("<a>&" ^ utf8_of_codepoint 0x2070 ^ ";</a>");
  expect_invalid "undeclared entity in attribute" ~error:X.Undeclared_entity
    ~offset:6 "<a x=\"&nbsp;\"/>";
  expect_invalid "uppercase LT entity" ~error:X.Undeclared_entity ~offset:3
    "<a>&LT;</a>";
  expect_invalid "mixed case Amp entity" ~error:X.Undeclared_entity ~offset:3
    "<a>&Amp;</a>";
  expect_invalid "undeclared entity after utf-8 BOM" ~error:X.Undeclared_entity
    ~offset:6
    (utf8_bom ^ "<a>&foo;</a>");
  expect_invalid "undeclared entity in utf-16le" ~error:X.Undeclared_entity
    ~offset:(2 + (2 * 3))
    (utf16le_of_utf8 "<a>&foo;</a>");
  List.iter
    (fun ref_str ->
      expect_invalid
        ("forbidden char ref in text " ^ ref_str)
        ~error:X.Not_a_character ~offset:3
        ("<a>" ^ ref_str ^ "</a>");
      expect_invalid
        ("forbidden char ref in attr " ^ ref_str)
        ~error:X.Not_a_character ~offset:6
        ("<a x=\"" ^ ref_str ^ "\"/>"))
    [
      "&#0;";
      "&#x0;";
      "&#00000000000000000000000000000;";
      "&#1;";
      "&#8;";
      "&#11;";
      "&#12;";
      "&#14;";
      "&#31;";
      "&#xD800;";
      "&#xDBFF;";
      "&#xDC00;";
      "&#xDFFF;";
      "&#xFFFE;";
      "&#xFFFF;";
      "&#x110000;";
      "&#1114112;";
      "&#4294967361;";
      "&#4611686018427387969;";
      "&#9223372036854775873;";
      "&#18446744073709551681;";
      "&#x4000000000000041;";
      "&#x8000000000000041;";
      "&#x10000000000000041;";
      "&#999999999999999999999999;";
      "&#xFFFFFFFFFFFFFFFFFFFFFFFF;";
    ];
  List.iter
    (fun (label, bytes) -> expect_invalid_kind label ~error:X.Syntax bytes)
    [
      ("empty input", "");
      ("utf-8 BOM only", utf8_bom);
      ("utf-16be BOM only", utf16be_bom);
      ("utf-16le BOM only", utf16le_bom);
      ("whitespace only", "   \t\r\n");
      ("prolog only", "<?xml version=\"1.0\"?><!-- c --><?p?>");
      ("multiple roots", "<a/><b/>");
      ("trailing text", "<a/>x");
      ("leading text", "x<a/>");
      ("extra end tag", "<a/></a>");
      ("unclosed root", "<a>");
      ("unclosed child", "<a><b></b>");
      ("space after <", "< a/>");
      ("space after </", "<a></ a>");
      ("space between / and >", "<a/ >");
      ("no space between attrs", "<a x=\"1\"y=\"2\"/>");
      ("less-than in double-quoted attr", "<a x=\"a<b\"/>");
      ("less-than in single-quoted attr", "<a x='<'/>");
      ("bare ampersand in attr", "<a x=\"a&b\"/>");
      ("unquoted attr", "<a x=1/>");
      ("missing attr value", "<a x/>");
      ("missing attr name", "<a =\"1\"/>");
      ("empty entity", "<a>&;</a>");
      ("digit entity", "<a>&1;</a>");
      ("unterminated entity", "<a>&foo</a>");
      ("bare ampersand in text", "<a>&</a>");
      ("space in entity", "<a>& lt;</a>");
      ("empty dec char ref", "<a>&#;</a>");
      ("empty hex char ref", "<a>&#x;</a>");
      ("uppercase X hex char ref", "<a>&#X41;</a>");
      ("negative char ref", "<a>&#-1;</a>");
      ("plus char ref", "<a>&#+65;</a>");
      ("unterminated dec char ref", "<a>&#65</a>");
      ("unterminated hex char ref", "<a>&#x41</a>");
      ("bad hex digit", "<a>&#xG;</a>");
      ("bad dec digit", "<a>&#65a;</a>");
    ]

let eol_and_attribute_normalization () =
  expect_ok "EOL normalization in text"
    (el ~children:[ X.Text "a\nb\nc\n\nd\n\ne\n\nf\n" ] "r")
    "<r>a\r\nb\rc\r\r\nd\r\re\n\rf\r</r>";
  expect_ok "EOL normalization in CDATA"
    (el ~children:[ X.Text "a\nb\nc\n\nd" ] "r")
    "<r><![CDATA[a\r\nb\rc\r\r\nd]]></r>";
  expect_ok "EOL normalization in comment, PI, and tags"
    (el ~attributes:[ ("k", "v") ] "r")
    "<!-- a\r\nb\rc --><?pi a\r\nb\rc?><r\r\nk\r=\r\n\"v\"\r/>";
  expect_ok "char ref &#13; preserved in text"
    (el ~children:[ X.Text "\r\r\n\r\n" ] "r")
    "<r>&#13;&#13;&#10;&#13;\n</r>";
  expect_ok "attribute normalization maps literal tab, LF, CR, CRLF to space"
    (el ~attributes:[ ("x", "a b c d e  f    ") ] "r")
    "<r x=\"a\tb\nc\rd\r\ne\r\r\nf\t\n\r\r\n\"/>";
  expect_ok "attribute normalization preserves char refs for tab, LF, CR"
    (el ~attributes:[ ("x", "\t\n\r\t\n\r\r\n") ] "r")
    "<r x=\"&#9;&#10;&#13;&#x9;&#xA;&#xD;&#13;&#10;\"/>";
  expect_ok "attribute normalization mixed literal and char refs"
    (el ~attributes:[ ("x", "\r  \n \t ") ] "r")
    "<r x=\"&#13;\n\r&#10;\r\n&#9;\t\"/>";
  expect_ok "attribute normalization preserves spaces verbatim"
    (el ~attributes:[ ("x", "  a   b  ") ] "r")
    "<r x=\"  a   b  \"/>";
  let utf16_doc = "<r x=\"a\r\nb\tc&#9;&#10;&#13;\">p\r\nq\rr&#13;</r>" in
  let utf16_expected =
    el ~attributes:[ ("x", "a b c\t\n\r") ] ~children:[ X.Text "p\nq\nr\r" ] "r"
  in
  expect_ok "normalization in utf-16be" utf16_expected
    (utf16be_of_utf8 utf16_doc);
  expect_ok "normalization in utf-16le" utf16_expected
    (utf16le_of_utf8 utf16_doc);
  expect_invalid "byte offset stays accurate after CRLF in utf-8"
    ~error:X.End_tag_mismatch ~offset:5 "<a>\r\n</b>";
  expect_invalid
    "byte offset stays accurate after multiple CRLF and multi-byte utf-8"
    ~error:X.End_tag_mismatch
    ~offset:(3 + 2 + 4 + 2)
    ("<a>\r\n" ^ utf8_of_codepoint 0x1F600 ^ "\r\n</b>");
  expect_invalid
    "byte offset stays accurate after CRLF and surrogate pair in utf-16le"
    ~error:X.End_tag_mismatch
    ~offset:(2 + (2 * (3 + 2 + 2 + 2)))
    (utf16le_of_utf8 ("<a>\r\n" ^ utf8_of_codepoint 0x1F600 ^ "\r\n</b>"))

let names_without_namespaces_and_fifth_edition () =
  expect_ok "colons and xmlns are ordinary name characters"
    (el
       ~attributes:[ ("xmlns", ""); ("a:x", "1"); ("b:x", "2"); (":y", "3") ]
       "a:b:c")
    "<a:b:c xmlns=\"\" a:x=\"1\" b:x=\"2\" :y=\"3\"/>";
  expect_ok "leading colon element name" (el ":a") "<:a/>";
  expect_ok "only colons element name" (el ":::") "<:::></:::>";
  expect_ok "xmlns prefix bindings do not trigger namespace collision"
    (el
       ~attributes:
         [
           ("xmlns:p", "http://example.com");
           ("xmlns:q", "http://example.com");
           ("p:k", "1");
           ("q:k", "2");
           ("xmlns:a:b", "3");
         ]
       "r")
    "<r xmlns:p=\"http://example.com\" xmlns:q=\"http://example.com\" \
     p:k=\"1\" q:k=\"2\" xmlns:a:b=\"3\"/>";
  expect_invalid "duplicate prefixed attribute fails"
    ~error:X.Duplicate_attribute ~offset:11 "<a p:x=\"1\" p:x=\"2\"/>";
  let name_start_chars =
    [
      0x003A;
      0x0041;
      0x005A;
      0x005F;
      0x0061;
      0x007A;
      0x00C0;
      0x00D6;
      0x00D8;
      0x00F6;
      0x00F8;
      0x02FF;
      0x0370;
      0x037D;
      0x037F;
      0x1FFF;
      0x200C;
      0x200D;
      0x2070;
      0x218F;
      0x2C00;
      0x2FEF;
      0x3001;
      0x3400;
      0xD7FF;
      0xF900;
      0xFDCF;
      0xFDF0;
      0xFEFF;
      0xFFFD;
      0x10000;
      0x1F600;
      0xEFFFF;
    ]
  in
  List.iter
    (fun cp ->
      let ch = utf8_of_codepoint cp in
      let label = Printf.sprintf "NameStartChar U+%04X" cp in
      expect_ok (label ^ " as element start") (el ch) ("<" ^ ch ^ "/>");
      expect_ok (label ^ " as element cont") (el ("a" ^ ch)) ("<a" ^ ch ^ "/>");
      expect_ok (label ^ " as attr start")
        (el ~attributes:[ (ch, "1") ] "a")
        ("<a " ^ ch ^ "=\"1\"/>"))
    name_start_chars;
  let name_cont_only =
    [ 0x002D; 0x002E; 0x0030; 0x0039; 0x00B7; 0x0300; 0x036F; 0x203F; 0x2040 ]
  in
  List.iter
    (fun cp ->
      let ch = utf8_of_codepoint cp in
      let label = Printf.sprintf "NameChar-only U+%04X" cp in
      expect_invalid_kind
        (label ^ " rejected as element start")
        ~error:X.Syntax
        ("<" ^ ch ^ "/>");
      expect_invalid_kind
        (label ^ " rejected as attr start")
        ~error:X.Syntax
        ("<a " ^ ch ^ "=\"1\"/>");
      expect_ok
        (label ^ " accepted as element cont")
        (el ("a" ^ ch))
        ("<a" ^ ch ^ "/>");
      expect_ok
        (label ^ " accepted as attr cont")
        (el ~attributes:[ ("a" ^ ch, "1") ] "a")
        ("<a a" ^ ch ^ "=\"1\"/>"))
    name_cont_only;
  let excluded_name_chars =
    [
      0x0021;
      0x0024;
      0x002F;
      0x003B;
      0x0040;
      0x005B;
      0x0060;
      0x007B;
      0x00B6;
      0x00B8;
      0x00BF;
      0x00D7;
      0x00F7;
      0x037E;
      0x2000;
      0x200B;
      0x200E;
      0x203E;
      0x2041;
      0x206F;
      0x2190;
      0x2BFF;
      0x2FF0;
      0x3000;
      0xE000;
      0xF8FF;
      0xFDD0;
      0xFDEF;
      0xF0000;
      0x10FFFF;
    ]
  in
  List.iter
    (fun cp ->
      let ch = utf8_of_codepoint cp in
      let label = Printf.sprintf "excluded U+%04X" cp in
      expect_invalid_kind
        (label ^ " rejected as start")
        ~error:X.Syntax
        ("<" ^ ch ^ "/>");
      expect_invalid_kind
        (label ^ " rejected as cont")
        ~error:X.Syntax
        ("<a" ^ ch ^ "/>"))
    excluded_name_chars;
  let astral_name = utf8_of_codepoint 0x10000 ^ utf8_of_codepoint 0xEFFFF in
  let astral_doc = "<" ^ astral_name ^ "></" ^ astral_name ^ ">" in
  expect_ok "Fifth Edition astral name in utf-16le" (el astral_name)
    (utf16le_of_utf8 astral_doc);
  expect_ok "Fifth Edition astral name in utf-16be" (el astral_name)
    (utf16be_of_utf8 astral_doc)

let nested_doc depth =
  let buf = Buffer.create (depth * 7) in
  for _ = 1 to depth do
    Buffer.add_string buf "<a>"
  done;
  for _ = 1 to depth do
    Buffer.add_string buf "</a>"
  done;
  Buffer.contents buf

let measure_depth root =
  let rec loop depth (e : X.element) =
    match e.children with
    | [] -> depth
    | [ X.Element child ] -> loop (depth + 1) child
    | _ -> Alcotest.fail "unexpected shape in nested tree"
  in
  loop 1 root

let deep_nesting_and_max_depth () =
  let doc5 = "<a><b><c><d><e/></d></c></b></a>" in
  let doc5_pair = "<a><b><c><d><e></e></d></c></b></a>" in
  let doc5_siblings = "<a><b><c><d><e/><f/></d></c></b></a>" in
  let doc6 = "<a><b><c><d><e><f/></e></d></c></b></a>" in
  (match X.read ~max_depth:5 doc5 with
  | Ok r -> Alcotest.(check int) "depth 5 empty" 5 (measure_depth r)
  | Error f -> Alcotest.failf "depth 5 failed: %a" pp_failure f);
  (match X.read ~max_depth:5 doc5_pair with
  | Ok r -> Alcotest.(check int) "depth 5 pair" 5 (measure_depth r)
  | Error f -> Alcotest.failf "depth 5 pair failed: %a" pp_failure f);
  (match X.read ~max_depth:5 doc5_siblings with
  | Ok _ -> ()
  | Error f -> Alcotest.failf "depth 5 siblings failed: %a" pp_failure f);
  expect_limit ~max_depth:5 "depth 6 exceeds max_depth 5" ~offset:15 doc6;
  expect_ok ~max_depth:1 "depth 1 empty" (el "a") "<a/>";
  expect_ok ~max_depth:1 "depth 1 text"
    (el ~children:[ X.Text "hi" ] "a")
    "<a>hi</a>";
  expect_limit ~max_depth:1 "depth 2 exceeds max_depth 1" ~offset:3
    "<a><b/></a>";
  expect_limit ~max_depth:0 "max_depth 0 rejects root at 0" ~offset:0 "<a/>";
  expect_limit ~max_depth:(-1) "max_depth -1 rejects root at 0" ~offset:0 "<a/>";
  expect_limit ~max_depth:min_int "max_depth min_int rejects root at 0"
    ~offset:0 "<a/>";
  expect_limit ~max_depth:0 "max_depth 0 after prolog comment" ~offset:10
    "<!-- c --><a/>";
  expect_limit ~max_depth:0 "max_depth 0 after utf-8 BOM" ~offset:3
    (utf8_bom ^ "<a/>");
  expect_limit ~max_depth:0 "max_depth 0 after utf-16le BOM" ~offset:2
    (utf16le_of_utf8 "<a/>");
  expect_invalid ~max_depth:0 "prolog syntax error beats max_depth 0"
    ~error:X.Syntax ~offset:0 "bad<a/>";
  expect_invalid ~max_depth:0 "DOCTYPE beats max_depth 0"
    ~error:X.Document_type_declaration ~offset:0 "<!DOCTYPE a><a/>";
  expect_invalid ~max_depth:2 "duplicate attr at depth 2 beats depth 3 limit"
    ~error:X.Duplicate_attribute ~offset:12 "<a><b x=\"1\" x=\"2\"><c/></b></a>";
  expect_limit ~max_depth:2 "depth 3 limit beats later end tag mismatch"
    ~offset:6 "<a><b><c/></b></wrong>";
  let doc5000 = nested_doc 5000 in
  (match X.read doc5000 with
  | Ok r -> Alcotest.(check int) "default depth 5000" 5000 (measure_depth r)
  | Error f -> Alcotest.failf "default depth 5000 failed: %a" pp_failure f);
  (match X.read ~max_depth:5000 doc5000 with
  | Ok r ->
      Alcotest.(check int) "explicit max_depth 5000" 5000 (measure_depth r)
  | Error f -> Alcotest.failf "max_depth 5000 failed: %a" pp_failure f);
  expect_limit ~max_depth:5000 "depth 5001 exceeds max_depth 5000"
    ~offset:(5000 * 3) (nested_doc 5001);
  let unclosed_deep =
    let buf = Buffer.create 30000 in
    for _ = 1 to 10000 do
      Buffer.add_string buf "<a>"
    done;
    Buffer.contents buf
  in
  expect_invalid_kind "unclosed 10000 nesting fails without stack overflow"
    ~error:X.Syntax unclosed_deep

let helper_functions () =
  let child1 = el ~attributes:[ ("id", "1") ] "c1" in
  let child2 =
    el ~attributes:[ ("id", "2") ] ~children:[ X.Element (el "grand") ] "c2"
  in
  let root =
    el
      ~attributes:
        [
          ("first", "one");
          ("empty", "");
          ("ns:key", "colon");
          ("Case", "upper");
          (utf8_of_codepoint 0x00E9, "accent");
        ]
      ~children:
        [
          X.Text "before";
          X.Element child1;
          X.Text "middle";
          X.Element child2;
          X.Text "after";
        ]
      "root"
  in
  Alcotest.(check (option string))
    "first attr" (Some "one") (X.attribute "first" root);
  Alcotest.(check (option string))
    "empty attr" (Some "") (X.attribute "empty" root);
  Alcotest.(check (option string))
    "colon attr" (Some "colon")
    (X.attribute "ns:key" root);
  Alcotest.(check (option string))
    "case match" (Some "upper") (X.attribute "Case" root);
  Alcotest.(check (option string))
    "case mismatch" None (X.attribute "case" root);
  Alcotest.(check (option string))
    "utf-8 attr" (Some "accent")
    (X.attribute (utf8_of_codepoint 0x00E9) root);
  Alcotest.(check (option string))
    "missing attr" None
    (X.attribute "missing" root);
  Alcotest.(check (option string))
    "no attrs on element" None
    (X.attribute "x" (el "e"));
  Alcotest.(check (list element_testable))
    "child_elements drops text and keeps order" [ child1; child2 ]
    (X.child_elements root);
  Alcotest.(check (list element_testable))
    "child_elements on empty" []
    (X.child_elements (el "e"));
  Alcotest.(check (list element_testable))
    "child_elements on text only" []
    (X.child_elements (el ~children:[ X.Text "only text" ] "e"))

let report_bytes_of_vector (v : Vectors.vector) =
  match v.input with
  | `Assoc fields -> (
      match List.assoc_opt "report" fields with
      | Some (`String s) -> s
      | Some (`Assoc [ ("hex", `String h) ]) -> decode_hex h
      | _ -> Alcotest.failf "line %d: unexpected report field" v.line)
  | _ -> Alcotest.failf "line %d: input is not an object" v.line

let junit_invalid_xml_lines =
  [
    (4, X.Syntax);
    (5, X.Document_type_declaration);
    (9, X.Encoding_declaration);
    (19, X.Encoding_declaration);
    (20, X.Syntax);
    (76, X.End_tag_mismatch);
    (140, X.Document_type_declaration);
    (205, X.Syntax);
    (208, X.Not_a_character);
    (209, X.Encoding_declaration);
    (223, X.Not_decodable);
  ]

let junit_test_vectors_payloads () =
  let set = Vectors.read "junit" in
  let vectors =
    Vectors.vectors set "recognitions" @ Vectors.vectors set "readings"
  in
  Alcotest.(check bool)
    "loaded junit report vectors" true
    (List.length vectors > 100);
  let checked_line_207 = ref false in
  List.iter
    (fun (v : Vectors.vector) ->
      let bytes = report_bytes_of_vector v in
      let label = Printf.sprintf "junit.test-vectors.jsonl line %d" v.line in
      match List.assoc_opt v.line junit_invalid_xml_lines with
      | Some expected_error ->
          expect_invalid_kind label ~error:expected_error bytes
      | None -> (
          match X.read bytes with
          | Ok root ->
              if v.line = 207 then (
                checked_line_207 := true;
                match X.child_elements root with
                | [ tc ] ->
                    Alcotest.(check (option string))
                      "line 207 normalized testcase name" (Some "a b c\t<'\"")
                      (X.attribute "name" tc)
                | _ -> Alcotest.fail "line 207 expected one testcase child")
          | Error f ->
              Alcotest.failf "%s: expected Ok, got %a" label pp_failure f))
    vectors;
  Alcotest.(check bool) "verified line 207 normalization" true !checked_line_207

let property ?(count = 300) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let arbitrary_bytes_gen =
  let open Gen in
  let random_raw =
    string_size ~gen:(map Char.chr (int_range 0 255)) (int_range 0 80)
  in
  let xml_alphabet =
    oneof_list
      [
        "<";
        ">";
        "/";
        "?";
        "!";
        "-";
        "[";
        "]";
        "=";
        "\"";
        "'";
        "&";
        "#";
        ";";
        "a";
        "b";
        ":";
        " ";
        "\t";
        "\r";
        "\n";
        "xml";
        "CDATA";
        "DOCTYPE";
        "lt";
        "gt";
        "amp";
        "apos";
        "quot";
        "x";
        "0";
        "9";
        "\x00";
        "\xFF";
        utf8_bom;
        utf16be_bom;
        utf16le_bom;
      ]
  in
  let xml_soup =
    map (String.concat "") (list_size (int_range 0 25) xml_alphabet)
  in
  oneof
    [
      random_raw;
      map (fun s -> utf8_bom ^ s) random_raw;
      map (fun s -> utf16be_bom ^ s) random_raw;
      map (fun s -> utf16le_bom ^ s) random_raw;
      xml_soup;
      map (fun s -> utf16le_of_utf8 s) xml_soup;
      map (fun s -> utf16be_of_utf8 s) xml_soup;
    ]

let read_is_total_on_arbitrary_bytes =
  property ~count:500
    ~name:
      "read never raises and always returns an in-bounds offset on arbitrary \
       bytes" ~print:(Printf.sprintf "%S") arbitrary_bytes_gen (fun bytes ->
      let check_res = function
        | Ok _ -> true
        | Error (X.Invalid { offset; _ })
        | Error (X.Limit_reached { offset; _ }) ->
            offset >= 0 && offset <= String.length bytes
      in
      check_res (X.read bytes) && check_res (X.read ~max_depth:3 bytes))

let max_depth_keeps_or_limits_result =
  property ~count:500
    ~name:
      "read with max_depth gives the result without max_depth or Limit_reached"
    ~print:(fun (bytes, limit) ->
      Printf.sprintf "%S with max_depth %d" bytes limit)
    Gen.(pair arbitrary_bytes_gen (int_range (-1) 4))
    (fun (bytes, limit) ->
      match X.read ~max_depth:limit bytes with
      | Error (X.Limit_reached { limit = X.Depth; _ }) -> true
      | limited -> limited = X.read bytes)

let xml_name_gen =
  let open Gen in
  let start_chars =
    [
      "a";
      "z";
      "A";
      "Z";
      "_";
      ":";
      "xmlns";
      utf8_of_codepoint 0x00E9;
      utf8_of_codepoint 0x2070;
      utf8_of_codepoint 0x3400;
      utf8_of_codepoint 0x10000;
    ]
  in
  let cont_chars =
    start_chars
    @ [
        "-";
        ".";
        "0";
        "9";
        utf8_of_codepoint 0x00B7;
        utf8_of_codepoint 0x0300;
        utf8_of_codepoint 0x203F;
      ]
  in
  let* head = oneof_list start_chars in
  let* rest = list_size (int_range 0 4) (oneof_list cont_chars) in
  return (head ^ String.concat "" rest)

let xml_text_gen =
  let open Gen in
  let pieces =
    [
      "a";
      "hello";
      " ";
      "\t";
      "\n";
      "\r";
      "<";
      ">";
      "&";
      "'";
      "\"";
      "]";
      "]]";
      "]]>";
      utf8_of_codepoint 0x00E9;
      utf8_of_codepoint 0x4E2D;
      utf8_of_codepoint 0x1F600;
    ]
  in
  map (String.concat "") (list_size (int_range 1 8) (oneof_list pieces))

let xml_attr_val_gen =
  let open Gen in
  let pieces =
    [
      "";
      "v";
      " ";
      "\t";
      "\n";
      "\r";
      "<";
      ">";
      "&";
      "'";
      "\"";
      "]]>";
      utf8_of_codepoint 0x00E9;
      utf8_of_codepoint 0x1F600;
    ]
  in
  map (String.concat "") (list_size (int_range 0 6) (oneof_list pieces))

let distinct_attrs_gen =
  let open Gen in
  let* pairs = list_size (int_range 0 4) (pair xml_name_gen xml_attr_val_gen) in
  let seen = Hashtbl.create 8 in
  let unique =
    List.filter
      (fun (k, _) ->
        if Hashtbl.mem seen k then false
        else (
          Hashtbl.add seen k ();
          true))
      pairs
  in
  return unique

let rec xml_element_gen depth =
  let open Gen in
  let* name = xml_name_gen in
  let* attributes = distinct_attrs_gen in
  let* raw_children =
    if depth <= 0 then
      oneof [ return []; map (fun t -> [ X.Text t ]) xml_text_gen ]
    else
      list_size (int_range 0 4)
        (oneof
           [
             map (fun t -> X.Text t) xml_text_gen;
             map (fun e -> X.Element e) (xml_element_gen (depth - 1));
           ])
  in
  let rec merge_children = function
    | [] -> []
    | X.Text "" :: rest -> merge_children rest
    | X.Text a :: X.Text b :: rest -> merge_children (X.Text (a ^ b) :: rest)
    | node :: rest -> node :: merge_children rest
  in
  return { X.name; attributes; children = merge_children raw_children }

let serialize_attr_value ~quote s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string buf "&amp;"
      | '<' -> Buffer.add_string buf "&lt;"
      | '>' -> Buffer.add_string buf "&gt;"
      | '"' when quote = '"' -> Buffer.add_string buf "&quot;"
      | '\'' when quote = '\'' -> Buffer.add_string buf "&apos;"
      | '\t' -> Buffer.add_string buf "&#9;"
      | '\n' -> Buffer.add_string buf "&#10;"
      | '\r' -> Buffer.add_string buf "&#13;"
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let serialize_text_escaped s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string buf "&amp;"
      | '<' -> Buffer.add_string buf "&lt;"
      | '>' -> Buffer.add_string buf "&gt;"
      | '\r' -> Buffer.add_string buf "&#13;"
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let serialize_text_cdata s =
  let n = String.length s in
  let buf = Buffer.create (n + 16) in
  let rec loop i in_cdata =
    if i >= n then (if in_cdata then Buffer.add_string buf "]]>")
    else if s.[i] = '\r' then (
      if in_cdata then Buffer.add_string buf "]]>";
      Buffer.add_string buf "&#13;";
      loop (i + 1) false)
    else if i + 2 < n && s.[i] = ']' && s.[i + 1] = ']' && s.[i + 2] = '>' then (
      if not in_cdata then Buffer.add_string buf "<![CDATA[";
      Buffer.add_string buf "]]]]><![CDATA[>";
      loop (i + 3) true)
    else (
      if not in_cdata then Buffer.add_string buf "<![CDATA[";
      Buffer.add_char buf s.[i];
      loop (i + 1) true)
  in
  loop 0 false;
  Buffer.contents buf

let rec serialize_element ~use_cdata ~single_quote ~insert_misc (e : X.element)
    =
  let quote = if single_quote then '\'' else '"' in
  let buf = Buffer.create 64 in
  Buffer.add_char buf '<';
  Buffer.add_string buf e.name;
  List.iter
    (fun (k, v) ->
      Buffer.add_char buf ' ';
      Buffer.add_string buf k;
      Buffer.add_char buf '=';
      Buffer.add_char buf quote;
      Buffer.add_string buf (serialize_attr_value ~quote v);
      Buffer.add_char buf quote)
    e.attributes;
  if e.children = [] && not insert_misc then Buffer.add_string buf "/>"
  else (
    Buffer.add_char buf '>';
    if insert_misc then Buffer.add_string buf "<!-- m --><?pi d?>";
    List.iter
      (function
        | X.Element child ->
            Buffer.add_string buf
              (serialize_element ~use_cdata ~single_quote ~insert_misc child);
            if insert_misc then Buffer.add_string buf "<!-- c -->"
        | X.Text t ->
            let rendered =
              if use_cdata then serialize_text_cdata t
              else serialize_text_escaped t
            in
            Buffer.add_string buf rendered;
            if insert_misc then Buffer.add_string buf "<?p?>")
      e.children;
    Buffer.add_string buf "</";
    Buffer.add_string buf e.name;
    Buffer.add_char buf '>');
  Buffer.contents buf

type encoding_choice = Utf8_plain | Utf8_bom | Utf16be | Utf16le

let encoding_choice_gen =
  Gen.oneof_list [ Utf8_plain; Utf8_bom; Utf16be; Utf16le ]

let encode_document enc ~with_decl ~with_prolog_misc body =
  let decl =
    if not with_decl then ""
    else
      match enc with
      | Utf8_plain | Utf8_bom ->
          "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
      | Utf16be | Utf16le ->
          "<?xml version='1.0' encoding='utf-16' standalone='no'?>"
  in
  let prolog = if with_prolog_misc then " \r\n<!-- p --><?pi v?>\r" else "" in
  let epilog = if with_prolog_misc then "\r\n<!-- e --><?p?> " else "" in
  let full = decl ^ prolog ^ body ^ epilog in
  match enc with
  | Utf8_plain -> full
  | Utf8_bom -> utf8_bom ^ full
  | Utf16be -> utf16be_of_utf8 full
  | Utf16le -> utf16le_of_utf8 full

let rec check_invariants (e : X.element) =
  let attrs_ok =
    List.for_all (fun (k, v) -> X.attribute k e = Some v) e.attributes
  in
  let expected_children =
    List.filter_map
      (function X.Element c -> Some c | X.Text _ -> None)
      e.children
  in
  let children_helper_ok = X.child_elements e = expected_children in
  let rec no_bad_text = function
    | [] -> true
    | X.Text "" :: _ -> false
    | X.Text _ :: X.Text _ :: _ -> false
    | X.Element c :: rest -> check_invariants c && no_bad_text rest
    | X.Text _ :: rest -> no_bad_text rest
  in
  attrs_ok && children_helper_ok && no_bad_text e.children

let rec tree_depth (e : X.element) =
  List.fold_left
    (fun acc node ->
      match node with
      | X.Text _ -> acc
      | X.Element c -> max acc (1 + tree_depth c))
    1 e.children

let roundtrip_gen =
  let open Gen in
  let* tree = xml_element_gen 3 in
  let* enc = encoding_choice_gen in
  let* with_decl = bool in
  let* with_prolog_misc = bool in
  let* use_cdata = bool in
  let* single_quote = bool in
  let* insert_misc = bool in
  return
    ( tree,
      enc,
      with_decl,
      with_prolog_misc,
      use_cdata,
      single_quote,
      insert_misc )

let ast_roundtrip_property =
  property ~count:300
    ~name:"generated valid XML trees round-trip across encodings and forms"
    ~print:(fun (tree, _, _, _, _, _, _) ->
      Format.asprintf "%a" pp_element tree)
    roundtrip_gen
    (fun ( tree,
           enc,
           with_decl,
           with_prolog_misc,
           use_cdata,
           single_quote,
           insert_misc )
       ->
      let body = serialize_element ~use_cdata ~single_quote ~insert_misc tree in
      let bytes = encode_document enc ~with_decl ~with_prolog_misc body in
      match X.read bytes with
      | Ok parsed -> parsed = tree && check_invariants parsed
      | Error _ -> false)

let max_depth_boundary_property =
  property ~count:200
    ~name:"max_depth accepts exact tree depth and rejects depth - 1"
    ~print:(fun tree -> Format.asprintf "%a" pp_element tree)
    (xml_element_gen 4)
    (fun tree ->
      let d = tree_depth tree in
      let bytes =
        serialize_element ~use_cdata:false ~single_quote:false
          ~insert_misc:false tree
      in
      let at_d = X.read ~max_depth:d bytes in
      let below_d = X.read ~max_depth:(d - 1) bytes in
      at_d = Ok tree
      &&
      match below_d with
      | Error (X.Limit_reached { limit = X.Depth; offset }) ->
          offset >= 0 && offset < String.length bytes && bytes.[offset] = '<'
      | _ -> false)

let flat_elements_doc n =
  let buf = Buffer.create (n * 64) in
  Buffer.add_string buf "<root>";
  for i = 1 to n do
    Printf.bprintf buf "<item id=\"%d\" kind=\"a&amp;b\">text %d &#65;</item>" i
      i
  done;
  Buffer.add_string buf "</root>";
  Buffer.contents buf

let many_attributes_doc n =
  let buf = Buffer.create (n * 16) in
  Buffer.add_string buf "<root";
  for i = 1 to n do
    Printf.bprintf buf " a%d=\"v%d\"" i i
  done;
  Buffer.add_string buf "/>";
  Buffer.contents buf

let long_text_doc n =
  let buf = Buffer.create (n * 12) in
  Buffer.add_string buf "<root>";
  for _ = 1 to n do
    Buffer.add_string buf "ab&lt;cd<![CDATA[ef]]>"
  done;
  Buffer.add_string buf "</root>";
  Buffer.contents buf

let linear_allocation_growth () =
  let check_shape label mk_doc =
    let doc_n = mk_doc 1000 in
    let doc_4n = mk_doc 4000 in
    ignore (Sys.opaque_identity (X.read doc_n));
    let alloc_n =
      Counted_work.words (fun () ->
          match X.read doc_n with
          | Ok r -> r
          | Error f ->
              Alcotest.failf "%s (n=1000) failed: %a" label pp_failure f)
    in
    let alloc_4n =
      Counted_work.words (fun () ->
          match X.read doc_4n with
          | Ok r -> r
          | Error f ->
              Alcotest.failf "%s (n=4000) failed: %a" label pp_failure f)
    in
    Alcotest.(check bool) (label ^ " positive alloc_n") true (alloc_n > 0);
    let ratio = float_of_int alloc_4n /. float_of_int alloc_n in
    if ratio > 6.0 then
      Alcotest.failf
        "%s: allocation ratio %.2f exceeds 6.0 (alloc_1000=%d, alloc_4000=%d)"
        label ratio alloc_n alloc_4n
  in
  check_shape "flat elements with attributes and text" flat_elements_doc;
  check_shape "deeply nested elements" nested_doc;
  check_shape "single element with many attributes" many_attributes_doc;
  check_shape "long text with entities and CDATA" long_text_doc

let unclosed_and_unquoted_values () =
  List.iter
    (fun (label, bytes, offset) ->
      expect_invalid label ~error:X.Syntax ~offset bytes)
    [
      ("unclosed double-quoted attr at EOF", "<a x=\"unclosed", 14);
      ("unclosed single-quoted attr at EOF", "<a x='unclosed", 14);
      ("attr value delimited by a digit", "<a x=1v1/>", 5);
      ("attr without equals sign", "<a x\"1\"/>", 4);
      ("unquoted version", "<?xml version=1.0?><a/>", 14);
      ("version delimited by a letter", "<?xml version=x1.0x?><a/>", 14);
      ("version without equals sign", "<?xml version\"1.0\"?><a/>", 13);
      ("unquoted encoding", "<?xml version=\"1.0\" encoding=UTF-8?><a/>", 29);
      ( "encoding delimited by a letter",
        "<?xml version=\"1.0\" encoding=xUTF-8x?><a/>",
        29 );
      ("unquoted standalone", "<?xml version=\"1.0\" standalone=yes?><a/>", 31);
      ( "standalone delimited by a letter",
        "<?xml version=\"1.0\" standalone=xyesx?><a/>",
        31 );
    ]

let markup_in_content_needs_a_name () =
  List.iter
    (fun (label, bytes, offset) ->
      expect_invalid label ~error:X.Syntax ~offset bytes)
    [
      ("space after < in content", "<a>< </a>", 4);
      ("digit after < in content", "<a><1/></a>", 4);
      ("EOF after < in content", "<a><", 4);
    ];
  expect_invalid ~max_depth:1 "Syntax after < beats depth limit in content"
    ~error:X.Syntax ~offset:4 "<a><1/></a>";
  expect_invalid ~max_depth:0 "Syntax after < beats depth limit at root"
    ~error:X.Syntax ~offset:1 "<1/>";
  expect_limit ~max_depth:1 "depth limit beats later duplicate attribute"
    ~offset:3 "<a><b x=\"1\" x=\"2\"/></a>";
  expect_ok ~max_depth:2 "closed siblings do not add depth"
    (el
       ~children:[ X.Element (el "b"); X.Element (el "c"); X.Element (el "d") ]
       "a")
    "<a><b></b><c></c><d></d></a>"

let encoding_name_characters () =
  let prefix = "<?xml version=\"1.0\" encoding=\"" in
  let offset = String.length prefix in
  let document name = prefix ^ name ^ "\"?><a/>" in
  List.iter
    (fun name ->
      expect_invalid
        ("EncName " ^ name ^ " is well formed")
        ~error:X.Encoding_declaration ~offset (document name))
    [ "A"; "Z"; "a"; "z"; "A09AZaz._-"; "ISO.8859-1" ];
  List.iter
    (fun name ->
      expect_invalid
        ("EncName starting with " ^ name)
        ~error:X.Syntax ~offset (document name))
    [ "@"; "["; "`"; "{" ];
  List.iter
    (fun name ->
      expect_invalid
        ("EncName continuing with " ^ name)
        ~error:X.Syntax ~offset:(offset + 1) (document name))
    [ "A@"; "A["; "A`"; "A{"; "A/"; "A:" ]

let xml_declaration_edges () =
  expect_ok "trailing space after version" (el "a")
    "<?xml version=\"1.0\" ?><a/>";
  expect_ok "trailing space after encoding" (el "a")
    "<?xml version=\"1.0\" encoding=\"UTF-8\" ?><a/>";
  List.iter
    (fun (label, bytes) -> expect_invalid_kind label ~error:X.Syntax bytes)
    [
      ("uppercase VERSION", "<?xml VERSION=\"1.0\"?><a/>");
      ("uppercase ENCODING", "<?xml version=\"1.0\" ENCODING=\"UTF-8\"?><a/>");
      ("uppercase STANDALONE", "<?xml version=\"1.0\" STANDALONE=\"yes\"?><a/>");
    ]

let doctype_edges () =
  expect_invalid "truncated DOCTYPE keyword" ~error:X.Syntax ~offset:8
    "<!DOCTYP><a/>";
  expect_invalid "DOCTYPE keyword at EOF" ~error:X.Document_type_declaration
    ~offset:0 "<!DOCTYPE";
  expect_invalid "DOCTYPE keyword followed by a name character"
    ~error:X.Document_type_declaration ~offset:0 "<!DOCTYPEfoo><a/>";
  expect_ok "DOCTYPE inside a comment" (el "a") "<!-- <!DOCTYPE a> --><a/>";
  expect_ok "DOCTYPE inside a processing instruction" (el "a")
    "<?pi <!DOCTYPE a>?><a/>";
  expect_ok "DOCTYPE inside a CDATA section"
    (el ~children:[ X.Text "<!DOCTYPE a>" ] "a")
    "<a><![CDATA[<!DOCTYPE a>]]></a>"

let utf16_surrogate_edges () =
  let both label units offset =
    expect_invalid ("utf-16be " ^ label) ~error:X.Not_decodable ~offset
      (utf16be_bom ^ utf16be_raw units);
    expect_invalid ("utf-16le " ^ label) ~error:X.Not_decodable ~offset
      (utf16le_bom ^ utf16le_raw units)
  in
  expect_invalid "utf-16be high surrogate then one odd byte"
    ~error:X.Not_decodable ~offset:2 "\xFE\xFF\xD8\x00\xDC";
  expect_invalid "utf-16le high surrogate then one odd byte"
    ~error:X.Not_decodable ~offset:2 "\xFF\xFE\x00\xD8\xDC";
  both "high surrogate followed by U+E000" [ 0xD800; 0xE000 ] 2;
  both "low surrogate followed by low surrogate" [ 0xDC00; 0xDC00 ] 2;
  expect_invalid "utf-16be surrogate pair as the last code units"
    ~error:X.Syntax ~offset:10
    (utf16be_of_codepoints [ 0x3C; 0x61; 0x2F; 0x3E; 0x10000 ]);
  expect_invalid "utf-16le surrogate pair as the last code units"
    ~error:X.Syntax ~offset:10
    (utf16le_of_codepoints [ 0x3C; 0x61; 0x2F; 0x3E; 0x10000 ])

let partial_byte_order_marks () =
  List.iter
    (fun bytes ->
      expect_invalid
        (Printf.sprintf "partial byte order mark %S" bytes)
        ~error:X.Not_decodable ~offset:0 bytes)
    [ "\xFE\x00"; "\xFF\x00"; "\xEF\x00\x00"; "\xEF\xBB\x00" ]

let line_end_at_end_of_text () =
  expect_ok "carriage return as the last byte" (el "a") "<a/>\r";
  expect_ok "carriage return and line feed as the last bytes" (el "a")
    "<a/>\r\n";
  expect_ok "utf-16le carriage return as the last character" (el "a")
    (utf16le_of_utf8 "<a/>\r");
  expect_ok "utf-16be carriage return as the last character" (el "a")
    (utf16be_of_utf8 "<a/>\r")

let character_reference_digits () =
  let text = "j*/*/09" in
  expect_ok "hex digit boundaries in char refs"
    (el ~children:[ X.Text text ] "a")
    "<a>&#x6a;&#x2a;&#x2f;&#x2A;&#x2F;&#x30;&#x39;</a>";
  List.iter
    (fun digit ->
      expect_invalid
        ("hex char ref with " ^ digit)
        ~error:X.Syntax ~offset:6
        ("<a>&#x" ^ digit ^ ";</a>"))
    [ "@"; "`"; "g"; "G"; "/"; ":" ];
  List.iter
    (fun digit ->
      expect_invalid
        ("decimal char ref with " ^ digit)
        ~error:X.Syntax ~offset:5
        ("<a>&#" ^ digit ^ ";</a>"))
    [ "/"; ":"; "a" ];
  List.iter
    (fun reference ->
      expect_invalid
        ("char ref " ^ reference ^ " passes U+10FFFF by one digit")
        ~error:X.Not_a_character ~offset:3
        ("<a>" ^ reference ^ "</a>"))
    [ "&#x10FFFF0;"; "&#11141110;" ]

let right_brackets_in_content () =
  let text s = el ~children:[ X.Text s ] "a" in
  List.iter
    (fun (label, expected, bytes) -> expect_ok label expected bytes)
    [
      ("]]&amp;> in text", text "]]&>", "<a>]]&amp;></a>");
      ("]]&#65;> in text", text "]]A>", "<a>]]&#65;></a>");
      ("&#93;&#93;> in text", text "]]>", "<a>&#93;&#93;></a>");
      ("]]<!-- c -->> in text", text "]]>", "<a>]]<!-- c -->></a>");
      ("]]<?pi?>> in text", text "]]>", "<a>]]<?pi?>></a>");
      ("]]<![CDATA[]]>> in text", text "]]>", "<a>]]<![CDATA[]]>></a>");
      ( "]]<b/>> in text",
        el ~children:[ X.Text "]]"; X.Element (el "b"); X.Text ">" ] "a",
        "<a>]]<b/>></a>" );
      ( "<b/>]> in text",
        el ~children:[ X.Element (el "b"); X.Text "]>" ] "a",
        "<a><b/>]></a>" );
      ("&amp;]> in text", text "&]>", "<a>&amp;]></a>");
      ("]> in text", text "]>", "<a>]></a>");
      ("]> after a character in text", text "x]>", "<a>x]></a>");
      ("]> inside CDATA", text "a]>b", "<a><![CDATA[a]>b]]></a>");
      ("]> at the start of CDATA", text "]>", "<a><![CDATA[]>]]></a>");
    ]

let first_two_byte_character () =
  let c = "\xC2\x80" in
  expect_ok "U+0080 in text and attribute"
    (el ~attributes:[ ("x", c) ] ~children:[ X.Text c ] "a")
    ("<a x=\"" ^ c ^ "\">" ^ c ^ "</a>")

let tests =
  [
    Alcotest.test_case "prolog accepts valid XML declarations" `Quick
      prolog_valid_declarations;
    Alcotest.test_case "prolog rejects invalid XML declarations" `Quick
      prolog_invalid_declarations;
    Alcotest.test_case "prolog rejects malformed EncName as Syntax" `Quick
      prolog_malformed_encname_is_syntax;
    Alcotest.test_case
      "prolog rejects unsupported and mismatched encoding declarations with \
       exact offsets"
      `Quick prolog_encoding_declaration_errors;
    Alcotest.test_case
      "accepts UTF-8 and UTF-16 with valid BOMs and rejects un-BOM'd UTF-16"
      `Quick encodings_and_bom;
    Alcotest.test_case "rejects lone UTF-16 surrogates and odd-length UTF-16"
      `Quick utf16_invalid_sequences;
    Alcotest.test_case "rejects invalid UTF-8 sequences with exact offsets"
      `Quick utf8_invalid_sequences;
    Alcotest.test_case "enforces XML 1.0 Char production boundaries" `Quick
      xml_char_validity;
    Alcotest.test_case "enforces two-pass error precedence" `Quick
      pass_one_precedence;
    Alcotest.test_case
      "rejects DOCTYPE declarations in prolog with Document_type_declaration"
      `Quick forbidden_doctype;
    Alcotest.test_case
      "handles comments, processing instructions, and CDATA sections" `Quick
      comments_pis_and_cdata;
    Alcotest.test_case
      "handles elements, attributes, predefined entities, and character \
       references"
      `Quick elements_attributes_entities_charrefs;
    Alcotest.test_case
      "applies section 2.11 EOL and section 3.3.3 attribute normalization"
      `Quick eol_and_attribute_normalization;
    Alcotest.test_case
      "enforces XML 1.0 Fifth Edition names without XML Namespaces" `Quick
      names_without_namespaces_and_fifth_edition;
    Alcotest.test_case
      "handles deep nesting without stack overflow and enforces max_depth"
      `Quick deep_nesting_and_max_depth;
    Alcotest.test_case
      "attribute and child_elements helpers obey interface contracts" `Quick
      helper_functions;
    Alcotest.test_case
      "parses real JUnit payloads from junit.test-vectors.jsonl" `Quick
      junit_test_vectors_payloads;
    read_is_total_on_arbitrary_bytes;
    max_depth_keeps_or_limits_result;
    ast_roundtrip_property;
    max_depth_boundary_property;
    Alcotest.test_case
      "allocation grows no faster than n log n from n=1000 to n=4000" `Quick
      linear_allocation_growth;
    Alcotest.test_case
      "rejects unclosed and unquoted values and a missing equals sign" `Quick
      unclosed_and_unquoted_values;
    Alcotest.test_case
      "markup in content that is no tag is Syntax before any depth limit" `Quick
      markup_in_content_needs_a_name;
    Alcotest.test_case
      "EncName boundaries decide Syntax or Encoding_declaration" `Quick
      encoding_name_characters;
    Alcotest.test_case
      "XML declaration allows a trailing space and is case sensitive" `Quick
      xml_declaration_edges;
    Alcotest.test_case "DOCTYPE keyword edges in and outside the prolog" `Quick
      doctype_edges;
    Alcotest.test_case "UTF-16 surrogate edges at the end of the bytes" `Quick
      utf16_surrogate_edges;
    Alcotest.test_case "partial byte order marks are UTF-8" `Quick
      partial_byte_order_marks;
    Alcotest.test_case "a carriage return can end the text" `Quick
      line_end_at_end_of_text;
    Alcotest.test_case "character reference digit and range boundaries" `Quick
      character_reference_digits;
    Alcotest.test_case "right brackets end ]]> only in one run of text" `Quick
      right_brackets_in_content;
    Alcotest.test_case "U+0080 is copied as two bytes of UTF-8" `Quick
      first_two_byte_character;
  ]
