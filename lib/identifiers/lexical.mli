(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The productions of the design [identifiers@r1] that match runs of ASCII
    characters. Each function that takes a string [s] and an index [i] reads the
    bytes of [s] from [i], and gives the index right after the longest run that
    the production matches there, or [None] when it matches no run that starts
    at [i]. *)

val is_wsp : char -> bool
(** [is_wsp c] is [true] for a space and a tab. *)

val skip_wsp : string -> int -> int
(** [skip_wsp s i] is the index of the first byte at or after [i] that is not a
    space or a tab, or the length of [s]. *)

val segment : string -> int -> int option
(** The production [segment]. *)

val slug : string -> int -> int option
(** The production [slug]. *)

val label : string -> int -> int option
(** The production [label]. *)

val id_text : string -> int -> int option
(** The production [id-text]. *)

val lower_name : string -> int -> int option
(** The production shared by [namespace-name], [bare-kind-word], and
    [class-word]. *)

val tag_word : string -> int -> int
(** [tag_word s i] is the index right after the [@] at [i] and the longest run
    of ASCII letters, ASCII digits, and [-] after it. *)

val is_segment : string -> bool
(** [is_segment s] is [true] when the whole of [s] matches the production
    [segment]. *)

val is_slug : string -> bool
(** [is_slug s] is [true] when the whole of [s] matches the production [slug].
*)

val is_full_name : string -> bool
(** [is_full_name s] is [true] when the whole of [s] matches the production
    [full-name]. *)

val is_name : string -> bool
(** [is_name s] is [true] when the whole of [s] matches the production [name].
*)

val is_label : string -> bool
(** [is_label s] is [true] when the whole of [s] matches the production [label].
*)

val is_revision : string -> bool
(** [is_revision s] is [true] when the whole of [s] matches the production
    [revision]. *)

val is_namespace_name : string -> bool
(** [is_namespace_name s] is [true] when the whole of [s] matches the production
    [namespace-name]. *)

val is_external_id : string -> bool
(** [is_external_id s] is [true] when the whole of [s] matches the production
    [external-id]. *)

val is_external_ref : string -> bool
(** [is_external_ref s] is [true] when the whole of [s] matches the production
    [external-ref]. *)

val is_bare_kind_word : string -> bool
(** [is_bare_kind_word s] is [true] when the whole of [s] matches the production
    [bare-kind-word]. *)

val split_object_kind_word : string -> (string option * string) option
(** [split_object_kind_word s] is [Some (None, bare)] when [s] is a bare object
    kind word, [Some (Some ns, bare)] when [s] is an extension object kind word
    with namespace [ns] (never ["sinter"]) and bare word [bare], and [None]
    otherwise. *)

val is_object_kind_word : string -> bool
(** [is_object_kind_word s] is [true] when [s] is an object kind word of
    [identifiers#content-id@r1]. *)

val parse_content_id : string -> (string * string) option
(** [parse_content_id s] is [Some (kind, hex)] when [s] is a content ID of
    [identifiers#content-id@r1], where [kind] is its object kind word and [hex]
    is its 32 lower-case hex digits. It is [None] otherwise. *)

val is_content_id : string -> bool
(** [is_content_id s] is [true] when [s] is a content ID of
    [identifiers#content-id@r1]. *)

val is_ack_class : string -> bool
(** [is_ack_class s] is [true] when [s] matches [ack-class] and does not use the
    reserved namespace [sinter]. *)

val is_hash_prefix : string -> bool
(** [is_hash_prefix s] is [true] when the whole of [s] matches the production
    [hash-prefix]. *)
