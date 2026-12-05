(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Valid bindings of the parameter [file-readers] and read-file selection, as
    the schema [file-readers], the term [read-file], and the requirement
    [give-read-files] of the design [documents@r1] define them. *)

(** A reader paired with a path set in a [file-readers] binding. *)
type 'pack reader =
  | Markdown  (** the [markdown] reader *)
  | Pack of 'pack  (** a language pack reader *)

type 'pack t
(** A valid binding of [file-readers]. Every path set in the binding is valid.
*)

(** Why {!make} rejects a binding. Names the lowest 1-based pair index that
    fails. *)
type error =
  | Invalid_glob of { pair : int; error : Sinter_paths.Path_set.glob_error }
      (** a glob text of this pair's path set is not a valid glob *)
  | Invalid_path_set of { pair : int; fault : Sinter_paths.Path_set.fault }
      (** this pair's path set fails path-set validation *)

(* @satisfies conformance#reject-invalid-inputs@r1
   Invalid path sets yield an error naming the lowest 1-based failing pair and
   no binding value. *)
val make :
  ('pack reader * Sinter_text.Text.t list) list -> ('pack t, error) result
(** [make pairs] validates each path set in order and returns [Ok binding], or
    [Error] for the lowest 1-based pair index whose path set is not valid. *)

val pairs : 'pack t -> ('pack reader * Sinter_paths.Path_set.valid) list
(** [pairs binding] returns the validated pairs in binding order. *)

val is_excluded_path : Sinter_paths.Path.t -> bool
(** [is_excluded_path path] is [true] when [path] starts with [.sinter/] (two or
    more path segments with segment 1 equal to [".sinter"]), and [false]
    otherwise. *)

val reader : 'pack t -> Sinter_paths.Path.t -> (int * 'pack reader) option
(** [reader binding path] returns [Some (index, r)] for the first 1-based pair
    whose path set contains [path], or [None] when no pair matches. *)

(* @satisfies documents#give-read-files@r1
   Read-file selection excludes paths under `.sinter/` and returns the reader of
   the first matching path set in binding order. *)
val read_file_reader :
  'pack t -> Sinter_paths.Path.t -> (int * 'pack reader) option
(** [read_file_reader binding path] returns [None] when {!is_excluded_path}
    holds for [path], and {!reader}[ binding path] otherwise. *)
