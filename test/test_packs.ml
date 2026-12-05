(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_packs
module S = Set_vectors
module Gn = Sinter_pack_descriptor.Grammar_name

let text_of string =
  match Text.decode string with
  | Ok text -> text
  | Error _ -> invalid_arg "Test_packs.text_of: not valid UTF-8"

let path_of string =
  match Sinter_paths.Path.of_text (text_of string) with
  | Ok path -> path
  | Error _ -> invalid_arg "Test_packs.path_of: not a valid path"

let read_file path = In_channel.with_open_bin path In_channel.input_all

let json_wasm =
  lazy (read_file "fixtures/tree-sitter-json/tree-sitter-json.wasm")

let core =
  lazy
    (match Sinter_grammars.Core.create () with
    | Ok core -> core
    | Error message -> Alcotest.failf "the core did not compile: %s" message)

let grammar_name s =
  match Gn.of_string s with
  | Some g -> g
  | None -> Alcotest.failf "not a grammar name: %S" s

let role_text = function
  | Pack.Comment_query -> "tags"
  | Definition_query -> "definitions"
  | Test_query -> "tests"

let invalid_text = function
  | Pack.Missing_descriptor -> "missing descriptor"
  | Descriptor_symlink -> "descriptor symlink"
  | Descriptor_not_regular -> "descriptor not regular"
  | Invalid_descriptor -> "invalid descriptor"
  | Unknown_grammar g -> "unknown grammar " ^ (g :> string)
  | Missing_grammar g -> "missing grammar " ^ (g :> string)
  | Grammar_symlink g -> "grammar symlink " ^ (g :> string)
  | Grammar_not_regular g -> "grammar not regular " ^ (g :> string)
  | Grammar_hash_mismatch g -> "grammar hash mismatch " ^ (g :> string)
  | Invalid_grammar (g, _) -> "invalid grammar " ^ (g :> string)
  | Missing_comment_query g -> "missing comment query " ^ (g :> string)
  | Query_symlink (g, r) ->
      Printf.sprintf "query symlink %s %s" (g :> string) (role_text r)
  | Query_not_regular (g, r) ->
      Printf.sprintf "query not regular %s %s" (g :> string) (role_text r)
  | Invalid_query (g, r, _) ->
      Printf.sprintf "invalid query %s %s" (g :> string) (role_text r)

let error_text = function
  | Pack.Invalid i -> invalid_text i
  | Missing_part names -> "missing part " ^ String.concat "/" names
  | Stopped (File_read _) -> "stopped at a file read"
  | Stopped (Grammar_limit _) -> "stopped at a grammar limit"
  | Engine_fault m -> "engine fault " ^ m

let parsing_set = S.read "packs.parsing"

let payload value =
  match value with
  | Sinter_json.String t -> Text.encode t
  | _ -> Vector_json.of_hex (Text.encode (S.to_text (S.member "hex" value)))

let entry_of value =
  match Text.encode (S.to_text (S.member "status" value)) with
  | "regular-file" -> Source.File (payload (S.member "content" value))
  | "directory" -> Directory
  | "symbolic-link" -> Symlink
  | "not-a-regular-file" -> Not_regular
  | other -> Alcotest.failf "an unknown status %S" other

let give_invalid_pack (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let entries =
    List.map
      (fun (key, value) -> (path_of (Text.encode key), entry_of value))
      (S.members (S.member "files" vector.input))
  in
  let grammars =
    List.map
      (fun g -> grammar_name (Text.encode (S.to_text g)))
      (S.elements (S.member "grammars" vector.input))
  in
  match Source.of_map entries with
  | Error message -> Alcotest.failf "the map is not consistent: %s" message
  | Ok source -> (
      match Pack.validate_source (Lazy.force core) source grammars with
      | Ok _ -> { S.result = Some "valid"; values = S.object_ [] }
      | Error (Invalid _) ->
          { S.result = Some "invalid"; values = S.object_ [] }
      | Error e -> Alcotest.failf "no result: %s" (error_text e))

(* @verifies packs#{invalid-pack-vector@r1, validate-packs@r1, valid-pack@r1}
   Each vector builds a logical pack from its map of entries and validates it
   for its grammar names; a pack that is valid for those names must give
   "valid", and any other pack must give "invalid". *)
let invalid_pack_vectors =
  S.group parsing_set ~name:"invalid-packs" ~form:"#invalid-pack-vector@r1"
    give_invalid_pack

let vector_groups = [ invalid_pack_vectors ]
let case name f = Alcotest.test_case name `Quick f

let lookup_text = function
  | Ok (Source.Regular_file bytes) -> "file " ^ bytes
  | Ok Absent -> "absent"
  | Ok Symbolic_link -> "symbolic link"
  | Ok Not_a_regular_file -> "not a regular file"
  | Ok (Cannot_read names) -> "cannot read " ^ String.concat "/" names
  | Error _ -> "failure"

let map entries =
  match Source.of_map (List.map (fun (p, e) -> (path_of p, e)) entries) with
  | Ok source -> source
  | Error message -> Alcotest.failf "the map is refused: %s" message

(* @verifies packs#{invalid-pack-vector@r1, follow-no-pack-links@r1}
   A logical source refuses a map with a path twice or with a file at a proper
   prefix of another path, and resolves each path as the group invalid-packs
   defines: a symbolic link along the path fails resolution, a file along the
   path leaves it absent, and a directory or an omitted entry lets it go on. *)
let map_cases =
  [
    case "a map with a path twice or a file above a path is refused" (fun () ->
        List.iter
          (fun (what, entries) ->
            match
              Source.of_map (List.map (fun (p, e) -> (path_of p, e)) entries)
            with
            | Ok _ -> Alcotest.failf "%s: accepted" what
            | Error _ -> ())
          [
            ("the same path twice", [ ("a", Source.File ""); ("a", File "x") ]);
            ( "a path twice with other kinds",
              [ ("a", Directory); ("a", Symlink) ] );
            ("a file above a path", [ ("a", File ""); ("a/b", File "") ]);
            ( "a file above a path followed by more entries",
              [
                ("a", File "");
                ("a/b", File "");
                ("c/d", File "");
                ("z", File "");
              ] );
            ("a link above a path", [ ("a/b", File ""); ("a", Symlink) ]);
            ( "another file above a path",
              [ ("a", Not_regular); ("a/b/c", Directory) ] );
          ];
        ignore
          (map
             [
               ("a", Directory);
               ("a/b", File "");
               ("a/c", Symlink);
               ("ab", File "");
             ]));
    case "a lookup resolves each path as the vectors define" (fun () ->
        let source =
          map
            [
              ("f", File "bytes");
              ("d", Directory);
              ("d/f", File "inner");
              ("l", Symlink);
              ("n", Not_regular);
              ("o/f", File "omitted");
              ("x", File "");
            ]
        in
        List.iter
          (fun (names, expected) ->
            Alcotest.(check string)
              (String.concat "/" names) expected
              (lookup_text (Source.lookup source names)))
          [
            ([ "f" ], "file bytes");
            ([ "d" ], "not a regular file");
            ([ "d"; "f" ], "file inner");
            ([ "d"; "g" ], "absent");
            ([ "l" ], "symbolic link");
            ([ "l"; "f" ], "symbolic link");
            ([ "l"; "f"; "g" ], "symbolic link");
            ([ "n" ], "not a regular file");
            ([ "n"; "f" ], "absent");
            ([ "o"; "f" ], "file omitted");
            ([ "o" ], "not a regular file");
            ([], "not a regular file");
            ([ "x" ], "file ");
            ([ "x"; "y" ], "absent");
            ([ "f"; "g" ], "absent");
            ([ "nothing" ], "absent");
            ([ "nothing"; "f" ], "absent");
          ]);
  ]

let descriptor ?(grammars = [ ("json", None, "*.json") ]) () =
  "sinter-spec = \"1.0\"\n\
   name = \"json\"\n\
   version = \"1.0.0\"\n\
   license = \"MIT\"\n\
   name-separator = \".\"\n\
   [comments]\n\
   line = [\"//\"]\n"
  ^ String.concat ""
      (List.map
         (fun (g, hash, glob) ->
           let hash =
             match hash with
             | Some h -> h
             | None ->
                 (Sinter_hashes.Hash.compute (Lazy.force json_wasm) :> string)
           in
           Printf.sprintf
             "[[grammar]]\n\
              name = \"%s\"\n\
              sha256 = \"%s\"\n\
              license = \"MIT\"\n\
              names = [\"%s\"]\n"
             g hash glob)
         grammars)

let comment_query =
  "((comment) @untagged (#match? @untagged \"^/\\\\*\\\\*\"))\n\
   (comment) @comment\n"

let test_query = "(pair key: (string (string_content) @name)) @case\n"

let write path bytes =
  let rec make dir =
    if not (Sys.file_exists dir) then (
      make (Filename.dirname dir);
      Sys.mkdir dir 0o755)
  in
  make (Filename.dirname path);
  Out_channel.with_open_bin path (fun channel ->
      Out_channel.output_string channel bytes)

let json_pack ?(extra = []) root =
  write
    (Filename.concat root "pack.toml")
    (descriptor
       ~grammars:
         [ ("json", None, "*.json"); ("x", Some (String.make 64 '0'), "*.x") ]
       ());
  write (Filename.concat root "grammars/json.wasm") (Lazy.force json_wasm);
  write (Filename.concat root "queries/json/tags.scm") comment_query;
  write (Filename.concat root "queries/json/tests.scm") test_query;
  List.iter (fun (p, bytes) -> write (Filename.concat root p) bytes) extra

let opened root =
  match Pack.open_directory (Lazy.force core) ~root with
  | Ok pack -> pack
  | Error e -> Alcotest.failf "the pack does not open: %s" (error_text e)

let parse_text ?limits ?pattern_steps pack path subject =
  match
    Pack.parse_file ?limits ?pattern_steps pack (path_of path) (text_of subject)
  with
  | Ok Pack.No_grammar -> "no grammar"
  | Ok Parse_failure -> "parse failure"
  | Ok (Parsed nodes) ->
      Printf.sprintf "parsed %d comments %d tests"
        (List.length nodes.comments)
        (List.length nodes.tests)
  | Error e -> error_text e

let validated pack names =
  match Pack.validate pack (List.map grammar_name names) with
  | Ok () -> "valid"
  | Error e -> error_text e

let opened_text root =
  match Pack.open_directory (Lazy.force core) ~root with
  | Ok _ -> "opened"
  | Error e -> error_text e

let validated_at root names =
  match Pack.open_directory (Lazy.force core) ~root with
  | Ok pack -> validated pack names
  | Error e -> error_text e

let in_pack ?extra f =
  Fixture.with_temporary_folder (fun root ->
      json_pack ?extra root;
      f root)

(* @verifies packs#{validate-packs@r1, valid-pack@r1, parse-files@r1}
   A real pack folder with a valid descriptor, grammar, and query files
   validates and parses: a path without a file grammar gives "no grammar", a
   text with an error gives "parse failure", and a text without one gives its
   nodes; the descriptor of the pack is the descriptor of pack.toml. *)
let directory_cases =
  [
    case "a valid pack folder validates and parses files" (fun () ->
        in_pack (fun root ->
            let pack = opened root in
            Alcotest.(check string)
              "the descriptor" "json"
              (Sinter_pack_descriptor.Descriptor.name (Pack.descriptor pack)
                :> string);
            Alcotest.(check string) "json" "valid" (validated pack [ "json" ]);
            Alcotest.(check string) "none" "valid" (validated pack []);
            Alcotest.(check string)
              "a JSON file" "parsed 2 comments 2 tests"
              (parse_text pack "a/b.json" "// c\n/** d */\n{\"a\": 1, \"b\": 2}");
            Alcotest.(check string)
              "an error" "parse failure"
              (parse_text pack "b.json" "[1 2]");
            Alcotest.(check string)
              "another file" "no grammar"
              (parse_text pack "a.txt" "[1]");
            match
              Pack.validate_source (Lazy.force core)
                (Source.of_directory ~root)
                [ grammar_name "json" ]
            with
            | Ok _ -> ()
            | Error e -> Alcotest.fail (error_text e)));
    case "an unknown grammar name is refused" (fun () ->
        in_pack (fun root ->
            Alcotest.(check string)
              "unknown" "unknown grammar yaml"
              (validated (opened root) [ "yaml" ])));
    case "a broken grammar fails only when it is used" (fun () ->
        in_pack (fun root ->
            let pack = opened root in
            Alcotest.(check string)
              "x" "missing grammar x" (validated pack [ "x" ]);
            Alcotest.(check string)
              "json, x" "missing grammar x"
              (validated pack [ "json"; "x" ]);
            Alcotest.(check string)
              "a file of x" "missing grammar x"
              (parse_text pack "a.x" "anything");
            Alcotest.(check string) "json" "valid" (validated pack [ "json" ]);
            Alcotest.(check string)
              "a file of json" "parsed 0 comments 0 tests"
              (parse_text pack "a.json" "[1]")));
    case "each broken part of a pack gives its reason" (fun () ->
        let json = "json" in
        List.iter
          (fun (what, change, expected) ->
            Fixture.with_temporary_folder (fun root ->
                json_pack root;
                change root;
                Alcotest.(check string)
                  what expected
                  (validated_at root [ json ])))
          [
            ( "no pack.toml",
              (fun root -> Sys.remove (Filename.concat root "pack.toml")),
              "missing descriptor" );
            ( "an invalid pack.toml",
              (fun root ->
                write (Filename.concat root "pack.toml") "name = 1\n"),
              "invalid descriptor" );
            ( "pack.toml as a directory",
              (fun root ->
                Sys.remove (Filename.concat root "pack.toml");
                Sys.mkdir (Filename.concat root "pack.toml") 0o755),
              "descriptor not regular" );
            ( "no grammar file",
              (fun root ->
                Sys.remove (Filename.concat root "grammars/json.wasm")),
              "missing grammar json" );
            ( "a grammar file that is a directory",
              (fun root ->
                Sys.remove (Filename.concat root "grammars/json.wasm");
                Sys.mkdir (Filename.concat root "grammars/json.wasm") 0o755),
              "grammar not regular json" );
            ( "a grammar of another hash",
              (fun root ->
                write
                  (Filename.concat root "grammars/json.wasm")
                  (Lazy.force json_wasm ^ "\000")),
              "grammar hash mismatch json" );
            ( "no comment query file",
              (fun root ->
                Sys.remove (Filename.concat root "queries/json/tags.scm")),
              "missing comment query json" );
            ( "an invalid comment query file",
              (fun root ->
                write
                  (Filename.concat root "queries/json/tags.scm")
                  "(nothing) @comment"),
              "invalid query json tags" );
            ( "an invalid test query file",
              (fun root ->
                write
                  (Filename.concat root "queries/json/tests.scm")
                  "(pair) @comment"),
              "invalid query json tests" );
            ( "a definition query file that is a directory",
              (fun root ->
                Sys.mkdir
                  (Filename.concat root "queries/json/definitions.scm")
                  0o755),
              "query not regular json definitions" );
          ]);
    case "a usable grammar of the wrong name is not a valid pack grammar"
      (fun () ->
        Fixture.with_temporary_folder (fun root ->
            write
              (Filename.concat root "pack.toml")
              (descriptor ~grammars:[ ("yaml", None, "*.yaml") ] ());
            write
              (Filename.concat root "grammars/yaml.wasm")
              (Lazy.force json_wasm);
            write
              (Filename.concat root "queries/yaml/tags.scm")
              "(comment) @comment";
            Alcotest.(check string)
              "yaml" "invalid grammar yaml"
              (validated_at root [ "yaml" ])));
  ]

let symlink_cases =
  [
    case "a symbolic link in a pack is never followed" (fun () ->
        List.iter
          (fun (what, change, expected) ->
            Fixture.with_temporary_folder (fun outside ->
                json_pack outside;
                Fixture.with_temporary_folder (fun root ->
                    json_pack root;
                    change ~outside root;
                    Alcotest.(check string)
                      what expected
                      (validated_at root [ "json" ]))))
          [
            ( "pack.toml",
              (fun ~outside root ->
                Sys.remove (Filename.concat root "pack.toml");
                Unix.symlink
                  (Filename.concat outside "pack.toml")
                  (Filename.concat root "pack.toml")),
              "descriptor symlink" );
            ( "grammars/json.wasm",
              (fun ~outside root ->
                Sys.remove (Filename.concat root "grammars/json.wasm");
                Unix.symlink
                  (Filename.concat outside "grammars/json.wasm")
                  (Filename.concat root "grammars/json.wasm")),
              "grammar symlink json" );
            ( "grammars",
              (fun ~outside root ->
                Sys.remove (Filename.concat root "grammars/json.wasm");
                Sys.rmdir (Filename.concat root "grammars");
                Unix.symlink
                  (Filename.concat outside "grammars")
                  (Filename.concat root "grammars")),
              "grammar symlink json" );
            ( "queries/json/tags.scm",
              (fun ~outside root ->
                Sys.remove (Filename.concat root "queries/json/tags.scm");
                Unix.symlink
                  (Filename.concat outside "queries/json/tags.scm")
                  (Filename.concat root "queries/json/tags.scm")),
              "query symlink json tags" );
            ( "queries/json",
              (fun ~outside root ->
                Sys.remove (Filename.concat root "queries/json/tags.scm");
                Sys.remove (Filename.concat root "queries/json/tests.scm");
                Sys.rmdir (Filename.concat root "queries/json");
                Unix.symlink
                  (Filename.concat outside "queries/json")
                  (Filename.concat root "queries/json")),
              "query symlink json tags" );
            ( "a dangling queries/json/definitions.scm",
              (fun ~outside root ->
                Unix.symlink
                  (Filename.concat outside "nothing")
                  (Filename.concat root "queries/json/definitions.scm")),
              "query symlink json definitions" );
            ( "a symbolic link to the tests of the pack itself",
              (fun ~outside:_ root ->
                Sys.rename
                  (Filename.concat root "queries/json/tests.scm")
                  (Filename.concat root "queries/json/real.scm");
                Unix.symlink "real.scm"
                  (Filename.concat root "queries/json/tests.scm")),
              "query symlink json tests" );
          ]);
  ]

let rec snapshot dir =
  List.concat_map
    (fun name ->
      let path = Filename.concat dir name in
      let st = Unix.LargeFile.lstat path in
      let content =
        if st.st_kind = S_REG && st.st_perm land 0o400 <> 0 then
          Digest.to_hex (Digest.string (read_file path))
        else ""
      in
      let entry =
        Printf.sprintf "%s %d %o %Ld %f %f %s" path
          (match st.st_kind with
          | S_REG -> 1
          | S_DIR -> 2
          | S_LNK -> 3
          | S_FIFO -> 4
          | S_CHR | S_BLK | S_SOCK -> 5)
          st.st_perm st.st_size st.st_mtime st.st_ctime content
      in
      entry
      ::
      (if st.st_kind = S_DIR && st.st_perm land 0o500 = 0o500 then snapshot path
       else []))
    (List.sort compare (Array.to_list (Sys.readdir dir)))

let with_fifo_guard fifo f =
  let finished = Atomic.make false in
  let opener =
    Thread.create
      (fun () ->
        let rec loop k =
          if (not (Atomic.get finished)) && k > 0 then (
            Thread.delay 0.1;
            loop (k - 1))
          else if not (Atomic.get finished) then
            match Unix.openfile fifo [ O_WRONLY; O_NONBLOCK ] 0 with
            | fd -> Unix.close fd
            | exception Unix.Unix_error _ -> ()
        in
        loop 20)
      ()
  in
  let start = Unix.gettimeofday () in
  let result = Fun.protect ~finally:(fun () -> Atomic.set finished true) f in
  Thread.join opener;
  let elapsed = Unix.gettimeofday () -. start in
  if elapsed >= 2. then
    Alcotest.failf "the call waited %.1f seconds on a FIFO" elapsed;
  result

(* @verifies packs#{read-only-pack-files@r1, keep-packs-unchanged@r1, gain-no-pack-privileges@r1, follow-no-pack-links@r1}
   Opening, validating, and parsing with a pack folder never waits on a FIFO,
   never reads through a symbolic link, never changes a file of the pack, and
   reports a file that the process may not read as a missing part, with the
   same user and group IDs before and after. *)
let safety_cases =
  [
    case "a FIFO in a pack makes no call wait" (fun () ->
        List.iter
          (fun (what, path, call, expected) ->
            Fixture.with_temporary_folder (fun root ->
                json_pack root;
                let fifo = Filename.concat root path in
                if Sys.file_exists fifo then Sys.remove fifo;
                Unix.mkfifo fifo 0o644;
                let got = with_fifo_guard fifo (fun () -> call root) in
                Alcotest.(check string) what expected got))
          [
            ("pack.toml", "pack.toml", opened_text, "descriptor not regular");
            ( "a grammar",
              "grammars/json.wasm",
              (fun root -> validated_at root [ "json" ]),
              "grammar not regular json" );
            ( "a query",
              "queries/json/tags.scm",
              (fun root -> validated_at root [ "json" ]),
              "query not regular json tags" );
            ( "a test query",
              "queries/json/tests.scm",
              (fun root -> validated_at root [ "json" ]),
              "query not regular json tests" );
            ( "an unused grammar",
              "grammars/x.wasm",
              (fun root -> validated_at root [ "json" ]),
              "valid" );
            ( "an unrelated file",
              "README",
              (fun root -> validated_at root [ "json" ]),
              "valid" );
          ]);
    case "no operation changes a file of the pack" (fun () ->
        in_pack
          ~extra:
            [
              ("README", "readme");
              ("queries/json/definitions.scm", "(pair) @definition\n");
            ]
          (fun root ->
            Unix.mkfifo (Filename.concat root "fifo") 0o600;
            Unix.symlink "README" (Filename.concat root "link");
            Unix.chmod (Filename.concat root "README") 0o444;
            let before = snapshot root in
            let uid = Unix.getuid () and euid = Unix.geteuid () in
            let gid = Unix.getgid () and egid = Unix.getegid () in
            let pack = opened root in
            ignore (validated pack [ "json"; "x" ]);
            ignore (validated pack [ "json" ]);
            ignore (parse_text pack "a.json" "// c\n{\"a\": 1}");
            ignore (parse_text pack "a.x" "x");
            ignore (validated_at root [ "json" ]);
            Alcotest.(check (list string)) "the entries" before (snapshot root);
            Alcotest.(check (list int))
              "the IDs" [ uid; euid; gid; egid ]
              [
                Unix.getuid (); Unix.geteuid (); Unix.getgid (); Unix.getegid ();
              ]));
    case "a file that the process may not read is a missing part" (fun () ->
        if Files_tree.effective_root () then ()
        else
          List.iter
            (fun (what, path, call) ->
              Fixture.with_temporary_folder (fun root ->
                  json_pack root;
                  let target = Filename.concat root path in
                  let mode = (Unix.stat target).st_perm in
                  Unix.chmod target 0;
                  let got =
                    Fun.protect
                      ~finally:(fun () -> Unix.chmod target mode)
                      (fun () -> call root)
                  in
                  if not (String.starts_with ~prefix:"missing part" got) then
                    Alcotest.failf "%s: %s" what got))
            [
              ("pack.toml", "pack.toml", opened_text);
              ( "the grammar",
                "grammars/json.wasm",
                fun root -> validated_at root [ "json" ] );
              ( "the grammar folder",
                "grammars",
                fun root -> validated_at root [ "json" ] );
              ( "a query",
                "queries/json/tests.scm",
                fun root -> validated_at root [ "json" ] );
              ( "the query folder",
                "queries/json",
                fun root -> validated_at root [ "json" ] );
            ]);
  ]

(* @verifies packs#{validate-packs@r1, parse-files@r1}
   A pack reads only pack.toml when it opens, and the four files of a grammar
   only when that grammar is validated or a parsed file matches it: a path
   with no file grammar gives "no grammar" whatever the state of the grammar
   files, and a grammar that a parse loaded stays loaded. *)
(* @verifies packs#{validate-packs@r1, parse-files@r1, follow-no-pack-links@r1, read-only-pack-files@r1}
   A source of a real folder resolves each path without following a symbolic
   link and without reading a file of another kind; opening that source,
   validating one grammar, and parsing an indexed text give the results of the
   other entry points. *)
let entry_cases =
  [
    case "a source of a folder resolves each path" (fun () ->
        in_pack (fun root ->
            Unix.mkfifo (Filename.concat root "fifo") 0o644;
            Unix.symlink "pack.toml" (Filename.concat root "link");
            Unix.symlink "grammars" (Filename.concat root "dir-link");
            let source = Source.of_directory ~root in
            List.iter
              (fun (names, expected) ->
                Alcotest.(check string)
                  (String.concat "/" names) expected
                  (lookup_text (Source.lookup source names)))
              [
                ([ "queries"; "json"; "tests.scm" ], "file " ^ test_query);
                ([ "queries"; "json" ], "not a regular file");
                ([ "fifo" ], "not a regular file");
                ([ "link" ], "symbolic link");
                ([ "dir-link"; "json.wasm" ], "symbolic link");
                ([ "nothing" ], "absent");
                ([ "nothing"; "more" ], "absent");
                ([ "pack.toml"; "more" ], "absent");
                ([ "" ], "absent");
                ([ "a/b" ], "absent");
              ];
            if not (Files_tree.effective_root ()) then begin
              let dir = Filename.concat root "queries" in
              Unix.chmod dir 0;
              let got =
                Fun.protect
                  ~finally:(fun () -> Unix.chmod dir 0o755)
                  (fun () ->
                    lookup_text
                      (Source.lookup source [ "queries"; "json"; "tags.scm" ]))
              in
              if not (String.starts_with ~prefix:"cannot read" got) then
                Alcotest.failf "an unreadable folder: %s" got
            end));
    case "open_source, validate_grammar, and parse_file_indexed agree"
      (fun () ->
        in_pack (fun root ->
            let pack =
              match
                Pack.open_source (Lazy.force core) (Source.of_directory ~root)
              with
              | Ok pack -> pack
              | Error e -> Alcotest.fail (error_text e)
            in
            (match Pack.validate_grammar pack (grammar_name "json") with
            | Ok () -> ()
            | Error e -> Alcotest.fail (error_text e));
            (match Pack.validate_grammar pack (grammar_name "x") with
            | Error (Invalid (Missing_grammar _)) -> ()
            | Ok () -> Alcotest.fail "x is valid"
            | Error e -> Alcotest.fail (error_text e));
            let subject = text_of "// a\n{\"k\": 1}" in
            let direct = Pack.parse_file pack (path_of "a.json") subject in
            let indexed =
              Pack.parse_file_indexed pack (path_of "a.json")
                (Text.Indexed.of_text subject)
            in
            if direct <> indexed then Alcotest.fail "the outcomes differ";
            (match indexed with
            | Ok (Parsed nodes) ->
                Alcotest.(check int) "comments" 1 (List.length nodes.comments)
            | _ -> Alcotest.fail "no nodes");
            match
              Pack.parse_file_indexed pack (path_of "a.txt")
                (Text.Indexed.of_text subject)
            with
            | Ok No_grammar -> ()
            | _ -> Alcotest.fail "a grammar for a.txt"));
    case "a logical source opens with only pack.toml" (fun () ->
        let source =
          map
            [
              ("pack.toml", Source.File (descriptor ()));
              ("grammars/json.wasm/child", File "");
              ("queries", Symlink);
            ]
        in
        match Pack.open_source (Lazy.force core) source with
        | Error e -> Alcotest.fail (error_text e)
        | Ok pack -> (
            Alcotest.(check string)
              "a file of no grammar" "no grammar"
              (parse_text pack "a.txt" "x");
            match Pack.validate pack [ grammar_name "json" ] with
            | Error (Invalid (Grammar_not_regular _)) -> ()
            | Ok () -> Alcotest.fail "json is valid"
            | Error e -> Alcotest.fail (error_text e)));
    case "a logical source with a real grammar and queries validates and parses"
      (fun () ->
        let source =
          map
            [
              ("pack.toml", Source.File (descriptor ()));
              ("grammars/json.wasm", File (Lazy.force json_wasm));
              ("queries/json/tags.scm", File comment_query);
              ("queries/json/definitions.scm", File "(object) @definition\n");
              ("queries/json/tests.scm", File test_query);
            ]
        in
        match
          Pack.validate_source (Lazy.force core) source [ grammar_name "json" ]
        with
        | Error e -> Alcotest.fail (error_text e)
        | Ok pack ->
            Alcotest.(check string)
              "parsed from logical map" "parsed 1 comments 1 tests"
              (parse_text pack "a.json" "// c\n{\"k\": 1}"));
  ]

let lazy_cases =
  [
    case "opening reads only pack.toml" (fun () ->
        if Files_tree.effective_root () then ()
        else
          in_pack (fun root ->
              let grammars = Filename.concat root "grammars"
              and queries = Filename.concat root "queries" in
              Unix.chmod grammars 0;
              Unix.chmod queries 0;
              Fun.protect
                ~finally:(fun () ->
                  Unix.chmod grammars 0o755;
                  Unix.chmod queries 0o755)
                (fun () ->
                  let pack = opened root in
                  Alcotest.(check string)
                    "no grammar" "valid" (validated pack []);
                  Alcotest.(check string)
                    "a file of no grammar" "no grammar"
                    (parse_text pack "a.txt" "[1]");
                  if
                    not
                      (String.starts_with ~prefix:"missing part"
                         (validated pack [ "json" ]))
                  then Alcotest.fail "json validated without its files")));
    case "a grammar that a parse loaded stays loaded" (fun () ->
        in_pack (fun root ->
            let pack = opened root in
            Alcotest.(check string)
              "first" "parsed 0 comments 1 tests"
              (parse_text pack "a.json" "{\"a\": 1}");
            Sys.remove (Filename.concat root "grammars/json.wasm");
            Sys.remove (Filename.concat root "queries/json/tags.scm");
            Alcotest.(check string)
              "after the files are gone" "parsed 1 comments 1 tests"
              (parse_text pack "b.json" "// x\n{\"b\": 1}");
            Alcotest.(check string)
              "validate" "valid"
              (validated pack [ "json" ]);
            Alcotest.(check string)
              "a new pack" "missing grammar json"
              (validated_at root [ "json" ])));
    case "a validated grammar stays validated" (fun () ->
        in_pack (fun root ->
            let pack = opened root in
            Alcotest.(check string) "first" "valid" (validated pack [ "json" ]);
            write
              (Filename.concat root "queries/json/tags.scm")
              "(nothing) @comment";
            Alcotest.(check string) "second" "valid" (validated pack [ "json" ]);
            Alcotest.(check string)
              "a parse" "parsed 0 comments 0 tests"
              (parse_text pack "a.json" "[1]")));
    case "an invalid grammar stays invalid in the cache" (fun () ->
        in_pack (fun root ->
            Sys.remove (Filename.concat root "grammars/json.wasm");
            let pack = opened root in
            Alcotest.(check string)
              "first" "missing grammar json"
              (validated pack [ "json" ]);
            write
              (Filename.concat root "grammars/json.wasm")
              (Lazy.force json_wasm);
            Alcotest.(check string)
              "cached invalid" "missing grammar json"
              (validated pack [ "json" ]);
            Alcotest.(check string)
              "cached invalid on parse" "missing grammar json"
              (parse_text pack "a.json" "[1]");
            Alcotest.(check string)
              "a fresh pack sees the restored grammar" "valid"
              (validated_at root [ "json" ])));
  ]

(* @verifies packs#{end-parses@r1, parse-files@r1}
   A parse with a pack ends at its limits and reports the grammar limit that
   stopped it, and a stopped validation leaves the grammar to load later. *)
let limit_cases =
  [
    case "a parse under tight limits stops at a grammar limit" (fun () ->
        in_pack
          ~extra:
            [
              ( "queries/json/tags.scm",
                "((string (string_content) @_c) @comment (#match? @_c \
                 \"^((a+))+$\"))\n" );
            ]
          (fun root ->
            let pack = opened root in
            let tiny =
              match
                Sinter_grammars.Limits.make ~fuel:0 ~memory:(256 lsl 20)
                  ~table:1_048_576
              with
              | Ok l -> l
              | Error _ -> assert false
            in
            let subject = "[\"" ^ String.make 30 'a' ^ "!\"]" in
            (match
               Pack.parse_file ~limits:tiny pack (path_of "a.json")
                 (text_of subject)
             with
            | Error (Stopped (Grammar_limit Wasm_fuel)) -> ()
            | Ok _ -> Alcotest.fail "an outcome under no fuel"
            | Error e -> Alcotest.fail (error_text e));
            (match
               Pack.parse_file ~pattern_steps:0 pack (path_of "a.json")
                 (text_of subject)
             with
            | Error (Stopped (Grammar_limit Pattern_steps)) -> ()
            | Ok _ -> Alcotest.fail "an outcome under no steps"
            | Error e -> Alcotest.fail (error_text e));
            Alcotest.(check string)
              "a later parse" "parsed 0 comments 0 tests"
              (parse_text pack "a.json" "[1]");
            match
              Pack.validate ~pattern_depth:0 (opened root)
                [ grammar_name "json" ]
            with
            | Error (Stopped (Grammar_limit Pattern_depth)) -> ()
            | Ok () -> Alcotest.fail "valid at depth 0"
            | Error e -> Alcotest.fail (error_text e)));
  ]

(* @verifies packs#{parse-files@r1, isolate-grammars@r1}
   One pack parses files from several domains and threads at the same time,
   with a grammar that none of them loaded before, and each parse gives the
   nodes that a lone parse gives. *)
let concurrency_cases =
  [
    case "domains and threads share one pack" (fun () ->
        in_pack (fun root ->
            let pack = opened root in
            let subject = "// c\n{\"a\": {\"b\": 1}, \"c\": 2}" in
            let work () =
              List.init 5 (fun _ -> parse_text pack "a.json" subject)
            in
            let domains = List.init 2 (fun _ -> Domain.spawn work) in
            let results = Array.make 2 [] in
            let threads =
              List.init 2 (fun k ->
                  Thread.create (fun () -> results.(k) <- work ()) ())
            in
            let mine = work () in
            List.iter Thread.join threads;
            let all =
              mine
              @ List.concat_map Domain.join domains
              @ List.concat (Array.to_list results)
            in
            List.iter
              (Alcotest.(check string) "a parse" "parsed 1 comments 3 tests")
              all));
    case "domains share one grammar and its queries" (fun () ->
        let module Gr = Sinter_grammars in
        let g =
          match
            Gr.Grammar.decide (Lazy.force core) (grammar_name "json")
              (Lazy.force json_wasm)
          with
          | Ok g -> g
          | Error _ -> Alcotest.fail "json is not usable"
        in
        let q =
          match Gr.Query.compile g Comment comment_query with
          | Ok q -> q
          | Error _ -> Alcotest.fail "the query is not valid"
        in
        let queries = Gr.File_parse.make_queries g ~comment:q () in
        let subject = text_of "/** a */\n// b\n[1, 2]" in
        let work () =
          List.init 10 (fun _ ->
              match Gr.File_parse.parse g queries subject with
              | Ok (Parsed nodes) ->
                  List.map
                    (fun (c : Gr.File_parse.comment_node) -> c.tagged)
                    nodes.comments
              | _ -> [])
        in
        let others = List.init 3 (fun _ -> Domain.spawn work) in
        let all = work () @ List.concat_map Domain.join others in
        List.iter (Alcotest.(check (list bool)) "tagged" [ false; true ]) all);
  ]

let tests =
  S.tests "packs.parsing" vector_groups
  @ [ S.covers "packs.parsing" parsing_set vector_groups ]
  @ map_cases @ entry_cases @ directory_cases @ symlink_cases @ safety_cases
  @ lazy_cases @ limit_cases @ concurrency_cases
