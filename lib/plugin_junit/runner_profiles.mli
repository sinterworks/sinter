(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Bindings of the parameter [runner-profiles], as [junit#runner-profiles@r1]
    defines them: a map from profile names to runner data. *)

type t
(** A valid binding. *)

(** Why a value is not a valid binding. *)
type error =
  | Not_a_table  (** the value is not a JSON object *)
  | Bad_name of string
      (** this profile name does not match the production [segment] *)
  | Bad_profile of { profile : string; error : Runner_data.error }
      (** the value of this profile is not valid runner data, or its check
          reached a limit *)

val of_json : Sinter_json.t -> (t, error) result
(** [of_json value] is the binding of the TOML table [value], given as a JSON
    object of the same kind. It is [Error] with the first fault in the key order
    of the profile names. The empty object is a valid binding. *)

val find : t -> string -> Runner_data.t option
(** [find profiles name] is the runner data of the profile [name], or [None]
    when [name] is not a profile name of [profiles]. *)

val names : t -> string list
(** [names profiles] is the profile names of [profiles], in code point order. *)
