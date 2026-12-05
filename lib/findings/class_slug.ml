(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type t = Text.t

let of_text text =
  if Sinter_identifiers.Slug_form.is_ack_class (Text.encode text) then Some text
  else None

let to_text slug = slug

let namespace slug =
  let bytes = Text.encode slug in
  match String.index_opt bytes '/' with
  | None -> None
  | Some slash ->
      Some
        (Result.value ~default:Text.empty
           (Text.decode (String.sub bytes 0 slash)))

let equal = Text.equal
let compare = Text.compare
