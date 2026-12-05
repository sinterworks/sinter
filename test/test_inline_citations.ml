(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_identifiers
open Sinter_markdown_limits
open Test_identifier_lines
open Sinter_inline_citations
module Gen = QCheck2.Gen

let unlimited =
  { Markdown_limits.size = max_int; brackets = max_int; containers = max_int }

let read_unlimited binding text =
  match Inline_citation.read ~limits:unlimited binding text with
  | Ok links -> links
  | Error _ -> Alcotest.fail "unlimited Markdown_limits must not stop any text"

let link_json (link : Inline_citation.link) =
  match link.result with
  | Inline_citation.Not_an_inline_citation ->
      `Assoc [ ("result", str "not an inline citation"); ("values", `Assoc []) ]
  | Inline_citation.Invalid ->
      `Assoc [ ("result", str "invalid"); ("values", `Assoc []) ]
  | Inline_citation.Valid { target; link_text } ->
      `Assoc
        [
          ("result", str "valid");
          ( "values",
            `Assoc (("link-text", str link_text) :: target_values target) );
        ]

let link_results binding string =
  List.map link_json (read_unlimited binding (text_of string))

let give_inline (vector : Vectors.vector) =
  let binding, text = read_input vector in
  `Assoc [ ("values", `Assoc [ ("links", `List (link_results binding text)) ]) ]

(* @verifies identifiers#{inline-citation-vector@r1, give-link-results@r1}
   Each vector supplies a Markdown text and binding and checks the link results
   and extracted values for every link and image in start order. *)
let inline_citation_vectors =
  Vectors.group set ~name:"inline-citations" ~form:"#inline-citation-vector@r1"
    give_inline

let markdown_valid ?(target = []) text =
  `Assoc
    [
      ("result", str "valid");
      ("values", `Assoc (("link-text", str text) :: target));
    ]

let docs ?(revision = "r1") text =
  markdown_valid text ~target:[ slug "docs"; rev revision ]

let invalid_link = `Assoc [ ("result", str "invalid"); ("values", `Assoc []) ]

let not_citation =
  `Assoc [ ("result", str "not an inline citation"); ("values", `Assoc []) ]

let markdown_cases =
  [
    ("1. [x](sinter:docs@r1)", [ docs "x" ]);
    ("   ## [x](sinter:docs@r1)", [ docs "x" ]);
    ("[x](sinter:docs@r1)\n===", [ docs "x" ]);
    ( "# [a](sinter:docs@r1) and [b](sinter:docs@r2)",
      [ docs "a"; docs ~revision:"r2" "b" ] );
    ("~~~\n[x](sinter:docs@r1)\n~~~", []);
    ("    [x](sinter:docs@r1)", []);
    ("<!-- [x](sinter:docs@r1) -->", []);
    ("[x\\](sinter:docs@r1)", []);
    ("[x][r]\n\n[r]: sinter:docs@r1", [ docs "x" ]);
    ("[x]\n\n[x]: <sinter:docs@r1>", [ docs "x" ]);
    ("[x]\n\n[x]: sinter:docs@r1 \"title\"", [ docs "x" ]);
    ("[x]\n\n[x]: sinter:docs\\@r1", [ docs "x" ]);
    ("[x][missing]", []);
    ("> [x][r]\n\n[r]: sinter:docs@r1", [ docs "x" ]);
    ("[x](  sinter:docs@r1  )", [ docs "x" ]);
    ("[x]()", [ not_citation ]);
    ("[x](<>)", [ not_citation ]);
    ("[x](https://example.com)", [ not_citation ]);
    ("[x](sinter)", [ not_citation ]);
    ("[a](sinter:docs@r1) [b](https://example.com)", [ docs "a"; not_citation ]);
    ("![y](https://example.com) [a](sinter:docs@r1)", [ not_citation; docs "a" ]);
    ("[![ ](x)](sinter:docs@r1)", [ invalid_link; not_citation ]);
    ("[![a](x)](sinter:docs@r1)", [ docs "![a](x)"; not_citation ]);
    ( "[![a](i.png)](sinter:x@r1)",
      [
        markdown_valid "![a](i.png)" ~target:[ slug "x"; rev "r1" ];
        not_citation;
      ] );
    ("[![ ](i.png)](sinter:y@r1)", [ invalid_link; not_citation ]);
    ( "[![[a](u)](i)](sinter:docs@r1)",
      [ docs "![[a](u)](i)"; not_citation; not_citation ] );
    ( "[a ![b][c\n    > d]](sinter:x@r1)\n\n[c > d]: i",
      [
        markdown_valid "a ![b][c\n> d]" ~target:[ slug "x"; rev "r1" ];
        not_citation;
      ] );
    ("[a\rb](sinter:docs@r1)", [ docs "a\nb" ]);
    ("[a\r](sinter:docs@r1)", [ docs "a\n" ]);
    ("[a\n](sinter:docs@r1)", [ docs "a\n" ]);
    ("[a  \n](sinter:docs@r1)", [ docs "a  \n" ]);
    ( "\x00\x00\x00 [a](sinter:x@r1) \x00[b\x00](sinter:y@r1)",
      [
        markdown_valid "a" ~target:[ slug "x"; rev "r1" ];
        markdown_valid "b\xef\xbf\xbd" ~target:[ slug "y"; rev "r1" ];
      ] );
    ("<sinter:x@r\x00>", [ invalid_link ]);
    ("[a](sinter:x@r\x00)", [ invalid_link ]);
    ("[`x`](sinter:docs@r1)", [ docs "`x`" ]);
    ("[&amp;](sinter:docs@r1)", [ docs "&amp;" ]);
    ("[\\ ](sinter:docs@r1)", [ docs "\\ " ]);
    ("[&#32;](sinter:docs@r1)", [ invalid_link ]);
    ("[&#9;](sinter:docs@r1)", [ invalid_link ]);
    ("[&#xA0;&#x3000;](sinter:docs@r1)", [ invalid_link ]);
    ("[\xe1\xa0\x8e](sinter:docs@r1)", [ docs "\xe1\xa0\x8e" ]);
    ("[\xe2\x80\x8bx](sinter:docs@r1)", [ docs "\xe2\x80\x8bx" ]);
    ("[*the*](sinter:docs@r1)", [ docs "*the*" ]);
    ("[** **](sinter:docs@r1)", [ docs "** **" ]);
    ("[_ _](sinter:docs@r1)", [ docs "_ _" ]);
    ("[<b>x</b>](sinter:docs@r1)", [ docs "<b>x</b>" ]);
    ("[a [b] c](sinter:docs@r1)", [ docs "a [b] c" ]);
    ("[a\\]b](sinter:docs@r1)", [ docs "a\\]b" ]);
    ("[x](sinter:docs@r1\\))", [ docs ~revision:"r1)" "x" ]);
    ("<Sinter:docs@r1>", [ not_citation ]);
    ("<sinter:docs@r1>", [ docs "sinter:docs@r1" ]);
    ("<sinter:docs@*>", [ docs ~revision:"*" "sinter:docs@*" ]);
    ("- [the\n  limit](sinter:docs@r1)", [ docs "the\nlimit" ]);
    ("> > [a\n> > b](sinter:docs@r1)", [ docs "a\nb" ]);
    ("[a\n\tb](sinter:docs@r1)", [ docs "a\nb" ]);
    ("> [a\r> b](sinter:docs@r1)", [ docs "a\nb" ]);
    ("[a\r\nb](sinter:docs@r1)", [ docs "a\nb" ]);
    ("- [a\n      >b](sinter:docs@r1)", [ docs "a\n>b" ]);
    ("> [a\n>     >b](sinter:docs@r1)", [ docs "a\n>b" ]);
    ("[`a\n    >b`](sinter:docs@r1)", [ docs "`a\n>b`" ]);
    ("> [`a\n> b`](sinter:docs@r1)", [ docs "`a\nb`" ]);
    ("> [<b\n> c>x](sinter:docs@r1)", [ docs "<b\nc>x" ]);
    ("[<b\n    >x](sinter:docs@r1)", [ docs "<b\n>x" ]);
    ("[*a\n    >b*](sinter:docs@r1)", [ docs "*a\n>b*" ]);
    ("[a [b] *c*](sinter:docs@r1)", [ docs "a [b] *c*" ]);
    ("> [a\n>b](sinter:docs@r1)", [ docs "a\nb" ]);
    ("[*a\n    > b*](sinter:docs@r1)", [ docs "*a\n> b*" ]);
    ("[a <b\n    >c](sinter:docs@r1)", [ docs "a <b\n>c" ]);
    ("[a ![i](y\n) b](sinter:docs@r1)", [ docs "a ![i](y\n) b"; not_citation ]);
    ("[**a**](sinter:docs@r1)", [ docs "**a**" ]);
    ("[*&#x200B;*](sinter:docs@r1)", [ invalid_link ]);
    ("[**&#x200B;**](sinter:docs@r1)", [ invalid_link ]);
    ("[**a\n    >b**](sinter:docs@r1)", [ docs "**a\n>b**" ]);
    ("**[x](sinter:docs@r1)**", [ docs "x" ]);
    ("[x]() [a\n    >b](sinter:docs@r1)", [ not_citation; docs "a\n>b" ]);
    ( String.concat "\n" (List.init 40 (fun k -> Printf.sprintf "*w%d*" k))
      ^ "\n[x\n    >y](sinter:docs@r1)",
      [ docs "x\n>y" ] );
    ( "[x\n    >y](sinter:docs@r1)\n"
      ^ String.concat "\n" (List.init 40 (fun k -> Printf.sprintf "*w%d*" k)),
      [ docs "x\n>y" ] );
    (">\t> [a\n>\t> b](sinter:docs@r1)", [ docs "a\nb" ]);
    ("![[x](sinter:docs@r1)](u)", [ not_citation; docs "x" ]);
    ("[a\n    > b](sinter:docs@r1)", [ docs "a\n> b" ]);
    ("\xef\xbb\xbf[x](sinter:docs@r1)", [ docs "x" ]);
    ("a\xef\xbb\xbf[x](sinter:docs@r1)", [ docs "x" ]);
    ("|[x](sinter:docs@r1)|", [ docs "x" ]);
    ( "[x](sinter:req:docs@r1)",
      [ markdown_valid "x" ~target:[ kind "req"; slug "docs"; rev "r1" ] ] );
    ( "[x](sinter:atom:docs@r1)",
      [ markdown_valid "x" ~target:[ kind "atom"; slug "docs"; rev "r1" ] ] );
    ( "[x](sinter:schema:docs#a@r1)",
      [
        markdown_valid "x"
          ~target:[ kind "schema"; slug "docs"; part "a"; rev "r1" ];
      ] );
    ("[x](sinter:finding-class:docs@r1)", [ invalid_link ]);
    ("[x](sinter:docs=r1)", [ invalid_link ]);
    ("[x](sinter:docs#descriptor[offsets])", [ invalid_link ]);
    ("[x](sinter:docs#descriptor[*])", [ invalid_link ]);
    ("<sinter:docs#descriptor[offsets]>", [ invalid_link ]);
    ("<sinter:docs#descriptor[*]>", [ invalid_link ]);
    ( "[x](sinter:atom:gh/42)",
      [ markdown_valid "x" ~target:(kind "atom" :: ext "gh" "42") ] );
    ("[x](sinter:atom:gh@r1)", [ invalid_link ]);
    ("[x](sinter:gh@r1/x)", [ invalid_link ]);
    ("[x](sinter:gh#x/y)", [ invalid_link ]);
    ("[x](sinter:finding-class:gh/42)", [ invalid_link ]);
    ("[x](sinter:docs@r1 'title')", [ docs "x" ]);
    ( "[x](sinter:a/b#c@*)",
      [ markdown_valid "x" ~target:[ slug "a/b"; ns "a"; part "c"; rev "*" ] ]
    );
    ( "[x](sinter:rfc/8259#s)",
      [ markdown_valid "x" ~target:(ext "rfc" "8259" @ [ part "s" ]) ] );
    ("[x](sinter:gh/0)", [ markdown_valid "x" ~target:(ext "gh" "0") ]);
    ("[x](sinter:req:)", [ invalid_link ]);
    ("[the req](sinter:req:0123456789abcdef0123456789abcdef)", [ invalid_link ]);
    ( "[the def](sinter:task-def:0123456789abcdef0123456789abcdef)",
      [ invalid_link ] );
    ("<sinter:approval:0123456789abcdef0123456789abcdef>", [ invalid_link ]);
    ( "[x](sinter:req:0123456789abcdef0123456789abcdef@r1)",
      [
        markdown_valid "x"
          ~target:
            [ kind "req"; slug "0123456789abcdef0123456789abcdef"; rev "r1" ];
      ] );
  ]

(* @verifies identifiers#give-link-results@r1
   Each markdown example gives the exact link result and exact set of values
   that link-result and give-link-results define for its links and images. *)
let markdown_examples =
  check_cases "the text"
    (fun string -> `List (link_results standard_binding string))
    markdown_cases

let blank_characters =
  [
    "\t";
    "\n";
    "\x0c";
    " ";
    "\xc2\xa0";
    "\xe1\x9a\x80";
    "\xe2\x80\x80";
    "\xe2\x80\x81";
    "\xe2\x80\x82";
    "\xe2\x80\x83";
    "\xe2\x80\x84";
    "\xe2\x80\x85";
    "\xe2\x80\x86";
    "\xe2\x80\x87";
    "\xe2\x80\x88";
    "\xe2\x80\x89";
    "\xe2\x80\x8a";
    "\xe2\x80\xaf";
    "\xe2\x81\x9f";
    "\xe3\x80\x80";
    "\xe2\x80\x8b";
    "\xe2\x80\x8c";
    "\xe2\x80\x8d";
    "\xe2\x81\xa0";
    "\xef\xbb\xbf";
  ]

let reference character =
  let d = String.get_utf_8_uchar character 0 in
  let code = Uchar.to_int (Uchar.utf_decode_uchar d) in
  Printf.sprintf "&#x%X;" code

(* @verifies identifiers#give-link-results@r1
   An inline citation whose link text holds only blank characters gives the
   result invalid, and adding a non-blank character makes it valid. *)
let blank_link_text_is_invalid () =
  List.iter
    (fun character ->
      let markdown =
        Printf.sprintf "[%s](sinter:docs@r1)" (reference character)
      in
      check_json markdown (`List [ invalid_link ])
        (`List (link_results standard_binding markdown));
      let markdown =
        Printf.sprintf "[%sx%s](sinter:docs@r1)" (reference character)
          (reference character)
      in
      check_json markdown
        (`List
           [
             docs
               (Printf.sprintf "%sx%s" (reference character)
                  (reference character));
           ])
        (`List (link_results standard_binding markdown)))
    blank_characters

(* @verifies identifiers#give-link-results@r1
   A character outside the blank-character set makes the link text non-blank,
   so the inline citation gives the result valid. *)
let other_characters_are_not_blank () =
  List.iter
    (fun code ->
      let markdown = Printf.sprintf "[&#x%X;](sinter:docs@r1)" code in
      check_json markdown
        (`List [ docs (Printf.sprintf "&#x%X;" code) ])
        (`List (link_results standard_binding markdown)))
    [
      0x0B;
      0x85;
      0x08;
      0x0E;
      0x1F;
      0x21;
      0x9F;
      0xA1;
      0x167F;
      0x1681;
      0x1FFF;
      0x202E;
      0x2030;
      0x205E;
      0x2FFF;
      0x3001;
      0xFEFE;
      0x200E;
      0x2029;
      0x2062;
      0xFFFD;
      0x1F600;
    ]

(* @verifies identifiers#give-link-results@r1
   An autolink inside link text makes the enclosing link text non-blank and
   also produces a link of its own. *)
let autolinks_in_link_text_are_not_blank () =
  List.iter
    (fun autolink ->
      let markdown = Printf.sprintf "[%s](sinter:docs@r1)" autolink in
      check_json markdown
        (`List [ docs autolink; not_citation ])
        (`List (link_results standard_binding markdown)))
    [ "<https://example.com>"; "<a@example.com>" ]

let link_slices_cover_the_link_in_the_text () =
  let slices string =
    List.map
      (fun (link : Inline_citation.link) -> (link.slice.from, link.slice.to_))
      (read_unlimited standard_binding (text_of string))
  in
  Alcotest.(check (list (pair int int)))
    "an inline link"
    [ (0, 19) ]
    (slices "[x](sinter:docs@r1)");
  Alcotest.(check (list (pair int int)))
    "after a byte order mark and wide characters"
    [ (4, 23) ]
    (slices "\xef\xbb\xbf\xc3\xa9\xf0\x9f\x98\x80 [x](sinter:docs@r1)");
  Alcotest.(check (list (pair int int)))
    "an image, a link, and an autolink in link text"
    [ (0, 11); (12, 51); (13, 34) ]
    (slices "![y](https) [<https://example.com>](sinter:docs@r1)");
  Alcotest.(check (list (pair int int)))
    "a reference link"
    [ (0, 6) ]
    (slices "[x][r]\n\n[r]: sinter:docs@r1");
  Alcotest.(check (list (pair int int)))
    "a reference link with an image over two lines in its link text"
    [ (0, 17); (3, 11) ]
    (slices "[a ![i](y\n) b][r]\n\n[r]: sinter:docs@r1");
  Alcotest.(check (list (pair int int)))
    "after a U+0000 and with one inside"
    [ (1, 21) ]
    (slices "\x00[\x00x](sinter:docs@r1)");
  Alcotest.(check (list (pair int int)))
    "multiple U+0000 characters before, between, and inside links"
    [ (4, 20); (22, 39) ]
    (slices "\x00\x00\x00 [a](sinter:x@r1) \x00[b\x00](sinter:y@r1)");
  Alcotest.(check (list (pair int int)))
    "a link immediately followed by U+0000"
    [ (0, 16) ]
    (slices "[a](sinter:x@r1)\x00");
  Alcotest.(check (list (pair int int)))
    "links surrounded by U+0000"
    [ (1, 17); (18, 34) ]
    (slices "\x00[a](sinter:x@r1)\x00[b](sinter:y@r1)\x00");
  Alcotest.(check (list (pair int int)))
    "after a BOM and a U+0000"
    [ (2, 22) ]
    (slices "\xef\xbb\xbf\x00[\x00x](sinter:docs@r1)");
  Alcotest.(check (list (pair int int)))
    "on the second line after a byte order mark"
    [ (4, 23) ]
    (slices "\xef\xbb\xbfa\r\n[x](sinter:docs@r1)");
  Alcotest.(check (list (pair int int)))
    "a link over two lines in a block quote"
    [ (2, 26) ]
    (slices "> [a\r\n> b](sinter:docs@r1)")

let inline_targets_read_their_values () =
  let hex = "0123456789abcdef0123456789abcdef" in
  let acme =
    match Binding.make [ "acme" ] with
    | Ok binding -> binding
    | Error _ -> Alcotest.fail "the binding is valid"
  in
  let wide =
    match Binding.make [ "x" ] with
    | Ok binding -> binding
    | Error _ -> Alcotest.fail "the binding is valid"
  in
  let read binding target =
    match Inline_target.read binding target with
    | Some target -> `Assoc (target_values target)
    | None -> `Null
  in
  List.iter
    (fun (binding, target, want) ->
      check_json target want (read binding target))
    [
      ( standard_binding,
        "req:catalog#size@r2",
        `Assoc [ kind "req"; slug "catalog"; part "size"; rev "r2" ] );
      ( standard_binding,
        "atom:catalog#size@r2",
        `Assoc [ kind "atom"; slug "catalog"; part "size"; rev "r2" ] );
      ( standard_binding,
        "schema:catalog@r1",
        `Assoc [ kind "schema"; slug "catalog"; rev "r1" ] );
      (standard_binding, "finding-class:catalog@r1", `Null);
      (standard_binding, "a/b@*", `Assoc [ slug "a/b"; ns "a"; rev "*" ]);
      (standard_binding, "#size@r1", `Assoc [ part "size"; rev "r1" ]);
      ( standard_binding,
        "spec:rfc/8259#s",
        `Assoc ((kind "spec" :: ext "rfc" "8259") @ [ part "s" ]) );
      (standard_binding, "gh/42@r1", `Null);
      (standard_binding, "gh@r1/x", `Null);
      (standard_binding, "gh#x/y", `Null);
      (standard_binding, "gh/0", `Assoc (ext "gh" "0"));
      (Binding.empty, "gh/42@r1", `Assoc [ slug "gh/42"; ns "gh"; rev "r1" ]);
      (standard_binding, "docs=r1", `Null);
      (standard_binding, "docs[offsets]", `Null);
      (standard_binding, "docs[*]", `Null);
      (standard_binding, "{docs@r1}", `Null);
      (standard_binding, "docs#{a@r1}", `Null);
      (standard_binding, "docs", `Null);
      (standard_binding, "", `Null);
      (standard_binding, "sinter:docs@r1", `Null);
      (standard_binding, "req:" ^ hex, `Null);
      ( standard_binding,
        "req:" ^ hex ^ "@r1",
        `Assoc [ kind "req"; slug hex; rev "r1" ] );
      (acme, "acme/review:" ^ hex, `Assoc (ext "acme" ("review:" ^ hex)));
      (wide, "x/a\"b", `Null);
      (wide, "x/a\\b", `Null);
      (wide, "x/a^b", `Null);
    ]

let one_binding_reads_each_link () =
  let jira =
    match Binding.make [ "jira" ] with
    | Ok binding -> binding
    | Error _ -> Alcotest.fail "the binding is valid"
  in
  let wide =
    match Binding.make [ "x" ] with
    | Ok binding -> binding
    | Error _ -> Alcotest.fail "the binding is valid"
  in
  check_json "an inline citation under the empty binding"
    (`List [ markdown_valid "x" ~target:[ slug "gh/42"; ns "gh"; rev "r2" ] ])
    (`List (link_results Binding.empty "[x](sinter:gh/42@r2)"));
  check_json "a reference image label with indented > under the empty binding"
    (`List
       [
         markdown_valid "a ![b][c\n> d]" ~target:[ slug "x"; rev "r1" ];
         not_citation;
       ])
    (`List
       (link_results Binding.empty
          "[a ![b][c\n    > d]](sinter:x@r1)\n\n[c > d]: i"));
  check_json "an inline citation under the jira binding"
    (`List [ markdown_valid "x" ~target:(ext "jira" "A-1") ])
    (`List (link_results jira "[x](sinter:jira/A-1)"));
  check_json "an inline link rejects a double quote in an external id"
    (`List [ invalid_link ])
    (`List (link_results wide "[x](sinter:x/a\\\"b)"));
  check_json "an inline link rejects a backslash in an external id"
    (`List [ invalid_link ])
    (`List (link_results wide "[x](sinter:x/a\\\\b)"));
  check_json "an autolink rejects a backslash in an external id"
    (`List [ invalid_link ])
    (`List (link_results wide "<sinter:x/a\\b>"));
  check_json "an inline link rejects a caret in an external id"
    (`List [ invalid_link ])
    (`List (link_results wide "[x](sinter:x/a^b)"));
  check_json "an autolink rejects a caret in an external id"
    (`List [ invalid_link ])
    (`List (link_results wide "<sinter:x/a^b>"))

let large_documents_are_read () =
  let nested depth =
    String.make depth '[' ^ "x" ^ String.make depth ']' ^ "(sinter:docs@r1)"
  in
  List.iter
    (fun depth ->
      check_json
        (Printf.sprintf "%d nested brackets" depth)
        (`List
           [
             docs
               (String.make (depth - 1) '[' ^ "x" ^ String.make (depth - 1) ']');
           ])
        (`List (link_results standard_binding (nested depth))))
    [ 1; 2; 5 ];
  let many =
    String.concat " " (List.init 5000 (fun _ -> "[x](sinter:docs@r1)"))
  in
  Alcotest.(check int)
    "many links" 5000
    (List.length (read_unlimited standard_binding (text_of many)));
  let stars = String.concat "" (List.init 5000 (fun _ -> "*a_ ")) in
  Alcotest.(check int)
    "no link in unmatched emphasis" 0
    (List.length (read_unlimited standard_binding (text_of stars)))

let line_texts_hold_no_link () =
  List.iter
    (fun group ->
      List.iter
        (fun (vector : Vectors.vector) ->
          let binding, text = read_input vector in
          Alcotest.(check int)
            (Printf.sprintf "the links of line %d" vector.line)
            0
            (List.length (read_unlimited binding (text_of text))))
        (Vectors.vectors set group))
    [
      "other-lines";
      "declarations";
      "citations";
      "status-tags";
      "directives";
      "examples";
      "continuation-lines";
    ]

let inline_gen =
  let open Gen in
  let* target, values = single_gen ~star:true 0 in
  let* label = one_of [ "x"; "the limit"; "*a*"; "`b`"; "a\nb"; "\xc3\xa9" ] in
  let* form = int_range 0 2 in
  let* escape = bool in
  let punctuation = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~" in
  let escaped =
    concat
      (List.map
         (fun c ->
           if
             (escape || String.contains "()<>\\" c)
             && String.contains punctuation c
           then "\\" ^ String.make 1 c
           else String.make 1 c)
         (List.of_seq (String.to_seq target)))
  in
  let form =
    if form = 2 && (String.contains target '<' || String.contains target '>')
    then 0
    else form
  in
  let destination = "sinter:" ^ target in
  let link_text = label in
  let markdown, link_text =
    match form with
    | 0 -> (Printf.sprintf "[%s](sinter:%s)" label escaped, link_text)
    | 1 -> (Printf.sprintf "[%s][r]\n\n[r]: sinter:%s" label escaped, link_text)
    | _ -> (Printf.sprintf "<%s>" destination, destination)
  in
  return
    ( markdown,
      [
        `Assoc
          [
            ("result", str "valid");
            ("values", `Assoc (("link-text", str link_text) :: values));
          ];
      ] )

let read_links text = `List (link_results standard_binding text)

(* @verifies identifiers#give-link-results@r1
   Each generated inline citation gives the result valid, its exact link text,
   and the exact values of its destination with no extra values. *)
let inline_citations_give_their_values =
  property ~count:300
    ~name:"an inline citation made from the grammar gives its values"
    ~print:print_case inline_gen (same read_links)

let markdown_token_gen =
  one_of
    [
      "[";
      "]";
      "(";
      ")";
      "<";
      ">";
      "!";
      "*";
      "_";
      "`";
      "\\";
      "\n";
      "\r";
      " ";
      "  ";
      "sinter:";
      "docs@r1";
      "gh/42";
      "#";
      "@";
      "&amp;";
      "&#35;";
      "\x00";
      "\xef\xbb\xbf";
      "> ";
      "- ";
      "# ";
      "    ";
      "https://e";
      "x";
      ":";
      "\"t\"";
      "[r]: ";
      "[r]";
      "\xc2\xa0";
      "```";
      "<!--";
      "-->";
    ]

let markdown_gen =
  Gen.map concat
    (Gen.list_size (Gen.int_range 0 24)
       (Gen.oneof [ markdown_token_gen; markdown_token_gen; any_character_gen ]))

let link_invariants string =
  let text = text_of string in
  let body = Text.body text in
  match
    Inline_citation.read ~limits:Markdown_limits.default standard_binding text
  with
  | Error _ -> true
  | Ok links ->
      let rec ordered = function
        | (a : Inline_citation.link) :: (b :: _ as rest) ->
            a.slice.from <= b.slice.from && ordered rest
        | _ -> true
      in
      ordered links
      && List.for_all
           (fun (link : Inline_citation.link) ->
             link.slice.from >= body.from
             &&
             match Text.sub text link.slice with
             | None -> false
             | Some slice ->
                 let source = Text.encode slice in
                 let length = String.length source in
                 length >= 2
                 && List.mem source.[0] [ '['; '!'; '<' ]
                 && List.mem source.[length - 1] [ ')'; ']'; '>' ])
           links

(* @verifies identifiers#give-link-results@r1
   Every returned link covers an actual link or image slice in the document
   body, in start order. *)
let links_cover_slices_in_order =
  property ~count:1500
    ~name:
      "each link of a markdown document covers a slice of its text, in the \
       order of their starts"
    ~print:(Printf.sprintf "%S") markdown_gen link_invariants

let damaged_links_keep_the_invariants =
  property ~count:1000
    ~name:
      "a damaged inline citation still gives links that cover slices in order"
    ~print:(Printf.sprintf "%S") (corrupted inline_gen) link_invariants

let vector_groups = [ inline_citation_vectors ]

let tests =
  Vectors.tests "identifiers" vector_groups
  @ [
      Alcotest.test_case "the texts of the line vectors hold no link" `Quick
        line_texts_hold_no_link;
      Alcotest.test_case "links in CommonMark blocks and inlines" `Quick
        markdown_examples;
      Alcotest.test_case "blank link text is invalid" `Quick
        blank_link_text_is_invalid;
      Alcotest.test_case "other characters are not blank" `Quick
        other_characters_are_not_blank;
      Alcotest.test_case "an autolink in link text is not blank" `Quick
        autolinks_in_link_text_are_not_blank;
      Alcotest.test_case "the slice of a link covers it in the text" `Quick
        link_slices_cover_the_link_in_the_text;
      Alcotest.test_case "an inline target gives its values" `Quick
        inline_targets_read_their_values;
      Alcotest.test_case "the binding decides which link targets are external"
        `Quick one_binding_reads_each_link;
      Alcotest.test_case "large documents are read" `Quick
        large_documents_are_read;
      inline_citations_give_their_values;
      links_cover_slices_in_order;
      damaged_links_keep_the_invariants;
    ]
