(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Transitive in-force successors of retired declared items
    ([lifecycle#successor@r1], [lifecycle#give-successors@r1]). *)

type edge = {
  source : int;  (** the 0-based index of the source declared item *)
  cited : int;  (** the 0-based index of the cited declared item *)
  effective : bool;
      (** [true] when the [supersedes] edge is effective
          ([ontology#effective-supersedes-edge@r1]) *)
}
(** One fitting [supersedes] edge between two declared items of a tree. *)

type t
(** The direct-replacement graph and in-force state of one tree. *)

val compute : in_force:bool array -> edges:edge list -> t
(** [compute ~in_force ~edges] builds the successor structure for a tree of
    [Array.length in_force] declared items. Element [i] of [in_force] is [true]
    when item [i] is in force and [false] when item [i] is retired. Each element
    of [edges] with [effective = true] records that [source] directly replaces
    [cited]; elements with [effective = false] have no effect.

    @raise Invalid_argument
      when any element of [edges] has [source] or [cited] outside
      [0 .. Array.length in_force - 1]. *)

val of_item : t -> int -> int list
(** [of_item graph item] is the 0-based indexes of the in-force successors of
    declared item [item], each once, in increasing numerical order. It is [[]]
    when [item] is in force or when no chain of effective direct replacements
    through retired intermediate items reaches an in-force item. The traversal
    uses constant call-stack space.

    @raise Invalid_argument
      when [item] is outside the declared items of [graph]. *)

val has_successor : t -> int -> bool
(** [has_successor graph item] is [true] when {!of_item}[ graph item] is
    non-empty, and [false] otherwise.

    @raise Invalid_argument
      when [item] is outside the declared items of [graph]. *)
