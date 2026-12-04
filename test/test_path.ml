(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Gen = QCheck2.Gen
module Path = Sinter_paths.Path

let is_valid_path text = Result.is_ok (Path.of_text text)

let valid_path text =
  match Path.of_text text with
  | Ok path -> path
  | Error _ -> Alcotest.fail "not a valid path"

let property ?(count = 500) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let uchars_of_string string =
  let rec go index acc =
    if index >= String.length string then List.rev acc
    else
      let decode = String.get_utf_8_uchar string index in
      go
        (index + Uchar.utf_decode_length decode)
        (Uchar.utf_decode_uchar decode :: acc)
  in
  go 0 []

let string_of_uchars uchars =
  let buffer = Buffer.create 16 in
  List.iter (Buffer.add_utf_8_uchar buffer) uchars;
  Buffer.contents buffer

let text_of string =
  match Text.decode string with
  | Ok text -> text
  | Error _ -> Alcotest.failf "not UTF-8: %s" (String.escaped string)

let json_string = function
  | `String text -> text
  | other ->
      Alcotest.failf "not a JSON string: %s" (Yojson.Basic.to_string other)

let json_member name = function
  | `Assoc fields -> (
      match List.assoc_opt name fields with
      | Some value -> value
      | None -> Alcotest.failf "no member %s" name)
  | other ->
      Alcotest.failf "not a JSON object: %s" (Yojson.Basic.to_string other)

let result text = `Assoc [ ("result", `String text) ]
let either flag yes no = result (if flag then yes else no)
let files_set = Vectors.read "files"

let give_path (vector : Vectors.vector) =
  either (is_valid_path (text_of (json_string vector.input))) "valid" "invalid"

(* @verifies files#path-vector@r1
   Passes the text of each vector in group paths to Path.of_text and fails when
   "valid" or "invalid" differs from the vector. *)
let path_vectors =
  Vectors.group files_set ~name:"paths" ~form:"#path-vector@r1" give_path

let interesting =
  [
    "a";
    "b";
    "A";
    ".";
    "/";
    "*";
    "!";
    "?";
    "[";
    "]";
    "{";
    "}";
    "\\";
    "\000";
    " ";
    "\t";
    "\n";
    "\r";
    "\xc3\xa9";
    "e\xcc\x81";
    "\xf0\x9f\x92\xa1";
    "\x7f";
    "\x01";
  ]

let character = Gen.map uchars_of_string (Gen.oneof_list interesting)
let text_gen = Gen.map List.concat (Gen.list_size (Gen.int_bound 10) character)
let print_text uchars = String.escaped (string_of_uchars uchars)

let piece_gen pieces =
  Gen.map (String.concat "")
    (Gen.list_size (Gen.int_range 1 5) (Gen.oneof_weighted pieces))

let name_gen =
  Gen.map
    (fun name -> if name = "." || name = ".." then "..." else name)
    (piece_gen
       [
         (5, Gen.return "a");
         (5, Gen.return "b");
         (1, Gen.return ".");
         (1, Gen.return "\xc3\xa9");
         (1, Gen.return "A");
       ])

let joined element count =
  Gen.map (String.concat "/") (Gen.list_size count element)

let path_gen = Gen.map uchars_of_string (joined name_gen (Gen.int_range 1 5))
let of_uchars uchars = text_of (string_of_uchars uchars)

(* @verifies files#validate-paths@r1
   Fails when Path.of_text gives "valid" for a generated text that is not a
   valid path, or "invalid" for one that is, as a direct reading of the
   production and of the rule on a leading or trailing space or tab
   decides. *)
let validation_of_paths_follows_the_production =
  property ~name:"a text is a valid path when it matches path" ~print:print_text
    text_gen (fun text ->
      Bool.equal (is_valid_path (of_uchars text)) (Paths_reference.is_path text))

let path_error =
  Alcotest.testable
    (fun formatter error ->
      Format.pp_print_string formatter
        (match error with
        | Path.Blank_edge -> "Blank_edge"
        | Path.Empty_part k -> Printf.sprintf "Empty_part %d" k
        | Path.Dot_part k -> Printf.sprintf "Dot_part %d" k
        | Path.Forbidden_character k ->
            Printf.sprintf "Forbidden_character %d" k))
    ( = )

(* @verifies conformance#reject-invalid-inputs@r1
   Fails unless a text that is not a valid path gives Path.of_text the error of
   a leading or trailing blank, or else of its first bad part. *)
let path_names_the_first_part_that_is_no_file_name () =
  List.iter
    (fun (text, error) ->
      Alcotest.(check (result unit path_error))
        (String.escaped text) (Error error)
        (Result.map ignore (Path.of_text (text_of text))))
    [
      ("", Path.Empty_part 1);
      ("/a", Path.Empty_part 1);
      ("a/", Path.Empty_part 2);
      ("a//b", Path.Empty_part 2);
      ("a/./b/", Path.Dot_part 2);
      ("a/b/..", Path.Dot_part 3);
      ("a\000/..", Path.Forbidden_character 1);
      ("a/b\000/", Path.Forbidden_character 2);
      ("a/b\n.md", Path.Forbidden_character 2);
      (" a", Path.Blank_edge);
      ("a\t", Path.Blank_edge);
      ("\t/a/", Path.Blank_edge);
      ("a/ ", Path.Blank_edge);
      (" ", Path.Blank_edge);
    ]

let path_keeps_its_text_and_segments =
  property ~name:"a valid path keeps its text, and its segments are its parts"
    ~print:print_text text_gen (fun text ->
      match Path.of_text (of_uchars text) with
      | Error _ -> not (Paths_reference.is_path text)
      | Ok path ->
          Text.equal (Path.to_text path) (of_uchars text)
          && List.equal Text.equal (Path.segments path)
               (List.map of_uchars (Paths_reference.segments text)))

let long_paths_have_results () =
  let names = String.concat "/" (List.init 100_000 (fun _ -> "a")) in
  let long_name = String.make 1_000_000 'a' in
  Alcotest.(check bool)
    "100,000 path segments" true
    (is_valid_path (text_of names));
  Alcotest.(check bool)
    "one path segment of 1,000,000 characters" true
    (is_valid_path (text_of long_name))

let sign n = Int.compare n 0

let equal_and_compare_follow_the_texts =
  property ~name:"equal and compare of paths follow their texts"
    ~print:(fun (a, b) -> print_text a ^ " | " ^ print_text b)
    (Gen.pair path_gen path_gen)
    (fun (a, b) ->
      let ta = of_uchars a and tb = of_uchars b in
      let pa = valid_path ta and pb = valid_path tb in
      Bool.equal (Path.equal pa pb) (Text.equal ta tb)
      && sign (Path.compare pa pb) = sign (Text.compare ta tb)
      && Path.equal pa pa
      && Path.compare pa pa = 0)

let letter_case_and_normalization_make_distinct_paths () =
  let distinct a b =
    let pa = valid_path (text_of a) and pb = valid_path (text_of b) in
    Alcotest.(check bool) (a ^ " <> " ^ b) false (Path.equal pa pb);
    Alcotest.(check bool) (a ^ " compares apart") true (Path.compare pa pb <> 0)
  in
  distinct "Docs/A.MD" "docs/a.md";
  distinct "caf\xc3\xa9" "cafe\xcc\x81"

let vector_groups = [ path_vectors ]

let tests =
  Vectors.tests "files" vector_groups
  @ [
      equal_and_compare_follow_the_texts;
      Alcotest.test_case "letter case and normalization make distinct paths"
        `Quick letter_case_and_normalization_make_distinct_paths;
      validation_of_paths_follows_the_production;
      Alcotest.test_case "a text that is no valid path names its first bad part"
        `Quick path_names_the_first_part_that_is_no_file_name;
      path_keeps_its_text_and_segments;
      Alcotest.test_case "long paths have results" `Quick
        long_paths_have_results;
    ]
