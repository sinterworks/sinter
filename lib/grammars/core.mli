(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The compiled tree-sitter 0.27.2 WebAssembly core module.

    The core module has no imports and exports its memory, table, stack pointer,
    allocation functions, and parser and query driver functions. Two domains or
    threads can use one compiled core at the same time. *)

open Sinter_wasm_engine

type t
(** The compiled tree-sitter core module paired with its WebAssembly engine. *)

val create : ?stack:int -> unit -> (t, string) result
(** [create ?stack ()] creates a WebAssembly engine with native stack size
    [stack] (default 1,048,576 bytes) and compiles the embedded [core.wasm]
    module.

    @raise Invalid_argument when [stack] is not positive. *)

val engine : t -> Engine.t
(** [engine core] is the engine that compiled [core]. *)

val compiled : t -> Wasm_module.t
(** [compiled core] is the compiled core module. *)
