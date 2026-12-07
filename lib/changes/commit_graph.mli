(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Commits and their parents, as the design [changes@r1] defines them: the
    parents of a commit, ancestry, merge bases, and change bases.

    The caller names each commit by a value of a type of its own, such as an
    object name, and gives the parents of a commit through a function. The
    ancestry of a commit c is the smallest set of commits that holds c and holds
    every parent of every commit in that set.

    Each function reads the parents of a commit only through the function that
    the caller gives, and only for commits that its walk reaches. The time of
    each function is at most proportional to n log n, for n the number of the
    commits whose parents it reads and of their parents, and no function uses
    stack space that grows with the number of commits. Each function ends on
    every graph, also on a graph in which a commit is in the ancestry of one of
    its parents. *)

(** [Make (Id)] gives the functions over the commits that the values of [Id.t]
    name, with [Id.compare] telling two commits apart. *)
module Make (Id : Map.OrderedType) : sig
  type 'e graph = Id.t -> (Id.t list, 'e) result
  (** A graph gives, for a commit, its parents in their order: [Ok parents]. It
      gives [Error e] when the parents of the commit cannot be read. The
      functions below give the first such [Error e] that they meet, and no
      result. *)

  val parents : named:Id.t list -> shallow:bool -> Id.t list
  (** [parents ~named ~shallow] is the parents of a commit whose commit object
      names the commits [named], in that order. It is [named] when [shallow] is
      [false], and [[]] when [shallow] is [true], for a shallow commit: a commit
      that the file [shallow] of the git directory names, as the term
      [shallow-commit] of the design [changes@r1] defines it. *)

  val merge_bases : 'e graph -> Id.t -> Id.t -> (Id.t list, 'e) result
  (** [merge_bases graph a b] is the merge bases of [a] and [b], each once, in
      the order of [Id.compare]. A common ancestor of [a] and [b] is a commit in
      the ancestry of both, and a merge base is a common ancestor that is in the
      ancestry of no other common ancestor. *)

  val change_base :
    'e graph -> default:Id.t option -> Id.t -> (Id.t option, 'e) result
  (** [change_base graph ~default h] is the change base of [h] when [default] is
      the commit of the default branch: [Some b] when [h] and [default] have
      exactly one merge base [b], and [None] when they have none or more than
      one, or when [default] is [None], for a default branch that has no commit.
  *)
end
