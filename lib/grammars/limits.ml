(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_wasm_engine

type t = { fuel : int; memory : int; table : int; wasm : Instance.limits }
type kind = Fuel | Memory | Table
type error = Negative of kind

let map_limit = function
  | Instance.Fuel -> Fuel
  | Instance.Memory -> Memory
  | Instance.Table -> Table

let make ~fuel ~memory ~table =
  match Instance.limits ~fuel ~memory ~table with
  | Ok wasm -> Ok { fuel; memory; table; wasm }
  | Error (Instance.Negative kind) -> Error (Negative (map_limit kind))

let unchecked ~fuel ~memory ~table =
  match make ~fuel ~memory ~table with
  | Ok limits -> limits
  | Error _ -> invalid_arg "Sinter_grammars.Limits: negative limit"

let fuel limits = limits.fuel
let memory limits = limits.memory
let table limits = limits.table
let to_wasm limits = limits.wasm
let default_table = 1_048_576

let load_default =
  unchecked ~fuel:10_000_000_000 ~memory:268_435_456 ~table:default_table

let clamped_linear ~base ~factor count =
  if count < 0 then invalid_arg "Sinter_grammars.Limits: negative byte length";
  if count = 0 then base
  else if count > (max_int - base) / factor then max_int
  else base + (factor * count)

(* @satisfies packs#end-parses@r1
   Scaled fuel and memory limits clamp against [max_int] so every query
   validation and file parse runs under finite, non-negative bounds. *)
let scaled ~byte_length =
  let fuel = clamped_linear ~base:1_000_000_000 ~factor:100_000 byte_length in
  let memory = clamped_linear ~base:268_435_456 ~factor:1_024 byte_length in
  unchecked ~fuel ~memory ~table:default_table

let query_default ~byte_length = scaled ~byte_length
let parse_default ~byte_length = scaled ~byte_length
