(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The evidence findings of a tree: the classes [never-ran], [failed], and
    [ambiguous-result], as the specification [findings] of [junit@r1] defines
    them. *)

(** The cited item of a [verifies] edge. *)
type cited =
  | Requirement  (** a declared item of the kind requirement *)
  | Schema  (** a declared item of the kind schema *)
  | Other_kind  (** an item of another kind *)
  | No_item  (** no cited item *)

type edge = {
  source : int;  (** the position of the test that is the source of the edge *)
  subject : Sinter_findings.Subject.t;
      (** the position subject of the origin position of the citation entry *)
  cited : cited;  (** the cited item *)
  location : Sinter_findings.Location.t option;
      (** the slice location of the citation entry, when known *)
}
(** A tree edge of the kind [verifies] whose source is a test. *)

type ambiguous_test = {
  subject : Sinter_findings.Subject.t;
      (** the position subject of the start of the code slice of the test *)
  location : Sinter_findings.Location.t option;
      (** the slice location of the code slice of the test, when known *)
}
(** A test that has an ambiguous result in the evidence for the tree. *)

val compute :
  tree:Sinter_findings.Slot_name.t ->
  has_evidence:bool ->
  outcomes:Outcomes.outcome option array ->
  edges:edge list ->
  ambiguous:ambiguous_test list ->
  Sinter_findings.Finding_parts.t list
(** [compute ~tree ~has_evidence ~outcomes ~edges ~ambiguous] is the findings of
    the three classes of the tree slot [tree], where [outcomes] gives the
    outcome in the evidence for the tree of the test at each position, or [None]
    when the test has no outcome. When [has_evidence] is [false], the list is
    empty. Otherwise it holds:

    - one finding of the class [never-ran] for each edge whose cited item is a
      requirement or a schema and whose test has the outcome [Not_run];
    - one finding of the class [failed] for each edge whose cited item is a
      requirement or a schema and whose test has the outcome [Failed]; and
    - one finding of the class [ambiguous-result] for each element of
      [ambiguous].

    Each finding has the subject and the location of its edge or its test, no
    mark, and no related message, and it is not ackable. The list holds each
    pair of class and subject once, in the code point order of the class names
    and then of the subjects.

    @raise Invalid_argument
      when the [source] of an edge is not a position of [outcomes]. *)
