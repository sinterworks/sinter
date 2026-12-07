(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(* @cites git-versions *)

(** Repository reads of a real git repository and its working tree, as the term
    [repository-read] of the design [changes@r1] defines them.

    The library reads git objects, refs, git's index, and the git configuration
    through the [git] executable, and needs git 2.43.7 or later (or Ubuntu
    24.04's git 2.43.0 with its security updates). It reads the working tree
    through its own calls of the system, relative to open directories, with no
    symbolic link of the working tree followed. It runs only the commands
    [rev-parse], [var], [config], [for-each-ref], [symbolic-ref], [show-ref],
    [cat-file --batch-command], and [ls-files], each with the options and the
    environment that {!Environment.child} and the fixed options of every run
    give. None of these commands writes a file of the working tree or a ref, and
    none runs a hook, a filter, a pager, or a remote transport. The library runs
    no clean filter and applies no [ident] or [working-tree-encoding] conversion
    ({!Checkin}). It reads the files [shallow], [info/exclude], and
    [info/attributes] of the git directory, the excludes file, and the global
    and system attributes files as plain files, with symbolic links on their
    pathnames followed. It changes no user ID and no group ID. *)

type t
(** An open repository read. It owns one running [git cat-file] process and,
    once a function reads the working tree, one open descriptor of the root
    directory of the working tree. {!with_repository} closes both. A value of
    [t], and each {!Tree.t} made from it, is valid only until the function that
    {!with_repository} calls returns. *)

(** The failure of a repository read. *)
type error =
  | Not_a_repository of { directory : string; detail : string }
      (** [git] found no git repository from [directory]; [detail] is its
          standard error *)
  | No_working_tree  (** the git repository has no working tree *)
  | Git_failed of {
      arguments : string list;
      status : Unix.process_status;
      stderr : string;
    }  (** a run of [git] with these arguments failed *)
  | Malformed_output of { arguments : string list; detail : string }
      (** the output of a run of [git] does not have the expected form *)
  | Missing_object of Object_id.t
      (** the result needs this git object, which the object databases do not
          hold: a part that the git repository lacks, as
          [conformance#report-missing-parts] defines parts *)
  | Cannot_read of { path : string; detail : string }
      (** a call of the system failed for the byte path [path] of the working
          tree, or a file changed while the read ran *)

val with_repository :
  Environment.t ->
  directory:string ->
  (t -> ('a, error) result) ->
  ('a, error) result
(** [with_repository environment ~directory f] opens the git repository that
    [git] finds from the directory [directory] in [environment], as [git -C]
    finds it (the variables [GIT_DIR], [GIT_WORK_TREE], and the others of
    {!Environment.child} take effect), and gives [f t]. It closes the
    [git cat-file] process and the descriptor of the root directory when [f]
    returns or raises. When [directory] is a subdirectory of the working tree,
    the read still covers the whole working tree and the whole of git's index.
    The function changes no state of the process, such as the handling of a
    signal: a write to a [git] process that ended gives an error and raises no
    [SIGPIPE]. *)

val object_format : t -> Object_id.format
(** [object_format t] is the object format of the git repository. *)

val ref_commit : t -> string -> (Object_id.t option, error) result
(** [ref_commit t name] is the commit of the ref [name] ({!Ref_commit.commit})
    of the working tree, or of the git repository when it has no working tree. A
    symbolic ref whose target does not exist exists and has no commit. A root
    ref name that matches the rules of [gitglossary] ([HEAD], the five irregular
    root refs, or upper-case ASCII letters and underscores ending in [_HEAD])
    resolves as a symbolic ref or a direct root ref, and a direct root ref whose
    object is missing exists and has no commit. A name that starts with [refs/]
    and names nothing, or a name that neither starts with [refs/] nor is a root
    ref name, counts as a ref that does not exist. *)

val head_commit : t -> (Object_id.t option, error) result
(** [head_commit t] is the head commit of the working tree
    ({!Ref_commit.head_commit}), or [None] for an unborn [HEAD]. *)

val default_branch_commit :
  t -> Branch_name.t -> (Object_id.t option, error) result
(** [default_branch_commit t b] is the commit of the default branch under the
    binding [b] ({!Default_branch.commit}), with the upstream of [b] from the
    git configuration ({!Upstream.of_settings}). *)

val parents : t -> Object_id.t -> (Object_id.t list, error) result
(** [parents t c] is the parents of the commit [c], in order: none for a shallow
    commit, and the commits that the commit object names otherwise. A [c] that
    the git repository does not hold gives [Missing_object c]. *)

val merge_bases :
  t -> Object_id.t -> Object_id.t -> (Object_id.t list, error) result
(** [merge_bases t a b] is the merge bases of [a] and [b]
    ({!Commit_graph.Make.merge_bases}) over {!parents}. *)

val change_base :
  t -> Branch_name.t -> Object_id.t -> (Object_id.t option, error) result
(** [change_base t b h] is the change base of [h] under the binding [b]
    ({!Commit_graph.Make.change_base}), with the commit of the default branch
    from {!default_branch_commit}. *)

val base :
  t ->
  Base_comparison.mode ->
  default_branch:Branch_name.t ->
  head:Object_id.t option ->
  provided:string option ->
  (Object_id.t Base_comparison.base, error) result
(** [base t mode ~default_branch ~head ~provided] is the base tree of a check
    ({!Base_comparison.choose}) of the commit [h] when [head] is [Some h], or of
    a working tree with no head commit when [head] is [None]. [provided] is the
    text of the provided base commit, or [None] when the run provides none. A
    text that is not a full object name of the object format of the git
    repository, such as an abbreviated object name, gives [Invalid_base]. *)

(** The tree of a commit or of the working tree. *)
module Tree : sig
  (** Which tree. *)
  type source =
    | Commit of Object_id.t  (** the tree of this commit ({!Commit_files}) *)
    | Working_tree  (** the tree of the working tree ({!Working_tree_files}) *)

  type t
  (** A tree, valid while its repository read is open. *)

  val paths : t -> Sinter_paths.Path.t list
  (** [paths tree] is the valid path of each file of [tree], each once, in code
      point order. *)

  val content : t -> Sinter_paths.Path.t -> (string option, error) result
  (** [content tree path] is [Some bytes], the exact content of the file with
      the valid path [path], when [tree] holds that file, and [None] when it
      holds none. For a commit tree whose blob the git repository does not hold,
      it is [Error (Missing_object blob)]. *)
end

val tree : t -> Tree.source -> (Tree.t, error) result
(** [tree t source] is the tree of [source]. A commit tree needs every git tree
    object under the git tree object of the commit, and gives [Missing_object]
    for one that the git repository does not hold. The tree of the working tree
    gives [No_working_tree] when the git repository has none. *)

val uncommitted_work : t -> excluded:string list -> (bool, error) result
(** [uncommitted_work t ~excluded] is whether the working tree has uncommitted
    work relative to the excluded untracked directory prefixes [excluded]
    ({!Uncommitted_work.check}). The check converts each tracked regular file
    with {!Checkin.convert}, with the attributes of the [.gitattributes] files
    of the working tree (or, for a directory whose [.gitattributes] is absent,
    of git's index), [info/attributes], and the global and system attributes
    files. A relative pathname of the global or the system attributes file, or
    of the excludes file, names a file under the top directory of the working
    tree. A [.gitattributes] or [.gitignore] file that is a symbolic link or not
    a regular file gives no lines and no patterns.

    A submodule whose [.git] entry is a symbolic link, is not a directory or a
    regular file, or does not name a git directory counts as having no [HEAD]
    commit, so its entry differs. A [.git] file names its git directory with
    [gitdir: <pathname>], relative to the directory of the submodule when the
    pathname is relative. The pathname resolves one name after another: [.] and
    [..] are steps in place and to the parent, a name inside the outermost
    working tree must be a directory that is not a symbolic link, and a name
    outside it resolves through the system. A pathname that breaks this rule
    does not name a git directory. A submodule is read through
    [git --git-dir=<directory> --bare], with no variable that selects a
    repository. *)
