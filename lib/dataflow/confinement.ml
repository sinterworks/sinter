(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
module Slot_name = Sinter_findings.Slot_name

let within ~producer namespace =
  match Node_name.namespace producer with
  | None -> true
  | Some ns -> Option.equal String.equal (Some ns) namespace

let kind_namespace kind =
  match (kind : Object_kind.t) with
  | Extension { namespace; _ } -> Some namespace
  | Core _ -> None

let finding ~producer f =
  within ~producer
    (Option.map Sinter_text.Text.encode
       (Sinter_findings.Class_slug.namespace
          (Sinter_findings.Finding_parts.class_slug f)))

let object_ ~producer o = within ~producer (kind_namespace (Object.kind o))
let report ~producer r = within ~producer (Report_record.kind_namespace r)

let slot_is slot ns =
  String.equal (Sinter_text.Text.encode (Slot_name.to_text slot)) ns

let store_write ~producer intent =
  match (Node_name.namespace producer, (intent : Store_write_intent.t)) with
  | None, (Object_write _ | Object_delete _) -> true
  | None, (Local_write { slot; _ } | Local_delete { slot; _ }) ->
      slot_is slot "sinter"
  | Some ns, Object_write { object_; _ } ->
      Option.equal String.equal (Some ns) (kind_namespace (Object.kind object_))
  | Some ns, Object_delete { id; _ } ->
      Option.equal String.equal (Some ns)
        (Option.bind
           (Sinter_identifiers.Content_id.split_object_kind_word
              (Content_id.kind_word id))
           fst)
  | Some ns, (Local_write { slot; _ } | Local_delete { slot; _ }) ->
      slot_is slot ns
