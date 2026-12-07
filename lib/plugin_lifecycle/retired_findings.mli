(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Findings of the class [retired] ([lifecycle#retired-finding@r1],
    [lifecycle#give-retired-findings@r1]). *)

(** The source kind and in-force state of a citation edge. *)
type source =
  | Declared of { in_force : bool }
      (** a declared item, with whether it is in force *)
  | Example of { parent_in_force : bool }
      (** an [example] object, with whether its parent declared item is in force
      *)
  | Other  (** a test or a site *)

(** The cited item of a citation edge. *)
type cited =
  | Cited_declared of { in_force : bool; has_successor : bool }
      (** a declared item of the tree, with whether it is in force and whether
          it has at least one in-force successor *)
  | Cited_other  (** an external item or no cited item *)

type edge = {
  kind : Sinter_ontology.Citation.kind;  (** the citation kind of the edge *)
  fits : bool;  (** [true] when the edge fits its kind *)
  source : source;  (** the source of the edge *)
  cited : cited;  (** the cited item of the edge *)
  path : Sinter_paths.Path.t;  (** the valid path of the file of the edge *)
  subject : Sinter_findings.Subject.t;
      (** the edge finding subject for [Declared] and [Example] sources, and the
          position subject for [Other] sources *)
  location : Sinter_findings.Location.t option;
      (** the slice location of the edge, when known *)
}
(** One citation edge evaluated for [retired] findings. *)

val compute :
  tree:Sinter_findings.Slot_name.t ->
  historical_paths:Historical_paths.t ->
  edge list ->
  Sinter_findings.Finding_parts.t list
(** [compute ~tree ~historical_paths edges] is the findings of the class
    [retired] of the tree slot [tree].

    An edge qualifies when [fits] is [true], [cited] is
    [Cited_declared { in_force = false; _ }], [path] is not a historical file
    under [historical_paths], and its source and kind meet one of these rules:

    - [Declared { in_force = true }] with [kind] among [Cites], [Satisfies],
      [Verifies], and [Refines];
    - [Example { parent_in_force = true }] with [kind = Cites];
    - [Other] with [kind] among [Cites], [Satisfies], [Verifies], and [Refines].

    Edges with [Declared] or [Example] sources are grouped by [subject]: each
    distinct [subject] with at least one qualifying edge gives one finding, with
    that edge's [location] when exactly one edge in [edges] has that [subject]
    and [None] when two or more edges in [edges] have that [subject]. Each
    qualifying [Other] edge gives one finding with its [subject] and [location].

    A grouped finding is [ackable] when at least one qualifying edge of the
    group has a [Declared] source and a cited item with [has_successor = false];
    every other [retired] finding has [ackable = false]. Each finding has tree
    [Some tree], class ["retired"], a fixed message, no mark, and no related
    message. The returned list is ordered by the code point order of [subject]
    (breaking ties for equal [Other] subjects by location), and the order of
    [edges] has no effect on the result. *)
