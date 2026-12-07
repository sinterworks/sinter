(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Strict decoders for the input streams [declared-items], [edges], and
    [retirement] of the [lifecycle] node, and node descriptor helpers. *)

open Sinter_text
open Sinter_findings
open Sinter_ontology

type declared = {
  tree : Slot_name.t;  (** the member [tree] *)
  kind : Sinter_identifiers.Kind_word.t;  (** the member [kind] *)
  name : Text.t;  (** the member [name] *)
  file : Sinter_paths.Path.t;  (** the member [file] *)
  at : Lines.position;  (** the member [at] *)
  location : Location.t;
      (** the slice location from [at] to [after] in [file] *)
  content_id : Content_id.t;  (** the member [content-id] *)
  in_shared_set : bool;
      (** [true] when this declared item belongs to the shared name set *)
}
(** One decoded record of [declared-items]. *)

(** Decoded source of one record of [edges]. *)
type edge_source =
  | Source_declared of Content_id.t
      (** [source-kind] is ["declared"] with declared-item content ID *)
  | Source_example of { parent_id : Content_id.t }
      (** [source-kind] is ["example"] with parent declared-item content ID *)
  | Source_other  (** [source-kind] is ["site"] or ["test"] *)
  | Source_none  (** [source-kind] is ["none"] *)

(** Decoded cited item of one record of [edges]. *)
type edge_cited =
  | Cited_declared of Content_id.t
      (** [cited-kind] is ["declared"] with declared-item content ID *)
  | Cited_other  (** [cited-kind] is ["external"] or ["none"] *)

type edge = {
  tree : Slot_name.t;  (** the member [tree] *)
  kind : Citation.kind;  (** the member [kind] *)
  file : Sinter_paths.Path.t;  (** the member [file] *)
  fits : bool;  (** the member [fits] *)
  source : edge_source;  (** the decoded edge source *)
  cited : edge_cited;  (** the decoded cited item *)
  subject : Subject.t;  (** the member [subject] *)
  location : Location.t;
      (** the slice location from [at] to [after] in [file] *)
}
(** One decoded record of [edges]. *)

val declared :
  Sinter_dataflow.Record.t -> (declared, Sinter_dataflow.Run_fault.t) result
(** [declared record] decodes a [declared-items] record with exact object keys
    and cross-field invariants. *)

val edge :
  Sinter_dataflow.Record.t -> (edge, Sinter_dataflow.Run_fault.t) result
(** [edge record] decodes an [edges] record with exact object keys and
    cross-field invariants. *)

val retirement :
  Sinter_dataflow.Record.t ->
  (Retirement.Record.t, Sinter_dataflow.Run_fault.t) result
(** [retirement record] decodes a [retirement] record via
    {!Retirement.Record.of_json}. *)

val compare_declared : declared -> declared -> int
(** [compare_declared a b] orders [a] and [b] by [name], then [file], then [at]
    position, and then [content_id]. *)

val in_tree : Slot_name.t -> string -> bool
(** [in_tree slot text] is [true] when [text] equals the text of [slot]. *)

val invalid : what:string -> string -> Sinter_dataflow.Run_fault.t
(** [invalid ~what detail] is [Run_fault.Invalid_input { what; detail }]. *)

val stream : string -> Sinter_dataflow.Stream_name.t
(** [stream word] is the core stream name [word].

    @raise Invalid_argument when [word] is not a stream name. *)

val descriptor :
  name:string ->
  inputs:Sinter_dataflow.Stream_name.t list ->
  outputs:Sinter_dataflow.Stream_name.t list ->
  Sinter_dataflow.Node_descriptor.t
(** [descriptor ~name ~inputs ~outputs] is the transform node descriptor of
    [name] with required inputs [inputs], no optional inputs, and outputs
    [outputs].

    @raise Invalid_argument
      when [name] is not a node name or a stream list contains duplicates. *)
