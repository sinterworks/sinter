(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type emit = Stream_name.t -> Record.t -> unit

module type TRANSFORM = sig
  type state

  val descriptor : Node_descriptor.t
  val init : unit -> (state, Run_fault.t) result

  val on_record :
    state ->
    stream:Stream_name.t ->
    Record.t ->
    emit:emit ->
    (state, Run_fault.t) result

  val finish : state -> emit:emit -> (unit, Run_fault.t) result
end

module type DISCOVERY = sig
  type state

  val descriptor : Node_descriptor.t
  val init : unit -> (state, Run_fault.t) result

  val on_record :
    state ->
    stream:Stream_name.t ->
    Record.t ->
    emit:emit ->
    (state, Run_fault.t) result

  val finish :
    state ->
    paths:(Sinter_findings.Slot_name.t * Sinter_paths.Path.t list) list ->
    emit:emit ->
    (unit, Run_fault.t) result
end

type t =
  | Transform of (module TRANSFORM)
  | Discovery of (module DISCOVERY)
  | Byte_reader of Node_descriptor.t

let transform m = Transform m
let discovery m = Discovery m
let byte_reader d = Byte_reader d

let descriptor = function
  | Transform (module M) -> M.descriptor
  | Discovery (module M) -> M.descriptor
  | Byte_reader d -> d
