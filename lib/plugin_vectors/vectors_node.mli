(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The dataflow nodes [vector-reads] and [vectors] of the plugin [vectors@r1].
    The node [vector-reads] asks for the bytes of the bound vector files, and
    the node [vectors] reads them and gives the findings of the plugin. *)

val read_intents_descriptor : Sinter_dataflow.Node_descriptor.t
(** [read_intents_descriptor] is the descriptor of the node [vector-reads], of
    role [Transform], with the required inputs [declared-items] and
    [tree-paths], no optional input, and the output [read-intents]. *)

val read_intents_node :
  Vector_files.t ->
  trees:Sinter_findings.Slot_name.t list ->
  Sinter_dataflow.Node.t
(** [read_intents_node binding ~trees] is the transform node of
    {!read_intents_descriptor}. It keeps the records of the slots of [trees] and
    ignores the decoded records of other slots. At [finish], for each slot of
    [trees], it takes the declared items of the slot ({!Item.t}, with every item
    in force) and the paths of the slot, and emits one read-intent record for
    each path of {!Bindings.owners}, with the slot as its source. It emits the
    records in the code point order of the source and then of the path, each
    pair once, only after it has the records of every slot.

    The node ends the run with [Run_fault.Invalid_input] when a record does not
    decode or comes from another stream. *)

val descriptor : Sinter_dataflow.Node_descriptor.t
(** [descriptor] is the descriptor of the node [vectors], of role [Transform],
    with the required inputs [declared-items], [edges], [file-contents],
    [retirement], [tests], and [tree-paths], the optional input [test-outcomes],
    and the output [raw-findings]. *)

val node :
  Vector_files.t ->
  historical_paths:Sinter_paths.Path_set.valid option ->
  trees:Sinter_findings.Slot_name.t list ->
  Sinter_dataflow.Node.t
(** [node binding ~historical_paths ~trees] is the transform node of
    {!descriptor}. [historical_paths] is the binding of [historical-paths], or
    [None] when it is unbound. The node keeps the records of the slots of
    [trees] and ignores the decoded records of other slots. It keeps a
    file-content record only when its source is a slot of [trees] and a pair of
    [binding] has its path: it reads such a record into a {!Vector_file.t} when
    the record arrives and keeps no bytes of it. A record of the status
    [Symbolic_link] or [Not_a_regular_file] gives a file whose bytes are not
    available.

    At [finish], for each distinct slot of [trees] in code point order, the node
    does these steps:

    + It takes the declared items of the slot as an array of {!Item.t}, each in
      force exactly when a [retirement] item record of the slot with its content
      ID has [in-force] [true]. Identical declarations in containers of
      different retirement states share a content ID, so one content ID can have
      item records that differ in [deprecated] and [in-force].
    + It takes the vector file of each owner of {!Bindings.owners} from the
      file-content record whose source is the slot and whose path is the path of
      the owner.
    + It gives the findings of {!Bindings.findings}, {!Form_pins.findings},
      {!Form_pins.retired_findings} under [historical_paths], and
      {!Coverage.findings}. For {!Coverage.findings}, the tests of the slot take
      positions in the code point order of their test IDs; the slot has evidence
      when an evidence marker record of the slot has [has-evidence] [true]; and
      each [verifies] edge of the slot whose source is a test and whose cited
      item is a declared item gives one edge for each declared item of the slot
      with the cited content ID.

    The node emits the findings of every slot, in the order of the slots, only
    after the steps succeed for every slot. A run fault gives no finding.

    The node ends the run with [Run_fault.Invalid_input] when a record does not
    decode or comes from another stream; when two kept file-content records of
    one source and path differ; when a declared item of a slot of [trees] has no
    [retirement] item record of its slot and content ID; when two [retirement]
    item records of a slot of [trees] and one content ID differ in [name] or
    [state]; when two tests of a slot have one test ID; when an edge of a slot
    of [trees] whose source is a test, or a test outcome record, names a test ID
    that no test of its slot has; when two test outcome records of one slot and
    test ID differ; and when two evidence marker records of one slot differ. It
    ends the run with [Run_fault.Missing_part] when the path of an owner has no
    kept file-content record or a record of the status [No_file]. *)
