(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Single-file Markdown parsing and structure extraction for
    [documents#tag-extraction@r1]. Enforces
    {!Sinter_markdown_limits.Markdown_limits.check} before calling [cmarkit]. *)

type tag_text = {
  source : Origin.source;
  line_slices : Sinter_text.Text.slice array;
      (** 0-based slices in [source] for each line of this tag text *)
  file_line_indices : int array;
      (** 0-based markdown-line index for each line of this tag text *)
  container_first : int;
      (** 0-based first markdown-line index of the owning section or list item
      *)
  container_last : int;
      (** 0-based last markdown-line index of the owning section or list item *)
  own_heading_line : int option;
      (** 0-based markdown-line index of the section-opening heading, when this
          is a section's first paragraph *)
  is_list_item : bool;
  list_item_blocks : Cmarkit.Block.t list option;
      (** direct child blocks of the owning list item, when [is_list_item] *)
  list_indentation : int;
  task_marker : string option;
      (** normalized task marker (["[ ]"] or ["[x]"]) stripped from line 1, when
          present *)
  first_content_start : int;
      (** file boundary of the first non-blank content character on line 1
          (before any task marker) *)
  paragraph_first_line : int;
      (** 0-based markdown-line index of the first line of this paragraph *)
  base_level : int;
      (** heading level of the enclosing section, or [0] before any heading *)
}
(** One Markdown [documents#tag-text@r1] produced by a section's or list item's
    first paragraph. *)

type candidate_line = { file_line : int; slice : Sinter_text.Text.slice }
(** A paragraph line or setext heading content line eligible for [ignored-tag].
*)

type t = {
  md_lines : Markdown_lines.t;
  md_source : Origin.source;
  doc : Cmarkit.Doc.t;
  md_bytes : string;
  byte_to_file_boundary : int -> int;
  first_text_line : int;
      (** 0-based index of the first markdown line of the markdown text *)
  heading_lines : (int * int) list;
      (** [(file_line_index, level)] of each section-opening heading, in order
      *)
  tag_texts : tag_text list;
  ignored_candidates : candidate_line list;
      (** paragraph lines of non-first paragraphs and content lines of setext
          headings not inside any block quote *)
  example_opener_lines : int list;
      (** sorted 0-based markdown-line indices of lines matching [example-line]
          in paragraphs not inside any block quote *)
  code_span_ranges : (int * int) list;
      (** 0-based file boundary intervals [(open_backtick, close_backtick)] of
          all CommonMark code spans in [doc] *)
  links : Sinter_inline_citations.Inline_citation.link list;
}
(** Parsed single-file Markdown structures. *)

val parse :
  limits:Sinter_markdown_limits.Markdown_limits.t ->
  binding:Sinter_identifiers.Binding.t ->
  Sinter_text.Text.Indexed.t ->
  (t, Sinter_markdown_limits.Markdown_limits.limit) result
(** [parse ~limits ~binding indexed] strips front matter, checks [limits],
    parses CommonMark 0.31.2 with [cmarkit], and extracts all structures needed
    for Stage 1 and {!Markdown_norm}. *)

val code_spans_of_doc :
  byte_to_boundary:(int -> int) ->
  source:Origin.source ->
  Cmarkit.Doc.t ->
  (int * int) list
(** [code_spans_of_doc ~byte_to_boundary ~source doc] returns the 0-based file
    boundary ranges [(open_backtick, close_backtick)] of every CommonMark code
    span in [doc]. *)

val prepare_md_bytes : Sinter_text.Text.Indexed.t -> string * (int -> int)
(** [prepare_md_bytes indexed] strips a leading BOM and replaces U+0000 with
    U+FFFD, returning [(md_bytes, byte_to_boundary)] where [byte_to_boundary]
    maps a byte offset in [md_bytes] back to a character boundary in [indexed].
*)
