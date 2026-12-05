(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_pack_descriptor
module Gen = QCheck2.Gen
module D = Descriptor
module S = Set_vectors

let descriptor_set = S.read "packs.descriptor"

let of_hex value =
  Vector_json.of_hex (Sinter_text.Text.encode (S.to_text value))

let texts list = `List (List.map (fun text -> `String text) list)

let grammar_form (grammar : D.grammar) =
  `Assoc
    [
      ( "globs",
        `List
          (List.map
             (fun glob ->
               `String
                 (Sinter_text.Text.encode (Sinter_paths.Glob.to_text glob)))
             grammar.globs) );
      ("hash", `String (grammar.hash :> string));
      ("license", `String grammar.license);
      ("name", `String (grammar.grammar_name :> string));
    ]

let values_form descriptor =
  `Assoc
    [
      ( "block-pairs",
        `List
          (List.map
             (fun (opening, closing) ->
               `List [ `String opening; `String closing ])
             (D.block_pairs descriptor)) );
      ("foreign-tag-words", texts (D.foreign_tag_words descriptor));
      ("grammars", `List (List.map grammar_form (D.grammars descriptor)));
      ("inner-sigils", texts (D.inner_sigils descriptor));
      ("license", `String (D.license descriptor));
      ("line-sigils", texts (D.line_sigils descriptor));
      ("name", `String (D.name descriptor :> string));
      ("name-separator", `String (D.name_separator descriptor));
      ("release", `String (D.release descriptor :> string));
      ("spec-version", `String (D.spec_version descriptor :> string));
    ]

let rec json_of_yojson : Yojson.Basic.t -> Sinter_json.t = function
  | `String text -> S.string text
  | `List values -> Sinter_json.array (List.map json_of_yojson values)
  | `Assoc members ->
      S.object_
        (List.map (fun (key, value) -> (key, json_of_yojson value)) members)
  | `Bool flag -> Sinter_json.boolean flag
  | `Int number -> S.integer number
  | `Null | `Float _ -> invalid_arg "json_of_yojson"

let give_descriptor (vector : Sinter_test_vectors.Test_vector_set.vector) =
  match D.read (of_hex vector.input) with
  | Some descriptor ->
      {
        S.result = Some "valid";
        values = json_of_yojson (values_form descriptor);
      }
  | None -> { S.result = Some "invalid"; values = S.object_ [] }

(* @verifies packs#{descriptor-vector@r1, read-descriptor@r1, valid-descriptor@r1}
   The test reads each byte sequence of the group descriptors and compares the
   result, and each value of a valid descriptor, with those of the vector, so a
   wrong decision on a rule of a valid descriptor, a wrong or missing value, or
   a value for an invalid descriptor fails it. *)
let descriptor_vectors =
  S.group descriptor_set ~name:"descriptors" ~form:"#descriptor-vector@r1"
    give_descriptor

let path_of text =
  match Sinter_text.Text.decode text with
  | Error _ -> Alcotest.failf "not valid UTF-8: %S" text
  | Ok text' -> (
      match Sinter_paths.Path.of_text text' with
      | Ok path -> path
      | Error _ -> Alcotest.failf "not a valid path: %S" text)

let give_file_grammar (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let bytes = of_hex (S.member "descriptor" vector.input) in
  let path =
    path_of (Sinter_text.Text.encode (S.to_text (S.member "path" vector.input)))
  in
  match D.read bytes with
  | None -> Alcotest.fail "the descriptor is not valid"
  | Some descriptor -> (
      match D.file_grammar descriptor path with
      | Some grammar ->
          {
            S.result = None;
            values =
              S.object_
                [ ("grammar", S.string (grammar.grammar_name :> string)) ];
          }
      | None -> { S.result = None; values = S.object_ [] })

(* @verifies packs#{file-grammar-vector@r1, give-file-grammars@r1}
   The test gives each valid path of the group file-grammars with its valid
   descriptor and compares the file grammar, or its absence, with the vector. *)
let file_grammar_vectors =
  S.group descriptor_set ~name:"file-grammars" ~form:"#file-grammar-vector@r1"
    give_file_grammar

let vector_groups = [ descriptor_vectors; file_grammar_vectors ]

let toml_string text =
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

let toml_strings list =
  "[" ^ String.concat ", " (List.map toml_string list) ^ "]"

let maybe gen =
  Gen.oneof_weighted [ (1, Gen.return None); (3, Gen.map Option.some gen) ]

let pick = Gen.oneof_list

let pair_gen key value_gen =
  Gen.map (Option.map (fun value -> key ^ " = " ^ value)) (maybe value_gen)

let string_value list = Gen.map toml_string (pick list)
let zeros = String.make 64 '0'

let hash_gen bad =
  Gen.oneof_weighted
    [
      (8, Gen.return zeros);
      ( 3,
        Gen.return
          "778025db5a8be0e70f8ccc3671e486dfeddd048c25d9e8a70c26de2e1bf6f97d" );
      ( bad,
        pick [ String.make 64 'A'; String.make 63 '0'; String.make 65 '0'; "" ]
      );
    ]

let globs_gen bad =
  Gen.list_size (Gen.int_bound 3)
    (Gen.oneof_weighted
       [
         ( 10,
           pick
             [
               "*.x";
               "*";
               "**";
               "Makefile";
               "*.ts";
               "*.tsx";
               "a*b";
               "*.\xc3\xa9";
             ] );
         (bad, pick [ "src/*.x"; "*.[ch]"; "a//b"; ""; "x/" ]);
       ])

let grammar_table_gen bad =
  Gen.map
    (fun (pairs, extra) ->
      String.concat "\n" (List.filter_map Fun.id pairs @ extra))
    (Gen.pair
       (Gen.flatten_list
          [
            Gen.oneof_weighted
              [
                ( 12,
                  Gen.map
                    (fun v -> Some ("name = " ^ v))
                    (string_value [ "x"; "y"; "ocaml_interface"; "tsx" ]) );
                ( bad,
                  Gen.map
                    (fun v -> Some ("name = " ^ v))
                    (string_value [ "Rust"; "c-sharp"; ""; "_x" ]) );
                (bad, Gen.return None);
              ];
            Gen.oneof_weighted
              [
                ( 12,
                  Gen.map
                    (fun v -> Some ("sha256 = " ^ toml_string v))
                    (hash_gen bad) );
                (bad, Gen.return None);
              ];
            Gen.oneof_weighted
              [
                ( 12,
                  Gen.map
                    (fun v -> Some ("license = " ^ v))
                    (string_value [ "MIT"; ""; "Apache-2.0 OR MIT" ]) );
                (bad, Gen.return (Some "license = 1"));
                (bad, Gen.return None);
              ];
            Gen.oneof_weighted
              [
                ( 12,
                  Gen.map
                    (fun v -> Some ("names = " ^ toml_strings v))
                    (globs_gen bad) );
                (bad, Gen.return (Some "names = \"*.x\""));
                (bad, Gen.return None);
              ];
          ])
       (Gen.oneof_weighted
          [ (12, Gen.return []); (bad, Gen.return [ "file = \"x.wasm\"" ]) ]))

let comments_gen bad =
  Gen.map
    (fun pairs ->
      "[comments]\n" ^ String.concat "\n" (List.filter_map Fun.id pairs))
    (Gen.flatten_list
       [
         pair_gen "line"
           (Gen.oneof_weighted
              [
                ( 8,
                  Gen.map toml_strings
                    (Gen.list_size (Gen.int_bound 3)
                       (pick [ "//"; "#"; ""; "--"; "\xc3\xa9" ])) );
                (bad, Gen.return "\"//\"");
              ]);
         pair_gen "block"
           (Gen.oneof_weighted
              [
                ( 8,
                  Gen.map
                    (fun pairs ->
                      "["
                      ^ String.concat ", " (List.map toml_strings pairs)
                      ^ "]")
                    (Gen.list_size (Gen.int_bound 3)
                       (Gen.oneof_weighted
                          [
                            ( 8,
                              pick
                                [
                                  [ "/*"; "*/" ];
                                  [ "/**"; "*/" ];
                                  [ "(*"; "*)" ];
                                  [ ""; "" ];
                                ] );
                            (bad, pick [ [ "/*" ]; [ "/*"; "*/"; "*" ]; [] ]);
                          ])) );
                (bad, Gen.return "[\"/*\", \"*/\"]");
              ]);
         pair_gen "inner"
           (Gen.map toml_strings
              (Gen.list_size (Gen.int_bound 2) (pick [ "*"; "" ])));
         Gen.oneof_weighted
           [ (12, Gen.return None); (bad, Gen.return (Some "doc = [\"///\"]")) ];
       ])

let descriptor_text_gen bad =
  Gen.map
    (fun ( (spec, name, version, license),
           (separator, tags, extra),
           (comments, grammars) ) ->
      let root =
        List.filter_map Fun.id
          [ spec; name; version; license; separator; tags; extra ]
      in
      let name_line table = List.hd (String.split_on_char '\n' table) in
      let grammars =
        if bad > 0 then grammars
        else
          List.fold_left
            (fun kept table ->
              if
                List.exists
                  (fun other -> name_line other = name_line table)
                  kept
              then kept
              else kept @ [ table ])
            [] grammars
      in
      String.concat "\n" root ^ "\n\n"
      ^ (match comments with Some comments -> comments ^ "\n\n" | None -> "")
      ^ String.concat "\n\n"
          (List.map (fun table -> "[[grammar]]\n" ^ table) grammars)
      ^ "\n")
    (Gen.triple
       (Gen.quad
          (Gen.oneof_weighted
             [
               ( 10,
                 Gen.map
                   (fun v -> Some ("sinter-spec = " ^ v))
                   (string_value [ "1.0"; "0.0"; "10.20" ]) );
               ( bad,
                 Gen.map
                   (fun v -> Some ("sinter-spec = " ^ v))
                   (pick [ "1.0"; "\"1.0.0\""; "\"01.0\""; "\"1\"" ]) );
               (bad, Gen.return None);
             ])
          (Gen.oneof_weighted
             [
               ( 10,
                 Gen.map
                   (fun v -> Some ("name = " ^ v))
                   (string_value [ "x"; "a-b2"; "typescript" ]) );
               ( bad,
                 Gen.map
                   (fun v -> Some ("name = " ^ v))
                   (string_value [ "Type"; "a--b"; "2a"; "a-"; "" ]) );
               (bad, Gen.return None);
             ])
          (Gen.oneof_weighted
             [
               ( 10,
                 Gen.map
                   (fun v -> Some ("version = " ^ v))
                   (string_value [ "0.1.0"; "10.20.30"; "0.0.0" ]) );
               ( bad,
                 Gen.map
                   (fun v -> Some ("version = " ^ v))
                   (string_value [ "1.0"; "1.00.0"; "1.0.0.0" ]) );
               (bad, Gen.return None);
             ])
          (Gen.oneof_weighted
             [
               ( 10,
                 Gen.map
                   (fun v -> Some ("license = " ^ v))
                   (string_value [ "MIT"; ""; "Apache-2.0" ]) );
               (bad, Gen.return (Some "license = true"));
               (bad, Gen.return None);
             ]))
       (Gen.triple
          (Gen.oneof_weighted
             [
               ( 10,
                 Gen.map
                   (fun v -> Some ("name-separator = " ^ v))
                   (string_value [ "."; "::"; " > " ]) );
               ( bad,
                 Gen.map
                   (fun v -> Some ("name-separator = " ^ v))
                   (string_value [ "" ]) );
               (bad, Gen.return None);
             ])
          (maybe
             (Gen.map
                (fun tags -> "foreign-tags = " ^ toml_strings tags)
                (Gen.list_size (Gen.int_bound 3)
                   (Gen.oneof_weighted
                      [
                        (8, pick [ "param"; "see-also"; "Param2"; "returns" ]);
                        (bad, pick [ "@param"; ""; "a.b"; "\xc3\xa9" ]);
                      ]))))
          (Gen.oneof_weighted
             [ (12, Gen.return None); (bad, Gen.return (Some "extra = 1")) ]))
       (Gen.pair
          (Gen.oneof_weighted
             [
               (12, Gen.map Option.some (comments_gen bad));
               (bad, Gen.return None);
             ])
          (Gen.oneof_weighted
             [
               (12, Gen.list_size (Gen.int_range 1 3) (grammar_table_gen bad));
               (bad, Gen.return []);
             ])))

let descriptor_text_gen =
  Gen.oneof [ descriptor_text_gen 0; descriptor_text_gen 1 ]

let byte_change_gen bytes =
  let length = String.length bytes in
  Gen.oneof
    [
      Gen.map2
        (fun index byte ->
          let index = index mod (length + 1) in
          String.sub bytes 0 index ^ String.make 1 byte
          ^ String.sub bytes index (length - index))
        Gen.nat Vector_json.byte_gen;
      Gen.map
        (fun index ->
          if length = 0 then bytes
          else
            let index = index mod length in
            String.sub bytes 0 index
            ^ String.sub bytes (index + 1) (length - index - 1))
        Gen.nat;
      Gen.map2
        (fun index byte ->
          if length = 0 then bytes
          else
            let index = index mod length in
            String.mapi (fun place c -> if place = index then byte else c) bytes)
        Gen.nat Vector_json.byte_gen;
    ]

let input_gen =
  Gen.oneof_weighted
    [
      (6, descriptor_text_gen);
      (3, Gen.bind descriptor_text_gen byte_change_gen);
      (1, Gen.string_size ~gen:Vector_json.byte_gen (Gen.int_bound 40));
    ]

let read_holds bytes =
  match (D.read bytes, Descriptor_reference.values bytes) with
  | Some descriptor, Some form ->
      Yojson.Basic.equal (values_form descriptor) form
  | None, None -> true
  | Some _, None | None, Some _ -> false

(* @verifies packs#{valid-descriptor@r1, read-descriptor@r1}
   For generated descriptors that break each rule of a valid descriptor, and
   for byte sequences with a byte changed, a result or a value that differs
   from a direct reading of the rules fails the comparison, as does a value
   given for a byte sequence that is not a valid descriptor. *)
let descriptors_follow_the_rules =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:3000
       ~name:
         "a generated byte sequence gives the result and the values of a \
          direct reading of the rules of a valid descriptor"
       ~print:String.escaped input_gen read_holds)

let valid_share =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:1
       ~name:"the generated descriptors hold valid ones and invalid ones"
       (Gen.return ()) (fun () ->
         let inputs =
           Gen.generate ~n:500
             ~rand:(Random.State.make [| 7 |])
             descriptor_text_gen
         in
         let valid =
           List.length
             (List.filter
                (fun bytes ->
                  Option.is_some (Descriptor_reference.values bytes))
                inputs)
         in
         (valid >= 50 && valid <= 450)
         || QCheck2.Test.fail_reportf "%d of 500 are valid" valid))

let path_text_gen =
  Gen.map2
    (fun folders name -> String.concat "/" (folders @ [ name ]))
    (Gen.list_size (Gen.int_bound 2) (pick [ "src"; "a"; "x.ts" ]))
    (pick
       [
         "a.x";
         "a.ts";
         "A.TS";
         "App.tsx";
         "x.tsx.bak";
         "Makefile";
         "a\xc3\xa9";
         "a.\xc3\xa9";
         "ab";
         "...";
         ".x";
       ])

(* @verifies packs#give-file-grammars@r1
   For generated valid descriptors and valid paths, a grammar other than the
   first one in order whose file-name glob the last file name fits, or a
   grammar for a path that no file-name glob fits, fails the comparison. *)
let file_grammars_follow_the_globs =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:2000
       ~name:
         "the file grammar of a valid path is that of a direct reading of the \
          term"
       ~print:(fun (bytes, path) -> path ^ " with " ^ String.escaped bytes)
       (Gen.pair descriptor_text_gen path_text_gen)
       (fun (bytes, path) ->
         match D.read bytes with
         | None -> QCheck2.assume_fail ()
         | Some descriptor ->
             Option.map
               (fun (grammar : D.grammar) -> (grammar.grammar_name :> string))
               (D.file_grammar descriptor (path_of path))
             = Descriptor_reference.file_grammar bytes ~path))

let nested depth =
  String.concat "" (List.init depth (fun _ -> "{ a = "))
  ^ "[" ^ String.make depth '[' ^ String.make depth ']' ^ "]"
  ^ String.concat "" (List.init depth (fun _ -> " }"))

let deep_descriptor depth =
  Printf.sprintf
    "sinter-spec = \"1.0\"\n\
     name = \"x\"\n\
     version = \"0.1.0\"\n\
     license = \"MIT\"\n\
     name-separator = \".\"\n\
     extra = %s\n\
     [comments]\n\
     line = %s\n\
     [[grammar]]\n\
     name = \"x\"\n\
     sha256 = \"%s\"\n\
     license = \"MIT\"\n\
     names = []\n"
    (nested depth) (nested depth) zeros

let deep_values_need_no_deep_stack () =
  let read =
    Test_file_read.with_small_stack (fun () -> D.read (deep_descriptor 3000))
  in
  Alcotest.(check bool) "the descriptor is not valid" true (Option.is_none read)

let name_text_gen =
  Gen.oneof_weighted
    [
      ( 6,
        Gen.string_size
          ~gen:
            (pick
               [ 'a'; 'z'; 'A'; '0'; '9'; '-'; '_'; '.'; ' '; '\xc3'; '\xa9' ])
          (Gen.int_range 0 8) );
      ( 2,
        pick
          [
            "a";
            "a-b";
            "a1-2b";
            "0";
            "0.0";
            "1.2.3";
            "10.0";
            "01.0";
            "1.0.0.0";
            "1..0";
            ".1.0";
          ] );
    ]

let names_follow_the_productions =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:3000
       ~name:
         "a text is a pack name, a grammar name, a release number, or a spec \
          version when, and only when, it matches the production"
       ~print:String.escaped name_text_gen (fun text ->
         Option.is_some (Pack_name.of_string text)
         = Descriptor_reference.is_pack_name text
         && Option.is_some (Grammar_name.of_string text)
            = Descriptor_reference.is_grammar_name text
         && Option.is_some (Release_number.of_string text)
            = Descriptor_reference.is_numerals 3 text
         && Option.is_some (Spec_version.of_string text)
            = Descriptor_reference.is_numerals 2 text
         && List.for_all
              (function Some name -> name = text | None -> true)
              [
                Option.map
                  (fun (name : Pack_name.t) -> (name :> string))
                  (Pack_name.of_string text);
                Option.map
                  (fun (name : Grammar_name.t) -> (name :> string))
                  (Grammar_name.of_string text);
                Option.map
                  (fun (name : Release_number.t) -> (name :> string))
                  (Release_number.of_string text);
                Option.map
                  (fun (name : Spec_version.t) -> (name :> string))
                  (Spec_version.of_string text);
              ]))

let many_grammars_need_no_deep_stack () =
  let grammars =
    String.concat ""
      (List.init 20_000 (fun index ->
           Printf.sprintf
             "[[grammar]]\n\
              name = \"g%d\"\n\
              sha256 = \"%s\"\n\
              license = \"MIT\"\n\
              names = []\n"
             index zeros))
  in
  let bytes =
    "sinter-spec = \"1.0\"\n\
     name = \"x\"\n\
     version = \"0.1.0\"\n\
     license = \"MIT\"\n\
     name-separator = \".\"\n\
     [comments]\n" ^ grammars
  in
  match Test_file_read.with_small_stack (fun () -> D.read bytes) with
  | Some descriptor ->
      Alcotest.(check int)
        "the grammars" 20_000
        (List.length (D.grammars descriptor));
      let last = Grammar_name.of_string "g19999" |> Option.get in
      Alcotest.(check bool)
        "find_grammar finds the last grammar" true
        (Option.is_some (D.find_grammar descriptor last))
  | None -> Alcotest.fail "the descriptor is not valid"

let sign n = compare n 0

let grammar_name_gen =
  Gen.map
    (fun (first, rest) -> String.make 1 first ^ rest)
    (Gen.pair
       (Gen.oneof_list [ 'a'; 'b'; 'x'; 'z' ])
       (Gen.string_size
          ~gen:(Gen.oneof_list [ 'a'; 'b'; 'z'; '0'; '9'; '_' ])
          (Gen.int_range 0 4)))

let pack_name_gen =
  Gen.map
    (fun parts -> String.concat "-" parts)
    (Gen.list_size (Gen.int_range 1 3)
       (Gen.map
          (fun (first, rest) -> String.make 1 first ^ rest)
          (Gen.pair
             (Gen.oneof_list [ 'a'; 'b'; 'z' ])
             (Gen.string_size
                ~gen:(Gen.oneof_list [ 'a'; 'z'; '0'; '9' ])
                (Gen.int_range 0 3)))))

let names_compare_in_code_point_order =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:1000
       ~name:
         "grammar names and pack names are equal and ordered as their texts in \
          code point order"
       ~print:(fun ((a, b), (c, d)) -> String.concat " " [ a; b; c; d ])
       (Gen.pair
          (Gen.pair grammar_name_gen grammar_name_gen)
          (Gen.pair pack_name_gen pack_name_gen))
       (fun ((a, b), (c, d)) ->
         let g = Option.get (Grammar_name.of_string a)
         and h = Option.get (Grammar_name.of_string b)
         and p = Option.get (Pack_name.of_string c)
         and q = Option.get (Pack_name.of_string d) in
         Grammar_name.equal g h = String.equal a b
         && sign (Grammar_name.compare g h) = sign (String.compare a b)
         && Grammar_name.compare g g = 0
         && Pack_name.equal p q = String.equal c d
         && sign (Pack_name.compare p q) = sign (String.compare c d)
         && Pack_name.compare p p = 0))

let find_grammar_finds_the_declared_grammar =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:1000
       ~name:"find_grammar gives the grammar of the descriptor with that name"
       ~print:(fun (bytes, name) -> name ^ " in " ^ String.escaped bytes)
       (Gen.pair descriptor_text_gen
          (Gen.oneof_list [ "x"; "y"; "tsx"; "ocaml_interface"; "z" ]))
       (fun (bytes, name) ->
         match D.read bytes with
         | None -> QCheck2.assume_fail ()
         | Some descriptor ->
             let wanted = Option.get (Grammar_name.of_string name) in
             let expected =
               List.find_opt
                 (fun (grammar : D.grammar) ->
                   Grammar_name.equal grammar.grammar_name wanted)
                 (D.grammars descriptor)
             in
             Option.equal ( == ) (D.find_grammar descriptor wanted) expected
             || Option.map grammar_form (D.find_grammar descriptor wanted)
                = Option.map grammar_form expected))

let descriptor_with globs =
  let grammar (name, names) =
    Printf.sprintf
      "[[grammar]]\n\
       name = \"%s\"\n\
       sha256 = \"%s\"\n\
       license = \"MIT\"\n\
       names = %s\n"
      name zeros (toml_strings names)
  in
  let bytes =
    "sinter-spec = \"1.0\"\n\
     name = \"x\"\n\
     version = \"0.1.0\"\n\
     license = \"MIT\"\n\
     name-separator = \".\"\n\
     [comments]\n"
    ^ String.concat "" (List.map grammar globs)
  in
  match D.read bytes with
  | Some descriptor -> descriptor
  | None -> Alcotest.failf "not a valid descriptor: %S" bytes

let grammar_of descriptor path =
  Option.map
    (fun (grammar : D.grammar) -> (grammar.grammar_name :> string))
    (D.file_grammar descriptor (path_of path))

(* @verifies packs#give-file-grammars@r1
   The two examples of the term file-grammar hold: a glob with a folder does
   not match the last path segment, a glob with a leading ** does, and the
   first grammar in order wins. A last path segment that is not a valid
   one-segment path, such as one that starts with a space or a tab, has no
   file grammar. *)
let file_grammar_examples () =
  let d = descriptor_with [ ("a", [ "src/*.x" ]); ("b", [ "**/a.x" ]) ] in
  Alcotest.(check (option string)) "src/a.x" (Some "b") (grammar_of d "src/a.x");
  let d = descriptor_with [ ("a", [ "*" ]); ("b", [ "*.x" ]) ] in
  Alcotest.(check (option string)) "a.x" (Some "a") (grammar_of d "a.x");
  let d = descriptor_with [ ("b", [ "*.x" ]); ("a", [ "*" ]) ] in
  Alcotest.(check (option string))
    "a.x, reversed" (Some "b") (grammar_of d "a.x");
  Alcotest.(check (option string))
    "a.y, reversed" (Some "a") (grammar_of d "a.y");
  let d = descriptor_with [ ("a", [ "*" ]) ] in
  List.iter
    (fun path ->
      Alcotest.(check (option string))
        (String.escaped path) None (grammar_of d path))
    [ "a/ b"; "a/\tb"; "a/b/\tc" ];
  Alcotest.(check (option string)) "a/b c" (Some "a") (grammar_of d "a/b c");
  let d = descriptor_with [ ("x", [ "a*a" ]) ] in
  Alcotest.(check (option string)) "a" None (grammar_of d "a");
  Alcotest.(check (option string)) "aa" (Some "x") (grammar_of d "aa");
  let d = descriptor_with [ ("x", []) ] in
  Alcotest.(check (option string)) "no glob" None (grammar_of d "a.x")

let typescript_example () =
  let bytes =
    "sinter-spec = \"1.0\"\n\
     name = \"typescript\"\n\
     version = \"1.0.0\"\n\
     license = \"Apache-2.0\"\n\
     name-separator = \".\"\n\
     foreign-tags = [\"param\", \"returns\", \"throws\", \"example\", \"see\", \
     \"type\"]\n\n\
     [comments]\n\
     line = [\"//\"]\n\
     block = [[\"/*\", \"*/\"], [\"/**\", \"*/\"]]\n\
     inner = [\"*\"]\n\n\
     [[grammar]]\n\
     name = \"typescript\"\n\
     sha256 = \
     \"778025db5a8be0e70f8ccc3671e486dfeddd048c25d9e8a70c26de2e1bf6f97d\"\n\
     license = \"MIT\"\n\
     names = [\"*.ts\", \"*.mts\", \"*.cts\"]\n\n\
     [[grammar]]\n\
     name = \"tsx\"\n\
     sha256 = \
     \"79e5da75ea62855a0cd67177685f0164eac87d5f630b3cbe1e0a099751ad30f8\"\n\
     license = \"MIT\"\n\
     names = [\"*.tsx\"]\n"
  in
  match D.read bytes with
  | None -> Alcotest.fail "the example descriptor is not valid"
  | Some d ->
      Alcotest.(check (list string))
        "foreign tag words"
        [ "@param"; "@returns"; "@throws"; "@example"; "@see"; "@type" ]
        (D.foreign_tag_words d);
      Alcotest.(check (list (pair string string)))
        "block pairs"
        [ ("/*", "*/"); ("/**", "*/") ]
        (D.block_pairs d);
      Alcotest.(check (option string))
        "a.tsx" (Some "tsx") (grammar_of d "src/a.tsx");
      Alcotest.(check (option string))
        "a.mts" (Some "typescript") (grammar_of d "a.mts");
      Alcotest.(check (option string)) "a.js" None (grammar_of d "a.js");
      Alcotest.(check bool)
        "find_grammar of an undeclared name" true
        (Option.is_none
           (D.find_grammar d (Option.get (Grammar_name.of_string "javascript"))))

let tests =
  S.tests "packs.descriptor" vector_groups
  @ [
      S.covers "packs.descriptor" descriptor_set vector_groups;
      descriptors_follow_the_rules;
      valid_share;
      file_grammars_follow_the_globs;
      Alcotest.test_case "many grammars need no deep stack" `Quick
        many_grammars_need_no_deep_stack;
      Alcotest.test_case "deep values need no deep stack" `Quick
        deep_values_need_no_deep_stack;
      names_follow_the_productions;
      names_compare_in_code_point_order;
      find_grammar_finds_the_declared_grammar;
      Alcotest.test_case "the examples of file-grammar hold" `Quick
        file_grammar_examples;
      Alcotest.test_case "the TypeScript example descriptor reads" `Quick
        typescript_example;
    ]
