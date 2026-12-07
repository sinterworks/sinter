(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Tests extracted from a single readable code file, as the term [file-test]
    and the requirement [give-tests] of the design [documents@r1] define them.
*)

type t = {
  file : Sinter_paths.Path.t;  (** valid path of the code file *)
  index : int;
      (** 1-based index of this test in [file] in [packs#parse-tree-order@r1] *)
  kind : Code_parse.test_kind;  (** test case or test suite *)
  name : Code_parse.name_path;  (** name path of the test node *)
  code : Sinter_text.Text.slice;  (** code slice of the test node *)
  at : Sinter_text.Lines.position;
      (** 1-based start position of [code] in [file] *)
  after : Sinter_text.Lines.position;
      (** 1-based end position immediately after [code] in [file] *)
  enclosing_suites : int list;
      (** 1-based indices in [file] of enclosing [Test_suite] tests, in
          [packs#parse-tree-order@r1] *)
  comments : Sinter_text.Text.slice list;
      (** slices of attached comment sequences on this test, sorted by start
          boundary *)
  comment_file_lines : int list list;
      (** for each attached tagged comment sequence on this test, the sorted
          0-based file-line indices that its tag text joins *)
}
(** One [documents#file-test@r1] with its resolved positions and attached
    comment-sequence lines. *)
