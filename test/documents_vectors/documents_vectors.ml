(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module J = Sinter_json
module Path = Sinter_paths.Path
module Cp = Sinter_documents_extract.Code_parse
module Fr = Sinter_documents_extract.File_readers
module Fe = Sinter_documents_extract.File_extraction
module Tree = Sinter_documents.Tree

type group = Markdown | Code

exception Bad of string

let bad fmt = Printf.ksprintf (fun message -> raise (Bad message)) fmt

let text_of bytes =
  match Text.decode bytes with
  | Ok text -> text
  | Error _ -> bad "a text of the runner is not valid UTF-8"

let str bytes = J.string (text_of bytes)

let int k =
  match J.integer k with Some v -> v | None -> bad "%d is no JSON integer" k

let obj members =
  match J.object_ (List.map (fun (k, v) -> (text_of k, v)) members) with
  | Some v -> v
  | None -> bad "an object of the runner has one key twice"

let position (p : Lines.position) =
  obj [ ("line", int p.line); ("column", int p.column) ]

let slice (s : Text.slice) = obj [ ("from", int s.from); ("to", int s.to_) ]
let slices list = J.array (List.map slice list)
let path_json path = J.string (Path.to_text path)

let member key = function
  | J.Object members -> (
      match
        List.find_opt (fun (k, _) -> String.equal (Text.encode k) key) members
      with
      | Some (_, v) -> Some v
      | None -> None)
  | _ -> bad "the value that holds %s is not an object" key

let need key value =
  match member key value with Some v -> v | None -> bad "no member %s" key

let elements = function J.Array l -> l | _ -> bad "a value is not an array"
let to_bytes = function J.String t -> Text.encode t | _ -> bad "not a string"
let to_text = function J.String t -> t | _ -> bad "not a string"
let to_int = function J.Integer k -> k | _ -> bad "not an integer"
let strings value = List.map to_bytes (elements value)

let path_of_text text =
  match Path.of_text text with Ok p -> p | Error _ -> bad "an invalid path"

let content = function
  | J.String t -> Text.encode t
  | value -> (
      match J.Hex_bytes.decode (to_text (need "hex" value)) with
      | Some bytes -> bytes
      | None -> bad "a hex content is not hex text")

let slice_of value =
  { Text.from = to_int (need "from" value); to_ = to_int (need "to" value) }

let piece value =
  match (member "text" value, member "placeholder" value) with
  | Some t, None -> Cp.Text_piece (to_text t)
  | None, Some t -> Cp.Placeholder (to_text t)
  | _ -> bad "a name piece has not exactly one of text and placeholder"

let name_path value =
  List.map (fun own -> List.map piece (elements own)) (elements value)

let nodes_of list =
  let comments = ref [] in
  let definitions : Cp.definition_node list ref = ref [] in
  let decorations : Cp.decoration_node list ref = ref [] in
  let tests = ref [] in
  List.iteri
    (fun node_order node ->
      let slice = slice_of (need "slice" node) in
      (match member "comment" node with
      | Some (J.String t) ->
          let tagged =
            match Text.encode t with
            | "tagged" -> true
            | "untagged" -> false
            | other -> bad "a comment member %S" other
          in
          comments := { Cp.node_order; slice; tagged } :: !comments
      | Some _ -> bad "a comment member is not a string"
      | None -> ());
      (match member "definition" node with
      | Some (J.Boolean true) ->
          definitions :=
            ({ node_order; slice } : Cp.definition_node) :: !definitions
      | Some _ -> bad "a definition member is not true"
      | None -> ());
      (match member "decoration" node with
      | Some (J.Boolean true) ->
          decorations :=
            ({ node_order; slice } : Cp.decoration_node) :: !decorations
      | Some _ -> bad "a decoration member is not true"
      | None -> ());
      match member "test" node with
      | Some names ->
          let kind =
            match member "test-kind" node with
            | None -> Cp.Test_case
            | Some k -> (
                match to_bytes k with
                | "test case" -> Cp.Test_case
                | "test suite" -> Cp.Test_suite
                | other -> bad "a test kind %S" other)
          in
          tests :=
            { Cp.node_order; slice; kind; name_path = name_path names }
            :: !tests
      | None -> ())
    list;
  {
    Cp.comments = List.rev !comments;
    definitions = List.rev !definitions;
    decorations = List.rev !decorations;
    tests = List.rev !tests;
  }

let outcome_of value =
  match to_bytes (need "result" value) with
  | "no grammar" -> Cp.No_grammar
  | "parse failure" -> Cp.Parse_failure
  | "parsed" -> Cp.Parsed (nodes_of (elements (need "nodes" value)))
  | other -> bad "a parse result %S" other

let reader_exn pack =
  let sigils =
    {
      Cp.line = strings (need "line" pack);
      block =
        List.map
          (fun pair ->
            match strings pair with
            | [ o; c ] -> (o, c)
            | _ -> bad "a block pair is not two strings")
          (elements (need "block" pack));
      inner = strings (need "inner" pack);
    }
  in
  let parses =
    match need "parses" pack with
    | J.Object members ->
        List.map (fun (k, v) -> (Text.encode k, outcome_of v)) members
    | _ -> bad "parses is not an object"
  in
  let parse path _indexed =
    let key = Text.encode (Path.to_text path) in
    match List.assoc_opt key parses with
    | Some outcome -> outcome
    | None -> failwith ("the pack has no parse for " ^ key)
  in
  Cp.make_reader ~sigils
    ~foreign_tag_words:(strings (need "foreign-tags" pack))
    ~parse

let guard f =
  match f () with v -> Ok v | exception Bad message -> Error message

let reader pack = guard (fun () -> reader_exn pack)

let files_exn input =
  match need "files" input with
  | J.Object members ->
      List.map (fun (k, v) -> (path_of_text k, content v)) members
  | _ -> bad "files is not an object"

let files input = guard (fun () -> files_exn input)

let pairs_exn group input =
  List.map
    (fun pair ->
      match (group, pair) with
      | Markdown, J.Array _ -> (Fr.Markdown, List.map to_text (elements pair))
      | Code, J.Object _ ->
          let paths = List.map to_text (elements (need "paths" pair)) in
          let reader =
            match need "reader" pair with
            | J.String t when String.equal (Text.encode t) "markdown" ->
                Fr.Markdown
            | J.Object _ as pack -> Fr.Pack (reader_exn pack)
            | _ -> bad "a reader is neither markdown nor a pack"
          in
          (reader, paths)
      | _ -> bad "a pair of file-readers does not follow its group")
    (elements (need "file-readers" input))

let kind_text = function
  | Sinter_ontology.Citation.Cites -> "cites"
  | Satisfies -> "satisfies"
  | Verifies -> "verifies"
  | Refines -> "refines"
  | Supersedes -> "supersedes"

let source_json = function
  | Tree.Source_item k -> obj [ ("item", int k) ]
  | Source_example { of_item; index } ->
      obj [ ("example", int index); ("of", int of_item) ]
  | Source_test k -> obj [ ("test", int k) ]
  | Source_site k -> obj [ ("site", int k) ]

let cited_json = function
  | Tree.Cited_item k -> obj [ ("item", int k) ]
  | Cited_external t -> obj [ ("external", J.string t) ]

let optional key f = function None -> [] | Some v -> [ (key, f v) ]

let finding ?(lines = fun _ -> None) parts =
  let module Fp = Sinter_findings.Finding_parts in
  let module L = Sinter_findings.Location in
  let span path s =
    [ ("location", obj [ ("path", path_json path); ("span", slice s) ]) ]
  in
  let location =
    match Fp.location parts with
    | None -> []
    | Some (L.Whole_file p) -> [ ("location", obj [ ("path", path_json p) ]) ]
    | Some (L.Span { path; slice = Some s; _ }) -> span path s
    | Some (L.Span { path; slice = None; start; after }) -> (
        match lines path with
        | None -> bad "a finding location names a file that is no text"
        | Some l -> (
            match L.slice_of_positions l ~start ~after with
            | Ok s -> span path s
            | Error _ -> bad "a finding location has positions of no span"))
  in
  obj
    ([
       ( "class",
         J.string (Sinter_findings.Class_slug.to_text (Fp.class_slug parts)) );
       ("subject", J.string (Sinter_findings.Subject.to_text (Fp.subject parts)));
     ]
    @ location)

let item_json (item : Tree.declared_item) =
  obj
    ([
       ("kind", str (Sinter_identifiers.Kind_word.to_string item.kind));
       ("name", J.string item.name);
       ("file", path_json item.file);
       ("at", position item.at);
       ("extent", slices item.extent);
       ( "content-id",
         str
           (Sinter_ontology.Content_id.to_string
              (Sinter_ontology.Object.content_id item.object_)) );
       ("object", Sinter_ontology.Object.json item.object_);
     ]
    @ optional "design" int item.design
    @ optional "specification" int item.specification)

let example_json (example : Tree.example) =
  obj
    [
      ("of", int example.of_item);
      ("index", int example.index);
      ( "content-id",
        str
          (Sinter_ontology.Content_id.to_string
             (Sinter_ontology.Object.content_id example.object_)) );
      ("object", Sinter_ontology.Object.json example.object_);
    ]

let edge_json (edge : Tree.edge) =
  obj
    ([
       ("kind", str (kind_text edge.kind));
       ("file", path_json edge.file);
       ("at", position edge.at);
       ("to", str (Sinter_ontology.Content_id.to_string edge.target));
     ]
    @ optional "source" source_json edge.source
    @ optional "cited" cited_json edge.cited)

let piece_json = function
  | Cp.Text_piece t -> obj [ ("text", J.string t) ]
  | Placeholder t -> obj [ ("placeholder", J.string t) ]

let test_json (test : Tree.test) =
  obj
    [
      ("file", path_json test.file);
      ( "kind",
        str
          (match test.kind with
          | Test_case -> "test case"
          | Test_suite -> "test suite") );
      ( "name",
        J.array
          (List.map (fun own -> J.array (List.map piece_json own)) test.name) );
      ("code", slice test.code);
      ("enclosing-suites", J.array (List.map int test.enclosing_suites));
      ("comments", slices test.comments);
    ]

let tree_slot =
  lazy
    (match Sinter_findings.Slot_name.of_text (text_of "head") with
    | Some slot -> slot
    | None -> bad "head is no slot name")

let values ?(lines = fun _ -> None) group tree =
  let read_files =
    J.object_
      (List.map
         (fun (r : Tree.read_file) -> (Path.to_text r.path, int r.reader_index))
         (Tree.read_files tree))
    |> function
    | Some v -> v
    | None -> bad "a read file comes twice"
  in
  let members =
    [
      ("read-files", read_files);
      ("items", J.array (List.map item_json (Tree.items tree)));
      ("examples", J.array (List.map example_json (Tree.examples tree)));
      ( "sites",
        J.array
          (List.map
             (fun (s : Tree.site) ->
               obj [ ("file", path_json s.file); ("lines", slices s.lines) ])
             (Tree.sites tree)) );
      ("edges", J.array (List.map edge_json (Tree.edges tree)));
      ( "status-tags",
        J.array
          (List.map
             (fun (s : Tree.status_tag) ->
               obj
                 ([ ("file", path_json s.file); ("at", position s.at) ]
                 @ optional "item" source_json s.standing_in))
             (Tree.status_tags tree)) );
      ( "extern-directives",
        J.array
          (List.map
             (fun (x : Tree.extern_directive) ->
               obj
                 [
                   ("file", path_json x.file);
                   ("at", position x.at);
                   ("owner", int x.owner);
                   ("valid", J.boolean x.valid);
                 ])
             (Tree.extern_directives tree)) );
      ( "findings",
        J.array
          (List.map (finding ~lines)
             (Tree.findings ~tree:(Lazy.force tree_slot) tree)) );
    ]
  in
  match group with
  | Markdown -> obj members
  | Code ->
      obj (("tests", J.array (List.map test_json (Tree.tests tree))) :: members)

let limit_text = function
  | Sinter_documents_extract.Markdown_norm.Size -> "size"
  | Brackets -> "brackets"
  | Containers -> "containers"

let run ?(limits = Sinter_markdown_limits.Markdown_limits.default) group input =
  let run () =
    let binding =
      match
        Sinter_identifiers.Binding.make
          (strings (need "external-namespaces" input))
      with
      | Ok b -> b
      | Error _ -> bad "external-namespaces is not a valid binding"
    in
    let readers =
      match Fr.make (pairs_exn group input) with
      | Ok r -> r
      | Error (Invalid_glob { pair; _ }) ->
          bad "pair %d has an invalid glob" pair
      | Error (Invalid_path_set { pair; _ }) ->
          bad "pair %d has an invalid path set" pair
    in
    let files = files_exn input in
    let texts =
      List.filter_map
        (fun (path, bytes) ->
          match Text.decode bytes with
          | Ok t -> Some (path, Lines.of_text t)
          | Error _ -> None)
        files
    in
    let lines path =
      List.find_map
        (fun (p, l) -> if Path.equal p path then Some l else None)
        texts
    in
    let extractions =
      List.filter_map
        (fun (path, bytes) ->
          match Fe.extract ~limits ~binding ~readers ~path ~bytes with
          | Ok e -> e
          | Error (Fe.Markdown_limit l) ->
              bad "a markdown limit (%s) stopped the extraction" (limit_text l)
          | Error (Pack_error _) -> bad "a pack error stopped the extraction"
          | exception Failure message -> bad "%s" message)
        files
    in
    match Tree.analyze extractions with
    | Ok tree -> values ~lines group tree
    | Error (Repeated_path p) ->
        bad "the path %s comes twice" (Text.encode (Path.to_text p))
    | Error (Markdown_limit l) ->
        bad "a markdown limit (%s) stopped the analysis" (limit_text l)
  in
  guard run
