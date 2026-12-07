(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The store checks of [object-store#give-store-check-findings@r1] on trees
    whose object stores are valid, and the findings of
    [object-store#unaccepted-statement-finding@r1] and
    [object-store#statement-conflict-finding@r1].

    Each finding has the tree slot name that the caller gives for the head tree,
    no mark, no related message, and is not ackable. The caller gives
    [statements] as {!Sinter_ontology.Statements.evaluate} of the objects of the
    head store, with [base] equal to [Some] of the objects of the base store
    when the check compares the head tree with a base tree. *)

open Sinter_ontology
open Sinter_findings

val altered_store_files :
  tree:Slot_name.t ->
  statements:Statements.t ->
  base:Store.t ->
  head:Store.t ->
  Finding_parts.t list
(** [altered_store_files ~tree ~statements ~base ~head] is one
    [altered-store-file] finding for each store file of [base] whose path and
    content [head] does not hold, except when [head] holds no file at that path
    and a counting void of [head] withdraws its object. The subject is the path.
    The location is the whole file at the path when [head] holds a file there,
    and absent otherwise. The list is in the code point order of subjects. *)

val withdrawn_store_files :
  tree:Slot_name.t ->
  statements:Statements.t ->
  base:Store.t ->
  head:Store.t ->
  Finding_parts.t list
(** [withdrawn_store_files ~tree ~statements ~base ~head] is one
    [withdrawn-store-file] finding for each valid object file of [head] whose
    path and content [base] does not hold and whose object a counting void of
    [head] withdraws. The subject is the path, and the location is the whole
    file at the path. The list is in the code point order of subjects. *)

val void_acceptance :
  tree:Slot_name.t ->
  statements:Statements.t ->
  head:Store.t ->
  Finding_parts.t list
(** [void_acceptance ~tree ~statements ~head] is {!unaccepted_statement} of each
    ["void"] of [head] that is not accepted
    ({!Sinter_ontology.Statements.void_accepted}), in the code point order of
    content IDs. *)

val check :
  tree:Slot_name.t ->
  persons:Persons.t ->
  base:Store.t option ->
  head:Store.t ->
  Finding_parts.t list
(** [check ~tree ~persons ~base ~head] evaluates the statements of [head] once.
    With [Some base], it is the findings of {!altered_store_files},
    {!withdrawn_store_files}, and {!void_acceptance}. With [None], it is the
    findings of {!void_acceptance} only. The list is in the code point order of
    finding class names, then of subjects. *)

val unaccepted_statement : tree:Slot_name.t -> Object.t -> Finding_parts.t
(** [unaccepted_statement ~tree s] is the [unaccepted-statement] finding of the
    statement [s]: its subject is the content ID of [s], and its location is the
    whole file at the object path of [s]. *)

val statement_conflict : tree:Slot_name.t -> Content_id.t -> Finding_parts.t
(** [statement_conflict ~tree item] is the [statement-conflict] finding of the
    declared item of the content ID [item]: its subject is [item], and it has no
    location. *)
