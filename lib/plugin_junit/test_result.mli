(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Test results, as [junit#case-result@r1] defines them for one case element of
    a JUnit XML report. *)

type t = {
  parts : Sinter_text.Text.t list;
      (** the name parts, or [[]] when the test result has no name parts *)
  name : Sinter_text.Text.t;
      (** the name parts joined with one space between each adjacent pair *)
  status : Status.t;  (** the status *)
  file : Sinter_text.Text.t option;
      (** the file, as the report writes it, when the test result has one *)
  line : int option;  (** the line, at least 1, when the test result has one *)
  duration : int option;
      (** the duration in whole milliseconds, when the test result has one *)
}
(** A test result. *)
