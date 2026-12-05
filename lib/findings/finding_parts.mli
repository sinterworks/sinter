(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Findings and their parts, as the design [findings@r1] defines them.

    A finding reports one condition in a repository. Its parts are its tree
    slot, its finding class, its subject, its message, its location, its mark,
    its related messages, and whether it is ackable. A finding of no tree has no
    location, and a finding has a mark only when it has a location with a span
    that the mark marks. Related messages form a finite unordered set stored in
    canonical JSON code point order without duplicates. *)

type t
(** A finding with all its parts. *)

type error =
  | Location_without_tree  (** the finding has a location, and it has no tree *)
  | Mark_of_other_location
      (** the finding has a mark, and it has no location, or its mark does not
          mark a location equal to its location as {!Location.equal} decides *)

val make :
  tree:Slot_name.t option ->
  class_slug:Class_slug.t ->
  subject:Subject.t ->
  message:Message.t ->
  location:Location.t option ->
  mark:Mark.t option ->
  related:Related_message.t list ->
  ackable:bool ->
  (t, error) result
(** [make ~tree ~class_slug ~subject ~message ~location ~mark ~related ~ackable]
    is [Ok finding] when these parts satisfy the finding-part invariants, and
    [finding] then holds these parts, with [related] deduplicated and ordered by
    {!Related_message.compare}. It is [Error] otherwise, with the first of these
    faults that holds: [Location_without_tree], [Mark_of_other_location]. *)

val tree : t -> Slot_name.t option
(** [tree finding] is the tree slot name of [finding], or [None] for a finding
    of no tree. *)

val class_slug : t -> Class_slug.t
(** [class_slug finding] is the finding class name of [finding]. *)

val subject : t -> Subject.t
(** [subject finding] is the subject of [finding]. *)

val id : t -> Finding_id.t
(** [id finding] is the identity of [finding], formed from its finding class
    name and its subject. *)

val message : t -> Message.t
(** [message finding] is the message of [finding]. *)

val location : t -> Location.t option
(** [location finding] is the location of [finding], or [None] when it has no
    location. *)

val mark : t -> Mark.t option
(** [mark finding] is the mark of [finding], or [None] when it has no mark. *)

val related : t -> Related_message.t list
(** [related finding] is the related messages of [finding], each once, ordered
    by {!Sinter_json.compare_canonical} on their JSON encodings. *)

val ackable : t -> bool
(** [ackable finding] is [true] when [finding] is ackable, and [false]
    otherwise. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when every part of [a] equals the corresponding part
    of [b] (comparing related messages as sets), and [false] otherwise. *)

val to_json : t -> Sinter_json.t
(** [to_json finding] encodes [finding] as a finding-record JSON object as
    [dataflow#finding-record@r1] defines it, omitting absent optional members
    and sorting [related] via {!Sinter_json.compare_canonical}. *)

val decoder : t Sinter_json.Decode.decoder
(** [decoder] decodes a finding-record JSON object as
    [dataflow#finding-record@r1] defines it, rejecting extra members, missing
    required members, unsatisfied tree/location/mark invariants, and unsorted or
    duplicate [related] elements. *)

val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
(** [of_json value] runs {!decoder} on [value]. *)
