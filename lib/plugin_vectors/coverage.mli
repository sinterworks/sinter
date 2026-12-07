(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The findings of the class [unverified-vector], as the specification
    [coverage] of [vectors@r1] defines them. A tree is given by its declared
    items ({!Item.t}) and its tests, each with the position of its index in its
    array. *)

(** The outcome of a test in the evidence for the tree
    ([junit#tree-outcome@r1]). *)
type outcome =
  | Passed  (** ["passed"] *)
  | Failed  (** ["failed"] *)
  | Not_run  (** ["not run"] *)

type verifies = {
  source : int;  (** the position of the test that is the source of the edge *)
  cited : int;  (** the position of the cited declared item *)
  fits : bool;  (** [true] when the edge fits its kind *)
}
(** A tree edge of the kind [verifies] whose source is a test and whose cited
    item is a declared item. *)

val findings :
  tree:Sinter_findings.Slot_name.t ->
  has_evidence:bool ->
  Item.t array ->
  Form_pins.pin list ->
  outcomes:outcome option array ->
  verifies list ->
  Sinter_findings.Finding_parts.t list
(** [findings ~tree ~has_evidence items pins ~outcomes edges] is the findings of
    the class [unverified-vector] of the tree slot [tree], where [pins] is the
    pins of the valid vector files of the tree ({!Form_pins.resolve}) and
    [outcomes] gives the outcome of the test at each position, or [None] when
    the test has no outcome. When [has_evidence] is [false], the list is empty.

    Otherwise the list holds one finding for each item of the kind [schema] that
    is in force and is the resolved item of at least one pin, when no edge of
    [edges] that fits its kind and cites the item has a source with the outcome
    [Passed], and every such edge has a source with an outcome. Its subject is
    the name of the item. Its location is the whole file at the path of the pins
    that resolve to the item when all of them have one path, and none when they
    have two or more paths. Each finding has no mark and no related message, and
    it is not ackable. The list holds each finding once, in the code point order
    of the subjects.

    @raise Invalid_argument
      when the [source] of an edge is not a position of [outcomes], when its
      [cited] or a resolved item of a pin is not a position of [items], or when
      the name of the item of a finding is not a finding subject ({!Item}). *)
