(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Dataflow graphs: a valid graph descriptor with the code of each node. *)

type t
(** A graph that {!Run} can run. *)

val make :
  streams:(Stream_name.t * Stream_kind.t) list ->
  sources:Stream_name.t list ->
  Node.t list ->
  (t, Run_fault.t) result
(** [make ~streams ~sources nodes] is the graph of the declared streams
    [streams], the caller source ports [sources], and [nodes]. It is
    [Error (Invalid_input _)] when {!Graph_descriptor.make} refuses the
    descriptors of [nodes], or when a node does not fit its shape: a
    {!Node.Transform} has the role [Transform]; a {!Node.Byte_reader} has the
    role [Host_reader], at least one input, only inputs that are declared
    streams of kind ["read-intent"], and exactly one output, of kind
    ["file-content"]; a {!Node.Discovery} has the role [Host_reader] and no
    input of kind ["read-intent"]. *)

val descriptor : t -> Graph_descriptor.t
(** [descriptor g] is the valid graph descriptor of [g]. *)

val nodes : t -> Node.t list
(** [nodes g] is the nodes of [g] in the order of {!Graph_descriptor.nodes}. *)
