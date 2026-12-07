(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

let is_wsp c = c = ' ' || c = '\t'

let count_leading_wsp s =
  let n = String.length s in
  let rec go i = if i < n && is_wsp s.[i] then go (i + 1) else i in
  go 0

let has_non_wsp s = count_leading_wsp s < String.length s

let common_wsp_prefix a b =
  let len_a = String.length a in
  let rec go i = if i < len_a && a.[i] = b.[i] then go (i + 1) else i in
  String.sub a 0 (go 0)

let margin texts =
  let non_blank = List.filter has_non_wsp texts in
  match non_blank with
  | [] -> ""
  | first :: rest ->
      let init = String.sub first 0 (count_leading_wsp first) in
      List.fold_left common_wsp_prefix init rest

let slice_lines (all_lines : Text.slice array) (r : Text.slice) =
  let count = Array.length all_lines in
  let rec find_first lo hi =
    if lo >= hi then lo
    else
      let mid = (lo + hi) / 2 in
      let l = all_lines.(mid) in
      if l.to_ <= r.from then find_first (mid + 1) hi else find_first lo mid
  in
  let start_k = find_first 0 count in
  let rec collect k acc =
    if k >= count then List.rev acc
    else
      let l = all_lines.(k) in
      if l.from >= r.to_ then List.rev acc
      else if l.from = l.to_ then collect (k + 1) (l :: acc)
      else
        let ov = { Text.from = max r.from l.from; to_ = min r.to_ l.to_ } in
        collect (k + 1) (ov :: acc)
  in
  collect start_k []

let utf8_char_count s =
  let n = String.length s in
  let rec go i c =
    if i >= n then c
    else
      let d = String.get_utf_8_uchar s i in
      go (i + Uchar.utf_decode_length d) (c + 1)
  in
  go 0 0

let longest_tagged_prefix candidates s =
  List.fold_left
    (fun best (cand, tag) ->
      if String.starts_with ~prefix:cand s then
        match best with
        | None -> Some (cand, tag)
        | Some (b, _) ->
            if String.length cand > String.length b then Some (cand, tag)
            else best
      else best)
    None candidates

let longest_prefix candidates s =
  Option.map fst
    (longest_tagged_prefix (List.map (fun c -> (c, ())) candidates) s)

let slice_text indexed s =
  Text.encode (Option.value ~default:Text.empty (Text.Indexed.sub indexed s))

type comment_kind = Line_comment | Block_comment of string | No_sigil
type later_line = Stripped of Text.slice | Bare of Text.slice * string

let comment_lines indexed all_lines (sigils : Code_parse.comment_sigils)
    (node_slice : Text.slice) =
  let raw_lines = slice_lines all_lines node_slice in
  match raw_lines with
  | [] -> []
  | first :: rest ->
      let is_single = rest = [] in
      let first_str = slice_text indexed first in
      let lead_wsp = count_leading_wsp first_str in
      let after_wsp =
        String.sub first_str lead_wsp (String.length first_str - lead_wsp)
      in
      let first_slice = { first with from = first.from + lead_wsp } in
      let opener_candidates =
        List.map (fun s -> (s, Line_comment)) sigils.line
        @ List.map (fun (o, c) -> (o, Block_comment c)) sigils.block
      in
      let kind, first_slice, rem_str =
        match longest_tagged_prefix opener_candidates after_wsp with
        | None -> (No_sigil, first_slice, after_wsp)
        | Some (matched, kind) ->
            let char_len = utf8_char_count matched in
            let s' = { first_slice with from = first_slice.from + char_len } in
            let rem =
              String.sub after_wsp (String.length matched)
                (String.length after_wsp - String.length matched)
            in
            (kind, s', rem)
      in
      let first_slice =
        match kind with
        | Block_comment closing
          when is_single && String.ends_with ~suffix:closing rem_str ->
            { first_slice with to_ = first_slice.to_ - utf8_char_count closing }
        | _ -> first_slice
      in
      let total_rest = List.length rest in
      let process_later idx (sl : Text.slice) =
        let is_last = idx = total_rest - 1 in
        match kind with
        | Line_comment ->
            let s = slice_text indexed sl in
            let w = count_leading_wsp s in
            let after = String.sub s w (String.length s - w) in
            let sl' = { sl with from = sl.from + w } in
            let sl'' =
              match longest_prefix sigils.line after with
              | None -> sl'
              | Some matched ->
                  { sl' with from = sl'.from + utf8_char_count matched }
            in
            Stripped sl''
        | Block_comment closing -> (
            let s = slice_text indexed sl in
            let sl, s =
              if is_last && String.ends_with ~suffix:closing s then
                let c_chars = utf8_char_count closing in
                ( { sl with to_ = sl.to_ - c_chars },
                  String.sub s 0 (String.length s - String.length closing) )
              else (sl, s)
            in
            let w = count_leading_wsp s in
            let after = String.sub s w (String.length s - w) in
            match longest_prefix sigils.inner after with
            | Some matched ->
                let sl' =
                  { sl with from = sl.from + w + utf8_char_count matched }
                in
                Stripped sl'
            | None -> Bare (sl, s))
        | No_sigil ->
            let s = slice_text indexed sl in
            Bare (sl, s)
      in
      let later_tagged = List.mapi process_later rest in
      let bare_texts =
        List.filter_map
          (function Stripped _ -> None | Bare (_, s) -> Some s)
          later_tagged
      in
      let m = margin bare_texts in
      let m_chars = utf8_char_count m in
      let later_final =
        List.map
          (function
            | Stripped sl -> sl
            | Bare (sl, s) ->
                if String.starts_with ~prefix:m s then
                  { sl with from = sl.from + m_chars }
                else { sl with from = sl.from + count_leading_wsp s })
          later_tagged
      in
      first_slice :: later_final
