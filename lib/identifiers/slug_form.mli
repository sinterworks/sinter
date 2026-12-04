(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Lexical validators for identifier forms defined by the design
    [identifiers@r1].

    Each function treats the bytes of its string argument as the UTF-8 encoding
    of the text that the function checks. *)

val is_segment : string -> bool
(** [is_segment s] is [true] when, and only when, the whole of [s] matches the
    production [segment] (also [part-name] and [dataflow#slot-name]): one or
    more ASCII letters and ASCII digits, with at most one [-], [_], or [.]
    between any two of them. *)

val is_slug : string -> bool
(** [is_slug s] is [true] when, and only when, the whole of [s] matches the
    production [slug]: one or more segments with [/] between each two of them,
    such as ["billing/late-fee"]. *)

val is_full_name : string -> bool
(** [is_full_name s] is [true] when, and only when, the whole of [s] matches the
    production [full-name]: a slug, [#], and a part name. *)

val is_name : string -> bool
(** [is_name s] is [true] when, and only when, the whole of [s] matches the
    production [name]: a slug, a full name, or [#] followed by a part name. *)

val is_label : string -> bool
(** [is_label s] is [true] when, and only when, the whole of [s] matches the
    production [label]. *)

val is_revision : string -> bool
(** [is_revision s] is [true] when, and only when, the whole of [s] matches the
    production [revision]: a label or ["*"]. *)

val is_namespace_name : string -> bool
(** [is_namespace_name s] is [true] when, and only when, the whole of [s]
    matches the production [namespace-name]: a lower-case ASCII letter, zero or
    more lower-case ASCII letters or digits, and zero or more [-] each followed
    by one or more lower-case ASCII letters or digits. *)

val is_external_id : string -> bool
(** [is_external_id s] is [true] when, and only when, the whole of [s] matches
    the production [external-id]: a namespace name, [/], and an [id-text]. *)

val is_external_ref : string -> bool
(** [is_external_ref s] is [true] when, and only when, the whole of [s] matches
    the production [external-ref]: an external ID with an optional [#] and part
    name. *)

val is_ack_class : string -> bool
(** [is_ack_class s] is [true] when, and only when, [s] matches [ack-class]
    (also [ontology#finding-class]) and does not use the reserved namespace
    ["sinter"]. *)
