(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_dataflow
module Decode = Sinter_json.Decode
module Kind_word = Sinter_identifiers.Kind_word
module Slug_form = Sinter_identifiers.Slug_form
module Content_id = Sinter_ontology.Content_id
module Object_kind = Sinter_ontology.Object_kind
module Object = Sinter_ontology.Object
module Approval_state = Sinter_ontology.Approval_state
module Retirement = Sinter_ontology.Retirement

type declared = { tree : Slot_name.t; content_id : Content_id.t; item : Item.t }

type retirement = {
  tree : Slot_name.t;
  content_id : Content_id.t;
  name : Text.t;
  state : Approval_state.t;
  in_force : bool;
}

type edge = {
  tree : Slot_name.t;
  verifies : bool;
  fits : bool;
  test : Text.t option;
  cited : Content_id.t option;
}

type outcome_record =
  | Evidence of { tree : Slot_name.t; has_evidence : bool }
  | Test of { tree : Slot_name.t; id : Text.t; outcome : Coverage.outcome }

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

let lower_hex c = ('0' <= c && c <= '9') || ('a' <= c && c <= 'f')

let hash =
  Decode.check
    (fun t ->
      let s = Text.encode t in
      if String.length s = 64 && String.for_all lower_hex s then Ok s
      else Error "not 64 lowercase hex digits")
    Decode.string

let at_least n =
  Decode.check
    (fun k -> if k >= n then Ok k else Error "the integer is too small")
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

let tree_path_decoder =
  Decode.(
    object_
      (let+ tree = required "tree" slot and+ path = required "path" path in
       (tree, path)))

let core_kind core id =
  Option.equal Object_kind.equal
    (Content_id.object_kind id)
    (Some (Object_kind.core core))

let prefixed prefix name =
  String.starts_with ~prefix:(Text.encode prefix ^ "#") (Text.encode name)

let check_object cid hash kind name deprecated value =
  match Object.of_json value with
  | None -> Error "the member \"object\" is not a canonical object"
  | Some obj -> (
      match Object.view obj with
      | Object.Declared_item v ->
          if not (Content_id.equal cid (Object.content_id obj)) then
            Error "the member \"content-id\" does not fit the member \"object\""
          else if
            not
              (String.equal (Text.encode hash)
                 (Object.content_hash obj :> string))
          then
            Error
              "the member \"content-hash\" does not fit the member \"object\""
          else if
            v.kind <> kind
            || (not (Text.equal v.name name))
            || v.deprecated <> deprecated
          then
            Error
              "the members \"kind\", \"name\", and \"deprecated\" do not fit \
               the member \"object\""
          else Ok v.label
      | _ -> Error "the member \"object\" is not a declared item")

let both_or_neither what core prefix_ok = function
  | Some name, Some id when core_kind core id && prefix_ok name ->
      Ok (Some name)
  | None, None -> Ok None
  | Some _, (Some _ | None) | None, Some _ ->
      Error ("the members of the " ^ what ^ " do not agree")

let check_slug_owner kind name design slug_owner =
  let fits =
    match kind with
    | Kind_word.Design -> slug_owner
    | Kind_word.Spec ->
        (not slug_owner)
        || (Option.is_none design && Slug_form.is_slug (Text.encode name))
    | Kind_word.Atom | Kind_word.Decision | Kind_word.Req | Kind_word.Schema
    | Kind_word.Term ->
        not slug_owner
  in
  if fits then Ok ()
  else Error "the member \"slug-owner\" does not fit the item"

let specification_fits kind name design spec =
  kind <> Kind_word.Spec
  &&
  match design with
  | Some d -> Slug_form.is_full_name (Text.encode spec) && prefixed d spec
  | None -> Slug_form.is_slug (Text.encode spec) && prefixed spec name

let declared_decoder =
  let open Decode in
  check Fun.id
    (object_
       (let+ tree = required "tree" slot
        and+ kind = required "kind" kind_word
        and+ name = required "name" string
        and+ file = required "file" path
        and+ at = required "at" position
        and+ after = required "after" position
        and+ () = required "declaration-span" slice
        and+ cid = required "content-id" content_id
        and+ hash = required "content-hash" string
        and+ value = required "object" value
        and+ deprecated = required "deprecated" boolean
        and+ slug_owner = required "slug-owner" boolean
        and+ design_name = optional "design" string
        and+ design_id = optional "design-id" content_id
        and+ spec_name = optional "specification" string
        and+ spec_id = optional "specification-id" content_id in
        let ( let* ) = Result.bind in
        let* _ = location file at after in
        let* label = check_object cid hash kind name deprecated value in
        let* design =
          both_or_neither "design" Object_kind.Design
            (fun d -> prefixed d name)
            (design_name, design_id)
        in
        let* () = check_slug_owner kind name design slug_owner in
        let* specification =
          both_or_neither "specification" Object_kind.Spec
            (specification_fits kind name design)
            (spec_name, spec_id)
        in
        Ok
          {
            tree;
            content_id = cid;
            item =
              {
                Item.kind;
                name;
                design;
                specification;
                slug_owner;
                label;
                in_force = true;
              };
          }))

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
      | _ -> Error "not a name, pin, or ext content ID")
    content_id

let source_test kind id parent =
  match (kind, id, parent) with
  | `Test, Some id, None -> Ok (Some id)
  | `Declared, Some id, None | `Example, Some id, Some () -> (
      match Content_id.of_string (Text.encode id) with
      | Some _ -> Ok None
      | None -> Error "the member \"source-id\" is not a content ID")
  | (`Site | `None), None, None -> Ok None
  | _ ->
      Error
        "the members \"source-kind\", \"source-id\", and \"source-parent-id\" \
         do not agree"

let declared_cited id item =
  match Content_id.of_string (Text.encode id) with
  | Some cid
    when String.equal (Content_id.kind_word cid) (Kind_word.to_string item) ->
      Ok (Some cid)
  | Some _ | None ->
      Error
        "the member \"cited-id\" is not a content ID of a declared item of the \
         kind \"cited-item-kind\""

let cited kind id item =
  match (kind, id, item) with
  | `Declared, Some id, Some item -> declared_cited id item
  | `External, Some _, None | `None, None, None -> Ok None
  | _ ->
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
        and+ fits = required "fits" boolean
        and+ source_kind = required "source-kind" source_kind
        and+ source_id = optional "source-id" string
        and+ source_parent = optional "source-parent-id" content_id
        and+ cited_kind = required "cited-kind" cited_kind
        and+ cited_id = optional "cited-id" string
        and+ cited_item_kind = optional "cited-item-kind" kind_word
        and+ _ = required "subject" subject in
        let ( let* ) = Result.bind in
        let* test =
          source_test source_kind source_id (Option.map ignore source_parent)
        in
        let* cited = cited cited_kind cited_id cited_item_kind in
        let* _ = location file at after in
        Ok
          {
            tree;
            verifies = kind = Sinter_ontology.Citation.Verifies;
            fits;
            test;
            cited;
          }))

let piece =
  Decode.(
    check
      (function
        | Some _, None | None, Some _ -> Ok ()
        | Some _, Some _ | None, None ->
            Error
              "a piece holds neither or both of \"text\" and \"placeholder\"")
      (object_
         (let+ text = optional "text" string
          and+ placeholder = optional "placeholder" string in
          (text, placeholder))))

let test_decoder =
  let open Decode in
  check Fun.id
    (object_
       (let+ tree = required "tree" slot
        and+ id = required "test-id" string
        and+ path = required "path" path
        and+ _ =
          required "kind" (words [ ("test case", ()); ("test suite", ()) ])
        and+ at = required "at" position
        and+ after = required "after" position
        and+ () = required "code" slice
        and+ _ = required "name" (non_empty (array piece))
        and+ _ = required "enclosing-suites" (array string) in
        Result.map (fun _ -> (tree, id)) (location path at after)))

let outcome =
  words
    [
      ("passed", Coverage.Passed);
      ("failed", Coverage.Failed);
      ("not run", Coverage.Not_run);
    ]

let file_entry =
  Decode.(
    object_
      (let+ _ = required "hash" hash
       and+ _ =
         required "reading" (words [ ("bound", ()); ("unreadable", ()) ])
       in
       ()))

let triple =
  Decode.(
    object_
      (let+ _ = required "report" (at_least 1)
       and+ _ = required "result" (at_least 1)
       and+ _ = required "test-id" string in
       ()))

let result_entry =
  Decode.(
    object_
      (let+ _ = required "report-number" (at_least 1)
       and+ _ = required "report" hash
       and+ _ = required "n" (at_least 1)
       and+ _ = required "name" string
       and+ _ =
         required "status"
           (words [ ("pass", ()); ("fail", ()); ("error", ()); ("skip", ()) ])
       in
       ()))

let source =
  Decode.(
    object_
      (let+ _ = required "files" (array file_entry)
       and+ _ = required "narrowing" (array triple)
       and+ _ = required "outcome" outcome
       and+ _ = required "results" (array result_entry) in
       ()))

let evidence_decoder =
  let open Decode in
  check Fun.id
    (object_
       (let+ () = required "record" (words [ ("evidence", ()) ])
        and+ tree = required "tree" slot
        and+ has_evidence = required "has-evidence" boolean
        and+ count = required "import-count" (at_least 0) in
        if has_evidence = (count > 0) then Ok (Evidence { tree; has_evidence })
        else
          Error
            "the member \"has-evidence\" does not fit the member \
             \"import-count\""))

let test_outcome_decoder =
  Decode.(
    object_
      (let+ () = required "record" (words [ ("test", ()) ])
       and+ tree = required "tree" slot
       and+ id = required "test-id" string
       and+ _ = required "path" path
       and+ outcome = required "outcome" outcome
       and+ _ = required "ambiguous" boolean
       and+ _ = required "sources" (array source) in
       Test { tree; id; outcome }))

let outcome_decoder =
  Decode.(
    let* kind = member "record" string in
    match Text.encode kind with
    | "evidence" -> evidence_decoder
    | _ -> test_outcome_decoder)

let decode ~what decoder = function
  | Record.Json value ->
      Result.map_error
        (fun e -> invalid ~what (Decode.error_message e))
        (Decode.run decoder value)
  | _ -> Error (invalid ~what "the record is not a JSON value")

let tree_path = decode ~what:"tree-paths record" tree_path_decoder
let declared = decode ~what:"declared-items record" declared_decoder
let edge = decode ~what:"edges record" edge_decoder
let test = decode ~what:"tests record" test_decoder
let test_outcome = decode ~what:"test-outcomes record" outcome_decoder

let retirement_decoder =
  Decode.check
    (fun value ->
      match Retirement.Record.of_json value with
      | Some (Retirement.Record.Item r) ->
          Option.to_result ~none:"the member \"tree\" is not a slot name"
            (Option.map
               (fun tree ->
                 Some
                   {
                     tree;
                     content_id = r.content_id;
                     name = r.name;
                     state = r.state;
                     in_force = r.in_force;
                   })
               (Slot_name.of_text (Vector_finding.text r.tree)))
      | Some (Retirement.Record.Effective_supersedes _) -> Ok None
      | None -> Error "the record is not a retirement record")
    Decode.value

let retirement = decode ~what:"retirement record" retirement_decoder

let file_content = function
  | Record.File_content { source; path; status } -> Ok (source, path, status)
  | _ ->
      Error
        (invalid ~what:"file-contents record" "the record is not a file content")

let stream word =
  match Stream_name.of_string word with
  | Some name -> name
  | None -> invalid_arg "Stream_input.stream: the word is not a stream name"

let descriptor ~name ~inputs ~optional ~outputs =
  match
    Option.bind (Node_name.of_string name) (fun name ->
        Node_descriptor.make ~name ~role:Node_descriptor.Transform
          ~required_inputs:inputs ~optional_inputs:optional ~outputs)
  with
  | Some d -> d
  | None -> invalid_arg "Stream_input.descriptor: the parts give no descriptor"
