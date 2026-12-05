(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Finding class names, as the designs [ontology@r1] and [identifiers@r1]
    define them.

    A finding class name matches the production [ack-class] of
    [identifiers#ack-line@r1] with the reserved namespace [sinter] excluded:
    either a core class word (such as [no-test]) or an extension name of the
    form [<namespace>/<class-word>] (such as [assay/out-of-cone-kill]). *)

open Sinter_text

type t
(** The validated name of a finding class. *)

val of_text : Text.t -> t option
(** [of_text text] is [Some slug] when [text] is a valid finding class name, and
    [slug] then holds [text]. It is [None] otherwise. *)

val to_text : t -> Text.t
(** [to_text slug] is the text of [slug]. *)

val namespace : t -> Text.t option
(** [namespace slug] is [Some ns] when [slug] is a namespaced extension finding
    class [<ns>/<name>], and [None] when [slug] is a core finding class. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when the texts of [a] and [b] are equal texts, and
    [false] otherwise. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)
