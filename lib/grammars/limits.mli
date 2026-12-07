(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Resource limits for a WebAssembly grammar store.

    Every grammar validation, query validation, and file parse runs inside a
    fresh WebAssembly store bounded by these fuel, memory, and table limits. *)

type t
(** Resource limits for one WebAssembly grammar store: fuel units, memory bytes,
    and table elements. Each value is non-negative. *)

(** The kind of a store resource limit. *)
type kind = Fuel | Memory | Table

(** Why limit values are rejected. *)
type error = Negative of kind

val make : fuel:int -> memory:int -> table:int -> (t, error) result
(** [make ~fuel ~memory ~table] is [Ok limits] when every bound is non-negative,
    and [Error (Negative k)] for the first negative bound in the order [fuel],
    [memory], [table]. *)

val fuel : t -> int
(** [fuel limits] is the fuel limit in units. *)

val memory : t -> int
(** [memory limits] is the memory limit in bytes. *)

val table : t -> int
(** [table limits] is the table limit in elements. *)

val load_default : t
(** [load_default] is the default limit set for grammar validation:
    10,000,000,000 units of fuel, 268,435,456 bytes (256 MiB) of memory, and
    1,048,576 table elements. *)

val query_default : byte_length:int -> t
(** [query_default ~byte_length] is the default limit set for query validation
    over [byte_length] bytes: [1,000,000,000 + 100,000 * byte_length] units of
    fuel and [268,435,456 + 1,024 * byte_length] bytes of memory (both clamped
    to [max_int]), with 1,048,576 table elements.

    @raise Invalid_argument when [byte_length] is negative. *)

val parse_default : byte_length:int -> t
(** [parse_default ~byte_length] is the default limit set for parsing and query
    execution over [byte_length] total parse-text and query bytes, using the
    same formula and clamping as {!query_default}.

    @raise Invalid_argument when [byte_length] is negative. *)

val to_wasm : t -> Sinter_wasm_engine.Instance.limits
(** [to_wasm limits] is the underlying WebAssembly instance limits value. *)
