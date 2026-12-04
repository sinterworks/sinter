(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Inspections, writes, and deletions of files in the directory [.sinter] of a
    directory tree, through calls that follow no symbolic link.

    A directory tree has a root directory, given as a pathname. The system finds
    the root from that pathname, and it can follow a symbolic link on the way,
    because a file above the root is not a file of the directory tree. Each
    other file is named by a sequence of entry names from the root: the entry
    name of the file in the root, then the entry name in that directory, and so
    on. An entry name is a byte sequence that is not empty, that holds no [/]
    and no byte 0x00, and that is not [.] or [..]. The proper ancestors of the
    file of names [n1; ...; nk] are the files of the names [n1; ...; nj] for
    each [j < k]. The system resolves each entry name as its file system
    resolves it, so a file system that ignores letter case can find a file whose
    entry name differs in letter case.

    No function follows a symbolic link of the directory tree: an inspection
    gives a symbolic link as such, and a write or a deletion refuses it. No
    function opens a file of another kind, such as a FIFO special file, so no
    function waits for another process or a device. No function changes a user
    ID, a group ID, or a privilege of the process. Each function closes each
    file descriptor that it opens exactly once, before it returns. *)

(** A limit of the program's own, at which an inspection stops. *)
type limit =
  | Descriptors  (** no free file descriptor: [EMFILE] or [ENFILE] *)
  | Memory  (** no memory: [ENOMEM], or [Out_of_memory] *)
  | File_size  (** a file too large to read whole: [EOVERFLOW] *)
  | Pathname_length
      (** the pathname of the root is too long: [ENAMETOOLONG] when the root
          opens *)

(** What an inspection finds at a sequence of entry names. *)
type inspected =
  | Regular of string
      (** the file is a regular file, with this whole content, which need not be
          valid UTF-8 *)
  | Missing
      (** no file has the names: each proper ancestor that exists is a
          directory, and the directory that holds the first missing name has no
          entry of that name *)
  | Directory  (** the file is a directory *)
  | Symbolic_link  (** the file is a symbolic link itself *)
  | Other_kind
      (** the file is a file of another kind, such as a FIFO special file *)
  | Blocked_ancestor of string list
      (** the proper ancestor of these names exists and is not a directory: a
          regular file, a symbolic link, or a file of another kind *)
  | Cannot_read
      (** the system refused a search or read permission, reported an input or
          output error, or does not support a call that the inspection needs,
          for the root, a proper ancestor, or the file *)

(** Why an inspection gives no result. *)
type failure =
  | Invalid_names
      (** the sequence is empty, or one of its names is not an entry name *)
  | Stopped of { limit : limit; names : string list }
      (** the inspection stopped at a limit of the program's own, at the file of
          these names: the empty list for the root *)
  | Failed of { names : string list; error : Unix.error }
      (** a call of the system for the file of these names gave an error that no
          other case names, such as [ENOENT] or [ENOTDIR] for the root *)

(** Why a write or a deletion changed nothing that it promises. *)
type write_error =
  | Not_in_store
      (** the sequence of names is not a sequence of entry names that the
          function accepts: its first name must be [.sinter],
          {!S.write_new_object} also needs [objects] as its second name, and
          {!S.write_local_file} also needs [local] as its second name *)
  | Ancestor_not_directory of string list
      (** the proper ancestor of these names exists and is not a directory, or,
          for {!S.ensure_dir}, the file of these names itself exists and is not
          a directory *)
  | Ancestor_missing of string list
      (** {!S.delete_regular_file} only: the proper ancestor of these names does
          not exist *)
  | Target_exists
      (** {!S.write_new_object} only: an entry of the last name already exists,
          of any kind *)
  | Target_missing
      (** {!S.delete_regular_file} only: no entry of the last name exists *)
  | Target_not_regular
      (** the entry of the last name is a directory, a symbolic link, or a file
          of another kind *)
  | System of { names : string list; error : Unix.error }
      (** a call of the system for the file of these names (the empty list for
          the root) refused or failed with [error], such as [EACCES], [EROFS],
          [ENOSPC], or [EIO] *)

(** The calls on a directory tree that a store needs. *)
module type S = sig
  val inspect : root:string -> string list -> (inspected, failure) result
  (** [inspect ~root names] is what the file of [names] is in the directory tree
      whose root is the directory at the pathname [root]. Each proper ancestor
      is checked in order from the root, and the first one that is missing or
      not a directory gives the result. Only a [Regular] file is opened, for
      reading only, and only its content is read. An inspection makes no call
      that writes. *)

  val ensure_dir : root:string -> string list -> (unit, write_error) result
  (** [ensure_dir ~root names] makes the file of [names] a directory: for each
      prefix of [names] in order from the root, it uses an existing directory,
      and creates a directory where no entry exists. It is [Ok ()] when each
      prefix then names a directory. It fails with [Ancestor_not_directory] at
      the first prefix whose file is not a directory, and with [System] when a
      call fails. It creates no directory when each prefix already names a
      directory, so it then changes nothing, even in directories without write
      permission. The first name must be [.sinter]. *)

  val write_new_object :
    root:string -> string list -> string -> (unit, write_error) result
  (** [write_new_object ~root names bytes] creates a new regular file of [names]
      with the content [bytes], after {!ensure_dir} for the proper ancestors. It
      never replaces or changes an existing entry: when an entry of the last
      name exists, it is [Error Target_exists]. When a write of the content
      fails, or when the write raises an exception, it removes the file that it
      created before it returns [System] or raises the exception again, so no
      file with only part of [bytes] remains. The first two names must be
      [.sinter] and [objects], and [names] must hold at least three names. *)

  val write_local_file :
    root:string -> string list -> string -> (unit, write_error) result
  (** [write_local_file ~root names bytes] makes the file of [names] a regular
      file with the content [bytes], after {!ensure_dir} for the proper
      ancestors. It is [Error Target_not_regular] when the entry of the last
      name exists and is not a regular file, and then changes it in no way. It
      writes [bytes] to a new temporary file in the same directory and then
      renames that file to the last name, so a reader finds either the earlier
      content or [bytes]. It removes the temporary file on each path where the
      rename does not happen. The first two names must be [.sinter] and [local],
      and [names] must hold at least three names, so the function never changes
      a file of [.sinter/objects]. *)

  val delete_regular_file :
    root:string -> string list -> (unit, write_error) result
  (** [delete_regular_file ~root names] removes the entry of the last name of
      [names] when it is a regular file. It creates no directory. It is
      [Error (Ancestor_missing _)] or [Error Target_missing] when the file does
      not exist, and [Error Target_not_regular] when the entry is not a regular
      file, and it then removes nothing. The first name must be [.sinter], and
      [names] must hold at least two names. *)
end

(** The calls of a system that {!Make} needs. Each function, except [eilseq],
    [estale], and [enotsup], raises [Unix.Unix_error] with the error of the
    system when the call fails, and runs the call again when a signal interrupts
    it. No function follows a symbolic link of the directory tree, except that
    [open_root] can follow one on the way to the root. *)
module type CALLS = sig
  type descr
  (** An open file. *)

  (** The kind of a file. *)
  type kind =
    | Directory  (** a directory *)
    | Regular_file  (** a regular file *)
    | Symbolic_link  (** a symbolic link itself, not a file that it leads to *)
    | Other_kind  (** a file of another kind, such as a FIFO special file *)

  val open_root : string -> descr
  (** [open_root pathname] opens for reading the directory at [pathname]. *)

  val open_directory : descr -> string -> descr
  (** [open_directory directory name] opens for reading the directory of the
      entry name [name] in [directory]. It fails when that file is a symbolic
      link or not a directory. *)

  val open_file : descr -> string -> descr
  (** [open_file directory name] opens for reading the file of the entry name
      [name] in [directory], and waits for no other process. It fails when that
      file is a symbolic link. *)

  val kind : descr -> string -> kind
  (** [kind directory name] is the kind of the file of the entry name [name] in
      [directory]. *)

  val file_kind : descr -> Unix.file_kind
  (** [file_kind file] is the kind of the open file [file]. *)

  val content : descr -> string
  (** [content file] is the whole content of the open regular file [file]. *)

  val close : descr -> unit
  (** [close file] closes [file]. It raises no exception other than
      [Unix.Unix_error]. *)

  val mkdir_at : descr -> string -> unit
  (** [mkdir_at directory name] creates the directory [name] in [directory]. *)

  val create_at : descr -> string -> descr
  (** [create_at directory name] creates the regular file [name] in [directory],
      and opens it for writing only. It fails with [EEXIST] when an entry [name]
      exists, of any kind, a symbolic link included. *)

  val single_write : descr -> string -> int -> int -> int
  (** [single_write file bytes offset length] writes to [file] at least one and
      at most [length] bytes of [bytes] from the index [offset], for
      [length > 0], and is the number of bytes that it wrote. *)

  val rename_at : descr -> string -> string -> unit
  (** [rename_at directory source target] renames the entry [source] of
      [directory] to [target] in [directory], and replaces an entry [target]
      that is a regular file. *)

  val unlink_at : descr -> string -> unit
  (** [unlink_at directory name] removes the entry [name] of [directory]. It
      fails for a directory. *)

  val eilseq : int
  (** The number of the error, as [Unix.EUNKNOWNERR], that a file system gives
      when it does not accept a byte sequence as an entry name. *)

  val estale : int
  (** The number of the error [ESTALE] of the system, as [Unix.EUNKNOWNERR]. *)

  val enotsup : int
  (** The number of the error [ENOTSUP] of the system, as [Unix.EUNKNOWNERR]. *)
end

(** The calls on a directory tree that a store needs, on the given calls of a
    system. *)
module Make (_ : CALLS) : S

module Posix : S
(** The calls of this system: each opens a directory relative to the open
    directory that holds it with [O_NOFOLLOW], takes the kind of an entry with
    [fstatat] and [AT_SYMLINK_NOFOLLOW], creates a directory with [mkdirat], a
    file with [openat] and [O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW], and
    renames and removes an entry with [renameat] and [unlinkat]. A call that a
    signal interrupts runs again. *)
