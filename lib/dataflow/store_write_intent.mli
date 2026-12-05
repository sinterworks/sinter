(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Store-write intents, as [dataflow#store-write-intent@r1] defines them: one
    logical write or deletion inside [.sinter/] for the terminal sink
    [store-write]. *)

open Sinter_ontology
open Sinter_findings

(** A store-write intent. *)
type t = private
  | Object_write of { object_ : Object.t; confirm : Message.t list }
      (** write [object_], whose kind {!Object_kind.is_stored} allows in
          [.sinter/objects/]; [confirm] is the display items for a person in
          their order, and [[]] when the intent holds no member [confirm] *)
  | Object_delete of { id : Content_id.t; void : Content_id.t }
      (** delete the store file of [id], whose kind word names a withdrawable
          record kind, which the ["void"] [void] withdraws *)
  | Local_write of {
      slot : Slot_name.t;
      path : Sinter_paths.Path.t;
      bytes : string;
    }  (** make [.sinter/local/<slot>/<path>] a regular file of [bytes] *)
  | Local_delete of { slot : Slot_name.t; path : Sinter_paths.Path.t }
      (** delete the regular file at [.sinter/local/<slot>/<path>], when one
          exists *)

val object_write : ?confirm:Message.t list -> Object.t -> t option
(** [object_write ?confirm o] is the intent to write [o], or [None] when the
    kind of [o] is not allowed in [.sinter/objects/]. [~confirm:[]] is the same
    as no [confirm]. *)

val object_delete : id:Content_id.t -> void:Content_id.t -> t option
(** [object_delete ~id ~void] is the intent to delete the object [id], or [None]
    when the kind word of [id] is not ["approval"], ["decline"], or an extension
    record kind, or when the kind word of [void] is not ["void"]. *)

val local_write : slot:Slot_name.t -> Sinter_paths.Path.t -> string -> t
(** [local_write ~slot path bytes] is the intent to write [bytes] at the local
    path [.sinter/local/<slot>/<path>]. *)

val local_delete : slot:Slot_name.t -> Sinter_paths.Path.t -> t
(** [local_delete ~slot path] is the intent to delete the local path
    [.sinter/local/<slot>/<path>]. *)

val to_json : t -> Sinter_json.t
(** [to_json intent] is the JSON object of [intent], with the member [op], the
    bytes of a local write as a byte payload [{"hex": ...}], and no member
    [confirm] when its list is empty. *)

val of_json : Sinter_json.t -> t option
(** [of_json value] is the intent [value], or [None] when [value] is not a
    store-write intent: an unknown [op], a member that its [op] does not list, a
    [confirm] member that is an empty array or holds a text that is not a
    message, or a member that fails its constraint. *)
