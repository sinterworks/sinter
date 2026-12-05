(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The notice of uncommitted store changes, as
    [object-store#report-uncommitted-statements@r1] defines it. *)

type files
(** The store files of one tree: their valid paths and their exact content
    bytes, valid or not. *)

val empty : files
(** [empty] holds no store file. *)

val add : files -> Sinter_paths.Path.t -> string -> files
(** [add files path bytes] adds the file of [path] with the content [bytes]. It
    ignores the file when [path] is not a store path ({!Store_layout.area}). A
    tree holds one file at each path, so a caller adds each path at most once.
*)

val notice : head:files option -> work:files -> bool
(** [notice ~head ~work] is [true] when the working tree must give the notice of
    uncommitted store changes. [work] is the store files of the working tree.
    [head] is [Some] of the store files of the tree of the head commit, or
    [None] when the working tree has no head commit. With [Some head], it is
    [true] when the two sets of paths and contents differ. With [None], it is
    [true] when [work] holds at least one store file. *)
