(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Node names, as [dataflow#node-name@r1] defines them.

    A node name is an [object-kind-word] of [identifiers#content-id@r1]: a core
    node name such as [parser], or an extension node name such as [acme/lint],
    whose namespace is not [sinter]. *)

type t
(** A valid node name. *)

val of_string : string -> t option
(** [of_string s] is the node name [s], or [None] when [s] is not a node name,
    such as [sinter/lint], [-ns/lint], or [Lint]. *)

val to_string : t -> string
(** [to_string name] is the text of [name]. *)

val namespace : t -> string option
(** [namespace name] is [Some ns] for an extension node name [ns/x], and [None]
    for a core node name. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are the same text. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)
