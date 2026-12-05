(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Caller source slots, as [dataflow#graph-execution@r1] defines them: a
    directory tree or a tree that a caller registers under a slot name, from
    which host-reader nodes read by logical path. A slot gives a node no
    pathname of the operating system. *)

type t
(** A source slot. *)

val directory_tree :
  root:string ->
  paths:(unit -> (Sinter_paths.Path.t list, Run_fault.t) result) ->
  t
(** [directory_tree ~root ~paths] is the slot of the directory tree whose root
    is the directory at the pathname [root], with the listing [paths]. Its
    {!read} reads with {!Sinter_file_read.content}: it follows no symbolic link,
    waits for no other process and no device, changes no file, and changes no
    privilege of the process. A file that the tree does not hold gives
    [No_file], a path through or to a symbolic link gives [Symbolic_link], a
    directory or a file of another kind gives [Not_a_regular_file], a refused
    permission or an input or output error gives [Error (Read_error _)], and a
    limit of the program gives [Error (Resource_limit _)]. *)

(** Directory-tree slots on the calls of the system that the argument gives. *)
module Make (_ : Sinter_file_read.SYSTEM) : sig
  val directory_tree :
    root:string ->
    paths:(unit -> (Sinter_paths.Path.t list, Run_fault.t) result) ->
    t
  (** [directory_tree ~root ~paths] is
      {!Source_slot.directory_tree}[ ~root ~paths] with its file reads made by
      {!Sinter_file_read.Walk.content} on the calls of the argument. *)
end

val make :
  read:(Sinter_paths.Path.t -> (Record.file_status, Run_fault.t) result) ->
  paths:(unit -> (Sinter_paths.Path.t list, Run_fault.t) result) ->
  t
(** [make ~read ~paths] is the slot whose file reads are [read] and whose
    listing is [paths], such as the slot of a tree of a commit. *)

val read : t -> Sinter_paths.Path.t -> (Record.file_status, Run_fault.t) result
(** [read slot path] is the status of the file at [path] in [slot], with its
    bytes when it is a regular file. *)

val paths : t -> (Sinter_paths.Path.t list, Run_fault.t) result
(** [paths slot] is the listing of [slot]. It reads no file bytes. *)
