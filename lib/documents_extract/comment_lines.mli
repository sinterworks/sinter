(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Slice lines, shared margin computation, and comment-line sigil stripping for
    [documents#{slice-line, comment-line}@r1]. *)

val slice_lines :
  Sinter_text.Text.slice array ->
  Sinter_text.Text.slice ->
  Sinter_text.Text.slice list
(** [slice_lines all_lines slice] returns the [documents#slice-line@r1] slices
    of [slice] over the file's [text#line] slice array [all_lines], ordered by
    start boundary. *)

val margin : string list -> string
(** [margin texts] returns the [documents#comment-line@r1] shared leading
    space/tab margin of [texts]. *)

val comment_lines :
  Sinter_text.Text.Indexed.t ->
  Sinter_text.Text.slice array ->
  Code_parse.comment_sigils ->
  Sinter_text.Text.slice ->
  Sinter_text.Text.slice list
(** [comment_lines indexed all_lines sigils node_slice] returns the
    [documents#comment-line@r1] slices of one tagged comment node. *)
