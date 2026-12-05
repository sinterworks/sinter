(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Report records, as [dataflow#report-record@r1] defines them: one notice for
    the terminal sink [report]. *)

open Sinter_findings

type t
(** A report record. *)

val make :
  kind:string ->
  message:Message.t ->
  ?tree:Slot_name.t ->
  ?details:Sinter_json.t ->
  unit ->
  t option
(** [make ~kind ~message ?tree ?details ()] is the record of these members, or
    [None] when [kind] is not an [object-kind-word] or [details] is not a JSON
    object. *)

val kind : t -> string
(** [kind r] is the member [kind] of [r]. *)

val kind_namespace : t -> string option
(** [kind_namespace r] is [Some ns] when the kind of [r] is [ns/x], and [None]
    when it is a bare kind word. *)

val message : t -> Message.t
(** [message r] is the member [message] of [r]. *)

val tree : t -> Slot_name.t option
(** [tree r] is the member [tree] of [r], or [None]. *)

val details : t -> Sinter_json.t option
(** [details r] is the JSON object of the member [details] of [r], or [None]. *)

val to_json : t -> Sinter_json.t
(** [to_json r] is the JSON object of [r], without the absent members. *)

val of_json : Sinter_json.t -> t option
(** [of_json value] is the record [value], or [None] when [value] is not a
    report record. *)

val compare : t -> t -> int
(** [compare a b] is [Sinter_json.compare_canonical] of [to_json a] and
    [to_json b]. *)
