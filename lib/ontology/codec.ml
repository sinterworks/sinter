(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_json
module Kind_word = Sinter_identifiers.Kind_word

let of_option message = function Some x -> Ok x | None -> Error message

let slot =
  Decode.check
    (fun t ->
      let s = Sinter_text.Text.encode t in
      if Sinter_identifiers.Slug_form.is_segment s then Ok s
      else Error "not a slot name")
    Decode.string

let content_id =
  Decode.check
    (fun t ->
      of_option "not a content ID"
        (Content_id.of_string (Sinter_text.Text.encode t)))
    Decode.string

let kind_word =
  Decode.check
    (fun t ->
      of_option "not a declared-item kind"
        (Kind_word.of_string (Sinter_text.Text.encode t)))
    Decode.string

let text = Decode.string

let declared_id kind id =
  match Content_id.object_kind id with
  | Some found ->
      Object_kind.equal found (Object_kind.core (Object_kind.of_kind_word kind))
  | None -> false

let run decoder value = Result.to_option (Decode.run decoder value)
