(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings
module Json = Sinter_json

type t = {
  kind : Name_word.t;
  message : Message.t;
  tree : Slot_name.t option;
  details : Json.t option;
}

let is_object = function Json.Object _ -> true | _ -> false

let build kind ~message ~tree ~details =
  match (Name_word.of_string kind, details) with
  | Some kind, None -> Some { kind; message; tree; details }
  | Some kind, Some d when is_object d -> Some { kind; message; tree; details }
  | _ -> None

let make ~kind ~message ?tree ?details () = build kind ~message ~tree ~details
let kind r = Name_word.to_string r.kind
let kind_namespace r = Name_word.namespace r.kind
let message r = r.message
let tree r = r.tree
let details r = r.details

let to_json r =
  Json_build.obj
    ([
       ("kind", Json_build.string (kind r));
       ("message", Json.string (Message.to_text r.message));
     ]
    @ (match r.tree with
      | None -> []
      | Some slot -> [ ("tree", Json.string (Slot_name.to_text slot)) ])
    @ match r.details with None -> [] | Some d -> [ ("details", d) ])

let decoder =
  let open Json.Decode in
  check
    (fun (kind, message, tree, details) ->
      match build kind ~message ~tree ~details with
      | Some r -> Ok r
      | None -> Error "not a report record")
    (object_
       (let+ kind = required "kind" Json_build.text_decoder
        and+ message = required "message" Json_build.message_decoder
        and+ tree = optional "tree" Json_build.slot_decoder
        and+ details = optional "details" value in
        (kind, message, tree, details)))

let of_json value = Json_build.run decoder value
let compare a b = Json.compare_canonical (to_json a) (to_json b)
