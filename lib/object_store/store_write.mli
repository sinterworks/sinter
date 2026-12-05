(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Writes and deletions in [.sinter/] of the directory tree of a working tree,
    under the requirements of [object-store#writing@r1], in two phases.

    {!Make.prepare} is the first phase. It checks a batch of operations and
    inspects the directory tree, and it writes nothing. {!Make.apply} is the
    second phase. It writes and deletes, and it reads nothing. A caller shows
    {!Make.plan} to a person and asks for confirmation between the two phases
    when a design asks for it. The caller calls {!Make.apply} only in a run that
    had no read error and reached no resource limit, and only once for each
    prepared batch.

    The two phases check only the rules of the store. The caller checks that
    each ["approval"] and ["decline"] of a batch is accepted, under the
    acceptance rule of its design, before the caller calls {!Make.prepare}. *)

open Sinter_ontology

(** An operation of a batch. *)
type op =
  | Write_object of Object.t
      (** write the canonical byte sequence of the object at its object path *)
  | Delete_object of { id : Content_id.t; void : Content_id.t }
      (** delete the store file of the object [id], which the ["void"] [void]
          withdraws *)
  | Write_local of { path : Sinter_paths.Path.t; bytes : string }
      (** make the file at the local path [path] a regular file with the content
          [bytes] *)
  | Delete_local of Sinter_paths.Path.t
      (** delete the regular file at the local path, when one exists *)

(** What the second phase does at one path. *)
type step =
  | Create  (** it creates a new regular file *)
  | Unchanged
      (** it leaves an existing equal regular file at an object path as it is *)
  | Replace  (** it replaces the existing regular file at a local path *)
  | Delete  (** it deletes an existing regular file *)
  | Already_absent
      (** it does nothing, because no file stands at a local path *)

(** Why the first phase refuses a batch. The batch then changes nothing. *)
type refusal =
  | Not_stored_kind of Content_id.t
      (** the kind of the object is not allowed in [.sinter/objects/] *)
  | Agent_statement of Content_id.t
      (** the run is an agent execution, and the object is an ["approval"], a
          ["decline"], or a ["void"] *)
  | Invalid_timestamp of Content_id.t
      (** the statement holds a member [ts] that {!Timestamp.is_valid} rejects
      *)
  | Void_not_accepted of Content_id.t
      (** neither the working tree nor, when nothing stands at that path, the
          base store holds a valid object file of the withdrawn object at its
          object path, or the ["void"] does not copy the [revises] edges of an
          ["approval"], a ["decline"], or an extension record with [v] equal to
          1 that it withdraws *)
  | Delete_not_withdrawn of Content_id.t
      (** the working tree holds no valid object file of the object at its
          object path, or no counting ["void"] withdraws it: neither the batch
          nor the working tree holds the named ["void"] as an object that
          withdraws it, copies its [revises] edges where {!Void_not_accepted}
          asks for that, and has a [by] that the persons include *)
  | Not_local_path of Sinter_paths.Path.t
      (** the path of a local operation is not a local path *)
  | Conflict of Sinter_paths.Path.t
      (** the batch writes and deletes the same path, writes two different
          contents at one local path, or holds a local path that is a proper
          prefix of another local path of the batch, by path segments *)
  | Blocked of { path : Sinter_paths.Path.t; at : string list }
      (** a file that the first phase found at the names [at] blocks the
          operation at [path]: a proper ancestor that is not a directory, a
          target that is not a regular file, or a regular file at an object path
          with a different content *)
  | Read_error of { names : string list }
      (** an inspection could not read the file of [names] or one of its
          ancestors *)
  | Limit of { limit : Sinter_file_read.Store_fs.limit; names : string list }
      (** an inspection stopped at a limit of the program at the file of [names]
      *)

type failure = {
  path : Sinter_paths.Path.t;  (** the path of the step that failed *)
  error : Sinter_file_read.Store_fs.write_error;  (** the error of that step *)
  applied : int;  (** the number of steps that changed the tree before it *)
}
(** Why the second phase stopped. *)

(** The two phases on the calls of [Fs]. *)
module Make (_ : Sinter_file_read.Store_fs.S) : sig
  type prepared
  (** A batch that the first phase accepted, with the step at each path. *)

  val prepare :
    root:string ->
    base:Store.t option ->
    persons:Persons.t ->
    agent_execution:bool ->
    op list ->
    (prepared, refusal) result
  (** [prepare ~root ~base ~persons ~agent_execution ops] checks the batch [ops]
      against the directory tree at the pathname [root]. [base] is the store of
      the base tree, when the run compares with one. [persons] decides which
      voids count. It makes no call of [Fs] other than [Fs.inspect], and
      inspects only the target path of each operation, the object path of the
      object that each ["void"] of the batch withdraws, and the object paths of
      the object and the ["void"] of each [Delete_object], with their proper
      ancestors.

      It counts equal operations once, and then returns the first refusal among
      these checks, in this order:
      + for each written object, in the code point order of the canonical forms
        of the objects: the kind, then the agent execution, then the [ts];
      + the area of each local path;
      + the conflicts of the batch;
      + the inspections of each [Write_object], then of each [Delete_object],
        then of each [Write_local], then of each [Delete_local], with the
        withdrawal rules and the target path of each operation.

      An inspection that cannot read a file gives [Read_error], and one that
      stops at a limit gives [Limit]. At an object path, a missing file gives
      [Create], an existing regular file with the same content gives
      [Unchanged], and every other file gives [Blocked]. At a local path, a
      missing file gives [Create] or [Already_absent], an existing regular file
      gives [Replace] or [Delete], and every other file gives [Blocked]. *)

  val plan : prepared -> (Sinter_paths.Path.t * step) list
  (** [plan prepared] is the step at each target path of the batch, in the code
      point order of the paths. It names each path once, also when two
      [Delete_object] operations name one object with two different ["void"]s.
  *)

  val apply : prepared -> (unit, failure) result
  (** [apply prepared] runs each [Create] and [Replace] step, and then each
      [Delete] step, each in the code point order of the paths. It calls
      [Fs.write_new_object] for an object, [Fs.write_local_file] for a local
      file, and [Fs.delete_regular_file] for a deletion. It makes no call for an
      [Unchanged] or an [Already_absent] step. It stops at the first error, and
      makes no further call. *)
end
