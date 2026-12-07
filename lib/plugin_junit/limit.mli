(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The limits at which a check of runner data or a reading of a report file
    ends without a result, as [junit#end-report-readings@r1] allows. *)

(** A limit that a check or a reading reached. *)
type t =
  | Pattern_compile
      (** a member of [placeholders] needs more nesting of groups or more memory
          than the ECMA-262 engine allows for one compilation *)
  | Pattern_test
      (** a test of a placeholder pattern reached the limit of its steps or of
          its memory *)
  | Number_size
      (** a line or a duration of a test result is greater than
          [Sinter_json.max_integer] *)

val to_string : t -> string
(** [to_string limit] is the name of [limit] for a person, such as
    ["number size"]. *)
