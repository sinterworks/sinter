(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Approval states of declared items ([ontology#approval-state@r1],
    [approval#subject-state@r1]), and the records of the stream
    [approval-states]. *)

(** An approval state. *)
type t =
  | Approved  (** ["approved"] *)
  | Declined  (** ["declined"] *)
  | Neither  (** ["neither"] *)

val to_string : t -> string
(** [to_string state] is ["approved"], ["declined"], or ["neither"]. *)

val of_string : string -> t option
(** [of_string word] is the state whose word is [word], or [None]. *)

type states = {
  own : t;  (** the approval state of the item's own subject of approval *)
  state : t;
      (** the approval state of the declared item, with container conjunction on
          designs and specifications *)
}
(** The two approval states of one declared item. *)

val compute :
  approval_kinds:Sinter_identifiers.Kind_word.t list ->
  statements:Statements.t ->
  Tree_items.t ->
  states array
(** [compute ~approval_kinds ~statements items] is the states of each item, at
    the item's position.

    - [own] is [Approved] when the item's kind is not in [approval_kinds].
      Otherwise, with [J] the latest statements of the item's content ID in
      [statements], [own] is [Approved] when [J] is not empty and holds only
      ["approval"] judgments, [Declined] when [J] is not empty and holds only
      ["decline"] judgments, and [Neither] when [J] is empty or holds both.
    - [state] equals [own] on a schema, a requirement, an atom, a term, and a
      decision record. On a design or a specification, [state] is [Declined]
      when [own] is [Declined], [Approved] when [own] is [Approved] and every
      item that it holds has [state] [Approved], and [Neither] otherwise.

    The time is linear in the number of items and their latest statements. *)

(** Records of the stream [approval-states]: one canonical JSON object for each
    declared item, with exactly the members [tree] (a slot name), [content-id],
    [kind] (a declared-item kind word), [name], [own-state], and [state] (each
    ["approved"], ["declined"], or ["neither"]). *)
module Record : sig
  type state := t

  type t = {
    tree : string;  (** the tree slot, a [segment] *)
    content_id : Content_id.t;  (** the content ID of the declared item *)
    kind : Sinter_identifiers.Kind_word.t;  (** the declared-item kind *)
    name : Sinter_text.Text.t;  (** the name of the declared item *)
    own_state : state;  (** the member [own-state] *)
    state : state;  (** the member [state] *)
  }
  (** One record. *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] is the canonical JSON object of [record].

      @raise Invalid_argument
        when [tree] is not a [segment], the object kind of [content_id] is not
        [kind], or [name] does not fit [kind] under [ontology#object-kind@r1].
  *)

  val of_json : Sinter_json.t -> t option
  (** [of_json value] is the record of [value], or [None] when [value] holds a
      member other than the six, misses one of them, or holds a member that does
      not fit: a [tree] that is not a [segment], a [content-id] whose object
      kind is not [kind], a [name] that does not fit [kind] under
      [ontology#object-kind@r1], or a state word that is none of the three. *)
end
