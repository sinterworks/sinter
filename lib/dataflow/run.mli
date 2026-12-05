(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Runs of dataflow graphs, as [dataflow#run-graph@r1] defines them.

    A run calls each node in this process; it starts no process of the operating
    system. It holds the records of a stream only until each node that reads the
    stream has received them, so a byte reader holds the bytes of one file at a
    time. It reads no environment variable, no argument, and no terminal. *)

open Sinter_findings

type outcome = {
  findings : Finding_parts.t list;
      (** the results of the sink [finding]: each distinct finding once, in the
          code point order of the canonical forms of their records *)
  reports : Report_record.t list;
      (** the notices of the sink [report]: each distinct record once, in the
          code point order of their canonical forms *)
  store : Store_write_sink.outcome option;
      (** what the sink [store-write] applied, or [None] when the run had no
          target working tree *)
}
(** The terminal results of a run with no run fault. *)

(** Runs on the calls of [Fs] for the sink [store-write]. *)
module Make (_ : Sinter_file_read.Store_fs.S) : sig
  val run :
    ?on_allocation:(Node_name.t -> float -> unit) ->
    Graph.t ->
    sources:(Stream_name.t * Sinter_json.t list) list ->
    slots:(Slot_name.t * Source_slot.t) list ->
    store:Store_write_sink.target option ->
    (outcome, Run_fault.t) result
  (** [run ?on_allocation graph ~sources ~slots ~store] runs [graph] on the
      caller source map [sources], the caller source slots [slots], and the
      target [store] of the sink [store-write].

      It is [Error (Invalid_input _)] before any node runs when [sources] names
      a port twice, misses a port of the graph, or names another stream, when a
      source record does not meet the schema of the kind of its port, or when
      [slots] names a slot twice. During the run, it ends on the first run
      fault: a node fault, an emission that {!Node.emit} refuses, a read intent
      that names no slot of [slots], an error of a slot read or listing, a
      refusal of the sink [finding], an emission onto [store-write] when [store]
      is [None], or a refusal of {!Store_write_sink.Make.evaluate}. A run fault
      gives no finding result and no report notice, and writes and deletes
      nothing, other than the changes that the sink [store-write] applied before
      the system refused a change.

      Each node receives the active-streams record of the graph when it lists
      [active-streams] as an input, and each record of each of its input streams
      once for each emission, and finishes after every producer of its inputs.
      The sink [store-write] runs after every node has finished. The results are
      the same for every order of the nodes that the graph allows and for every
      order of the records of each stream.

      When [on_allocation] is given, the run calls it once for each node, after
      a run with no run fault, with the number of bytes that
      {!Gc.allocated_bytes} counted while the code of that node ran. *)
end
