(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Graph descriptors that are valid graphs, as [dataflow#graph-descriptor@r1]
    and [dataflow#valid-graph@r1] define them. *)

(** Why a value is not a valid graph. *)
type error =
  | Malformed of string
      (** the value is not a graph descriptor, for this reason: a member is
          missing or extra, a stream name or a node descriptor is not valid, a
          declared stream is a reserved sink name or [active-streams] or has a
          kind that is not declarable, or a source is listed twice or is not a
          declared stream *)
  | Duplicate_node of Node_name.t  (** condition 1: two nodes have this name *)
  | Invalid_output of { node : Node_name.t; stream : Stream_name.t }
      (** condition 2: the output is a source, is neither a reserved sink name
          nor a declared stream, or is a reserved sink name of a host-reader
          node *)
  | Sink_input of { node : Node_name.t; stream : Stream_name.t }
      (** condition 3: the input is a reserved sink name *)
  | Uncovered_input of { node : Node_name.t; stream : Stream_name.t }
      (** condition 4: the required input is neither [active-streams] nor an
          active stream *)
  | Extension_output of { node : Node_name.t; stream : Stream_name.t }
      (** condition 5: the extension node writes a stream outside its namespace
          that is neither a core stream of kind ["read-intent"], ["finding"], or
          ["canonical-object"] nor a reserved sink name *)
  | Cycle of Node_name.t  (** condition 6: this node lies on a directed cycle *)

type t
(** A valid graph. *)

val make :
  streams:(Stream_name.t * Stream_kind.t) list ->
  sources:Stream_name.t list ->
  nodes:Node_descriptor.t list ->
  (t, error) result
(** [make ~streams ~sources ~nodes] is the graph of the declared streams
    [streams], the caller source ports [sources], and the nodes [nodes] when it
    is a valid graph. Otherwise it is [Error] with the first failed check, in
    the order of {!error}. *)

val of_json : Sinter_json.t -> (t, error) result
(** [of_json value] is {!make} of the members [streams], [sources], and [nodes]
    of [value], or [Error (Malformed _)] when [value] is not a graph descriptor.
*)

val streams : t -> (Stream_name.t * Stream_kind.t) list
(** [streams g] is the declared streams of [g] with their kinds, in the code
    point order of their names. *)

val sources : t -> Stream_name.t list
(** [sources g] is the caller source ports of [g], in their order. *)

val nodes : t -> Node_descriptor.t list
(** [nodes g] is the node descriptors of [g] in an order where each node comes
    after every node that writes one of its input streams. *)

val kind_of : t -> Stream_name.t -> Stream_kind.t option
(** [kind_of g name] is the kind of the declared stream [name], [Finding],
    [Report], or [Store_write] for a reserved sink name, [Active_streams] for
    [active-streams], and [None] for every other name. *)

val active_streams : t -> Stream_name.t list
(** [active_streams g] is the active-stream list of [g]
    ([dataflow#active-stream-list@r1]): every source and every output of a node,
    each once, in code point order. *)
