(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The sets of names of a tree ([documents#name-set@r1]), derived from the
    records of the stream [declared-items]. *)

(** A set of names. *)
type t =
  | Shared  (** the shared set *)
  | Owned of Sinter_text.Text.t
      (** the set of the design or the top-level specification with this name *)

val of_item : Sinter_documents.Stream_records.Declared_item.t -> t option
(** [of_item item] is the set of names that holds [item]: the set of the
    [design] of [item] when [item] has one; otherwise the set of the
    [specification] of [item] when [item] has one; otherwise the shared set when
    [item] is a design or a decision, or when [item] is a [spec], [req],
    [schema], [atom], or [term] whose name is a slug. It is [None] for every
    other item. A slug owner is a design or a top-level specification, and the
    name of a slug owner is a slug, so every slug owner belongs to the shared
    set. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are both the shared set, or are the
    owned sets of equal names. *)
