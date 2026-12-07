(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The commit of the default branch, as the term [default-branch-commit] of the
    design [changes@r1] defines it. *)

val candidates : upstream:Upstream.t -> Branch_name.t -> string list
(** [candidates ~upstream b] is the ref names of the candidate refs of the
    default branch under the binding [b], in their order: the upstream ref name
    when [upstream] is [Upstream name], then [refs/heads/] followed by [b], then
    [refs/remotes/origin/] followed by [b]. An [Unspecified] upstream gives no
    first candidate. *)

val commit :
  upstream:Upstream.t ->
  refs:('id, 'e) Ref_commit.refs ->
  Branch_name.t ->
  ('id option, 'e) result
(** [commit ~upstream ~refs b] is the commit of the default branch under the
    binding [b]: the commit ({!Ref_commit.commit}) of the first of {!candidates}
    [~upstream b] that exists in [refs], or [None] when none of them exists.
    When the first candidate that exists has no commit, the result is [None],
    and the later candidates do not count. *)
