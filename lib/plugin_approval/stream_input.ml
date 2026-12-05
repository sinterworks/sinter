(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_ontology
open Sinter_dataflow
module Kind_word = Sinter_identifiers.Kind_word
module Decode = Sinter_json.Decode
module Id_map = Map.Make (Content_id)

type declared = {
  tree : Slot_name.t;
  kind : Kind_word.t;
  name : Text.t;
  file : Sinter_paths.Path.t;
  at : Lines.position;
  location : Location.t;
  content_id : Content_id.t;
  object_ : Object.t;
  design_id : Content_id.t option;
  specification_id : Content_id.t option;
}

type edge = {
  tree : Slot_name.t;
  kind : Citation.kind;
  fits : bool;
  cited_id : Content_id.t option;
  subject : Subject.t;
  location : Location.t;
}

type cited_kind = Cited_declared | Cited_external | Cited_none

let invalid ~what detail = Run_fault.Invalid_input { what; detail }

let declared_kind id =
  match Content_id.object_kind id with
  | Some (Object_kind.Core core) -> Object_kind.to_kind_word core
  | Some (Object_kind.Extension _) | None -> None

let parsed message parse =
  Decode.check (fun t -> Option.to_result ~none:message (parse t)) Decode.string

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
      Option.bind (Edge.kind_of_string (Text.encode t)) Citation.of_edge_kind)

let subject =
  parsed "not a finding subject" (fun t -> Result.to_option (Subject.of_text t))

let source_kind =
  parsed "not a source kind" (fun t ->
      match Text.encode t with
      | "declared" | "example" | "site" | "test" | "none" -> Some ()
      | _ -> None)

let cited_kind =
  parsed "not a cited kind" (fun t ->
      match Text.encode t with
      | "declared" -> Some Cited_declared
      | "external" -> Some Cited_external
      | "none" -> Some Cited_none
      | _ -> None)

let target =
  Decode.check
    (fun id ->
      match Content_id.object_kind id with
      | Some kind when Object_kind.is_computed_identity kind -> Ok ()
      | Some _ | None -> Error "not a name, pin, or ext content ID")
    content_id

let container expected =
  Decode.check
    (fun id ->
      match declared_kind id with
      | Some kind when kind = expected -> Ok id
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
    object_
      (let+ _ = required "from" integer and+ _ = required "to" integer in
       ()))

let location file at after =
  Result.map_error
    (fun _ -> "the members \"at\" and \"after\" give no location")
    (Location.of_positions file ~start:at ~after)

let is_object_of ~kind ~name ~content_id ~content_hash o =
  match Object.view o with
  | Object.Declared_item { kind = item_kind; name = item_name; _ } ->
      Content_id.equal (Object.content_id o) content_id
      && item_kind = kind && Text.equal item_name name
      && String.equal (Text.encode content_hash)
           (Object.content_hash o :> string)
  | _ -> false

let declared_of ~tree ~kind ~name ~file ~at ~after ~content_id ~content_hash
    ~object_ ~design_id ~specification_id =
  Result.bind (location file at after) (fun location ->
      if is_object_of ~kind ~name ~content_id ~content_hash object_ then
        Ok
          {
            tree;
            kind;
            name;
            file;
            at;
            location;
            content_id;
            object_;
            design_id;
            specification_id;
          }
      else
        Error
          "the member \"object\" is not the declared item of the members \
           \"kind\", \"name\", \"content-id\", and \"content-hash\"")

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
        and+ _ = required "deprecated" boolean
        and+ _ = required "slug-owner" boolean
        and+ _ = optional "design" string
        and+ design_id = optional "design-id" (container Kind_word.Design)
        and+ _ = optional "specification" string
        and+ specification_id =
          optional "specification-id" (container Kind_word.Spec)
        in
        declared_of ~tree ~kind ~name ~file ~at ~after ~content_id ~content_hash
          ~object_ ~design_id ~specification_id))

let declared_id t =
  match Content_id.of_string (Text.encode t) with
  | Some id when Option.is_some (declared_kind id) -> Ok (Some id)
  | Some _ | None -> Error "the member \"cited-id\" names no declared item"

let cited_id cited_kind cited =
  match (cited_kind, cited) with
  | Cited_declared, Some t -> declared_id t
  | Cited_external, _ | Cited_none, None -> Ok None
  | Cited_declared, None | Cited_none, Some _ ->
      Error "the members \"cited-kind\" and \"cited-id\" do not agree"

let edge_of ~tree ~kind ~file ~at ~after ~fits ~cited_kind ~cited ~subject =
  Result.bind (location file at after) (fun location ->
      Result.map
        (fun cited_id -> { tree; kind; fits; cited_id; subject; location })
        (cited_id cited_kind cited))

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
        and+ () = required "source-kind" source_kind
        and+ _ = optional "source-id" string
        and+ _ = optional "source-parent-id" content_id
        and+ cited_kind = required "cited-kind" cited_kind
        and+ cited = optional "cited-id" string
        and+ _ = optional "cited-item-kind" kind_word
        and+ subject = required "subject" subject in
        edge_of ~tree ~kind ~file ~at ~after ~fits ~cited_kind ~cited ~subject))

let decode ~what decoder = function
  | Record.Json value ->
      Result.map_error
        (fun e -> invalid ~what (Decode.error_message e))
        (Decode.run decoder value)
  | _ -> Error (invalid ~what "the record is not a JSON value")

let declared = decode ~what:"declared-items record" declared_decoder
let edge = decode ~what:"edges record" edge_decoder

let store_object record =
  let what = "store-objects record" in
  match record with
  | Record.Canonical_object envelope -> (
      match Object_envelope.tree envelope with
      | Some tree -> Ok (tree, Object_envelope.object_ envelope)
      | None -> Error (invalid ~what "the object envelope has no tree"))
  | _ -> Error (invalid ~what "the record is not an object envelope")

let codec ~what of_json =
  decode ~what
    (Decode.check
       (fun value ->
         Option.to_result ~none:"the record does not fit its schema"
           (of_json value))
       Decode.value)

let approval_state =
  codec ~what:"approval-states record" Approval_state.Record.of_json

let retirement = codec ~what:"retirement record" Retirement.Record.of_json

let subject_order (a : declared) (b : declared) =
  match Content_id.compare a.content_id b.content_id with
  | 0 -> (
      match Sinter_paths.Path.compare a.file b.file with
      | 0 -> (
          match Int.compare a.at.line b.at.line with
          | 0 -> Int.compare a.at.column b.at.column
          | c -> c)
      | c -> c)
  | c -> c

let positions items =
  let map =
    Array.fold_right
      (fun (item : declared) (i, map) ->
        (i - 1, Id_map.add item.content_id i map))
      items
      (Array.length items - 1, Id_map.empty)
    |> snd
  in
  fun id -> Id_map.find_opt id map

let in_tree slot text = String.equal (Text.encode (Slot_name.to_text slot)) text

let text bytes =
  match Text.decode bytes with
  | Ok t -> t
  | Error _ -> invalid_arg "Stream_input.text: the bytes are not UTF-8"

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
