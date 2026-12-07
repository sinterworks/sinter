(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The parameter [historical-paths] ([lifecycle#historical-paths@r1]) and the
    predicate [historical-file] ([lifecycle#historical-file@r1]). *)

type t
(** A valid binding of [historical-paths]: a valid path set. *)

(** Why a sequence of texts is not a valid binding of [historical-paths]. *)
type error =
  | Invalid_glob of Sinter_paths.Path_set.glob_error
      (** a member holds a glob text that is not a valid glob *)
  | Invalid_path_set of Sinter_paths.Path_set.fault
      (** the members do not form a valid path set *)

val empty : t
(** [empty] is the empty path set, which every rule uses when [historical-paths]
    is unbound. *)

val of_path_set : Sinter_paths.Path_set.valid -> t
(** [of_path_set set] is the binding whose valid path set is [set]. *)

val of_texts : Sinter_text.Text.t list -> (t, error) result
(** [of_texts members] validates [members] with
    {!Sinter_paths.Path_set.of_texts} and {!Sinter_paths.Path_set.validate}. It
    is [Ok binding] when [members] form a valid path set (including the empty
    list), and [Error] otherwise. *)

val is_historical : t -> Sinter_paths.Path.t -> bool
(** [is_historical paths file] is [true] when [file] is a historical file under
    [paths]: [file] is in the path set of [paths], and [file] does not have two
    or more path segments whose first segment is [".sinter"]. *)
