(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Path = Sinter_paths.Path
module Json = Sinter_json

type t =
  | Whole_file of Path.t
  | Span of {
      path : Path.t;
      slice : Text.slice option;
      start : Lines.position;
      after : Lines.position;
    }

type error =
  | Not_a_slice
  | Not_a_span
  | Inside_line_ending
  | Invalid_position
  | Inverted_positions

let text_of_ascii s = Result.value ~default:Text.empty (Text.decode s)
let key_line = text_of_ascii "line"
let key_column = text_of_ascii "column"
let key_start = text_of_ascii "start"
let key_after = text_of_ascii "after"
let key_path = text_of_ascii "path"
let key_span = text_of_ascii "span"
let json_int n = Option.value ~default:(Json.array []) (Json.integer n)

let json_object members =
  Option.value ~default:(Json.array []) (Json.object_ members)

let valid_position (pos : Lines.position) =
  pos.line >= 1
  && pos.line <= Json.max_integer
  && pos.column >= 1
  && pos.column <= Json.max_integer

let compare_position (a : Lines.position) (b : Lines.position) =
  let c = Int.compare a.line b.line in
  if c <> 0 then c else Int.compare a.column b.column

let equal_position (a : Lines.position) (b : Lines.position) =
  a.line = b.line && a.column = b.column

let is_inside_line_ending lines boundary (pos : Lines.position) =
  match Lines.line lines pos.line with
  | Some line -> boundary > line.to_
  | None -> false

let whole_file path = Whole_file path

(* @satisfies findings#give-location-positions@r1
   Validates that the slice is a body span with neither boundary inside a CRLF
   line ending, and records the 1-based start position and position after the
   location from Lines.boundary_position. *)
let of_slice path lines (slice : Text.slice) =
  if slice.from < 0 || slice.to_ < slice.from then Error Not_a_slice
  else
    match
      ( Lines.boundary_position lines slice.from,
        Lines.boundary_position lines slice.to_ )
    with
    | Some start, Some after ->
        if
          is_inside_line_ending lines slice.from start
          || is_inside_line_ending lines slice.to_ after
        then Error Inside_line_ending
        else Ok (Span { path; slice = Some slice; start; after })
    | _ ->
        if
          slice.from = 0
          && Text.has_byte_order_mark (Lines.text lines)
          && slice.to_ <= Text.length (Lines.text lines)
        then Error Not_a_span
        else Error Not_a_slice

let of_positions path ~start ~after =
  if not (valid_position start && valid_position after) then
    Error Invalid_position
  else if compare_position start after > 0 then Error Inverted_positions
  else Ok (Span { path; slice = None; start; after })

let boundary_of_position lines (pos : Lines.position) =
  match Lines.line lines pos.line with
  | Some line ->
      let boundary = line.from + pos.column - 1 in
      if boundary <= line.to_ then Some boundary else None
  | None ->
      let count = Lines.count lines in
      if pos.line = count + 1 && pos.column = 1 then
        let body = Text.body (Lines.text lines) in
        match Lines.line lines count with
        | None -> Some body.from
        | Some last -> if last.to_ < body.to_ then Some body.to_ else None
      else None

let slice_of_positions lines ~start ~after =
  if not (valid_position start && valid_position after) then
    Error Invalid_position
  else if compare_position start after > 0 then Error Inverted_positions
  else
    match
      (boundary_of_position lines start, boundary_of_position lines after)
    with
    | Some from, Some to_ -> Ok { Text.from; to_ }
    | _ -> Error Invalid_position

let from_positions path lines ~start ~after =
  Result.map
    (fun slice -> Span { path; slice = Some slice; start; after })
    (slice_of_positions lines ~start ~after)

let path = function Whole_file path -> path | Span { path; _ } -> path
let slice = function Whole_file _ -> None | Span { slice; _ } -> slice

(* @satisfies findings#give-location-positions@r1
   Returns the 1-based start position and position after a spanned location,
   and None for a whole-file location. *)
let start = function Whole_file _ -> None | Span { start; _ } -> Some start
let after = function Whole_file _ -> None | Span { after; _ } -> Some after

let positions = function
  | Whole_file _ -> None
  | Span { start; after; _ } -> Some (start, after)

let equal a b =
  match (a, b) with
  | Whole_file a, Whole_file b -> Path.equal a b
  | Span a, Span b ->
      Path.equal a.path b.path
      && equal_position a.start b.start
      && equal_position a.after b.after
  | Whole_file _, Span _ | Span _, Whole_file _ -> false

let compare a b =
  let c = Path.compare (path a) (path b) in
  if c <> 0 then c
  else
    match (a, b) with
    | Whole_file _, Whole_file _ -> 0
    | Whole_file _, Span _ -> -1
    | Span _, Whole_file _ -> 1
    | Span a, Span b ->
        let c = compare_position a.start b.start in
        if c <> 0 then c else compare_position a.after b.after

let position_to_json (pos : Lines.position) =
  json_object
    [ (key_line, json_int pos.line); (key_column, json_int pos.column) ]

let span_to_json ~start ~after =
  json_object
    [ (key_start, position_to_json start); (key_after, position_to_json after) ]

let to_json = function
  | Whole_file path ->
      json_object [ (key_path, Json.string (Path.to_text path)) ]
  | Span { path; start; after; _ } ->
      json_object
        [
          (key_path, Json.string (Path.to_text path));
          (key_span, span_to_json ~start ~after);
        ]

let positive_int what =
  Json.Decode.check
    (fun n ->
      if n >= 1 then Ok n
      else Error (Printf.sprintf "%s must be at least 1" what))
    Json.Decode.integer

let position_decoder =
  let open Json.Decode in
  object_
    (let+ line = required "line" (positive_int "line")
     and+ column = required "column" (positive_int "column") in
     { Lines.line; column })

let span_decoder =
  let open Json.Decode in
  check
    (fun (start, after) ->
      if compare_position start after <= 0 then Ok (start, after)
      else Error "the start position cannot come after the position after")
    (object_
       (let+ start = required "start" position_decoder
        and+ after = required "after" position_decoder in
        (start, after)))

let path_decoder =
  Json.Decode.check
    (fun text ->
      match Path.of_text text with
      | Ok path -> Ok path
      | Error _ -> Error "not a valid path")
    Json.Decode.string

let decoder =
  let open Json.Decode in
  object_
    (let+ path = required "path" path_decoder
     and+ span = optional "span" span_decoder in
     match span with
     | None -> Whole_file path
     | Some (start, after) -> Span { path; slice = None; start; after })

let of_json value = Json.Decode.run decoder value
