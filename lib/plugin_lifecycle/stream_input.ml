(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_ontology
open Sinter_dataflow
module Kind_word = Sinter_identifiers.Kind_word
module Decode = Sinter_json.Decode

type declared = {
  tree : Slot_name.t;
  kind : Kind_word.t;
  name : Text.t;
  file : Sinter_paths.Path.t;
  at : Lines.position;
  location : Location.t;
  content_id : Content_id.t;
  in_shared_set : bool;
}

type edge_source =
  | Source_declared of Content_id.t
  | Source_example of { parent_id : Content_id.t }
  | Source_other
  | Source_none

type edge_cited = Cited_declared of Content_id.t | Cited_other

type edge = {
  tree : Slot_name.t;
  kind : Citation.kind;
  file : Sinter_paths.Path.t;
  fits : bool;
  source : edge_source;
  cited : edge_cited;
  subject : Subject.t;
  location : Location.t;
}

let invalid ~what detail = Run_fault.Invalid_input { what; detail }

let kind_word_equal a b =
  String.equal (Kind_word.to_string a) (Kind_word.to_string b)

let declared_kind id =
  match Content_id.object_kind id with
  | Some (Object_kind.Core core) -> Object_kind.to_kind_word core
  | Some (Object_kind.Extension _) | None -> None

let is_example_id id =
  match Content_id.object_kind id with
  | Some (Object_kind.Core Object_kind.Example) -> true
  | Some _ | None -> false

let parsed message parse =
  Decode.check (fun t -> Option.to_result ~none:message (parse t)) Decode.string

let words choices =
  parsed "not one of the allowed words" (fun t ->
      List.assoc_opt (Text.encode t) choices)

let slot = parsed "not a slot name" Slot_name.of_text

let content_id =
  parsed "not a content ID" (fun t -> Content_id.of_string (Text.encode t))

let kind_word =
  parsed "not a declared-item kind" (fun t ->
      Kind_word.of_string (Text.encode t))

let path =
  parsed "not a path" (fun t -> Result.to_option (Sinter_paths.Path.of_text t))

let citation_kind =
  parsed "not a citation kind" (fun t ->
      let raw = Text.encode t in
      Option.map
        (fun k -> (k, raw))
        (Option.bind (Edge.kind_of_string raw) Citation.of_edge_kind))

let subject =
  parsed "not a finding subject" (fun t -> Result.to_option (Subject.of_text t))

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
      | Some (Object_kind.Core Object_kind.Pin) -> Ok (id, `Pin)
      | Some (Object_kind.Core Object_kind.Name) -> Ok (id, `Name)
      | Some (Object_kind.Core Object_kind.Ext) -> Ok (id, `Ext)
      | Some _ | None -> Error "not a name, pin, or ext content ID")
    content_id

let target_metadata_agrees target_kind ~target_name ~target_label =
  match (target_kind, target_name, target_label) with
  | `Pin, Some _, Some _ | `Name, Some _, None | `Ext, None, None -> true
  | (`Pin | `Name | `Ext), _, _ -> false

let container expected =
  Decode.check
    (fun id ->
      match declared_kind id with
      | Some kind when kind_word_equal kind expected -> Ok id
      | Some _ | None -> Error "not a content ID of a container of this kind")
    content_id

let canonical_object =
  Decode.check
    (fun value ->
      Option.to_result ~none:"not a canonical object" (Object.of_json value))
    Decode.value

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

let is_object_of ~kind ~name ~content_id ~content_hash ~deprecated o =
  match Object.view o with
  | Object.Declared_item
      { kind = item_kind; name = item_name; deprecated = item_deprecated; _ } ->
      Content_id.equal (Object.content_id o) content_id
      && kind_word_equal item_kind kind
      && Text.equal item_name name
      && Bool.equal item_deprecated deprecated
      && String.equal (Text.encode content_hash)
           (Object.content_hash o :> string)
  | Object.Example _ | Object.Name _ | Object.Pin _ | Object.Ext _
  | Object.Approval _ | Object.Decline _ | Object.Void _ | Object.Extension _ ->
      false

let slug_owner_agrees ~kind ~name ~design ~slug_owner =
  match kind with
  | Kind_word.Design -> slug_owner
  | Kind_word.Spec ->
      (not slug_owner)
      || Option.is_none design
         && Sinter_identifiers.Slug_form.is_slug (Text.encode name)
  | Kind_word.Atom | Kind_word.Decision | Kind_word.Req | Kind_word.Schema
  | Kind_word.Term ->
      not slug_owner

let containment_agrees ~kind ~design ~design_id ~specification ~specification_id
    =
  let design_paired =
    match (design, design_id) with
    | None, None -> true
    | Some _, Some _ -> (
        match kind with
        | Kind_word.Design | Kind_word.Decision -> false
        | Kind_word.Spec | Kind_word.Req | Kind_word.Schema | Kind_word.Atom
        | Kind_word.Term ->
            true)
    | Some _, None | None, Some _ -> false
  in
  let spec_paired =
    match (specification, specification_id) with
    | None, None -> true
    | Some _, Some _ -> (
        match kind with
        | Kind_word.Design | Kind_word.Spec | Kind_word.Decision -> false
        | Kind_word.Req | Kind_word.Schema | Kind_word.Atom | Kind_word.Term ->
            true)
    | Some _, None | None, Some _ -> false
  in
  design_paired && spec_paired

let is_in_shared_set ~kind ~name ~design ~specification =
  match (design, specification) with
  | Some _, _ | None, Some _ -> false
  | None, None -> (
      match kind with
      | Kind_word.Design | Kind_word.Decision -> true
      | Kind_word.Spec | Kind_word.Req | Kind_word.Schema | Kind_word.Atom
      | Kind_word.Term ->
          Sinter_identifiers.Slug_form.is_slug (Text.encode name))

let declared_of ~tree ~kind ~name ~file ~at ~after ~content_id ~content_hash
    ~object_ ~deprecated ~slug_owner ~design ~design_id ~specification
    ~specification_id =
  Result.bind (location file at after) (fun location ->
      if
        not
          (is_object_of ~kind ~name ~content_id ~content_hash ~deprecated
             object_)
      then
        Error
          "the member \"object\" disagrees with \"kind\", \"name\", \
           \"deprecated\", \"content-id\", or \"content-hash\""
      else if
        not
          (containment_agrees ~kind ~design ~design_id ~specification
             ~specification_id)
      then Error "the containment members do not agree with the item kind"
      else if not (slug_owner_agrees ~kind ~name ~design ~slug_owner) then
        Error "the member \"slug-owner\" disagrees with the item kind or name"
      else
        let in_shared_set =
          is_in_shared_set ~kind ~name ~design ~specification
        in
        Ok { tree; kind; name; file; at; location; content_id; in_shared_set })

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
        and+ content_id = required "content-id" content_id
        and+ content_hash = required "content-hash" string
        and+ object_ = required "object" canonical_object
        and+ deprecated = required "deprecated" boolean
        and+ slug_owner = required "slug-owner" boolean
        and+ design = optional "design" string
        and+ design_id = optional "design-id" (container Kind_word.Design)
        and+ specification = optional "specification" string
        and+ specification_id =
          optional "specification-id" (container Kind_word.Spec)
        in
        declared_of ~tree ~kind ~name ~file ~at ~after ~content_id ~content_hash
          ~object_ ~deprecated ~slug_owner ~design ~design_id ~specification
          ~specification_id))

let decode_source kind source_id source_parent =
  match (kind, source_id, source_parent) with
  | `Declared, Some id_text, None -> (
      match Content_id.of_string (Text.encode id_text) with
      | Some cid when Option.is_some (declared_kind cid) ->
          Ok (Source_declared cid, Some cid)
      | Some _ | None ->
          Error "the member \"source-id\" is not a declared-item content ID")
  | `Example, Some id_text, Some parent_id -> (
      match Content_id.of_string (Text.encode id_text) with
      | Some cid
        when is_example_id cid && Option.is_some (declared_kind parent_id) ->
          Ok (Source_example { parent_id }, Some cid)
      | Some _ | None ->
          Error
            "the members \"source-id\" and \"source-parent-id\" do not fit an \
             example source")
  | `Site, None, None | `Test, Some _, None -> Ok (Source_other, None)
  | `None, None, None -> Ok (Source_none, None)
  | (`Declared | `Example | `Site | `Test | `None), _, _ ->
      Error
        "the members \"source-kind\", \"source-id\", and \"source-parent-id\" \
         do not agree"

let expected_subject ~file ~(at : Lines.position) ~kind_raw ~to_id = function
  | Some src_cid ->
      Printf.sprintf "%s %s %s"
        (Content_id.to_string src_cid)
        kind_raw
        (Content_id.to_string to_id)
  | None ->
      Printf.sprintf "%s@L%dC%d"
        (Text.encode (Sinter_paths.Path.to_text file))
        at.line at.column

let decode_cited kind cited_id cited_item_kind =
  match (kind, cited_id, cited_item_kind) with
  | `Declared, Some id_text, Some item_kind -> (
      match Content_id.of_string (Text.encode id_text) with
      | Some cid
        when String.equal (Content_id.kind_word cid)
               (Kind_word.to_string item_kind) ->
          Ok (Cited_declared cid)
      | Some _ | None ->
          Error
            "the member \"cited-id\" is not a content ID of a declared item of \
             the kind \"cited-item-kind\"")
  | `External, Some _, None | `None, None, None -> Ok Cited_other
  | (`Declared | `External | `None), _, _ ->
      Error
        "the members \"cited-kind\", \"cited-id\", and \"cited-item-kind\" do \
         not agree"

let edge_of ~tree ~kind ~kind_raw ~file ~at ~after ~to_id ~target_kind
    ~target_name ~target_label ~fits ~source_kind ~source_id ~source_parent
    ~cited_kind ~cited_id ~cited_item_kind ~subject =
  if not (target_metadata_agrees target_kind ~target_name ~target_label) then
    Error
      "the members \"target-name\" and \"target-label\" disagree with \"to\""
  else
    Result.bind (decode_source source_kind source_id source_parent)
      (fun (source, subject_source_id) ->
        let expected =
          expected_subject ~file ~at ~kind_raw ~to_id subject_source_id
        in
        if not (String.equal (Text.encode (Subject.to_text subject)) expected)
        then Error "the member \"subject\" disagrees with the edge"
        else
          Result.bind (decode_cited cited_kind cited_id cited_item_kind)
            (fun cited ->
              Result.map
                (fun location ->
                  { tree; kind; file; fits; source; cited; subject; location })
                (location file at after)))

let edge_decoder =
  let open Decode in
  check Fun.id
    (object_
       (let+ tree = required "tree" slot
        and+ kind, kind_raw = required "kind" citation_kind
        and+ file = required "file" path
        and+ at = required "at" position
        and+ after = required "after" position
        and+ () = required "span" slice
        and+ to_id, target_kind = required "to" target
        and+ target_name = optional "target-name" string
        and+ target_label = optional "target-label" string
        and+ fits = required "fits" boolean
        and+ source_kind = required "source-kind" source_kind
        and+ source_id = optional "source-id" string
        and+ source_parent = optional "source-parent-id" content_id
        and+ cited_kind = required "cited-kind" cited_kind
        and+ cited_id = optional "cited-id" string
        and+ cited_item_kind = optional "cited-item-kind" kind_word
        and+ subject = required "subject" subject in
        edge_of ~tree ~kind ~kind_raw ~file ~at ~after ~to_id ~target_kind
          ~target_name ~target_label ~fits ~source_kind ~source_id
          ~source_parent ~cited_kind ~cited_id ~cited_item_kind ~subject))

let decode ~what decoder = function
  | Record.Json value ->
      Result.map_error
        (fun e -> invalid ~what (Decode.error_message e))
        (Decode.run decoder value)
  | Record.Active_streams _ | Record.Read_intent _ | Record.File_content _
  | Record.Canonical_object _ | Record.Finding _ | Record.Report _
  | Record.Store_write _ ->
      Error (invalid ~what "the record is not a JSON value")

let declared = decode ~what:"declared-items record" declared_decoder
let edge = decode ~what:"edges record" edge_decoder

let retirement =
  decode ~what:"retirement record"
    (Decode.check
       (fun value ->
         Option.to_result ~none:"the record does not fit its schema"
           (Retirement.Record.of_json value))
       Decode.value)

let compare_declared (a : declared) (b : declared) =
  match Text.compare a.name b.name with
  | 0 -> (
      match Sinter_paths.Path.compare a.file b.file with
      | 0 -> (
          match Int.compare a.at.line b.at.line with
          | 0 -> (
              match Int.compare a.at.column b.at.column with
              | 0 -> Content_id.compare a.content_id b.content_id
              | c -> c)
          | c -> c)
      | c -> c)
  | c -> c

let in_tree slot text = String.equal (Text.encode (Slot_name.to_text slot)) text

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
