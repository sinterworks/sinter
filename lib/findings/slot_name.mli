(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Tree slot names, as the design [dataflow@r1] defines them.

    A slot name matches the production [segment] of the design [identifiers@r1]:
    one or more ASCII letters and ASCII digits, with at most one [-], [_], or
    [.] between any two of them. A finding uses a slot name to identify the tree
    in which a condition or a related location lives. *)

open Sinter_text

type t
(** A valid tree slot name. *)

val of_text : Text.t -> t option
(** [of_text text] is [Some slot] when [text] matches the production [segment],
    and [slot] then holds [text]. It is [None] otherwise. *)

val to_text : t -> Text.t
(** [to_text slot] is the text of [slot]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when the texts of [a] and [b] are equal texts, and
    [false] otherwise. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)
