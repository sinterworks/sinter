(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_grammars
module G = Grammar_modules
module Gen = QCheck2.Gen
module F = File_parse

let read_file path = In_channel.with_open_bin path In_channel.input_all

let core =
  lazy
    (match Core.create () with
    | Ok core -> core
    | Error message -> Alcotest.failf "the core did not compile: %s" message)

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Test_file_parse.text"

let name s = Option.get (Sinter_pack_descriptor.Grammar_name.of_string s)

let json_bytes =
  lazy (read_file "fixtures/tree-sitter-json/tree-sitter-json.wasm")

let grammar_of g bytes =
  match Grammar.decide (Lazy.force core) (name g) bytes with
  | Ok grammar -> grammar
  | Error _ -> Alcotest.failf "the grammar %s is not usable" g

let json = lazy (grammar_of "json" (Lazy.force json_bytes))

let rust =
  lazy
    (grammar_of "rust"
       (read_file "fixtures/tree-sitter-rust/tree-sitter-rust.wasm"))

let compiled grammar kind source =
  match Query.compile grammar kind source with
  | Ok query -> query
  | Error _ -> Alcotest.failf "the query %S is not valid" source

let queries ?definition ?test grammar comment =
  let grammar = Lazy.force grammar in
  F.make_queries grammar
    ~comment:(compiled grammar Comment comment)
    ?definition:(Option.map (compiled grammar Definition) definition)
    ?test:(Option.map (compiled grammar Test) test)
    ()

let stop_text = function
  | Grammar.Wasm_fuel -> "fuel"
  | Wasm_memory -> "memory"
  | Wasm_table -> "table"
  | Wasm_stack -> "stack"
  | Text_too_long -> "text too long"
  | Query_too_long -> "query too long"
  | Too_many_patterns -> "too many patterns"
  | Match_limit -> "match limit"
  | Pattern_depth -> "pattern depth"
  | Pattern_steps -> "pattern steps"
  | Pattern_memory -> "pattern memory"

let outcome ?limits grammar queries subject =
  match F.parse ?limits (Lazy.force grammar) queries (text subject) with
  | Ok outcome -> outcome
  | Error (Stopped s) ->
      Alcotest.failf "%S: stopped at %s" subject (stop_text s)
  | Error (Engine_fault m) -> Alcotest.failf "%S: %s" subject m

let parsed grammar queries subject =
  match outcome grammar queries subject with
  | Parsed nodes -> nodes
  | Parse_failure -> Alcotest.failf "%S: a parse failure" subject

let case name f = Alcotest.test_case name `Quick f

let slice_text subject (slice : Text.slice) =
  match Text.sub (text subject) slice with
  | Some t -> Text.encode t
  | None ->
      Alcotest.failf "the slice %d-%d is not in %S" slice.from slice.to_ subject

let piece_text = function
  | F.Text_piece t -> "text " ^ Text.encode t
  | Placeholder t -> "placeholder " ^ Text.encode t

let own_text own = String.concat " + " (List.map piece_text own)
let path_text path = String.concat " / " (List.map own_text path)
let kind_text = function F.Test_case -> "case" | Test_suite -> "suite"

let test_text subject (t : F.test_node) =
  Printf.sprintf "%s %s [%s] {%s} in [%s]" (kind_text t.kind)
    (slice_text subject t.slice)
    (own_text t.own_name) (path_text t.name_path)
    (String.concat "; " (List.map string_of_int t.enclosing_suites))

let strictly_increasing orders =
  let rec go = function
    | a :: (b :: _ as rest) -> a < b && go rest
    | _ -> true
  in
  go orders

let check_against_tree grammar subject (nodes : F.nodes) =
  let tree =
    match Grammar.parse (Lazy.force grammar) (text subject) with
    | Ok tree -> tree
    | Error _ -> Alcotest.failf "%S: no parse tree" subject
  in
  let check what order (slice : Text.slice) node_type =
    match Parse_tree.node tree order with
    | None -> Alcotest.failf "%s: no node %d" what order
    | Some n ->
        (match Parse_tree.slice tree n with
        | Some s when s.from = slice.from && s.to_ = slice.to_ -> ()
        | _ -> Alcotest.failf "%s: the slice of node %d" what order);
        if
          not
            (Option.equal Text.equal
               (Parse_tree.node_type tree n)
               (Some node_type))
        then Alcotest.failf "%s: the node type of node %d" what order
  in
  List.iter
    (fun (c : F.comment_node) ->
      check "comment" c.node_order c.slice c.node_type)
    nodes.comments;
  List.iter
    (fun (c : F.definition_node) ->
      check "definition" c.node_order c.slice c.node_type)
    nodes.definitions;
  List.iter
    (fun (c : F.decoration_node) ->
      check "decoration" c.node_order c.slice c.node_type)
    nodes.decorations;
  List.iter
    (fun (c : F.test_node) -> check "test" c.node_order c.slice c.node_type)
    nodes.tests;
  List.iter
    (fun (what, orders) ->
      if not (strictly_increasing orders) then
        Alcotest.failf "%s: the nodes are not in parse-tree order" what)
    [
      ( "comments",
        List.map (fun (c : F.comment_node) -> c.node_order) nodes.comments );
      ( "definitions",
        List.map (fun (c : F.definition_node) -> c.node_order) nodes.definitions
      );
      ( "decorations",
        List.map (fun (c : F.decoration_node) -> c.node_order) nodes.decorations
      );
      ("tests", List.map (fun (c : F.test_node) -> c.node_order) nodes.tests);
    ]

let json_comment_query =
  "((comment) @untagged (#match? @untagged \"^/\\\\*\\\\*[^*]\"))\n\
   (comment) @comment\n"

(* @verifies packs#parse-files@r1
   The comment nodes are the role nodes of the kept matches, each once, in
   parse-tree order, with their node slices and node types; a comment node is
   tagged only when no kept match marks it untagged. *)
let comment_cases =
  [
    case "comment nodes are tagged unless a kept match marks them untagged"
      (fun () ->
        let subject = "// a\n/** doc */\n[1] /* b */\n" in
        let nodes = parsed json (queries json json_comment_query) subject in
        check_against_tree json subject nodes;
        Alcotest.(check (list (pair string bool)))
          "comments"
          [ ("// a", true); ("/** doc */", false); ("/* b */", true) ]
          (List.map
             (fun (c : F.comment_node) ->
               (slice_text subject c.slice, c.tagged))
             nodes.comments);
        Alcotest.(check (list string))
          "node types"
          [ "comment"; "comment"; "comment" ]
          (List.map
             (fun (c : F.comment_node) -> Text.encode c.node_type)
             nodes.comments);
        Alcotest.(check int) "no definitions" 0 (List.length nodes.definitions);
        Alcotest.(check int) "no decorations" 0 (List.length nodes.decorations);
        Alcotest.(check int) "no tests" 0 (List.length nodes.tests));
    case "a node of several patterns is one comment node" (fun () ->
        let subject = "// a\n[1]\n" in
        let nodes =
          parsed json
            (queries json
               "(comment) @comment\n(comment) @comment\n[(comment)] @comment\n")
            subject
        in
        Alcotest.(check (list string))
          "comments" [ "// a" ]
          (List.map
             (fun (c : F.comment_node) -> slice_text subject c.slice)
             nodes.comments));
    case "an untagged pattern alone gives an untagged comment node" (fun () ->
        let subject = "// a\n[1]\n" in
        let nodes = parsed json (queries json "(comment) @untagged") subject in
        Alcotest.(check (list bool))
          "tagged" [ false ]
          (List.map (fun (c : F.comment_node) -> c.tagged) nodes.comments));
    case "any node can be a comment node, in parse-tree order" (fun () ->
        let subject = "[1, [2]]" in
        let nodes =
          parsed json
            (queries json "(array) @comment\n(number) @untagged")
            subject
        in
        check_against_tree json subject nodes;
        Alcotest.(check (list (pair string bool)))
          "comments"
          [ ("[1, [2]]", true); ("1", false); ("[2]", true); ("2", false) ]
          (List.map
             (fun (c : F.comment_node) ->
               (slice_text subject c.slice, c.tagged))
             nodes.comments));
    case "slices leave out the byte order mark and count characters" (fun () ->
        let subject = "\xef\xbb\xbf// \xc3\xa9\xf0\x9f\x98\x80\n[1]" in
        let nodes = parsed json (queries json "(comment) @comment") subject in
        check_against_tree json subject nodes;
        Alcotest.(check (list (pair int int)))
          "slices"
          [ (1, 6) ]
          (List.map
             (fun (c : F.comment_node) -> (c.slice.from, c.slice.to_))
             nodes.comments);
        Alcotest.(check (list string))
          "texts"
          [ "// \xc3\xa9\xf0\x9f\x98\x80" ]
          (List.map
             (fun (c : F.comment_node) -> slice_text subject c.slice)
             nodes.comments));
  ]

let rust_definitions =
  "(function_item name: (identifier) @name body: (block) @body) @definition\n\
   (attribute_item) @decoration\n"

(* @verifies packs#parse-files@r1
   The definition nodes and the decoration nodes are the role nodes of the kept
   matches with those role names, in parse-tree order; a grammar with no
   definition query file has neither. *)
let definition_cases =
  [
    case "the example definition query file gives functions and attributes"
      (fun () ->
        let subject =
          "#[test]\n\
           fn a() {}\n\
           mod m {\n\
          \    #[inline]\n\
          \    fn b(x: u8) {}\n\
           }\n\
           struct S;\n"
        in
        let nodes =
          parsed rust
            (queries rust ~definition:rust_definitions "(line_comment) @comment")
            subject
        in
        check_against_tree rust subject nodes;
        Alcotest.(check (list string))
          "definitions"
          [ "fn a() {}"; "fn b(x: u8) {}" ]
          (List.map
             (fun (d : F.definition_node) -> slice_text subject d.slice)
             nodes.definitions);
        Alcotest.(check (list string))
          "definition types"
          [ "function_item"; "function_item" ]
          (List.map
             (fun (d : F.definition_node) -> Text.encode d.node_type)
             nodes.definitions);
        Alcotest.(check (list string))
          "decorations" [ "#[test]"; "#[inline]" ]
          (List.map
             (fun (d : F.decoration_node) -> slice_text subject d.slice)
             nodes.decorations);
        Alcotest.(check (list string))
          "decoration types"
          [ "attribute_item"; "attribute_item" ]
          (List.map
             (fun (d : F.decoration_node) -> Text.encode d.node_type)
             nodes.decorations));
    case "a grammar with no definition query file has no definition nodes"
      (fun () ->
        let subject = "#[test]\nfn a() {}\n" in
        let nodes =
          parsed rust (queries rust "(function_item) @comment") subject
        in
        Alcotest.(check int) "definitions" 0 (List.length nodes.definitions);
        Alcotest.(check int) "decorations" 0 (List.length nodes.decorations);
        Alcotest.(check int) "comments" 1 (List.length nodes.comments));
    case "a node of two definition patterns is one definition node" (fun () ->
        let subject = "fn a() {}\n" in
        let nodes =
          parsed rust
            (queries rust
               ~definition:
                 "(function_item) @definition\n\
                  (function_item name: (_)) @definition\n\
                  (function_item) @decoration\n"
               "(line_comment) @comment")
            subject
        in
        Alcotest.(check int) "definitions" 1 (List.length nodes.definitions);
        Alcotest.(check int) "decorations" 1 (List.length nodes.decorations));
  ]

let key_name =
  "key: (string [(string_content) @name (escape_sequence) @placeholder]*)"

let suites_and_cases =
  Printf.sprintf
    "(pair %s value: (object)) @suite\n(pair %s value: (number)) @case\n"
    key_name key_name

let tests_of ?(comment = "(comment) @comment") test subject =
  let nodes = parsed json (queries json ~test comment) subject in
  check_against_tree json subject nodes;
  (nodes, List.map (test_text subject) nodes.tests)

(* @verifies packs#parse-files@r1
   The test nodes are the role nodes of the kept matches, each once, in
   parse-tree order; a node is a suite when a kept match names it a suite or
   when it encloses a node with a case match; its own name holds one piece for
   each node captured under name or placeholder, and its name path is the own
   names of the suites that enclose it followed by its own name. *)
let test_cases =
  [
    case "suites and cases give their names, placeholders, and paths" (fun () ->
        let subject =
          "{\"math\": {\"adds\": 1, \"a\\nb\": 2, \"\": 3}, \"top\": 4}"
        in
        let _, got = tests_of suites_and_cases subject in
        Alcotest.(check (list string))
          "tests"
          [
            "suite \"math\": {\"adds\": 1, \"a\\nb\": 2, \"\": 3} [text math] \
             {text math} in []";
            "case \"adds\": 1 [text adds] {text math / text adds} in [0]";
            "case \"a\\nb\": 2 [text a + placeholder \\n + text b] {text math \
             / text a + placeholder \\n + text b} in [0]";
            "case \"\": 3 [] {text math / } in [0]";
            "case \"top\": 4 [text top] {text top} in []";
          ]
          got);
    case "a node that encloses a case is a suite" (fun () ->
        let subject = "{\"a\": {\"b\": {\"c\": 1}}, \"d\": 2}" in
        let _, got =
          tests_of "(pair key: (string (string_content) @name)) @case" subject
        in
        Alcotest.(check (list string))
          "tests"
          [
            "suite \"a\": {\"b\": {\"c\": 1}} [text a] {text a} in []";
            "suite \"b\": {\"c\": 1} [text b] {text a / text b} in [0]";
            "case \"c\": 1 [text c] {text a / text b / text c} in [0; 1]";
            "case \"d\": 2 [text d] {text d} in []";
          ]
          got);
    case "a node that encloses only a suite stays a case" (fun () ->
        let subject = "{\"a\": {\"b\": {}}}" in
        let _, got =
          tests_of
            "(pair key: (string (string_content) @name) value: (object \
             (pair))) @case\n\
             ((pair key: (string (string_content) @name) value: (object) @_o) \
             @suite (#eq? @_o \"{}\"))"
            subject
        in
        Alcotest.(check (list string))
          "tests"
          [
            "case \"a\": {\"b\": {}} [text a] {text a} in []";
            "suite \"b\": {} [text b] {text b} in []";
          ]
          got);
    case "a node with a case and a suite kept match is one suite" (fun () ->
        let subject = "{\"m\": {}, \"n\": 1}" in
        let _, got =
          tests_of
            "(pair key: (string (string_content) @name)) @case\n\
             (pair key: (string (string_content) @name) value: (object)) @suite"
            subject
        in
        Alcotest.(check (list string))
          "tests"
          [
            "suite \"m\": {} [text m] {text m} in []";
            "case \"n\": 1 [text n] {text n} in []";
          ]
          got);
    case "only the first pattern of a role name and role node is kept"
      (fun () ->
        let subject = "{\"x\": 1}" in
        let _, first =
          tests_of
            "(pair key: (string (string_content) @name)) @case\n\
             (pair value: (number) @name) @case"
            subject
        in
        let _, second =
          tests_of
            "(pair value: (number) @name) @case\n\
             (pair key: (string (string_content) @name)) @case"
            subject
        in
        Alcotest.(check (list string))
          "key first"
          [ "case \"x\": 1 [text x] {text x} in []" ]
          first;
        Alcotest.(check (list string))
          "number first"
          [ "case \"x\": 1 [text 1] {text 1} in []" ]
          second);
    case "the matches of one pattern and role node join their names" (fun () ->
        let subject = "{\"a\": 1, \"b\": 2}" in
        let _, got =
          tests_of "(object (pair key: (string (string_content) @name))) @case"
            subject
        in
        Alcotest.(check (list string))
          "tests"
          [
            "case {\"a\": 1, \"b\": 2} [text a + text b] {text a + text b} in \
             []";
          ]
          got);
    case "a node that any kept match captures as a placeholder is a placeholder"
      (fun () ->
        let subject = "{\"m\": {}}" in
        let _, got =
          tests_of
            "(pair key: (string (string_content) @name)) @case\n\
             (pair key: (string (string_content) @placeholder)) @suite"
            subject
        in
        Alcotest.(check (list string))
          "tests"
          [ "suite \"m\": {} [placeholder m] {placeholder m} in []" ]
          got);
    case "label captures and other captures do not change the test nodes"
      (fun () ->
        let subject = "{\"m\": 1}" in
        let _, got =
          tests_of
            "(pair key: (string (string_content) @name @label.x) value: (_) \
             @_v) @case @label.y"
            subject
        in
        Alcotest.(check (list string))
          "tests"
          [ "case \"m\": 1 [text m] {text m} in []" ]
          got);
    case "names keep their text as written and count characters" (fun () ->
        let subject = "\xef\xbb\xbf{\"\xc3\xa9\xf0\x9f\x98\x80\": 1}" in
        let nodes, got = tests_of suites_and_cases subject in
        Alcotest.(check (list string))
          "tests"
          [
            "case \"\xc3\xa9\xf0\x9f\x98\x80\": 1 [text \
             \xc3\xa9\xf0\x9f\x98\x80] {text \xc3\xa9\xf0\x9f\x98\x80} in []";
          ]
          got;
        Alcotest.(check (list (pair int int)))
          "slices"
          [ (2, 9) ]
          (List.map
             (fun (t : F.test_node) -> (t.slice.from, t.slice.to_))
             nodes.tests));
    case "a grammar with no test query file has no test nodes" (fun () ->
        let nodes = parsed json (queries json "(pair) @comment") "{\"a\": 1}" in
        Alcotest.(check int) "tests" 0 (List.length nodes.tests));
    case "equal_name_path compares kinds, texts, and lengths" (fun () ->
        let t s = F.Text_piece (text s) and p s = F.Placeholder (text s) in
        let eq = F.equal_name_path in
        Alcotest.(check bool)
          "same" true
          (eq [ [ t "a"; p "b" ]; [] ] [ [ t "a"; p "b" ]; [] ]);
        Alcotest.(check bool) "kind" false (eq [ [ t "a" ] ] [ [ p "a" ] ]);
        Alcotest.(check bool) "text" false (eq [ [ t "a" ] ] [ [ t "b" ] ]);
        Alcotest.(check bool)
          "pieces" false
          (eq [ [ t "a" ] ] [ [ t "a"; t "" ] ]);
        Alcotest.(check bool)
          "own names" false
          (eq [ [ t "a" ] ] [ [ t "a" ]; [] ]);
        Alcotest.(check bool)
          "split" false
          (eq [ [ t "a"; t "b" ] ] [ [ t "a" ]; [ t "b" ] ]);
        Alcotest.(check bool) "piece" true (F.equal_name_piece (p "x") (p "x"));
        Alcotest.(check bool)
          "piece kind" false
          (F.equal_name_piece (p "x") (t "x")));
  ]

let patched_json =
  lazy
    (let bytes = Lazy.force json_bytes in
     let needle = "\000number\000" in
     let n = String.length bytes and m = String.length needle in
     let rec find k =
       if k + m > n then Alcotest.fail "no symbol name number"
       else if String.sub bytes k m = needle then k
       else find (k + 1)
     in
     let at = find 0 + 5 in
     grammar_of "json"
       (String.mapi (fun k c -> if k = at then '\xff' else c) bytes))

let trap_grammar =
  lazy (grammar_of "t" (G.grammar { G.base with lex_body = "unreachable" }))

(* @verifies packs#{parse-files@r1, end-parses@r1}
   A text has a parse failure, with no nodes, when its root has an error, when
   it has no parse tree because grammar code traps, or when a match captures
   a node under a role name whose symbol name is not valid UTF-8, whatever the
   predicates of the match; such a node under another capture name is no
   failure. *)
let failure_cases =
  [
    case "a text whose root has an error is a parse failure" (fun () ->
        List.iter
          (fun subject ->
            match outcome json (queries json "(comment) @comment") subject with
            | Parse_failure -> ()
            | Parsed _ -> Alcotest.failf "%S parsed" subject)
          [ "[1 2]"; "{\"a\": }"; "[" ]);
    case "a text with no parse tree is a parse failure" (fun () ->
        let g = Lazy.force trap_grammar in
        let q =
          F.make_queries g ~comment:(compiled g Comment "(_) @comment") ()
        in
        match F.parse g q (text "abc") with
        | Ok Parse_failure -> ()
        | Ok (Parsed _) -> Alcotest.fail "parsed"
        | Error (Stopped Wasm_fuel) -> ()
        | Error (Stopped s) -> Alcotest.failf "stopped at %s" (stop_text s)
        | Error (Engine_fault m) -> Alcotest.fail m);
    case "a role node whose symbol name is not valid UTF-8 is a parse failure"
      (fun () ->
        let g = Lazy.force patched_json in
        let run comment subject =
          let q = F.make_queries g ~comment:(compiled g Comment comment) () in
          match F.parse g q (text subject) with
          | Ok Parse_failure -> "failure"
          | Ok (Parsed nodes) ->
              Printf.sprintf "parsed %d" (List.length nodes.comments)
          | Error _ -> "error"
        in
        Alcotest.(check string)
          "a role capture" "failure"
          (run "(array (_) @comment)" "[1]");
        Alcotest.(check string)
          "a role capture that a predicate refuses" "failure"
          (run "((array (_) @comment) (#eq? @comment \"x\"))" "[1]");
        Alcotest.(check string)
          "an untagged role capture" "failure"
          (run "(array (_) @untagged)" "[1]");
        Alcotest.(check string)
          "another capture" "parsed 1"
          (run "(array (_) @_x) @comment" "[1]");
        Alcotest.(check string)
          "no such node in the text" "parsed 1"
          (run "(array (_) @comment)" "[\"a\"]"));
  ]

(* @verifies packs#{end-parses@r1, isolate-grammars@r1}
   File parsing ends at its limits, and the queries of one grammar cannot be
   used with another grammar or in the wrong kind. *)
let use_cases =
  [
    case "a parse under no fuel stops" (fun () ->
        let tiny =
          match Limits.make ~fuel:0 ~memory:(256 lsl 20) ~table:1_048_576 with
          | Ok l -> l
          | Error _ -> assert false
        in
        match
          F.parse ~limits:tiny (Lazy.force json)
            (queries json "(comment) @comment")
            (text "[1]")
        with
        | Error (Stopped Wasm_fuel) -> ()
        | Ok _ -> Alcotest.fail "an outcome"
        | Error (Stopped s) -> Alcotest.failf "stopped at %s" (stop_text s)
        | Error (Engine_fault m) -> Alcotest.fail m);
    case "make_queries refuses a query of another kind or grammar" (fun () ->
        let j = Lazy.force json and r = Lazy.force rust in
        let comment = compiled j Comment "(comment) @comment" in
        let definition = compiled j Definition "(pair) @definition" in
        let test = compiled j Test "(pair) @case" in
        let rust_comment = compiled r Comment "(line_comment) @comment" in
        List.iter
          (fun (what, f) ->
            match f () with
            | exception Invalid_argument _ -> ()
            | _ -> Alcotest.failf "%s did not raise Invalid_argument" what)
          [
            ( "a definition query as comment",
              fun () -> F.make_queries j ~comment:definition () );
            ( "a comment query as definition",
              fun () -> F.make_queries j ~comment ~definition:comment () );
            ( "a comment query as test",
              fun () -> F.make_queries j ~comment ~test:comment () );
            ( "a test query as definition",
              fun () -> F.make_queries j ~comment ~definition:test () );
            ( "a query of rust",
              fun () -> F.make_queries j ~comment:rust_comment () );
            ("a grammar of rust", fun () -> F.make_queries r ~comment ());
          ];
        ignore (F.make_queries j ~comment ~definition ~test ()));
    case "parse and parse_indexed give the same nodes" (fun () ->
        let q = queries json ~test:suites_and_cases json_comment_query in
        let subject = text "// a\n{\"m\": {\"n\": 1}}" in
        let a = F.parse (Lazy.force json) q subject
        and b =
          F.parse_indexed (Lazy.force json) q (Text.Indexed.of_text subject)
        in
        if a <> b then Alcotest.fail "the outcomes differ");
  ]

let rec gen_value depth =
  let leaf = Gen.oneof_list [ "1"; "true"; "\"s\""; "[]"; "{}" ] in
  if depth = 0 then leaf
  else
    Gen.oneof_weighted
      [
        (2, leaf);
        ( 3,
          Gen.map
            (fun pairs ->
              "{"
              ^ String.concat ", "
                  (List.mapi
                     (fun k (key, v) -> Printf.sprintf "\"%s%d\": %s" key k v)
                     pairs)
              ^ "}")
            (Gen.list_size (Gen.int_range 0 3)
               (Gen.pair
                  (Gen.oneof_list [ "k"; "\xc3\xa9"; "" ])
                  (gen_value (depth - 1)))) );
        ( 1,
          Gen.map
            (fun vs -> "[" ^ String.concat ", " vs ^ "]")
            (Gen.list_size (Gen.int_range 0 3) (gen_value (depth - 1))) );
      ]

let gen_json =
  Gen.map3
    (fun bom comment value ->
      (if bom then "\xef\xbb\xbf" else "") ^ comment ^ value)
    Gen.bool
    (Gen.oneof_list [ ""; "// c\n"; "/* d */ "; "/** e */\n// f\n" ])
    (gen_value 3)

let reference subject =
  let tree =
    match Grammar.parse (Lazy.force json) (text subject) with
    | Ok tree -> tree
    | Error _ -> QCheck2.Test.fail_reportf "no tree"
  in
  let all =
    List.init (Parse_tree.node_count tree) (fun k ->
        Option.get (Parse_tree.node tree k))
  in
  let type_of n = Option.map Text.encode (Parse_tree.node_type tree n) in
  let comments =
    List.filter_map
      (fun n ->
        if type_of n = Some "comment" then
          let s = Option.get (Parse_tree.slice tree n) in
          Some
            ( (n :> int),
              not
                (String.length (slice_text subject s) >= 4
                && String.sub (slice_text subject s) 0 3 = "/**"
                && (slice_text subject s).[3] <> '*') )
        else None)
      all
  in
  let pairs = List.filter (fun n -> type_of n = Some "pair") all in
  let key_name n =
    match Parse_tree.children tree n with
    | key :: _ ->
        List.filter_map
          (fun c ->
            if type_of c = Some "string_content" then
              Some
                (F.Text_piece
                   (Option.get
                      (Text.sub (text subject)
                         (Option.get (Parse_tree.slice tree c)))))
            else None)
          (Parse_tree.children tree key)
    | [] -> []
  in
  let suite n =
    List.exists (fun m -> m != n && Parse_tree.encloses tree n m) pairs
  in
  let suites = List.filter suite pairs in
  let tests =
    List.map
      (fun n ->
        let enclosing =
          List.filter (fun s -> Parse_tree.encloses tree s n) suites
        in
        let index s =
          let rec go k = function
            | [] -> -1
            | x :: rest -> if x == s then k else go (k + 1) rest
          in
          go 0 pairs
        in
        ( (n :> int),
          (if suite n then F.Test_suite else Test_case),
          key_name n,
          List.map key_name enclosing @ [ key_name n ],
          List.map index enclosing ))
      pairs
  in
  (comments, tests)

let extraction_follows_the_terms =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:200
       ~name:
         "extracted nodes follow a direct reading of the terms over the parse \
          tree"
       ~print:(fun s -> Printf.sprintf "%S" s)
       gen_json
       (fun subject ->
         let q =
           queries json
             ~test:"(pair key: (string (string_content)? @name)) @case"
             json_comment_query
         in
         let nodes = parsed json q subject in
         check_against_tree json subject nodes;
         let comments, tests = reference subject in
         List.map
           (fun (c : F.comment_node) -> (c.node_order, c.tagged))
           nodes.comments
         = comments
         && List.length nodes.tests = List.length tests
         && List.for_all2
              (fun (t : F.test_node) (order, kind, own, path, enclosing) ->
                t.node_order = order && t.kind = kind
                && F.equal_name_path [ t.own_name ] [ own ]
                && F.equal_name_path t.name_path path
                && t.enclosing_suites = enclosing)
              nodes.tests tests))

let tests =
  comment_cases @ definition_cases @ test_cases @ failure_cases @ use_cases
  @ [ extraction_follows_the_terms ]
