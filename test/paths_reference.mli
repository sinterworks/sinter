(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The terms of paths, globs, and path sets of the design [files@r1], read
    directly, over texts as lists of characters. The time of [matches] and
    [in_set] can grow exponentially with the number of glob segments [**]. *)

val is_path : Uchar.t list -> bool
(** [is_path text] holds when [text] matches the production [path] and neither
    starts nor ends with a space or a horizontal tab. *)

val segments : Uchar.t list -> Uchar.t list list
(** [segments path] is the path segments of the valid path [path], in the order
    of their numbers. *)

val is_glob : Uchar.t list -> bool
(** [is_glob text] holds when [text] matches the production [glob]. *)

val glob_segments : Uchar.t list -> Uchar.t list list
(** [glob_segments glob] is the glob segments of the valid glob [glob], in the
    order of their numbers. *)

val matches : path:Uchar.t list -> glob:Uchar.t list -> bool
(** [matches ~path ~glob] holds when the valid path [path] matches the valid
    glob [glob], as the atom [glob-match] defines it. *)

val glob_text : Uchar.t list -> Uchar.t list
(** [glob_text member] is the glob text of the path set member [member]. *)

val is_valid_path_set : Uchar.t list list -> bool
(** [is_valid_path_set members] holds when the path set [members] is valid. *)

val in_set : path:Uchar.t list -> Uchar.t list list -> bool
(** [in_set ~path members] holds when the valid path [path] is in the set of the
    path set [members], whose glob texts are valid globs. *)
