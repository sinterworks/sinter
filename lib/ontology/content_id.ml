(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type t = string

let hex_length = 32

let of_string s =
  if Sinter_identifiers.Content_id.is_content_id s then Some s else None

(* @cites ontology#content-id@r1
   The content ID joins the object kind word, `:`, and slice `(0, 32)` of the
   content hash. *)
let of_hash kind (hash : Sinter_hashes.Hash.t) =
  Object_kind.to_string kind ^ ":" ^ String.sub (hash :> string) 0 hex_length

let to_string id = id
let kind_word id = String.sub id 0 (String.length id - hex_length - 1)
let object_kind id = Object_kind.of_string (kind_word id)
let hex id = String.sub id (String.length id - hex_length) hex_length

let object_path_string id =
  let digits = hex id in
  ".sinter/objects/" ^ String.sub digits 0 2 ^ "/" ^ digits ^ ".json"

let compare = String.compare
let equal = String.equal
let to_json id = Rules.string id

let of_json = function
  | Sinter_json.String text -> of_string (Text.encode text)
  | _ -> None
