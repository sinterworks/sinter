(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The declared items of one tree with their containment
    ([ontology#containment@r1]), as input to {!Approval_state.compute} and
    {!Retirement.compute}. An item is known by its position: the index of the
    item in the list that {!make} takes, from 0. Two declarations with the same
    content ID stay two items. *)

type item = {
  object_ : Object.t;  (** the canonical object of the declared item *)
  design : int option;  (** the position of the design that holds the item *)
  specification : int option;
      (** the position of the specification that holds the item *)
}
(** A declared item and the positions of the items that hold it. *)

type t
(** The declared items of one tree, with a valid containment. *)

val make : item list -> t option
(** [make items] is [Some] of the items when all of these conditions hold, and
    [None] otherwise:

    - each [object_] is a declared item;
    - each [design] is the position of an item of kind ["design"], and each
      [specification] is the position of an item of kind ["spec"];
    - a design and a decision record have neither [design] nor [specification];
    - a specification has no [specification];
    - an item with [specification = Some s] has the same [design] as the item at
      [s]. *)

val length : t -> int
(** [length items] is the number of items. *)

val get : t -> int -> item
(** [get items i] is the item at position [i].

    @raise Invalid_argument when [i] is outside [0 .. length items - 1]. *)

val kind : t -> int -> Sinter_identifiers.Kind_word.t
(** [kind items i] is the declared-item kind of the item at position [i].

    @raise Invalid_argument when [i] is outside [0 .. length items - 1]. *)

val deprecated : t -> int -> bool
(** [deprecated items i] is [true] when the member [status] of the item at
    position [i] holds ["deprecated"] ([ontology#deprecated-item@r1]).

    @raise Invalid_argument when [i] is outside [0 .. length items - 1]. *)
