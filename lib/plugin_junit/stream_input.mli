(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The input records of the nodes of the plugin, decoded from the streams
    [tests], [edges], [report-imports], and [file-contents]. A decoder of a JSON
    record takes only an object that holds every required member of its stream,
    no member that its stream does not list, and a value of the listed type in
    each member. It gives the run fault [Invalid_input] for every other record.
*)

open Sinter_findings

type test = {
  tree : Slot_name.t;  (** the member [tree] *)
  id : Sinter_text.Text.t;  (** the member [test-id] *)
  path : Sinter_paths.Path.t;  (** the member [path] *)
  suite : bool;  (** [true] when the member [kind] is ["test suite"] *)
  at : Sinter_text.Lines.position;  (** the member [at] *)
  location : Location.t;
      (** the location from [at] to [after] in [path]: the slice location of the
          code slice of the test *)
  name : Sinter_json.t;  (** the member [name], as it is *)
  pieces : Test_entry.piece list list;  (** the member [name], decoded *)
  enclosing : Sinter_text.Text.t list;  (** the member [enclosing-suites] *)
}
(** One record of [tests]. *)

type edge = {
  tree : Slot_name.t;  (** the member [tree] *)
  verifies : bool;  (** [true] when the member [kind] is ["verifies"] *)
  test : Sinter_text.Text.t option;
      (** the member [source-id] when the member [source-kind] is ["test"] *)
  cited : Evidence_findings.cited;
      (** [Requirement] or [Schema] for a cited declared item of the kind
          ["req"] or ["schema"], [Other_kind] for another declared item or an
          external item, and [No_item] when [cited-kind] is ["none"] *)
  subject : Subject.t;  (** the member [subject] *)
  location : Location.t;
      (** the location from [at] to [after] in [file]: the slice location of the
          citation entry *)
}
(** One record of [edges]. *)

type report_entry = {
  source : Slot_name.t;  (** the member [source] *)
  path : Sinter_paths.Path.t;  (** the member [path] *)
  profile : string;  (** the member [profile], a segment *)
}
(** One report entry of a record of [report-imports]. *)

type narrowing = { report : int; result : int; test_id : Sinter_text.Text.t }
(** One narrowing triple of a record of [report-imports]. *)

type import = {
  tree : Slot_name.t;  (** the member [tree] *)
  index : int;  (** the member [import-index], at least 1 *)
  reports : report_entry list;  (** the member [reports]: one or more *)
  narrowing : narrowing list;
      (** the member [narrowing], or [[]] when it is absent; no two triples are
          equal *)
}
(** One record of [report-imports]. *)

val test :
  Sinter_dataflow.Record.t -> (test, Sinter_dataflow.Run_fault.t) result
(** [test record] is the record of [tests] that [record] holds. The record holds
    exactly the members [tree], [test-id], [path], [kind], [at], [after],
    [code], [name], and [enclosing-suites]. [kind] is ["test case"] or
    ["test suite"], [at] and [after] give a location in [path], [code] is a
    slice, and [name] is a non-empty array of arrays of pieces, each an object
    of exactly one member [text] or [placeholder]. *)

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

val import :
  Sinter_dataflow.Record.t -> (import, Sinter_dataflow.Run_fault.t) result
(** [import record] is the record of [report-imports] that [record] holds. The
    record holds the members [tree], [import-index], and [reports], and can hold
    [narrowing]. Each report entry holds exactly [source], [path], and
    [profile], and each triple holds exactly [report], [result], and [test-id].
    The decoder requires an [import-index], a [report], and a [result] of at
    least 1, a [profile] that is a segment, at least one report entry, and no
    two equal triples. *)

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
  outputs:Sinter_dataflow.Stream_name.t list ->
  Sinter_dataflow.Node_descriptor.t
(** [descriptor ~name ~inputs ~outputs] is the descriptor of the transform node
    [name] with the required inputs [inputs], no optional input, and the outputs
    [outputs].

    @raise Invalid_argument
      when [name] is not a node name or a list holds a name twice. *)
