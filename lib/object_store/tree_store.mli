(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The object store of a tree, as [object-store#tree-object-store@r1] defines
    it, and the canonical objects that a valid object store gives
    ([object-store#give-store-objects@r1]).

    A caller adds each file of a tree, and, when it reads the tree from a
    commit, each entry of the git tree object of that commit at every depth. The
    result does not depend on the order of the additions. The accumulator keeps
    the canonical object of each valid object file, and only the path and the
    class of each other store file. *)

(** The kind of a git tree entry, from its mode. *)
type entry_kind =
  | Tree_entry  (** mode [40000] *)
  | File_entry  (** mode [100644], [100664], or [100755] *)
  | Symbolic_link_entry  (** mode [120000] *)
  | Submodule_entry  (** mode [160000] *)

val entry_kind_of_mode : string -> entry_kind option
(** [entry_kind_of_mode mode] is the kind of the octal mode [mode] as a git tree
    object writes it, or [None] for any other text, such as ["040000"]. *)

(** The failure that the report of an invalid object store identifies. *)
type report =
  | Newer_release_required of Sinter_paths.Path.t
      (** a newer object file at this path: the report states that a newer
          release of the program is required *)
  | Broken_store_file of {
      path : Sinter_paths.Path.t;
      reason : Store_file.broken_reason;
    }  (** a broken store file at [path] *)
  | Disallowed_entry of string
      (** a disallowed git tree entry at this byte path *)

type invalid = private {
  failing_files : Store_file.t list;
      (** every store file that is not a valid object file, each a [Newer_form]
          or a [Broken], in the code point order of their paths *)
  disallowed_entries : string list;
      (** the byte path of every disallowed git tree entry, in the code point
          order of their UTF-8 bytes *)
  report : report;
      (** the first newer object file in [failing_files] when one exists,
          otherwise the first broken store file when one exists, otherwise the
          first disallowed git tree entry *)
}
(** An invalid object store. At least one of [failing_files] and
    [disallowed_entries] is not empty. *)

type t
(** The files and entries added so far. *)

val empty : t
(** [empty] holds no file and no entry. *)

val add_file : t -> Sinter_paths.Path.t -> string -> t
(** [add_file acc path bytes] adds the file of [path] with the content [bytes].
    It ignores the file when [path] is not a store path ({!Store_layout.area}),
    such as a local path. A tree holds one file at each path, so a caller adds
    each path at most once. *)

val add_entry : t -> string -> entry_kind -> t
(** [add_entry acc byte_path kind] adds the git tree entry of the full byte path
    [byte_path] (its names joined by [/]) and the kind [kind]. The entry is
    disallowed when [byte_path] is [.sinter] or [.sinter/objects] and [kind] is
    not [Tree_entry], or when [byte_path] starts with [.sinter/objects/] and
    [kind] is [Symbolic_link_entry] or [Submodule_entry]. *)

val finish : t -> (Store.t, invalid) result
(** [finish acc] is [Ok store] with the canonical object of each added valid
    object file when every added store file is a valid object file and no added
    entry is disallowed, and [Error invalid] otherwise. *)

val of_files : (Sinter_paths.Path.t * string) list -> (Store.t, invalid) result
(** [of_files files] is [finish] after [add_file] of each element of [files]. *)
