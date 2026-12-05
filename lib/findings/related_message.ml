(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Json = Sinter_json

type t = { message : Message.t; place : (Slot_name.t * Location.t) option }

let text_of_ascii s = Result.value ~default:Text.empty (Text.decode s)
let key_message = text_of_ascii "message"
let key_tree = text_of_ascii "tree"
let key_location = text_of_ascii "location"

let json_object members =
  Option.value ~default:(Json.array []) (Json.object_ members)

let make message place = { message; place }
let message related = related.message
let place related = related.place

let equal_place (tree_a, loc_a) (tree_b, loc_b) =
  Slot_name.equal tree_a tree_b && Location.equal loc_a loc_b

let equal a b =
  Message.equal a.message b.message && Option.equal equal_place a.place b.place

let to_json related =
  match related.place with
  | None ->
      json_object
        [ (key_message, Json.string (Message.to_text related.message)) ]
  | Some (tree, location) ->
      json_object
        [
          (key_message, Json.string (Message.to_text related.message));
          (key_tree, Json.string (Slot_name.to_text tree));
          (key_location, Location.to_json location);
        ]

let compare a b = Json.compare_canonical (to_json a) (to_json b)

let message_decoder =
  Json.Decode.check
    (fun text ->
      match Message.of_text text with
      | Ok msg -> Ok msg
      | Error _ -> Error "not a valid message")
    Json.Decode.string

let slot_name_decoder =
  Json.Decode.check
    (fun text ->
      match Slot_name.of_text text with
      | Some slot -> Ok slot
      | None -> Error "not a valid slot name")
    Json.Decode.string

let decoder =
  let open Json.Decode in
  check
    (fun (msg, tree, location) ->
      match (tree, location) with
      | None, None -> Ok (make msg None)
      | Some tree, Some location -> Ok (make msg (Some (tree, location)))
      | Some _, None ->
          Error "a related message with a tree must also have a location"
      | None, Some _ ->
          Error "a related message with a location must also have a tree")
    (object_
       (let+ msg = required "message" message_decoder
        and+ tree = optional "tree" slot_name_decoder
        and+ location = optional "location" Location.decoder in
        (msg, tree, location)))

let of_json value = Json.Decode.run decoder value
