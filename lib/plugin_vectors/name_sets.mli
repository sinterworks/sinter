(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The name sets of the items of one tree ([documents#name-set@r1]), the owners
    of vector files ([vectors#vector-file@r1]), and the items that the owners
    hold ([documents#tree-containment@r1]). The rules of the sets are those of
    {!Item}. *)

type t
(** The name sets of an array of items. *)

val make : Item.t array -> t
(** [make items] is the name sets of [items]. An item has the position of its
    index in [items]. *)

val eligible : t -> int -> bool
(** [eligible sets i] is [true] when the item at position [i] is eligible for a
    vector file: a design or a top-level specification that is the only item of
    the shared set with its name, or a specification of a design [D] such that
    [D] is the only item of the shared set with its name and that item is a
    design, and the specification is the only item of the set of [D] with its
    name.

    @raise Invalid_argument when [i] is not a position. *)

val owner : t -> Sinter_text.Text.t -> int option
(** [owner sets name] is the position of the eligible item with the name [name],
    or [None] when no eligible item has that name. At most one eligible item has
    a given name. *)

val named : t -> Sinter_text.Text.t -> int list
(** [named sets name] is the positions of all items whose name is [name], in
    rising order. *)

val holds : t -> owner:int -> int -> bool
(** [holds sets ~owner i] is [true] when the item at position [owner] holds the
    item at position [i]: a design holds each item whose [design] is its name,
    and a specification holds each item whose [specification] is its name.

    @raise Invalid_argument when [owner] or [i] is not a position. *)
