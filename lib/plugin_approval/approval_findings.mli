(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The findings of the classes [declined], [awaiting-approval], and
    [unapproved-req] ([approval#give-approval-findings@r1]), and the dataflow
    node [approval-findings]. *)

type subject = {
  kind : Sinter_identifiers.Kind_word.t;
      (** the kind of the declared item of the subject of approval *)
  name : Sinter_text.Text.t;  (** the item name of that declared item *)
  own_state : Sinter_ontology.Approval_state.t;
      (** the own approval state of the subject of approval *)
  in_force : bool;  (** [true] when the declared item is in force *)
  specification : int option;
      (** the position of the specification that holds the declared item *)
  design : int option;
      (** the position of the design that holds the declared item *)
  location : Sinter_findings.Location.t option;
      (** the slice location of the declaration tag line, when known *)
}
(** One subject of approval. Its position is its index in the array that
    {!compute} takes. Its subject text is the kind word, [:], and the name. *)

type edge = {
  kind : Sinter_ontology.Citation.kind;  (** the kind of the tree edge *)
  fits : bool;  (** [true] when the edge fits its kind *)
  subject : Sinter_findings.Subject.t;
      (** the edge finding subject of the edge when its source is a declared
          item, and the position subject of its citation entry otherwise *)
  cited : int option;
      (** the position of the cited item of the edge when that item is a
          declared item of the tree *)
  location : Sinter_findings.Location.t option;
      (** the slice location of the citation entry, when known *)
}
(** One tree edge. *)

val compute :
  tree:Sinter_findings.Slot_name.t ->
  Approval_kinds.t ->
  subject array ->
  edge list ->
  Sinter_findings.Finding_parts.t list
(** [compute ~tree kinds subjects edges] is the findings of the three classes of
    the tree slot [tree]. The caller gives [subjects] in the subject order. A
    subject is covered when it is in force, or when the specification or the
    design that holds it is in force.

    - [declined]: one finding for each subject text of a covered subject whose
      own approval state is [Declined].
    - [awaiting-approval]: one finding for each subject text of a covered
      subject whose kind needs approval under [kinds] and whose own approval
      state is [Neither].
    - [unapproved-req]: one finding for each distinct subject of the edges of
      kind [satisfies] or [verifies] that fit their kind and whose cited item
      [C] is an in-force requirement or schema, when [C] needs approval and its
      own approval state is not [Approved], or when the specification that holds
      [C] needs approval and its own approval state is not [Approved].

    A finding of the first two classes has the location of the first element of
    [subjects] whose subject text is its subject. A finding of [unapproved-req]
    has the location of its edge when exactly one element of [edges] has its
    subject, and no location otherwise. Each finding has no mark, has no related
    message, and is not ackable. The list is in the code point order of finding
    class names, then of subjects.

    @raise Invalid_argument
      when a position is outside [subjects], when the [specification] of a
      subject is not the position of a subject of kind [spec], when the [design]
      of a subject is not the position of a subject of kind [design], or when a
      subject text is not a valid finding subject. *)

val node :
  Approval_kinds.t ->
  trees:Sinter_findings.Slot_name.t list ->
  Sinter_dataflow.Node.t
(** [node kinds ~trees] is the transform node [approval-findings]. It reads the
    streams [declared-items], [edges], [approval-states], and [retirement], all
    required, and writes the stream [raw-findings].

    For each slot of [trees], the node sorts the records of [declared-items] of
    that slot in the subject order: by content ID, then by file, then by
    position. Each record gives one subject, with the member [own-state] of the
    [approval-states] record of the same slot and content ID, and with
    [in_force] equal to [true] when an item record of [retirement] of the same
    slot and content ID has [in-force] equal to [true]. Containment joins
    [design-id] and [specification-id] to the first subject of the slot with
    that content ID. Each record of [edges] of that slot gives one edge, whose
    [cited] is the first subject with its [cited-id], or [None] when no subject
    has it. The node then emits the findings of {!compute}.

    The node ends the run with [Run_fault.Invalid_input] when an input record
    does not decode, when a declared item has no matching [approval-states] or
    [retirement] record, or when a [design-id] or a [specification-id] names no
    declared item of its slot. A record of [declared-items] whose [design-id]
    does not have the kind word ["design"], or whose [specification-id] does not
    have the kind word ["spec"], does not decode. The output does not depend on
    the order in which the records arrive. *)
