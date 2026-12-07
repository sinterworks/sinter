(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Findings of the class [cycle] ([lifecycle#cycle-finding@r1],
    [lifecycle#give-cycle-findings@r1]). *)

type item = {
  name : Sinter_text.Text.t;  (** the item name of the declared item *)
  path : Sinter_paths.Path.t;  (** the valid path of the file of the item *)
  location : Sinter_findings.Location.t option;
      (** the slice location of the declaration tag line, when known *)
}
(** One declared item of a tree. *)

type edge = {
  kind : Sinter_ontology.Citation.kind;  (** the citation kind of the edge *)
  fits : bool;  (** [true] when the edge fits its kind *)
  source : int;  (** the 0-based index of the source item in the item array *)
  cited : int;  (** the 0-based index of the cited item in the item array *)
}
(** One citation edge between two declared items of a tree. *)

val compute :
  tree:Sinter_findings.Slot_name.t ->
  historical_paths:Historical_paths.t ->
  item array ->
  edge list ->
  Sinter_findings.Finding_parts.t list
(** [compute ~tree ~historical_paths items edges] is the findings of the class
    [cycle] of the tree slot [tree].

    A pair [(source, cited)] is a cycle step when an element of [edges] has
    [kind] equal to [Supersedes] or [Refines] and [fits = true]. An edge cycle
    is a maximal strongly connected set of declared items with at least two
    items or with a self-loop. The anchor member of an edge cycle is the member
    whose [name] comes first in code point order (breaking ties by [path] and
    [location]). Each edge cycle whose anchor member has a [path] that is not a
    historical file under [historical_paths] gives one finding with tree
    [Some tree], class ["cycle"], subject equal to the anchor's [name], the
    anchor's [location], a fixed message, no mark, no related message, and
    [ackable = false].

    The computation uses an iterative strongly connected components algorithm
    with time that grows with [(n + e) log n] for [n] items and [e] edges, and
    constant call-stack space. The returned list is ordered by the code point
    order of [subject], and the order of [edges] has no effect on the result.

    @raise Invalid_argument
      when any element of [edges] has [source] or [cited] outside
      [0 .. Array.length items - 1], or when an anchor member's [name] is not a
      valid finding subject ({!Sinter_findings.Subject.of_text}). *)
