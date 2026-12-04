(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Valid paths, as the design [files@r1] defines them.

    A valid path is a text that matches the production [path] and that neither
    starts nor ends with a space (U+0020) or a horizontal tab (U+0009). It is
    one or more path segments with [/] between each two of them. A path segment
    is a text that is not empty, that holds no [/], no U+0000, and no line feed
    (U+000A), and that is not [.] or [..]. The parts of a text are the texts
    that its [/] characters separate, in order, with numbers from 1: part 1 is
    the text before the first [/], and the last part is the text after the last
    [/]. *)

type t
(** A valid path. *)

type error =
  | Blank_edge
      (** the text starts or ends with a space (U+0020) or a horizontal tab
          (U+0009) *)
  | Empty_part of int
      (** part [k] is the empty text: the text is empty, starts with [/], ends
          with [/], or holds two [/] together *)
  | Dot_part of int  (** part [k] is [.] or [..] *)
  | Forbidden_character of int  (** part [k] holds U+0000 or a line feed *)

(* @satisfies conformance#reject-invalid-inputs@r1
   A text that is not a valid path gives its fault and no value of the type
   [t], so nothing that needs a valid path depends on it. *)
val of_text : Sinter_text.Text.t -> (t, error) result
(** [of_text text] is [Ok path] when [text] is a valid path, and [path] then
    holds [text]. It is [Error Blank_edge] when [text] starts or ends with a
    space or a horizontal tab. Otherwise it is [Error] with the fault of the
    part with the lowest number that is not a path segment, when such a part
    exists. The time is linear in the byte length of [text]. *)

val to_text : t -> Sinter_text.Text.t
(** [to_text path] is the text of [path]. *)

val segments : t -> Sinter_text.Text.t list
(** [segments path] is the path segments of [path], in the order of their
    numbers: the parts of the text of [path]. The list holds at least one
    element. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when the texts of [a] and [b] are equal texts, and
    [false] otherwise. Letter case matters, and no Unicode normalization
    applies. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts: it
    is negative when the text of [a] comes first, [0] when [equal a b] holds,
    and positive otherwise. *)
