(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The dataflow transform node [lifecycle] ([stream-contracts.md] v3): computes
    in-force successors and emits [cycle], [deleted-decision], and [retired]
    findings from [declared-items], [edges], and [retirement]. *)

val descriptor : Sinter_dataflow.Node_descriptor.t
(** [descriptor] is the descriptor of the node [lifecycle], of role [Transform],
    with the required inputs [declared-items], [edges], and [retirement], no
    optional input, and the output [raw-findings]. *)

val node :
  historical_paths:Historical_paths.t ->
  head:Sinter_findings.Slot_name.t ->
  base:Sinter_findings.Slot_name.t option ->
  Sinter_dataflow.Node.t
(** [node ~historical_paths ~head ~base] is the transform node of {!descriptor}.

    Every arriving record on [declared-items], [edges], and [retirement] is
    decoded strictly against its [stream-contracts.md] v3 schema with exact
    object keys. The node keeps [declared-items] records for [head] and for the
    slot of [base] (when [base] is [Some]), keeps [edges] and [retirement]
    records for [head], and discards decoded records of other slots.

    At [finish], the node computes:

    + In-force status and transitive successors ({!Successors.compute}) over
      [retirement] records of [head], combining duplicate [Item] records for the
      same content ID by OR-ing [in-force] when [name] and [state] agree and
      rejecting duplicate [Item] records whose [name] or [state] differs.
    + [cycle] findings ({!Cycle_findings.compute}) over declared items of [head]
      (sorted deterministically by name, file, and start position) and fitting
      [supersedes]/[refines] declared-to-declared edges of [head].
    + [deleted-decision] findings ({!Deleted_decision_findings.compute}) of
      [head] against [base] when [base] is [Some], deriving shared-set
      membership from [kind], [name], [design], and [specification]; none when
      [base] is [None]. [historical_paths] never suppresses [deleted-decision].
    + [retired] findings ({!Retired_findings.compute}) over edges of [head],
      joining [retirement] to [declared-items] on [(head, content-id)] and
      OR-ing [in_force && not (is_historical decl.file)] across all declarations
      sharing that content ID.

    Only after all validation and computation succeed does the node emit the
    findings onto [raw-findings], ordered by finding class slug (["cycle"],
    ["deleted-decision"], ["retired"]) and then by subject in code point order.
    The output does not depend on record arrival order.

    The node ends the run with [Run_fault.Invalid_input] when a record arrives
    from an unexpected stream, when any arriving record fails strict decoding
    (including unpaired [design]/[design-id] or
    [specification]/[specification-id], inconsistent [slug-owner] (a [spec] with
    no [design] and a bare slug may carry either value, because nesting is not
    visible in the record), inconsistent
    [object]/[content-id]/[content-hash]/[kind]/[name]/[deprecated], or
    inconsistent edge source/cited/target/subject members), when two
    [retirement] [Item] records for [(head, content-id)] disagree in [name] or
    [state], when a declared item of [head] lacks a [retirement] [Item] record
    or disagrees with its [name], when a [retirement] [Item] record of [head]
    names a content ID absent from [declared-items] of [head], when an
    [Effective_supersedes] record of [head] names a content ID with no
    [retirement] [Item] record, or when an edge of [head] names a declared
    source, example parent, or cited declared item absent from [declared-items]
    of [head]. *)
