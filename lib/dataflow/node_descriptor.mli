(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Node descriptors, as [dataflow#node-descriptor@r1] defines them: the name,
    the role, and the connections of one node of a graph. *)

(** The role of a node. *)
type role =
  | Transform  (** ["transform"]: a pure node *)
  | Host_reader
      (** ["host-reader"]: a node that reads caller-registered source slots *)

type t
(** A node descriptor. Each of its three lists of stream names holds each name
    at most once, and the two input lists hold no common name. *)

val make :
  name:Node_name.t ->
  role:role ->
  required_inputs:Stream_name.t list ->
  optional_inputs:Stream_name.t list ->
  outputs:Stream_name.t list ->
  t option
(** [make ~name ~role ~required_inputs ~optional_inputs ~outputs] is the
    descriptor of these members, or [None] when a list holds a name twice or the
    two input lists share a name. *)

val name : t -> Node_name.t
(** [name d] is the node name of [d]. *)

val role : t -> role
(** [role d] is the role of [d]. *)

val required_inputs : t -> Stream_name.t list
(** [required_inputs d] is the required input streams of [d], in their order. *)

val optional_inputs : t -> Stream_name.t list
(** [optional_inputs d] is the optional input streams of [d], in their order. *)

val outputs : t -> Stream_name.t list
(** [outputs d] is the output streams of [d], in their order. *)

val of_json : Sinter_json.t -> t option
(** [of_json value] is the descriptor [value], or [None] when [value] is not an
    object of exactly the five members [name], [role], [required-inputs],
    [optional-inputs], and [outputs] that meet their constraints. *)

val to_json : t -> Sinter_json.t
(** [to_json d] is the JSON object of [d], with each list in its order. *)
