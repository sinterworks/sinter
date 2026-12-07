(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type format = Sha1 | Sha256
type t = string

let hex_length = function Sha1 -> 40 | Sha256 -> 64
let lower_hex = function '0' .. '9' | 'a' .. 'f' -> true | _ -> false

let of_hex format text =
  if String.length text = hex_length format && String.for_all lower_hex text
  then Some text
  else None

let of_raw format bytes =
  if String.length bytes * 2 = hex_length format then
    Some
      (String.concat ""
         (List.init (String.length bytes) (fun k ->
              Printf.sprintf "%02x" (Char.code bytes.[k]))))
  else None

let to_hex id = id
let equal = String.equal
let compare = String.compare
