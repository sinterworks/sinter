(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Bindings of the parameter [external-namespaces], as the design
    [identifiers@r1] defines them: finite sets of namespace names. *)

type t
(** A valid binding of [external-namespaces]. Every text in the binding matches
    the production [namespace-name], and no two elements are equal. *)

(** Why {!make} gives no binding. *)
type error =
  | Malformed_namespace_name of string
      (** the text does not match the production [namespace-name] *)
  | Repeated_namespace_name of string
      (** the namespace name appears more than once in the list *)

(* @satisfies identifiers#validate-bindings@r1
   `make` returns [Ok] only when every element matches `namespace-name`, and
   returns [Error] for any malformed name; only [Ok] produces a value of type
   [t]. `make` also rejects repeated names as its interface promises below. *)
val make : string list -> (t, error) result
(** [make names] is the binding of [names] when every element matches the
    production [namespace-name] and no two elements are equal. The order of
    [names] has no effect on [Ok]. It is [Error (Malformed_namespace_name s)]
    for the first element that does not match [namespace-name], or
    [Error (Repeated_namespace_name s)] for the first repeated element. *)

val empty : t
(** [empty] is the empty binding. Under it, no target is external. *)

val mem : t -> string -> bool
(** [mem binding name] is [true] when [name] belongs to [binding], and [false]
    otherwise. *)

val names : t -> string list
(** [names binding] is the namespace names of [binding], in code point order. *)
