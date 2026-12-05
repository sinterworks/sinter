(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The calls of this system that the file read and the store calls make. Each
    function, except [eilseq], [estale], and [enotsup], raises [Unix.Unix_error]
    with the error that the system gives when the call fails. No call follows a
    symbolic link of the directory tree, except that [System.open_root] can
    follow one on the way to the root. *)

(** The kind of a file. *)
type kind =
  | Directory  (** a directory *)
  | Regular_file  (** a regular file *)
  | Symbolic_link  (** a symbolic link itself, not a file that it leads to *)
  | Other_kind  (** a file of another kind, such as a FIFO or a socket *)

(** The calls that a file read makes. *)
module System : sig
  type descr = Unix.file_descr
  (** An open file. *)

  val again : ('a -> 'b) -> 'a -> 'b
  (** [again f x] is [f x], called again for as long as it raises
      [Unix.Unix_error] with [EINTR]. *)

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
      [directory], not of a file that a symbolic link leads to. *)

  val check_search : descr -> unit
  (** [check_search directory] returns when the process has the search
      permission for [directory]. *)

  val listing : descr -> string list
  (** [listing directory] is the names of the listing of [directory], in any
      order, [.] and [..] maybe among them. *)

  val is_regular_file : descr -> bool
  (** [is_regular_file file] is [true] when the open file [file] is a regular
      file. *)

  val content : descr -> string
  (** [content file] is the whole content of the open regular file [file]. *)

  val close : descr -> unit
  (** [close file] closes [file]. *)

  val eilseq : int
  (** The number of the error [EILSEQ] of the system. *)

  val estale : int
  (** The number of the error [ESTALE] of the system. *)

  val enotsup : int
  (** The number of the error [ENOTSUP] of the system, or of [EOPNOTSUPP] when
      the system has no [ENOTSUP]. *)
end

val again : ('a -> 'b) -> 'a -> 'b
(** [again] is {!System.again}. *)

val mkdir_at : Unix.file_descr -> string -> unit
(** [mkdir_at directory name] creates the directory [name] in [directory], with
    the mode [0o777] less the file mode creation mask of the process. *)

val create_at : Unix.file_descr -> string -> Unix.file_descr
(** [create_at directory name] creates the regular file [name] in [directory],
    with the mode [0o666] less the file mode creation mask, and opens it for
    writing only. It fails with [EEXIST] when an entry [name] exists, of any
    kind, a symbolic link included. *)

val rename_at : Unix.file_descr -> string -> string -> unit
(** [rename_at directory source target] renames the entry [source] of
    [directory] to [target] in [directory], and replaces an entry [target] that
    is a regular file or a symbolic link. It follows no symbolic link. *)

val unlink_at : Unix.file_descr -> string -> unit
(** [unlink_at directory name] removes the entry [name] of [directory]. It fails
    for a directory, and removes a symbolic link itself. *)
