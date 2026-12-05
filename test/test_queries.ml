(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_grammars
module G = Grammar_modules

let read_file path = In_channel.with_open_bin path In_channel.input_all

let core =
  lazy
    (match Core.create () with
    | Ok core -> core
    | Error message -> Alcotest.failf "the core did not compile: %s" message)

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Test_queries.text"

let name s = Option.get (Sinter_pack_descriptor.Grammar_name.of_string s)

let grammar_of g bytes =
  match Grammar.decide (Lazy.force core) (name g) bytes with
  | Ok grammar -> grammar
  | Error _ -> Alcotest.failf "the grammar %s is not usable" g

let json =
  lazy
    (grammar_of "json"
       (read_file "fixtures/tree-sitter-json/tree-sitter-json.wasm"))

let rust =
  lazy
    (grammar_of "rust"
       (read_file "fixtures/tree-sitter-rust/tree-sitter-rust.wasm"))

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

let ts_kind_text = function
  | Query.Syntax -> "syntax"
  | Node_type -> "node type"
  | Field -> "field"
  | Capture -> "capture"
  | Structure -> "structure"
  | Language -> "language"

let invalid_text = function
  | Query.Not_utf_8 _ -> "not UTF-8"
  | Tree_sitter { kind; byte_offset } ->
      Printf.sprintf "tree-sitter %s at %d" (ts_kind_text kind) byte_offset
  | Trap msg -> "trap: " ^ msg
  | Unknown_predicate p -> "unknown predicate " ^ p
  | Invalid_predicate_arguments p -> "invalid arguments of " ^ p
  | Invalid_pattern { pattern; detail } ->
      Printf.sprintf "invalid pattern %S: %s" pattern detail
  | Disallowed_capture c -> "disallowed capture " ^ c
  | Invalid_role_quantifier { pattern_index } ->
      Printf.sprintf "invalid role quantifier in pattern %d" pattern_index

let compile_error_text = function
  | Query.Invalid i -> invalid_text i
  | Stopped s -> "stopped at " ^ stop_text s
  | Engine_fault m -> "engine fault: " ^ m

let compile ?limits ?pattern_depth ?pattern_memory grammar kind source =
  Query.compile ?limits ?pattern_depth ?pattern_memory (Lazy.force grammar) kind
    source

let compiled ?limits grammar kind source =
  match compile ?limits grammar kind source with
  | Ok query -> query
  | Error e -> Alcotest.failf "the query %S: %s" source (compile_error_text e)

let case name f = Alcotest.test_case name `Quick f

let refused what ?pattern_depth ?pattern_memory ?limits grammar kind accept
    source =
  match compile ?limits ?pattern_depth ?pattern_memory grammar kind source with
  | Ok _ -> Alcotest.failf "%s: the query %S is valid" what source
  | Error e ->
      if not (accept e) then
        Alcotest.failf "%s: %S gave %s" what source (compile_error_text e)

let ts kind = function
  | Query.Invalid (Tree_sitter { kind = k; _ }) -> k = kind
  | _ -> false

let unknown_predicate = function
  | Query.Invalid (Unknown_predicate _) -> true
  | _ -> false

let wrong_arguments = function
  | Query.Invalid (Invalid_predicate_arguments _) -> true
  | _ -> false

let invalid_pattern p = function
  | Query.Invalid (Invalid_pattern { pattern; _ }) -> pattern = p
  | _ -> false

let disallowed c = function
  | Query.Invalid (Disallowed_capture d) -> c = d
  | _ -> false

let role_quantifier index = function
  | Query.Invalid (Invalid_role_quantifier { pattern_index }) ->
      pattern_index = index
  | _ -> false

(* @verifies packs#validate-packs@r1
   Valid query files of each kind compile against real grammars, with their
   kind, grammar name, and pattern count; the two examples of the term
   query-file compile. *)
let valid_cases =
  [
    case "valid query files of each kind compile" (fun () ->
        List.iter
          (fun (grammar, g, kind, source, patterns) ->
            let q = compiled grammar kind source in
            Alcotest.(check int)
              (source ^ ": patterns") patterns (Query.pattern_count q);
            Alcotest.(check bool) (source ^ ": kind") true (Query.kind q = kind);
            Alcotest.(check string)
              (source ^ ": grammar") g
              (Query.grammar_name q :> string))
          [
            (json, "json", Query.Comment, "(comment) @comment\n", 1);
            (json, "json", Comment, "", 0);
            (json, "json", Comment, "; only a comment\n", 0);
            ( rust,
              "rust",
              Comment,
              "(line_comment) @comment\n(block_comment) @untagged\n",
              2 );
            ( rust,
              "rust",
              Definition,
              "(function_item name: (identifier) @name body: (block) @body) \
               @definition\n\
               (attribute_item) @decoration\n",
              2 );
            ( rust,
              "rust",
              Test,
              "(function_item name: (identifier) @name) @case\n\
               (mod_item name: (identifier) @name) @suite\n\
               ((function_item name: (identifier) @placeholder) @case \
               @label.slow-one)\n",
              3 );
            ( json,
              "json",
              Comment,
              "((comment) @untagged (#match? @untagged \"^/\\\\*\\\\*[^*]\"))\n\
               (comment) @comment\n",
              2 );
            ( json,
              "json",
              Comment,
              "[(comment) (string)] @comment\n\
               ((comment) @_x @comment (#not-eq? @_x \"\"))\n",
              2 );
          ]);
    case "a capture name that starts with _ is allowed in each kind" (fun () ->
        List.iter
          (fun (kind, source) -> ignore (compiled json kind source))
          [
            (Query.Comment, "(array (_) @_any) @comment");
            (Definition, "(pair key: (_) @_ value: (_) @__x) @definition");
            (Test, "(pair key: (_) @_name) @case");
          ]);
    case "each of the ten text predicates is valid with valid arguments"
      (fun () ->
        List.iter
          (fun predicate ->
            ignore
              (compiled json Comment
                 (Printf.sprintf "((array . (_) @_a . (_) @_b) @comment %s)"
                    predicate)))
          [
            "(#eq? @_a @_b)";
            "(#eq? @_a \"x\")";
            "(#not-eq? @_a @_b)";
            "(#not-eq? @_a \"x\")";
            "(#any-eq? @_a @_b)";
            "(#any-eq? @_a \"x\")";
            "(#any-not-eq? @_a @_b)";
            "(#any-not-eq? @_a \"x\")";
            "(#match? @_a \"^a\\\\w*\")";
            "(#not-match? @_a \"\")";
            "(#any-match? @_a \"\\\\p{L}\")";
            "(#any-not-match? @_a \"(?<n>a)\\\\k<n>\")";
            "(#any-of? @_a \"x\")";
            "(#any-of? @_a \"x\" \"y\" \"z\")";
            "(#not-any-of? @_a \"x\")";
            "(#not-any-of? @_a \"x\" \"\")";
          ]);
  ]

(* @verifies packs#{validate-packs@r1, parse-files@r1}
   A byte sequence that breaks any of the five conditions of a valid query
   file is refused: bytes that are not valid UTF-8, a text that is not a
   query for the language, a predicate or directive that is not a text
   predicate with valid arguments, a capture name outside the kind, and role
   quantifiers other than one for one role and zero for the other. *)
let invalid_cases =
  [
    case "a query file that is not valid UTF-8 is refused" (fun () ->
        List.iter
          (refused "not UTF-8" json Comment (function
            | Query.Invalid (Not_utf_8 _) -> true
            | _ -> false))
          [
            "(comment) @comment\xff";
            "\xc3";
            "; \xed\xa0\x80\n(comment) @comment";
          ]);
    case "a text that is not a query of the language is refused" (fun () ->
        refused "syntax" json Comment (ts Syntax) "(comment @comment";
        refused "syntax of a string" json Comment (ts Syntax)
          "((comment) @comment (#eq? @comment \"a\nb\"))";
        refused "node type" json Comment (ts Node_type)
          "(no_such_node) @comment";
        refused "node type of another grammar" json Comment (ts Node_type)
          "(line_comment) @comment";
        refused "field" json Comment (ts Field)
          "(pair nosuchfield: (string)) @comment";
        refused "capture" json Comment (ts Capture)
          "((comment) @comment (#eq? @nope \"x\"))");
    case "a pattern that no tree can match is refused as a structure" (fun () ->
        match compile rust Comment "(identifier (identifier)) @comment" with
        | Error e when ts Structure e -> ()
        | Ok _ -> Alcotest.fail "compiled impossible structure"
        | Error e -> Alcotest.failf "gave %s" (compile_error_text e));
    case "a trap while inspecting a query gives Invalid Trap" (fun () ->
        let bad_fields =
          grammar_of "t"
            (G.grammar
               {
                 G.base with
                 postlude =
                   "(i32.store offset=32 (global.get $mb) (i32.const 1)) \
                    (i32.store offset=60 (global.get $mb) (i32.const -16))";
               })
        in
        match Query.compile bad_fields Comment "(_ f: (_)) @comment" with
        | Error (Invalid (Trap _)) -> ()
        | Ok _ -> Alcotest.fail "compiled with wild field table"
        | Error e -> Alcotest.fail (compile_error_text e));
    case "the byte offset of a tree-sitter error lies inside the query"
      (fun () ->
        let source = "(comment) @comment\n(no_such_node) @comment" in
        match compile json Comment source with
        | Error (Invalid (Tree_sitter { kind = Node_type; byte_offset })) ->
            if byte_offset < 19 || byte_offset > String.length source then
              Alcotest.failf "the offset %d" byte_offset
        | Ok _ -> Alcotest.fail "valid"
        | Error e -> Alcotest.fail (compile_error_text e));
    case "a predicate or directive that is not a text predicate is refused"
      (fun () ->
        List.iter
          (refused "unknown predicate" json Comment unknown_predicate)
          [
            "((comment) @comment (#foo? @comment \"x\"))";
            "((comment) @comment (#is? @comment \"x\"))";
            "((comment) @comment (#lua-match? @comment \"x\"))";
            "((comment) @comment (#set! key \"value\"))";
            "((comment) @comment (#select-adjacent! @comment @comment))";
            "((comment) @comment (#strip! @comment \"x\"))";
            "((comment) @comment (#EQ? @comment \"x\"))";
          ]);
    case "a text predicate with wrong arguments is refused" (fun () ->
        List.iter
          (refused "wrong arguments" json Comment wrong_arguments)
          [
            "((comment) @comment (#eq? @comment))";
            "((comment) @comment (#eq?))";
            "((comment) @comment (#eq? \"a\" @comment))";
            "((comment) @comment (#eq? \"a\" \"b\"))";
            "((comment) @comment (#eq? @comment \"a\" \"b\"))";
            "((comment) @comment (#not-eq? @comment @comment @comment))";
            "((comment) @comment (#any-eq? @comment))";
            "((comment) @comment (#any-not-eq? \"x\" @comment))";
            "((comment) @comment (#match? @comment))";
            "((comment) @comment (#match? @comment @comment))";
            "((comment) @comment (#match? \"a\" @comment))";
            "((comment) @comment (#not-match? @comment \"a\" \"b\"))";
            "((comment) @comment (#any-match? @comment @comment))";
            "((comment) @comment (#any-not-match? @comment))";
            "((comment) @comment (#any-of? @comment))";
            "((comment) @comment (#any-of? @comment @comment))";
            "((comment) @comment (#any-of? @comment \"a\" @comment))";
            "((comment) @comment (#any-of? \"a\" \"b\"))";
            "((comment) @comment (#not-any-of? @comment))";
            "((comment) @comment (#not-any-of? @comment \"a\" @comment))";
          ]);
    case "a match predicate with a pattern that is not valid with the flag u"
      (fun () ->
        List.iter
          (fun (source, pattern) ->
            refused "invalid pattern" json Comment (invalid_pattern pattern)
              source)
          [
            ("((comment) @comment (#match? @comment \"(\"))", "(");
            ("((comment) @comment (#not-match? @comment \"\\\\-\"))", "\\-");
            ("((comment) @comment (#any-match? @comment \"a{\"))", "a{");
            ("((comment) @comment (#any-not-match? @comment \"]\"))", "]");
            ( "((comment) @comment (#match? @comment \"\\\\p{Foo}\"))",
              "\\p{Foo}" );
            ("((comment) @comment (#match? @comment \"(?i)a\"))", "(?i)a");
          ]);
    case "a capture name outside the kind is refused" (fun () ->
        List.iter
          (fun (kind, source, capture) ->
            refused capture json kind (disallowed capture) source)
          [
            (Query.Comment, "(comment) @comment @name", "name");
            (Comment, "(comment) @comment @tagged", "tagged");
            (Comment, "(comment) @comment @Comment", "Comment");
            (Definition, "(pair) @definition @case", "case");
            (Definition, "(pair) @definition @label.x", "label.x");
            (Test, "(pair) @case @body", "body");
            (Test, "(pair) @case @label.", "label.");
            (Test, "(pair) @case @label.-", "label.-");
            (Test, "(pair) @case @label.0", "label.0");
            (Test, "(pair) @case @label.9", "label.9");
            (Test, "(pair) @case @label.0a", "label.0a");
            (Test, "(pair) @case @label.X", "label.X");
            (Test, "(pair) @case @label.1x", "label.1x");
            (Test, "(pair) @case @label.a_b", "label.a_b");
            (Test, "(pair) @case @label.a_", "label.a_");
            (Test, "(pair) @case @label.a.b", "label.a.b");
            (Test, "(pair) @case @labels.a", "labels.a");
          ]);
    case "a test query file may hold label captures and placeholders" (fun () ->
        ignore
          (compiled json Test
             "(pair key: (string (string_content) @placeholder) value: (_) \
              @label.a @label.z @label.a0 @label.z9 @label.a-1 @label.aa \
              @label.az @label.a-) @case"));
    case "each pattern needs exactly one role with the quantifier one"
      (fun () ->
        List.iter
          (fun (kind, source, index) ->
            refused source json kind (role_quantifier index) source)
          [
            (Query.Comment, "(comment)", 0);
            (Comment, "(comment) @_comment", 0);
            (Comment, "(comment) @comment @untagged", 0);
            ( Comment,
              "(comment) @comment\n(document (comment) @comment @untagged)",
              1 );
            (Comment, "(document (comment)* @comment)", 0);
            (Comment, "(document (comment)+ @comment)", 0);
            (Comment, "(document (comment)? @comment)", 0);
            (Comment, "(array (number) @comment (number) @comment)", 0);
            (Comment, "[(comment) @comment (string) @untagged]", 0);
            (Comment, "[(comment) @comment (string)]", 0);
            (Definition, "(pair) @name", 0);
            (Definition, "(pair) @definition @decoration", 0);
            (Definition, "(object (pair)* @decoration)", 0);
            (Test, "(pair) @name", 0);
            (Test, "(pair) @case @suite", 0);
            (Test, "(object (pair)+ @suite)", 0);
            (Test, "(pair) @case\n(pair) @suite\n(pair)", 2);
          ]);
    case "a role captured in every alternative has the quantifier one"
      (fun () ->
        ignore (compiled json Comment "[(comment) @comment (string) @comment]");
        ignore (compiled json Test "[(pair) @case (object (pair) @case)]"));
  ]

(* @verifies packs#{end-parses@r1, validate-packs@r1}
   The validation of a query file ends at its limits: a fuel limit of 0, a
   RegExp group nesting deeper than the allowed depth, and a RegExp
   compilation memory of 0 each stop the validation with that limit, and more
   than 65,535 patterns stop it with Too_many_patterns. *)
let limit_cases =
  [
    case "a query validation under small limits stops" (fun () ->
        let tiny =
          match Limits.make ~fuel:0 ~memory:(256 lsl 20) ~table:1_048_576 with
          | Ok l -> l
          | Error _ -> assert false
        in
        match compile ~limits:tiny json Comment "(comment) @comment" with
        | Error (Stopped Wasm_fuel) -> ()
        | Ok _ -> Alcotest.fail "valid under no fuel"
        | Error e -> Alcotest.fail (compile_error_text e));
    case "a RegExp deeper than the pattern depth stops at Pattern_depth"
      (fun () ->
        let source = "((comment) @comment (#match? @comment \"((a))\"))" in
        (match compile ~pattern_depth:0 json Comment source with
        | Error (Stopped Pattern_depth) -> ()
        | Ok _ -> Alcotest.fail "valid at depth 0"
        | Error e -> Alcotest.fail (compile_error_text e));
        ignore
          (match compile ~pattern_depth:1 json Comment source with
          | Ok q -> q
          | Error e -> Alcotest.fail (compile_error_text e)));
    case "a RegExp compilation with no memory stops at Pattern_memory"
      (fun () ->
        match
          compile ~pattern_memory:0 json Comment
            "((comment) @comment (#match? @comment \"a\"))"
        with
        | Error (Stopped Pattern_memory) -> ()
        | Ok _ -> Alcotest.fail "valid with no memory"
        | Error e -> Alcotest.fail (compile_error_text e));
    Alcotest.test_case "more than 65,535 patterns stop at Too_many_patterns"
      `Slow (fun () ->
        let big =
          match
            Limits.make ~fuel:max_int ~memory:(4 lsl 30) ~table:1_048_576
          with
          | Ok l -> l
          | Error _ -> assert false
        in
        let source n =
          String.concat "" (List.init n (fun _ -> "(comment) @comment\n"))
        in
        match compile ~limits:big json Comment (source 65_536) with
        | Error (Stopped Too_many_patterns) -> ()
        | Ok _ -> Alcotest.fail "65,536 patterns are valid"
        | Error e -> Alcotest.fail (compile_error_text e));
    case "the default query limits scale with the exact byte length" (fun () ->
        let big =
          match
            Limits.make ~fuel:1_000_000_000 ~memory:(5_000 * 65_536)
              ~table:1_048_576
          with
          | Ok l -> l
          | Error _ -> assert false
        in
        let g =
          match
            Grammar.decide ~limits:big (Lazy.force core) (name "t")
              (G.grammar
                 {
                   G.base with
                   prelude =
                     "(drop (memory.grow (i32.sub (i32.const 4097) \
                      (memory.size))))";
                 })
          with
          | Ok g -> g
          | Error _ -> Alcotest.fail "grow grammar not usable"
        in
        (match Query.compile g Comment (String.make 63 ' ') with
        | Error (Stopped Wasm_memory) -> ()
        | Ok _ -> Alcotest.fail "63-byte query succeeded"
        | Error e -> Alcotest.fail (compile_error_text e));
        match Query.compile g Comment (String.make 64 ' ') with
        | Ok _ -> ()
        | Error e -> Alcotest.fail (compile_error_text e));
  ]

let holds ?pattern_steps ?pattern_memory source subject =
  let query = compiled json Comment source in
  let queries = File_parse.make_queries (Lazy.force json) ~comment:query () in
  match
    File_parse.parse ?pattern_steps ?pattern_memory (Lazy.force json) queries
      (text subject)
  with
  | Ok (Parsed nodes) -> nodes.comments <> []
  | Ok Parse_failure -> Alcotest.failf "%S: a parse failure" subject
  | Error (Stopped s) ->
      Alcotest.failf "%S: stopped at %s" subject (stop_text s)
  | Error (Engine_fault m) -> Alcotest.failf "%S: %s" subject m

let check_holds expected source subject =
  Alcotest.(check bool)
    (Printf.sprintf "%s on %s" source subject)
    expected (holds source subject)

let two : (string -> string, unit, string) format =
  "((array . (_) @_x . (_) @_x) @comment %s)"

let first_two : (string -> string, unit, string) format =
  "((array . (_) @_a . (_) @_b) @comment %s)"

let optional : (string -> string, unit, string) format =
  "((array (string)? @_s (number) @_n) @comment %s)"

(* @verifies packs#parse-files@r1
   For each of the ten text predicates, with a string, with strings, and with
   a second capture, the test checks the pair condition, the pairing of nodes
   at the same 1-based index in parse-tree order when the captures hold
   different numbers of nodes, that the six predicates without "any" hold for
   every pair and therefore for zero pairs, and that the four "any"
   predicates need at least one pair. *)
let predicate_cases =
  [
    case "the predicates with a string hold for every pair or for one pair"
      (fun () ->
        List.iter
          (fun (predicate, subject, expected) ->
            check_holds expected (Printf.sprintf two predicate) subject)
          [
            ("(#eq? @_x \"1\")", "[1, 1]", true);
            ("(#eq? @_x \"1\")", "[1, 2]", false);
            ("(#eq? @_x \"1\")", "[2, 1]", false);
            ("(#any-eq? @_x \"1\")", "[1, 2]", true);
            ("(#any-eq? @_x \"1\")", "[2, 1]", true);
            ("(#any-eq? @_x \"1\")", "[2, 2]", false);
            ("(#not-eq? @_x \"1\")", "[2, 3]", true);
            ("(#not-eq? @_x \"1\")", "[2, 1]", false);
            ("(#any-not-eq? @_x \"1\")", "[1, 2]", true);
            ("(#any-not-eq? @_x \"1\")", "[1, 1]", false);
            ("(#match? @_x \"^[12]$\")", "[1, 2]", true);
            ("(#match? @_x \"^1$\")", "[1, 2]", false);
            ("(#any-match? @_x \"^1$\")", "[2, 1]", true);
            ("(#any-match? @_x \"^3$\")", "[2, 1]", false);
            ("(#not-match? @_x \"3\")", "[1, 2]", true);
            ("(#not-match? @_x \"1\")", "[2, 10]", false);
            ("(#any-not-match? @_x \"^1\")", "[1, 2]", true);
            ("(#any-not-match? @_x \"^1\")", "[1, 10]", false);
            ("(#any-of? @_x \"1\" \"2\")", "[1, 2]", true);
            ("(#any-of? @_x \"1\" \"3\")", "[1, 2]", false);
            ("(#any-of? @_x \"2\")", "[2, 2]", true);
            ("(#not-any-of? @_x \"3\" \"4\")", "[1, 2]", true);
            ("(#not-any-of? @_x \"1\" \"3\")", "[2, 1]", false);
            ("(#eq? @_x \"\\\"a\\\"\")", "[\"a\", \"a\"]", true);
            ("(#eq? @_x \"a\")", "[\"a\", \"a\"]", false);
          ]);
    case "the predicates with a second capture compare nodes pair by pair"
      (fun () ->
        List.iter
          (fun (predicate, subject, expected) ->
            check_holds expected (Printf.sprintf first_two predicate) subject)
          [
            ("(#eq? @_a @_b)", "[1, 1]", true);
            ("(#eq? @_a @_b)", "[1, 2]", false);
            ("(#not-eq? @_a @_b)", "[1, 2]", true);
            ("(#not-eq? @_a @_b)", "[2, 2]", false);
            ("(#any-eq? @_a @_b)", "[3, 3]", true);
            ("(#any-eq? @_a @_b)", "[3, 4]", false);
            ("(#any-not-eq? @_a @_b)", "[3, 4]", true);
            ("(#any-not-eq? @_a @_b)", "[4, 4]", false);
            ("(#eq? @_a @_b)", "[\"x\", \"x\"]", true);
          ]);
    case "a node with no partner at its index is not compared" (fun () ->
        let source predicate =
          Printf.sprintf "((array . (_) @_a . (_) @_a . (_) @_b) @comment %s)"
            predicate
        in
        List.iter
          (fun (predicate, subject, expected) ->
            check_holds expected (source predicate) subject)
          [
            ("(#eq? @_a @_b)", "[1, 2, 1]", true);
            ("(#eq? @_a @_b)", "[2, 1, 1]", false);
            ("(#eq? @_b @_a)", "[1, 2, 1]", true);
            ("(#eq? @_b @_a)", "[2, 1, 1]", false);
            ("(#not-eq? @_a @_b)", "[2, 1, 1]", true);
            ("(#not-eq? @_a @_b)", "[1, 2, 1]", false);
            ("(#any-eq? @_a @_b)", "[2, 2, 1]", false);
            ("(#any-eq? @_b @_a)", "[1, 2, 1]", true);
            ("(#any-not-eq? @_a @_b)", "[1, 2, 1]", false);
            ("(#any-not-eq? @_a @_b)", "[2, 1, 1]", true);
          ]);
    case "with zero pairs, the six predicates without any hold" (fun () ->
        List.iter
          (fun predicate ->
            check_holds true (Printf.sprintf optional predicate) "[1]")
          [
            "(#eq? @_s \"x\")";
            "(#not-eq? @_s \"1\")";
            "(#match? @_s \"x\")";
            "(#not-match? @_s \"\")";
            "(#any-of? @_s \"x\")";
            "(#not-any-of? @_s \"\\\"x\\\"\")";
            "(#eq? @_s @_n)";
            "(#not-eq? @_n @_s)";
          ]);
    case "with zero pairs, the four predicates with any do not hold" (fun () ->
        List.iter
          (fun predicate ->
            check_holds false (Printf.sprintf optional predicate) "[1]")
          [
            "(#any-eq? @_s \"x\")";
            "(#any-not-eq? @_s \"x\")";
            "(#any-match? @_s \"\")";
            "(#any-not-match? @_s \"x\")";
            "(#any-eq? @_s @_n)";
            "(#any-not-eq? @_n @_s)";
          ]);
    case "a pattern with several predicates needs all of them" (fun () ->
        let source =
          Printf.sprintf two "(#any-eq? @_x \"1\") (#any-eq? @_x \"2\")"
        in
        check_holds true source "[1, 2]";
        check_holds false source "[1, 1]");
  ]

let string_query : (string -> string, unit, string) format =
  "((array . (string (string_content) @_c)) @comment %s)"

(* @verifies packs#parse-files@r1
   The RegExp of a match predicate takes the flag u and no other flag, and
   searches the whole text of the node as its UTF-16 code units from index 0:
   a character outside the basic plane is one character for the dot, \w and
   \d are ASCII only, \p classes are Unicode, and a lone surrogate escape
   matches no half of a pair. *)
let regexp_cases =
  [
    case "a match predicate follows RegExp with the flag u" (fun () ->
        List.iter
          (fun (pattern, content, expected) ->
            check_holds expected
              (Printf.sprintf string_query
                 (Printf.sprintf "(#match? @_c \"%s\")" pattern))
              (Printf.sprintf "[\"%s\"]" content))
          [
            ("^\\\\w$", "e", true);
            ("^\\\\w$", "\xc3\xa9", false);
            ("^\\\\p{L}$", "\xc3\xa9", true);
            ("^\\\\d$", "\xd9\xa1", false);
            ("^.$", "\xf0\x9f\x98\x80", true);
            ("^..$", "\xf0\x9f\x98\x80", false);
            ("^\\\\u{1F600}$", "\xf0\x9f\x98\x80", true);
            ("\\\\uD83D", "\xf0\x9f\x98\x80", false);
            ("^\\\\uD83D\\\\uDE00$", "\xf0\x9f\x98\x80", true);
            ("b", "abc", true);
            ("^b", "abc", false);
            ("^abc$", "abc", true);
            ("A", "a", false);
            ("(?i:A)", "a", true);
            ("^.{2}$", "\xc3\xa9\xf0\x9f\x98\x80", true);
          ]);
    case "a match on a node holds on its text only" (fun () ->
        check_holds true
          "((array . (number) @_n) @comment (#match? @_n \"^1$\"))" "[1, 2]";
        check_holds false
          "((array . (number) @_n) @comment (#match? @_n \"2\"))" "[1, 2]");
  ]

(* @verifies packs#{end-parses@r1, parse-files@r1}
   A match predicate whose RegExp needs more steps or memory than allowed stops
   the parse with Pattern_steps or Pattern_memory, and gives no nodes. *)
let regexp_limit_cases =
  [
    case "a match predicate that backtracks without end stops" (fun () ->
        let subject = text ("[\"" ^ String.make 30 'a' ^ "!\"]") in
        List.iter
          (fun pred ->
            let query =
              compiled json Comment
                (Printf.sprintf
                   "((string (string_content) @_c) @comment (%s @_c \
                    \"^(a+)+$\"))"
                   pred)
            in
            let queries =
              File_parse.make_queries (Lazy.force json) ~comment:query ()
            in
            (match
               File_parse.parse ~pattern_steps:0 (Lazy.force json) queries
                 subject
             with
            | Error (Stopped Pattern_steps) -> ()
            | Ok _ -> Alcotest.fail (pred ^ ": an outcome")
            | Error (Stopped s) ->
                Alcotest.failf "%s: stopped at %s" pred (stop_text s)
            | Error (Engine_fault m) -> Alcotest.fail m);
            match
              File_parse.parse ~pattern_memory:0 (Lazy.force json) queries
                subject
            with
            | Error (Stopped Pattern_memory) -> ()
            | Ok _ -> Alcotest.fail (pred ^ ": an outcome")
            | Error (Stopped s) ->
                Alcotest.failf "%s: stopped at %s" pred (stop_text s)
            | Error (Engine_fault m) -> Alcotest.fail m)
          [ "#match?"; "#not-match?"; "#any-match?"; "#any-not-match?" ]);
  ]

let word n = String.init 4 (fun k -> Char.chr ((n lsr (8 * k)) land 0xff))

let encode_strings ss =
  String.concat "" (List.map (fun s -> word (String.length s) ^ s) ss)

let encode_inspect_ok ~pattern_count ~capture_names ~string_values ~quantifiers
    ~steps =
  let body =
    word 1 ^ word pattern_count
    ^ word (List.length capture_names)
    ^ word (List.length string_values)
    ^ encode_strings capture_names
    ^ encode_strings string_values
    ^ quantifiers
    ^ String.concat ""
        (List.map
           (fun ps ->
             word (List.length ps)
             ^ String.concat "" (List.map (fun (t, v) -> word t ^ word v) ps))
           steps)
  in
  word (4 + String.length body) ^ body

let decode_inspect_cases =
  [
    case "decode_inspect decodes errors, too many patterns, and valid records"
      (fun () ->
        List.iter
          (fun (code, expected) ->
            let r = word 16 ^ word 0 ^ word code ^ word 7 in
            match Query.decode_inspect r with
            | Some (Inspect_error (kind, 7)) when kind = expected -> ()
            | _ -> Alcotest.failf "code %d" code)
          [
            (1, Query.Syntax);
            (2, Node_type);
            (3, Field);
            (4, Capture);
            (5, Structure);
            (6, Language);
          ];
        Alcotest.(check bool)
          "error code 0" true
          (Option.is_none
             (Query.decode_inspect (word 16 ^ word 0 ^ word 0 ^ word 0)));
        Alcotest.(check bool)
          "error code 7" true
          (Option.is_none
             (Query.decode_inspect (word 16 ^ word 0 ^ word 7 ^ word 0)));
        Alcotest.(check bool)
          "status 0 wrong length" true
          (Option.is_none (Query.decode_inspect (word 12 ^ word 0 ^ word 1)));
        (match Query.decode_inspect (word 8 ^ word 2) with
        | Some Inspect_too_many_patterns -> ()
        | _ -> Alcotest.fail "status 2");
        Alcotest.(check bool)
          "status 2 wrong length" true
          (Option.is_none (Query.decode_inspect (word 12 ^ word 2 ^ word 0)));
        let max_pats =
          encode_inspect_ok ~pattern_count:65_535 ~capture_names:[]
            ~string_values:[] ~quantifiers:""
            ~steps:(List.init 65_535 (fun _ -> []))
        in
        (match Query.decode_inspect max_pats with
        | Some (Inspect_ok { pattern_count = 65_535; _ }) -> ()
        | _ -> Alcotest.fail "65,535 patterns");
        let valid =
          encode_inspect_ok ~pattern_count:1 ~capture_names:[ "comment" ]
            ~string_values:[ "eq?"; "x" ] ~quantifiers:"\x03"
            ~steps:[ [ (2, 0); (1, 0); (2, 1); (0, 0) ] ]
        in
        (match Query.decode_inspect valid with
        | Some (Inspect_ok { pattern_count = 1; _ }) -> ()
        | _ -> Alcotest.fail "valid record");
        List.iter
          (fun (what, r) ->
            Alcotest.(check bool)
              what true
              (Option.is_none (Query.decode_inspect r)))
          [
            ("empty", "");
            ("3 bytes", "abc");
            ("4 bytes", word 4);
            ("7 bytes", word 7 ^ "abc");
            ("declared mismatch", word 10 ^ word 2);
            ("unknown status", word 8 ^ word 3);
            ( "65,536 patterns",
              encode_inspect_ok ~pattern_count:65_536 ~capture_names:[]
                ~string_values:[] ~quantifiers:""
                ~steps:(List.init 65_536 (fun _ -> [])) );
            ( "capture string short by one byte",
              word 24 ^ word 1 ^ word 0 ^ word 1 ^ word 0 ^ word 1 );
            ( "truncated capture string",
              word 24 ^ word 1 ^ word 0 ^ word 1 ^ word 0 ^ word 10 );
            ( "truncated string table",
              word 24 ^ word 1 ^ word 0 ^ word 0 ^ word 1 ^ word 10 );
            ( "non-UTF-8 predicate string",
              encode_inspect_ok ~pattern_count:0 ~capture_names:[]
                ~string_values:[ "\xff" ] ~quantifiers:"" ~steps:[] );
            ( "truncated quantifiers",
              word 28 ^ word 1 ^ word 1 ^ word 1 ^ word 0 ^ word 0 ^ word 0 );
            ( "out-of-bounds capture step",
              encode_inspect_ok ~pattern_count:1 ~capture_names:[ "c" ]
                ~string_values:[] ~quantifiers:"\x03"
                ~steps:[ [ (1, 1) ] ] );
            ( "out-of-bounds string step",
              encode_inspect_ok ~pattern_count:1 ~capture_names:[ "c" ]
                ~string_values:[ "eq?" ] ~quantifiers:"\x03"
                ~steps:[ [ (2, 1) ] ] );
            ( "unknown step type",
              encode_inspect_ok ~pattern_count:1 ~capture_names:[ "c" ]
                ~string_values:[] ~quantifiers:"\x03"
                ~steps:[ [ (3, 0) ] ] );
            ( "truncated step pair",
              word 28 ^ word 1 ^ word 1 ^ word 0 ^ word 0 ^ word 1 ^ word 0 );
            ( "trailing bytes",
              word (String.length valid + 4)
              ^ String.sub valid 4 (String.length valid - 4)
              ^ word 0 );
          ]);
    QCheck_alcotest.to_alcotest ~speed_level:`Quick
      (QCheck2.Test.make ~count:500
         ~name:"decode_inspect never raises on any bytes"
         ~print:(fun s -> Printf.sprintf "%S" s)
         QCheck2.Gen.(
           oneof
             [
               string_size (int_range 0 80);
               map
                 (fun ws ->
                   let body = String.concat "" (List.map word ws) in
                   word (4 + String.length body) ^ body)
                 (list_size (int_range 0 20)
                    (oneof [ int_range 0 8; int_range 0 0xffff_ffff ]));
             ])
         (fun bytes ->
           match Query.decode_inspect bytes with Some _ | None -> true));
  ]

let tests =
  valid_cases @ invalid_cases @ limit_cases @ predicate_cases @ regexp_cases
  @ regexp_limit_cases @ decode_inspect_cases
