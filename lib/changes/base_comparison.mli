(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The base tree of a check, as the term [base-comparison] of the design
    [changes@r1] defines it. The caller names commits by a type of its own,
    ['id]. *)

(** The comparison mode of a run. *)
type mode =
  | Branch_change
      (** the base is the change base of the checked commit, or of the head
          commit of the checked working tree *)
  | Default_branch
      (** the base is the first parent of the checked commit, or the empty tree
          for a root commit that is not a shallow commit *)

(** The base tree [B] of a check. *)
type 'id base =
  | Tree_of of 'id  (** the tree of this commit *)
  | Empty  (** the empty tree, with zero files *)
  | Lacking
      (** a part that the git repository lacks, as [conformance#input] defines
          parts; each result of the check needs that part *)
  | Invalid_base
      (** the provided base commit is an invalid input, as
          [conformance#reject-invalid-inputs] defines invalid inputs *)

(** What the git repository holds for the provided base commit of a run. *)
type 'id provided =
  | Not_provided  (** the run provides no base commit *)
  | Commit of 'id
      (** the text is a valid object name, and the git repository holds a commit
          object with that name *)
  | Not_a_commit
      (** the text is a valid object name, and the git repository holds a git
          object with that name that is not a commit object *)
  | Not_held
      (** the text is a valid object name, and the git repository holds no git
          object with that name *)
  | Not_an_object_name
      (** the text is not a full object name of the object format of the git
          repository *)

val choose :
  mode ->
  provided:'id provided ->
  head:'id option ->
  shallow:bool ->
  parents:'id list ->
  change_base:'id option ->
  'id base
(** [choose mode ~provided ~head ~shallow ~parents ~change_base] is the base
    tree of a check of the commit [h], where [head] is [Some h], or of a working
    tree with no head commit, where [head] is [None]. [shallow] is [true] when
    [h] is a shallow commit, [parents] is the parents of [h], and [change_base]
    is the change base of [h].

    A provided base commit decides first: [Commit c] gives [Tree_of c],
    [Not_held] gives [Lacking], and [Not_a_commit] and [Not_an_object_name] give
    [Invalid_base]. With [Not_provided]:

    - in [Branch_change] mode, the result is [Tree_of b] when [head] is a commit
      and [change_base] is [Some b], and [Lacking] otherwise;
    - in [Default_branch] mode, the result is [Lacking] when [head] is [None] or
      [shallow] is [true], [Tree_of p] when [p] is the first of [parents], and
      [Empty] when [parents] is empty. *)
