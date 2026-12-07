(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The upstream of a branch, as item 1 of the term [default-branch-commit] of
    the design [changes@r1] defines it from the settings [branch.<name>.remote],
    [branch.<name>.merge], and [remote.<name>.fetch]. *)

(** The upstream of a branch. *)
type t =
  | Upstream of string  (** the upstream branch has this ref name *)
  | No_upstream  (** the git configuration specifies no upstream ref name *)
  | Unspecified
      (** the design does not specify the upstream: [branch.<name>.merge] has
          more than one value, a value of [remote.<name>.fetch] is not a fetch
          refspec, or two fetch refspecs map the merge ref name to different ref
          names *)

val of_settings : Settings.t -> Branch_name.t -> t
(** [of_settings settings b] is the upstream of the branch [b]. With r the last
    value of [branch.<b>.remote] and m the one value of [branch.<b>.merge]:

    - when either has no value, the result is [No_upstream];
    - when r is [.], the result is [Upstream m];
    - otherwise each value of [remote.<r>.fetch] is a fetch refspec of
      [git-fetch], used as a mapping. A refspec [src:dst], with an optional
      leading [+], maps m to [dst] when [src] equals m; when [src] holds one [*]
      and [dst] holds one [*], it maps each ref name that [src] matches, with
      [*] standing for a byte sequence, to [dst] with [*] replaced by that byte
      sequence. A refspec with no [:] has an empty destination and maps nothing.
      A negative refspec [^src] removes every mapping of m when [src] matches m.
      The result is [Upstream] of the one ref name to which the refspecs map m,
      and [No_upstream] when they map m to no ref name. *)
