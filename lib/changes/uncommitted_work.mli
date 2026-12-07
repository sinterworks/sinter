(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Uncommitted work in a working tree, as the term [uncommitted-work] of the
    design [changes@r1] defines it.

    A byte path is a byte sequence of names with the byte [/] between each two
    of them, relative to the root directory of the working tree; it need not be
    valid UTF-8. The caller names blobs and commits by a type of its own, ['id]:
    the object names of a git repository, or the contents of the vector forms.
*)

(** The normalized file mode of an entry. *)
type mode =
  | Regular  (** a non-executable regular file: mode [100644] or [100664] *)
  | Executable  (** an executable regular file: mode [100755] *)
  | Symbolic_link  (** a symbolic link: mode [120000] *)
  | Submodule  (** a submodule: mode [160000] *)

val mode_of_text : string -> mode option
(** [mode_of_text mode] is the normalized file mode of the text [mode]:
    [Some Regular] for [100644] and [100664], [Some Executable] for [100755],
    [Some Symbolic_link] for [120000], [Some Submodule] for [160000], and [None]
    for every other text. *)

type 'id head_entry = { path : string; mode : mode; id : 'id }
(** A non-tree entry of the git tree object of the head commit: its byte path,
    its mode, and its blob (for a regular file or a symbolic link) or its commit
    (for a submodule). *)

type 'id index_entry = {
  path : string;  (** the byte path *)
  mode : mode;  (** the mode *)
  id : 'id;  (** the blob or the submodule commit *)
  stage : int;  (** the stage: 0, or 1 to 3 for an unmerged entry *)
  skip_worktree : bool;  (** git's index marks the entry [skip-worktree] *)
  assume_unchanged : bool;  (** git's index marks the entry [assume-unchanged] *)
}
(** An entry of git's index. *)

type ('id, 'e) submodule = {
  head : unit -> ('id option, 'e) result;
      (** the [HEAD] commit of the submodule, or [None] when the submodule has
          no [HEAD] commit or its [.git] entry cannot be read without following
          a symbolic link *)
  dirty : unit -> (bool, 'e) result;
      (** whether the working tree of the submodule has uncommitted work, with
          no excluded untracked directory prefix *)
}
(** The state of a submodule whose directory holds a [.git] entry. *)

val check :
  head:'id head_entry list ->
  index:'id index_entry list ->
  file_mode:bool ->
  excluded:string list ->
  equal_id:('id -> 'id -> bool) ->
  same_blob:('id -> string -> (bool, 'e) result) ->
  submodule:(string -> ('id, 'e) submodule) ->
  root:(Checkin.outcome, 'e) Working_tree.node ->
  (bool, 'e) result
(** [check ~head ~index ~file_mode ~excluded ~equal_id ~same_blob ~submodule
     ~root] is [Ok true] when the working tree has uncommitted work relative to
    the excluded untracked directory prefixes [excluded], and [Ok false] when it
    has none. [head] is the head entries, [[]] for an unborn [HEAD]; [index] is
    the entries of git's index, with no two entries of one stage sharing a byte
    path; [file_mode] is the boolean of [core.fileMode]; [equal_id a b] tells
    whether two blobs or two commits are the same; [same_blob id bytes] tells
    whether the blob [id] holds exactly [bytes]; [submodule path] gives the
    state of the submodule at the byte path [path]; and [root] is the root
    directory of the working tree, with each regular file giving its check-in
    conversion ({!Checkin.convert}). Any of the three conditions below makes the
    result [Ok true]:

    + git's index holds an entry of a stage other than 0, or the stage-0 entries
      differ from [head] in a byte path, a mode, or a blob or commit;
    + for a stage-0 entry that is neither [skip_worktree] nor
      [assume_unchanged], the entry at its byte path, reached with no symbolic
      link followed and the root entry [.git] left out, is absent or of another
      kind; or, for a regular file, differs in the owner execute bit while
      [file_mode] is [true], or has a {!Checkin.Converted} blob that is not the
      blob of the entry ({!Checkin.Clean_filter} matches every blob); or, for a
      symbolic link, has other target bytes; or, for a submodule whose directory
      holds a [.git] entry, has a [head] that is not the commit of the entry, or
      is [dirty] (a directory that holds no [.git] entry does not differ);
    + a regular file, a symbolic link, or a directory that holds a [.git] entry
      is at a byte path p that is not in git's index, is not ignored and lies
      under no ignored directory, and neither equals a prefix q of [excluded]
      nor starts with q followed by [/]. The check does not look inside a
      directory, other than [root], that holds a [.git] entry, inside a
      directory at the byte path of a stage-0 submodule entry, or, for this
      condition, inside an ignored directory.

    The check stops at the first difference that it finds, and gives the first
    error of a function that it calls. It lists a directory only when the
    directory holds an index entry or can hold an entry that counts for
    condition 3. *)
