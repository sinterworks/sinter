(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The persons whose judgments and voids count, as [ontology#topic@r1] and
    [ontology#object-withdrawal@r1] read a binding of the parameter [persons]
    ([approval#persons@r1]). *)

open Sinter_text

type t
(** A binding of [persons], or no binding. *)

val unbound : t
(** [unbound] stands for no binding: every person's judgments and voids count.
*)

val listed : Text.t list -> t
(** [listed names] is the binding of the set of [names]. Under [listed []], no
    person's judgments or voids count. *)

val includes : t -> Text.t -> bool
(** [includes persons by] is [true] when [persons] is {!unbound}, or when [by]
    is equal as a text to an element of the binding. *)
