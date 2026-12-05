(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Finding IDs and finding identity, as the design [findings@r1] defines them.

    The finding ID of a finding is the text formed by [finding:], the name of
    the finding's finding class, [:], and the finding's subject, in that order.
    Two findings are the same finding when their finding-class names are equal
    texts and their subjects are equal texts, across any trees and runs. *)

open Sinter_text

type t
(** The identity of a finding: its finding class name and its subject. *)

val make : Class_slug.t -> Subject.t -> t
(** [make class_slug subject] is the identity of findings of the finding class
    [class_slug] with the subject [subject]. *)

val class_slug : t -> Class_slug.t
(** [class_slug id] is the finding class name of [id]. *)

val subject : t -> Subject.t
(** [subject id] is the subject of [id]. *)

val to_text : t -> Text.t
(** [to_text id] is the finding ID text: [finding:], the finding class name of
    [id], [:], and the subject of [id]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when the finding class names of [a] and [b] are equal
    texts and their subjects are equal texts, and [false] otherwise. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their finding ID
    texts. *)
