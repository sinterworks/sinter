(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Stream names, as [dataflow#stream-name@r1] defines them, with the reserved
    sink names ([dataflow#reserved-sink-name@r1]) and the metadata stream name
    ([dataflow#metadata-stream-name@r1]).

    A stream name is an [object-kind-word] of [identifiers#content-id@r1]: a
    core stream name such as [declared-items], or an extension stream name such
    as [acme/raw], whose namespace is not [sinter]. *)

type t
(** A valid stream name. *)

val of_string : string -> t option
(** [of_string s] is the stream name [s], or [None] when [s] is not a stream
    name, such as [sinter/data] or [my--ns/warn]. *)

val to_string : t -> string
(** [to_string name] is the text of [name]. *)

val namespace : t -> string option
(** [namespace name] is [Some ns] for an extension stream name [ns/x], and
    [None] for a core stream name. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are the same text. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)

val finding : t
(** [finding] is the reserved sink name [finding]. *)

val report : t
(** [report] is the reserved sink name [report]. *)

val store_write : t
(** [store_write] is the reserved sink name [store-write]. *)

val active_streams : t
(** [active_streams] is the metadata stream name [active-streams]. *)

val is_reserved_sink : t -> bool
(** [is_reserved_sink name] is [true] when [name] is [finding], [report], or
    [store-write], and [false] otherwise. *)
