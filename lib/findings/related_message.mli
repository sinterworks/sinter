(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Related messages, as the design [findings@r1] defines them.

    A related message of a finding is a message, alone or paired with a tree
    slot name and a location in that tree, that helps explain the finding. The
    location can belong to any tree, including a tree other than the finding's
    tree. Two related messages are equal when they have equal messages and
    either neither has a location or both have the same tree slot name and equal
    locations. *)

type t
(** A related message. *)

val make : Message.t -> (Slot_name.t * Location.t) option -> t
(** [make message place] is the related message holding [message], paired with
    [place] when [place] is [Some (tree, location)]. *)

val message : t -> Message.t
(** [message related] is the message of [related]. *)

val place : t -> (Slot_name.t * Location.t) option
(** [place related] is [Some (tree, location)] when [related] has a location in
    a tree, and [None] otherwise. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] have equal messages and either both
    have no place or both have equal tree slot names and equal locations, and
    [false] otherwise. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by {!Sinter_json.compare_canonical} on
    their finding-record JSON encodings ({!to_json}). *)

val to_json : t -> Sinter_json.t
(** [to_json related] encodes [related] as a related-message JSON object as
    [dataflow#finding-record@r1] defines it. *)

val decoder : t Sinter_json.Decode.decoder
(** [decoder] decodes a related-message JSON object as
    [dataflow#finding-record@r1] defines it, requiring both [tree] and
    [location] or neither. *)

val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
(** [of_json value] runs {!decoder} on [value]. *)
