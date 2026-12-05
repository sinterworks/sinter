(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The input records of the nodes of the plugin, decoded from the streams
    [declared-items], [edges], [store-objects], [approval-states], and
    [retirement], and the fixed names of the plugin. A decoder takes only a
    record that holds every required member of its stream, no member that its
    stream does not list, and a value of the listed type in each member. It
    gives a run fault [Invalid_input] for every other record. *)

open Sinter_findings
open Sinter_ontology

type declared = {
  tree : Slot_name.t;  (** the member [tree] *)
  kind : Sinter_identifiers.Kind_word.t;  (** the member [kind] *)
  name : Sinter_text.Text.t;  (** the member [name] *)
  file : Sinter_paths.Path.t;  (** the member [file] *)
  at : Sinter_text.Lines.position;  (** the member [at] *)
  location : Location.t;
      (** the location from [at] to [after] in [file]: the slice location of the
          declaration tag line *)
  content_id : Content_id.t;  (** the member [content-id] *)
  object_ : Object.t;  (** the member [object] *)
  design_id : Content_id.t option;  (** the member [design-id], when present *)
  specification_id : Content_id.t option;
      (** the member [specification-id], when present *)
}
(** One record of [declared-items]. *)

type edge = {
  tree : Slot_name.t;  (** the member [tree] *)
  kind : Citation.kind;  (** the member [kind] *)
  fits : bool;  (** the member [fits] *)
  cited_id : Content_id.t option;
      (** the member [cited-id] when the member [cited-kind] is ["declared"],
          and [None] when it is ["external"] or ["none"] *)
  subject : Subject.t;  (** the member [subject] *)
  location : Location.t;
      (** the location from [at] to [after] in [file]: the slice location of the
          citation entry *)
}
(** One record of [edges]. *)

val declared_kind : Content_id.t -> Sinter_identifiers.Kind_word.t option
(** [declared_kind id] is the declared-item kind of the object kind word of
    [id], or [None] when that word names no declared-item kind. *)

val declared :
  Sinter_dataflow.Record.t -> (declared, Sinter_dataflow.Run_fault.t) result
(** [declared record] is the record of [declared-items] that [record] holds. The
    record holds the members [tree], [kind], [name], [file], [at], [after],
    [declaration-span], [content-id], [content-hash], [object], [deprecated],
    and [slug-owner], and can hold the members [design], [design-id],
    [specification], and [specification-id]. A position holds only the integer
    members [line] and [column], and a slice holds only the integer members
    [from] and [to]. The decoder also requires each of these conditions:

    - [object] is a canonical declared-item object whose content ID is
      [content-id], whose hash is [content-hash], whose kind is [kind], and
      whose name is [name];
    - [at] and [after] give a location in [file];
    - [design-id], when present, has the kind word ["design"]; and
    - [specification-id], when present, has the kind word ["spec"]. *)

val edge :
  Sinter_dataflow.Record.t -> (edge, Sinter_dataflow.Run_fault.t) result
(** [edge record] is the record of [edges] that [record] holds. The record holds
    the members [tree], [kind], [file], [at], [after], [span], [to], [fits],
    [source-kind], [cited-kind], and [subject], and can hold the members
    [target-name], [target-label], [source-id], [source-parent-id], [cited-id],
    and [cited-item-kind]. The decoder also requires each of these conditions:

    - [kind] is one of the five citation kinds;
    - [to] is a content ID with the kind word ["name"], ["pin"], or ["ext"];
    - [source-kind] is ["declared"], ["example"], ["site"], ["test"], or
      ["none"];
    - [cited-kind] is ["declared"], ["external"], or ["none"];
    - when [cited-kind] is ["declared"], [cited-id] is present and is the
      content ID of a declared-item kind;
    - when [cited-kind] is ["none"], [cited-id] is absent;
    - [subject] is a valid finding subject; and
    - [at] and [after] give a location in [file]. *)

val store_object :
  Sinter_dataflow.Record.t ->
  (Slot_name.t * Object.t, Sinter_dataflow.Run_fault.t) result
(** [store_object record] is the tree slot and the object of the object envelope
    that [record] holds. It is an [Error] when the envelope has no tree. *)

val approval_state :
  Sinter_dataflow.Record.t ->
  (Approval_state.Record.t, Sinter_dataflow.Run_fault.t) result
(** [approval_state record] is the record of [approval-states] that [record]
    holds. *)

val retirement :
  Sinter_dataflow.Record.t ->
  (Retirement.Record.t, Sinter_dataflow.Run_fault.t) result
(** [retirement record] is the record of [retirement] that [record] holds. *)

val subject_order : declared -> declared -> int
(** [subject_order a b] orders [a] and [b] by the code point order of their
    content IDs, then of their files, and then by the position order of [at]. *)

val positions : declared array -> Content_id.t -> int option
(** [positions items] gives, for a content ID, the least position in [items] of
    a record with that content ID, or [None]. *)

val in_tree : Slot_name.t -> string -> bool
(** [in_tree slot text] is [true] when [text] is the text of [slot]. *)

val invalid : what:string -> string -> Sinter_dataflow.Run_fault.t
(** [invalid ~what detail] is the run fault [Invalid_input] of [what] and
    [detail]. *)

val text : string -> Sinter_text.Text.t
(** [text bytes] is the text of the UTF-8 bytes [bytes].

    @raise Invalid_argument when [bytes] is not valid UTF-8. *)

val stream : string -> Sinter_dataflow.Stream_name.t
(** [stream word] is the core stream name [word].

    @raise Invalid_argument when [word] is not a stream name. *)

val descriptor :
  name:string ->
  inputs:Sinter_dataflow.Stream_name.t list ->
  outputs:Sinter_dataflow.Stream_name.t list ->
  Sinter_dataflow.Node_descriptor.t
(** [descriptor ~name ~inputs ~outputs] is the descriptor of the transform node
    [name] with the required inputs [inputs], no optional input, and the outputs
    [outputs].

    @raise Invalid_argument
      when [name] is not a node name or a list holds a name twice. *)
