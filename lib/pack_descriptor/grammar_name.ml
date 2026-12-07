(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = string

(* @satisfies packs#read-descriptor@r1
   A grammar name starts with a lower-case ASCII letter and holds only
   lower-case ASCII letters, ASCII digits, and [_]. *)
let of_string text =
  if
    text <> ""
    && Forms.lower text.[0]
    && String.for_all (fun c -> Forms.lower c || Forms.digit c || c = '_') text
  then Some text
  else None

let equal = String.equal
let compare = String.compare
