(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
open Sinter_findings
module Json = Sinter_json
module Path = Sinter_paths.Path

type t =
  | Object_write of { object_ : Object.t; confirm : Message.t list }
  | Object_delete of { id : Content_id.t; void : Content_id.t }
  | Local_write of { slot : Slot_name.t; path : Path.t; bytes : string }
  | Local_delete of { slot : Slot_name.t; path : Path.t }

let object_write ?(confirm = []) o =
  if Object_kind.is_stored (Object.kind o) then
    Some (Object_write { object_ = o; confirm })
  else None

let is_withdrawable id =
  match Content_id.object_kind id with
  | Some kind -> Object_kind.is_withdrawable kind
  | None -> false

let object_delete ~id ~void =
  if is_withdrawable id && String.equal (Content_id.kind_word void) "void" then
    Some (Object_delete { id; void })
  else None

let local_write ~slot path bytes = Local_write { slot; path; bytes }
let local_delete ~slot path = Local_delete { slot; path }
let slot_json slot = Json.string (Slot_name.to_text slot)
let path_json path = Json.string (Path.to_text path)

let to_json = function
  | Object_write { object_; confirm } ->
      Json_build.obj
        ([
           ("op", Json_build.string "object-write");
           ("object", Object.json object_);
         ]
        @
        match confirm with
        | [] -> []
        | items ->
            [
              ( "confirm",
                Json.array
                  (List.map (fun m -> Json.string (Message.to_text m)) items) );
            ])
  | Object_delete { id; void } ->
      Json_build.obj
        [
          ("op", Json_build.string "object-delete");
          ("id", Content_id.to_json id);
          ("void", Content_id.to_json void);
        ]
  | Local_write { slot; path; bytes } ->
      Json_build.obj
        [
          ("op", Json_build.string "local-write");
          ("slot", slot_json slot);
          ("path", path_json path);
          ("content", Json.Hex_bytes.to_json bytes);
        ]
  | Local_delete { slot; path } ->
      Json_build.obj
        [
          ("op", Json_build.string "local-delete");
          ("slot", slot_json slot);
          ("path", path_json path);
        ]

let content_id_decoder =
  Json_build.option_decoder "not a content ID" Content_id.of_string
    Json_build.text_decoder

let confirm_decoder =
  Json_build.option_decoder "not a non-empty array"
    (function [] -> None | items -> Some items)
    (Json.Decode.array Json_build.message_decoder)

let object_write_decoder =
  let open Json.Decode in
  Json_build.option_decoder "not an object for .sinter/objects/"
    (fun (value, confirm) ->
      Option.bind (Sinter_ontology.Object.of_json value) (fun o ->
          object_write ?confirm o))
    (object_
       (let+ _ = required "op" value
        and+ value = required "object" value
        and+ confirm = optional "confirm" confirm_decoder in
        (value, confirm)))

let object_delete_decoder =
  let open Json.Decode in
  Json_build.option_decoder "not a withdrawable object and a void"
    (fun (id, void) -> object_delete ~id ~void)
    (object_
       (let+ _ = required "op" value
        and+ id = required "id" content_id_decoder
        and+ void = required "void" content_id_decoder in
        (id, void)))

let local_write_decoder =
  let open Json.Decode in
  object_
    (let+ _ = required "op" value
     and+ slot = required "slot" Json_build.slot_decoder
     and+ path = required "path" Json_build.path_decoder
     and+ bytes = required "content" hex_bytes in
     local_write ~slot path bytes)

let local_delete_decoder =
  let open Json.Decode in
  object_
    (let+ _ = required "op" value
     and+ slot = required "slot" Json_build.slot_decoder
     and+ path = required "path" Json_build.path_decoder in
     local_delete ~slot path)

let decoder =
  let open Json.Decode in
  let* op = member "op" Json_build.text_decoder in
  match op with
  | "object-write" -> object_write_decoder
  | "object-delete" -> object_delete_decoder
  | "local-write" -> local_write_decoder
  | "local-delete" -> local_delete_decoder
  | _ -> fail "not a store-write operation"

let of_json value = Json_build.run decoder value
