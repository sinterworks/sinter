(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The files of the tree of a working tree, as the term [working-tree-file] of
    the design [changes@r1] defines them.

    [root] is the root directory of the working tree, a
    {!Working_tree.Directory}. [tracked] is the byte path of each entry of git's
    index. A valid path p gives a file when its last path segment names a
    regular file that the walk from [root] reaches through directories only,
    with no symbolic link followed, and p meets three conditions:

    + the first path segment of p is neither [.git] nor [.jj];
    + no directory on the way to the file, other than [root], holds an entry
      named [.git];
    + the UTF-8 encoding of p is in [tracked], or neither the file nor a
      directory on the way to it is ignored ({!Working_tree.entry}).

    Each function gives the first error of the producer that it meets, and no
    result. A function lists a directory only when a file can lie under it: it
    does not list an ignored directory with no byte path of [tracked] under it.
*)

val paths :
  root:('content, 'e) Working_tree.node ->
  tracked:string list ->
  (Sinter_paths.Path.t list, 'e) result
(** [paths ~root ~tracked] is the valid path of each file of the tree of the
    working tree, each once, in code point order. A [root] that is not a
    directory gives [Ok []]. *)

val find :
  root:('content, 'e) Working_tree.node ->
  tracked:string list ->
  Sinter_paths.Path.t ->
  ('content option, 'e) result
(** [find ~root ~tracked path] is [Some content], the content of the file with
    the valid path [path], when the tree of the working tree holds that file,
    and [None] when it holds no file with that valid path. It lists only the
    directories on the way to the file. *)
