(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The core dataflow node [compute-retirement]: the records of the stream
    [retirement] ({!Sinter_ontology.Retirement.Record}) of each tree, computed
    from the streams [declared-items], [edges], and [approval-states]. When the
    stream [approval-states] is not active, every declared item counts as
    approved. *)

(** Why {!compute} fails. *)
type error =
  | Missing_state of Sinter_ontology.Content_id.t
      (** approval states are given, and no record has this content ID *)
  | Conflicting_states of Sinter_ontology.Content_id.t
      (** two approval-state records of this content ID have different states *)
  | Unknown_container of Sinter_ontology.Content_id.t
      (** a [design] or a [specification] of an item has this content ID, and no
          item has it *)
  | Invalid_containment
      (** {!Sinter_ontology.Tree_items.make} rejects the containment of the
          items *)

val compute :
  tree:Sinter_findings.Slot_name.t ->
  Sinter_documents.Stream_records.Declared_item.t list ->
  Sinter_documents.Stream_records.Edge.t list ->
  states:Sinter_ontology.Approval_state.Record.t list option ->
  (Sinter_ontology.Retirement.Record.t list, error) result
(** [compute ~tree items edges ~states] is the retirement records of the tree
    whose declared items are [items] and whose tree edges are [edges]. The
    member [tree] of each input record has no effect.

    [compute] gives each item the position of its index in [items]. The design
    and the specification of an item are each the position of an item with their
    content ID; when several items have that content ID, any one of them serves.
    Each edge of kind [Supersedes] whose source is [Declared] and whose cited
    item is [Cited_declared] gives a pair of positions for each position of its
    source ID and each position of its cited ID. [compute] then runs
    {!Sinter_ontology.Retirement.compute} on these items and pairs.

    With [states = None], every item is approved, and its state is [Approved].
    With [states = Some records], the state of an item is the member [state] of
    the record with its content ID, and the item is approved when that state is
    [Approved].

    The result holds one [Item] record for each position, with the tree [tree],
    the state of the item, [deprecated] equal to
    {!Sinter_ontology.Retirement.status.deprecated_effective}, and [in_force];
    and one [Effective_supersedes] record for each effective pair, with the
    content IDs of its two positions. The list holds each record once, sorted by
    {!Sinter_json.compare_canonical} of the JSON forms of the records.

    When all items with the content ID of a specification have the same
    [design], the choice among them has no effect, and the order of the input
    lists has no effect on the result. The items of one tree
    ({!Sinter_documents.Stream_records.Declared_item.of_tree}) meet this
    condition: two items with one content ID have one name, and the design of a
    specification in a tree follows from its name and the slug owners of the
    tree ([documents#tree-containment@r1]).

    It is [Error] with [Unknown_container], [Invalid_containment],
    [Conflicting_states], or [Missing_state] when that condition holds.

    @raise Invalid_argument
      when an item of [items] has a [content_id] whose object kind is not its
      [kind], or a [name] that does not fit its [kind]
      ({!Sinter_ontology.Retirement.Record.to_json}). *)

val descriptor : Sinter_dataflow.Node_descriptor.t
(** [descriptor] is the descriptor of the node [compute-retirement], of role
    [Transform], with the required inputs [active-streams], [declared-items],
    and [edges], the optional input [approval-states], and the output
    [retirement]. *)

val node : trees:Sinter_findings.Slot_name.t list -> Sinter_dataflow.Node.t
(** [node ~trees] is the transform node of {!descriptor}. For each slot of
    [trees], in the code point order of the slot names and once each, it keeps
    the records of [declared-items], [edges], and [approval-states] of that
    slot, and it ignores the records of every other slot. At [finish], it emits
    onto [retirement] the records of {!compute} of each slot as records of a
    ["json-value"] stream. It gives {!compute} [states = Some] of the records of
    the slot when the active-streams record lists [approval-states], and
    [states = None] otherwise.

    The node ends the run with [Run_fault.Invalid_input] when an input record
    does not decode, when no active-streams record arrives before [finish], or
    when {!compute} gives an [error]. When the declared items of each slot have
    one [design] for each content ID of a specification, as {!compute} requires,
    the output does not depend on the order in which the records arrive. *)
