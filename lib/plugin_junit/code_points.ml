(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

let text bytes =
  match Text.decode bytes with
  | Ok t -> t
  | Error _ -> invalid_arg "Code_points.text: the bytes are not UTF-8"

let of_string bytes =
  let n = String.length bytes in
  let rec go i acc =
    if i >= n then Array.of_list (List.rev acc)
    else
      let d = String.get_utf_8_uchar bytes i in
      go
        (i + Uchar.utf_decode_length d)
        (Uchar.to_int (Uchar.utf_decode_uchar d) :: acc)
  in
  go 0 []

let offsets bytes =
  let n = String.length bytes in
  let rec go i acc =
    if i >= n then Array.of_list (List.rev (i :: acc))
    else
      go
        (i + Uchar.utf_decode_length (String.get_utf_8_uchar bytes i))
        (i :: acc)
  in
  go 0 []
