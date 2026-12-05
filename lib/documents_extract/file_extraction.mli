(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Stage 1 single-file extraction, as the specifications [code-files] and
    [tag-extraction] of the design [documents@r1] define them. Drops raw file
    bytes, [Lines.t], [Text.Indexed.t], [Cmarkit] trees, and parse trees before
    returning. *)

(** Fatal stop during single-file extraction. *)
type error =
  | Markdown_limit of Markdown_norm.limit
      (** a Markdown size, bracket-depth, or container-depth limit was exceeded
      *)
  | Pack_error of Sinter_packs.Pack.error
      (** a language pack failed to validate or hit a grammar runtime limit *)

(** Whether an extracted file was read as Markdown or as code. *)
type file_kind = Markdown | Code

type span = {
  slice : Sinter_text.Text.slice;  (** character-boundary slice in file text *)
  at : Sinter_text.Lines.position;  (** 1-based start position in file text *)
  after : Sinter_text.Lines.position;
      (** 1-based position immediately after [slice] in file text *)
}
(** A file-text origin slice paired with its 1-based start and end positions. *)

(** Single-file finding classes ([documents#give-file-findings@r1]). *)
type file_finding_class = Parse_error | Typo_tag | Ignored_tag

type file_finding = {
  class_ : file_finding_class;  (** single-file finding class *)
  subject : Sinter_findings.Subject.t;  (** finding subject *)
  location : Sinter_findings.Location.t;  (** finding location in this file *)
  message : Sinter_findings.Message.t;  (** human-readable diagnostic message *)
}
(** One single-file finding ready to receive its tree slot name in Stage 2. *)

type example_block = {
  index : int;  (** 1-based index on its parent declaration *)
  lines : int list;  (** sorted 0-based file-line indices *)
}
(** An extracted trailing [@example] block ([documents#example-block@r1]). *)

type declaration = {
  index : int;  (** 0-based index among this file's declarations *)
  kind : Sinter_identifiers.Kind_word.t;  (** declared-item kind word *)
  slug : string;
      (** leading slug written on the declaration tag line (container slug when
          [part_name] is [Some], otherwise the item slug or short part slug) *)
  part_name : string option;
      (** explicit part segment after [#] when written as [<slug>#<part>], or
          [None] *)
  revision : string option;
      (** revision label written after [@], or [None] for an unpinned [@term] *)
  span : span;  (** origin span of the declaration tag line *)
  file_lines : int list;
      (** sorted 0-based file-line indices of the declaration tag line *)
  raw_extent : int list;  (** sorted 0-based file-line indices *)
  scope : int list option;
      (** [Some lines] (sorted 0-based file-line indices) for [design] and
          [spec] ([documents#declaration-scope@r1]); [None] for other kinds *)
  example_blocks : example_block list;
      (** trailing [@example] blocks belonging to this declaration in order *)
}
(** One accepted declaration outside every example block. *)

type citation_entry = {
  target : Sinter_identifiers.Target.t;  (** parsed citation target *)
  span : span;  (** origin span of this citation entry *)
  file_lines : int list;
      (** sorted 0-based file-line indices touched by this entry *)
}
(** One citation entry of an accepted citation line outside every example block.
*)

type citation = {
  word : Sinter_identifiers.Tag_word.t;  (** citation tag word *)
  span : span;  (** origin span of the citation tag line *)
  file_lines : int list;
      (** sorted 0-based file-line indices of the citation tag line *)
  entries : citation_entry list;
      (** citation entries on this tag line in written order *)
}
(** One accepted citation tag line outside every example block. *)

type inline_citation = {
  target : Sinter_identifiers.Target.t;  (** parsed inline citation target *)
  span : span;  (** origin span of the link input *)
  file_lines : int list;
      (** sorted 0-based file-line indices touched by the link input *)
}
(** One accepted inline citation link input (including inside example blocks).
*)

type status_tag = {
  word : Sinter_identifiers.Tag_word.t;  (** status tag word *)
  span : span;  (** origin span of the status tag line *)
  file_lines : int list;
      (** sorted 0-based file-line indices of the status tag line *)
}
(** One accepted status tag line outside every example block. *)

type extern_line = {
  kind_word : Sinter_identifiers.Kind_word.t;
      (** declared-item kind word written in [@extern <kind>:<part>] *)
  part_name : string;  (** part name written after [:] *)
  span : span;  (** origin span of the [@extern] tag line *)
  file_lines : int list;
      (** sorted 0-based file-line indices of the [@extern] tag line *)
}
(** One accepted [@extern] directive line outside every example block. *)

type ack_line = {
  finding_class : Sinter_findings.Class_slug.t;
      (** finding class slug named on the [@ack] line *)
  subject : Sinter_findings.Subject.t;
      (** finding subject named on the [@ack] line *)
  hash_prefix : Sinter_text.Text.t;
      (** 8 to 64 lowercase hexadecimal digits of the acknowledged finding *)
  span : span;  (** origin span of the [@ack] tag line *)
  file_lines : int list;
      (** sorted 0-based file-line indices of the [@ack] tag line *)
}
(** One accepted [@ack] directive line outside every example block. *)

type invalid_input = { span : span  (** origin span of the invalid input *) }
(** One invalid tag-line input (outside every example block) or invalid link
    input ([documents#invalid-target-finding@r1]). *)

(** Compact per-file site inputs for Stage 2 ([documents#tree-site@r1]). *)
type site_info =
  | No_sites  (** file has no site seed inputs *)
  | Markdown_sites of {
      first_markdown_line : int;
          (** 0-based markdown-line index of the first line after front matter
          *)
      heading_lines : int list;
          (** sorted 0-based markdown-line indices of section-opening headings
          *)
      text_line_of_file_line : int option array;
          (** optional 1-based [text#line] number for each 0-based markdown line
              ([None] for empty markdown lines) *)
      seeds : int list list;
          (** non-empty sorted 0-based markdown-line lists for each site seed *)
    }  (** site-building inputs of a Markdown file *)
  | Code_sites of {
      sequences : code_site_sequence list;
          (** non-test comment sequences carrying at least one site seed *)
    }  (** site-building inputs of a code file *)

and code_site_sequence = {
  file_lines : int list;
      (** sorted 0-based file-line indices of this comment sequence *)
  text_lines : int list;
      (** sorted 1-based [text#line] numbers touched by this comment sequence *)
  seeds : int list list;
      (** non-empty sorted 0-based file-line lists for each site seed in this
          sequence *)
}

type t
(** Immutable compact Stage 1 extraction of one read file. *)

(* @satisfies documents#give-file-findings@r1
   @satisfies conformance#end-runs-at-limits@r1
   Extracts a Markdown read file, reporting non-UTF-8 content as `parse-error`
   and stopping immediately on any Markdown resource limit. *)
val extract_markdown :
  limits:Sinter_markdown_limits.Markdown_limits.t ->
  binding:Sinter_identifiers.Binding.t ->
  reader_index:int ->
  path:Sinter_paths.Path.t ->
  bytes:string ->
  (t, error) result
(** [extract_markdown ~limits ~binding ~reader_index ~path ~bytes] extracts a
    Markdown read file. Non-UTF-8 [bytes] yields [Ok] with an unreadable
    extraction carrying one [Parse_error] finding. Checks [limits] before every
    [Cmarkit.Doc.of_string] call. *)

(* @satisfies documents#give-file-findings@r1
   @satisfies documents#give-tests@r1
   @satisfies conformance#end-runs-at-limits@r1
   Extracts a code read file, reporting non-UTF-8, `no grammar`, or
   `parse failure` as `parse-error` and propagating pack or Markdown limits. *)
val extract_code :
  limits:Sinter_markdown_limits.Markdown_limits.t ->
  binding:Sinter_identifiers.Binding.t ->
  reader_index:int ->
  reader:Code_parse.code_reader ->
  path:Sinter_paths.Path.t ->
  bytes:string ->
  (t, error) result
(** [extract_code ~limits ~binding ~reader_index ~reader ~path ~bytes] extracts
    a code read file. Non-UTF-8 [bytes], [No_grammar], or [Parse_failure] yields
    [Ok] with an unreadable extraction carrying one [Parse_error] finding. Fatal
    pack errors return [Error (Pack_error _)].

    @raise Invalid_argument
      when a pure code reader returns a parse node slice outside the file body.
*)

(* @satisfies documents#give-read-files@r1
   Selects the reader for `path` (excluding `.sinter/`) and extracts when
   matched. *)
val extract :
  limits:Sinter_markdown_limits.Markdown_limits.t ->
  binding:Sinter_identifiers.Binding.t ->
  readers:Code_parse.code_reader File_readers.t ->
  path:Sinter_paths.Path.t ->
  bytes:string ->
  (t option, error) result
(** [extract ~limits ~binding ~readers ~path ~bytes] selects the reader for
    [path] via {!File_readers.read_file_reader}. Returns [Ok None] when [path]
    is excluded or matches no path set, and [Ok (Some extraction)] otherwise.

    @raise Invalid_argument
      when a matched pure code reader returns a parse node slice outside the
      file body. *)

val path : t -> Sinter_paths.Path.t
(** [path e] is the valid path of [e]. *)

val reader_index : t -> int
(** [reader_index e] is the 1-based [file-readers] pair index of [e]. *)

val file_kind : t -> file_kind
(** [file_kind e] is {!Markdown} or {!Code}. *)

val is_readable : t -> bool
(** [is_readable e] is [true] when [e] is a readable file and [false] when [e]
    is unreadable. *)

val file_lines : t -> Sinter_text.Text.slice array
(** [file_lines e] is the sorted file-line slices retained for Stage 2 (empty
    when [e] has neither declarations nor site seeds). *)

val declarations : t -> declaration list
(** [declarations e] is the accepted declarations outside every example block.
*)

val tests : t -> File_test.t list
(** [tests e] is the extracted code tests in parse-tree order (empty for
    Markdown or unreadable files). *)

val citations : t -> citation list
(** [citations e] is the accepted citation tag lines outside every example
    block. *)

val inline_citations : t -> inline_citation list
(** [inline_citations e] is the accepted inline citations of [e], including
    inside example blocks. *)

val status_tags : t -> status_tag list
(** [status_tags e] is the accepted status tag lines outside every example
    block. *)

val externs : t -> extern_line list
(** [externs e] is the accepted [@extern] lines outside every example block. *)

val acks : t -> ack_line list
(** [acks e] is the accepted [@ack] lines outside every example block. *)

val invalid_inputs : t -> invalid_input list
(** [invalid_inputs e] is the invalid tag-line inputs outside every example
    block and invalid link inputs of [e]. *)

val file_findings : t -> file_finding list
(** [file_findings e] is the single-file findings ([Parse_error], [Typo_tag],
    [Ignored_tag]) of [e]. *)

val site_info : t -> site_info
(** [site_info e] is the compact site-building input of [e]. *)

val norm_doc : t -> Markdown_norm.file_doc option
(** [norm_doc e] is [Some doc] when [e] declares at least one item, and [None]
    otherwise. *)
