(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The facts of one declared item of a tree that the conformance test-vector
    checks read.

    The sets of names of a tree ([documents#name-set@r1]) follow from these
    facts. The set of a design [D] holds each item whose [design] is the name of
    [D]. The set of a top-level specification [S] holds each item with no
    [design] whose [specification] is the name of [S]. The shared set holds each
    item with neither a [design] nor a [specification] that is a design or a
    decision, or whose name is a slug. A top-level specification is an item of
    the kind [spec] with neither a [design] nor a [specification] whose name is
    a slug and whose [slug_owner] is [true] ([documents#slug-owner@r1]).

    The functions that give findings put the [name] of an item in the subject or
    the message of a finding, and the [label] of an item in a message. They
    raise [Invalid_argument] when such a [name] is not a finding subject or
    makes a message that is not a finding message, or when such a [label] makes
    a message that is not a finding message. The name and the label of a
    declared item of a tree never do so. *)

type t = {
  kind : Sinter_identifiers.Kind_word.t;  (** the declared-item kind *)
  name : Sinter_text.Text.t;  (** the item-name *)
  design : Sinter_text.Text.t option;
      (** the item-name of the design that holds the item, or [None] when no
          design holds it *)
  specification : Sinter_text.Text.t option;
      (** the item-name of the specification that holds the item, or [None] when
          no specification holds it; [None] on a specification *)
  slug_owner : bool;
      (** [true] when the item is a design or a top-level specification
          ([documents#slug-owner@r1]): a specification whose declaration names a
          slug and lies in the declaration scope of no design and of no other
          specification in its file *)
  label : Sinter_text.Text.t option;
      (** the label of the current revision of the item, or [None] when the item
          has no label or the label is not known *)
  in_force : bool;  (** [true] when the item is in force, [false] when retired *)
}
(** One declared item. *)
