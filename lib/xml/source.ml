(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type encoding = Utf_8 | Utf_16_be | Utf_16_le
type t = { bytes : string; encoding : encoding; start : int }

let detect bytes =
  if String.starts_with ~prefix:"\xFE\xFF" bytes then
    { bytes; encoding = Utf_16_be; start = 2 }
  else if String.starts_with ~prefix:"\xFF\xFE" bytes then
    { bytes; encoding = Utf_16_le; start = 2 }
  else if String.starts_with ~prefix:"\xEF\xBB\xBF" bytes then
    { bytes; encoding = Utf_8; start = 3 }
  else { bytes; encoding = Utf_8; start = 0 }

type fault = Not_decodable of int | Not_a_character of int

let invalid = 0

let decode_utf_16 ~le bytes i =
  let unit j =
    if le then String.get_uint16_le bytes j else String.get_uint16_be bytes j
  in
  let n = String.length bytes in
  if i + 1 >= n then invalid
  else
    let u = unit i in
    if u >= 0xD800 && u <= 0xDBFF then
      if i + 3 < n then
        let v = unit (i + 2) in
        if v >= 0xDC00 && v <= 0xDFFF then
          ((0x10000 + ((u - 0xD800) lsl 10) + (v - 0xDC00)) lsl 3) lor 4
        else invalid
      else invalid
    else if u >= 0xDC00 && u <= 0xDFFF then invalid
    else (u lsl 3) lor 2

let decode_utf_8 bytes i =
  let d = String.get_utf_8_uchar bytes i in
  if Uchar.utf_decode_is_valid d then
    (Uchar.to_int (Uchar.utf_decode_uchar d) lsl 3)
    lor Uchar.utf_decode_length d
  else invalid

let decode t i =
  match t.encoding with
  | Utf_8 -> decode_utf_8 t.bytes i
  | Utf_16_be -> decode_utf_16 ~le:false t.bytes i
  | Utf_16_le -> decode_utf_16 ~le:true t.bytes i

let check t =
  let n = String.length t.bytes in
  let rec go i =
    if i = n then None
    else
      let d = decode t i in
      if d = invalid then Some (Not_decodable i)
      else if Chars.is_char (d lsr 3) then go (i + (d land 7))
      else Some (Not_a_character i)
  in
  go t.start
