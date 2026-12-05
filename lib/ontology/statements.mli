(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The statements of a tree: accepted and counting voids
    ([ontology#object-withdrawal@r1], [object-store#accepted-record@r1]),
    withdrawn objects, accepted and counting judgments ([ontology#topic@r1],
    [approval#judgment-acceptance-rule@r1]), latest statements, and conflicts
    ([ontology#conflict@r1]).

    No result depends on the order of the input lists, or on [ts], [subject],
    [reason], or a member that no row names. A [by] matters only through
    {!Persons.includes}. *)

type t
(** The evaluated statements of one tree [T]. *)

val evaluate :
  persons:Persons.t -> objects:Object.t list -> base:Object.t list option -> t
(** [evaluate ~persons ~objects ~base] evaluates the statements of tree [T].
    [objects] is the canonical objects of the valid object files of [T]. [base]
    is [Some] of those of the base tree [B] when the check compares [T] with
    [B], and [None] otherwise. Only the statements of [objects] are statements
    of [T]; [base] serves only as part of the set [U = objects ∪ base] that void
    acceptance reads. The time grows with [n log n] for [n] objects and edges.
*)

val void_accepted : t -> Object.t -> bool
(** [void_accepted s v] is [true] when [v] is a ["void"] of [T] and, when [U]
    holds the object [X] that [v] withdraws and [X] is an ["approval"], a
    ["decline"], or an extension record with [v = 1], the set of [revises]
    targets of [v] equals that of [X]. It is [false] for every other object. *)

val void_counts : t -> Object.t -> bool
(** [void_counts s v] is [true] when [void_accepted s v] holds and
    {!Persons.includes} holds for the persons and the [by] of [v]. *)

val withdrawn : t -> Content_id.t -> bool
(** [withdrawn s id] is [true] when a counting void of [T] names [id] with its
    [withdraws] edge, whether or not [T] holds an object with [id]. *)

val judgment_accepted : t -> Object.t -> bool
(** [judgment_accepted s j] is [true] when [j] is an ["approval"] or a
    ["decline"] of [T] and, for each target [c] of its [revises] edges, [T]
    holds an ["approval"] or ["decline"] with content ID [c] and the same
    [judges] target as [j], or [withdrawn s c] holds. It does not read the
    persons, and it is [true] for a withdrawn judgment that meets this rule. *)

val judgment_counts : t -> Object.t -> bool
(** [judgment_counts s j] is [true] when [judgment_accepted s j] holds,
    [withdrawn s (Object.content_id j)] does not hold, and {!Persons.includes}
    holds for the persons and the [by] of [j]. *)

val latest : t -> Content_id.t -> Object.t list
(** [latest s topic] is the latest statements of [topic]: the counting judgments
    of [T] whose [judges] target is [topic] and that no counting judgment of
    [topic] names with a [revises] edge and no counting void whose [withdraws]
    target has the kind ["approval"] or ["decline"] names with a [revises] edge.
    The list is in code point order of content IDs. *)

val conflict : t -> Content_id.t -> bool
(** [conflict s topic] is [true] when [latest s topic] holds at least one
    ["approval"] and at least one ["decline"]. *)
