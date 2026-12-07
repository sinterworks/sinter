(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = {
  file : Sinter_paths.Path.t;
  index : int;
  kind : Code_parse.test_kind;
  name : Code_parse.name_path;
  code : Sinter_text.Text.slice;
  at : Sinter_text.Lines.position;
  after : Sinter_text.Lines.position;
  enclosing_suites : int list;
  comments : Sinter_text.Text.slice list;
  comment_file_lines : int list list;
}
