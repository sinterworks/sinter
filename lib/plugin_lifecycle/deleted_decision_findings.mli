(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Findings of the class [deleted-decision]
    ([lifecycle#deleted-decision-finding@r1],
    [lifecycle#give-deleted-decision-findings@r1]). *)

type item = {
  kind : Sinter_identifiers.Kind_word.t;
      (** the kind word of the declared item *)
  name : Sinter_text.Text.t;  (** the item name of the declared item *)
  in_shared_set : bool;
      (** [true] when the declared item belongs to the shared name set of its
          tree ([documents#name-set@r1]) *)
}
(** One declared item of a tree or a base tree. *)

val compute :
  tree:Sinter_findings.Slot_name.t ->
  base:item list ->
  tree_items:item list ->
  Sinter_findings.Finding_parts.t list
(** [compute ~tree ~base ~tree_items] is the findings of the class
    [deleted-decision] of the target tree [tree_items] against the base tree
    [base].

    The result holds one finding for each distinct [name] of a declared item of
    kind [Decision] in [base] such that no declared item in [tree_items] (of any
    kind) with [in_shared_set = true] has that [name]. Each finding has tree
    [Some tree], class ["deleted-decision"], subject equal to that [name], a
    fixed message, no location, no mark, no related message, and
    [ackable = false]. Valid bindings of [historical-paths] never suppress
    [deleted-decision] findings. The returned list is ordered by the code point
    order of [subject], and the order of [base] and [tree_items] has no effect
    on the result.

    @raise Invalid_argument
      when a missing decision's [name] is not a valid finding subject
      ({!Sinter_findings.Subject.of_text}). *)
