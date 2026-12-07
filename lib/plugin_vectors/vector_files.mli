(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Bindings of the parameter [vector-files], as the schema
    [vectors#vector-files@r1] defines them. *)

type t
(** A valid binding of [vector-files]: a finite set of pairs of a target name
    and a valid path, in which no two pairs have equal target names and no two
    pairs have equal paths. *)

(** Why a list of pairs is not a valid binding. *)
type error =
  | Not_a_target_name of Sinter_text.Text.t
      (** the target name is neither a slug nor a full name *)
  | Not_a_path of Sinter_text.Text.t  (** the file path is not a valid path *)
  | Store_path of Sinter_paths.Path.t
      (** path segment 1 of the file path is [.sinter] *)
  | Repeated_target_name of Sinter_text.Text.t
      (** an earlier pair has this target name *)
  | Repeated_path of Sinter_paths.Path.t
      (** an earlier pair has this file path *)

val empty : t
(** [empty] is the binding that holds no pair. Every rule uses it when
    [vector-files] is unbound. *)

val make : (Sinter_text.Text.t * Sinter_text.Text.t) list -> (t, error) result
(** [make pairs] is [Ok binding] when [pairs], each a target name and a file
    path, form a valid binding, and [binding] then holds these pairs. The order
    of [pairs] has no effect on [binding].

    It is [Error] otherwise. [make] checks the pairs in their order, and for
    each pair it checks, in this order, the target name ([Not_a_target_name]),
    the file path ([Not_a_path], then [Store_path]), and the pairs before it
    ([Repeated_target_name], then [Repeated_path]). The error is the first one
    that it finds. A path of one segment [.sinter] gives [Store_path]. *)

val pairs : t -> (Sinter_text.Text.t * Sinter_paths.Path.t) list
(** [pairs binding] is the pairs of [binding], in the code point order of their
    target names. *)

val binds_path : t -> Sinter_paths.Path.t -> bool
(** [binds_path binding path] is [true] when a pair of [binding] has the file
    path [path], and [false] otherwise. *)
