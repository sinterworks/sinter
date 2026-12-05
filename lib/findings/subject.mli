(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Subjects of findings, as the design [findings@r1] defines them.

    The subject of a finding is a text that names what the finding is about. It
    matches the production [subject] of [identifiers#ack-line@r1], and it holds
    no line feed (U+000A). A subject is non-empty, and its first character and
    its last character are neither a space (U+0020) nor a horizontal tab
    (U+0009). A subject can hold a carriage return, an interior space or tab,
    and U+0000. *)

open Sinter_text

type t
(** A subject of a finding. *)

type error =
  | Empty  (** the text is empty *)
  | Blank_start  (** the first character of the text is a space or a tab *)
  | Blank_end  (** the last character of the text is a space or a tab *)
  | Line_feed of { place : int }
      (** the text holds a line feed at 1-based character index [place] *)

val of_text : Text.t -> (t, error) result
(** [of_text text] is [Ok subject] when [text] is a valid finding subject, and
    [subject] then holds [text]. It is [Error] otherwise, with the first of
    these faults that holds: [Empty], [Blank_start], [Blank_end], and
    [Line_feed] for the lowest 1-based character index of [text] that holds a
    line feed. *)

val of_path : Sinter_paths.Path.t -> t
(** [of_path path] is the path-finding subject of [path]: the text of [path]
    used directly as a finding subject ([findings#path-finding-subject@r1]). *)

val to_text : t -> Text.t
(** [to_text subject] is the text of [subject]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when the texts of [a] and [b] are equal texts, and
    [false] otherwise. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)
