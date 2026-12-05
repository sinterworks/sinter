(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Reference model for lines, positions, locations, subjects, and messages of
    the designs [text@r1] and [findings@r1], over texts as lists of Unicode
    scalar values. *)

type text = Uchar.t list
(** A text: its characters in order. *)

val body_start : text -> int
(** [body_start t] is the boundary where the body of [t] starts. *)

val lines : text -> (int * int) list
(** [lines t] is the lines of [t], each as the boundaries where it starts and
    ends, in 1-based line-number order. *)

val inside_line_ending : text -> int -> bool
(** [inside_line_ending t b] holds when a CRLF line ending of [t] starts before
    [b] and ends after [b]. *)

val position : text -> int -> int * int
(** [position t b] is the 1-based [(line, column)] position of the boundary [b]
    of the body of [t]. *)

val location_boundaries : text -> int list
(** [location_boundaries t] is the boundaries of the body of [t] that are not
    inside a line ending, in increasing order. *)

val boundary_of_position : text -> int * int -> int option
(** [boundary_of_position t pos] is the boundary of {!location_boundaries} whose
    position is [pos], or [None] when no such boundary exists. *)

val line_of_boundary : text -> int -> (int * int) option
(** [line_of_boundary t b] is the line of [t] of which [b] is a boundary, or
    [None] when [b] is a boundary of no line. *)

val is_subject : text -> bool
(** [is_subject t] holds when [t] matches the production [subject] of
    [identifiers#ack-line@r1] and holds no line feed. *)

val is_message : text -> bool
(** [is_message t] holds when [t] is non-empty and holds no line feed and no
    carriage return. *)

val of_string : string -> text
(** [of_string bytes] is the Unicode scalar values of the valid UTF-8 [bytes].
*)

val to_string : text -> string
(** [to_string t] is the UTF-8 encoding of [t]. *)

val to_text : text -> Sinter_text.Text.t
(** [to_text t] is the {!Sinter_text.Text.t} of [t]. *)

val print : text -> string
(** [print t] formats [t] for diagnostic output, escaping characters outside
    printable ASCII. *)
