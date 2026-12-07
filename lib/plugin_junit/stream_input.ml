(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_dataflow
module Decode = Sinter_json.Decode
module Kind_word = Sinter_identifiers.Kind_word
module Content_id = Sinter_ontology.Content_id
module Object_kind = Sinter_ontology.Object_kind

type test = {
  tree : Slot_name.t;
  id : Text.t;
  path : Sinter_paths.Path.t;
  suite : bool;
  at : Lines.position;
  location : Location.t;
  name : Sinter_json.t;
  pieces : Test_entry.piece list list;
  enclosing : Text.t list;
}

type edge = {
  tree : Slot_name.t;
  verifies : bool;
  test : Text.t option;
  cited : Evidence_findings.cited;
  subject : Subject.t;
  location : Location.t;
}

type report_entry = {
  source : Slot_name.t;
  path : Sinter_paths.Path.t;
  profile : string;
}

type narrowing = { report : int; result : int; test_id : Text.t }

type import = {
  tree : Slot_name.t;
  index : int;
  reports : report_entry list;
  narrowing : narrowing list;
}

let invalid ~what detail = Run_fault.Invalid_input { what; detail }

let parsed message parse =
  Decode.check (fun t -> Option.to_result ~none:message (parse t)) Decode.string

let slot = parsed "not a slot name" Slot_name.of_text

let path =
  parsed "not a path" (fun t -> Result.to_option (Sinter_paths.Path.of_text t))

let subject =
  parsed "not a finding subject" (fun t -> Result.to_option (Subject.of_text t))

let words choices =
  parsed "not one of the allowed words" (fun t ->
      List.assoc_opt (Text.encode t) choices)

let content_id =
  parsed "not a content ID" (fun t -> Content_id.of_string (Text.encode t))

let kind_word =
  parsed "not a declared-item kind" (fun t ->
      Kind_word.of_string (Text.encode t))

let citation_kind =
  parsed "not a citation kind" (fun t ->
      Option.bind
        (Sinter_ontology.Edge.kind_of_string (Text.encode t))
        Sinter_ontology.Citation.of_edge_kind)

let at_least_one =
  Decode.check
    (fun n -> if n >= 1 then Ok n else Error "the integer is less than 1")
    Decode.integer

let non_empty decoder =
  Decode.check
    (function [] -> Error "the array is empty" | list -> Ok list)
    (Decode.array decoder)

let position =
  Decode.(
    object_
      (let+ line = required "line" integer
       and+ column = required "column" integer in
       { Lines.line; column }))

let slice =
  Decode.(
    check
      (fun (from, upto) ->
        if 0 <= from && from <= upto then Ok ()
        else Error "the boundaries are not a slice")
      (object_
         (let+ from = required "from" integer
          and+ upto = required "to" integer in
          (from, upto))))

let location file at after =
  Result.map_error
    (fun _ -> "the members \"at\" and \"after\" give no location")
    (Location.of_positions file ~start:at ~after)

let piece =
  Decode.(
    check
      (function
        | Some t, None -> Ok (Test_entry.Text_piece t)
        | None, Some t -> Ok (Test_entry.Placeholder_piece t)
        | Some _, Some _ | None, None ->
            Error
              "a piece holds neither or both of \"text\" and \"placeholder\"")
      (object_
         (let+ text = optional "text" string
          and+ placeholder = optional "placeholder" string in
          (text, placeholder))))

let name =
  Decode.(
    let* raw = value in
    map (fun pieces -> (raw, pieces)) (non_empty (array piece)))

let test_decoder =
  let open Decode in
  check Fun.id
    (object_
       (let+ tree = required "tree" slot
        and+ id = required "test-id" string
        and+ path = required "path" path
        and+ suite =
          required "kind" (words [ ("test case", false); ("test suite", true) ])
        and+ at = required "at" position
        and+ after = required "after" position
        and+ () = required "code" slice
        and+ name, pieces = required "name" name
        and+ enclosing = required "enclosing-suites" (array string) in
        Result.map
          (fun location ->
            { tree; id; path; suite; at; location; name; pieces; enclosing })
          (location path at after)))

let source_kind =
  words
    [
      ("declared", `Declared);
      ("example", `Example);
      ("site", `Site);
      ("test", `Test);
      ("none", `None);
    ]

let cited_kind =
  words [ ("declared", `Declared); ("external", `External); ("none", `None) ]

let target =
  Decode.check
    (fun id ->
      match Content_id.object_kind id with
      | Some kind when Object_kind.is_computed_identity kind -> Ok ()
      | Some _ | None -> Error "not a name, pin, or ext content ID")
    content_id

let source_test kind id parent =
  match (kind, id, parent) with
  | `Test, Some id, None -> Ok (Some id)
  | `Declared, Some id, None | `Example, Some id, Some () -> (
      match Content_id.of_string (Text.encode id) with
      | Some _ -> Ok None
      | None -> Error "the member \"source-id\" is not a content ID")
  | (`Site | `None), None, None -> Ok None
  | (`Declared | `Example | `Site | `Test | `None), _, _ ->
      Error
        "the members \"source-kind\", \"source-id\", and \"source-parent-id\" \
         do not agree"

let cited_item = function
  | Kind_word.Req -> Evidence_findings.Requirement
  | Kind_word.Atom | Kind_word.Decision | Kind_word.Design | Kind_word.Spec
  | Kind_word.Term ->
      Evidence_findings.Other_kind
  | Kind_word.Schema -> Evidence_findings.Schema

let declared_item id item =
  match Content_id.of_string (Text.encode id) with
  | Some cid
    when String.equal (Content_id.kind_word cid) (Kind_word.to_string item) ->
      Ok (cited_item item)
  | Some _ | None ->
      Error
        "the member \"cited-id\" is not a content ID of a declared item of the \
         kind \"cited-item-kind\""

let cited kind id item =
  match (kind, id, item) with
  | `Declared, Some id, Some item -> declared_item id item
  | `External, Some _, None -> Ok Evidence_findings.Other_kind
  | `None, None, None -> Ok Evidence_findings.No_item
  | (`Declared | `External | `None), _, _ ->
      Error
        "the members \"cited-kind\", \"cited-id\", and \"cited-item-kind\" do \
         not agree"

let edge_decoder =
  let open Decode in
  check Fun.id
    (object_
       (let+ tree = required "tree" slot
        and+ kind = required "kind" citation_kind
        and+ file = required "file" path
        and+ at = required "at" position
        and+ after = required "after" position
        and+ () = required "span" slice
        and+ () = required "to" target
        and+ _ = optional "target-name" string
        and+ _ = optional "target-label" string
        and+ _ = required "fits" boolean
        and+ source_kind = required "source-kind" source_kind
        and+ source_id = optional "source-id" string
        and+ source_parent = optional "source-parent-id" content_id
        and+ cited_kind = required "cited-kind" cited_kind
        and+ cited_id = optional "cited-id" string
        and+ cited_item_kind = optional "cited-item-kind" kind_word
        and+ subject = required "subject" subject in
        Result.bind
          (source_test source_kind source_id (Option.map ignore source_parent))
          (fun test ->
            Result.bind (cited cited_kind cited_id cited_item_kind)
              (fun cited ->
                Result.map
                  (fun location ->
                    {
                      tree;
                      verifies = kind = Sinter_ontology.Citation.Verifies;
                      test;
                      cited;
                      subject;
                      location;
                    })
                  (location file at after)))))

let report_entry =
  Decode.(
    object_
      (let+ source = required "source" slot
       and+ path = required "path" path
       and+ profile = required "profile" slot in
       { source; path; profile = Text.encode (Slot_name.to_text profile) }))

let triple =
  Decode.(
    object_
      (let+ report = required "report" at_least_one
       and+ result = required "result" at_least_one
       and+ test_id = required "test-id" string in
       { report; result; test_id }))

let triple_order a b =
  match Int.compare a.report b.report with
  | 0 -> (
      match Int.compare a.result b.result with
      | 0 -> Text.compare a.test_id b.test_id
      | c -> c)
  | c -> c

let distinct =
  Decode.check
    (fun triples ->
      if List.compare_lengths (List.sort_uniq triple_order triples) triples = 0
      then Ok triples
      else Error "two narrowing triples are equal")
    (Decode.array triple)

let import_decoder =
  let open Decode in
  object_
    (let+ tree = required "tree" slot
     and+ index = required "import-index" at_least_one
     and+ reports = required "reports" (non_empty report_entry)
     and+ narrowing = optional "narrowing" distinct in
     { tree; index; reports; narrowing = Option.value ~default:[] narrowing })

let decode ~what decoder = function
  | Record.Json value ->
      Result.map_error
        (fun e -> invalid ~what (Decode.error_message e))
        (Decode.run decoder value)
  | _ -> Error (invalid ~what "the record is not a JSON value")

let test = decode ~what:"tests record" test_decoder
let edge = decode ~what:"edges record" edge_decoder
let import = decode ~what:"report-imports record" import_decoder

let file_content = function
  | Record.File_content { source; path; status } -> Ok (source, path, status)
  | _ ->
      Error
        (invalid ~what:"file-contents record" "the record is not a file content")

let stream word =
  match Stream_name.of_string word with
  | Some name -> name
  | None -> invalid_arg "Stream_input.stream: the word is not a stream name"

let descriptor ~name ~inputs ~outputs =
  match
    Option.bind (Node_name.of_string name) (fun name ->
        Node_descriptor.make ~name ~role:Node_descriptor.Transform
          ~required_inputs:inputs ~optional_inputs:[] ~outputs)
  with
  | Some d -> d
  | None -> invalid_arg "Stream_input.descriptor: the parts give no descriptor"
