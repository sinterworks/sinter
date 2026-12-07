(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = { text : string; path : Sinter_paths.Path.t }

let prefix = ".sinter/objects/"
let suffix = ".json"
let length = String.length prefix + 2 + 1 + 32 + String.length suffix
let is_hex c = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')

let hex_at s from count =
  let rec go i = i >= from + count || (is_hex s.[i] && go (i + 1)) in
  go from

(* @satisfies object-store#validate-object-paths@r1
   A text is an object path exactly when it has the length of an object path,
   starts with `.sinter/objects/`, holds two lowercase hex digits, `/`, 32
   lowercase hex digits, and `.json` in that order, and its two directory
   digits equal the first two file digits. *)
let is_object_path s =
  String.length s = length
  && String.starts_with ~prefix s
  && hex_at s 16 2
  && s.[18] = '/'
  && hex_at s 19 32 && String.ends_with ~suffix s
  && s.[16] = s.[19]
  && s.[17] = s.[20]

let make text = { text; path = Constant.path text }
let of_string s = if is_object_path s then Some (make s) else None

let of_path path =
  of_string (Sinter_text.Text.encode (Sinter_paths.Path.to_text path))

let of_hash (hash : Sinter_hashes.Hash.t) =
  let hash = (hash :> string) in
  make (prefix ^ String.sub hash 0 2 ^ "/" ^ String.sub hash 0 32 ^ suffix)

let of_content_id id = make (Sinter_ontology.Content_id.object_path_string id)
let of_object o = of_hash (Sinter_ontology.Object.content_hash o)
let to_path p = p.path
let to_string p = p.text
let hex p = String.sub p.text 19 32

let names p =
  [ ".sinter"; "objects"; String.sub p.text 16 2; String.sub p.text 19 37 ]

let equal a b = String.equal a.text b.text
let compare a b = String.compare a.text b.text
