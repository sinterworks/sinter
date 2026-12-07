(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The environment in which the program started, as the caller gives it, and
    the environment of each [git] process that {!Repository} starts.

    A variable is a [NAME=value] text. The library reads no variable of its own
    process. *)

type t
(** The variables of the starting environment and the [git] executable. *)

type error =
  | No_git of string
      (** no [git] executable was found; the text says where the search looked
      *)

val make : variables:string list -> git:string option -> (t, error) result
(** [make ~variables ~git] is the environment whose variables are [variables].
    [git] is the absolute pathname of the [git] executable, or [None] to take
    the first regular file named [git] that the process may execute in the
    absolute directories of [PATH] of [variables], in their order. A [git] that
    is not an absolute pathname, or a search that finds no file, gives
    [Error (No_git where)]. An element of [variables] with no [=] does not
    count; for a name that two elements give, the last one counts. *)

val git : t -> string
(** [git environment] is the absolute pathname of the [git] executable. *)

val variable : t -> string -> string option
(** [variable environment name] is the value of the variable [name] of the
    starting environment, or [None] when it has none. *)

val child : t -> selecting:bool -> string array
(** [child environment ~selecting] is the environment of a [git] process: the
    variables [GIT_TERMINAL_PROMPT=0], [GIT_OPTIONAL_LOCKS=0],
    [GIT_NO_LAZY_FETCH=1], [GIT_NO_REPLACE_OBJECTS=1], and [LC_ALL=C], and these
    variables of the starting environment when it has them: [PATH] with only its
    absolute directories, [HOME], [XDG_CONFIG_HOME], the configuration variables
    [GIT_CONFIG_GLOBAL], [GIT_CONFIG_SYSTEM], [GIT_CONFIG_NOSYSTEM],
    [GIT_CONFIG_COUNT], [GIT_CONFIG_KEY_<n>], [GIT_CONFIG_VALUE_<n>], and
    [GIT_CONFIG_PARAMETERS], [GIT_ATTR_NOSYSTEM], [GIT_CEILING_DIRECTORIES], and
    [GIT_DISCOVERY_ACROSS_FILESYSTEM]. When [selecting] is [true], it also holds
    the variables that select a repository, its working tree, its index, and its
    object databases: [GIT_DIR], [GIT_WORK_TREE], [GIT_COMMON_DIR],
    [GIT_INDEX_FILE], [GIT_OBJECT_DIRECTORY], and
    [GIT_ALTERNATE_OBJECT_DIRECTORIES]. No other variable is in the result. *)
