(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = { text : string; namespace : string option }

let of_string s =
  Option.map
    (fun (namespace, _) -> { text = s; namespace })
    (Sinter_identifiers.Content_id.split_object_kind_word s)

let to_string w = w.text
let namespace w = w.namespace
let equal a b = String.equal a.text b.text
let compare a b = String.compare a.text b.text
