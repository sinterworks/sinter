(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Single-file code extraction: code characters, comment sequences, comment
    lines, attachment, tests, tag texts, and declaration scopes
    ([documents#code-files@r1]). *)

type tag_text = {
  sequence_index : int;
  source : Origin.source;
  line_slices : Sinter_text.Text.slice array;
      (** 0-based slices in [source] for each line of this tag text *)
  file_line_indices : int array;
      (** 0-based index into [t.file_lines] for each line of this tag text *)
  attached_target : Sinter_text.Text.slice option;
  is_test_comment : bool;
  no_code_before : bool;
  text_lines : int list;
      (** sorted 1-based [text#line] numbers touched by any comment node of this
          sequence *)
}
(** One [documents#tag-text@r1] produced by a tagged comment sequence. *)

type t = {
  file_lines : Sinter_text.Text.slice array;
  tag_texts : tag_text list;
  tests : File_test.t list;
}
(** Extracted structures of one readable code file. *)

val extract :
  Sinter_paths.Path.t ->
  Sinter_text.Text.Indexed.t ->
  Sinter_text.Lines.t ->
  Code_parse.comment_sigils ->
  Code_parse.nodes ->
  t
(** [extract path indexed lines sigils nodes] extracts file lines, tag texts,
    and tests from a parsed code file.

    @raise Invalid_argument
      when a parse node carries a slice outside the body of [lines]. *)

val spec_scope : t -> tag_text -> int list
(** [spec_scope file tt] computes the sorted 0-based file-line indices of
    [documents#declaration-scope@r1] for a [spec] declared in [tt]. *)
