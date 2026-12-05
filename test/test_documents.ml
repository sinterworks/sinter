(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module S = Set_vectors
module V = Documents_vectors
module J = Sinter_json
module Path = Sinter_paths.Path
module Ps = Sinter_paths.Path_set
module Fr = Sinter_documents_extract.File_readers
module Fe = Sinter_documents_extract.File_extraction
module Ft = Sinter_documents_extract.File_test
module Cp = Sinter_documents_extract.Code_parse
module N = Sinter_documents_extract.Markdown_norm
module Tree = Sinter_documents.Tree
module Sr = Sinter_documents.Stream_records
module ML = Sinter_markdown_limits.Markdown_limits
module Obj = Sinter_ontology.Object
module Cid = Sinter_ontology.Content_id
module Gen = QCheck2.Gen

let case name f = Alcotest.test_case name `Quick f

let property ?(count = 200) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text_of s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Test_documents.text_of"

let path_of s =
  match Path.of_text (text_of s) with
  | Ok p -> p
  | Error _ -> invalid_arg ("Test_documents.path_of " ^ s)

let path_text p = Text.encode (Path.to_text p)

let binding =
  lazy
    (match Sinter_identifiers.Binding.make [ "gh" ] with
    | Ok b -> b
    | Error _ -> Alcotest.fail "gh is a valid binding of external-namespaces")

let head =
  lazy
    (match Sinter_findings.Slot_name.of_text (text_of "head") with
    | Some slot -> slot
    | None -> Alcotest.fail "head is a slot name")

let limit_text = function
  | N.Size -> "size"
  | Brackets -> "brackets"
  | Containers -> "containers"

let error_text = function
  | Fe.Markdown_limit l -> "markdown limit " ^ limit_text l
  | Pack_error _ -> "pack error"

let readers pairs =
  match Fr.make (List.map (fun (r, l) -> (r, List.map text_of l)) pairs) with
  | Ok r -> r
  | Error _ -> Alcotest.fail "the binding of file-readers is valid"

let md ?(limits = ML.default) ?(index = 1) path content =
  match
    Fe.extract_markdown ~limits ~binding:(Lazy.force binding)
      ~reader_index:index ~path:(path_of path) ~bytes:content
  with
  | Ok e -> e
  | Error e ->
      Alcotest.failf "%s: the extraction stopped: %s" path (error_text e)

let code ?(limits = ML.default) ?(index = 1) reader path content =
  match
    Fe.extract_code ~limits ~binding:(Lazy.force binding) ~reader_index:index
      ~reader ~path:(path_of path) ~bytes:content
  with
  | Ok e -> e
  | Error e ->
      Alcotest.failf "%s: the extraction stopped: %s" path (error_text e)

let analyze extractions =
  match Tree.analyze extractions with
  | Ok t -> t
  | Error (Repeated_path p) -> Alcotest.failf "a repeated path %s" (path_text p)
  | Error (Markdown_limit l) -> Alcotest.failf "a limit %s" (limit_text l)

let sub content (s : Text.slice) =
  match Text.sub (text_of content) s with
  | Some t -> Text.encode t
  | None -> Alcotest.failf "the slice %d-%d is not in the text" s.from s.to_

let pos (p : Lines.position) = Printf.sprintf "%d:%d" p.line p.column
let check_string = Alcotest.(check string)
let check_int = Alcotest.(check int)
let check_bool = Alcotest.(check bool)
let check_strings = Alcotest.(check (list string))
let check_ints = Alcotest.(check (list int))

let lines_of files path =
  List.find_map
    (fun (p, bytes) ->
      if String.equal p (path_text path) then
        match Text.decode bytes with
        | Ok t -> Some (Lines.of_text t)
        | Error _ -> None
      else None)
    files

let jtext s = J.string (text_of s)

let jobject members =
  match J.object_ (List.map (fun (k, v) -> (text_of k, v)) members) with
  | Some v -> v
  | None -> Alcotest.fail "an object of the test has one key twice"

let members value =
  match value with
  | J.Object m -> List.map (fun (k, v) -> (Text.encode k, v)) m
  | _ -> Alcotest.fail "the value is not an object"

let keys value = List.sort String.compare (List.map fst (members value))
let print_json value = J.canonical_byte_sequence value
let documents_set = S.read "documents"

let give group (vector : Sinter_test_vectors.Test_vector_set.vector) =
  match V.run group vector.input with
  | Ok values -> { S.result = None; values }
  | Error message -> Alcotest.failf "the runner stopped: %s" message

(* @verifies documents#{markdown-vector@r1, vector-encoding@r1, file-readers@r1}
   @verifies documents#{give-read-files@r1, give-file-findings@r1, give-declared-items@r1, give-containment@r1}
   @verifies documents#{give-sites@r1, give-status-tag-items@r1, give-canonical-objects@r1, give-edges@r1}
   @verifies documents#{give-extern-directives@r1, give-tree-findings@r1}
   Each vector of the group markdown gives a tree of Markdown files, the path
   sets of its markdown readers, and the external namespaces. The runner
   extracts each read file, analyzes the tree, and writes the read files,
   items, example objects, sites, edges, status tags, extern directives, and
   findings in the shared encoding; the test fails when any member differs from
   the member values of the vector. *)
let markdown_vectors =
  S.group documents_set ~name:"markdown" ~form:"#markdown-vector@r1"
    (give V.Markdown)

(* @verifies documents#{code-vector@r1, vector-encoding@r1, file-readers@r1, give-tests@r1}
   @verifies documents#{give-read-files@r1, give-file-findings@r1, give-declared-items@r1, give-containment@r1}
   @verifies documents#{give-sites@r1, give-status-tag-items@r1, give-canonical-objects@r1, give-edges@r1}
   @verifies documents#{give-extern-directives@r1, give-tree-findings@r1}
   Each vector of the group code gives a tree with code files, pack readers
   that stand for their comment sigils, foreign tag words, and file parses,
   and the external namespaces. The runner builds a pure code reader for each
   pack and checks every member of values, the tests with their kinds, name
   paths, codes, enclosing suites, and comments included. *)
let code_vectors =
  S.group documents_set ~name:"code" ~form:"#code-vector@r1" (give V.Code)

let vector_groups = [ markdown_vectors; code_vectors ]

let pool =
  [
    [ "**" ];
    [ "docs/"; "!docs/old/" ];
    [ "*.md" ];
    [ "docs/**/*.md" ];
    [ ".sinter/" ];
    [ "a/b" ];
    [ "**/*.rs" ];
    [ "z/"; "!z/y.md" ];
  ]

let valid_set texts =
  match Ps.of_texts (List.map text_of texts) with
  | Error _ -> Alcotest.fail "a path set of the pool has an invalid glob"
  | Ok set -> (
      match Ps.validate set with
      | Ok v -> v
      | Error _ -> Alcotest.fail "a path set of the pool is not valid")

let some_reader = function
  | None -> "none"
  | Some (i, Fr.Markdown) -> Printf.sprintf "%d markdown" i
  | Some (i, Fr.Pack k) -> Printf.sprintf "%d pack %d" i k

let invalid_text = function
  | Ok _ -> "valid"
  | Error (Fr.Invalid_glob { pair; _ }) -> Printf.sprintf "glob %d" pair
  | Error (Invalid_path_set { pair; fault = Repeated_member _ }) ->
      Printf.sprintf "repeated member %d" pair
  | Error (Invalid_path_set { pair; fault = No_plain_member }) ->
      Printf.sprintf "no plain member %d" pair

let make_text pairs =
  invalid_text
    (Fr.make
       (List.map
          (fun (k, l) -> ((Fr.Pack k : int Fr.reader), List.map text_of l))
          pairs))

(* @verifies documents#{file-readers@r1, give-read-files@r1}
   A binding is valid only when every path set is valid. make names the lowest
   1-based pair whose path set fails, whether a glob is invalid or path-set
   validation fails, and keeps the pairs of a valid binding in their order. *)
let file_reader_bindings =
  case "make validates the path sets and names the lowest failing pair"
    (fun () ->
      check_string "the empty binding" "valid" (make_text []);
      check_string "valid sets" "valid"
        (make_text [ (1, [ "**" ]); (2, [ "docs/"; "!docs/old/" ]) ]);
      check_string "a glob error in pair 2" "glob 2"
        (make_text [ (1, [ "**" ]); (2, [ "a?" ]); (3, [ "!x/" ]) ]);
      check_string "a fault in pair 2 before a glob error in pair 3"
        "no plain member 2"
        (make_text [ (1, [ "**" ]); (2, [ "!x/" ]); (3, [ "a?" ]) ]);
      check_string "a repeated member in pair 1" "repeated member 1"
        (make_text [ (1, [ "a/"; "a/" ]); (2, [ "**" ]) ]);
      check_string "two stars in a part" "glob 3"
        (make_text [ (1, [ "a/" ]); (2, [ "b/" ]); (3, [ "a/**b" ]) ]);
      check_string "an empty part" "glob 1" (make_text [ (1, [ "a//b" ]) ]);
      match
        Fr.make [ (Fr.Pack 5, [ text_of "b/" ]); (Markdown, [ text_of "**" ]) ]
      with
      | Error _ -> Alcotest.fail "the binding is valid"
      | Ok binding ->
          let readers =
            List.map
              (fun (r, _) ->
                match r with
                | Fr.Markdown -> "markdown"
                | Pack k -> string_of_int k)
              (Fr.pairs binding)
          in
          check_strings "the pairs in binding order" [ "5"; "markdown" ] readers;
          List.iter
            (fun (path, expected) ->
              check_string path expected
                (some_reader (Fr.reader binding (path_of path))))
            [
              ("b/x.rs", "1 pack 5");
              ("bx", "2 markdown");
              ("c/b/x", "2 markdown");
            ])

(* @verifies documents#{give-read-files@r1, file-readers@r1}
   A path starts with .sinter/ only when it has two or more segments and its
   first segment is .sinter: such a path is no read file even when a path set
   holds it, while a single-segment file named .sinter and paths that only
   contain the segment later are read. *)
let sinter_folder_is_excluded =
  case "paths under .sinter/ are excluded and a file named .sinter is read"
    (fun () ->
      List.iter
        (fun (path, excluded) ->
          check_bool path excluded (Fr.is_excluded_path (path_of path)))
        [
          (".sinter/a.md", true);
          (".sinter/local/a.md", true);
          (".sinter/.sinter", true);
          (".sinter", false);
          ("a/.sinter/b.md", false);
          (".sinterx/a.md", false);
          (".Sinter/a.md", false);
          ("x.sinter/a", false);
        ];
      let binding =
        readers [ (Fr.Pack 3, [ ".sinter/" ]); (Fr.Markdown, [ "**" ]) ]
      in
      List.iter
        (fun (path, reader, read) ->
          check_string ("reader of " ^ path) reader
            (some_reader (Fr.reader binding (path_of path)));
          check_string
            ("read-file reader of " ^ path)
            read
            (some_reader (Fr.read_file_reader binding (path_of path))))
        [
          (".sinter/a.md", "1 pack 3", "none");
          (".sinter/local/x.toml", "1 pack 3", "none");
          (".sinter", "2 markdown", "2 markdown");
          ("a/.sinter/b.md", "2 markdown", "2 markdown");
        ])

let path_gen =
  let segment =
    Gen.oneof_array
      [|
        "a"; "b"; "docs"; "old"; ".sinter"; "x.md"; "y.rs"; "z"; "y.md"; "é.md";
      |]
  in
  Gen.map (String.concat "/") (Gen.list_size (Gen.int_range 1 4) segment)

let binding_gen =
  Gen.list_size (Gen.int_range 0 5)
    (Gen.pair (Gen.int_range 0 3) (Gen.oneof_list pool))

(* @verifies documents#{file-readers@r1, give-read-files@r1}
   For random bindings over valid path sets and random valid paths, reader
   gives the first 1-based pair whose path set holds the path, as a model over
   Path_set.mem computes it, and read_file_reader gives the same reader except
   for paths under .sinter/, for which it gives none. *)
let reader_matches_the_model =
  property ~count:500
    ~name:"the reader is the first pair whose path set holds the path"
    ~print:(fun (pairs, path) ->
      Printf.sprintf "%s | %s"
        (String.concat "; "
           (List.map
              (fun (k, l) -> Printf.sprintf "%d:%s" k (String.concat "," l))
              pairs))
        path)
    (Gen.pair binding_gen path_gen)
    (fun (pairs, path) ->
      let binding = readers (List.map (fun (k, l) -> (Fr.Pack k, l)) pairs) in
      let p = path_of path in
      let rec model i = function
        | [] -> None
        | (k, l) :: rest ->
            if Ps.mem (valid_set l) p then Some (i, Fr.Pack k)
            else model (i + 1) rest
      in
      let expected = model 1 pairs in
      let excluded =
        match String.split_on_char '/' path with
        | ".sinter" :: _ :: _ -> true
        | _ -> false
      in
      String.equal (some_reader (Fr.reader binding p)) (some_reader expected)
      && Bool.equal (Fr.is_excluded_path p) excluded
      && String.equal
           (some_reader (Fr.read_file_reader binding p))
           (some_reader (if excluded then None else expected)))

let slice from to_ = { Text.from; to_ }

let index_of content needle =
  let n = String.length needle and m = String.length content in
  let rec go i =
    if i + n > m then Alcotest.failf "no %S in the text" needle
    else if String.equal (String.sub content i n) needle then i
    else go (i + 1)
  in
  go 0

let span_of content needle =
  let i = index_of content needle in
  slice i (i + String.length needle)

let line_sigils = { Cp.line = [ "//" ]; block = []; inner = [] }

let pure_reader ?(sigils = line_sigils) ?(foreign = []) parses =
  Cp.make_reader ~sigils ~foreign_tag_words:foreign ~parse:(fun path _ ->
      match List.assoc_opt (path_text path) parses with
      | Some outcome -> outcome
      | None -> Alcotest.failf "no parse for %s" (path_text path))

let nodes ?(comments = []) ?(definitions = []) ?(decorations = []) ?(tests = [])
    () =
  Cp.Parsed { Cp.comments; definitions; decorations; tests }

let piece_text = function
  | Cp.Text_piece t -> Text.encode t
  | Placeholder t -> "{" ^ Text.encode t ^ "}"

let name_text name =
  String.concat " / "
    (List.map (fun own -> String.concat "" (List.map piece_text own)) name)

let own s = [ Cp.Text_piece (text_of s) ]

(* @verifies documents#{give-file-findings@r1, give-read-files@r1}
   A code file whose parse is no grammar or parse failure, or whose content is
   not valid UTF-8, is unreadable: its extraction holds one parse-error finding
   with the path as subject and the whole file as location, and no declaration,
   test, site input, normalization state, or file line. A Markdown file that is
   not valid UTF-8 is unreadable in the same way. *)
let unreadable_files =
  case "unreadable files give one parse-error finding and nothing else"
    (fun () ->
      let reader =
        pure_reader
          [ ("lib/a.rs", Cp.No_grammar); ("lib/b.rs", Cp.Parse_failure) ]
      in
      let check_unreadable e path kind =
        check_bool (path ^ " readable") false (Fe.is_readable e);
        check_string (path ^ " path") path (path_text (Fe.path e));
        check_bool (path ^ " kind") true (Fe.file_kind e = kind);
        check_int (path ^ " declarations") 0 (List.length (Fe.declarations e));
        check_int (path ^ " tests") 0 (List.length (Fe.tests e));
        check_int (path ^ " citations") 0 (List.length (Fe.citations e));
        check_int (path ^ " file lines") 0 (Array.length (Fe.file_lines e));
        check_bool (path ^ " norm doc") true (Option.is_none (Fe.norm_doc e));
        check_bool (path ^ " no sites") true (Fe.site_info e = Fe.No_sites);
        match Fe.file_findings e with
        | [ { class_ = Parse_error; subject; location; _ } ] ->
            check_string (path ^ " subject") path
              (Text.encode (Sinter_findings.Subject.to_text subject));
            check_bool (path ^ " location") true
              (Sinter_findings.Location.equal location
                 (Sinter_findings.Location.whole_file (path_of path)))
        | _ -> Alcotest.failf "%s: not one parse-error finding" path
      in
      check_unreadable
        (code ~index:2 reader "lib/a.rs" "// @req a@v1\n")
        "lib/a.rs" Fe.Code;
      check_unreadable
        (code reader "lib/b.rs" "// @req b@v1\n")
        "lib/b.rs" Fe.Code;
      check_unreadable (code reader "lib/c.rs" "// \xff\n") "lib/c.rs" Fe.Code;
      check_unreadable (md "d.md" "@design d@v1\n\xff") "d.md" Fe.Markdown;
      check_unreadable
        (md
           ~limits:{ ML.size = 0; brackets = 0; containers = 0 }
           "e.md" "\xfe[[[")
        "e.md" Fe.Markdown;
      let tree =
        analyze
          [
            code ~index:2 reader "lib/a.rs" "x";
            md "d.md" "\xff";
            md "ok.md" "Text.\n";
          ]
      in
      check_strings "read files"
        [ "d.md 1 false"; "lib/a.rs 2 false"; "ok.md 1 true" ]
        (List.map
           (fun (r : Tree.read_file) ->
             Printf.sprintf "%s %d %b" (path_text r.path) r.reader_index
               r.readable)
           (Tree.read_files tree));
      check_strings "file findings"
        [ "parse-error d.md"; "parse-error lib/a.rs" ]
        (List.map
           (fun f ->
             Printf.sprintf "%s %s"
               (Text.encode
                  (Sinter_findings.Class_slug.to_text
                     (Sinter_findings.Finding_parts.class_slug f)))
               (Text.encode
                  (Sinter_findings.Subject.to_text
                     (Sinter_findings.Finding_parts.subject f))))
           (Tree.file_findings ~tree:(Lazy.force head) tree));
      check_int "no tree finding" 0
        (List.length (Tree.tree_findings ~tree:(Lazy.force head) tree)))

(* @verifies documents#{give-read-files@r1, file-readers@r1}
   extract selects the reader of a path by read_file_reader: it gives no
   extraction for a path that no path set holds or that lies under .sinter/,
   and otherwise an extraction of the kind of the first matching pair with its
   1-based pair index. *)
let extract_selects_the_reader =
  case "extract reads only read files with the reader of the first pair"
    (fun () ->
      let reader =
        pure_reader [ ("lib/a.rs", nodes ()); ("docs/x.rs", nodes ()) ]
      in
      let rs =
        readers
          [
            (Fr.Markdown, [ "docs/" ]);
            (Fr.Pack reader, [ "lib/"; "docs/**/*.rs" ]);
            (Fr.Markdown, [ "**" ]);
          ]
      in
      List.iter
        (fun (path, expected) ->
          let got =
            match
              Fe.extract ~limits:ML.default ~binding:(Lazy.force binding)
                ~readers:rs ~path:(path_of path) ~bytes:"Text.\n"
            with
            | Error e -> error_text e
            | Ok None -> "none"
            | Ok (Some e) ->
                Printf.sprintf "%d %s %s" (Fe.reader_index e)
                  (match Fe.file_kind e with
                  | Markdown -> "markdown"
                  | Code -> "code")
                  (path_text (Fe.path e))
          in
          check_string path expected got)
        [
          ("docs/a.md", "1 markdown docs/a.md");
          ("docs/x.rs", "1 markdown docs/x.rs");
          ("lib/a.rs", "2 code lib/a.rs");
          ("README.md", "3 markdown README.md");
          (".sinter/a.md", "none");
          (".sinter/local/b.md", "none");
          (".sinter", "3 markdown .sinter");
        ];
      let narrow = readers [ (Fr.Markdown, [ "docs/" ]) ] in
      match
        Fe.extract ~limits:ML.default ~binding:(Lazy.force binding)
          ~readers:narrow ~path:(path_of "src/a.md") ~bytes:"x"
      with
      | Ok None -> ()
      | _ -> Alcotest.fail "a path that no path set holds gives no extraction")

(* @verifies documents#{give-tests@r1, give-sites@r1, give-edges@r1}
   A pure reader parses a code file into a test suite that encloses a test
   case and a definition. The extraction gives each test its 1-based index,
   kind, name path, code, positions, enclosing suites, and attached comment
   sequences with their file lines; the tree gives tree-wide indices and test
   IDs, a site for the comment that attaches to the definition only, and edges
   whose sources are those tests and that site. *)
let pure_code_tests =
  case "a pure reader gives tests, comments on tests, and sites" (fun () ->
      let content =
        "// @verifies d#a@v1\n\
         describe(\"s\", () => {\n\
        \  // @cites d@v1\n\
        \  it(\"c ${n}\", () => {});\n\
         });\n\
         // @cites d#a@v1\n\
         function f() {}\n"
      in
      let len = String.length content in
      let suite_from = index_of content "describe" in
      let suite =
        slice suite_from (index_of content "});\n// @cites d#a" + 3)
      in
      let case_from = index_of content "it(" in
      let case_ = slice case_from (index_of content "{});\n});" + 4) in
      let def = slice (index_of content "function") (len - 1) in
      let c1 = span_of content "// @verifies d#a@v1" in
      let c2 = span_of content "// @cites d@v1" in
      let c3 = span_of content "// @cites d#a@v1" in
      let parse =
        nodes
          ~comments:
            [
              { Cp.node_order = 0; slice = c1; tagged = true };
              { node_order = 2; slice = c2; tagged = true };
              { node_order = 4; slice = c3; tagged = true };
            ]
          ~definitions:[ { Cp.node_order = 5; slice = def } ]
          ~tests:
            [
              {
                Cp.node_order = 1;
                slice = suite;
                kind = Test_suite;
                name_path = [ own "s" ];
              };
              {
                node_order = 3;
                slice = case_;
                kind = Test_case;
                name_path =
                  [
                    own "s";
                    [ Text_piece (text_of "c "); Placeholder (text_of "${n}") ];
                  ];
              };
            ]
          ()
      in
      let reader = pure_reader [ ("t/a.test.ts", parse) ] in
      let e = code ~index:2 reader "t/a.test.ts" content in
      check_bool "readable" true (Fe.is_readable e);
      check_bool "no declaration, so no normalization state" true
        (Option.is_none (Fe.norm_doc e));
      check_bool "site seeds keep file lines" true
        (Array.length (Fe.file_lines e) > 0);
      let tests = Fe.tests e in
      check_strings "file tests"
        [
          "1 suite s at 2:1 after 5:4 in [] comments [// @verifies d#a@v1] \
           lines [[0]]";
          "2 case s / c {${n}} at 4:3 after 4:26 in [1] comments [// @cites \
           d@v1] lines [[1]]";
        ]
        (List.map
           (fun (t : Ft.t) ->
             Printf.sprintf
               "%d %s %s at %s after %s in [%s] comments [%s] lines [%s]"
               t.index
               (match t.kind with Test_case -> "case" | Test_suite -> "suite")
               (name_text t.name) (pos t.at) (pos t.after)
               (String.concat ";" (List.map string_of_int t.enclosing_suites))
               (String.concat ";" (List.map (sub content) t.comments))
               (String.concat ";"
                  (List.map
                     (fun l ->
                       "[" ^ String.concat "," (List.map string_of_int l) ^ "]")
                     t.comment_file_lines)))
           tests);
      List.iter
        (fun (t : Ft.t) ->
          check_string "file of a test" "t/a.test.ts" (path_text t.file))
        tests;
      let other = md "a.md" "# A\n@design d@v1\n\n## A\n@req a@v1\n" in
      let tree = analyze [ e; other ] in
      check_strings "tree tests"
        [
          "1 t/a.test.ts#1 file 1 suites [] []";
          "2 t/a.test.ts#2 file 2 suites [1] [t/a.test.ts#1]";
        ]
        (List.map
           (fun (t : Tree.test) ->
             Printf.sprintf "%d %s file %d suites [%s] [%s]" t.index
               (Text.encode t.test_id) t.file_index
               (String.concat ";" (List.map string_of_int t.enclosing_suites))
               (String.concat ";" (List.map Text.encode t.enclosing_suite_ids)))
           (Tree.tests tree));
      check_strings "sites"
        [ "t/a.test.ts [ @cites d#a@v1]" ]
        (List.map
           (fun (s : Tree.site) ->
             Printf.sprintf "%s [%s]" (path_text s.file)
               (String.concat ";" (List.map (sub content) s.lines)))
           (Tree.sites tree));
      check_strings "edges"
        [
          "verifies 1:14 test 1 cited item 2";
          "cites 3:13 test 2 cited item 1";
          "cites 6:11 site 1 cited item 2";
        ]
        (List.filter_map
           (fun (x : Tree.edge) ->
             if String.equal (path_text x.file) "t/a.test.ts" then
               Some
                 (Printf.sprintf "%s %s %s %s"
                    (match x.kind with
                    | Cites -> "cites"
                    | Satisfies -> "satisfies"
                    | Verifies -> "verifies"
                    | Refines -> "refines"
                    | Supersedes -> "supersedes")
                    (pos x.at)
                    (match x.source with
                    | Some (Source_test k) -> Printf.sprintf "test %d" k
                    | Some (Source_site k) -> Printf.sprintf "site %d" k
                    | Some (Source_item k) -> Printf.sprintf "item %d" k
                    | Some (Source_example _) -> "example"
                    | None -> "none")
                    (match x.cited with
                    | Some (Cited_item k) -> Printf.sprintf "cited item %d" k
                    | Some (Cited_external t) -> "external " ^ Text.encode t
                    | None -> "no cited"))
             else None)
           (Tree.edges tree));
      check_int "no finding" 0
        (List.length (Tree.findings ~tree:(Lazy.force head) tree));
      let md_only = md "x.md" "Text.\n" in
      check_int "a markdown file has no test" 0 (List.length (Fe.tests md_only));
      check_bool "equal text pieces" true
        (Cp.equal_name_piece
           (Cp.Text_piece (text_of "a"))
           (Cp.Text_piece (text_of "a")));
      check_bool "unequal text pieces" false
        (Cp.equal_name_piece
           (Cp.Text_piece (text_of "a"))
           (Cp.Text_piece (text_of "b")));
      check_bool "equal placeholder pieces" true
        (Cp.equal_name_piece
           (Cp.Placeholder (text_of "${n}"))
           (Cp.Placeholder (text_of "${n}")));
      check_bool "unequal placeholder pieces" false
        (Cp.equal_name_piece
           (Cp.Placeholder (text_of "${n}"))
           (Cp.Placeholder (text_of "${m}")));
      check_bool "text piece vs placeholder" false
        (Cp.equal_name_piece
           (Cp.Text_piece (text_of "a"))
           (Cp.Placeholder (text_of "a")));
      check_bool "placeholder vs text piece" false
        (Cp.equal_name_piece
           (Cp.Placeholder (text_of "a"))
           (Cp.Text_piece (text_of "a")));
      check_bool "equal name paths" true
        (Cp.equal_name_path
           [
             own "s";
             [ Text_piece (text_of "c "); Placeholder (text_of "${n}") ];
           ]
           [
             own "s";
             [ Text_piece (text_of "c "); Placeholder (text_of "${n}") ];
           ]);
      check_bool "unequal name paths" false
        (Cp.equal_name_path [ own "s" ] [ own "s"; own "c" ]))

let read_file path = In_channel.with_open_bin path In_channel.input_all

let json_wasm =
  lazy (read_file "fixtures/tree-sitter-json/tree-sitter-json.wasm")

let core =
  lazy
    (match Sinter_grammars.Core.create () with
    | Ok core -> core
    | Error message -> Alcotest.failf "the core did not compile: %s" message)

let write path bytes =
  let rec make dir =
    if not (Sys.file_exists dir) then (
      make (Filename.dirname dir);
      Sys.mkdir dir 0o755)
  in
  make (Filename.dirname path);
  Out_channel.with_open_bin path (fun channel ->
      Out_channel.output_string channel bytes)

let json_pack root =
  write
    (Filename.concat root "pack.toml")
    (Printf.sprintf
       "sinter-spec = \"1.0\"\n\
        name = \"json\"\n\
        version = \"1.0.0\"\n\
        license = \"MIT\"\n\
        name-separator = \".\"\n\
        [comments]\n\
        line = [\"//\"]\n\
        [[grammar]]\n\
        name = \"json\"\n\
        sha256 = \"%s\"\n\
        license = \"MIT\"\n\
        names = [\"*.json\"]\n"
       (Sinter_hashes.Hash.compute (Lazy.force json_wasm) :> string));
  write (Filename.concat root "grammars/json.wasm") (Lazy.force json_wasm);
  write (Filename.concat root "queries/json/tags.scm") "(comment) @comment\n";
  write
    (Filename.concat root "queries/json/tests.scm")
    "(pair key: (string (string_content) @name) value: (object)) @suite\n\
     (pair key: (string (string_content) @name) value: (number) @placeholder) \
     @case\n";
  write
    (Filename.concat root "queries/json/definitions.scm")
    "(pair value: (array)) @definition\n(pair value: (true)) @decoration\n"

let opened root =
  match Sinter_packs.Pack.open_directory (Lazy.force core) ~root with
  | Ok pack -> pack
  | Error _ -> Alcotest.fail "the JSON pack does not open"

let json_file =
  "{\n\
  \  // @verifies d#a@v1\n\
  \  \"suite\": {\n\
  \    // @cites d@v1\n\
  \    \"case\": 1\n\
  \  },\n\
  \  // @cites d#a@v1\n\
  \  \"flag\": true,\n\
  \  \"list\": []\n\
   }\n"

let design_file = "# D\n@design d@v1\nIntro.\n\n## A\n@req a@v1\nRule.\n"

(* @verifies documents#{give-tests@r1, give-file-findings@r1, give-edges@r1, give-sites@r1}
   A real JSON language pack, opened from a folder, parses a code file: the
   comment sigils come from its descriptor, its test query gives a test suite
   that encloses a test case, its definition query gives a definition, and
   the comments that attach to the tests become comments on those tests while
   the comment on the definition makes a site. A file that its grammars do not
   match and a file with a syntax error are unreadable, and a grammar limit
   stops the extraction with a pack error. *)
let real_pack_extraction =
  case "a real JSON pack gives tests, comments, sites, and pack errors"
    (fun () ->
      Fixture.with_temporary_folder (fun root ->
          json_pack root;
          let pack = opened root in
          let reader = Cp.of_pack pack in
          let sigils = Cp.sigils reader in
          check_strings "line sigils" [ "//" ] sigils.line;
          check_int "block pairs" 0 (List.length sigils.block);
          check_strings "inner sigils" [] sigils.inner;
          check_strings "foreign tag words" [] (Cp.foreign_tag_words reader);
          let from_descriptor =
            Cp.comment_sigils_of_descriptor (Sinter_packs.Pack.descriptor pack)
          in
          check_strings "descriptor line sigils" [ "//" ] from_descriptor.line;
          (match
             Cp.parse reader (path_of "tests/t.json")
               (Text.Indexed.of_text (text_of json_file))
           with
          | Ok (Parsed n) ->
              check_int "comments" 3 (List.length n.comments);
              check_int "definitions" 1 (List.length n.definitions);
              check_int "decorations" 1 (List.length n.decorations);
              check_int "tests" 2 (List.length n.tests)
          | Ok _ -> Alcotest.fail "the JSON file does not parse"
          | Error _ -> Alcotest.fail "a pack error");
          let rs =
            readers
              [ (Fr.Markdown, [ "docs/" ]); (Fr.Pack reader, [ "tests/" ]) ]
          in
          let extract path bytes =
            match
              Fe.extract ~limits:ML.default ~binding:(Lazy.force binding)
                ~readers:rs ~path:(path_of path) ~bytes
            with
            | Ok (Some e) -> e
            | Ok None -> Alcotest.failf "%s is no read file" path
            | Error e -> Alcotest.failf "%s: %s" path (error_text e)
          in
          let t = extract "tests/t.json" json_file in
          check_int "reader index" 2 (Fe.reader_index t);
          check_bool "readable" true (Fe.is_readable t);
          let tree =
            analyze
              [
                extract "docs/d.md" design_file;
                t;
                extract "tests/x.txt" "// @req x@v1\n";
                extract "tests/bad.json" "[1 2]";
              ]
          in
          check_strings "tests"
            [
              "suite suite code \"suite\"... suites [] comments [// @verifies \
               d#a@v1]";
              "case suite / case{1} code \"case\": 1 suites [1] comments [// \
               @cites d@v1]";
            ]
            (List.map
               (fun (x : Tree.test) ->
                 let code = sub json_file x.code in
                 let code =
                   if String.length code > 12 then String.sub code 0 7 ^ "..."
                   else code
                 in
                 Printf.sprintf "%s %s code %s suites [%s] comments [%s]"
                   (match x.kind with
                   | Test_case -> "case"
                   | Test_suite -> "suite")
                   (name_text x.name) code
                   (String.concat ";"
                      (List.map string_of_int x.enclosing_suites))
                   (String.concat ";"
                      (List.map
                         (fun s -> String.trim (sub json_file s))
                         x.comments)))
               (Tree.tests tree));
          check_strings "test IDs"
            [ "tests/t.json#1"; "tests/t.json#2" ]
            (List.map
               (fun (x : Tree.test) -> Text.encode x.test_id)
               (Tree.tests tree));
          check_strings "edge sources"
            [ "test 1"; "test 2"; "site 1" ]
            (List.filter_map
               (fun (x : Tree.edge) ->
                 if String.equal (path_text x.file) "tests/t.json" then
                   Some
                     (match x.source with
                     | Some (Source_test k) -> Printf.sprintf "test %d" k
                     | Some (Source_site k) -> Printf.sprintf "site %d" k
                     | _ -> "other")
                 else None)
               (Tree.edges tree));
          check_strings "unreadable files"
            [ "tests/bad.json"; "tests/x.txt" ]
            (List.map
               (fun f ->
                 Text.encode
                   (Sinter_findings.Subject.to_text
                      (Sinter_findings.Finding_parts.subject f)))
               (Tree.file_findings ~tree:(Lazy.force head) tree));
          let tiny =
            match
              Sinter_grammars.Limits.make ~fuel:0 ~memory:(256 lsl 20)
                ~table:1_048_576
            with
            | Ok l -> l
            | Error _ -> Alcotest.fail "the limits are valid"
          in
          let stopped = Cp.of_pack ~limits:tiny pack in
          (match
             Fe.extract_code ~limits:ML.default ~binding:(Lazy.force binding)
               ~reader_index:1 ~reader:stopped ~path:(path_of "tests/t.json")
               ~bytes:json_file
           with
          | Error (Pack_error (Stopped (Grammar_limit Wasm_fuel))) -> ()
          | Error (Pack_error _) -> Alcotest.fail "another pack error"
          | Error (Markdown_limit _) -> Alcotest.fail "a markdown limit"
          | Ok _ -> Alcotest.fail "an extraction under no fuel");
          let stop_binding = readers [ (Fr.Pack stopped, [ "**" ]) ] in
          match
            Fe.extract ~limits:ML.default ~binding:(Lazy.force binding)
              ~readers:stop_binding ~path:(path_of "tests/t.json")
              ~bytes:json_file
          with
          | Error (Pack_error (Stopped (Grammar_limit Wasm_fuel))) -> ()
          | Error _ -> Alcotest.fail "extract gives another error"
          | Ok _ -> Alcotest.fail "extract gives an extraction under no fuel"))

let tight = { ML.default with size = ML.default.size }

(* @verifies documents#{give-file-findings@r1, give-canonical-objects@r1}
   Every Markdown parse checks the limits first: a Markdown file larger than
   the size limit, deeper in brackets or containers than their limits, stops
   the extraction with that limit, and so does a code tag text whose Markdown
   document is too deep, while the default limits read the same files. *)
let extraction_limits =
  case "markdown limits stop the extraction of markdown and code files"
    (fun () ->
      let stop limits path content expected =
        match
          Fe.extract_markdown ~limits ~binding:(Lazy.force binding)
            ~reader_index:1 ~path:(path_of path) ~bytes:content
        with
        | Error e -> check_string path expected (error_text e)
        | Ok _ -> Alcotest.failf "%s: no stop" path
      in
      let big =
        "# D\n@design d@v1\n"
        ^ String.concat "" (List.init 20 (fun _ -> "Text.\n"))
      in
      stop { tight with size = 40 } "big.md" big "markdown limit size";
      stop
        { tight with brackets = 2 }
        "b.md" "See [a [b [c [d]]]](x).\n" "markdown limit brackets";
      stop
        { tight with containers = 2 }
        "c.md" "> > > > deep\n" "markdown limit containers";
      stop
        { tight with containers = 2 }
        "l.md" "- a\n  - b\n    - c\n      - d\n" "markdown limit containers";
      ignore (md "big.md" big);
      ignore (md "b.md" "See [a [b [c [d]]]](x).\n");
      ignore (md "c.md" "> > > > deep\n");
      let content = "// @req q#r@v1\n// > > > > deep [a [b [c]]](d)\n" in
      let reader =
        pure_reader
          [
            ( "a.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length content - 1);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      (match
         Fe.extract_code
           ~limits:{ tight with containers = 2 }
           ~binding:(Lazy.force binding) ~reader_index:1 ~reader
           ~path:(path_of "a.rs") ~bytes:content
       with
      | Error e ->
          check_string "code containers" "markdown limit containers"
            (error_text e)
      | Ok _ -> Alcotest.fail "code: no stop");
      (match
         Fe.extract_code
           ~limits:{ tight with brackets = 1 }
           ~binding:(Lazy.force binding) ~reader_index:1 ~reader
           ~path:(path_of "a.rs") ~bytes:content
       with
      | Error e ->
          check_string "code brackets" "markdown limit brackets" (error_text e)
      | Ok _ -> Alcotest.fail "code brackets: no stop");
      ignore (code reader "a.rs" content))

let resolve ~origin:_ _ = "pin:00000000000000000000000000000000"

let norm_text = function
  | Ok t -> "ok " ^ Text.encode t
  | Error l -> "error " ^ limit_text l

(* @verifies documents#{give-canonical-objects@r1}
   Normalization checks the Markdown limits on every exact string passed to
   CommonMark re-parsing. A three-line code file whose raw tag text stays within
   the default bracket limit of 5 builds a cluster text of bracket depth 8 after
   removing its @ack line, so Tree.analyze stops with Markdown_limit Brackets.
   Real code and Markdown extractions also stop normalize_item and
   normalize_example on size and container limits when re-parsing expands the
   text past the limit. *)
let reparse_limits =
  case "markdown limits stop Tree.analyze and normalization re-parses"
    (fun () ->
      let brackets_code =
        "// @req r@r1 [[[[\n// @ack dangling ]]]] 0123abcd\n// Text [[[[\n"
      in
      let brackets_reader =
        pure_reader
          [
            ( "a.c",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length brackets_code);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let e_brackets = code brackets_reader "a.c" brackets_code in
      (match Tree.analyze [ e_brackets ] with
      | Error (Tree.Markdown_limit N.Brackets) -> ()
      | Error (Tree.Markdown_limit l) ->
          Alcotest.failf "expected brackets limit, got %s" (limit_text l)
      | Error (Tree.Repeated_path _) -> Alcotest.fail "unexpected repeated path"
      | Ok _ -> Alcotest.fail "expected Markdown_limit Brackets");
      let size_code =
        "// @req r@r1\n// \000\000\000\000\000\000\000\000\000\000\000\000\n"
      in
      let size_reader =
        pure_reader
          [
            ( "s.c",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length size_code);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let e_size =
        code
          ~limits:{ ML.default with size = String.length size_code }
          size_reader "s.c" size_code
      in
      (match Tree.analyze [ e_size ] with
      | Error (Tree.Markdown_limit N.Size) -> ()
      | Error (Tree.Markdown_limit l) ->
          Alcotest.failf "expected size limit, got %s" (limit_text l)
      | Error (Tree.Repeated_path _) -> Alcotest.fail "unexpected repeated path"
      | Ok _ -> Alcotest.fail "expected Markdown_limit Size");
      let cont_md = "# D\n@design d@r1 first\n@cites x@r1 - item\n" in
      let e_cont =
        md ~limits:{ ML.default with containers = 1 } "c.md" cont_md
      in
      (match Tree.analyze [ e_cont ] with
      | Error (Tree.Markdown_limit N.Containers) -> ()
      | Error (Tree.Markdown_limit l) ->
          Alcotest.failf "expected containers limit, got %s" (limit_text l)
      | Error (Tree.Repeated_path _) -> Alcotest.fail "unexpected repeated path"
      | Ok _ -> Alcotest.fail "expected Markdown_limit Containers");
      let nul_ex_md =
        "# D\n\
         @design d@r1\n\n\
         @example \
         \000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\n"
      in
      let nul_limit = String.length nul_ex_md in
      let e_nul =
        md ~limits:{ ML.default with size = nul_limit } "n.md" nul_ex_md
      in
      let nul_doc =
        match Fe.norm_doc e_nul with
        | Some d -> d
        | None -> Alcotest.fail "expected norm_doc"
      in
      check_string "example size limit on NUL expansion" "error size"
        (norm_text
           (N.normalize_example nul_doc ~declaration_index:0 ~example_index:1
              ~resolve));
      match Tree.analyze [ e_nul ] with
      | Error (Tree.Markdown_limit N.Size) -> ()
      | Error (Tree.Markdown_limit l) ->
          Alcotest.failf "expected example size limit, got %s" (limit_text l)
      | Error (Tree.Repeated_path _) -> Alcotest.fail "unexpected repeated path"
      | Ok _ -> Alcotest.fail "expected Markdown_limit Size on example")

let raises_invalid_argument ?prefix what f =
  match f () with
  | _ -> Alcotest.failf "%s: no Invalid_argument" what
  | exception Invalid_argument msg -> (
      match prefix with
      | None -> ()
      | Some p ->
          if not (String.starts_with ~prefix:p msg) then
            Alcotest.failf "%s: expected prefix %S, got %S" what p msg)

(* @verifies documents#{give-canonical-objects@r1}
   The normalization state of an extraction gives the normalized lines of its
   declared items and example blocks: over the raw extent of a design with no
   held item, normalize_item gives the text of the canonical object of that
   design, and normalize_example gives the text of its example object. An index
   of a declaration or of an example block outside the state raises
   Invalid_argument. *)
let normalization_of_extractions =
  case "normalize_item and normalize_example follow the canonical objects"
    (fun () ->
      let content = "# D\n@design d@v1\nIntro *x*.\n\n@example Ex `c`.\n" in
      let e = md "d.md" content in
      let doc =
        match Fe.norm_doc e with
        | Some d -> d
        | None ->
            Alcotest.fail "a file with a declaration has a normalization state"
      in
      let decl =
        match Fe.declarations e with
        | [ d ] -> d
        | _ -> Alcotest.fail "one declaration"
      in
      check_ints "example block lines" [ 4 ]
        (List.concat_map
           (fun (b : Fe.example_block) -> b.lines)
           decl.example_blocks);
      let hashed =
        List.filter
          (fun l ->
            not
              (List.mem l
                 (List.concat_map
                    (fun (b : Fe.example_block) -> b.lines)
                    decl.example_blocks)))
          decl.raw_extent
      in
      let tree = analyze [ e ] in
      let item_text, example_text =
        match (Tree.items tree, Tree.examples tree) with
        | [ item ], [ example ] -> (
            match (Obj.view item.object_, Obj.view example.object_) with
            | Declared_item { text; _ }, Example { text = t2; _ } ->
                (Text.encode text, Text.encode t2)
            | _ -> Alcotest.fail "the objects have other kinds")
        | _ -> Alcotest.fail "one item and one example"
      in
      check_string "the item text" "paragraph: Intro {em:x}.\n" item_text;
      check_string "the example text" "paragraph: Ex {code:c}.\n" example_text;
      check_string "normalize_item" ("ok " ^ item_text)
        (norm_text
           (N.normalize_item doc ~declaration_index:0 ~hashed_file_lines:hashed
              ~resolve));
      check_string "normalize_example" ("ok " ^ example_text)
        (norm_text
           (N.normalize_example doc ~declaration_index:0 ~example_index:1
              ~resolve));
      raises_invalid_argument ~prefix:"Markdown_norm." "declaration 1"
        (fun () ->
          N.normalize_item doc ~declaration_index:1 ~hashed_file_lines:[]
            ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm." "declaration -1"
        (fun () ->
          N.normalize_item doc ~declaration_index:(-1) ~hashed_file_lines:[]
            ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm." "example 0" (fun () ->
          N.normalize_example doc ~declaration_index:0 ~example_index:0 ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm." "example 2" (fun () ->
          N.normalize_example doc ~declaration_index:0 ~example_index:2 ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm."
        "example of declaration 1" (fun () ->
          N.normalize_example doc ~declaration_index:1 ~example_index:1 ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm."
        "example of declaration -1" (fun () ->
          N.normalize_example doc ~declaration_index:(-1) ~example_index:1
            ~resolve);
      let crlf_fm =
        md "fm1.md" "---\r\ntitle: a\r\n---\r\n@design d@v1\nBody.\n"
      in
      let cr_fm = md "fm2.md" "---\rtitle: a\r---\r@design e@v1\nBody.\n" in
      check_strings "CRLF front matter decl" [ "d 4:1 [3;4]" ]
        (List.map
           (fun (d : Fe.declaration) ->
             Printf.sprintf "%s %s [%s]" d.slug (pos d.span.at)
               (String.concat ";" (List.map string_of_int d.raw_extent)))
           (Fe.declarations crlf_fm));
      check_string "CRLF front matter item text" "paragraph: Body.\n"
        (match
           Obj.view (List.hd (Tree.items (analyze [ crlf_fm ]))).object_
         with
        | Declared_item { text; _ } -> Text.encode text
        | _ -> Alcotest.fail "expected declared item");
      check_strings "CR front matter decl" [ "e 1:18 [3;4]" ]
        (List.map
           (fun (d : Fe.declaration) ->
             Printf.sprintf "%s %s [%s]" d.slug (pos d.span.at)
               (String.concat ";" (List.map string_of_int d.raw_extent)))
           (Fe.declarations cr_fm));
      let rich_md =
        "# D\n\
         @design d@v1 first\n\
         @cites d@v1 - [ a](u)\n\n\
         > line1\n\
         >  line2\n\n\
         See [ ](sinter:d@v1), [`c`](sinter:d@v1), [*e*](sinter:d@v1), \
         [![alt](img.png)](sinter:d@v1), and ![ alt](img.png \"title\").\n\n\
         ## 1.2.3 Sub\n\
         Text.\n\n\
         ## 1.2NoSpace\n\
         More.\n"
      in
      let e_rich = md "rich.md" rich_md in
      let rich_doc =
        match Fe.norm_doc e_rich with
        | Some d -> d
        | None -> Alcotest.fail "rich.md must have norm_doc"
      in
      let rich_tree = analyze [ e_rich ] in
      let rich_text =
        match Tree.items rich_tree with
        | [ it ] -> (
            match Obj.view it.object_ with
            | Declared_item { text; _ } -> Text.encode text
            | _ -> Alcotest.fail "expected declared item")
        | _ -> Alcotest.fail "rich tree has one item"
      in
      let pin_d =
        match Obj.pin ~name:(text_of "d") ~label:(text_of "v1") with
        | Some o -> Cid.to_string (Obj.content_id o)
        | None -> Alcotest.fail "valid pin"
      in
      let expected_rich =
        Printf.sprintf
          "paragraph: first - {link{ a}{u}}\n\
           quote:\n\
          \  paragraph: line1 line2\n\
           paragraph: See {link{ }{sinter:d@v1}}, {link{{code:c}}{sinter:%s}}, \
           {link{{em:e}}{sinter:%s}}, \
           {link{{image{alt}{img.png}}}{sinter:%s}}, and {image{ \
           alt}{img.png}{title}}.\n\
           heading +1: Sub\n\
           paragraph: Text.\n\
           heading +1: 1.2NoSpace\n\
           paragraph: More.\n"
          pin_d pin_d pin_d
      in
      check_string "rich.md exact normalized text" expected_rich rich_text;
      check_bool "partial quoted paragraph normalizes" true
        (match
           N.normalize_item rich_doc ~declaration_index:0
             ~hashed_file_lines:[ 4 ] ~resolve
         with
        | Ok t -> String.equal (Text.encode t) "quote:\n  paragraph: line1\n"
        | Error _ -> false);
      let setext_code = "/**\n * @req d#r@v1 head\n * ===\n ** body\n */\n" in
      let setext_sigils =
        {
          Cp.line = [ "//"; "///" ];
          block = [ ("/*", "*/"); ("/**", "*/") ];
          inner = [ "*"; "**" ];
        }
      in
      let setext_reader =
        pure_reader ~sigils:setext_sigils
          [
            ( "s.c",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length setext_code - 1);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let e_setext = code setext_reader "s.c" setext_code in
      let setext_doc =
        match Fe.norm_doc e_setext with
        | Some d -> d
        | None -> Alcotest.fail "s.c must have norm_doc"
      in
      raises_invalid_argument ~prefix:"Markdown_norm." "code declaration 1"
        (fun () ->
          N.normalize_item setext_doc ~declaration_index:1 ~hashed_file_lines:[]
            ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm." "code declaration -1"
        (fun () ->
          N.normalize_item setext_doc ~declaration_index:(-1)
            ~hashed_file_lines:[] ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm." "code example 1"
        (fun () ->
          N.normalize_example setext_doc ~declaration_index:0 ~example_index:1
            ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm."
        "code example of declaration 1" (fun () ->
          N.normalize_example setext_doc ~declaration_index:1 ~example_index:1
            ~resolve);
      raises_invalid_argument ~prefix:"Markdown_norm."
        "code example of declaration -1" (fun () ->
          N.normalize_example setext_doc ~declaration_index:(-1)
            ~example_index:1 ~resolve);
      let t_setext = analyze [ md "d.md" "# D\n@design d@v1\n"; e_setext ] in
      let setext_item_text =
        match Tree.items t_setext with
        | [ _; it ] -> (
            match Obj.view it.object_ with
            | Declared_item { text; _ } -> Text.encode text
            | _ -> Alcotest.fail "expected declared item")
        | _ -> Alcotest.fail "code setext heading item"
      in
      check_string "code setext heading normalized text"
        "heading +1: head\nparagraph: body\n" setext_item_text)

(* @verifies documents#{give-declared-items@r1, give-sites@r1}
   An extraction keeps only what the tree needs: a file with no declaration
   has no normalization state, a file with neither a declaration nor a site
   input keeps no file line, a file with a citation outside every declaration
   keeps its exact file lines as site seeds, and a declaration-bearing Markdown
   file keeps its exact file lines and a compact normalization state that does
   not retain parse trees or prose outside its declarations. *)
let extraction_memory =
  case "extractions keep file lines and normalization state only when needed"
    (fun () ->
      let plain = md "a.md" "# A\nJust prose.\n\n- a list\n" in
      check_bool "plain: no state" true (Option.is_none (Fe.norm_doc plain));
      check_int "plain: no file line" 0 (Array.length (Fe.file_lines plain));
      check_bool "plain: no sites" true (Fe.site_info plain = Fe.No_sites);
      let typo = md "t.md" "# A\n@reqq x@v1\n" in
      check_bool "typo: no state" true (Option.is_none (Fe.norm_doc typo));
      check_int "typo: no file line" 0 (Array.length (Fe.file_lines typo));
      check_int "typo: one finding" 1 (List.length (Fe.file_findings typo));
      let site_content = "# Notes\n@cites d#r@v1\nProse.\n" in
      let site = md "s.md" site_content in
      check_bool "site: no state" true (Option.is_none (Fe.norm_doc site));
      check_strings "site: exact file lines"
        [ "# Notes"; "@cites d#r@v1"; "Prose." ]
        (List.map (sub site_content) (Array.to_list (Fe.file_lines site)));
      check_int "site: one citation" 1 (List.length (Fe.citations site));
      let decl_content =
        "# D\n@design d@v1\nIntro.\n\n## R\n@req r@v1\nRule.\n"
      in
      let decl = md "d.md" decl_content in
      check_bool "declarations: state" true (Option.is_some (Fe.norm_doc decl));
      check_strings "declarations: exact file lines"
        [ "# D"; "@design d@v1"; "Intro."; ""; "## R"; "@req r@v1"; "Rule." ]
        (List.map (sub decl_content) (Array.to_list (Fe.file_lines decl)));
      check_strings "declarations"
        [ "0 design d v1 2:1 scope"; "1 req r v1 6:1 no scope" ]
        (List.map
           (fun (d : Fe.declaration) ->
             Printf.sprintf "%d %s %s %s %s %s" d.index
               (Sinter_identifiers.Kind_word.to_string d.kind)
               d.slug
               (Option.value d.revision ~default:"-")
               (pos d.span.at)
               (match d.scope with Some _ -> "scope" | None -> "no scope"))
           (Fe.declarations decl));
      let small_md = "# D\n@design d@v1\nSmall.\n" in
      let huge_outside =
        small_md ^ "\n# Outside\n"
        ^ String.concat "\n\n"
            (List.init 1000 (fun i ->
                 Printf.sprintf "Outside paragraph number %d with padding text."
                   i))
        ^ "\n"
      in
      let e_small = md "small.md" small_md in
      let e_huge = md "huge.md" huge_outside in
      let doc_small =
        match Fe.norm_doc e_small with
        | Some d -> d
        | None -> Alcotest.fail "small.md must have norm_doc"
      in
      let doc_huge =
        match Fe.norm_doc e_huge with
        | Some d -> d
        | None -> Alcotest.fail "huge.md must have norm_doc"
      in
      let words_small =
        Stdlib.Obj.reachable_words (Stdlib.Obj.repr doc_small)
      in
      let words_huge = Stdlib.Obj.reachable_words (Stdlib.Obj.repr doc_huge) in
      check_int
        "norm_doc does not retain prose or parse tree outside declarations"
        words_small words_huge;
      let t_small = analyze [ e_small ] in
      let t_huge = analyze [ e_huge ] in
      check_string "normalized item matches with or without outside prose"
        (match Tree.items t_small with
        | [ it ] -> Obj.bytes it.object_
        | _ -> Alcotest.fail "one item in small.md")
        (match Tree.items t_huge with
        | [ it ] -> Obj.bytes it.object_
        | _ -> Alcotest.fail "one item in huge.md");
      let in_example =
        md "e.md" "# D\n@design d@v1\n\n@example\n@req fake@v1\n@cites x@v1\n"
      in
      check_int "a declaration in an example block is no declaration" 1
        (List.length (Fe.declarations in_example));
      check_int "a citation in an example block is no citation" 0
        (List.length (Fe.citations in_example)))

(* @verifies documents#{give-sites@r1, give-edges@r1}
   An empty Markdown line holds no character and therefore shares a character
   index with no text line: an empty line ending in a lone carriage return
   between two sections keeps the two sites separate. *)
let empty_md_line_before_lone_cr =
  case "empty markdown line before lone CR keeps two sites separate" (fun () ->
      let content = "# S1\n[x](sinter:foo@r1)\n\r# S2\n[y](sinter:bar@r1)\n" in
      let tree = analyze [ md "a.md" content ] in
      let fmt_site (s : Tree.site) =
        String.concat " "
          (List.map
             (fun (sl : Text.slice) -> Printf.sprintf "(%d,%d)" sl.from sl.to_)
             s.lines)
      in
      check_strings "two distinct sites"
        [ "(0,4) (5,23) (24,24)"; "(25,29) (30,48)" ]
        (List.map fmt_site (Tree.sites tree));
      check_strings "edge sources" [ "site 1"; "site 2" ]
        (List.map
           (fun (e : Tree.edge) ->
             match e.source with
             | Some (Tree.Source_site k) -> Printf.sprintf "site %d" k
             | _ -> "other")
           (Tree.edges tree)))

let snippets =
  [|
    "# D\n@design d@v1\nIntro.\n";
    "## R\n@req r@v1\nMust hold [x](sinter:#r@v1).\n";
    "@cites d#r@v1\n";
    "# S\n@spec s@v1\nTop.\n\n## T\n@term t@v1\nWord.\n";
    "@deprecated\n";
    "@ack dangling a.md@L1C1 3f2a9c1d\n";
    "@reqq z@v1\n";
    "Para.\n\n@req stray@v1\n";
    "# E\n@design e@v1\n@extern req:r\n";
    "- @req li@v1\n  Item.\n";
    "@cites gh/42\n";
    "@example Ex [d](sinter:d@v1).\n";
    "# X\n@spec nod#spec@v1\nNo design.\n";
    "@satisfies {d#r@v1, s#t@v1}\n";
    "\xff\n";
  |]

let tree_paths =
  [|
    "a.md";
    "b.md";
    "docs/c.md";
    "docs/é.md";
    ".sinter/x.md";
    ".sinter";
    "z/y.md";
    "B.md";
  |]

let tree_gen =
  let open Gen in
  let file =
    map (String.concat "\n") (list_size (int_range 1 3) (oneof_array snippets))
  in
  let* paths =
    map
      (List.sort_uniq String.compare)
      (list_size (int_range 1 6) (oneof_array tree_paths))
  in
  flatten_list (List.map (fun p -> map (fun c -> (p, c)) file) paths)

let print_tree files =
  String.concat "\n"
    (List.map (fun (p, c) -> Printf.sprintf "%s: %S" p c) files)

let all_markdown = lazy (readers [ (Fr.Markdown, [ "**" ]) ])

let extract_all files =
  List.filter_map
    (fun (p, bytes) ->
      match
        Fe.extract ~limits:ML.default ~binding:(Lazy.force binding)
          ~readers:(Lazy.force all_markdown) ~path:(path_of p) ~bytes
      with
      | Ok e -> e
      | Error e -> Alcotest.failf "%s: %s" p (error_text e))
    files

(* @verifies documents#{give-declared-items@r1, give-containment@r1, give-sites@r1, give-edges@r1, give-tree-findings@r1}
   For random trees of Markdown files, analyze gives the same items,
   examples, sites, edges, status tags, extern directives, and findings for
   every order of its extractions, and the read files are the extracted files
   in code point order of their paths. *)
let analysis_ignores_input_order =
  property ~count:150
    ~name:"analyze gives one result for every order of its input"
    ~print:(fun (files, seed) ->
      Printf.sprintf "%s\nseed %d" (print_tree files) seed)
    (Gen.pair tree_gen (Gen.int_range 0 1_000_000))
    (fun (files, seed) ->
      let extractions = extract_all files in
      let shuffled =
        Gen.generate1
          ~rand:(Random.State.make [| seed |])
          (Gen.shuffle_list extractions)
      in
      let lines = lines_of files in
      let a = analyze extractions and b = analyze shuffled in
      let read =
        List.map
          (fun (r : Tree.read_file) -> path_text r.path)
          (Tree.read_files a)
      in
      let expected =
        List.sort
          (fun x y -> Path.compare (path_of x) (path_of y))
          (List.filter_map
             (fun (p, _) ->
               if Fr.is_excluded_path (path_of p) then None else Some p)
             files)
      in
      J.equal (V.values ~lines V.Markdown a) (V.values ~lines V.Markdown b)
      && List.equal String.equal read expected)

(* @verifies documents#{give-read-files@r1}
   Each read file of a tree appears once: analyze refuses two extractions with
   one path and names the least repeated path in code point order of the path
   texts, so a.b comes before a/b and Z before a before é. *)
let repeated_paths =
  case "analyze refuses a repeated path and names the least one" (fun () ->
      let x p = md p "Text.\n" in
      let refused files expected =
        match Tree.analyze (List.map x files) with
        | Error (Repeated_path p) ->
            check_string (String.concat "," files) expected (path_text p)
        | Error (Markdown_limit _) -> Alcotest.fail "a limit"
        | Ok _ -> Alcotest.failf "%s: accepted" (String.concat "," files)
      in
      refused [ "b.md"; "b.md" ] "b.md";
      refused [ "é.md"; "z.md"; "a.md"; "é.md"; "z.md" ] "z.md";
      refused [ "a/b"; "a.b"; "c"; "a/b"; "a.b" ] "a.b";
      refused [ "a.md"; "Z.md"; "a.md"; "Z.md" ] "Z.md";
      refused [ "q"; "a/b"; "q"; "a/b" ] "a/b";
      check_int "an empty tree" 0 (List.length (Tree.read_files (analyze []))))

(* @verifies documents#{give-status-tag-items@r1, give-extern-directives@r1, give-tree-findings@r1}
   A status tag stands in the declared item of which it is a part, or in the
   site that covers it. An extern directive of a design names its owner and is
   valid only when the design holds directly an item of that kind and part
   name in another file; an extern directive with no such item gives an
   extern-mismatch finding at its tag line. *)
let status_tags_and_externs =
  case "status tags stand in items or sites and extern directives are checked"
    (fun () ->
      let tree =
        analyze
          [
            md "d.md"
              "# D\n\
               @design d@v1\n\
               First.\n\
               @extern req:x\n\
               Second.\n\
               @extern req:y\n\n\
               ## R\n\
               @req r@v1\n\
               @deprecated\n";
            md "x.md" "# X\n@req d#x@v1\nText.\n";
            md "n.md" "# N\n@cites d@v1\n@deprecated\n";
          ]
      in
      check_strings "items"
        [ "1 d false"; "2 d#r true"; "3 d#x false" ]
        (List.map
           (fun (i : Tree.declared_item) ->
             Printf.sprintf "%d %s %b" i.index (Text.encode i.name) i.deprecated)
           (Tree.items tree));
      check_strings "status tags"
        [ "d.md 10:1 item 2"; "n.md 3:1 site 1" ]
        (List.map
           (fun (x : Tree.status_tag) ->
             Printf.sprintf "%s %s %s" (path_text x.file) (pos x.at)
               (match x.standing_in with
               | Some (Source_item k) -> Printf.sprintf "item %d" k
               | Some (Source_site k) -> Printf.sprintf "site %d" k
               | Some (Source_test k) -> Printf.sprintf "test %d" k
               | Some (Source_example _) -> "example"
               | None -> "none"))
           (Tree.status_tags tree));
      check_strings "extern directives"
        [ "d.md 4:1 owner 1 req x true"; "d.md 6:1 owner 1 req y false" ]
        (List.map
           (fun (x : Tree.extern_directive) ->
             Printf.sprintf "%s %s owner %d %s %s %b" (path_text x.file)
               (pos x.at) x.owner
               (Sinter_identifiers.Kind_word.to_string x.kind_word)
               (Text.encode x.part_name) x.valid)
           (Tree.extern_directives tree));
      List.iter
        (fun f ->
          check_bool "tree finding is not ackable" false
            (Sinter_findings.Finding_parts.ackable f))
        (Tree.findings ~tree:(Lazy.force head) tree);
      (match Tree.items tree with
      | d_item :: _ -> (
          match Obj.view d_item.object_ with
          | Declared_item { text; _ } ->
              check_string "accepted extern lines omitted from normalized text"
                "paragraph: First. Second.\n" (Text.encode text)
          | _ -> Alcotest.fail "expected declared item")
      | [] -> Alcotest.fail "expected items");
      check_strings "extern-mismatch findings" [ "d.md@L6C1" ]
        (List.filter_map
           (fun f ->
             if
               String.equal "extern-mismatch"
                 (Text.encode
                    (Sinter_findings.Class_slug.to_text
                       (Sinter_findings.Finding_parts.class_slug f)))
             then
               Some
                 (Text.encode
                    (Sinter_findings.Subject.to_text
                       (Sinter_findings.Finding_parts.subject f)))
             else None)
           (Tree.tree_findings ~tree:(Lazy.force head) tree)))

let stream_files =
  [
    ( "docs/d.md",
      "# D\n\
       @design d@v1\n\
       Intro.\n\n\
       ## S\n\
       @spec s@v1\n\
       The spec.\n\n\
       ### R\n\
       @req r@v1\n\
       Must hold [x](sinter:#r@v1).\n\
       @deprecated\n\n\
       @example Ex [r](sinter:#r@v1).\n" );
    ("top.md", "# T\n@spec top@v1\nTop spec.\n\n## A\n@req a@v1\nText.\n");
    ("x.md", "# X\n@spec nod#spec@v1\nSpec without design.\n");
    ( "README.md",
      "# Notes\n\
       @cites d#r@v1\n\
       @cites d@*\n\
       @cites gh/42\n\
       @cites d#nope@v1\n\
       @ack dangling README.md@L5C8 3f2a9c1d\n" );
  ]

let stream_tree = lazy (analyze (extract_all stream_files))
let stream_lines = lines_of stream_files

let round_trips what to_json of_json records =
  List.iter
    (fun r ->
      let j = to_json r in
      match of_json j with
      | Ok r' ->
          check_string (what ^ " round trip") (print_json j)
            (print_json (to_json r'))
      | Error e ->
          Alcotest.failf "%s: %s: %s" what (print_json j)
            (J.Decode.error_message e))
    records

let with_members f value =
  match
    J.object_ (List.map (fun (k, v) -> (text_of k, v)) (f (members value)))
  with
  | Some v -> v
  | None -> Alcotest.fail "the changed record has one key twice"

let rejects what of_json value =
  match of_json value with
  | Ok _ -> Alcotest.failf "%s: accepted %s" what (print_json value)
  | Error _ -> ()

let rejects_changes what of_json ~required value =
  rejects (what ^ " extra member") of_json
    (with_members (fun m -> ("extra", J.boolean true) :: m) value);
  List.iter
    (fun key ->
      rejects
        (what ^ " without " ^ key)
        of_json
        (with_members
           (List.filter (fun (k, _) -> not (String.equal k key)))
           value);
      let wrong = function J.Boolean _ -> J.array [] | _ -> J.boolean false in
      rejects
        (what ^ " with a value of another type in " ^ key)
        of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k key then (k, wrong v) else (k, v)))
           value))
    required;
  let text = print_json value in
  let nulled = String.sub text 0 (String.length text - 1) ^ ",\"zzz\":null}" in
  check_bool
    (what ^ " with a null member is no JSON value")
    true
    (Option.is_none (J.read nulled))

let declared_keys =
  [
    "after";
    "at";
    "content-hash";
    "content-id";
    "declaration-span";
    "deprecated";
    "file";
    "kind";
    "name";
    "object";
    "slug-owner";
    "tree";
  ]

let invalid_record what to_json r =
  match to_json r with
  | _ -> Alcotest.failf "%s: to_json accepted the record" what
  | exception Invalid_argument _ -> ()

let find_item name records =
  match
    List.find_opt
      (fun (r : Sr.Declared_item.t) -> String.equal (Text.encode r.name) name)
      records
  with
  | Some r -> r
  | None -> Alcotest.failf "no item %s" name

(* @verifies documents#{give-declared-items@r1, give-containment@r1, give-canonical-objects@r1}
   Each record of the stream declared-items holds exactly the members of the
   stream contract: the slug owner is true for a design and a top-level
   specification with a slug name and false for a nested specification, a
   specification with a full name, and a requirement; the containing design
   and specification come with their names and content IDs; the content hash
   is the 64-digit SHA-256 of the canonical object. Records round-trip through
   JSON, the decoder refuses extra, missing, and mistyped members, and to_json
   refuses records that break their invariants. *)
let declared_item_records =
  case "declared-items records follow the stream contract" (fun () ->
      let tree = Lazy.force stream_tree in
      let records = Sr.Declared_item.of_tree ~tree:(Lazy.force head) tree in
      check_int "one record per item"
        (List.length (Tree.items tree))
        (List.length records);
      check_strings "slug owners and containment"
        [
          "d design owner true design - spec - deprecated false";
          "d#s spec owner false design d spec - deprecated false";
          "d#r req owner false design d spec d#s deprecated true";
          "top spec owner true design - spec - deprecated false";
          "top#a req owner false design - spec top deprecated false";
          "nod#spec spec owner false design - spec - deprecated false";
        ]
        (List.map
           (fun name ->
             let r = find_item name records in
             Printf.sprintf "%s %s owner %b design %s spec %s deprecated %b"
               name
               (Sinter_identifiers.Kind_word.to_string r.kind)
               r.slug_owner
               (match r.design with
               | Some (n, _) -> Text.encode n
               | None -> "-")
               (match r.specification with
               | Some (n, _) -> Text.encode n
               | None -> "-")
               r.deprecated)
           [ "d"; "d#s"; "d#r"; "top"; "top#a"; "nod#spec" ]);
      List.iter
        (fun (r : Sr.Declared_item.t) ->
          let h = (r.content_hash :> string) in
          check_int "hash length" 64 (String.length h);
          check_bool "lowercase hex" true
            (String.for_all
               (fun c -> (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
               h);
          check_string "content hash" (Obj.content_hash r.object_ :> string) h;
          check_string "content id"
            (Cid.to_string (Obj.content_id r.object_))
            (Cid.to_string r.content_id);
          check_string "tree" "head"
            (Text.encode (Sinter_findings.Slot_name.to_text r.tree));
          let j = Sr.Declared_item.to_json r in
          let optional =
            (match r.design with
              | Some _ -> [ "design"; "design-id" ]
              | None -> [])
            @
            match r.specification with
            | Some _ -> [ "specification"; "specification-id" ]
            | None -> []
          in
          check_strings
            ("keys of " ^ Text.encode r.name)
            (List.sort String.compare (declared_keys @ optional))
            (keys j);
          check_string "the object member has no id" "false"
            (string_of_bool
               (List.mem_assoc "id" (members (List.assoc "object" (members j)))));
          rejects_changes
            ("item " ^ Text.encode r.name)
            Sr.Declared_item.of_json ~required:declared_keys j)
        records;
      round_trips "declared item" Sr.Declared_item.to_json
        Sr.Declared_item.of_json records;
      let r = find_item "d#r" records in
      let d = find_item "d" records in
      let j = Sr.Declared_item.to_json r in
      check_string "the design member" "\"d\""
        (print_json (List.assoc "design" (members j)));
      check_string "the design-id member"
        (print_json (Cid.to_json d.content_id))
        (print_json (List.assoc "design-id" (members j)));
      rejects "a short content hash" Sr.Declared_item.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "content-hash" then (k, jtext "abc")
                else (k, v)))
           j);
      rejects "another content id" Sr.Declared_item.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "content-id" then (k, Cid.to_json d.content_id)
                else (k, v)))
           j);
      rejects "a design without its id" Sr.Declared_item.of_json
        (with_members
           (List.filter (fun (k, _) -> not (String.equal k "design-id")))
           j);
      rejects "a deprecated string" Sr.Declared_item.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "deprecated" then (k, jtext "true") else (k, v)))
           j);
      invalid_record "inverted positions" Sr.Declared_item.to_json
        { r with at = r.after; after = r.at };
      invalid_record "another hash" Sr.Declared_item.to_json
        { r with content_hash = Sinter_hashes.Hash.compute "other" };
      invalid_record "another kind" Sr.Declared_item.to_json
        { r with kind = Sinter_identifiers.Kind_word.Term };
      invalid_record "a design inside a design" Sr.Declared_item.to_json
        { d with design = Some (d.name, d.content_id) };
      invalid_record "an inverted declaration span" Sr.Declared_item.to_json
        { r with declaration_span = slice 9 3 };
      let nod = find_item "nod#spec" records in
      let top = find_item "top" records in
      let top_a = find_item "top#a" records in
      let ds = find_item "d#s" records in
      invalid_record "slug-owner on full-name spec" Sr.Declared_item.to_json
        { nod with slug_owner = true };
      rejects "slug-owner on full-name spec json" Sr.Declared_item.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "slug-owner" then (k, J.boolean true)
                else (k, v)))
           (Sr.Declared_item.to_json nod));
      invalid_record "slug-owner on nested spec" Sr.Declared_item.to_json
        { ds with slug_owner = true };
      invalid_record "design name prefix mismatch" Sr.Declared_item.to_json
        { r with design = Some (text_of "x", d.content_id) };
      rejects "design name prefix mismatch json" Sr.Declared_item.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "design" then (k, jtext "x") else (k, v)))
           j);
      invalid_record "specification bare slug under design"
        Sr.Declared_item.to_json
        { r with specification = Some (text_of "zz", ds.content_id) };
      rejects "specification bare slug under design json"
        Sr.Declared_item.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "specification" then (k, jtext "zz")
                else (k, v)))
           j);
      invalid_record "specification prefix mismatch under design"
        Sr.Declared_item.to_json
        { r with specification = Some (text_of "x#s", ds.content_id) };
      invalid_record "specification prefix mismatch without design"
        Sr.Declared_item.to_json
        { top_a with specification = Some (text_of "zz", top.content_id) };
      invalid_record "specification full name without design"
        Sr.Declared_item.to_json
        { top_a with specification = Some (text_of "top#s", top.content_id) })

let edge_text (e : Sr.Edge.t) =
  Printf.sprintf
    "%s %s %s name %s label %s fits %b source %s cited %s subject %s"
    (path_text e.file) (pos e.at)
    (String.sub (Cid.to_string e.to_) 0 4)
    (match e.target_name with Some t -> Text.encode t | None -> "-")
    (match e.target_label with Some t -> Text.encode t | None -> "-")
    e.fits
    (match e.source with
    | Declared _ -> "declared"
    | Example _ -> "example"
    | Site -> "site"
    | Test t -> "test " ^ Text.encode t
    | No_source -> "none")
    (match e.cited with
    | Cited_declared { item_kind; _ } ->
        "declared " ^ Sinter_identifiers.Kind_word.to_string item_kind
    | Cited_external t -> "external " ^ Text.encode t
    | No_cited -> "none")
    (Text.encode (Sinter_findings.Subject.to_text e.subject))

(* @verifies documents#{give-edges@r1, give-canonical-objects@r1}
   Each record of the stream edges holds the members of the stream contract:
   a pin target gives its expanded name and label, a name target its name
   only, and an external target neither; the source kind, source IDs, cited
   kind, cited ID, and cited item kind follow the source and the cited item;
   fits holds only when both are present and fit; the subject is the edge
   finding subject for an item or example source and the position subject
   otherwise. Records round-trip, and the decoder and to_json refuse broken
   records. *)
let edge_records =
  case "edges records follow the stream contract" (fun () ->
      let tree = Lazy.force stream_tree in
      let records = Sr.Edge.of_tree ~tree:(Lazy.force head) tree in
      check_int "one record per edge"
        (List.length (Tree.edges tree))
        (List.length records);
      let items = Sr.Declared_item.of_tree ~tree:(Lazy.force head) tree in
      let r = find_item "d#r" items in
      let rid = Cid.to_string r.content_id in
      let ex =
        match Sr.Example.of_tree ~tree:(Lazy.force head) tree with
        | [ x ] -> x
        | _ -> Alcotest.fail "one example"
      in
      let texts = List.map edge_text records in
      let pin_r =
        match
          List.find_opt
            (fun (e : Sr.Edge.t) ->
              String.equal (path_text e.file) "README.md" && e.at.line = 2)
            records
        with
        | Some e -> Cid.to_string e.to_
        | None -> Alcotest.fail "no edge on line 2 of README.md"
      in
      let expected =
        [
          Printf.sprintf
            "docs/d.md 11:11 pin: name d#r label v1 fits true source declared \
             cited declared req subject %s cites %s"
            rid pin_r;
          Printf.sprintf
            "docs/d.md 14:13 pin: name d#r label v1 fits true source example \
             cited declared req subject %s cites %s"
            (Cid.to_string ex.content_id)
            pin_r;
          "README.md 2:8 pin: name d#r label v1 fits true source site cited \
           declared req subject README.md@L2C8";
          "README.md 3:8 name name d label - fits true source site cited \
           declared design subject README.md@L3C8";
          "README.md 4:8 ext: name - label - fits true source site cited \
           external gh/42 subject README.md@L4C8";
          "README.md 5:8 pin: name d#nope label v1 fits false source site \
           cited none subject README.md@L5C8";
        ]
      in
      check_strings "edges"
        (List.sort String.compare expected)
        (List.sort String.compare texts);
      List.iter
        (fun (e : Sr.Edge.t) ->
          let j = Sr.Edge.to_json e in
          let m = members j in
          let present = List.map fst m in
          let has k = List.mem k present in
          check_bool "required members" true
            (List.for_all has
               [
                 "tree";
                 "kind";
                 "file";
                 "at";
                 "after";
                 "span";
                 "to";
                 "fits";
                 "source-kind";
                 "cited-kind";
                 "subject";
               ]);
          let source_kind =
            Text.encode (S.to_text (List.assoc "source-kind" m))
          in
          let cited_kind =
            Text.encode (S.to_text (List.assoc "cited-kind" m))
          in
          check_bool "source-id"
            (List.mem source_kind [ "declared"; "example"; "test" ])
            (has "source-id");
          check_bool "source-parent-id"
            (String.equal source_kind "example")
            (has "source-parent-id");
          check_bool "cited-id"
            (not (String.equal cited_kind "none"))
            (has "cited-id");
          check_bool "cited-item-kind"
            (String.equal cited_kind "declared")
            (has "cited-item-kind");
          let target = Cid.to_string e.to_ in
          let prefix p =
            String.length target > String.length p
            && String.equal (String.sub target 0 (String.length p)) p
          in
          check_bool "target-name"
            (prefix "pin:" || prefix "name:")
            (has "target-name");
          check_bool "target-label" (prefix "pin:") (has "target-label");
          if String.equal source_kind "example" then
            check_string "the parent of the example" rid
              (Text.encode (S.to_text (List.assoc "source-parent-id" m)));
          rejects_changes "edge" Sr.Edge.of_json
            ~required:
              [
                "tree";
                "kind";
                "file";
                "at";
                "after";
                "span";
                "to";
                "fits";
                "source-kind";
                "cited-kind";
                "subject";
              ]
            j)
        records;
      round_trips "edge" Sr.Edge.to_json Sr.Edge.of_json records;
      let pin =
        List.find
          (fun (e : Sr.Edge.t) ->
            e.source = Sr.Edge.Site && Option.is_some e.target_label)
          records
      in
      let name =
        List.find
          (fun (e : Sr.Edge.t) ->
            Option.is_some e.target_name && Option.is_none e.target_label)
          records
      in
      let ext =
        List.find
          (fun (e : Sr.Edge.t) ->
            match e.cited with Sr.Edge.Cited_external _ -> true | _ -> false)
          records
      in
      let dangling =
        List.find (fun (e : Sr.Edge.t) -> e.cited = Sr.Edge.No_cited) records
      in
      invalid_record "a pin without its name" Sr.Edge.to_json
        { pin with target_name = None };
      invalid_record "a pin without its label" Sr.Edge.to_json
        { pin with target_label = None };
      invalid_record "a name with a label" Sr.Edge.to_json
        { name with target_label = Some (text_of "v1") };
      invalid_record "inverted positions" Sr.Edge.to_json
        { pin with at = pin.after; after = pin.at };
      invalid_record "fits true with no cited" Sr.Edge.to_json
        { dangling with fits = true };
      invalid_record "fits true with no source" Sr.Edge.to_json
        { pin with source = Sr.Edge.No_source; fits = true };
      invalid_record "fits false on fitting site cites req" Sr.Edge.to_json
        { pin with fits = false };
      invalid_record "wrong subject on site edge" Sr.Edge.to_json
        {
          pin with
          subject =
            (match
               Sinter_findings.Subject.of_text (text_of "other.md@L1C1")
             with
            | Ok s -> s
            | Error _ -> Alcotest.fail "valid subject");
        };
      invalid_record "declared source with position subject" Sr.Edge.to_json
        { pin with source = Sr.Edge.Declared r.content_id };
      invalid_record "ext target with cited none" Sr.Edge.to_json
        { ext with cited = Sr.Edge.No_cited; fits = false };
      invalid_record "pin target with cited external" Sr.Edge.to_json
        { pin with cited = Sr.Edge.Cited_external (text_of "gh/42") };
      invalid_record "name target with cited external" Sr.Edge.to_json
        { name with cited = Sr.Edge.Cited_external (text_of "gh/42") };
      invalid_record "pin target-name hash mismatch" Sr.Edge.to_json
        { pin with target_name = Some (text_of "zzz") };
      invalid_record "name target-name hash mismatch" Sr.Edge.to_json
        { name with target_name = Some (text_of "zzz") };
      invalid_record "ext cited-id hash mismatch" Sr.Edge.to_json
        { ext with cited = Sr.Edge.Cited_external (text_of "gh/999") };
      invalid_record "test source with bad test-id" Sr.Edge.to_json
        { pin with source = Sr.Edge.Test (text_of "other.rs#1") };
      invalid_record "test source with zero test-id" Sr.Edge.to_json
        { pin with source = Sr.Edge.Test (text_of "README.md#0") };
      let j = Sr.Edge.to_json pin in
      rejects "a site with a source id" Sr.Edge.of_json
        (with_members (fun m -> ("source-id", jtext rid) :: m) j);
      rejects "an unknown source kind" Sr.Edge.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "source-kind" then (k, jtext "item")
                else (k, v)))
           j);
      rejects "a declared cited item without its kind" Sr.Edge.of_json
        (with_members
           (List.filter (fun (k, _) -> not (String.equal k "cited-item-kind")))
           j);
      rejects "fits false in json" Sr.Edge.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "fits" then (k, J.boolean false) else (k, v)))
           j);
      rejects "wrong subject in json" Sr.Edge.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "subject" then (k, jtext "x") else (k, v)))
           j);
      rejects "target-name mismatch in json" Sr.Edge.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "target-name" then (k, jtext "zzz") else (k, v)))
           j);
      rejects "ext target with cited none in json" Sr.Edge.of_json
        (with_members
           (fun m ->
             ("cited-kind", jtext "none")
             :: ("fits", J.boolean false)
             :: List.filter
                  (fun (k, _) ->
                    not
                      (String.equal k "cited-kind"
                      || String.equal k "cited-id" || String.equal k "fits"))
                  m)
           (Sr.Edge.to_json ext));
      let kind_md =
        "# D\n\
         @design d@v1\n\
         @refines d@v1\n\
         @supersedes d@v1\n\n\
         ## R\n\
         @req r@v1\n\
         @satisfies d#r@v1\n"
      in
      let test_code = "// @verifies d#r@v1\ntest() {}\n// @cites d@v1\n" in
      let test_reader =
        pure_reader
          [
            ( "t/k.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = span_of test_code "// @verifies d#r@v1";
                      tagged = true;
                    };
                    {
                      node_order = 2;
                      slice = span_of test_code "// @cites d@v1";
                      tagged = true;
                    };
                  ]
                ~tests:
                  [
                    {
                      Cp.node_order = 1;
                      slice = span_of test_code "test() {}";
                      kind = Test_case;
                      name_path = [ own "test" ];
                    };
                  ]
                () );
          ]
      in
      let all_kind_tree =
        analyze [ md "k.md" kind_md; code test_reader "t/k.rs" test_code ]
      in
      let all_kind_edges =
        Sr.Edge.of_tree ~tree:(Lazy.force head) all_kind_tree
      in
      round_trips "all citation kinds and test source" Sr.Edge.to_json
        Sr.Edge.of_json all_kind_edges;
      let no_src_edge =
        { dangling with source = Sr.Edge.No_source; fits = false }
      in
      round_trips "none source edge" Sr.Edge.to_json Sr.Edge.of_json
        [ no_src_edge ];
      rejects "unknown citation kind in json" Sr.Edge.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "kind" then (k, jtext "knows") else (k, v)))
           j);
      rejects "invalid declared source-id in json" Sr.Edge.of_json
        (with_members
           (fun m ->
             ("source-kind", jtext "declared")
             :: ("source-id", jtext "not-a-cid")
             :: List.filter (fun (k, _) -> not (String.equal k "source-kind")) m)
           j);
      rejects "invalid example source-id in json" Sr.Edge.of_json
        (with_members
           (fun m ->
             ("source-kind", jtext "example")
             :: ("source-id", jtext "not-a-cid")
             :: ("source-parent-id", Cid.to_json r.content_id)
             :: List.filter (fun (k, _) -> not (String.equal k "source-kind")) m)
           j);
      rejects "invalid declared cited-id in json" Sr.Edge.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "cited-id" then (k, jtext "not-a-cid")
                else (k, v)))
           j);
      invalid_record "declared source with non-declared cid" Sr.Edge.to_json
        { pin with source = Sr.Edge.Declared pin.to_ })

(* @verifies documents#{give-canonical-objects@r1, give-sites@r1}
   Each record of the streams examples and sites holds exactly the members of
   the stream contract: an example names the content ID of its parent declared
   item and its 1-based index, and a site its file and lines. Records
   round-trip, and the decoders and to_json refuse broken records. *)
let example_and_site_records =
  case "examples and sites records follow the stream contract" (fun () ->
      let tree = Lazy.force stream_tree in
      let examples = Sr.Example.of_tree ~tree:(Lazy.force head) tree in
      let items = Sr.Declared_item.of_tree ~tree:(Lazy.force head) tree in
      let r = find_item "d#r" items in
      (match examples with
      | [ x ] ->
          check_string "of" (Cid.to_string r.content_id) (Cid.to_string x.of_);
          check_int "index" 1 x.index;
          check_string "content id"
            (Cid.to_string (Obj.content_id x.object_))
            (Cid.to_string x.content_id);
          let j = Sr.Example.to_json x in
          check_strings "example keys"
            [ "content-id"; "index"; "object"; "of"; "tree" ]
            (keys j);
          rejects_changes "example" Sr.Example.of_json
            ~required:[ "content-id"; "index"; "object"; "of"; "tree" ]
            j;
          rejects "index 0" Sr.Example.of_json
            (with_members
               (List.map (fun (k, v) ->
                    if String.equal k "index" then (k, S.integer 0) else (k, v)))
               j);
          invalid_record "index 0" Sr.Example.to_json { x with index = 0 };
          invalid_record "an example as parent" Sr.Example.to_json
            { x with of_ = x.content_id };
          invalid_record "another content id" Sr.Example.to_json
            { x with content_id = r.content_id }
      | _ -> Alcotest.fail "one example");
      round_trips "example" Sr.Example.to_json Sr.Example.of_json examples;
      let sites = Sr.Site.of_tree ~tree:(Lazy.force head) tree in
      check_int "one record per site"
        (List.length (Tree.sites tree))
        (List.length sites);
      (match sites with
      | [ s ] ->
          check_string "site file" "README.md" (path_text s.file);
          let readme = List.assoc "README.md" stream_files in
          check_strings "site lines"
            [
              "# Notes";
              "@cites d#r@v1";
              "@cites d@*";
              "@cites gh/42";
              "@cites d#nope@v1";
              "@ack dangling README.md@L5C8 3f2a9c1d";
            ]
            (List.map (sub readme) s.lines);
          let j = Sr.Site.to_json s in
          check_strings "site keys" [ "file"; "lines"; "tree" ] (keys j);
          rejects_changes "site" Sr.Site.of_json
            ~required:[ "file"; "lines"; "tree" ]
            j;
          rejects "an inverted slice" Sr.Site.of_json
            (with_members
               (List.map (fun (k, v) ->
                    if String.equal k "lines" then
                      (k, J.array [ V.slice (slice 5 2) ])
                    else (k, v)))
               j);
          invalid_record "an inverted slice" Sr.Site.to_json
            { s with lines = [ slice 5 2 ] };
          invalid_record "empty site lines" Sr.Site.to_json
            { s with lines = [] };
          rejects "empty site lines json" Sr.Site.of_json
            (with_members
               (List.map (fun (k, v) ->
                    if String.equal k "lines" then (k, J.array []) else (k, v)))
               j);
          invalid_record "reversed site lines" Sr.Site.to_json
            { s with lines = List.rev s.lines };
          invalid_record "duplicate site line" Sr.Site.to_json
            { s with lines = [ slice 0 4; slice 0 4 ] };
          invalid_record "duplicate empty site line" Sr.Site.to_json
            { s with lines = [ slice 0 0; slice 0 0 ] };
          invalid_record "overlapping site lines" Sr.Site.to_json
            { s with lines = [ slice 0 5; slice 3 8 ] }
      | _ -> Alcotest.fail "one site");
      round_trips "site" Sr.Site.to_json Sr.Site.of_json sites)

(* @verifies documents#{give-edges@r1, give-file-findings@r1}
   Each record of the stream acks holds exactly the members of the stream
   contract, the subject included, which an acknowledgement requires: a record
   without its subject or with a hash prefix that is not 8 to 64 hex digits is
   refused. *)
let ack_records =
  case "acks records follow the stream contract" (fun () ->
      let tree = Lazy.force stream_tree in
      let acks = Sr.Ack.of_tree ~tree:(Lazy.force head) tree in
      check_int "one record per ack"
        (List.length (Tree.acks tree))
        (List.length acks);
      match acks with
      | [ a ] ->
          check_string "file" "README.md" (path_text a.file);
          check_string "class" "dangling"
            (Text.encode (Sinter_findings.Class_slug.to_text a.finding_class));
          check_string "subject" "README.md@L5C8"
            (Text.encode (Sinter_findings.Subject.to_text a.subject));
          check_string "hash prefix" "3f2a9c1d" (Text.encode a.hash_prefix);
          check_string "at" "6:1" (pos a.at);
          check_string "span" "@ack dangling README.md@L5C8 3f2a9c1d"
            (sub (List.assoc "README.md" stream_files) a.span);
          let required =
            [
              "after";
              "at";
              "file";
              "finding-class";
              "hash-prefix";
              "span";
              "subject";
              "tree";
            ]
          in
          let j = Sr.Ack.to_json a in
          check_strings "ack keys" required (keys j);
          rejects_changes "ack" Sr.Ack.of_json ~required j;
          rejects "a short hash prefix" Sr.Ack.of_json
            (with_members
               (List.map (fun (k, v) ->
                    if String.equal k "hash-prefix" then (k, jtext "3f2a9c1")
                    else (k, v)))
               j);
          rejects "a hash prefix that is no hex" Sr.Ack.of_json
            (with_members
               (List.map (fun (k, v) ->
                    if String.equal k "hash-prefix" then (k, jtext "3f2a9c1z")
                    else (k, v)))
               j);
          invalid_record "a short hash prefix" Sr.Ack.to_json
            { a with hash_prefix = text_of "3f2a" };
          invalid_record "inverted positions" Sr.Ack.to_json
            { a with at = a.after; after = a.at };
          round_trips "ack" Sr.Ack.to_json Sr.Ack.of_json acks
      | _ -> Alcotest.fail "one ack")

(* @verifies documents#{give-tests@r1}
   Each record of the stream tests holds exactly the members of the stream
   contract: its test ID is the path, #, and the 1-based index of the test in
   its file, its kind is test case or test suite, its name pieces are text or
   placeholder objects, and its enclosing suites are the test IDs of the
   suites that enclose it. Records round-trip, and the decoder and to_json
   refuse broken records. *)
let test_records =
  case "tests records follow the stream contract" (fun () ->
      let content = "// @cites d@v1\nsuite {\n  case(${n})\n}\ncase2()\n" in
      let suite =
        slice (index_of content "suite") (index_of content "}\n" + 1)
      in
      let inner = span_of content "case(${n})" in
      let other = span_of content "case2()" in
      let reader =
        pure_reader
          [
            ( "t/a.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = span_of content "// @cites d@v1";
                      tagged = true;
                    };
                  ]
                ~tests:
                  [
                    {
                      Cp.node_order = 1;
                      slice = suite;
                      kind = Test_suite;
                      name_path = [ own "suite" ];
                    };
                    {
                      node_order = 2;
                      slice = inner;
                      kind = Test_case;
                      name_path =
                        [
                          own "suite";
                          [
                            Text_piece (text_of "case ");
                            Placeholder (text_of "${n}");
                          ];
                        ];
                    };
                    {
                      node_order = 3;
                      slice = other;
                      kind = Test_case;
                      name_path = [ [] ];
                    };
                  ]
                () );
          ]
      in
      let tree =
        analyze
          [ code reader "t/a.rs" content; md "d.md" "# D\n@design d@v1\n" ]
      in
      let records = Sr.Test.of_tree ~tree:(Lazy.force head) tree in
      check_strings "tests"
        [
          "t/a.rs#1 suite [] 2:1 4:2";
          "t/a.rs#2 case [t/a.rs#1] 3:3 3:13";
          "t/a.rs#3 case [] 5:1 5:8";
        ]
        (List.map
           (fun (t : Sr.Test.t) ->
             Printf.sprintf "%s %s [%s] %s %s" (Text.encode t.test_id)
               (match t.kind with Test_case -> "case" | Test_suite -> "suite")
               (String.concat ";" (List.map Text.encode t.enclosing_suites))
               (pos t.at) (pos t.after))
           records);
      let required =
        [
          "after";
          "at";
          "code";
          "enclosing-suites";
          "kind";
          "name";
          "path";
          "tree";
          "test-id";
        ]
      in
      List.iter
        (fun t ->
          let j = Sr.Test.to_json t in
          check_strings "test keys" (List.sort String.compare required) (keys j);
          rejects_changes "test" Sr.Test.of_json ~required j)
        records;
      let second = List.nth records 1 in
      let j = Sr.Test.to_json second in
      check_string "kind" "\"test case\""
        (print_json (List.assoc "kind" (members j)));
      check_string "name"
        "[[{\"text\":\"suite\"}],[{\"text\":\"case \
         \"},{\"placeholder\":\"${n}\"}]]"
        (print_json (List.assoc "name" (members j)));
      check_string "an own name with no piece" "[[]]"
        (print_json
           (List.assoc "name" (members (Sr.Test.to_json (List.nth records 2)))));
      round_trips "test" Sr.Test.to_json Sr.Test.of_json records;
      rejects "another kind" Sr.Test.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "kind" then (k, jtext "test") else (k, v)))
           j);
      rejects "a piece with two members" Sr.Test.of_json
        (with_members
           (List.map (fun (k, v) ->
                if String.equal k "name" then
                  ( k,
                    J.array
                      [
                        J.array
                          [
                            jobject
                              [
                                ("text", jtext "a"); ("placeholder", jtext "b");
                              ];
                          ];
                      ] )
                else (k, v)))
           j);
      invalid_record "no own name" Sr.Test.to_json { second with name = [] };
      invalid_record "inverted positions" Sr.Test.to_json
        { second with at = second.after; after = second.at };
      List.iter
        (fun bad_id ->
          invalid_record ("bad test-id " ^ bad_id) Sr.Test.to_json
            { second with test_id = text_of bad_id };
          rejects
            ("bad test-id json " ^ bad_id)
            Sr.Test.of_json
            (with_members
               (List.map (fun (k, v) ->
                    if String.equal k "test-id" then (k, jtext bad_id)
                    else (k, v)))
               j))
        [
          "t/b.rs#2"; "t/a.rs#0"; "t/a.rs#02"; "t/a.rs"; "t/a.rs#"; "t/a.rs#1a";
        ];
      List.iter
        (fun (label, bad_suites) ->
          invalid_record label Sr.Test.to_json
            { second with enclosing_suites = List.map text_of bad_suites };
          rejects (label ^ " json") Sr.Test.of_json
            (with_members
               (List.map (fun (k, v) ->
                    if String.equal k "enclosing-suites" then
                      (k, J.array (List.map jtext bad_suites))
                    else (k, v)))
               j))
        [
          ("enclosing suite of another path", [ "t/b.rs#1" ]);
          ("enclosing suite is self", [ "t/a.rs#2" ]);
          ("enclosing suite is later", [ "t/a.rs#3" ]);
          ("duplicate enclosing suite", [ "t/a.rs#1"; "t/a.rs#1" ]);
          ("out-of-order enclosing suites", [ "t/a.rs#2"; "t/a.rs#1" ]);
        ])

(* @verifies documents#{give-declared-items@r1, give-edges@r1, give-sites@r1, give-canonical-objects@r1}
   For random trees of Markdown files, every record of the six streams that
   documents emits round-trips through its JSON encoding, and each record of
   declared-items holds exactly the required members of the stream contract
   with the optional members that its containment gives. *)
let stream_records_round_trip =
  property ~count:100 ~name:"stream records of random trees round-trip"
    ~print:print_tree tree_gen (fun files ->
      let tree = analyze (extract_all files) in
      let slot = Lazy.force head in
      let trip to_json of_json records =
        List.for_all
          (fun r ->
            let j = to_json r in
            match of_json j with
            | Ok r' -> J.equal j (to_json r')
            | Error _ -> false)
          records
      in
      trip Sr.Declared_item.to_json Sr.Declared_item.of_json
        (Sr.Declared_item.of_tree ~tree:slot tree)
      && trip Sr.Example.to_json Sr.Example.of_json
           (Sr.Example.of_tree ~tree:slot tree)
      && trip Sr.Site.to_json Sr.Site.of_json (Sr.Site.of_tree ~tree:slot tree)
      && trip Sr.Edge.to_json Sr.Edge.of_json (Sr.Edge.of_tree ~tree:slot tree)
      && trip Sr.Test.to_json Sr.Test.of_json (Sr.Test.of_tree ~tree:slot tree)
      && trip Sr.Ack.to_json Sr.Ack.of_json (Sr.Ack.of_tree ~tree:slot tree)
      && List.for_all
           (fun (r : Sr.Declared_item.t) ->
             let optional =
               (match r.design with
                 | Some _ -> [ "design"; "design-id" ]
                 | None -> [])
               @
               match r.specification with
               | Some _ -> [ "specification"; "specification-id" ]
               | None -> []
             in
             List.equal String.equal
               (List.sort String.compare (declared_keys @ optional))
               (keys (Sr.Declared_item.to_json r))
             && Bool.equal r.slug_owner
                  (match r.kind with
                  | Design -> true
                  | Spec ->
                      Option.is_none r.design
                      && not (String.contains (Text.encode r.name) '#')
                  | _ -> false))
           (Sr.Declared_item.of_tree ~tree:slot tree))

let subject_of s =
  match Sinter_findings.Subject.of_text (text_of s) with
  | Ok subj -> subj
  | Error _ -> Alcotest.failf "invalid subject %s" s

let cid_of s =
  match Cid.of_string s with
  | Some c -> c
  | None -> Alcotest.failf "invalid content id %s" s

let item_text_of (it : Tree.declared_item) =
  match Obj.view it.object_ with
  | Declared_item { text; _ } -> Text.encode text
  | _ -> Alcotest.fail "expected declared item object"

let example_text_of (ex : Tree.example) =
  match Obj.view ex.object_ with
  | Example { text; _ } -> Text.encode text
  | _ -> Alcotest.fail "expected example object"

(* @verifies documents#{give-declared-items@r1, give-edges@r1, give-sites@r1, give-tests@r1, give-canonical-objects@r1}
   Stream record codecs enforce exact position bounds up to Json.max_integer,
   equal start and end positions, exact 8-to-64 lowercase hex hash prefixes,
   strict test-id digit bounds, paired optional containment fields, touching
   site slices, and target, source, and cited consistency across all edge
   variants. *)
let stream_record_boundaries =
  case "stream record codecs enforce exact field and cross-field boundaries"
    (fun () ->
      let tree = Lazy.force stream_tree in
      let slot = Lazy.force head in
      let items = Sr.Declared_item.of_tree ~tree:slot tree in
      let r = find_item "d#r" items in
      let ds = find_item "d#s" items in
      let top_a = find_item "top#a" items in
      let unknown_cid = cid_of "foo:00000000000000000000000000000000" in
      let max_i = J.max_integer in
      let max_pos = { Lines.line = max_i; column = max_i } in
      round_trips "declared item at exact max_integer and equal positions"
        Sr.Declared_item.to_json Sr.Declared_item.of_json
        [
          {
            r with
            at = max_pos;
            after = max_pos;
            declaration_span = slice 0 max_i;
          };
        ];
      invalid_record "line 0" Sr.Declared_item.to_json
        { r with at = { Lines.line = 0; column = 1 } };
      invalid_record "column 0" Sr.Declared_item.to_json
        { r with at = { Lines.line = 1; column = 0 } };
      invalid_record "line above max_integer" Sr.Declared_item.to_json
        {
          r with
          at = { Lines.line = max_i + 1; column = 1 };
          after = { Lines.line = max_i + 1; column = 2 };
        };
      invalid_record "column above max_integer" Sr.Declared_item.to_json
        {
          r with
          at = { Lines.line = 1; column = max_i + 1 };
          after = { Lines.line = 1; column = max_i + 2 };
        };
      invalid_record "slice above max_integer" Sr.Declared_item.to_json
        { r with declaration_span = slice 0 (max_i + 1) };
      invalid_record "design id not a design cid" Sr.Declared_item.to_json
        { r with design = Some (text_of "d", r.content_id) };
      invalid_record "design id unknown kind" Sr.Declared_item.to_json
        { r with design = Some (text_of "d", unknown_cid) };
      let j_ds = Sr.Declared_item.to_json ds in
      rejects "design without design-id on design-only item"
        Sr.Declared_item.of_json
        (with_members
           (List.filter (fun (k, _) -> not (String.equal k "design-id")))
           j_ds);
      rejects "design-id without design on design-only item"
        Sr.Declared_item.of_json
        (with_members
           (List.filter (fun (k, _) -> not (String.equal k "design")))
           j_ds);
      let j_top_a = Sr.Declared_item.to_json top_a in
      rejects "specification without specification-id" Sr.Declared_item.of_json
        (with_members
           (List.filter (fun (k, _) -> not (String.equal k "specification-id")))
           j_top_a);
      rejects "specification-id without specification" Sr.Declared_item.of_json
        (with_members
           (List.filter (fun (k, _) -> not (String.equal k "specification")))
           j_top_a);
      let multi_ex_tree =
        analyze
          [
            md "m.md"
              "# D\n\
               @design d@v1\n\n\
               @example Ex1 [d](sinter:d@v1).\n\n\
               @example Ex2 [d](sinter:d@v1).\n\n\
               ## R\n\
               @req r@v1\n\n\
               @example Ex3 [d](sinter:d@v1).\n";
          ]
      in
      let multi_ex = Sr.Example.of_tree ~tree:slot multi_ex_tree in
      check_int "three examples across two items" 3 (List.length multi_ex);
      let multi_edges = Sr.Edge.of_tree ~tree:slot multi_ex_tree in
      round_trips "multiple examples and example edges" Sr.Edge.to_json
        Sr.Edge.of_json multi_edges;
      let ex1 = List.hd multi_ex in
      invalid_record "example parent with unknown kind cid" Sr.Example.to_json
        { ex1 with of_ = unknown_cid };
      let site = List.hd (Sr.Site.of_tree ~tree:slot tree) in
      round_trips "site with touching and empty-then-nonempty slices"
        Sr.Site.to_json Sr.Site.of_json
        [
          { site with lines = [ slice 0 4; slice 4 8 ] };
          { site with lines = [ slice 0 0; slice 0 4 ] };
        ];
      let edges = Sr.Edge.of_tree ~tree:slot tree in
      let pin =
        List.find
          (fun (e : Sr.Edge.t) ->
            e.source = Sr.Edge.Site && Option.is_some e.target_label)
          edges
      in
      let name =
        List.find
          (fun (e : Sr.Edge.t) ->
            Option.is_some e.target_name && Option.is_none e.target_label)
          edges
      in
      let ext =
        List.find
          (fun (e : Sr.Edge.t) ->
            match e.cited with Sr.Edge.Cited_external _ -> true | _ -> false)
          edges
      in
      let dangling =
        List.find (fun (e : Sr.Edge.t) -> e.cited = Sr.Edge.No_cited) edges
      in
      invalid_record "pin target with unbuildable name" Sr.Edge.to_json
        { pin with target_name = Some (text_of "BAD NAME") };
      invalid_record "name target with unbuildable name" Sr.Edge.to_json
        { name with target_name = Some (text_of "BAD NAME") };
      invalid_record "ext target with unbuildable external ref" Sr.Edge.to_json
        { ext with cited = Sr.Edge.Cited_external (text_of "bad") };
      invalid_record "to_ is a declared item cid" Sr.Edge.to_json
        { pin with to_ = r.content_id };
      invalid_record
        "declared source with non-declared core cid and matching subject"
        Sr.Edge.to_json
        {
          dangling with
          source = Sr.Edge.Declared pin.to_;
          fits = false;
          subject =
            subject_of
              (Cid.to_string pin.to_ ^ " cites " ^ Cid.to_string dangling.to_);
        };
      invalid_record
        "declared source with unknown kind cid and matching subject"
        Sr.Edge.to_json
        {
          dangling with
          source = Sr.Edge.Declared unknown_cid;
          fits = false;
          subject =
            subject_of
              (Cid.to_string unknown_cid ^ " cites "
             ^ Cid.to_string dangling.to_);
        };
      invalid_record "example source with non-example id and matching subject"
        Sr.Edge.to_json
        {
          dangling with
          source =
            Sr.Edge.Example { id = r.content_id; parent_id = r.content_id };
          fits = false;
          subject =
            subject_of
              (Cid.to_string r.content_id ^ " cites "
             ^ Cid.to_string dangling.to_);
        };
      let test_code = "t() {}\n" in
      let test_reader =
        pure_reader
          [
            ( "t/a.rs",
              nodes
                ~tests:
                  [
                    {
                      Cp.node_order = 1;
                      slice = span_of test_code "t() {}";
                      kind = Test_case;
                      name_path = [ own "t" ];
                    };
                  ]
                () );
          ]
      in
      let t_rec =
        List.hd
          (Sr.Test.of_tree ~tree:slot
             (analyze [ code test_reader "t/a.rs" test_code ]))
      in
      List.iter
        (fun good_id ->
          round_trips
            ("good test-id " ^ good_id)
            Sr.Test.to_json Sr.Test.of_json
            [ { t_rec with test_id = text_of good_id } ])
        [
          "t/a.rs#9"; "t/a.rs#10"; "t/a.rs#19"; "t/a.rs#" ^ string_of_int max_i;
        ];
      List.iter
        (fun bad_id ->
          invalid_record
            ("boundary bad test-id " ^ bad_id)
            Sr.Test.to_json
            { t_rec with test_id = text_of bad_id })
        [
          "t/a.rs#1/";
          "t/a.rs#1:";
          "t/a.rs#1_0";
          "t/a.rs#" ^ string_of_int (max_i + 1);
        ];
      let ack = List.hd (Sr.Ack.of_tree ~tree:slot tree) in
      let hex64 = String.make 60 '0' ^ "09af" in
      round_trips "ack with 0, 9, a, f and 64-char prefix" Sr.Ack.to_json
        Sr.Ack.of_json
        [
          { ack with hash_prefix = text_of "09af09af" };
          { ack with hash_prefix = text_of hex64 };
        ];
      invalid_record "ack with 65-char prefix" Sr.Ack.to_json
        { ack with hash_prefix = text_of (hex64 ^ "0") };
      invalid_record "ack with non-hex at index 0" Sr.Ack.to_json
        { ack with hash_prefix = text_of "z0123456" })

(* @verifies documents#{give-file-findings@r1}
   Typo-tag detection uses true Damerau-Levenshtein distance at threshold 2,
   and ignored-tag detection checks ASCII tag-word boundaries, inline
   descriptions outside code spans across all inline and block contexts, and
   non-first paragraph tag lines. *)
let typo_and_ignored_tag_boundaries =
  case "typo-tag edit distance and ignored-tag code-span boundaries" (fun () ->
      let typo_cases =
        [
          ("@r x@v1\n", true);
          ("@eqx x@v1\n", true);
          ("@ka x@v1\n", true);
          ("@ba x@v1\n", false);
          ("@kaz x@v1\n", false);
          ("@erqqq x@v1\n", false);
        ]
      in
      List.iter
        (fun (line, expect_typo) ->
          let e = md "t.md" ("# H\n" ^ line) in
          let has_typo =
            List.exists
              (fun (f : Fe.file_finding) -> f.class_ = Fe.Typo_tag)
              (Fe.file_findings e)
          in
          check_bool ("typo for " ^ String.trim line) expect_typo has_typo)
        typo_cases;
      let ignored_md =
        "First.\n\n@reqz\n@reqA\n@reqZ\n@req0\n@req9\n@req-\n@\n  @req"
      in
      let e_ign = md "ign.md" ignored_md in
      check_strings "ignored-tag boundary chars and leading space at EOF"
        [
          "ign.md@L3C1 Tag line starting with @reqz stands outside any tag \
           paragraph and is ignored.";
          "ign.md@L4C1 Tag line starting with @reqA stands outside any tag \
           paragraph and is ignored.";
          "ign.md@L5C1 Tag line starting with @reqZ stands outside any tag \
           paragraph and is ignored.";
          "ign.md@L6C1 Tag line starting with @req0 stands outside any tag \
           paragraph and is ignored.";
          "ign.md@L7C1 Tag line starting with @req9 stands outside any tag \
           paragraph and is ignored.";
          "ign.md@L8C1 Tag line starting with @req- stands outside any tag \
           paragraph and is ignored.";
          "ign.md@L10C3 Tag line starting with @req stands outside any tag \
           paragraph and is ignored.";
        ]
        (List.map
           (fun (f : Fe.file_finding) ->
             Printf.sprintf "%s %s"
               (Text.encode (Sinter_findings.Subject.to_text f.subject))
               (Text.encode (Sinter_findings.Message.to_text f.message)))
           (Fe.file_findings e_ign));
      let desc_md =
        "# D\n\
         @design d@v1 @cites\n\
         @extern req:x @cites\n\
         @cites d@v1 foo\t@req\n\
         @deprecated foo@req\n\n\
         ## R1\n\
         @req r1@v1 @cites`x`\n\n\
         ## R2\n\
         @req r2@v1 `x` @cites\n\n\
         ## R3\n\
         @req r3@v1 ` @cites` *` @req`* **` @spec`** [` @term`](u) ![` \
         @atom`](i)\n\n\
         - @req r4@v1 ` @cites`\n"
      in
      let e_desc = md "desc.md" desc_md in
      check_strings "inline description ignored-tag findings in markdown"
        [
          "desc.md@L2C14";
          "desc.md@L3C15";
          "desc.md@L4C17";
          "desc.md@L8C12";
          "desc.md@L11C16";
        ]
        (List.map
           (fun (f : Fe.file_finding) ->
             Text.encode (Sinter_findings.Subject.to_text f.subject))
           (Fe.file_findings e_desc));
      let code_desc =
        "// @req d#a@v1 ` @cites`\n\
         // ===\n\
         // > q\n\
         // @req d#b@v1 ` @cites`\n\
         // @cites d@v1 @req\n\
         // @deprecated @req\n\
         // @extern req:x @req\n"
      in
      let code_reader =
        pure_reader
          [
            ( "c.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length code_desc - 1);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let e_cdesc = code code_reader "c.rs" code_desc in
      check_strings "inline description ignored-tag findings in code"
        [ "c.rs@L5C16"; "c.rs@L6C16"; "c.rs@L7C18" ]
        (List.map
           (fun (f : Fe.file_finding) ->
             Text.encode (Sinter_findings.Subject.to_text f.subject))
           (Fe.file_findings e_cdesc)))

(* @verifies documents#{give-file-findings@r1, give-declared-items@r1, give-sites@r1, give-canonical-objects@r1}
   Front matter stripping handles two-line delimiters, lone CR at EOF, non-blank
   after delimiters, and non-delimiter repeated lines; Markdown parsing handles
   BOM with multiple NUL bytes, Setext headings with leading whitespace, task
   markers inside and outside list items, multi-line citations, and invalid
   citation and ack site seeds. *)
let markdown_extraction_and_front_matter_boundaries =
  case "front matter, BOM+NUL, task markers, Setext, and multi-line citations"
    (fun () ->
      (match
         Fe.extract_markdown
           ~limits:{ ML.default with size = 0 }
           ~binding:(Lazy.force binding) ~reader_index:1 ~path:(path_of "f.md")
           ~bytes:"---\r\n---\r\n"
       with
      | Ok _ -> ()
      | Error e ->
          Alcotest.failf "2-line front matter failed: %s" (error_text e));
      ignore (md "cr1.md" "---\r---\r");
      ignore (md "cr2.md" "---\r---");
      check_int "non-blank after delimiter is not front matter" 1
        (List.length
           (Fe.declarations (md "nb1.md" "--- x\n@design d@v1\n\n---\n")));
      check_int "non-blank at index 3 is not front matter" 1
        (List.length
           (Fe.declarations (md "nb2.md" "---x\n@design d@v1\n\n---\n")));
      check_int "repeated non-delimiter 3-char lines are not front matter" 1
        (List.length (Fe.declarations (md "nb3.md" "# D\n@design d@v1\n# D\n")));
      let crlf_sites =
        md "crlf.md" "# S1\r\n@cites a@r1\r\n# S2\r\n@cites b@r1\r\n"
      in
      (match Fe.site_info crlf_sites with
      | Fe.Markdown_sites { text_line_of_file_line; _ } ->
          check_ints "CRLF text line numbers" [ 1; 2; 3; 4 ]
            (List.filter_map Fun.id (Array.to_list text_line_of_file_line))
      | _ -> Alcotest.fail "expected Markdown_sites");
      check_int "two CRLF sites" 2
        (List.length (Tree.sites (analyze [ crlf_sites ])));
      let bom_nul =
        "\xEF\xBB\xBF# D\n\
         @design d@v1 \000a \000b [x](sinter:d@v1) \000` @cites`"
      in
      let e_bn = md "bn.md" bom_nul in
      check_int "BOM+NUL no ignored-tag finding" 0
        (List.length (Fe.file_findings e_bn));
      check_strings "BOM+NUL inline citation span" [ "2:20-2:36" ]
        (List.map
           (fun (ic : Fe.inline_citation) ->
             Printf.sprintf "%s-%s" (pos ic.span.at) (pos ic.span.after))
           (Fe.inline_citations e_bn));
      let e_setext = md "st.md" "Title\n \t@req x@v1\n===\n" in
      check_strings "Setext line 2 ignored-tag position" [ "st.md@L2C3" ]
        (List.map
           (fun (f : Fe.file_finding) ->
             Text.encode (Sinter_findings.Subject.to_text f.subject))
           (Fe.file_findings e_setext));
      let task_md =
        "[ ] @design nottop@v1\n\n\
         [ ] @req notsecond@v1\n\n\
         # H\n\
         [ ] @design nothead@v1\n\n\
         - [ ] @req a@v1\n\
         - [x] @req b@v1\n\
         - [X]  \t@req c@v1\n\
         - [x]\t@req d@v1\n\
         - [X]\t @req e@v1\n\
         - [ ]\t@req f@v1\n\
         - [ ]\n\
         - [ ] \n\
         - [ ]x\n\
         - First.\n\n\
        \  [ ] @req notp2@v1\n\n\
        \  [ ] @example notex\n\
         - [ ] "
      in
      let e_task = md "task.md" task_md in
      check_strings "task marker declarations only in list item paragraph 1"
        [ "a 8:7"; "b 9:7"; "c 10:9"; "d 11:7"; "e 12:8"; "f 13:7" ]
        (List.map
           (fun (d : Fe.declaration) ->
             Printf.sprintf "%s %s" d.slug (pos d.span.at))
           (Fe.declarations e_task));
      check_int "no ignored-tag from [ ] prefixed non-list paragraphs" 0
        (List.length (Fe.file_findings e_task));
      let ex_indent_md =
        "# D\n\
         @design d@v1\n\n\
         @example\n\
        \    code\n\n\
         - @req r@v1\n\n\
        \  @example\n\n\
        \   a\n\
        \  \tb\n\n\
        \  ```\n\
        \   x\n\
        \  ```\n\n\
        \      code\n"
      in
      let t_ex = analyze [ md "exi.md" ex_indent_md ] in
      check_strings "example indentation stripping for non-list and list items"
        [ "code:\n| code\n"; "paragraph: a b\ncode:\n|  x\ncode:\n| code\n" ]
        (List.map example_text_of (Tree.examples t_ex));
      let ml_cit_md =
        "# D\n\
         @design d@v1\n\
        \  @cites {\n\
        \ \td#{a@v1, b@v1, },\n\
        \  d#{c@v1, e@v1},\n\
        \  d@v1\n\
         } note\n"
      in
      let e_mlc = md "mlc.md" ml_cit_md in
      check_strings "multi-line citation entries and spans"
        [
          "4:6-4:10 [3]";
          "4:12-4:16 [3]";
          "5:6-5:10 [4]";
          "5:12-5:16 [4]";
          "6:3-6:7 [5]";
        ]
        (List.concat_map
           (fun (c : Fe.citation) ->
             List.map
               (fun (ce : Fe.citation_entry) ->
                 Printf.sprintf "%s-%s [%s]" (pos ce.span.at)
                   (pos ce.span.after)
                   (String.concat "," (List.map string_of_int ce.file_lines)))
               c.entries)
           (Fe.citations e_mlc));
      let t_mlc = analyze [ e_mlc ] in
      check_string "multi-line citation continuation lines omitted from text"
        "paragraph: note\n"
        (item_text_of (List.hd (Tree.items t_mlc)));
      let inv_cit_md = md "ic.md" "# S\n@cites bad!\n" in
      let inv_ack_md = md "ia.md" "# S\n@ack bad\n" in
      let inv_req_md = md "ir.md" "# S\n@req bad!\n" in
      check_int "invalid @cites makes a site" 1
        (List.length (Tree.sites (analyze [ inv_cit_md ])));
      check_int "invalid @ack makes a site" 1
        (List.length (Tree.sites (analyze [ inv_ack_md ])));
      check_int "invalid @req makes no site" 0
        (List.length (Tree.sites (analyze [ inv_req_md ]))))

(* @verifies documents#{give-tests@r1, give-sites@r1, give-declared-items@r1, give-canonical-objects@r1}
   Code extraction handles comment sigil precedence, leading spaces, unclosed
   block comments, blank lines inside comments, touching and CRLF sequences,
   nested and trailing comments, tab indentation, spec scopes, code tag blocks
   with examples, and full Markdown block synthesis in code comments. *)
let code_extraction_and_comment_boundaries =
  case "code comment stripping, attachment, tag blocks, and synthesis"
    (fun () ->
      let sigils_a =
        {
          Cp.line = [ "//"; "///"; "%%" ];
          block = [ ("/*", "*/"); ("/**", "*/"); ("%%", "%%") ];
          inner = [ "*"; "**" ];
        }
      in
      let ml_line = "  // @req d#r@v1\n  ///  body\n" in
      let r1 =
        pure_reader ~sigils:sigils_a
          [
            ( "a.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length ml_line - 1);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let t1 =
        analyze [ md "d.md" "# D\n@design d@v1\n"; code r1 "a.rs" ml_line ]
      in
      check_string "multi-line Line_comment with leading spaces and ///"
        "paragraph: body\n"
        (item_text_of (List.hd (Tree.items t1)));
      let unclosed = "/* @req d#u@v1" in
      let r_unc =
        pure_reader ~sigils:sigils_a
          [
            ( "u.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length unclosed);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      check_strings "unclosed single-line block comment keeps full tag" [ "u" ]
        (List.filter_map
           (fun (d : Fe.declaration) -> d.part_name)
           (Fe.declarations (code r_unc "u.rs" unclosed)));
      let same_op = "%% @req d#p@v1 %%" in
      let r_same =
        pure_reader ~sigils:sigils_a
          [
            ( "p.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length same_op);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let t_same =
        analyze [ md "d.md" "# D\n@design d@v1\n"; code r_same "p.rs" same_op ]
      in
      check_string "equal-length line sigil wins over block sigil"
        "paragraph: %%\n"
        (item_text_of (List.nth (Tree.items t_same) 1));
      let blank_blk = "/*\n  @req d#r@v1\nx\n\n      code\n*/\n" in
      let r_blank =
        pure_reader ~sigils:sigils_a
          [
            ( "bl.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length blank_blk - 1);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let e_blank = code r_blank "bl.rs" blank_blk in
      let t_blank = analyze [ md "d.md" "# D\n@design d@v1\n"; e_blank ] in
      check_string "1-char non-wsp line sets margin and blank line is skipped"
        "paragraph: x\ncode:\n|   code\n"
        (item_text_of (List.hd (Tree.items t_blank)));
      let sl_src = "ab\n\n@cites d@v1\n\n@cites e@v1\n" in
      let r_sl =
        pure_reader
          ~sigils:{ Cp.line = []; block = []; inner = [] }
          [
            ( "sl.rs",
              nodes
                ~comments:
                  [
                    { Cp.node_order = 0; slice = slice 2 16; tagged = true };
                    { Cp.node_order = 1; slice = slice 16 28; tagged = true };
                  ]
                () );
          ]
      in
      let e_sl = code r_sl "sl.rs" sl_src in
      check_strings "slice_lines exact boundaries on empty and line-edge slices"
        [ "(3,3)"; "(4,15)"; "(17,28)" ]
        (List.map
           (fun (s : Text.slice) -> Printf.sprintf "(%d,%d)" s.from s.to_)
           (Array.to_list (Fe.file_lines e_sl)));
      (match Fe.site_info e_sl with
      | Fe.Code_sites { sequences = [ s1; s2 ] } ->
          check_ints "slice_lines excludes empty lines from text_lines" [ 3 ]
            s1.text_lines;
          check_ints "slice_lines second comment text_lines" [ 5 ] s2.text_lines
      | _ -> Alcotest.fail "expected two code site sequences in sl.rs");
      let adj_src = "@cites d@v1[x](sinter:d@v1)" in
      let r_adj =
        pure_reader
          ~sigils:{ Cp.line = []; block = []; inner = [] }
          [
            ( "adj.rs",
              nodes
                ~comments:
                  [
                    { Cp.node_order = 0; slice = slice 0 11; tagged = true };
                    { Cp.node_order = 1; slice = slice 11 27; tagged = true };
                  ]
                () );
          ]
      in
      let e_adj = code r_adj "adj.rs" adj_src in
      check_strings "adjacent citation slice maps to exact file_line 0"
        [ "[0]" ]
        (List.concat_map
           (fun (c : Fe.citation) ->
             List.map
               (fun (ce : Fe.citation_entry) ->
                 "["
                 ^ String.concat "," (List.map string_of_int ce.file_lines)
                 ^ "]")
               c.entries)
           (Fe.citations e_adj));
      check_strings "adjacent inline citation slice maps to exact file_line 1"
        [ "[1]" ]
        (List.map
           (fun (ic : Fe.inline_citation) ->
             "["
             ^ String.concat "," (List.map string_of_int ic.file_lines)
             ^ "]")
           (Fe.inline_citations e_adj));
      let seq_src =
        "// @cites a@v1\r\n\
         // @cites b@v1\n\
         // @cites c@v1\r// @cites d@v1\n\
         x = 1; // @cites e@v1\n\
         // @cites f@v1\n\n\
         /* @cites g@v1 *//* @cites h@v1 */\n\n\
         /* @cites i@v1\n\
         */ \r \n\
         // @cites j@v1\n\n\
         // @cites k@v1\r\n\
         x\n\
         // @cites m@v1\n\n\
         /* @cites n@v1 */\n\
         /* @cites o@v1 */\n"
      in
      let c_n = span_of seq_src "/* @cites n@v1 */" in
      let c_o = span_of seq_src "/* @cites o@v1 */" in
      let r_seq =
        pure_reader ~sigils:sigils_a
          [
            ( "seq.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = span_of seq_src "// @cites a@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 1;
                      slice = span_of seq_src "// @cites b@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 2;
                      slice = span_of seq_src "// @cites c@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 3;
                      slice = span_of seq_src "// @cites d@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 4;
                      slice = span_of seq_src "// @cites e@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 5;
                      slice = span_of seq_src "// @cites f@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 6;
                      slice = span_of seq_src "/* @cites g@v1 */";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 7;
                      slice = span_of seq_src "/* @cites h@v1 */";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 8;
                      slice = span_of seq_src "/* @cites i@v1\n*/";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 9;
                      slice = span_of seq_src "// @cites j@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 10;
                      slice = span_of seq_src "// @cites k@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 11;
                      slice = span_of seq_src "// @cites m@v1";
                      tagged = true;
                    };
                    { Cp.node_order = 12; slice = c_n; tagged = true };
                    {
                      Cp.node_order = 13;
                      slice = slice c_n.to_ c_o.to_;
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let e_seq = code r_seq "seq.rs" seq_src in
      (match Fe.site_info e_seq with
      | Fe.Code_sites { sequences } ->
          check_int
            "CRLF merges, lone CR, code-between, and touching split/merge" 11
            (List.length sequences)
      | _ -> Alcotest.fail "expected Code_sites");
      check_int "lone CR same-line sequences merge into one tree site" 10
        (List.length (Tree.sites (analyze [ e_seq ])));
      let att_src =
        "\t// @spec s1@v1\n\
         fn f() { /* @req r1@v1 */ }\n\
         /* @verifies d#a@v1 */fn g2() {}\n\
         /* @verifies d#a@v1 */xfn h2() {}\n\
         // @verifies d#a@v1\n\
         xfn t2() {}\n"
      in
      let fn_f = span_of att_src "fn f() { /* @req r1@v1 */ }" in
      let inner_r1 = span_of att_src "/* @req r1@v1 */" in
      let r_att =
        pure_reader ~sigils:sigils_a
          [
            ( "att.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = span_of att_src "// @spec s1@v1";
                      tagged = true;
                    };
                    { Cp.node_order = 2; slice = inner_r1; tagged = true };
                    {
                      Cp.node_order = 3;
                      slice = span_of att_src "/* @verifies d#a@v1 */";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 5;
                      slice =
                        slice
                          (index_of att_src "/* @verifies d#a@v1 */xfn h2")
                          (index_of att_src "xfn h2");
                      tagged = true;
                    };
                    {
                      Cp.node_order = 7;
                      slice = span_of att_src "// @verifies d#a@v1";
                      tagged = true;
                    };
                  ]
                ~definitions:[ { Cp.node_order = 1; slice = fn_f } ]
                ~tests:
                  [
                    {
                      Cp.node_order = 4;
                      slice = span_of att_src "fn g2() {}";
                      kind = Test_case;
                      name_path = [ own "g2" ];
                    };
                    {
                      Cp.node_order = 6;
                      slice = span_of att_src "fn h2() {}";
                      kind = Test_case;
                      name_path = [ own "h2" ];
                    };
                    {
                      Cp.node_order = 8;
                      slice = span_of att_src "fn t2() {}";
                      kind = Test_case;
                      name_path = [ own "t2" ];
                    };
                  ]
                () );
          ]
      in
      let e_att = code r_att "att.rs" att_src in
      let t_att = analyze [ md "d.md" "# D\n@design d@v1\n"; e_att ] in
      check_strings "tab attach and spec scope" [ "s1"; "s1#r1"; "d" ]
        (List.map
           (fun (it : Tree.declared_item) -> Text.encode it.name)
           (Tree.items t_att));
      let s1_scope =
        (List.find
           (fun (d : Fe.declaration) -> String.equal d.slug "s1")
           (Fe.declarations e_att))
          .scope
      in
      check_ints "s1 attached scope holds own and inner comment only" [ 0; 1 ]
        (Option.value ~default:[] s1_scope);
      check_ints "test attachment touching vs blocked by non-deco code"
        [ 1; 0; 0 ]
        (List.map
           (fun (t : Sinter_documents_extract.File_test.t) ->
             List.length t.comments)
           (Fe.tests e_att));
      let line1_src = "x// @spec s2@v1\n// @req r@v1\n" in
      let line2_src = "\nx// @spec s3@v1\nfn f() { /* @req r@v1 */ }\n" in
      let r_l2 =
        pure_reader ~sigils:sigils_a
          [
            ( "l1.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = span_of line1_src "// @spec s2@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 1;
                      slice = span_of line1_src "// @req r@v1";
                      tagged = true;
                    };
                  ]
                () );
            ( "l2.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = span_of line2_src "// @spec s3@v1";
                      tagged = true;
                    };
                    {
                      Cp.node_order = 2;
                      slice = span_of line2_src "/* @req r@v1 */";
                      tagged = true;
                    };
                  ]
                ~definitions:
                  [
                    {
                      Cp.node_order = 1;
                      slice = span_of line2_src "fn f() { /* @req r@v1 */ }";
                    };
                  ]
                () );
          ]
      in
      let e_l1 = code r_l2 "l1.rs" line1_src in
      check_ints "code at char 0 blocks file-wide spec scope on line 1" [ 0 ]
        (Option.value ~default:[] (List.hd (Fe.declarations e_l1)).scope);
      let e_l2 = code r_l2 "l2.rs" line2_src in
      check_ints "code on line 2 blocks attach on line 2" [ 0 ]
        (Option.value ~default:[] (List.hd (Fe.declarations e_l2)).scope);
      let nest_src =
        "/* @cites a@v1 // @cites b@v1 */fn t() {} /* @cites c@v1 */\n"
      in
      let c_outer = span_of nest_src "/* @cites a@v1 // @cites b@v1 */" in
      let c_mid = slice c_outer.from (c_outer.from + 20) in
      let c_inner_mid = slice (c_outer.from + 3) (c_outer.from + 15) in
      let c_inner_same_end =
        slice (index_of nest_src "// @cites b@v1") c_outer.to_
      in
      let c_later = span_of nest_src "/* @cites c@v1 */" in
      let r_nest =
        pure_reader ~sigils:sigils_a
          [
            ( "nest.rs",
              nodes
                ~comments:
                  [
                    { Cp.node_order = 0; slice = c_later; tagged = true };
                    { Cp.node_order = 1; slice = c_mid; tagged = true };
                    { Cp.node_order = 3; slice = c_inner_mid; tagged = true };
                    { Cp.node_order = 4; slice = c_outer; tagged = true };
                    {
                      Cp.node_order = 5;
                      slice = c_inner_same_end;
                      tagged = true;
                    };
                    {
                      Cp.node_order = 4;
                      slice = c_inner_same_end;
                      tagged = false;
                    };
                  ]
                ~tests:
                  [
                    {
                      Cp.node_order = 6;
                      slice = span_of nest_src "fn t() {}";
                      kind = Test_suite;
                      name_path = [ own "s" ];
                    };
                    {
                      Cp.node_order = 7;
                      slice = span_of nest_src "fn t()";
                      kind = Test_case;
                      name_path = [ own "s"; own "c" ];
                    };
                    {
                      Cp.node_order = 8;
                      slice = span_of nest_src "t() {}";
                      kind = Test_case;
                      name_path = [ own "s"; own "c2" ];
                    };
                  ]
                () );
          ]
      in
      let e_nest = code r_nest "nest.rs" nest_src in
      check_int "nested and overlapping comments extract 3 tests" 3
        (List.length (Fe.tests e_nest));
      check_strings "nested comment keeps outer and later, drops inner comments"
        [ "1:4-1:21"; "1:4-1:31"; "1:46-1:58" ]
        (List.map
           (fun (c : Fe.citation) ->
             Printf.sprintf "%s-%s" (pos c.span.at) (pos c.span.after))
           (Fe.citations e_nest));
      check_ints "nested comment attaches outer comments to suite only"
        [ 3; 0; 0 ]
        (List.map
           (fun (t : Sinter_documents_extract.File_test.t) ->
             List.length t.comments)
           (Fe.tests e_nest));
      let scope_src = "// @spec sp@v1\n#[deco]\n@req a@v1\n// @req b@v1\n" in
      let sp_def = span_of scope_src "@req a@v1" in
      let r_sp =
        pure_reader ~sigils:sigils_a
          [
            ( "sp.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = span_of scope_src "// @spec sp@v1";
                      tagged = true;
                    };
                    { Cp.node_order = 3; slice = sp_def; tagged = true };
                    {
                      Cp.node_order = 4;
                      slice = span_of scope_src "// @req b@v1";
                      tagged = true;
                    };
                  ]
                ~decorations:
                  [ { Cp.node_order = 1; slice = span_of scope_src "#[deco]" } ]
                ~definitions:[ { Cp.node_order = 2; slice = sp_def } ]
                () );
          ]
      in
      let e_sp = code r_sp "sp.rs" scope_src in
      check_ints "spec_scope exact boundary match" [ 0; 1 ]
        (Option.value ~default:[] (List.hd (Fe.declarations e_sp)).scope);
      let blocks_src =
        "// @example stray\n\
         // @cites {\n\
         //   d@v1\n\
         // }\n\
         // @design cd@v1\n\
         // @req r1@v1 a\n\
         // @req r2@v1 b\n\
         // @ack bad\n\
         // @extern req:z\n\
         // prose1\n\
         //\n\
         // <div>hi</div>\n\
         //\n\
         // ---\n\
         //\n\
         // > q\n\
         //\n\
         // >\n\
         //\n\
         // 3. item\n\
         //\n\
         // @example Ex inline.\n\
         //\n\
         // - list item\n\
         //\n\
         //   @example\n\
         //   List ex.\n\
         // @req afterex@v1\n"
      in
      let last_tag_src = "// @req d#last@v1\n// Body.\n// @cites d@v1\n" in
      let ext_mid_src = "// @req d#em@v1\n// p1\n// @extern req:z\n// p2\n" in
      let pre_ex_src =
        "// @cites d@v1\n// @example\n// prose\n// @req d#pe@v1\n"
      in
      let ic_src = "// @cites bad!\n" in
      let ia_src = "// @ack bad\n" in
      let ir_src = "// @req bad!\n" in
      let il_src = "// [bad](sinter:bad!)\n" in
      let r_blk =
        pure_reader
          [
            ( "blk.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length blocks_src - 1);
                      tagged = true;
                    };
                  ]
                () );
            ( "lt.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length last_tag_src - 1);
                      tagged = true;
                    };
                  ]
                () );
            ( "ic.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length ic_src - 1);
                      tagged = true;
                    };
                  ]
                () );
            ( "ia.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length ia_src - 1);
                      tagged = true;
                    };
                  ]
                () );
            ( "ir.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length ir_src - 1);
                      tagged = true;
                    };
                  ]
                () );
            ( "il.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length il_src - 1);
                      tagged = true;
                    };
                  ]
                () );
            ( "em.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length ext_mid_src - 1);
                      tagged = true;
                    };
                  ]
                () );
            ( "pe.rs",
              nodes
                ~comments:
                  [
                    {
                      Cp.node_order = 0;
                      slice = slice 0 (String.length pre_ex_src - 1);
                      tagged = true;
                    };
                  ]
                () );
          ]
      in
      let e_blk = code r_blk "blk.rs" blocks_src in
      let e_lt = code r_blk "lt.rs" last_tag_src in
      let cd_decl =
        List.find
          (fun (d : Fe.declaration) -> String.equal d.slug "cd")
          (Fe.declarations e_blk)
      in
      let r1_decl =
        List.find
          (fun (d : Fe.declaration) -> String.equal d.slug "r1")
          (Fe.declarations e_blk)
      in
      check_bool "code design declaration has Some scope" true
        (Option.is_some cd_decl.scope);
      check_ints "first code decl in block includes leading multi-line @cites"
        [ 0; 1; 2; 3; 4 ] cd_decl.raw_extent;
      check_ints "second code decl in block starts at its own line" [ 5 ]
        r1_decl.raw_extent;
      check_ints "code decl stops before tag line on last line of comment"
        [ 0; 1 ] (List.hd (Fe.declarations e_lt)).raw_extent;
      let blk_doc =
        match Fe.norm_doc e_blk with
        | Some d -> d
        | None -> Alcotest.fail "blk.rs must have norm_doc"
      in
      check_string "code normalize_item splits clusters on second declaration"
        "ok paragraph: a\nparagraph: b\n"
        (norm_text
           (N.normalize_item blk_doc ~declaration_index:1
              ~hashed_file_lines:[ 5; 6 ] ~resolve));
      let t_blk = analyze [ md "d.md" "# D\n@design d@v1\n"; e_blk; e_lt ] in
      check_strings "code tag blocks declarations"
        [ "cd"; "r1"; "r2"; "d"; "d#last" ]
        (List.map
           (fun (it : Tree.declared_item) -> Text.encode it.name)
           (Tree.items t_blk));
      let r2_item =
        List.find
          (fun (it : Tree.declared_item) ->
            String.equal (Text.encode it.name) "r2")
          (Tree.items t_blk)
      in
      check_string
        "code synthesis omits ack/extern and renders html, break, quote, \
         ordered list"
        "paragraph: b prose1\n\
         html:\n\
         | <div>hi</div>\n\
         break\n\
         quote:\n\
        \  paragraph: q\n\
         ordered list from 3:\n\
        \  item:\n\
        \    paragraph: item\n"
        (item_text_of r2_item);
      let e_em = code r_blk "em.rs" ext_mid_src in
      let em_doc =
        match Fe.norm_doc e_em with
        | Some d -> d
        | None -> Alcotest.fail "em.rs must have norm_doc"
      in
      check_string
        "code accepted extern between prose lines omitted before clustering"
        "ok paragraph: p1 p2\n"
        (norm_text
           (N.normalize_item em_doc ~declaration_index:0
              ~hashed_file_lines:[ 0; 1; 2; 3 ] ~resolve));
      let e_pe = code r_blk "pe.rs" pre_ex_src in
      check_ints "code @example before first decl does not capture later decl"
        [ 3 ] (List.hd (Fe.declarations e_pe)).raw_extent;
      check_strings "code examples inline and inside list"
        [
          "paragraph: Ex inline.\n\
           bullet list:\n\
          \  item:\n\
          \    paragraph: list item\n";
          "paragraph: List ex. @req afterex@v1\n";
        ]
        (List.map example_text_of (Tree.examples t_blk));
      check_int "code invalid @cites makes 1 site" 1
        (List.length (Tree.sites (analyze [ code r_blk "ic.rs" ic_src ])));
      check_int "code invalid @ack makes 1 site" 1
        (List.length (Tree.sites (analyze [ code r_blk "ia.rs" ia_src ])));
      check_int "code invalid @req makes 0 sites" 0
        (List.length (Tree.sites (analyze [ code r_blk "ir.rs" ir_src ])));
      check_int "code invalid inline link recorded" 1
        (List.length (Fe.invalid_inputs (code r_blk "il.rs" il_src))))

(* @verifies documents#{give-declared-items@r1, give-containment@r1, give-sites@r1, give-edges@r1, give-extern-directives@r1, give-tree-findings@r1, give-canonical-objects@r1}
   Tree resolution covers item-0 specification membership, scoped and case-folded
   duplicates, orphan full names, supersedes/refines external invalidity,
   written design kind words, heading-line sites, canonical dangling
   deduplication, cross-file misplaced rules, all extern directive branches,
   multiple acks, and all Markdown normalization edge cases. *)
let tree_and_normalization_boundaries =
  case "tree resolution and markdown normalization edge cases" (fun () ->
      let t_item0 =
        analyze
          [
            md "a.md" "# A\n@req top#r@v1\nRule.\n";
            md "z.md" "# Z\n@spec top@v1\n@extern req:r\nTop.\n";
          ]
      in
      let top_spec =
        List.find
          (fun (it : Tree.declared_item) ->
            String.equal (Text.encode it.name) "top")
          (Tree.items t_item0)
      in
      (match Obj.view top_spec.object_ with
      | Declared_item { items; _ } ->
          check_int "spec includes item 0 child" 1 (List.length items)
      | _ -> Alcotest.fail "expected declared item");
      let t_sib =
        analyze
          [
            md "sib.md"
              "# D\n@design d@v1\nIntro.\n\n# S\n@spec d#s@v1\nSpec.\n";
          ]
      in
      let sib_d = List.hd (Tree.items t_sib) in
      check_int "design extent includes sibling held spec in same file" 6
        (List.length sib_d.extent);
      let t_dup =
        analyze
          [
            md "h2.md" "@ack dangling c@L1C1 01234567\n";
            md "d.md"
              "# D\n\
               @design MyD@v1\n\
               @supersedes gh/42\n\
               @refines gh/42\n\
               @cites design:MyD@v1\n\
               @cites missing@v1\n\
               @cites missing@v1\n\n\
               ## R1\n\
               @req A@v1\n\n\
               ## R2\n\
               @req a@v1\n\n\
               ## R3\n\
               @req Z@v1\n\n\
               ## R4\n\
               @req z@v1\n";
            md "t.md"
              "# T\n@spec MyTop@v1\n\n## P1\n@req p@v1\n\n## P2\n@req P@v1\n";
            md "o1.md" "# O1\n@req nod#x@v1\n";
            md "o2.md" "# O2\n@req nod#x@v1\n";
            md "h.md"
              "# H0\n\
               Text.\n\n\
               # Heading [x](sinter:MyD@v1)\n\n\
               @ack dangling a@L1C1 01234567\n\
               @ack dangling b@L1C1 01234567\n";
          ]
      in
      let findings_of cls tree =
        List.filter_map
          (fun f ->
            if
              String.equal cls
                (Text.encode
                   (Sinter_findings.Class_slug.to_text
                      (Sinter_findings.Finding_parts.class_slug f)))
            then
              Some
                (Text.encode
                   (Sinter_findings.Subject.to_text
                      (Sinter_findings.Finding_parts.subject f)))
            else None)
          (Tree.tree_findings ~tree:(Lazy.force head) tree)
      in
      check_strings
        "scoped and case-folded duplicates exclude orphan full names"
        [ "MyD#a"; "MyD#z"; "MyTop#p" ]
        (findings_of "duplicate" t_dup);
      check_int "canonical dangling deduplicated to 1" 1
        (List.length (findings_of "dangling" t_dup));
      check_int "supersedes and refines external both invalid-edge" 2
        (List.length (findings_of "invalid-edge" t_dup));
      let h_sites =
        List.filter
          (fun (s : Tree.site) -> String.equal (path_text s.file) "h.md")
          (Tree.sites t_dup)
      in
      check_ints "site seeded on heading line starts at that heading" [ 12 ]
        (List.map (fun (s : Tree.site) -> (List.hd s.lines).from) h_sites);
      check_strings "three acks sorted across files and lines"
        [ "h.md 6:1"; "h.md 7:1"; "h2.md 1:1" ]
        (List.map
           (fun (a : Tree.ack) ->
             Printf.sprintf "%s %s" (path_text a.file) (pos a.at))
           (Tree.acks t_dup));
      let t_ext =
        analyze
          [
            md "d.md"
              "# D\n\
               @design d@v1\n\
               @extern spec:s_ok\n\
               @extern spec:s_wrongkind\n\
               @extern spec:s_same\n\
               @extern spec:s_other\n\
               @extern design:bad\n\n\
               ## Same\n\
               @spec s_same@v1\n";
            md "d2.md" "# D2\n@design d2@v1\n";
            md "s.md"
              "# S\n\
               @spec d#s_ok@v1\n\n\
               ## Inner\n\
               @req d#inner@v1\n\n\
               # W\n\
               @req d#s_wrongkind@v1\n\n\
               # O\n\
               @spec d2#s_other@v1\n";
            md "top.md"
              "# Top\n\
               @spec top@v1\n\
               @extern req:a_ok\n\
               @extern req:a_wrongkind\n\
               @extern req:a_same\n\
               @extern req:a_other\n\n\
               ## Same\n\
               @req top#a_same@v1\n";
            md "top2.md" "# Top2\n@spec top2@v1\n";
            md "top_other.md"
              "# A\n\
               @req top#a_ok@v1\n\n\
               # W\n\
               @term top#a_wrongkind@v1\n\n\
               # O\n\
               @req top2#a_other@v1\n";
          ]
      in
      check_strings "extern directive validity across design and top-level spec"
        [
          "d.md spec s_ok true";
          "d.md spec s_wrongkind false";
          "d.md spec s_same false";
          "d.md spec s_other false";
          "d.md design bad false";
          "top.md req a_ok true";
          "top.md req a_wrongkind false";
          "top.md req a_same false";
          "top.md req a_other false";
        ]
        (List.map
           (fun (x : Tree.extern_directive) ->
             Printf.sprintf "%s %s %s %b" (path_text x.file)
               (Sinter_identifiers.Kind_word.to_string x.kind_word)
               (Text.encode x.part_name) x.valid)
           (Tree.extern_directives t_ext));
      check_bool "req inside cross-file spec is not misplaced" false
        (List.mem "s.md@L5C1" (findings_of "misplaced-declaration" t_ext));
      check_bool "cross-file req under top-level spec is misplaced" true
        (List.mem "top_other.md@L2C1"
           (findings_of "misplaced-declaration" t_ext));
      check_bool "same-file req under top-level spec is not misplaced" false
        (List.mem "top.md@L9C1" (findings_of "misplaced-declaration" t_ext));
      let lvl0_list =
        md "l0.md" "- @design d0@v1\n\n  # Sub0\n\n  > # QHead\n"
      in
      let t_lvl0 = analyze [ lvl0_list ] in
      check_string "level-0 list design heading is +1"
        "heading +1: Sub0\nquote:\n  heading +1: QHead\n"
        (item_text_of (List.hd (Tree.items t_lvl0)));
      let lvl0_pre = md "l0p.md" "@design d0p@v1\n\n> # QPre\n" in
      let t_lvl0p = analyze [ lvl0_pre ] in
      check_string "level-0 preamble design heading is +1"
        "quote:\n  heading +1: QPre\n"
        (item_text_of (List.hd (Tree.items t_lvl0p)));
      let norm_md =
        "# D\n\
         @design d@v1\n\
         Prose before tag.\n\
         @cites d@v1\n\n\
         ## Sub1\n\
         Line1\n\
         Line2\n\n\
         ## 0.9 ZeroNine\n\
         ## 9.0 NineZero\n\
         ## 1.2\n\
         ## 1.2.\n\
         ## 1.2a\n\
         ## .1\n\
         ## .1 Title\n\
         ## a1. Alpha\n\
         ## 123\n\
         ##   \n\
        \  ##   1.2 Title ##\n\n\
         1.2 Setext\n\
         ---\n\n\
         ### H3\n\
         - plain\n\
        \  @req r@v1\n\n\
        \  # 1.2 Deeper\n\n\
         See [ a](u), [\ta](u), [ *a*](u), [\t*a*](u), ![ *a*](i), [ ](u), [ \
         \t](u), [\xC2\xA0](sinter:d@v1), [\\\n\
         ](sinter:d@v1), [  ](sinter:d@v1), [` `](sinter:d@v1), [*` \
         `*](sinter:d@v1), [![ ](i)](sinter:d@v1), \
         [![<https://example.com>](i)](sinter:d@v1), [a](u \"x&#13;\"), [b](u \
         \"x&#13;&#10;y\"), [c](u \"x&#13;y\"), <span\r\n\
         a=\"1\"\rb=\"2\">.\n\n\
         ```\n\
         code1\n\
         code2\n\
         ```\n\n\
         <div>\n\
         html2\n\
         </div>\n\n\
         ---\n\n\
         > > q1\n\
         >    > q2\n\
         >     > q3\n\
         >\t> q4\n\
         > >q5\n\
         lazy6\n\n\
         > s1\n\
         >a b\n\
         > s3\n\n\
         eof1\n\
         eof2"
      in
      let e_norm = md "norm.md" norm_md in
      let doc_norm =
        match Fe.norm_doc e_norm with
        | Some d -> d
        | None -> Alcotest.fail "norm.md must have norm_doc"
      in
      let seen_origins = ref [] in
      let tracking_resolve ~origin _ =
        seen_origins := origin :: !seen_origins;
        "pin:00000000000000000000000000000000"
      in
      let t_norm = analyze [ e_norm ] in
      let d_norm = List.hd (Tree.items t_norm) in
      let r_norm = List.nth (Tree.items t_norm) 1 in
      let pin_d_norm =
        match Obj.pin ~name:(text_of "d") ~label:(text_of "v1") with
        | Some o -> Cid.to_string (Obj.content_id o)
        | None -> Alcotest.fail "valid pin"
      in
      let expected_norm_d =
        Printf.sprintf
          "paragraph: Prose before tag.\n\
           heading +1: Sub1\n\
           paragraph: Line1 Line2\n\
           heading +1: ZeroNine\n\
           heading +1: NineZero\n\
           heading +1: 1.2\n\
           heading +1: 1.2.\n\
           heading +1: 1.2a\n\
           heading +1: .1\n\
           heading +1: .1 Title\n\
           heading +1: a1. Alpha\n\
           heading +1: 123\n\
           heading +1: \n\
           heading +1: Title\n\
           heading +1: Setext\n\
           heading +2: H3\n\
           paragraph: See {link{ a}{u}}, {link{ a}{u}}, {link{{em:a}}{u}}, \
           {link{{em:a}}{u}}, {image{{em:a}}{i}}, {link{ }{u}}, {link{ }{u}}, \
           {link{\xC2\xA0}{sinter:d@v1}}, {link{{br}}{sinter:d@v1}}, {link{ \
           }{sinter:d@v1}}, {link{{code: }}{sinter:d@v1}}, {link{{em:{code: \
           }}}{sinter:d@v1}}, {link{{image{ }{i}}}{sinter:d@v1}}, \
           {link{{image{{link{https://example.com}{https://example.com}}}{i}}}{sinter:%s}}, \
           {link{a}{u}{x\\n}}, {link{b}{u}{x\\ny}}, {link{c}{u}{x\\ny}}, \
           {html:<span\\na=\"1\"\\nb=\"2\">}.\n\
           code:\n\
           | code1\n\
           | code2\n\
           html:\n\
           | <div>\n\
           | html2\n\
           | </div>\n\
           break\n\
           quote:\n\
          \  quote:\n\
          \    paragraph: q1 q2 > q3 q4 q5 lazy6\n\
           quote:\n\
          \  paragraph: s1 a b s3\n\
           paragraph: eof1 eof2\n"
          pin_d_norm
      in
      check_string "norm.md full normalized text" expected_norm_d
        (item_text_of d_norm);
      check_string "list item line 1 content_text and negative heading level"
        "paragraph: plain\nheading -2: 1.2 Deeper\n" (item_text_of r_norm);
      let d_hashed = List.init (Array.length (Fe.file_lines e_norm)) Fun.id in
      ignore
        (N.normalize_item doc_norm ~declaration_index:0
           ~hashed_file_lines:d_hashed ~resolve:tracking_resolve);
      check_bool "normalize_item passes Some exact origin slice to resolve" true
        (List.exists
           (function
             | Some (sl : Text.slice) ->
                 String.equal (sub norm_md sl)
                   "[![<https://example.com>](i)](sinter:d@v1)"
             | None -> false)
           !seen_origins);
      let fl_of needle =
        let fls = Fe.file_lines e_norm in
        let rec find i =
          if i >= Array.length fls then
            Alcotest.failf "line %S not found in norm.md" needle
          else if String.equal (sub norm_md fls.(i)) needle then i
          else find (i + 1)
        in
        find 0
      in
      let q1 = fl_of "> > q1" in
      let q2 = fl_of ">    > q2" in
      let q3 = fl_of ">     > q3" in
      let q4 = fl_of ">\t> q4" in
      let q5 = fl_of "> >q5" in
      let q6 = fl_of "lazy6" in
      let eof1 = fl_of "eof1" in
      let line2 = fl_of "Line2" in
      let code_open = fl_of "```" in
      let code1 = fl_of "code1" in
      let html_open = fl_of "<div>" in
      let html2 = fl_of "html2" in
      check_string
        "plain first paragraph under heading drops when line 1 omitted" "ok "
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ line2 ] ~resolve));
      check_string "nested quote partial lines strip spaces, tabs, and >"
        "ok quote:\n  quote:\n    paragraph: q1 q2 > q3 q4 q5\n"
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ q1; q2; q3; q4; q5 ] ~resolve));
      check_string "nested quote partial lines with lazy continuation"
        "ok quote:\n  quote:\n    paragraph: q1 lazy6\n"
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ q1; q6 ] ~resolve));
      check_string "code block partial omits unhashed line"
        "ok code:\n| code1\n"
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ code_open; code1 ] ~resolve));
      check_string "html block partial omits unhashed line"
        "ok html:\n| <div>\n"
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ html_open ] ~resolve));
      check_string "html block omitted when first line unhashed" "ok "
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ html2 ] ~resolve));
      let s1 = fl_of "> s1" in
      let sab = fl_of ">a b" in
      check_string
        "single quote partial line without space after > keeps first char"
        "ok quote:\n  paragraph: s1 a b\n"
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ s1; sab ] ~resolve));
      check_string "EOF paragraph partial line without trailing newline"
        "ok paragraph: eof1\n"
        (norm_text
           (N.normalize_item doc_norm ~declaration_index:0
              ~hashed_file_lines:[ eof1 ] ~resolve));
      let crlf_para = md "cp.md" "# D\n@design d@v1\n\nline1\r\nline2\r\n" in
      let cp_doc =
        match Fe.norm_doc crlf_para with
        | Some d -> d
        | None -> Alcotest.fail "cp.md must have norm_doc"
      in
      check_string "CRLF paragraph partial line strips CR"
        "ok paragraph: line1\n"
        (norm_text
           (N.normalize_item cp_doc ~declaration_index:0
              ~hashed_file_lines:[ 3 ] ~resolve));
      let two_decl_md =
        md "td.md" "# D\n@cites d@v1\n@design d@v1 a\n@req r@v1 b\n"
      in
      let td_doc =
        match Fe.norm_doc two_decl_md with
        | Some d -> d
        | None -> Alcotest.fail "td.md must have norm_doc"
      in
      check_string "two declarations after non-decl tag split clusters"
        "ok paragraph: a\nparagraph: b\n"
        (norm_text
           (N.normalize_item td_doc ~declaration_index:0
              ~hashed_file_lines:[ 1; 2; 3 ] ~resolve)))

let tests =
  S.tests "documents" vector_groups
  @ [
      S.covers "documents" documents_set vector_groups;
      file_reader_bindings;
      sinter_folder_is_excluded;
      reader_matches_the_model;
      unreadable_files;
      extract_selects_the_reader;
      pure_code_tests;
      real_pack_extraction;
      extraction_limits;
      reparse_limits;
      normalization_of_extractions;
      extraction_memory;
      empty_md_line_before_lone_cr;
      analysis_ignores_input_order;
      repeated_paths;
      status_tags_and_externs;
      declared_item_records;
      edge_records;
      example_and_site_records;
      ack_records;
      test_records;
      stream_records_round_trip;
      stream_record_boundaries;
      typo_and_ignored_tag_boundaries;
      markdown_extraction_and_front_matter_boundaries;
      code_extraction_and_comment_boundaries;
      tree_and_normalization_boundaries;
    ]
