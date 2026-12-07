(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Bindings of the parameter [approval-kinds] ([approval#approval-kinds@r1]):
    the kinds of subject of approval that need approval by a person. *)

type t
(** A valid binding: a subset of the seven declared-item kinds. *)

val of_kind_words : Sinter_identifiers.Kind_word.t list -> t
(** [of_kind_words words] is the binding of the set of [words]. A word that
    occurs twice counts once. [of_kind_words []] is the empty binding, under
    which no kind needs approval. *)

val of_strings : string list -> t option
(** [of_strings words] is the binding of the set of [words], or [None] when an
    element of [words] is not one of the seven kind words. *)

val needs_approval : t -> Sinter_identifiers.Kind_word.t -> bool
(** [needs_approval binding kind] is [true] when [kind] is in [binding]. *)

val to_kind_words : t -> Sinter_identifiers.Kind_word.t list
(** [to_kind_words binding] is the kinds of [binding], each once, in the code
    point order of their words. *)
