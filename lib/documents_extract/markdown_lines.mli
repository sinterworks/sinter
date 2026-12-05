(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Markdown lines and front matter, as
    [documents#{markdown-line, front-matter}@r1] define them. *)

type line_info = {
  slice : Sinter_text.Text.slice;
  text_line : int option;
      (** [Some n] for the 1-based [text#line] number holding this non-empty
          markdown line, or [None] when the markdown line is empty *)
}
(** One [documents#markdown-line@r1] paired with its optional 1-based
    [text#line] number. *)

type t = {
  lines : line_info array;
  front_matter_end : int option;
      (** 0-based index of the closing front-matter line, when present *)
  markdown_slice : Sinter_text.Text.slice;
  first_markdown_line : int;
      (** 0-based index in [lines] of the first line of the markdown text, or
          [Array.length lines] when none *)
}
(** Markdown line split and front-matter strip of one readable Markdown file. *)

val of_indexed : Sinter_text.Text.Indexed.t -> t
(** [of_indexed indexed] splits the body of [indexed] on CRLF, LF, and lone CR,
    assigning each non-empty markdown line its 1-based [text#line] number
    (incremented on LF only) and each empty markdown line [None], and detects
    front matter. *)

val slices : t -> Sinter_text.Text.slice array
(** [slices md] returns the [Text.slice] array of all markdown lines. *)

val text_lines : t -> int option array
(** [text_lines md] returns the optional 1-based [text#line] number of each
    markdown line ([None] for empty markdown lines). *)
