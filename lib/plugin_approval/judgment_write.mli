(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The producer of ["object-write"] store-write intents for ["approval"] and
    ["decline"] judgments ([approval#write-judgments@r1]), and its dataflow node
    [write-judgments].

    The producer writes no file. It only builds the intent for the terminal sink
    [store-write], which shows the [confirm] items of the intent to the person,
    asks the person to confirm the decision through a confirmation that the
    standard input, the arguments, and the environment cannot supply, and
    refuses the judgment in an agent execution
    ([ontology#write-judgments-only-for-persons@r1]). *)

(** The decision of a person on the revised content of a declared item. *)
type decision =
  | Approve  (** the person approved the revised content *)
  | Decline of { reason : Sinter_text.Text.t option }
      (** the person declined the revised content, with an optional reason *)

type request = {
  by : Sinter_text.Text.t;
      (** the person whose decision the judgment records *)
  item : Sinter_ontology.Content_id.t;
      (** the content ID of the canonical object of the judged declared item *)
  decision : decision;  (** the decision of the person *)
  with_subject : bool;
      (** [true] when the judgment holds the member [subject], equal to the item
          name of the judged declared item *)
  ts : Sinter_text.Text.t option;
      (** the member [ts], when given: a timestamp of the form that
          {!Sinter_object_store.Timestamp.is_valid} takes *)
}
(** A decision of a person, as the input of {!prepare}. *)

(** Why {!prepare} gives no intent. *)
type error =
  | No_such_item of Sinter_ontology.Content_id.t
      (** the tree holds no declared item with this content ID *)
  | Invalid_timestamp of Sinter_text.Text.t
      (** the member [ts] of the request is this text, which
          {!Sinter_object_store.Timestamp.is_valid} does not take *)

type prepared = private {
  statement : Sinter_ontology.Object.t;  (** the judgment to write *)
  revised : Sinter_ontology.Object.t list;
      (** the latest counting judgments of the item, which the [revises] edges
          of [statement] name, in the code point order of their content IDs *)
  intent : Sinter_dataflow.Store_write_intent.t;
      (** the ["object-write"] intent of [statement], with one [confirm] item
          for each element of [revised], in the same order, holding its
          canonical form *)
}
(** A judgment that is ready to write. *)

val prepare :
  persons:Sinter_ontology.Persons.t ->
  items:Sinter_ontology.Object.t list ->
  objects:Sinter_ontology.Object.t list ->
  base:Sinter_ontology.Object.t list option ->
  request ->
  (prepared, error) result
(** [prepare ~persons ~items ~objects ~base request] builds the judgment of
    [request] in the tree [T] whose declared-item objects are [items] and whose
    valid object files hold [objects], with [base] as
    {!Sinter_ontology.Statements.evaluate} takes it. The judgment has the kind
    ["approval"] for [Approve] and ["decline"] for [Decline], the member [by],
    one [judges] edge to [request.item], and one [revises] edge to each latest
    counting judgment of [request.item] in [T] under [persons], and no other
    [revises] edge. Each [revises] target is an ["approval"] or a ["decline"] of
    [T] that judges [request.item], so the judgment-acceptance rule holds for
    the judgment in [T].

    It is [Error (No_such_item request.item)] when no element of [items] is a
    declared-item object with the content ID [request.item]. Otherwise, it is
    [Error (Invalid_timestamp ts)] when [request.ts] is [Some ts] and
    {!Sinter_object_store.Timestamp.is_valid} does not take [ts]. *)

val node :
  persons:Sinter_ontology.Persons.t ->
  tree:Sinter_findings.Slot_name.t ->
  base:Sinter_findings.Slot_name.t option ->
  request ->
  Sinter_dataflow.Node.t
(** [node ~persons ~tree ~base request] is the transform node [write-judgments].
    It reads the streams [declared-items] and [store-objects], both required,
    and writes only to the sink [store-write]. At [finish], it runs {!prepare}
    with the declared-item objects and the store objects of slot [tree], and
    with the store objects of slot [base] as the base tree when [base] is
    [Some]. It then emits the intent of the result. The node ends the run with
    [Run_fault.Invalid_input] when an input record does not decode, when a store
    object has no tree, or when {!prepare} gives an [Error]. *)
