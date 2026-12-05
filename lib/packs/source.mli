(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Read-only sources of language-pack files for [packs#parsing@r1].

    A source reads individual pack files by entry-name sequence, either from a
    real directory tree through {!Sinter_file_read.content} or from an in-memory
    logical path map matching [packs#invalid-pack-vector@r1]. *)

(** An entry in an in-memory logical pack map. *)
type entry =
  | File of string  (** a regular file holding raw bytes *)
  | Directory  (** a directory *)
  | Symlink  (** a symbolic link *)
  | Not_regular  (** another non-regular file such as a FIFO or socket *)

(** Result of resolving one entry-name sequence in a pack source. *)
type lookup =
  | Regular_file of string
      (** the path resolved with no symbolic link along its path to a regular
          file with these raw bytes *)
  | Absent
      (** no directory entry stands at the path (or an ancestor is a regular or
          non-regular file), with no symbolic link along its ancestors *)
  | Symbolic_link  (** the target entry or an ancestor is a symbolic link *)
  | Not_a_regular_file
      (** the target entry is a directory or other non-regular file, with no
          symbolic link along its ancestors *)
  | Cannot_read of string list
      (** reading a needed directory or file failed because the system refused
          permission, reported an I/O error, or lacks a safe operation *)

type t
(** A read-only source of pack entries. Two domains or threads can use one
    source at the same time. *)

val of_directory : root:string -> t
(** [of_directory ~root] reads individual files under [root] solely through
    {!Sinter_file_read.content}. It follows no symbolic link inside [root],
    reads only directories and regular files without blocking on FIFOs or
    devices, modifies no file, and changes no process privilege. *)

val of_map : (Sinter_paths.Path.t * entry) list -> (t, string) result
(** [of_map entries] builds an in-memory logical pack source obeying the
    consistency and prefix-resolution rules of [packs#invalid-pack-vector@r1].
    It returns [Error _] when [entries] contains duplicate paths or when a
    non-directory entry is a proper path-segment prefix of another entry. *)

val lookup : t -> string list -> (lookup, Sinter_file_read.failure) result
(** [lookup source names] resolves the entry-name sequence [names] from the root
    of [source]. *)
