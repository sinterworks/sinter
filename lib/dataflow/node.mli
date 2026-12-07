(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Nodes of a dataflow graph and their contracts, as
    [dataflow#graph-execution@r1] defines them.

    The engine calls [init] of each node once, before any record arrives. It
    then calls [on_record] once for each record of each input stream of the
    node, in any order, and calls [finish] exactly once, after every producer of
    every input stream of the node has finished, also when every input stream of
    the node is empty. A node receives the active-streams record only when its
    descriptor lists [active-streams] as an input. *)

type emit = Stream_name.t -> Record.t -> unit
(** [emit stream record] sends [record] onto the output [stream] of the node
    that received this function. When [stream] is not an output of the node,
    when [record] does not have the kind of [stream], when the record breaks the
    extension confinement of the node, or when a terminal sink refuses it,
    [emit] raises an exception that is private to the engine and that ends the
    run with a run fault. A node lets every exception of [emit] pass. *)

(** A pure node of role [transform]. It reads no file, no network, and no
    process, and it maps its input multisets to the same output multisets for
    every arrival order of its records. *)
module type TRANSFORM = sig
  type state
  (** The state of the node during one run. *)

  val descriptor : Node_descriptor.t
  (** The descriptor of the node, of role [Transform]. *)

  val init : unit -> (state, Run_fault.t) result
  (** [init ()] is the state before any record. An [Error] is a node fault. *)

  val on_record :
    state ->
    stream:Stream_name.t ->
    Record.t ->
    emit:emit ->
    (state, Run_fault.t) result
  (** [on_record state ~stream record ~emit] is the state after [record] of the
      input [stream]. An [Error] is a node fault. *)

  val finish : state -> emit:emit -> (unit, Run_fault.t) result
  (** [finish state ~emit] emits the last records of the node. An [Error] is a
      node fault. *)
end

(** A host-reader node that reads no file bytes: it reads only the listing of
    each registered source slot. *)
module type DISCOVERY = sig
  type state
  (** The state of the node during one run. *)

  val descriptor : Node_descriptor.t
  (** The descriptor of the node, of role [Host_reader], with no input stream of
      kind ["read-intent"]. *)

  val init : unit -> (state, Run_fault.t) result
  (** [init ()] is the state before any record. *)

  val on_record :
    state ->
    stream:Stream_name.t ->
    Record.t ->
    emit:emit ->
    (state, Run_fault.t) result
  (** [on_record state ~stream record ~emit] is the state after [record] of the
      input [stream]. *)

  val finish :
    state ->
    paths:(Sinter_findings.Slot_name.t * Sinter_paths.Path.t list) list ->
    emit:emit ->
    (unit, Run_fault.t) result
  (** [finish state ~paths ~emit] emits the last records of the node. [paths] is
      the listing of each registered source slot, in the code point order of the
      slot names. *)
end

(** A node. *)
type t = private
  | Transform of (module TRANSFORM)  (** a pure node *)
  | Discovery of (module DISCOVERY)  (** a host reader of listings *)
  | Byte_reader of Node_descriptor.t
      (** a host reader of file bytes, whose code is the engine's own: it checks
          that each read intent names a registered source slot when the intent
          arrives, deduplicates the intents by source and path, and at [finish]
          reads each file once and emits one file-content record for it, one at
          a time, in the code point order of source and path *)

val transform : (module TRANSFORM) -> t
(** [transform m] is the node of [m]. *)

val discovery : (module DISCOVERY) -> t
(** [discovery m] is the node of [m]. *)

val byte_reader : Node_descriptor.t -> t
(** [byte_reader d] is the byte-reading host reader of the descriptor [d]. *)

val descriptor : t -> Node_descriptor.t
(** [descriptor node] is the descriptor of [node]. *)
