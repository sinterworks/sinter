(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_identifiers
module Gen = QCheck2.Gen

let set = Vectors.read "identifiers"
let str text = `String text

let property ?(count = 1000) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let one_of items = Gen.oneof_list items
let concat parts = String.concat "" parts

let chars alphabet =
  List.init (String.length alphabet) (fun i -> String.make 1 alphabet.[i])

let json_member name = function
  | `Assoc fields -> (
      match List.assoc_opt name fields with
      | Some value -> value
      | None -> Alcotest.failf "missing JSON member %S" name)
  | other ->
      Alcotest.failf "not a JSON object: %s" (Yojson.Basic.to_string other)

let json_string = function
  | `String text -> text
  | other ->
      Alcotest.failf "not a JSON string: %s" (Yojson.Basic.to_string other)

let names_of_json = function
  | `List items -> List.map json_string items
  | other ->
      Alcotest.failf "not a JSON array: %s" (Yojson.Basic.to_string other)

let text_of string =
  match Text.decode string with
  | Ok text -> text
  | Error _ -> Alcotest.failf "invalid UTF-8 in test input: %S" string

let optional name = function Some text -> [ (name, str text) ] | None -> []

let slug_values slug =
  ("slug", str slug)
  :: optional "custom-namespace" (Target.custom_namespace slug)

let optional_slug = function Some slug -> slug_values slug | None -> []

let kind_values = function
  | Some word -> [ ("kind-word", str (Kind_word.to_string word)) ]
  | None -> []

let target_values = function
  | Target.Internal { kind_word; slug; part_name; revision } ->
      kind_values kind_word @ optional_slug slug
      @ optional "part-name" part_name
      @ [ ("revision", str revision) ]
  | Target.External { kind_word; namespace_name; id; part_name } ->
      kind_values kind_word
      @ [ ("namespace-name", str namespace_name); ("id", str id) ]
      @ optional "part-name" part_name

let tag_values tag =
  let word = ("tag-word", str (Tag_word.to_string (Tag_line.tag_word tag))) in
  let kind name = ("tag-line-kind", str name) in
  let description text = ("inline-description", str text) in
  match tag with
  | Tag_line.Declaration { slug; part_name; revision; inline_description; _ } ->
      [ word; kind "declaration"; description inline_description ]
      @ slug_values slug
      @ optional "part-name" part_name
      @ optional "revision" revision
  | Tag_line.Citation { entries; inline_description; _ } ->
      [
        word;
        kind "citation";
        description inline_description;
        ( "entries",
          `List (List.map (fun entry -> `Assoc (target_values entry)) entries)
        );
      ]
  | Tag_line.Status_tag { inline_description; _ } ->
      [ word; kind "status tag"; description inline_description ]
  | Tag_line.Extern { kind_word; part_name; inline_description } ->
      [
        word;
        kind "directive";
        ("kind-word", str (Kind_word.to_string kind_word));
        ("part-name", str part_name);
        description inline_description;
      ]
  | Tag_line.Ack { slug; subject; hash_prefix } ->
      [ word; kind "directive" ]
      @ slug_values slug
      @ [ ("subject", str subject); ("hash-prefix", str hash_prefix) ]
  | Tag_line.Example { inline_description } ->
      [ word; kind "example tag"; description inline_description ]

let line_result_json = function
  | Tag_line.Not_a_tag_line ->
      `Assoc [ ("result", str "not a tag line"); ("values", `Assoc []) ]
  | Tag_line.Other_tag_word word ->
      `Assoc
        [
          ("result", str "other tag word");
          ("values", `Assoc [ ("tag-word", str word) ]);
        ]
  | Tag_line.Invalid word ->
      `Assoc
        [
          ("result", str "invalid");
          ("values", `Assoc [ ("tag-word", str (Tag_word.to_string word)) ]);
        ]
  | Tag_line.Valid tag ->
      `Assoc [ ("result", str "valid"); ("values", `Assoc (tag_values tag)) ]

let standard_binding =
  match Binding.make [ "gh"; "rfc" ] with
  | Ok binding -> binding
  | Error _ -> Alcotest.fail "the binding of the vectors is valid"

let line_inputs binding string =
  List.map
    (fun (input : Tag_line.input) -> line_result_json input.result)
    (Tag_line.read binding (text_of string))

let read_input (vector : Vectors.vector) =
  match Binding.make (names_of_json (json_member "binding" vector.input)) with
  | Ok binding -> (binding, json_string (json_member "text" vector.input))
  | Error _ -> Alcotest.fail "the binding of the vector is valid"

let give_binding (vector : Vectors.vector) =
  let result =
    match Binding.make (names_of_json vector.input) with
    | Ok _ -> "valid"
    | Error _ -> "invalid"
  in
  `Assoc [ ("result", str result); ("values", `Assoc []) ]

let give_line (vector : Vectors.vector) =
  let binding, text = read_input vector in
  match line_inputs binding text with
  | [ input ] -> input
  | inputs -> `Assoc [ ("inputs", `List inputs) ]

let give_continuation (vector : Vectors.vector) =
  let binding, text = read_input vector in
  `Assoc [ ("values", `Assoc [ ("inputs", `List (line_inputs binding text)) ]) ]

(* @verifies identifiers#{binding-vector@r1, validate-bindings@r1}
   Each vector supplies a candidate binding of `external-namespaces` and checks
   that `Binding.make` returns `Ok` when every element matches `namespace-name`
   and `Error` otherwise. *)
let binding_vectors =
  Vectors.group set ~name:"bindings" ~form:"#binding-vector@r1" give_binding

(* @verifies identifiers#{tag-line-vector@r1, give-line-results@r1}
   Each vector supplies a line that is not a tag line or carries a tag word
   other than a Sinter tag word and checks the line result and tag word. *)
let other_line_vectors =
  Vectors.group set ~name:"other-lines" ~form:"#tag-line-vector@r1" give_line

(* @verifies identifiers#{tag-line-vector@r1, give-line-results@r1}
   Each vector supplies a declaration line and checks the line result and
   extracted slug, part name, revision, and inline description. *)
let declaration_vectors =
  Vectors.group set ~name:"declarations" ~form:"#tag-line-vector@r1" give_line

(* @verifies identifiers#{tag-line-vector@r1, give-line-results@r1}
   Each vector supplies a citation line and checks the line result, citation
   entries in order, and inline description. *)
let citation_vectors =
  Vectors.group set ~name:"citations" ~form:"#tag-line-vector@r1" give_line

(* @verifies identifiers#{tag-line-vector@r1, give-line-results@r1}
   Each vector supplies a status tag line and checks the line result and
   inline description. *)
let status_tag_vectors =
  Vectors.group set ~name:"status-tags" ~form:"#tag-line-vector@r1" give_line

(* @verifies identifiers#{tag-line-vector@r1, give-line-results@r1}
   Each vector supplies an `@extern` or `@ack` directive line and checks the
   line result and extracted values. *)
let directive_vectors =
  Vectors.group set ~name:"directives" ~form:"#tag-line-vector@r1" give_line

(* @verifies identifiers#{tag-line-vector@r1, give-line-results@r1}
   Each vector supplies an `@example` line and checks the line result and
   inline description. *)
let example_vectors =
  Vectors.group set ~name:"examples" ~form:"#tag-line-vector@r1" give_line

(* @verifies identifiers#{continuation-line-vector@r1, give-line-results@r1}
   Each vector supplies a multi-line text starting with a tag line and checks
   which lines join a citation as continuation lines and which form separate
   line inputs. *)
let continuation_line_vectors =
  Vectors.group set ~name:"continuation-lines"
    ~form:"#continuation-line-vector@r1" give_continuation

let check_json name want have =
  if not (Vectors.equal_json want have) then
    Alcotest.failf "%s\n  want: %s\n  have: %s" name
      (Yojson.Basic.to_string want)
      (Yojson.Basic.to_string have)

let check_cases name read cases () =
  let failures =
    List.filter_map
      (fun (input, want) ->
        let want = `List want in
        match read input with
        | have when Vectors.equal_json want have -> None
        | have ->
            Some
              (Printf.sprintf "%s %S\n  want: %s\n  have: %s" name input
                 (Yojson.Basic.to_string want)
                 (Yojson.Basic.to_string have))
        | exception error ->
            Some
              (Printf.sprintf "%s %S raised %s" name input
                 (Printexc.to_string error)))
      cases
  in
  if failures <> [] then
    Alcotest.failf "%d of %d cases fail:\n%s" (List.length failures)
      (List.length cases)
      (String.concat "\n" failures)

let line_valid kind tag values =
  `Assoc
    [
      ("result", str "valid");
      ( "values",
        `Assoc (("tag-word", str tag) :: ("tag-line-kind", str kind) :: values)
      );
    ]

let line_invalid tag =
  `Assoc
    [ ("result", str "invalid"); ("values", `Assoc [ ("tag-word", str tag) ]) ]

let other tag =
  `Assoc
    [
      ("result", str "other tag word");
      ("values", `Assoc [ ("tag-word", str tag) ]);
    ]

let not_tag = `Assoc [ ("result", str "not a tag line"); ("values", `Assoc []) ]
let desc text = ("inline-description", str text)
let decl tag values = line_valid "declaration" tag values
let status tag text = line_valid "status tag" tag [ desc text ]
let example_tag text = line_valid "example tag" "@example" [ desc text ]

let cites ?(tag = "@cites") ?(text = "") entries =
  line_valid "citation" tag
    [
      desc text;
      ("entries", `List (List.map (fun entry -> `Assoc entry) entries));
    ]

let slug text = ("slug", str text)
let rev text = ("revision", str text)
let part text = ("part-name", str text)
let ns text = ("custom-namespace", str text)
let kind text = ("kind-word", str text)
let ext name id = [ ("namespace-name", str name); ("id", str id) ]

let ack slug_text subject hash =
  line_valid "directive" "@ack"
    (slug_values slug_text
    @ [ ("subject", str subject); ("hash-prefix", str hash) ])

let line_cases =
  [
    ("@cites  docs@r1", [ cites [ [ slug "docs"; rev "r1" ] ] ]);
    ("@req a@r1 ", [ decl "@req" [ slug "a"; rev "r1"; desc "" ] ]);
    ("@req a@r1 b  c ", [ decl "@req" [ slug "a"; rev "r1"; desc "b  c " ] ]);
    ("   ", [ not_tag ]);
    ("", []);
    ("\xef\xbb\xbf", []);
    ("\n@req a@r1", [ not_tag; decl "@req" [ slug "a"; rev "r1"; desc "" ] ]);
    ("\r\n@req a@r1", [ not_tag; decl "@req" [ slug "a"; rev "r1"; desc "" ] ]);
    ("x@req a@r1", [ not_tag ]);
    ("@req a.b_c-d@r1", [ decl "@req" [ slug "a.b_c-d"; rev "r1"; desc "" ] ]);
    ("@req a#b@r1", [ decl "@req" [ slug "a"; part "b"; rev "r1"; desc "" ] ]);
    ( "@req a/b#c.d@r1",
      [ decl "@req" [ slug "a/b"; ns "a"; part "c.d"; rev "r1"; desc "" ] ] );
    ("@decision a#b@r1", [ line_invalid "@decision" ]);
    ("@finding-class a#b@r1", [ other "@finding-class" ]);
    ("@atom a@r1", [ decl "@atom" [ slug "a"; rev "r1"; desc "" ] ]);
    ( "@atom a/b#c@r1 note",
      [ decl "@atom" [ slug "a/b"; ns "a"; part "c"; rev "r1"; desc "note" ] ]
    );
    ("@atom #c@r1", [ line_invalid "@atom" ]);
    ("@atom a", [ line_invalid "@atom" ]);
    ("@atom a@*", [ line_invalid "@atom" ]);
    ("@atom gh/42@r1", [ line_invalid "@atom" ]);
    ("@atom atom:a@r1", [ line_invalid "@atom" ]);
    ("@atom a[offsets]", [ line_invalid "@atom" ]);
    ("@schema a@r1", [ decl "@schema" [ slug "a"; rev "r1"; desc "" ] ]);
    ( "@schema a/b#c@r1 note",
      [ decl "@schema" [ slug "a/b"; ns "a"; part "c"; rev "r1"; desc "note" ] ]
    );
    ("@schema #c@r1", [ line_invalid "@schema" ]);
    ("@schema a", [ line_invalid "@schema" ]);
    ("@schema a@*", [ line_invalid "@schema" ]);
    ("@schema gh@r1", [ line_invalid "@schema" ]);
    ("@schema schema:a@r1", [ line_invalid "@schema" ]);
    ("@schema a[*]", [ line_invalid "@schema" ]);
    ( "@design a.b/c@r1",
      [ decl "@design" [ slug "a.b/c"; ns "a.b"; rev "r1"; desc "" ] ] );
    ("@spec a/b@r1", [ decl "@spec" [ slug "a/b"; ns "a"; rev "r1"; desc "" ] ]);
    ( "@spec a/b#c@r1",
      [ decl "@spec" [ slug "a/b"; ns "a"; part "c"; rev "r1"; desc "" ] ] );
    ("@term a/b", [ decl "@term" [ slug "a/b"; ns "a"; desc "" ] ]);
    ("@term a@r1 b", [ decl "@term" [ slug "a"; rev "r1"; desc "b" ] ]);
    ("@req a=r1", [ line_invalid "@req" ]);
    ("@req a@r1#x", [ line_invalid "@req" ]);
    ("@req a@r}1", [ line_invalid "@req" ]);
    ("@req a@r#1", [ line_invalid "@req" ]);
    ("@req a@@r1", [ line_invalid "@req" ]);
    ("@req a@r\"1", [ line_invalid "@req" ]);
    ("@req a@r\\1", [ line_invalid "@req" ]);
    ("@req a@r1\r", [ line_invalid "@req" ]);
    ("@req a@r1\r\n", [ decl "@req" [ slug "a"; rev "r1"; desc "" ] ]);
    ( "@req a@r1 \xef\xbb\xbf",
      [ decl "@req" [ slug "a"; rev "r1"; desc "\xef\xbb\xbf" ] ] );
    ("x\n\xef\xbb\xbf@req a@r1", [ not_tag; not_tag ]);
    ("@req_x a@r1", [ line_invalid "@req" ]);
    ("@cites@", [ line_invalid "@cites" ]);
    ("@", [ other "@" ]);
    ("@@req a@r1", [ other "@" ]);
    ("@REQ a@r1", [ other "@REQ" ]);
    ( "a\n@req a@r1\n\n@x",
      [
        not_tag;
        decl "@req" [ slug "a"; rev "r1"; desc "" ];
        not_tag;
        other "@x";
      ] );
    ("a\r\n@deprecated\r\n", [ not_tag; status "@deprecated" "" ]);
    ("@deferred", [ other "@deferred" ]);
    ("@rejected reason", [ other "@rejected" ]);
    ("@cites GH/42", [ line_invalid "@cites" ]);
    ("@cites x/gh/42@r1", [ cites [ [ slug "x/gh/42"; ns "x/gh"; rev "r1" ] ] ]);
    ("@cites req:gh/42", [ cites [ kind "req" :: ext "gh" "42" ] ]);
    ("@cites req:gh@r1", [ line_invalid "@cites" ]);
    ("@cites gh/42@r1", [ line_invalid "@cites" ]);
    ("@cites gh@r1/x", [ line_invalid "@cites" ]);
    ("@cites gh#x/y", [ line_invalid "@cites" ]);
    ("@cites catalog{size@r1}", [ line_invalid "@cites" ]);
    ("@cites gh/x", [ cites [ ext "gh" "x" ] ]);
    ("@cites gh/a\"b", [ line_invalid "@cites" ]);
    ("@cites gh/a\\b", [ line_invalid "@cites" ]);
    ("@cites gh/a^b", [ line_invalid "@cites" ]);
    ("@cites gh/42 x", [ cites ~text:"x" [ ext "gh" "42" ] ]);
    ( "@verifies gh/42#x",
      [ cites ~tag:"@verifies" [ ext "gh" "42" @ [ part "x" ] ] ] );
    ("@supersedes gh/42", [ cites ~tag:"@supersedes" [ ext "gh" "42" ] ]);
    ("@satisfies rfc/1", [ cites ~tag:"@satisfies" [ ext "rfc" "1" ] ]);
    ("@cites gh/42 gh/43", [ cites ~text:"gh/43" [ ext "gh" "42" ] ]);
    ( "@cites {#a@r1, gh/42#a}",
      [ cites [ [ part "a"; rev "r1" ]; ext "gh" "42" @ [ part "a" ] ] ] );
    ("@cites atom:gh/42", [ cites [ kind "atom" :: ext "gh" "42" ] ]);
    ( "@cites schema:rfc/8259#s",
      [ cites [ (kind "schema" :: ext "rfc" "8259") @ [ part "s" ] ] ] );
    ("@cites atom:gh@r1", [ line_invalid "@cites" ]);
    ("@cites schema:gh@r1", [ line_invalid "@cites" ]);
    ("@cites finding-class:gh/42", [ line_invalid "@cites" ]);
    ("@cites {#a@r1, #a@*}", [ line_invalid "@cites" ]);
    ("@cites {#a@r1, req:#a@r2}", [ line_invalid "@cites" ]);
    ("@cites {a@r1, a@r2}", [ line_invalid "@cites" ]);
    ("@cites { docs@r1 , }", [ cites [ [ slug "docs"; rev "r1" ] ] ]);
    ( "@cites {docs@r1}  desc",
      [ cites ~text:"desc" [ [ slug "docs"; rev "r1" ] ] ] );
    ( "@cites {docs@r1}\tdesc",
      [ cites ~text:"desc" [ [ slug "docs"; rev "r1" ] ] ] );
    ("@cites docs@r1 ,", [ cites ~text:"," [ [ slug "docs"; rev "r1" ] ] ]);
    ("@cites #{a@r1} x", [ cites ~text:"x" [ [ part "a"; rev "r1" ] ] ]);
    ( "@cites spec:a/b#{c@r1}",
      [ cites [ [ kind "spec"; slug "a/b"; ns "a"; part "c"; rev "r1" ] ] ] );
    ("@cites {a@r1},{b@r1}", [ line_invalid "@cites" ]);
    ("@cites a[x]", [ line_invalid "@cites" ]);
    ("@cites a[*]", [ line_invalid "@cites" ]);
    ("@verifies a[x]", [ line_invalid "@verifies" ]);
    ("@verifies a[*]", [ line_invalid "@verifies" ]);
    ("@verifies {a@r1, b@*}", [ line_invalid "@verifies" ]);
    ("@satisfies #a@*", [ line_invalid "@satisfies" ]);
    ("@refines #a@*", [ line_invalid "@refines" ]);
    ("@supersedes #a@*", [ line_invalid "@supersedes" ]);
    ("@cites atom:a@r1", [ cites [ [ kind "atom"; slug "a"; rev "r1" ] ] ]);
    ( "@cites decision:a@r1",
      [ cites [ [ kind "decision"; slug "a"; rev "r1" ] ] ] );
    ("@cites design:a@r1", [ cites [ [ kind "design"; slug "a"; rev "r1" ] ] ]);
    ("@cites schema:a@r1", [ cites [ [ kind "schema"; slug "a"; rev "r1" ] ] ]);
    ("@cites term:a@r1", [ cites [ [ kind "term"; slug "a"; rev "r1" ] ] ]);
    ("@cites finding-class:a@r1", [ line_invalid "@cites" ]);
    ("@cites req:0123456789abcdef0123456789abcdef", [ line_invalid "@cites" ]);
    ("@cites task:0123456789abcdef0123456789abcdef", [ line_invalid "@cites" ]);
    ( "@extern atom:x",
      [ line_valid "directive" "@extern" [ kind "atom"; part "x"; desc "" ] ] );
    ( "@extern schema:x",
      [ line_valid "directive" "@extern" [ kind "schema"; part "x"; desc "" ] ]
    );
    ("@extern finding-class:x", [ line_invalid "@extern" ]);
    ( "@extern decision:x",
      [
        line_valid "directive" "@extern" [ kind "decision"; part "x"; desc "" ];
      ] );
    ( "@extern term:a.b-c_d",
      [
        line_valid "directive" "@extern"
          [ kind "term"; part "a.b-c_d"; desc "" ];
      ] );
    ("@extern spec:gh/42", [ line_invalid "@extern" ]);
    ("@extern spec:#x", [ line_invalid "@extern" ]);
    ("@extern  ", [ line_invalid "@extern" ]);
    ("@ack a x 3f2a9c1g", [ line_invalid "@ack" ]);
    ("@ack a 3f2a9c1d", [ line_invalid "@ack" ]);
    ("@ack", [ line_invalid "@ack" ]);
    ("@ack   ", [ line_invalid "@ack" ]);
    ("@ack\ta\tx\t3f2a9c1d", [ ack "a" "x" "3f2a9c1d" ]);
    ("@ack acme/retired x 3f2a9c1d", [ ack "acme/retired" "x" "3f2a9c1d" ]);
    ("@ack sinter x 3f2a9c1d", [ ack "sinter" "x" "3f2a9c1d" ]);
    ("@ack sinter/retired x 3f2a9c1d", [ line_invalid "@ack" ]);
    ("@ack a/b/c x 3f2a9c1d", [ line_invalid "@ack" ]);
    ("@ack Retired x 3f2a9c1d", [ line_invalid "@ack" ]);
    ("@ack a x 0123456", [ line_invalid "@ack" ]);
    ("@deprecated  ", [ status "@deprecated" "" ]);
    ("@deferred  ", [ other "@deferred" ]);
    ("@deprecated:", [ line_invalid "@deprecated" ]);
    ("@example", [ example_tag "" ]);
    ("@example  ", [ example_tag "" ]);
    ("@example  A note.  ", [ example_tag "A note.  " ]);
    ("@example\tTabbed", [ example_tag "Tabbed" ]);
    ("@example:", [ line_invalid "@example" ]);
  ]

let continuation_cases =
  [
    ( "@cites {#a@r1,\n  #b@r1} desc",
      [ cites ~text:"desc" [ [ part "a"; rev "r1" ]; [ part "b"; rev "r1" ] ] ]
    );
    ( "@cites {#a@r1,\n#b@r1}\n@req c@r1",
      [
        cites [ [ part "a"; rev "r1" ]; [ part "b"; rev "r1" ] ];
        decl "@req" [ slug "c"; rev "r1"; desc "" ];
      ] );
    ("@extern {\nx}", [ line_invalid "@extern"; not_tag ]);
    ("@example {\nx}", [ example_tag "{"; not_tag ]);
    ( "@cites {docs@r1,\n@example text",
      [ line_invalid "@cites"; example_tag "text" ] );
    ("@cites\t{\n#a@r1}", [ cites [ [ part "a"; rev "r1" ] ] ]);
    ( "@cites {#a@r1,\n#b@r1}\nx",
      [ cites [ [ part "a"; rev "r1" ]; [ part "b"; rev "r1" ] ]; not_tag ] );
    ( "@cites {#a@r1, #b@r1\n}",
      [ cites [ [ part "a"; rev "r1" ]; [ part "b"; rev "r1" ] ] ] );
    ("@cites {\n\t\n#a@r1}", [ line_invalid "@cites"; not_tag; not_tag ]);
    ("@cites {\n#a@r1,\n#a@r2}", [ line_invalid "@cites" ]);
    ("@cites {\n{#a@r1}}", [ line_invalid "@cites" ]);
    ( "@req a@r1 desc\nmore",
      [ decl "@req" [ slug "a"; rev "r1"; desc "desc" ]; not_tag ] );
    ( "@cites {a@r1} desc\nmore",
      [ cites ~text:"desc" [ [ slug "a"; rev "r1" ] ]; not_tag ] );
    ( "@cites {a@r1} {\n#b@r1}",
      [ cites ~text:"{" [ [ slug "a"; rev "r1" ] ]; not_tag ] );
    ("@ack slug subj\n3f2a9c1d", [ line_invalid "@ack"; not_tag ]);
    ("@ack slug\n3f2a9c1d", [ line_invalid "@ack"; not_tag ]);
    ("@deprecated desc\nmore", [ status "@deprecated" "desc"; not_tag ]);
    ( "@extern spec:part desc\nmore",
      [
        line_valid "directive" "@extern"
          [ kind "spec"; part "part"; desc "desc" ];
        not_tag;
      ] );
  ]

let line_ranges_of_continued_citations () =
  let ranges string =
    List.map
      (fun (input : Tag_line.input) -> (input.first_line, input.last_line))
      (Tag_line.read standard_binding (text_of string))
  in
  Alcotest.(check (list (pair int int)))
    "a citation over three lines, then a line"
    [ (1, 3); (4, 4) ]
    (ranges "@cites {#a@r1,\n#b@r1,\n}\nx");
  Alcotest.(check (list (pair int int)))
    "a citation that no line closes keeps its continuation lines"
    [ (1, 2) ]
    (ranges "@cites {#a@r1,\n#b@r1");
  Alcotest.(check (list (pair int int)))
    "a blank line ends the citation"
    [ (1, 1); (2, 2); (3, 3) ]
    (ranges "@cites {\n\n#a@r1}");
  Alcotest.(check (list (pair int int)))
    "the lines after a byte order mark"
    [ (1, 2); (3, 3) ]
    (ranges "\xef\xbb\xbf@cites {\n#a@r1}\n@req b@r1")

let line_examples =
  check_cases "the text"
    (fun string -> `List (line_inputs standard_binding string))
    line_cases

let continuation_examples =
  check_cases "the text"
    (fun string -> `List (line_inputs standard_binding string))
    continuation_cases

(* @verifies identifiers#validate-bindings@r1
   `Binding.make` accepts valid `namespace-name` elements in any order
   (including `sinter`) and rejects malformed names. The test also checks the
   `Binding.mli` promises on repeated names, membership, and sorted names. *)
let binding_operations () =
  Alcotest.(check (list string))
    "empty binding has no names" []
    (Binding.names Binding.empty);
  Alcotest.(check bool)
    "empty binding holds nothing" false
    (Binding.mem Binding.empty "gh");
  (match Binding.make [ "rfc"; "gh"; "sinter" ] with
  | Ok b ->
      Alcotest.(check (list string))
        "names are sorted in code point order" [ "gh"; "rfc"; "sinter" ]
        (Binding.names b);
      Alcotest.(check bool) "gh is present" true (Binding.mem b "gh");
      Alcotest.(check bool) "sinter is present" true (Binding.mem b "sinter");
      Alcotest.(check bool) "jira is absent" false (Binding.mem b "jira")
  | Error _ -> Alcotest.fail "valid binding rejected");
  (match Binding.make [ "gh"; "GH" ] with
  | Error (Binding.Malformed_namespace_name "GH") -> ()
  | _ -> Alcotest.fail "expected Malformed_namespace_name for GH");
  match Binding.make [ "gh"; "rfc"; "gh" ] with
  | Error (Binding.Repeated_namespace_name "gh") -> ()
  | _ -> Alcotest.fail "expected Repeated_namespace_name for gh"

let one_binding_reads_each_text () =
  let jira =
    match Binding.make [ "jira" ] with
    | Ok binding -> binding
    | Error _ -> Alcotest.fail "the binding is valid"
  in
  let check name binding string want =
    check_json name (`List want) (`List (line_inputs binding string))
  in
  check "gh/42 is external under the standard binding" standard_binding
    "@cites gh/42"
    [ cites [ ext "gh" "42" ] ];
  check "gh/42 is invalid under the empty binding" Binding.empty "@cites gh/42"
    [ line_invalid "@cites" ];
  check "gh/42@r1 is a slug under the empty binding" Binding.empty
    "@cites gh/42@r1"
    [ cites [ [ slug "gh/42"; ns "gh"; rev "r1" ] ] ];
  check "gh/42@r1 is a slug under another binding" jira "@cites gh/42@r1"
    [ cites [ [ slug "gh/42"; ns "gh"; rev "r1" ] ] ];
  check "jira/PROJ-1 is external under its binding" jira "@cites jira/PROJ-1"
    [ cites [ ext "jira" "PROJ-1" ] ];
  (match Binding.make [ "a"; "b" ] with
  | Error _ -> Alcotest.fail "the binding is valid"
  | Ok two ->
      check "two external ids that differ only in their namespace" two
        "@cites {a/1, b/1}"
        [ cites [ ext "a" "1"; ext "b" "1" ] ]);
  (match Binding.make [ "x" ] with
  | Error _ -> Alcotest.fail "the binding is valid"
  | Ok wide ->
      check "an id of every printable character that id-text allows" wide
        "@cites x/!$%&'()*+-.09:;<>?AZ_`az|~"
        [ cites [ ext "x" "!$%&'()*+-.09:;<>?AZ_`az|~" ] ];
      check "an external id with a double quote is invalid" wide "@cites x/a\"b"
        [ line_invalid "@cites" ];
      check "an external id with a backslash is invalid" wide "@cites x/a\\b"
        [ line_invalid "@cites" ];
      check "an external id with a caret is invalid" wide "@cites x/a^b"
        [ line_invalid "@cites" ]);
  check "@design gh@r1 is valid under the empty binding" Binding.empty
    "@design gh@r1"
    [ decl "@design" [ slug "gh"; rev "r1"; desc "" ] ]

let words () =
  Alcotest.(check (list string))
    "the kind words"
    [ "atom"; "decision"; "design"; "req"; "schema"; "spec"; "term" ]
    (List.sort String.compare (List.map Kind_word.to_string Kind_word.all));
  Alcotest.(check (list string))
    "the Sinter tag words"
    (List.sort String.compare
       [
         "@atom";
         "@decision";
         "@design";
         "@req";
         "@schema";
         "@spec";
         "@term";
         "@cites";
         "@refines";
         "@satisfies";
         "@supersedes";
         "@verifies";
         "@deprecated";
         "@ack";
         "@extern";
         "@example";
       ])
    (List.sort String.compare (List.map Tag_word.to_string Tag_word.all));
  List.iter
    (fun word ->
      Alcotest.(check bool)
        (Kind_word.to_string word) true
        (Kind_word.of_string (Kind_word.to_string word) = Some word))
    Kind_word.all;
  List.iter
    (fun word ->
      Alcotest.(check bool)
        (Tag_word.to_string word) true
        (Tag_word.of_string (Tag_word.to_string word) = Some word))
    Tag_word.all;
  List.iter
    (fun text ->
      Alcotest.(check bool) text true (Kind_word.of_string text = None))
    [ "Req"; "req "; ""; "plan"; "reqs"; ":req"; "finding-class" ];
  List.iter
    (fun text ->
      Alcotest.(check bool) text true (Tag_word.of_string text = None))
    [
      "@Req";
      "req";
      "@";
      "";
      "@reqs";
      "@req ";
      "@finding-class";
      "@deferred";
      "@rejected";
      "@Example";
    ]

let custom_namespaces () =
  Alcotest.(check (list (option string)))
    "the custom namespaces"
    [ None; Some "billing"; Some "a/b"; None ]
    (List.map Target.custom_namespace
       [ "catalog"; "billing/auth"; "a/b/c"; "" ])

let large_texts_are_read () =
  let entries = List.init 20000 (fun index -> Printf.sprintf "#p%d@r1" index) in
  let citation = "@cites {" ^ String.concat ",\n" entries ^ "}" in
  (match Tag_line.read standard_binding (text_of citation) with
  | [
   {
     result = Tag_line.Valid (Tag_line.Citation { entries = read; _ });
     first_line;
     last_line;
   };
  ] ->
      Alcotest.(check int) "the entries" 20000 (List.length read);
      Alcotest.(check (pair int int))
        "the lines" (1, 20000) (first_line, last_line)
  | _ -> Alcotest.fail "one valid citation");
  let long = "@req a@r1 " ^ String.make 1_000_000 'x' in
  Alcotest.(check int)
    "one input for a long line" 1
    (List.length (Tag_line.read standard_binding (text_of long)));
  let lines = String.concat "\n" (List.init 50000 (fun _ -> "@cites {")) in
  Alcotest.(check int)
    "one input for each line that opens a list" 50000
    (List.length (Tag_line.read standard_binding (text_of lines)))

let non_ascii_lines_grow_linearly () =
  let make n =
    text_of
      ("\xef\xbb\xbf"
      ^ String.concat "\n"
          (List.init n (fun _ -> "@req a@r1 \xc3\xa9\xf0\x9f\x98\x80")))
  in
  Counted_work.check_growth ~margin:1.5 ~sizes:(1_000, 4_000) ~input:make
    (fun text -> Tag_line.read standard_binding text);
  Time_growth.check ~bound:10. ~size:2_000 ~input:make (fun text ->
      Tag_line.read standard_binding text)

let word_gen alphabet size =
  Gen.map concat (Gen.list_size size (one_of (chars alphabet)))

let alnum_run = word_gen "abcxyzABZ0189" (Gen.int_range 1 2)

let segment_gen =
  Gen.map2
    (fun first rest -> concat (first :: rest))
    alnum_run
    (Gen.list_size (Gen.int_range 0 2)
       (Gen.map2 ( ^ ) (one_of [ "-"; "_"; "." ]) alnum_run))

let unique_segment index =
  Gen.map (fun segment -> Printf.sprintf "%s-n%d" segment index) segment_gen

let slug_gen index =
  Gen.map2
    (fun path last -> String.concat "/" (path @ [ last ]))
    (Gen.list_size (Gen.int_range 0 2) segment_gen)
    (unique_segment index)

let label_gen =
  word_gen "!$%&'()+-.0123456789:;<>?ABZ^_`az|~" (Gen.int_range 1 4)

let gap_gen = one_of [ " "; "\t"; "  "; " \t" ]
let indent_gen = one_of [ ""; ""; " "; "\t"; "   " ]

let description_gen =
  Gen.oneof
    [
      Gen.return "";
      Gen.map2 ( ^ )
        (one_of [ "x"; "@"; "{"; "}"; "\xc3\xa9"; "#"; "="; "\xc2\xa0"; "," ])
        (Gen.map concat
           (Gen.list_size (Gen.int_range 0 5)
              (one_of [ "a"; " "; "\t"; "{"; "@b"; "\xe2\x80\xa8"; ","; "}" ])));
    ]

let ending_gen description =
  if description = "" then one_of [ ""; " "; "\t " ]
  else Gen.map (fun gap -> gap ^ description) gap_gen

let valid_line kind word values =
  `Assoc
    [
      ("result", str "valid");
      ( "values",
        `Assoc (("tag-word", str word) :: ("tag-line-kind", str kind) :: values)
      );
    ]

let declaration_gen =
  let open Gen in
  let* word =
    one_of
      [ "@atom"; "@decision"; "@design"; "@req"; "@schema"; "@spec"; "@term" ]
  in
  let* indent = indent_gen and* gap = gap_gen and* slug = slug_gen 1 in
  let* part = unique_segment 2 and* label = label_gen and* shape = bool in
  let* with_revision = bool in
  let* description = description_gen in
  let* ending = ending_gen description in
  let name, name_values =
    match word with
    | ("@atom" | "@req" | "@schema" | "@spec" | "@term") when not shape ->
        (slug ^ "#" ^ part, slug_values slug @ [ ("part-name", str part) ])
    | _ -> (slug, slug_values slug)
  in
  let revision =
    if word = "@term" && not with_revision then None else Some label
  in
  let target =
    match revision with Some label -> name ^ "@" ^ label | None -> name
  in
  let values =
    name_values
    @ (match revision with
      | Some label -> [ ("revision", str label) ]
      | None -> [])
    @ [ desc description ]
  in
  return
    ( indent ^ word ^ gap ^ target ^ ending,
      [ valid_line "declaration" word values ] )

let kind_gen =
  one_of
    [
      None;
      Some "atom";
      Some "decision";
      Some "design";
      Some "req";
      Some "schema";
      Some "spec";
      Some "term";
    ]

let kind_prefix = function Some word -> word ^ ":" | None -> ""

let kind_text_values = function
  | Some word -> [ ("kind-word", str word) ]
  | None -> []

let revision_gen star =
  if star then Gen.oneof [ label_gen; Gen.return "*" ] else label_gen

let list_space_gen = one_of [ ""; ""; " "; "\t"; "\n"; "\n  "; " \n\t" ]

let single_gen ~star index =
  let open Gen in
  let* kind = kind_gen
  and* slug = slug_gen index
  and* part = unique_segment index
  and* revision = revision_gen star in
  let* form = int_range 0 3 in
  let* external_part = bool in
  let with_kind name values =
    ( kind_prefix kind ^ name ^ "@" ^ revision,
      kind_text_values kind @ values @ [ ("revision", str revision) ] )
  in
  return
    (match form with
    | 0 -> with_kind slug (slug_values slug)
    | 1 ->
        with_kind
          (slug ^ "#" ^ part)
          (slug_values slug @ [ ("part-name", str part) ])
    | 2 -> with_kind ("#" ^ part) [ ("part-name", str part) ]
    | _ ->
        let id = string_of_int (index + 1) in
        let suffix, part_values =
          if external_part then ("#" ^ part, [ ("part-name", str part) ])
          else ("", [])
        in
        ( kind_prefix kind ^ "gh/" ^ id ^ suffix,
          kind_text_values kind
          @ [ ("namespace-name", str "gh"); ("id", str id) ]
          @ part_values ))

let scoped_gen ~star index =
  let open Gen in
  let* kind = kind_gen and* slug = slug_gen index and* with_slug = bool in
  let* count = int_range 1 3
  and* trailing = bool
  and* spaces = list_size (int_range 8 8) list_space_gen in
  let space k = List.nth spaces k in
  let* parts =
    flatten_list
      (List.init count (fun k ->
           let* part = unique_segment (1000 + (index * 10) + k) in
           let* revision = revision_gen star in
           return
             ( part ^ "@" ^ revision,
               [ ("part-name", str part); ("revision", str revision) ] )))
  in
  let head = kind_prefix kind ^ if with_slug then slug else "" in
  let prefix =
    kind_text_values kind @ if with_slug then slug_values slug else []
  in
  let body = String.concat (space 1 ^ "," ^ space 2) (List.map fst parts) in
  return
    ( head ^ "#{" ^ space 0 ^ body
      ^ (if trailing then space 3 ^ "," else "")
      ^ space 4 ^ "}",
      List.map (fun (_, values) -> prefix @ values) parts )

let element_gen ~star index =
  Gen.oneof
    [
      Gen.map
        (fun (text, values) -> (text, [ values ]))
        (single_gen ~star index);
      scoped_gen ~star index;
    ]

let citation_gen =
  let open Gen in
  let* word =
    one_of [ "@cites"; "@verifies"; "@refines"; "@satisfies"; "@supersedes" ]
  in
  let star = String.equal word "@cites" in
  let* indent = indent_gen and* gap = gap_gen and* shape = int_range 0 2 in
  let* count = int_range 1 4 and* trailing = bool in
  let* spaces = list_size (int_range 8 8) list_space_gen in
  let space k = List.nth spaces k in
  let* description = description_gen in
  let* ending = ending_gen description in
  let* target, entries =
    match shape with
    | 0 -> map (fun (text, values) -> (text, [ values ])) (single_gen ~star 0)
    | 1 -> scoped_gen ~star 0
    | _ ->
        let* elements =
          flatten_list (List.init count (fun k -> element_gen ~star k))
        in
        return
          ( "{" ^ space 0
            ^ String.concat (space 1 ^ "," ^ space 2) (List.map fst elements)
            ^ (if trailing then space 3 ^ "," else "")
            ^ space 4 ^ "}",
            List.concat_map snd elements )
  in
  return
    ( indent ^ word ^ gap ^ target ^ ending,
      [
        valid_line "citation" word
          [
            desc description;
            ("entries", `List (List.map (fun values -> `Assoc values) entries));
          ];
      ] )

let print_case (text, want) =
  Printf.sprintf "%S\nwant: %s" text (Yojson.Basic.to_string (`List want))

let same read (text, want) =
  let have = read text in
  Vectors.equal_json (`List want) have
  ||
  (Printf.eprintf "have: %s\n" (Yojson.Basic.to_string have);
   false)

let read_lines text = `List (line_inputs standard_binding text)

(* @verifies identifiers#give-line-results@r1
   Each generated declaration gives the result valid and the exact values of
   its match with no extra values. *)
let declarations_give_their_values =
  property ~count:500
    ~name:"a declaration made from the grammar gives its values"
    ~print:print_case declaration_gen (same read_lines)

(* @verifies identifiers#give-line-results@r1
   Each generated citation gives the result valid and the exact per-entry value
   lists of its citation entries with no extra values. *)
let citations_give_their_values =
  property ~count:500
    ~name:"a citation made from the grammar gives the values of each entry"
    ~print:print_case citation_gen (same read_lines)

let line_token_gen =
  one_of
    [
      "@req";
      "@atom";
      "@schema";
      "@cites";
      "@ack";
      "@term";
      "@supersedes";
      "@extern";
      "@deprecated";
      "@example";
      "@deferred";
      "@rejected";
      "@finding-class";
      "@";
      "@x-1";
      " ";
      "\t";
      "\n";
      "\n";
      "\r\n";
      "\r";
      "{";
      "}";
      ",";
      "#";
      "=";
      "r1";
      "a";
      "gh/42";
      ":";
      "req:";
      "atom:";
      "schema:";
      "sinter/";
      "acme/";
      "\"";
      "\\";
      "^";
      "\xc2\xa0";
      "\xef\xbb\xbf";
      "3f2a9c1d";
      "/";
      "*";
      "\xe2\x80\xa8";
      "\x00";
    ]

let any_character_gen =
  Gen.map
    (fun code ->
      let buffer = Buffer.create 4 in
      Buffer.add_utf_8_uchar buffer (Uchar.of_int code);
      Buffer.contents buffer)
    (Gen.oneof
       [
         Gen.int_range 0 0x7F;
         Gen.int_range 0x80 0xD7FF;
         Gen.int_range 0xE000 0x10FFFF;
       ])

let line_text_gen =
  Gen.map concat
    (Gen.list_size (Gen.int_range 0 24)
       (Gen.oneof [ line_token_gen; line_token_gen; any_character_gen ]))

let is_citation_word word =
  List.mem word Tag_word.[ Cites; Refines; Satisfies; Supersedes; Verifies ]

let tag_word_of line =
  let length = String.length line in
  let rec skip index =
    if index < length && (line.[index] = ' ' || line.[index] = '\t') then
      skip (index + 1)
    else index
  in
  let start = skip 0 in
  if start >= length || line.[start] <> '@' then None
  else
    let rec stop index =
      if
        index < length
        &&
        match line.[index] with
        | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' -> true
        | _ -> false
      then stop (index + 1)
      else index
    in
    Some (String.sub line start (stop (start + 1) - start))

let rec substring text part from =
  if String.length part = 0 then true
  else if from + String.length part > String.length text then false
  else
    String.equal (String.sub text from (String.length part)) part
    || substring text part (from + 1)

let tag_texts = function
  | Tag_line.Declaration { slug; part_name; revision; inline_description; _ } ->
      slug :: inline_description
      :: (Option.to_list part_name @ Option.to_list revision)
  | Tag_line.Citation { entries; inline_description; _ } ->
      inline_description
      :: List.concat_map
           (function
             | Target.Internal { slug; part_name; revision; _ } ->
                 revision :: (Option.to_list slug @ Option.to_list part_name)
             | Target.External { namespace_name; id; part_name; _ } ->
                 namespace_name :: id :: Option.to_list part_name)
           entries
  | Tag_line.Status_tag { inline_description; _ } -> [ inline_description ]
  | Tag_line.Extern { part_name; inline_description; _ } ->
      [ part_name; inline_description ]
  | Tag_line.Ack { slug; subject; hash_prefix } ->
      [ slug; subject; hash_prefix ]
  | Tag_line.Example { inline_description } -> [ inline_description ]

let line_invariants string =
  let text = text_of string in
  let lines = Lines.of_text text in
  let indexed = Text.Indexed.of_text text in
  let line_text number =
    match Lines.line lines number with
    | Some slice -> (
        match Text.Indexed.sub indexed slice with
        | Some line -> Text.encode line
        | None -> "")
    | None -> ""
  in
  List.for_all
    (fun binding ->
      let inputs = Tag_line.read binding text in
      let rec covers next = function
        | [] -> next = Lines.count lines + 1
        | (input : Tag_line.input) :: rest ->
            input.first_line = next
            && input.last_line >= input.first_line
            && covers (input.last_line + 1) rest
      in
      covers 1 inputs
      && List.for_all
           (fun (input : Tag_line.input) ->
             let word = tag_word_of (line_text input.first_line) in
             let several = input.last_line > input.first_line in
             match (input.result, word) with
             | Tag_line.Not_a_tag_line, None -> not several
             | Tag_line.Other_tag_word have, Some want ->
                 String.equal have want
                 && Tag_word.of_string want = None
                 && not several
             | Tag_line.Invalid have, Some want ->
                 String.equal (Tag_word.to_string have) want
                 && ((not several) || is_citation_word have)
             | Tag_line.Valid tag, Some want ->
                 let have = Tag_line.tag_word tag in
                 String.equal (Tag_word.to_string have) want
                 && ((not several) || is_citation_word have)
                 && List.for_all
                      (fun part -> substring string part 0)
                      (tag_texts tag)
             | _ -> false)
           inputs)
    [ standard_binding; Binding.empty ]

let corrupted source =
  Gen.(
    source >>= fun (text, _) ->
    triple
      (int_bound (String.length text))
      (int_range 0 2)
      (one_of
         [
           "{";
           "}";
           ",";
           " ";
           "\n";
           "@";
           "=";
           "#";
           "\"";
           "\\";
           "*";
           "\xc3\xa9";
           ":";
         ])
    >|= fun (at, how, piece) ->
    let before = String.sub text 0 at in
    let after = String.sub text at (String.length text - at) in
    let rest =
      if after = "" then "" else String.sub after 1 (String.length after - 1)
    in
    let damaged =
      match how with
      | 0 -> before ^ piece ^ after
      | 1 -> before ^ rest
      | _ -> before ^ piece ^ rest
    in
    if String.is_valid_utf_8 damaged then damaged else text)

(* @verifies identifiers#give-line-results@r1
   Every line of a text belongs to exactly one input, continuation lines get no
   result of their own, and every tag line gives its exact tag word. *)
let lines_make_one_input_each =
  property ~count:2000
    ~name:
      "the inputs of a text cover its lines in order, and each gives the \
       result of its tag word"
    ~print:(Printf.sprintf "%S") line_text_gen line_invariants

let damaged_tag_lines_keep_the_invariants =
  property ~count:2000
    ~name:
      "a damaged declaration or citation still gives one input for each line \
       or citation"
    ~print:(Printf.sprintf "%S")
    (Gen.oneof [ corrupted declaration_gen; corrupted citation_gen ])
    line_invariants

let binding_name_gen =
  one_of
    [
      "gh";
      "rfc";
      "sinter";
      "a";
      "z0-9z";
      "my-tracker";
      "GH";
      "my--tracker";
      "9ns";
      "a-";
      "-a";
      "a_b";
      "a/b";
      "";
      "\xc3\xa9";
    ]

(* @verifies identifiers#validate-bindings@r1
   `Binding.make` rejects every list that holds a name failing
   `namespace-name`, and accepts every distinct list of valid namespace names;
   for repeated names it enforces the `Binding.mli` promise. *)
let binding_validation_property =
  property ~count:1000
    ~name:"Binding.make agrees with namespace-name and uniqueness"
    ~print:(fun names -> "[" ^ String.concat ", " names ^ "]")
    (Gen.list_size (Gen.int_range 0 6) binding_name_gen)
    (fun names ->
      let all_valid = List.for_all Slug_form.is_namespace_name names in
      let distinct =
        List.length (List.sort_uniq String.compare names) = List.length names
      in
      match Binding.make names with
      | Ok binding ->
          all_valid && distinct
          && List.for_all (Binding.mem binding) names
          && Binding.names binding = List.sort String.compare names
      | Error (Binding.Malformed_namespace_name bad) ->
          (not (Slug_form.is_namespace_name bad)) && List.mem bad names
      | Error (Binding.Repeated_namespace_name dup) ->
          List.length (List.filter (String.equal dup) names) >= 2)

let vector_groups =
  [
    binding_vectors;
    other_line_vectors;
    declaration_vectors;
    citation_vectors;
    status_tag_vectors;
    directive_vectors;
    example_vectors;
    continuation_line_vectors;
  ]

let tests =
  Vectors.tests "identifiers" vector_groups
  @ [
      Alcotest.test_case "binding operations" `Quick binding_operations;
      Alcotest.test_case "each tag line gives its result and its values" `Quick
        line_examples;
      Alcotest.test_case "continuation lines join a citation only" `Quick
        continuation_examples;
      Alcotest.test_case "a continued citation spans its lines" `Quick
        line_ranges_of_continued_citations;
      Alcotest.test_case "the binding decides which targets are external" `Quick
        one_binding_reads_each_text;
      Alcotest.test_case "the kind words and the Sinter tag words" `Quick words;
      Alcotest.test_case "the custom namespace of a slug" `Quick
        custom_namespaces;
      Alcotest.test_case "large texts are read" `Quick large_texts_are_read;
      Alcotest.test_case "reading non-ASCII multi-line text grows linearly"
        `Quick non_ascii_lines_grow_linearly;
      declarations_give_their_values;
      citations_give_their_values;
      lines_make_one_input_each;
      damaged_tag_lines_keep_the_invariants;
      binding_validation_property;
    ]
