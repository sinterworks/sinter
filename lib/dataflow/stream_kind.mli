(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Stream kinds, as [dataflow#stream-kind@r1] defines them: the eight kinds
    that pair each stream with the schema of its records. *)

type t =
  | Json_value  (** ["json-value"]: any JSON value *)
  | Read_intent  (** ["read-intent"]: a read-intent record *)
  | File_content  (** ["file-content"]: a file-content record *)
  | Canonical_object  (** ["canonical-object"]: an object envelope *)
  | Finding  (** ["finding"]: a finding record *)
  | Report  (** ["report"]: a report record, for the sink [report] only *)
  | Store_write
      (** ["store-write"]: a store-write intent, for the sink [store-write] only
      *)
  | Active_streams
      (** ["active-streams"]: an active-streams record, for the stream
          [active-streams] only *)

val of_string : string -> t option
(** [of_string s] is the stream kind whose text is [s], or [None] when no stream
    kind has the text [s]. *)

val to_string : t -> string
(** [to_string kind] is the text of [kind], such as ["file-content"]. *)

val is_declarable : t -> bool
(** [is_declarable kind] is [true] for the five kinds that a graph descriptor
    can give a declared stream: [Json_value], [Read_intent], [File_content],
    [Canonical_object], and [Finding]. *)
