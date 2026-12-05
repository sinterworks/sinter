(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Messages, as the design [findings@r1] defines them.

    A message is a non-empty text for people that holds no line feed (U+000A)
    and no carriage return (U+000D). The program that returns a message chooses
    the words of that message. *)

open Sinter_text

type t
(** A message. *)

type error =
  | Empty  (** the text is empty *)
  | Line_break of { place : int }
      (** the text holds a line feed or a carriage return at 1-based character
          index [place] *)

val of_text : Text.t -> (t, error) result
(** [of_text text] is [Ok message] when [text] is a message, and [message] then
    holds [text]. It is [Error Empty] when [text] is empty, and otherwise
    [Error (Line_break { place })] for the lowest 1-based character index of
    [text] that holds a line feed or a carriage return. *)

val to_text : t -> Text.t
(** [to_text message] is the text of [message]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when the texts of [a] and [b] are equal texts, and
    [false] otherwise. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)
