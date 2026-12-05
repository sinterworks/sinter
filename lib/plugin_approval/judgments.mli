(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Acceptance of ["approval"] and ["decline"] statements
    ([approval#judgment-acceptance-rule@r1],
    [approval#give-judgment-acceptance@r1]) and the judgment check findings
    ([approval#give-judgment-check-findings@r1]) of one tree. *)

(** The acceptance result of one judgment. *)
type acceptance =
  | Accepted  (** ["accepted"] *)
  | Not_accepted  (** ["not accepted"] *)

val acceptance :
  Sinter_ontology.Statements.t -> Sinter_ontology.Object.t -> acceptance
(** [acceptance statements e] is [Accepted] when the judgment-acceptance rule
    holds for [e] in the tree [T] that [statements] evaluates: for each
    [revises] target [c] of [e], [T] holds an ["approval"] or ["decline"] with
    content ID [c] whose [judges] target equals that of [e], or a counting void
    of [T] withdraws [c]. It is [Not_accepted] otherwise, and for every [e] that
    is not an object of [T]. The [by] of [e] need not be a listed person. The
    persons that [statements] evaluates under still matter, because they decide
    whether a void that withdraws a [revises] target of [e] counts.

    @raise Invalid_argument when [e] is not an ["approval"] or a ["decline"]. *)

val check_findings :
  tree:Sinter_findings.Slot_name.t ->
  Sinter_ontology.Statements.t ->
  objects:Sinter_ontology.Object.t list ->
  Sinter_findings.Finding_parts.t list
(** [check_findings ~tree statements ~objects] is, for the objects [objects] of
    the tree that [statements] evaluates, the findings of the tree slot [tree]:

    - one [statement-conflict] finding
      ({!Sinter_object_store.Store_checks.statement_conflict}) for each
      declared-item content ID [t] that is the [judges] target of a judgment of
      [objects] and for which {!Sinter_ontology.Statements.conflict} holds; and
    - one [unaccepted-statement] finding
      ({!Sinter_object_store.Store_checks.unaccepted_statement}) for each
      ["approval"] or ["decline"] of [objects] whose {!acceptance} is
      [Not_accepted].

    Each finding occurs once. The list is in the code point order of finding
    class names, then of subjects. *)
