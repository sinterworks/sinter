(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type span = { slice : Text.slice; at : Lines.position; after : Lines.position }

let span_of_slice lines (slice : Text.slice) =
  match
    ( Lines.boundary_position lines slice.from,
      Lines.boundary_position lines slice.to_ )
  with
  | Some at, Some after -> Some { slice; at; after }
  | _ -> None

let location_of_span path lines (s : span) =
  match Sinter_findings.Location.of_slice path lines s.slice with
  | Ok loc -> loc
  | Error _ -> invalid_arg "Origin.location_of_span: invalid span slice"

let text_of_valid_utf8 s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "expected valid UTF-8 text"

type piece = { src_from : int; file_from : int }
type source = { text : Text.t; indexed : Text.Indexed.t; pieces : piece array }

let sub_or_empty indexed slice =
  Option.value ~default:Text.empty (Text.Indexed.sub indexed slice)

let of_file_slice file_indexed (slice : Text.slice) =
  let t = sub_or_empty file_indexed slice in
  let idx = Text.Indexed.of_text t in
  let pieces = [| { src_from = 0; file_from = slice.from } |] in
  { text = t; indexed = idx; pieces }

let join_file_slices file_indexed (slices : Text.slice list) =
  let rec go pos texts acc = function
    | [] -> (List.rev texts, Array.of_list (List.rev acc))
    | (s : Text.slice) :: rest ->
        let piece_text = Text.encode (sub_or_empty file_indexed s) in
        let len = s.to_ - s.from in
        let piece = { src_from = pos; file_from = s.from } in
        go (pos + len + 1) (piece_text :: texts) (piece :: acc) rest
  in
  let texts, pieces = go 0 [] [] slices in
  let t = text_of_valid_utf8 (String.concat "\n" texts) in
  { text = t; indexed = Text.Indexed.of_text t; pieces }

let piece_at src b =
  let rec go i found =
    if i >= Array.length src.pieces then found
    else
      let p = src.pieces.(i) in
      if p.src_from <= b then go (i + 1) (Some p) else found
  in
  go 0 None

let join_sub_slices src (slices : Text.slice list) =
  let rec go pos texts acc = function
    | [] -> (List.rev texts, Array.of_list (List.rev acc))
    | (s : Text.slice) :: rest ->
        let piece_text = Text.encode (sub_or_empty src.indexed s) in
        let len = s.to_ - s.from in
        let acc =
          match piece_at src s.from with
          | Some p -> { src_from = pos; file_from = p.file_from } :: acc
          | None -> acc
        in
        go (pos + len + 1) (piece_text :: texts) acc rest
  in
  let texts, pieces = go 0 [] [] slices in
  let t = text_of_valid_utf8 (String.concat "\n" texts) in
  { text = t; indexed = Text.Indexed.of_text t; pieces }

let text src = src.text
let indexed src = src.indexed

let origin_slice src (sub : Text.slice) =
  match (piece_at src sub.from, piece_at src sub.to_) with
  | Some p1, Some p2 ->
      Some
        {
          Text.from = p1.file_from + (sub.from - p1.src_from);
          to_ = p2.file_from + (sub.to_ - p2.src_from);
        }
  | _ -> None

let file_lines_of_slice file_lines src (sub : Text.slice) =
  match origin_slice src sub with
  | None -> []
  | Some { Text.from = f_from; to_ = f_to } ->
      let n_lines = Array.length file_lines in
      let rec search lo hi =
        if lo >= hi then lo
        else
          let mid = (lo + hi) / 2 in
          if file_lines.(mid).Text.to_ <= f_from then search (mid + 1) hi
          else search lo mid
      in
      let rec collect idx acc =
        if idx >= n_lines || file_lines.(idx).Text.from >= f_to then
          List.rev acc
        else collect (idx + 1) (idx :: acc)
      in
      collect (search 0 n_lines) []
