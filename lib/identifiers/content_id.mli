(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Object kind words and content IDs, as the design [identifiers@r1]
    ([identifiers#content-id@r1]) and the fourteen core object kinds of
    [ontology#object-kind@r1] define them.

    Downstream layers also reuse {!is_object_kind_word} and
    {!split_object_kind_word} for [dataflow#node-name@r1] and
    [dataflow#stream-name@r1]. *)

val core_object_kinds : string list
(** [core_object_kinds] is the fourteen core object kind words defined by
    [ontology#object-kind@r1], each once. *)

val is_bare_kind_word : string -> bool
(** [is_bare_kind_word s] is [true] when, and only when, the whole of [s]
    matches the production [bare-kind-word]. *)

val is_core_object_kind : string -> bool
(** [is_core_object_kind s] is [true] when, and only when, [s] is one of the
    fourteen {!core_object_kinds}. *)

val is_extension_object_kind : string -> bool
(** [is_extension_object_kind s] is [true] when, and only when, [s] matches
    [namespace-name "/" bare-kind-word] and its namespace name does not equal
    ["sinter"]. *)

val is_object_kind_word : string -> bool
(** [is_object_kind_word s] is [true] when, and only when, [s] is a valid
    [object-kind-word]: a [bare-kind-word] or an extension object kind word
    whose namespace name does not equal ["sinter"]. *)

val split_object_kind_word : string -> (string option * string) option
(** [split_object_kind_word s] is [Some (None, bare)] when [s] is a bare object
    kind word, [Some (Some namespace, bare)] when [s] is an extension object
    kind word (with [namespace <> "sinter"]), and [None] otherwise. *)

val is_content_id : string -> bool
(** [is_content_id s] is [true] when, and only when, [s] is a valid content ID:
    a valid [object-kind-word], [:], and 32 lower-case hex digits. *)

val parse : string -> (string * string) option
(** [parse s] is [Some (object_kind_word, hex)] when [s] is a valid content ID,
    and [None] otherwise. *)

val has_kind : kind:string -> string -> bool
(** [has_kind ~kind s] is [true] when [s] is a valid content ID whose object
    kind word equals [kind], and [false] otherwise. *)
