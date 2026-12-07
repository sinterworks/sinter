(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Stream records, as the specification [records] of [dataflow@r1] defines
    them: one typed value for each of the eight stream kinds.

    A record holds raw bytes as an OCaml [string]: the bytes of a found file and
    the bytes of a local write need not be valid UTF-8. Its JSON form holds them
    as a byte payload [{"hex": ...}] ([dataflow#byte-payload@r1]). *)

open Sinter_findings

(** The status of a file-content record ([dataflow#file-content-record@r1]). *)
type file_status =
  | Found of string
      (** a regular file, with its raw bytes, valid UTF-8 or not *)
  | No_file  (** ["no-file"] *)
  | Symbolic_link  (** ["symbolic-link"] *)
  | Not_a_regular_file  (** ["not-a-regular-file"] *)

(** A stream record. *)
type t = private
  | Active_streams of Stream_name.t list
      (** the active-streams record: stream names in code point order, each
          once, without [active-streams] *)
  | Read_intent of { source : Slot_name.t; path : Sinter_paths.Path.t }
      (** a read-intent record *)
  | File_content of {
      source : Slot_name.t;
      path : Sinter_paths.Path.t;
      status : file_status;
    }  (** a file-content record *)
  | Canonical_object of Object_envelope.t  (** an object envelope *)
  | Finding of Finding_parts.t  (** a finding record *)
  | Report of Report_record.t  (** a report record *)
  | Store_write of Store_write_intent.t  (** a store-write intent *)
  | Json of Sinter_json.t  (** a record of a ["json-value"] stream *)

val active_streams : Graph_descriptor.t -> t
(** [active_streams g] is the active-streams record whose member [streams] is
    the active-stream list of [g] ({!Graph_descriptor.active_streams}). *)

val read_intent : source:Slot_name.t -> Sinter_paths.Path.t -> t
(** [read_intent ~source path] is the read-intent record of [source] and [path].
*)

val file_content : source:Slot_name.t -> Sinter_paths.Path.t -> file_status -> t
(** [file_content ~source path status] is the file-content record of these
    members. *)

val canonical_object : Object_envelope.t -> t
(** [canonical_object e] is the record of [e]. *)

val finding : Finding_parts.t -> t
(** [finding f] is the finding record of [f]. *)

val report : Report_record.t -> t
(** [report r] is the record of [r]. *)

val store_write : Store_write_intent.t -> t
(** [store_write intent] is the record of [intent]. *)

val json : Sinter_json.t -> t
(** [json value] is the record [value] of a ["json-value"] stream. *)

val kind : t -> Stream_kind.t
(** [kind r] is the stream kind whose schema [r] meets. *)

val to_json : t -> Sinter_json.t
(** [to_json r] is the JSON value of [r]. For every record [r],
    [of_json (kind r) (to_json r)] gives a record equal to [r]. *)

val of_json : Stream_kind.t -> Sinter_json.t -> t option
(** [of_json kind value] is the record [value] of the kind [kind], or [None]
    when [value] does not meet the schema that [kind] pairs with. *)

val validate : Stream_kind.t -> Sinter_json.t -> bool
(** [validate kind value] is [true] when [value] meets the schema that [kind]
    pairs with, and [false] otherwise. *)
