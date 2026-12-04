(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Test_path
module Gen = QCheck2.Gen
module Glob = Sinter_paths.Glob

let is_valid_glob text = Result.is_ok (Glob.of_text text)

let valid_glob text =
  match Glob.of_text text with
  | Ok glob -> glob
  | Error _ -> Alcotest.fail "not a valid glob"

let matches ~path ~glob = Glob.matches (valid_glob glob) (valid_path path)

let give_glob (vector : Vectors.vector) =
  either (is_valid_glob (text_of (json_string vector.input))) "valid" "invalid"

let give_match (vector : Vectors.vector) =
  let path = text_of (json_string (json_member "path" vector.input)) in
  let glob = text_of (json_string (json_member "glob" vector.input)) in
  either (matches ~path ~glob) "matches" "does not match"

(* @verifies files#glob-vector@r1
   Passes the text of each vector in group globs to Glob.of_text and fails when
   "valid" or "invalid" differs from the vector. *)
let glob_vectors =
  Vectors.group files_set ~name:"globs" ~form:"#glob-vector@r1" give_glob

(* @verifies files#glob-match-vector@r1
   Passes the valid glob and the valid path of each vector in group matches to
   Glob.matches and fails when "matches" or "does not match" differs from the
   vector. *)
let match_vectors =
  Vectors.group files_set ~name:"matches" ~form:"#glob-match-vector@r1"
    give_match

let single_stars text =
  let buffer = Buffer.create (String.length text) in
  String.iteri
    (fun index char ->
      if not (char = '*' && index > 0 && text.[index - 1] = '*') then
        Buffer.add_char buffer char)
    text;
  Buffer.contents buffer

let segment_gen =
  Gen.oneof_weighted
    [
      (1, Gen.return "**");
      ( 6,
        Gen.map
          (fun segment ->
            let segment = single_stars segment in
            if segment = "." || segment = ".." then "*" else segment)
          (piece_gen
             [
               (4, Gen.return "a");
               (4, Gen.return "b");
               (4, Gen.return "*");
               (1, Gen.return ".");
               (1, Gen.return "\xc3\xa9");
             ]) );
    ]

let glob_gen =
  Gen.map2
    (fun glob trailing ->
      uchars_of_string (if trailing then glob ^ "/" else glob))
    (joined segment_gen (Gen.int_range 1 4))
    Gen.bool

(* @verifies files#validate-globs@r1
   Fails when Glob.of_text gives "valid" for a generated text that does not
   match the production `glob`, or "invalid" for one that does, as a direct
   reading of the production decides. *)
let validation_of_globs_follows_the_production =
  property ~name:"a text is a valid glob when it matches glob" ~print:print_text
    text_gen (fun text ->
      Bool.equal (is_valid_glob (of_uchars text)) (Paths_reference.is_glob text))

let print_pair (path, glob) =
  Printf.sprintf "path %s, glob %s" (print_text path) (print_text glob)

(* @verifies files#match-globs@r1
   Fails when Glob.matches differs from glob-match for a generated valid path
   and valid glob, as a direct reading of the atom decides. *)
let match_follows_the_atom =
  property ~count:2000
    ~name:"a valid path matches a valid glob as glob-match says"
    ~print:print_pair (Gen.pair path_gen glob_gen) (fun (path, glob) ->
      Bool.equal
        (matches ~path:(of_uchars path) ~glob:(of_uchars glob))
        (Paths_reference.matches ~path ~glob))

let letters alphabet length =
  Gen.string_size ~gen:(Gen.oneof_list alphabet) (Gen.int_range 1 length)

(* @verifies files#match-globs@r1
   Fails when Glob.matches differs from glob-match for a generated path
   segment and glob segment with `*`, over few letters so that pieces repeat
   and overlap, as a direct reading of the atom decides. *)
let segment_match_follows_the_atom =
  property ~count:5000
    ~name:"a path segment matches a glob segment as glob-match says"
    ~print:print_pair
    (Gen.pair
       (Gen.map uchars_of_string (letters [ 'a'; 'b' ] 6))
       (Gen.map
          (fun segment -> uchars_of_string (single_stars segment))
          (letters [ 'a'; 'b'; '*' ] 7)))
    (fun (path, glob) ->
      Bool.equal
        (matches ~path:(of_uchars path) ~glob:(of_uchars glob))
        (Paths_reference.matches ~path ~glob))

let slash_is_double_star =
  property
    ~name:"a valid glob that ends with / matches as the same glob with /**"
    ~print:print_pair
    (Gen.pair path_gen
       (Gen.map uchars_of_string (joined segment_gen (Gen.int_range 1 4))))
    (fun (path, glob) ->
      let with_slash = glob @ uchars_of_string "/" in
      let with_stars = glob @ uchars_of_string "/**" in
      Bool.equal
        (matches ~path:(of_uchars path) ~glob:(of_uchars with_slash))
        (matches ~path:(of_uchars path) ~glob:(of_uchars with_stars)))

let glob_error =
  Alcotest.testable
    (fun formatter error ->
      Format.pp_print_string formatter
        (match error with
        | Glob.Empty_part k -> Printf.sprintf "Empty_part %d" k
        | Glob.Dot_part k -> Printf.sprintf "Dot_part %d" k
        | Glob.Forbidden_character k ->
            Printf.sprintf "Forbidden_character %d" k
        | Glob.Adjacent_stars k -> Printf.sprintf "Adjacent_stars %d" k))
    ( = )

(* @verifies conformance#reject-invalid-inputs@r1
   Fails unless a text that is not a valid glob gives Glob.of_text the error of
   its first bad part. *)
let glob_names_the_first_part_with_a_fault () =
  List.iter
    (fun (text, error) ->
      Alcotest.(check (result unit glob_error))
        (String.escaped text) (Error error)
        (Result.map ignore (Glob.of_text (text_of text))))
    [
      ("", Glob.Empty_part 1);
      ("/a", Glob.Empty_part 1);
      ("/", Glob.Empty_part 1);
      ("a//", Glob.Empty_part 2);
      ("a//b", Glob.Empty_part 2);
      ("a/../b", Glob.Dot_part 2);
      ("a/./b", Glob.Dot_part 2);
      ("a/b?/c**", Glob.Forbidden_character 2);
      ("a/b**c?", Glob.Forbidden_character 2);
      ("a/b**c/d?", Glob.Adjacent_stars 2);
      ("***", Glob.Adjacent_stars 1);
      ("a/[b]", Glob.Forbidden_character 2);
      ("{a}", Glob.Forbidden_character 1);
      ("a\\b", Glob.Forbidden_character 1);
      ("a\000.md", Glob.Forbidden_character 1);
      ("a/b\000/**", Glob.Forbidden_character 2);
      ("src/**.ts", Glob.Adjacent_stars 2);
    ]

let glob_keeps_its_text_and_segments =
  property ~name:"a valid glob keeps its text, and gives its glob segments"
    ~print:print_text
    (Gen.oneof [ text_gen; glob_gen ])
    (fun text ->
      match Glob.of_text (of_uchars text) with
      | Error _ -> not (Paths_reference.is_glob text)
      | Ok glob ->
          Text.equal (Glob.to_text glob) (of_uchars text)
          && List.equal Text.equal (Glob.segments glob)
               (List.map of_uchars (Paths_reference.glob_segments text)))

let long_globs_have_results () =
  Alcotest.(check bool)
    "a glob of 100,000 segments" true
    (is_valid_glob
       (text_of (String.concat "/" (List.init 100_000 (fun _ -> "**")))));
  let stars = String.concat "/" (List.init 2_000 (fun _ -> "**")) ^ "/b" in
  let path = String.concat "/" (List.init 2_000 (fun _ -> "a")) in
  Alcotest.(check bool)
    "2,000 segments ** and 2,000 path segments" false
    (matches ~path:(text_of path) ~glob:(text_of stars));
  Alcotest.(check bool)
    "a star segment of 5,000 characters" true
    (matches
       ~path:(text_of (String.make 5_000 'a'))
       ~glob:(text_of (String.concat "*" (List.init 2_500 (fun _ -> "a")))))

let blanks_and_line_feeds_are_glob_characters () =
  List.iter
    (fun text ->
      Alcotest.(check bool)
        (String.escaped text) true
        (is_valid_glob (text_of text)))
    [ " a"; "a\t"; "a\nb/*"; "!x"; "a*b*c"; "..."; "**/" ]

let leading_dot_and_letter_case () =
  List.iter
    (fun (glob, path, expected) ->
      Alcotest.(check bool)
        (glob ^ " ~ " ^ path)
        expected
        (matches ~path:(text_of path) ~glob:(text_of glob)))
    [
      ("*.md", ".md", true);
      ("*", ".github", true);
      ("**", ".github/ci.yml", true);
      ("Docs/*", "docs/a.md", false);
      ("caf\xc3\xa9", "cafe\xcc\x81", false);
      ("*\xc3\xa9", "\xc3\xa9", true);
      ("a/**/b", "a/b", true);
      ("**/x/**", "a/x", false);
      ("docs/", "docs", false);
    ]

let seconds f =
  let best = ref infinity in
  for _ = 1 to 3 do
    let start = Unix.gettimeofday () in
    ignore (Sys.opaque_identity (f ()));
    best := Float.min !best (Unix.gettimeofday () -. start)
  done;
  !best

let grows_polynomially name make =
  let small = seconds (make 64) and large = seconds (make 256) in
  if large > 64. *. Float.max small 0.002 then
    Alcotest.failf "%s: %.4f s at n = 64 and %.4f s at n = 256" name small large

let star_segment n () =
  matches
    ~path:(text_of (String.make (4 * n) 'a'))
    ~glob:(text_of (String.concat "*" (List.init n (fun _ -> "a")) ^ "*b"))

let double_star_segments n () =
  matches
    ~path:(text_of (String.concat "/" (List.init (4 * n) (fun _ -> "a"))))
    ~glob:(text_of (String.concat "/" (List.init n (fun _ -> "**/a")) ^ "/b"))

(* @verifies files#match-globs@r1
   Fails when the time of Glob.matches on an adversarial star segment, or on
   many `**` glob segments, grows from n = 64 to n = 256 by more than a
   polynomial of degree 3 allows. *)
let matching_grows_polynomially () =
  grows_polynomially "*a*a*...*b" star_segment;
  grows_polynomially "**/a/**/a/.../b" double_star_segments

let vector_groups = [ glob_vectors; match_vectors ]

let tests =
  Vectors.tests "files" vector_groups
  @ [
      validation_of_globs_follows_the_production;
      match_follows_the_atom;
      segment_match_follows_the_atom;
      slash_is_double_star;
      Alcotest.test_case "a text that is no valid glob names its first bad part"
        `Quick glob_names_the_first_part_with_a_fault;
      glob_keeps_its_text_and_segments;
      Alcotest.test_case "long globs have results" `Quick
        long_globs_have_results;
      Alcotest.test_case "blanks and line feeds are glob characters" `Quick
        blanks_and_line_feeds_are_glob_characters;
      Alcotest.test_case "a leading dot is plain and letter case matters" `Quick
        leading_dot_and_letter_case;
      Alcotest.test_case "matching grows polynomially" `Quick
        matching_grows_polynomially;
    ]
