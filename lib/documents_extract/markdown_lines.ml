(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type line_info = { slice : Text.slice; text_line : int option }

type t = {
  lines : line_info array;
  front_matter_end : int option;
  markdown_slice : Text.slice;
  first_markdown_line : int;
}

let make_line_info ~from ~to_ ~cur_text_line =
  let text_line = if from < to_ then Some cur_text_line else None in
  { slice = { Text.from; to_ }; text_line }

let split_lines indexed =
  let text = Text.Indexed.text indexed in
  let s = Text.encode text in
  let byte_len = String.length s in
  let body = Text.Indexed.body indexed in
  let body_start_byte = if body.from = 1 then 3 else 0 in
  let rec go byte cur_boundary line_start_boundary cur_text_line acc =
    if byte >= byte_len then
      let end_boundary = Text.Indexed.length indexed in
      if end_boundary > line_start_boundary then
        let info =
          make_line_info ~from:line_start_boundary ~to_:end_boundary
            ~cur_text_line
        in
        Array.of_list (List.rev (info :: acc))
      else Array.of_list (List.rev acc)
    else
      match s.[byte] with
      | '\n' ->
          let info =
            make_line_info ~from:line_start_boundary ~to_:cur_boundary
              ~cur_text_line
          in
          let next_boundary = cur_boundary + 1 in
          go (byte + 1) next_boundary next_boundary (cur_text_line + 1)
            (info :: acc)
      | '\r' ->
          let info =
            make_line_info ~from:line_start_boundary ~to_:cur_boundary
              ~cur_text_line
          in
          if byte + 1 < byte_len && s.[byte + 1] = '\n' then
            let next_boundary = cur_boundary + 2 in
            go (byte + 2) next_boundary next_boundary (cur_text_line + 1)
              (info :: acc)
          else
            let next_boundary = cur_boundary + 1 in
            go (byte + 1) next_boundary next_boundary cur_text_line (info :: acc)
      | _ ->
          let d = String.get_utf_8_uchar s byte in
          go
            (byte + Uchar.utf_decode_length d)
            (cur_boundary + 1) line_start_boundary cur_text_line acc
  in
  go body_start_byte body.from body.from 1 []

let front_matter_head indexed (slice : Text.slice) =
  match Text.Indexed.sub indexed slice with
  | None -> None
  | Some t ->
      let s = Text.encode t in
      let n = String.length s in
      if n >= 3 then
        let head = String.sub s 0 3 in
        let rec only_blanks i =
          i >= n || ((s.[i] = ' ' || s.[i] = '\t') && only_blanks (i + 1))
        in
        if (String.equal head "+++" || String.equal head "---") && only_blanks 3
        then Some head
        else None
      else None

let find_front_matter indexed lines =
  let count = Array.length lines in
  if count < 2 then None
  else
    match front_matter_head indexed lines.(0).slice with
    | None -> None
    | Some head ->
        let rec search k =
          if k >= count then None
          else
            match front_matter_head indexed lines.(k).slice with
            | Some h when String.equal h head -> Some k
            | _ -> search (k + 1)
        in
        search 1

let ending_after indexed boundary =
  let text = Text.Indexed.text indexed in
  let s = Text.encode text in
  let byte_len = String.length s in
  match Text.Indexed.byte_of_boundary indexed boundary with
  | None -> Text.Indexed.length indexed
  | Some byte ->
      if byte >= byte_len then Text.Indexed.length indexed
      else if s.[byte] = '\n' then boundary + 1
      else if s.[byte] = '\r' then
        if byte + 1 < byte_len && s.[byte + 1] = '\n' then boundary + 2
        else boundary + 1
      else Text.Indexed.length indexed

let of_indexed indexed =
  let lines = split_lines indexed in
  let total_len = Text.Indexed.length indexed in
  let front_matter_end = find_front_matter indexed lines in
  let markdown_slice, first_markdown_line =
    match front_matter_end with
    | None -> ({ Text.from = 0; to_ = total_len }, 0)
    | Some close_idx ->
        let start = ending_after indexed lines.(close_idx).slice.to_ in
        ({ Text.from = start; to_ = total_len }, close_idx + 1)
  in
  { lines; front_matter_end; markdown_slice; first_markdown_line }

let slices md = Array.map (fun l -> l.slice) md.lines
let text_lines md = Array.map (fun l -> l.text_line) md.lines
