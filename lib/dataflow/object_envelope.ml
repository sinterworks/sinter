(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
module Slot_name = Sinter_findings.Slot_name

type t = { object_ : Object.t; tree : Slot_name.t option }

let make ?tree object_ = { object_; tree }
let object_ e = e.object_
let id e = Object.content_id e.object_
let tree e = e.tree

let to_json e =
  Json_build.obj
    ([ ("id", Content_id.to_json (id e)); ("object", Object.json e.object_) ]
    @
    match e.tree with
    | None -> []
    | Some slot -> [ ("tree", Sinter_json.string (Slot_name.to_text slot)) ])

let decoder =
  let open Sinter_json.Decode in
  check
    (fun (id, value, tree) ->
      match Object.of_json value with
      | Some o when String.equal (Content_id.to_string (Object.content_id o)) id
        ->
          Ok { object_ = o; tree }
      | Some _ | None -> Error "not an object with this content ID")
    (object_
       (let+ id = required "id" Json_build.text_decoder
        and+ value = required "object" value
        and+ tree = optional "tree" Json_build.slot_decoder in
        (id, value, tree)))

let of_json value = Json_build.run decoder value
