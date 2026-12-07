(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Decoders of the output of [git] and of the files of a git directory. Each
    decoder gives [Error detail] for bytes that do not have the form it reads,
    and never raises. *)

val lines : string -> string list
(** [lines output] is the lines of [output], each without its line feed, with no
    empty last line after a final line feed. *)

val config : string -> ((string * string option) list, string) result
(** [config output] is the entries of [git config --list -z]: each a key and
    [Some value], or [None] for an entry with no value. *)

val refs :
  Object_id.format ->
  string ->
  ((string * Object_id.t Ref_commit.target) list, string) result
(** [refs format output] is each ref of [git for-each-ref] with the format
    [%(refname)%00%(symref)%00%(objectname)%00%(objecttype)]: a symbolic ref
    names its target, a ref to a commit object points to that commit, and a ref
    to any other git object points to another git object. *)

type index_line = {
  path : string;
  mode : string;
  id : Object_id.t;
  stage : int;
  skip_worktree : bool;
  assume_unchanged : bool;
}
(** An entry of [git ls-files -s -v -z]. *)

val index : Object_id.format -> string -> (index_line list, string) result
(** [index format output] is the entries of [git ls-files -s -v -z]. The tag [S]
    or [s] marks [skip_worktree], and a lowercase tag marks [assume_unchanged].
*)

type header =
  | Missing
  | Found of { kind : string; size : int }
      (** The header line of an answer of [git cat-file --batch-command]. *)

val header : Object_id.t -> string -> (header, string) result
(** [header id line] is the header line [line] of the answer for the object name
    [id]: [Missing] for [<id> missing], and [Found] for [<id> <type> <size>]. *)

val commit :
  Object_id.format -> string -> (Object_id.t * Object_id.t list, string) result
(** [commit format content] is the git tree object and the parents, in order, of
    the commit object whose content is [content]: the [tree] line and each
    [parent] line of its header, which ends at the first empty line. *)

val tree :
  Object_id.format ->
  string ->
  ((string * string * Object_id.t) list, string) result
(** [tree format content] is each entry of the git tree object whose content is
    [content], in order: its mode, its name, and its git object. *)

val shallow : Object_id.format -> string -> Object_id.t list
(** [shallow format content] is each object name of the file [shallow]: each
    line that is a full object name of [format]. *)

val gitdir : string -> string option
(** [gitdir content] is the pathname of a [.git] file, [gitdir: <pathname>]
    followed by any number of line feeds and carriage returns, as [git] reads
    such a file, or [None] for any other content. The pathname is not empty. *)
