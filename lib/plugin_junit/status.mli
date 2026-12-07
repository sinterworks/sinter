(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The status of a test result, as [junit#test-evidence@r1] defines it. *)

(** A status. *)
type t =
  | Pass  (** ["pass"] *)
  | Fail  (** ["fail"] *)
  | Error  (** ["error"] *)
  | Skip  (** ["skip"] *)

val to_string : t -> string
(** [to_string status] is the word of [status], such as ["pass"]. *)

val of_string : string -> t option
(** [of_string word] is the status whose word is [word], or [None] when no
    status has the word [word]. *)
