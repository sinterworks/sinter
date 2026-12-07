(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The own approval state and the declared-item approval state of declared
    items ([approval#subject-state@r1], [approval#give-subject-states@r1]), and
    the dataflow node [approval-states]. *)

val own :
  Approval_kinds.t ->
  Sinter_ontology.Statements.t ->
  Sinter_ontology.Content_id.t ->
  Sinter_ontology.Approval_state.t
(** [own kinds statements t] is the own approval state of the declared item with
    content ID [t] in the tree that [statements] evaluates. It is [Approved]
    when the kind of [t] does not need approval under [kinds]. Otherwise, with
    [J] the latest counting judgments of [t]
    ({!Sinter_ontology.Statements.latest}), it is [Approved] when [J] is not
    empty and holds only approvals, [Declined] when [J] is not empty and holds
    only declines, and [Neither] when [J] is empty or holds both.

    @raise Invalid_argument
      when the kind word of [t] is not a declared-item kind. *)

val conjoin :
  Sinter_identifiers.Kind_word.t ->
  own:Sinter_ontology.Approval_state.t ->
  held:Sinter_ontology.Approval_state.t list ->
  Sinter_ontology.Approval_state.t
(** [conjoin kind ~own ~held] is the declared-item approval state of an item of
    [kind] with the own approval state [own] whose held items have the
    declared-item approval states [held]. On a design or a specification, it is
    [Declined] when [own] is [Declined], [Approved] when [own] is [Approved] and
    every element of [held] is [Approved], and [Neither] otherwise. On the other
    five kinds, it is [own], and [held] does not matter. *)

type item = {
  content_id : Sinter_ontology.Content_id.t;
      (** the content ID of the canonical object of the declared item *)
  design : int option;  (** the position of the design that holds the item *)
  specification : int option;
      (** the position of the specification that holds the item *)
}
(** One declared item of a tree. Its position is its index in the array that
    {!compute} takes. *)

val compute :
  Approval_kinds.t ->
  Sinter_ontology.Statements.t ->
  item array ->
  Sinter_ontology.Approval_state.states array
(** [compute kinds statements items] is the two states of each item, at its
    position: [own] from {!own}, and [state] from {!conjoin} over the
    declared-item approval states of the items whose [specification] (for a
    specification) or [design] (for a design) is the position of the item.

    @raise Invalid_argument
      when the kind word of a content ID is not a declared-item kind, or when a
      [design] position is outside [items] or is not a design, or when a
      [specification] position is outside [items] or is not a specification. *)

val node :
  Approval_kinds.t ->
  persons:Sinter_ontology.Persons.t ->
  trees:(Sinter_findings.Slot_name.t * Sinter_findings.Slot_name.t option) list ->
  Sinter_dataflow.Node.t
(** [node kinds ~persons ~trees] is the transform node [approval-states]. It
    reads the streams [declared-items] and [store-objects], both required, and
    writes the streams [approval-states] and [raw-findings].

    For each element [(s, b)] of [trees], the node evaluates the statements of
    the objects of slot [s] under [persons], with the objects of slot [b] as the
    base tree when [b] is [Some]. It then emits one
    {!Sinter_ontology.Approval_state.Record} of tree [s] for each distinct
    content ID of the records of [declared-items] of slot [s], from {!compute},
    and the findings of {!Judgments.check_findings} for the objects of slot [s].
    Containment joins [design-id] and [specification-id] to the first record of
    the same slot with that content ID in the subject order: by content ID, then
    by file, then by the position [at]. Records that share a content ID, such as
    two identical declarations of a design in two files, therefore give one
    item: every item that names that content ID as its container counts toward
    the [state] of that one item, and the node emits one record for it.

    The node ends the run with [Run_fault.Invalid_input] when an input record
    does not decode, when a store object has no tree, or when a [design-id] or a
    [specification-id] names no declared item of its slot. The output does not
    depend on the order in which the records arrive. *)
