(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

let rec drop_leading = function
  | ".." :: rest -> drop_leading rest
  | rest -> rest

let parts text =
  Text.encode text
  |> String.map (fun c -> if Char.equal c '\\' then '/' else c)
  |> String.split_on_char '/'
  |> List.filter (fun part ->
      not (String.equal part "" || String.equal part "."))
  |> drop_leading |> List.map Code_points.text

let rec drop n list =
  match list with _ :: rest when n > 0 -> drop (n - 1) rest | _ -> list

(* @satisfies junit#read-report-file@r1
   @satisfies junit#give-test-outcomes@r1
   The function compares the path parts of a text with the segments of a valid
   path from their ends, and it gives the length of the shorter sequence when
   that sequence equals the end of the longer one. *)
let match_length text path =
  let a = parts text and b = Sinter_paths.Path.segments path in
  let la = List.length a and lb = List.length b in
  let k = Int.min la lb in
  if la > 0 && List.equal Text.equal (drop (la - k) a) (drop (lb - k) b) then
    Some k
  else None
