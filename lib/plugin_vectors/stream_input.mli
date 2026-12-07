(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The input records of the nodes of the plugin, decoded from the streams
    [tree-paths], [declared-items], [edges], [tests], [test-outcomes],
    [retirement], and [file-contents]. A decoder of a JSON record takes only an
    object that holds every required member of its stream, no member that its
    stream does not list, and a value of the listed type in each member. It
    gives the run fault [Invalid_input] for every other record. *)

open Sinter_findings

type declared = {
  tree : Slot_name.t;  (** the member [tree] *)
  content_id : Sinter_ontology.Content_id.t;  (** the member [content-id] *)
  item : Item.t;
      (** the member [kind], [name], [design], [specification], [slug-owner],
          and the label of the member [object], with [in_force] equal to [true]
      *)
}
(** One record of [declared-items]. *)

type retirement = {
  tree : Slot_name.t;  (** the member [tree] *)
  content_id : Sinter_ontology.Content_id.t;  (** the member [content-id] *)
  name : Sinter_text.Text.t;  (** the member [name] *)
  state : Sinter_ontology.Approval_state.t;  (** the member [state] *)
  in_force : bool;  (** the member [in-force] *)
}
(** One item record of [retirement]. Its member [kind] follows from its member
    [content-id]. *)

type edge = {
  tree : Slot_name.t;  (** the member [tree] *)
  verifies : bool;  (** [true] when the member [kind] is ["verifies"] *)
  fits : bool;  (** the member [fits] *)
  test : Sinter_text.Text.t option;
      (** the member [source-id] when the member [source-kind] is ["test"] *)
  cited : Sinter_ontology.Content_id.t option;
      (** the member [cited-id] when the member [cited-kind] is ["declared"] *)
}
(** One record of [edges]. *)

(** One record of [test-outcomes]. *)
type outcome_record =
  | Evidence of { tree : Slot_name.t; has_evidence : bool }
      (** an evidence marker record *)
  | Test of {
      tree : Slot_name.t;
      id : Sinter_text.Text.t;
      outcome : Coverage.outcome;
    }  (** a test outcome record *)

val tree_path :
  Sinter_dataflow.Record.t ->
  (Slot_name.t * Sinter_paths.Path.t, Sinter_dataflow.Run_fault.t) result
(** [tree_path record] is the members [tree] and [path] of the record of
    [tree-paths] that [record] holds. *)

val declared :
  Sinter_dataflow.Record.t -> (declared, Sinter_dataflow.Run_fault.t) result
(** [declared record] is the record of [declared-items] that [record] holds. The
    record holds the members [tree], [kind], [name], [file], [at], [after],
    [declaration-span], [content-id], [content-hash], [object], [deprecated],
    and [slug-owner], and can hold [design], [design-id], [specification], and
    [specification-id]. The decoder also requires each of these conditions:

    - [at] and [after] give a location in [file], and [declaration-span] is a
      slice;
    - [object] is a declared-item object whose kind, name, and deprecation are
      [kind], [name], and [deprecated], and whose content ID is [content-id];
    - [content-hash] is the content hash of [object];
    - [slug-owner] is [true] on a design, can be [true] on a specification with
      no [design] and a slug name, and is [false] otherwise;
    - [design] and [design-id] are both present or both absent, [design-id] is a
      content ID of a design, and [name] starts with [design] and [#]; and
    - [specification] and [specification-id] are both present or both absent,
      [specification-id] is a content ID of a specification, the item is not a
      design, a specification, or a decision, and [specification] is a full name
      that starts with [design] and [#] when [design] is present, or a slug such
      that [name] starts with [specification] and [#] otherwise. *)

val edge :
  Sinter_dataflow.Record.t -> (edge, Sinter_dataflow.Run_fault.t) result
(** [edge record] is the record of [edges] that [record] holds. The record holds
    the members [tree], [kind], [file], [at], [after], [span], [to], [fits],
    [source-kind], [cited-kind], and [subject], and can hold the members
    [target-name], [target-label], [source-id], [source-parent-id], [cited-id],
    and [cited-item-kind]. The decoder also requires each of these conditions:

    - [kind] is one of the five citation kinds, and [to] is a content ID of the
      object kind ["name"], ["pin"], or ["ext"];
    - [source-kind] is ["declared"], ["example"], ["site"], ["test"], or
      ["none"];
    - [source-id] is present exactly when [source-kind] is ["declared"],
      ["example"], or ["test"], and it is a content ID when [source-kind] is
      ["declared"] or ["example"];
    - [source-parent-id] is a content ID, and it is present exactly when
      [source-kind] is ["example"];
    - [cited-kind] is ["declared"], ["external"], or ["none"];
    - [cited-id] and [cited-item-kind] are present when [cited-kind] is
      ["declared"], only [cited-id] is present when it is ["external"], and
      neither is present when it is ["none"];
    - [cited-item-kind] is a declared-item kind word, and when [cited-kind] is
      ["declared"], [cited-id] is a content ID whose object kind word is
      [cited-item-kind];
    - [subject] is a valid finding subject; and
    - [at] and [after] give a location in [file]. *)

val test :
  Sinter_dataflow.Record.t ->
  (Slot_name.t * Sinter_text.Text.t, Sinter_dataflow.Run_fault.t) result
(** [test record] is the members [tree] and [test-id] of the record of [tests]
    that [record] holds. The record holds exactly the members [tree], [test-id],
    [path], [kind], [at], [after], [code], [name], and [enclosing-suites].
    [kind] is ["test case"] or ["test suite"], [at] and [after] give a location
    in [path], [code] is a slice, [name] is a non-empty array of arrays of
    pieces, each an object of exactly one member [text] or [placeholder], and
    [enclosing-suites] is an array of strings. *)

val test_outcome :
  Sinter_dataflow.Record.t ->
  (outcome_record, Sinter_dataflow.Run_fault.t) result
(** [test_outcome record] is the record of [test-outcomes] that [record] holds.
    An evidence marker record holds exactly the members [record] (["evidence"]),
    [tree], [has-evidence], and [import-count], where [import-count] is at least
    0 and [has-evidence] is [true] exactly when [import-count] is more than 0. A
    test outcome record holds exactly the members [record] (["test"]), [tree],
    [test-id], [path], [outcome], [ambiguous], and [sources]. Each source holds
    exactly [files], [narrowing], [outcome], and [results]; each file holds
    exactly a [hash] of 64 lowercase hex digits and a [reading] of ["bound"] or
    ["unreadable"]; each triple holds exactly a [report] and a [result] of at
    least 1 and a [test-id]; and each result holds exactly a [report-number] and
    an [n] of at least 1, a [report] hash, a [name], and a [status] of ["pass"],
    ["fail"], ["error"], or ["skip"]. Each [outcome] is ["passed"], ["failed"],
    or ["not run"]. *)

val retirement :
  Sinter_dataflow.Record.t ->
  (retirement option, Sinter_dataflow.Run_fault.t) result
(** [retirement record] is [Some item] for an item record [item] of [retirement]
    ({!Sinter_ontology.Retirement.Record.of_json}), and [None] for an effective
    [supersedes] edge record. *)

val file_content :
  Sinter_dataflow.Record.t ->
  ( Slot_name.t * Sinter_paths.Path.t * Sinter_dataflow.Record.file_status,
    Sinter_dataflow.Run_fault.t )
  result
(** [file_content record] is the source, the path, and the status of the
    file-content record [record]. It is an [Error] for a record of another kind.
*)

val invalid : what:string -> string -> Sinter_dataflow.Run_fault.t
(** [invalid ~what detail] is the run fault [Invalid_input] of [what] and
    [detail]. *)

val stream : string -> Sinter_dataflow.Stream_name.t
(** [stream word] is the core stream name [word].

    @raise Invalid_argument when [word] is not a stream name. *)

val descriptor :
  name:string ->
  inputs:Sinter_dataflow.Stream_name.t list ->
  optional:Sinter_dataflow.Stream_name.t list ->
  outputs:Sinter_dataflow.Stream_name.t list ->
  Sinter_dataflow.Node_descriptor.t
(** [descriptor ~name ~inputs ~optional ~outputs] is the descriptor of the
    transform node [name] with the required inputs [inputs], the optional inputs
    [optional], and the outputs [outputs].

    @raise Invalid_argument
      when [name] is not a node name, a list holds a name twice, or the two
      input lists share a name. *)
