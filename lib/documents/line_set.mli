(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Sets of 0-based file-line indices and innermost-item resolution
    ([documents#innermost-item@r1]). *)

type t
(** A finite set of 0-based file-line indices. *)

val empty : t
(** [empty] is the empty set. *)

val of_list : int list -> t
(** [of_list xs] is the set holding each element of [xs]. *)

val elements : t -> int list
(** [elements s] returns the elements of [s] in ascending order. *)

val is_empty : t -> bool
(** [is_empty s] is [true] when [s] has no element. *)

val mem : int -> t -> bool
(** [mem x s] is [true] when [x] belongs to [s]. *)

val add : int -> t -> t
(** [add x s] adds [x] to [s]. *)

val union : t -> t -> t
(** [union a b] is the union of [a] and [b]. *)

val diff : t -> t -> t
(** [diff a b] is the elements of [a] not in [b]. *)

val disjoint : t -> t -> bool
(** [disjoint a b] is [true] when [a] and [b] share no element. *)

val subset : t -> t -> bool
(** [subset a b] is [true] when every element of [a] belongs to [b]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] hold the same elements. *)

val innermost : ('a * t) list -> t -> 'a option
(** [innermost candidates thing] returns [Some x] when [thing] is non-empty,
    each [(y, s)] with [subset thing s] is considered, and exactly one such pair
    [(x, sx)] has [subset sx sy] for every other considered [(y, sy)]. Returns
    [None] otherwise. *)
