(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Narrow CommonMark 0.31.2 normalization helper for [sinter.documents], as the
    terms [normalized-inline-text] and [normalized-line] of the design
    [documents@r1] define them. Keeps [cmarkit] and [sinter.markdown_limits]
    isolated inside [sinter.documents_extract]. *)

(** A Markdown resource limit that stopped parsing or re-parsing. *)
type limit = Norm_state.limit =
  | Size  (** byte size limit exceeded *)
  | Brackets  (** bracket nesting depth limit exceeded *)
  | Containers  (** container nesting depth limit exceeded *)

type file_doc = Norm_state.file_doc
(** Compact normalization state for one declaration-bearing file. Holds the
    {!Sinter_markdown_limits.Markdown_limits.t} and
    {!Sinter_identifiers.Binding.t} from extraction, link reference definitions,
    and only the compact per-declaration blocks or declaration-bearing tag texts
    needed by {!normalize_item} and {!normalize_example}. *)

type citation_resolver =
  origin:Sinter_text.Text.slice option -> Sinter_identifiers.Target.t -> string
(** Resolves an accepted inline citation to its canonical target content-ID
    string (such as ["pin:..."], ["name:..."], or ["ext:..."]). [origin] is
    [Some slice] when the link comes directly from a link input of the file, and
    [None] when it comes from re-parsed text. *)

(* @satisfies documents#give-canonical-objects@r1
   `normalize_item` implements `documents#normalized-line@r1` and
   `documents#normalized-inline-text@r1` over the item's hashed lines. *)
val normalize_item :
  file_doc ->
  declaration_index:int ->
  hashed_file_lines:int list ->
  resolve:citation_resolver ->
  (Sinter_text.Text.t, limit) result
(** [normalize_item doc ~declaration_index ~hashed_file_lines ~resolve] computes
    [documents#normalized-line@r1] for the declared item at 0-based
    [declaration_index] over sorted 0-based [hashed_file_lines]. Checks
    {!Sinter_markdown_limits.Markdown_limits.check} before every internal
    CommonMark re-parse and returns [Error l] if a limit stops re-parsing.

    @raise Invalid_argument when [declaration_index] is out of range for [doc].
*)

(* @satisfies documents#give-canonical-objects@r1
   `normalize_example` implements `documents#normalized-line@r1` for a trailing
   example block. *)
val normalize_example :
  file_doc ->
  declaration_index:int ->
  example_index:int ->
  resolve:citation_resolver ->
  (Sinter_text.Text.t, limit) result
(** [normalize_example doc ~declaration_index ~example_index ~resolve] computes
    [documents#normalized-line@r1] for the 1-based [example_index]-th example
    block of the declared item at 0-based [declaration_index]. Checks
    {!Sinter_markdown_limits.Markdown_limits.check} before every internal
    CommonMark re-parse.

    @raise Invalid_argument
      when [declaration_index] or [example_index] is out of range for [doc]. *)
