(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Object envelopes, as [dataflow#object-envelope@r1] defines them: a canonical
    object with its content ID, and the slot name of its tree when the object is
    tree-scoped. *)

open Sinter_ontology

type t
(** An object envelope. *)

val make : ?tree:Sinter_findings.Slot_name.t -> Object.t -> t
(** [make ?tree o] is the envelope of [o], of the tree [tree] when given. *)

val object_ : t -> Object.t
(** [object_ e] is the canonical object of [e]. *)

val id : t -> Content_id.t
(** [id e] is the content ID of the object of [e]. *)

val tree : t -> Sinter_findings.Slot_name.t option
(** [tree e] is the slot name of the tree of [e], or [None]. *)

val to_json : t -> Sinter_json.t
(** [to_json e] is the JSON object of [e], with the members [id], [object], and
    [tree] when [e] has a tree. *)

val of_json : Sinter_json.t -> t option
(** [of_json value] is the envelope [value], or [None] when [value] is not an
    object envelope: when it holds a member other than [id], [object], and
    [tree], when [object] does not meet [ontology#object-kind@r1], when [id] is
    not the content ID of [object], or when [tree] is not a slot name. *)
