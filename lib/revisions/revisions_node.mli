(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The core dataflow node [revisions]: the [needs-revision] and [suspect]
    findings of a tree, computed from the streams [declared-items] and [edges].
*)

val descriptor : Sinter_dataflow.Node_descriptor.t
(** [descriptor] is the descriptor of the node [revisions], of role [Transform],
    with the required inputs [declared-items] and [edges], no optional input,
    and the output [raw-findings]. *)

val node :
  head:Sinter_findings.Slot_name.t ->
  base:Sinter_findings.Slot_name.t option ->
  Sinter_dataflow.Node.t
(** [node ~head ~base] is the transform node of {!descriptor}. It keeps the
    records of [declared-items] of the slot [head] and of the slot of [base],
    and the records of [edges] of the slot [head]. It ignores the records of
    every other slot. At [finish], it emits onto [raw-findings] one finding
    record for each finding of {!Revision_findings.needs_revision} of the items
    of [head] against the items of [base], only when [base] is [Some], and of
    {!Revision_findings.suspect} of the items and the edges of [head]. Each
    record is {!Revision_findings.to_finding_parts} with the tree [head], and
    the records come in the order of {!Revision_findings.compare}. The output
    does not depend on the order in which the records arrive.

    The node ends the run with [Run_fault.Invalid_input] when an input record is
    not a record of a ["json-value"] stream, or when it does not decode with
    {!Sinter_documents.Stream_records.Declared_item.of_json} or
    {!Sinter_documents.Stream_records.Edge.of_json}. *)
