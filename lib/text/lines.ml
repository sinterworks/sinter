(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = {
  text : Text.t;
  length : int;
  body_start : int;
  starts : int array;
  ends : int array;
  filled : int array;
}

type position = { line : int; column : int }
type index_error = Not_an_index | Byte_order_mark
type span_error = Not_a_slice | Not_a_span

let of_text text =
  let bytes = Text.encode text in
  let n = String.length bytes in
  let has_bom = Text.has_byte_order_mark text in
  let body_start_byte, body_start = if has_bom then (3, 1) else (0, 0) in
  let starts = ref [] and ends = ref [] in
  let line_start = ref body_start in
  let char_pos = ref body_start in
  let prev_was_cr = ref false in
  (* @satisfies text#give-lines@r1
     Scans UTF-8 bytes of the body in one linear pass, ending a line at each
     line feed (excluding an immediately preceding carriage return in the body)
     and omitting a trailing empty slice after a final line ending or an empty
     body. *)
  for i = body_start_byte to n - 1 do
    let b = Char.code bytes.[i] in
    if b land 0xC0 <> 0x80 then
      if b = 0x0A then (
        let line_end = if !prev_was_cr then !char_pos - 1 else !char_pos in
        starts := !line_start :: !starts;
        ends := line_end :: !ends;
        let next_start = !char_pos + 1 in
        line_start := next_start;
        char_pos := next_start;
        prev_was_cr := false)
      else (
        prev_was_cr := b = 0x0D;
        incr char_pos)
  done;
  let length = !char_pos in
  if !line_start < length then (
    starts := !line_start :: !starts;
    ends := length :: !ends);
  let starts = Array.of_list (List.rev !starts)
  and ends = Array.of_list (List.rev !ends) in
  (* @satisfies text#give-span-positions@r1
     Records for each line the last line at or before it that holds at least one
     character, or the first line when no such line exists, so span end
     positions resolve in logarithmic time. *)
  let filled = Array.copy starts in
  Array.iteri
    (fun i s ->
      filled.(i) <- (if ends.(i) > s || i = 0 then i else filled.(i - 1)))
    starts;
  { text; length; body_start; starts; ends; filled }

let text lines = lines.text
let count lines = Array.length lines.starts
let slice_of lines i = { Text.from = lines.starts.(i); to_ = lines.ends.(i) }

(* @satisfies text#give-lines@r1
   Returns every line of the text in 1-based line-number order with no missing
   or extra lines. *)
let all lines = List.init (count lines) (slice_of lines)

(* @satisfies text#give-lines@r1
   Returns the slice of the line with 1-based line number k, and None for any
   line number outside 1 to count lines. *)
let line lines k =
  if k < 1 || k > count lines then None else Some (slice_of lines (k - 1))

let last_start_at_or_before lines b =
  let rec search low high =
    if low >= high then low
    else
      let middle = (low + high + 1) / 2 in
      if lines.starts.(middle) <= b then search middle high
      else search low (middle - 1)
  in
  if count lines = 0 || lines.starts.(0) > b then -1
  else search 0 (count lines - 1)

(* @satisfies text#{give-character-positions@r1, give-span-positions@r1}
   Computes the 1-based line and column of a body boundary: inside a line it
   gives that line and (b - start) + 1; between CR and LF of a CRLF line ending
   it gives that line and its end column; at the end of an empty or
   line-ending-terminated body it gives line (count + 1), column 1. *)
let boundary_position_unchecked lines b =
  let i = last_start_at_or_before lines b in
  let beyond = { line = count lines + 1; column = 1 } in
  if i < 0 then beyond
  else if b <= lines.ends.(i) then
    { line = i + 1; column = b - lines.starts.(i) + 1 }
  else if b < lines.length then
    { line = i + 1; column = lines.ends.(i) - lines.starts.(i) + 1 }
  else beyond

let boundary_position lines b =
  if b < lines.body_start || b > lines.length then None
  else Some (boundary_position_unchecked lines b)

(* @satisfies text#give-character-positions@r1
   Maps a 1-based character index in the body to the position of the boundary
   immediately before it, rejecting out-of-range indices and a leading byte
   order mark. *)
let character_position lines index =
  if index < 1 || index > lines.length then Error Not_an_index
  else if index <= lines.body_start then Error Byte_order_mark
  else Ok (boundary_position_unchecked lines (index - 1))

(* @satisfies text#give-span-positions@r1
   Maps a span slice in the body to its start position at slice.from and its end
   position at the boundary after the last character index of the span belonging
   to a line, or to start when no character index of the span belongs to a line.
*)
let span lines (slice : Text.slice) =
  if slice.from < 0 || slice.to_ < slice.from || slice.to_ > lines.length then
    Error Not_a_slice
  else if slice.from < lines.body_start then Error Not_a_span
  else
    let start = boundary_position_unchecked lines slice.from in
    match last_start_at_or_before lines (slice.to_ - 1) with
    | -1 -> Ok (start, start)
    | i ->
        let last = min slice.to_ lines.ends.(lines.filled.(i)) in
        Ok (start, boundary_position_unchecked lines (max slice.from last))
