(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Reads of a working tree that follow no symbolic link that is a file of the
    working tree.

    Each function raises [Unix.Unix_error] when a call of the system fails in a
    way that this interface does not name. A name is a byte sequence with no
    byte [/] and no byte 0x00. A relative path is a byte sequence of names with
    the byte [/] between each two of them, or the empty byte sequence. *)

(** The kind of a file, from the file itself and not from a file that a symbolic
    link leads to. *)
type kind =
  | Directory
  | Regular_file of { executable : bool }
      (** [executable] is [true] when the owner execute bit ([S_IXUSR]) is set
      *)
  | Symbolic_link
  | Other_kind

val open_root : string -> Unix.file_descr
(** [open_root path] opens the directory at the pathname [path] for reading. The
    caller owns the descriptor and closes it with [Unix.close]. *)

val open_directory : Unix.file_descr -> string -> Unix.file_descr
(** [open_directory root path] opens the directory at the relative path [path]
    under the directory [root], one name after another, with no symbolic link
    followed. The empty [path] gives a new descriptor of [root]. It raises
    [Unix.Unix_error] with [ELOOP], [ENOTDIR], or [ENOENT] when a name is a
    symbolic link, is not a directory, or does not exist, and with [EINVAL] when
    a name is [.] or [..]. The caller owns the descriptor and closes it with
    [Unix.close]. *)

val list : Unix.file_descr -> (string * kind) list
(** [list directory] is each entry of [directory] other than [.] and [..], with
    its kind, in an order that this interface does not fix. An entry that
    disappears during the listing is not in the result. *)

val read_link : Unix.file_descr -> string -> string
(** [read_link directory name] is the target bytes of the symbolic link [name]
    of [directory]. It raises [Unix.Unix_error] with [EINVAL] when [name] is not
    a symbolic link. *)

val read_file : Unix.file_descr -> string -> string option
(** [read_file directory name] is [Some content], the bytes of the regular file
    [name] of [directory], or [None] when [name] does not exist, is a symbolic
    link, or is not a regular file when it opens. The open does not wait for
    another process to open a pipe. *)

val with_directory : Unix.file_descr -> string -> (Unix.file_descr -> 'a) -> 'a
(** [with_directory root path f] is [f directory], where [directory] is
    {!open_directory} [root path]. The descriptor closes when [f] returns or
    raises. *)
