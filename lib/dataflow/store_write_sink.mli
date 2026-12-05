(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The terminal sink [store-write], as [dataflow#evaluate-store-write-sink@r1]
    defines it, on the two phases of {!Sinter_object_store.Store_write}. *)

open Sinter_findings

type target = {
  root : string;  (** the pathname of the root of the target working tree *)
  base : Sinter_object_store.Store.t option;
      (** the valid object files of the base tree, when the run has one *)
  persons : Sinter_ontology.Persons.t;  (** the persons whose voids count *)
  agent_execution : bool;
      (** whether the run is an agent execution, as
          {!Sinter_object_store.Agent_marker.is_agent_execution} decides from
          the names of the environment variables that the caller gives *)
  confirm : Message.t list -> bool;
      (** asks a person, outside standard input, the arguments, and the
          environment, to confirm the batch after showing the person the display
          items; [true] when the person confirmed. The sink calls it at most
          once, and only for a batch that writes an ["approval"], a ["decline"],
          or a ["void"], or that holds a display item. *)
}
(** The inputs of the sink. *)

type outcome = {
  confirm_items : Message.t list;
      (** every [confirm] item of every object write of the batch, each once, in
          code point order *)
  steps : (Sinter_paths.Path.t * Sinter_object_store.Store_write.step) list;
      (** the step at each target path, in code point order of the paths *)
}
(** What an applied batch did. *)

(** The sink on the calls of [Fs]. *)
module Make (_ : Sinter_file_read.Store_fs.S) : sig
  val evaluate :
    target ->
    (Node_name.t * Store_write_intent.t) list ->
    (outcome, Run_fault.t) result
  (** [evaluate target emissions] checks the batch [emissions] on the pre-write
      state of [target], asks for confirmation when the batch needs one, and
      then applies the writes before the deletions. It is [Error] with no write
      and no deletion when an emission breaks the slot confinement of its
      producer, when {!Sinter_object_store.Store_write.Make.prepare} refuses the
      batch ([Read_error] for an inspection that cannot read, [Resource_limit]
      for a limit, and [Invalid_input] otherwise), or when the person does not
      confirm. It is [Error (Store_apply_failed _)] when the system refuses or
      fails a write or a deletion, after which it makes no further change. *)
end
