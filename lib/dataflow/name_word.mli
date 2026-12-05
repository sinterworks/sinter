(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Object kind words, as [identifiers#content-id@r1] defines the production
    [object-kind-word]: a [bare-kind-word], or a namespace name, [/], and a
    [bare-kind-word], where the namespace name is not [sinter]. *)

type t
(** An object kind word. *)

val of_string : string -> t option
(** [of_string s] is the word [s], or [None] when [s] is not an object kind
    word. *)

val to_string : t -> string
(** [to_string w] is the text of [w]. *)

val namespace : t -> string option
(** [namespace w] is [Some ns] when [w] is [ns/name], and [None] when [w] has no
    [/]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are the same text. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)
