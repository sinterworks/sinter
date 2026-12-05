(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Locations and their positions, as the design [findings@r1] defines them.

    A location identifies a file in a tree, either as a whole file or as a span
    of valid UTF-8 text whose start boundary and end boundary do not lie inside
    a CRLF line ending. A location without a span has no start position and no
    position after it. A location with a span has a 1-based start position and a
    1-based position after the location. *)

open Sinter_text

(** A location in a tree. *)
type t = private
  | Whole_file of Sinter_paths.Path.t
      (** a whole file with no span, no start position, and no position after *)
  | Span of {
      path : Sinter_paths.Path.t;  (** the valid path of the file *)
      slice : Text.slice option;
          (** the validated slice in the file's text, when constructed from file
              lines *)
      start : Lines.position;  (** the 1-based start position of the location *)
      after : Lines.position;  (** the 1-based position after the location *)
    }

type error =
  | Not_a_slice  (** the boundaries do not form a slice of the text *)
  | Not_a_span
      (** the slice starts before the body of the text, such as at boundary 0 on
          a text with a byte order mark *)
  | Inside_line_ending
      (** the start boundary or the end boundary lies between the carriage
          return and the line feed of a CRLF line ending *)
  | Invalid_position
      (** a position has a line or column outside [1..Sinter_json.max_integer],
          or does not identify a valid boundary in the text *)
  | Inverted_positions
      (** the start position comes after the position after the location *)

val whole_file : Sinter_paths.Path.t -> t
(** [whole_file path] is the location without a span at [path]. *)

val of_slice : Sinter_paths.Path.t -> Lines.t -> Text.slice -> (t, error) result
(** [of_slice path lines slice] is [Ok location] when [slice] is a valid span of
    [lines] whose start boundary and end boundary do not lie inside a CRLF line
    ending. The start position is the position of [slice.from] and the position
    after the location is the position of [slice.to_]. It is [Error] otherwise,
    with [Not_a_slice], [Not_a_span], or [Inside_line_ending]. *)

val of_positions :
  Sinter_paths.Path.t ->
  start:Lines.position ->
  after:Lines.position ->
  (t, error) result
(** [of_positions path ~start ~after] is [Ok location] when [start] and [after]
    have 1-based line and column numbers within [1..Sinter_json.max_integer] and
    [start] does not come after [after]. It is [Error] otherwise, with
    [Invalid_position] or [Inverted_positions]. *)

val slice_of_positions :
  Lines.t ->
  start:Lines.position ->
  after:Lines.position ->
  (Text.slice, error) result
(** [slice_of_positions lines ~start ~after] is [Ok slice] for the unique span
    of [lines] whose start boundary has position [start], whose end boundary has
    position [after], and whose boundaries do not lie inside a CRLF line ending.
    It is [Error Invalid_position] when either position is outside
    [1..Sinter_json.max_integer] or identifies no valid boundary in [lines], and
    [Error Inverted_positions] when [start] comes after [after]. *)

val from_positions :
  Sinter_paths.Path.t ->
  Lines.t ->
  start:Lines.position ->
  after:Lines.position ->
  (t, error) result
(** [from_positions path lines ~start ~after] is [Ok location] for the unique
    location from [start] to [after] at [path] in [lines], holding the resolved
    slice. It fails with the same errors as {!slice_of_positions}. *)

val path : t -> Sinter_paths.Path.t
(** [path location] is the valid path of [location]. *)

val slice : t -> Text.slice option
(** [slice location] is [Some slice] when [location] carries a slice, and [None]
    otherwise. *)

val start : t -> Lines.position option
(** [start location] is [Some pos] for a location with a span, where [pos] is
    its 1-based start position, and [None] for a location without a span. *)

val after : t -> Lines.position option
(** [after location] is [Some pos] for a location with a span, where [pos] is
    the 1-based position after the location, and [None] for a location without a
    span. *)

val positions : t -> (Lines.position * Lines.position) option
(** [positions location] is [Some (start, after)] for a location with a span,
    and [None] for a location without a span. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] have equal paths and either both have
    no span or both have equal start positions and equal positions after the
    location, and [false] otherwise. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by path in code point order, with whole
    files before spans, then by start position and position after the location.
*)

val span_to_json : start:Lines.position -> after:Lines.position -> Sinter_json.t
(** [span_to_json ~start ~after] encodes a finding-span JSON object with members
    [start] and [after], each holding [line] and [column]. *)

val span_decoder : (Lines.position * Lines.position) Sinter_json.Decode.decoder
(** [span_decoder] decodes a finding-span JSON object as
    [dataflow#finding-record@r1] defines it, checking exact keys, 1-based
    positions, and ordering. *)

val to_json : t -> Sinter_json.t
(** [to_json location] encodes [location] as a finding-location JSON object as
    [dataflow#finding-record@r1] defines it. *)

val decoder : t Sinter_json.Decode.decoder
(** [decoder] decodes a finding-location JSON object as
    [dataflow#finding-record@r1] defines it. *)

val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
(** [of_json value] runs {!decoder} on [value]. *)
