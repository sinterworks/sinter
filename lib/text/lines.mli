(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The lines of a text, their line numbers, and the positions of its
    boundaries, characters, and spans, as the design [text@r1] defines them.

    A line ending is a line feed (U+000A) in the body, together with the
    immediately preceding carriage return (U+000D) when one lies in the body. No
    other character ends a line. An empty body has no lines, and a body ending
    with a line ending has no trailing empty line. *)

type t
(** The line index of one text. The value holds the text. *)

type position = { line : int; column : int }
(** A position: a 1-based line number and a 1-based column counting Unicode
    scalar values. *)

type index_error =
  | Not_an_index
      (** The integer is not a 1-based character index from 1 to [length text].
      *)
  | Byte_order_mark
      (** The index is 1 on a text that starts with a byte order mark (U+FEFF),
          which lies outside the body and has no position. *)

type span_error =
  | Not_a_slice  (** The pair of boundaries is not a slice of the text. *)
  | Not_a_span
      (** The slice is a slice of the text but not a span of its body because
          [from] is 0 on a text that starts with a byte order mark. *)

val of_text : Text.t -> t
(** [of_text text] scans the UTF-8 bytes of [text] in one linear pass and builds
    its line index. *)

val text : t -> Text.t
(** [text lines] is the text that {!of_text} took. *)

val count : t -> int
(** [count lines] is the number of lines of the text. The time is constant. *)

val all : t -> Text.slice list
(** [all lines] is the lines of the text as slices in 1-based line-number order:
    the [k]-th element is line [k]. It is [[]] when the text has no lines. *)

val line : t -> int -> Text.slice option
(** [line lines k] is [Some slice] for the line with 1-based line number [k], or
    [None] when [k] is less than 1 or greater than [count lines]. The time is
    constant. *)

val boundary_position : t -> int -> position option
(** [boundary_position lines boundary] is [Some pos] when [boundary] is a
    boundary of the body of the text, and [None] otherwise. The time is
    logarithmic in [count lines]. *)

val character_position : t -> int -> (position, index_error) result
(** [character_position lines index] is [Ok pos] where [pos] is the position of
    the character at 1-based character index [index] in the body of the text.
    The time is logarithmic in [count lines]. *)

val span : t -> Text.slice -> (position * position, span_error) result
(** [span lines slice] is [Ok (start, stop)] when [slice] is a span of the text.
    [start] is the position of [slice.from]. [stop] is the position of boundary
    [k], where [k] is the last 1-based character index of [slice] that belongs
    to a line, or [start] when no character index of [slice] belongs to a line.
    The time is logarithmic in [count lines]. *)
