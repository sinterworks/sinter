(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Test entries, as [junit#test-entry@r1] defines them: the parts of one test
    that a JUnit reading matches with test results. *)

(** A piece of a name of a [packs#test-name@r1]. *)
type piece =
  | Text_piece of Sinter_text.Text.t  (** a text piece *)
  | Placeholder_piece of Sinter_text.Text.t
      (** a placeholder piece, with its text *)

type t = {
  id : Sinter_text.Text.t;  (** the test entry id *)
  path : Sinter_paths.Path.t;  (** the valid path of the file of the test *)
  suite : bool;  (** [true] for a test suite, [false] for a test case *)
  names : piece list list;
      (** the name path: one list of pieces for each name, in order *)
}
(** A test entry. *)
