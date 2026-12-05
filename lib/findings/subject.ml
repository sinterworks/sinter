(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type t = Text.t
type error = Empty | Blank_start | Blank_end | Line_feed of { place : int }

let is_blank c = c = ' ' || c = '\t'

let of_text text =
  let bytes = Text.encode text in
  let n = String.length bytes in
  if n = 0 then Error Empty
  else if is_blank bytes.[0] then Error Blank_start
  else if is_blank bytes.[n - 1] then Error Blank_end
  else
    let rec check i place =
      if i = n then Ok text
      else
        let b = Char.code bytes.[i] in
        if b = 0x0A then Error (Line_feed { place = place + 1 })
        else
          let next_place = if b land 0xC0 <> 0x80 then place + 1 else place in
          check (i + 1) next_place
    in
    check 0 0

let of_path path = Sinter_paths.Path.to_text path
let to_text subject = subject
let equal = Text.equal
let compare = Text.compare
