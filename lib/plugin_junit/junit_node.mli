(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The dataflow nodes [report-reads] and [junit] of the plugin [junit@r1]. *)

val read_intents_node :
  trees:Sinter_findings.Slot_name.t list -> Sinter_dataflow.Node.t
(** [read_intents_node ~trees] is the transform node [report-reads]. It reads
    the required stream [report-imports] and writes the stream [read-intents].
    For each record of [report-imports] whose [tree] is a slot of [trees], it
    asks for the file of each report entry: at [finish], it emits one
    read-intent record for each distinct pair of [source] and [path], in the
    code point order of the source and then of the path. It ends the run with
    [Run_fault.Invalid_input] when a record does not decode, such as when the
    [profile] of a report entry is not a segment, or when a record comes from
    another stream. *)

val node :
  ?report_sources:Sinter_findings.Slot_name.t list ->
  Runner_profiles.t ->
  trees:Sinter_findings.Slot_name.t list ->
  Sinter_dataflow.Node.t
(** [node ?report_sources profiles ~trees] is the transform node [junit]. It
    reads the required streams [tests], [edges], [report-imports], and
    [file-contents], and writes the streams [test-outcomes] and [raw-findings].
    It writes no store-write intent, so a run keeps no import.

    The node keeps the records of the slots of [trees] and ignores the decoded
    records of other slots, so an import counts only for the tree for which it
    is given. It keeps the status of each file-content record. When
    [report_sources] is given, the node keeps only the file-content records
    whose source is a slot of [report_sources]: it drops each other file-content
    record when the record arrives, keeps none of its bytes, and does not
    compare it with other records. When [report_sources] is absent, the node
    keeps every file-content record. At [finish], for each distinct slot of
    [trees] in code point order, it does these steps:

    + It takes the tests of the slot, in the code point order of their test IDs,
      as the report test entries, with the test ID as the test entry id.
    + It reads each report file of each import of the slot, in the order of the
      member [import-index], with the runner data of its profile and the bytes
      of the kept file-content record of its [source] and [path].
    + It gives each result link to every test whose path, name, and kind equal
      those of the linked test entry, and evaluates the outcomes
      ({!Outcomes.evaluate}).
    + It makes one evidence marker record, then one test outcome record for each
      test, and then the findings of {!Evidence_findings.compute} for the
      [verifies] edges whose source is a test and for the tests with an
      ambiguous result. The subject of the finding of such a test is its path,
      [@L], its line, [C], and its column at the start of its code slice.

    The node emits the records of every slot, in the order of the slots, only
    after the steps succeed for every slot.

    The node ends the run with [Run_fault.Invalid_input] when a record does not
    decode or comes from another stream; when the [profile] of a report entry is
    not a segment, also in a record of a slot that is not in [trees]; when two
    kept file-content records of one source and path differ; when two tests of
    the slot have one test ID; when a member [enclosing-suites] names an unknown
    test, a test that is not a test suite of the same file, the test itself, or
    one test twice, or when the enclosing relation has a cycle; when two imports
    of the slot have one [import-index]; when a profile is not a profile name of
    [profiles]; when a narrowing triple or an edge of source kind ["test"] names
    an unknown test ID; and when the narrowing of an import is not valid. It
    ends the run with [Run_fault.Missing_part] when the file of a report entry
    has no kept file-content record or is not a regular file, and with
    [Run_fault.Resource_limit] when a reading reaches a {!Limit.t}. A run fault
    gives no outcome and no finding, also when the steps succeeded for another
    slot. *)
