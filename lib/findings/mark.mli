(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Marks of locations, as the design [findings@r1] defines them.

    Let S be a location with a span in a tree, and let b be the start boundary
    of S's span. When b is a boundary of no line, S has no mark. Otherwise, let
    L be the line of which b is a boundary. A mark of S pairs a location M in
    that tree with a message, where M has the same valid path as S, M has a
    span, and both the start boundary and the end boundary of M's span are
    boundaries of S's span and boundaries of L. *)

open Sinter_text

type t
(** A mark of a location. *)

type error =
  | No_span  (** the marked location has no span *)
  | No_line
      (** the start boundary of the marked location's span is a boundary of no
          line *)
  | Invalid_location of Location.error
      (** the mark boundaries or positions do not form a valid location, or the
          marked location's positions do not resolve to a valid span in the
          file's lines or disagree with its stored slice *)
  | Outside
      (** the mark span does not stay within the marked location's span and its
          start line *)

val make : Location.t -> Lines.t -> Text.slice -> Message.t -> (t, error) result
(** [make marked lines slice message] is [Ok mark] when the location with the
    path of [marked] and the span [slice] in [lines], paired with [message], is
    a mark of [marked]. [lines] must be the line index of the marked location's
    file. [make] resolves [marked]'s positions in [lines], rejects a stored
    slice that disagrees with that resolved span, and checks that [slice] lies
    within both the resolved span and its start line. It is [Error] otherwise,
    with the first of these faults that holds: [No_span], [No_line],
    [Invalid_location], [Outside]. *)

val of_positions :
  Location.t ->
  start:Lines.position ->
  after:Lines.position ->
  Message.t ->
  (t, error) result
(** [of_positions marked ~start ~after message] is [Ok mark] when [marked] has a
    span and [(start, after)] satisfies the finding-mark position rules of
    [dataflow#finding-record@r1] relative to [marked]. Those rules require both
    [start] and [after] to lie on [marked]'s start line,
    [start.column >= marked.start.column], and
    [after.column <= marked.after.column] when [marked] ends on its start line.
    Without the file's text, [of_positions] enforces only those position rules
    and cannot detect a start boundary of [marked] that lies on no line. It is
    [Error] otherwise, with [No_span], [Invalid_location], or [Outside]. *)

val marked : t -> Location.t
(** [marked mark] is the location that [mark] marks. *)

val location : t -> Location.t
(** [location mark] is the location of [mark]. *)

val message : t -> Message.t
(** [message mark] is the message of [mark]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when the marked locations of [a] and [b] are equal,
    their mark locations are equal, and their messages are equal, and [false]
    otherwise. *)

val to_json : t -> Sinter_json.t
(** [to_json mark] encodes [mark] as a finding-mark JSON object holding [span]
    and [message], as [dataflow#finding-record@r1] defines it. *)

val of_json :
  Location.t -> Sinter_json.t -> (t, Sinter_json.Decode.error) result
(** [of_json marked value] decodes a finding-mark JSON object for [marked] as
    [dataflow#finding-record@r1] defines it. *)
