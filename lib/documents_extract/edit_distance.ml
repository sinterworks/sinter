(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Uchar_map = Map.Make (Uchar)

let uchars_of_utf8 s =
  let n = String.length s in
  let rec go i acc =
    if i >= n then Array.of_list (List.rev acc)
    else
      let d = String.get_utf_8_uchar s i in
      go (i + Uchar.utf_decode_length d) (Uchar.utf_decode_uchar d :: acc)
  in
  go 0 []

let min3 a b c = min (min a b) c

(* @satisfies documents#give-file-findings@r1
   True Damerau-Levenshtein edit distance over Unicode scalar values (insert,
   delete, substitute, or swap two adjacent characters, each acting on the text
   produced by preceding edits). *)
let distance a_str b_str =
  let a = uchars_of_utf8 a_str in
  let b = uchars_of_utf8 b_str in
  let m = Array.length a in
  let n = Array.length b in
  let d =
    Array.init (m + 1) (fun i ->
        Array.init (n + 1) (fun j -> if i = 0 then j else i))
  in
  let da = ref Uchar_map.empty in
  for i = 1 to m do
    let db = ref 0 in
    for j = 1 to n do
      let bj = b.(j - 1) in
      let k = Option.value ~default:0 (Uchar_map.find_opt bj !da) in
      let l = !db in
      let cost =
        if Uchar.equal a.(i - 1) bj then (
          db := j;
          0)
        else 1
      in
      let best =
        min3 (d.(i - 1).(j - 1) + cost) (d.(i).(j - 1) + 1) (d.(i - 1).(j) + 1)
      in
      let best =
        if k > 0 && l > 0 then
          min best (d.(k - 1).(l - 1) + (i - k - 1) + 1 + (j - l - 1))
        else best
      in
      d.(i).(j) <- best
    done;
    da := Uchar_map.add a.(i - 1) i !da
  done;
  d.(m).(n)

let sinter_tag_word_bodies =
  List.map
    (fun tw ->
      let s = Sinter_identifiers.Tag_word.to_string tw in
      String.sub s 1 (String.length s - 1))
    Sinter_identifiers.Tag_word.all

let is_near_sinter_tag_word word =
  Option.is_none (Sinter_identifiers.Tag_word.of_string word)
  &&
  let body = String.sub word 1 (String.length word - 1) in
  List.exists (fun target -> distance body target <= 2) sinter_tag_word_bodies

let is_sinter_or_near_tag_word word =
  Option.is_some (Sinter_identifiers.Tag_word.of_string word)
  || is_near_sinter_tag_word word
