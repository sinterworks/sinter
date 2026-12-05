(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_wasm_engine

type t = { engine : Engine.t; compiled : Wasm_module.t }

let default_stack = 1_048_576

let create ?(stack = default_stack) () =
  if stack < 1 then
    invalid_arg "Sinter_grammars.Core.create: non-positive stack"
  else
    match Engine.create ~stack with
    | Error (Engine.Not_made message) -> Error message
    | Ok engine -> (
        match Wasm_module.compile engine Core_bytes.core with
        | Ok compiled -> Ok { engine; compiled }
        | Error (Wasm_module.Not_compiled message) -> Error message)

let engine core = core.engine
let compiled core = core.compiled
