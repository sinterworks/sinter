(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Internal compact normalization state and builders shared between
    {!File_extraction} and {!Markdown_norm}. Pre-extracts all block and inline
    data needed for normalization during Stage 1 so that [Cmarkit.Doc.t], raw
    file bytes, text indices, and whole-file line arrays are dropped before
    extraction returns. *)

(** A Markdown resource limit that stopped parsing or re-parsing. *)
type limit =
  | Size  (** byte size limit exceeded *)
  | Brackets  (** bracket nesting depth limit exceeded *)
  | Containers  (** container nesting depth limit exceeded *)

val of_markdown_limit : Sinter_markdown_limits.Markdown_limits.limit -> limit
(** [of_markdown_limit l] converts a
    {!Sinter_markdown_limits.Markdown_limits.limit} to {!limit}. *)

type tag_line_info = {
  file_line : int;  (** 0-based file-line index of this line *)
  is_tag_line : bool;  (** [true] when this line begins a tag line *)
  is_ack : bool;  (** [true] for an accepted or invalid [@ack] line *)
  is_accepted_extern : bool;  (** [true] for an accepted [@extern] line *)
  is_accepted : bool;  (** [true] for an accepted tag line *)
  declaration_index : int option;
      (** [Some idx] when this line is the declaration of declared item [idx] *)
  inline_description : string option;
      (** [Some desc] for an accepted declaration, citation, or status tag with
          non-empty inline description *)
  tag_line_text : string;  (** full [tag-line-text] for unaccepted tag lines *)
  content_text : string;
      (** paragraph content text (Markdown) or raw tag-text line text (code) *)
  raw_line_text : string;
      (** raw tag-text line text (used for code cluster margin computation) *)
  task_marker : string option;
      (** normalized task marker (["[ ]"] or ["[x]"]) when present on this line
      *)
}
(** Pre-extracted per-line data of a tag text for cluster normalization. *)

type md_tag_text_norm = {
  paragraph_first_line : int;  (** 0-based markdown-line index of line 1 *)
  has_tag_line : bool;  (** [true] when this paragraph holds any tag line *)
  lines : tag_line_info list;  (** per-line metadata in file order *)
}
(** Compact normalization input for one Markdown tag text. *)

type md_decl_input = {
  base_level : int;  (** heading level of the enclosing section, or 0 *)
  list_indentation : int;
      (** list-item indentation stripped from example blocks *)
  raw_extent : int list;  (** sorted 0-based markdown-line indices *)
  root_blocks : Cmarkit.Block.t list option;
      (** [Some children] when declared in a list item's first paragraph; [None]
          for top-level blocks *)
  example_raw_lines : (int * string list) list;
      (** [(1-based example index, raw markdown line strings)] *)
}
(** Stage 1 input for pre-extracting compact normalization data of one
    declaration in a Markdown file. *)

type code_tag_text_norm = {
  first_start_boundary : int;  (** start boundary of line 1 in the code file *)
  defs : Cmarkit.Label.defs;  (** link reference definitions of this tag text *)
  lines : tag_line_info list;  (** per-line metadata in tag-text order *)
}
(** Compact normalization data for one declaration-bearing code tag text. *)

type code_decl_norm = {
  example_raw_lines : (int * string list * Cmarkit.Label.defs) list;
      (** [(1-based example index, raw tag-text lines, owning tag-text defs)] *)
}
(** Compact normalization metadata for one declaration in a code file. *)

type file_doc
(** Compact normalization state for one declaration-bearing file. Retains no
    [Cmarkit.Doc.t], raw file bytes, [Text.Indexed.t], [Lines.t], or whole-file
    raw line array. *)

val make_markdown_doc :
  limits:Sinter_markdown_limits.Markdown_limits.t ->
  binding:Sinter_identifiers.Binding.t ->
  doc:Cmarkit.Doc.t ->
  md_bytes:string ->
  byte_to_file_boundary:(int -> int) ->
  first_text_line:int ->
  total_lines:int ->
  raw_file_lines:string array ->
  section_heading_lines:int list ->
  own_heading_lines:int list ->
  tag_texts:md_tag_text_norm list ->
  declarations:md_decl_input array ->
  file_doc
(** [make_markdown_doc ...] pre-extracts compact per-declaration block and
    inline data from [doc], dropping [doc], [md_bytes], [byte_to_file_boundary],
    and [raw_file_lines] before returning. *)

val make_code_doc :
  limits:Sinter_markdown_limits.Markdown_limits.t ->
  binding:Sinter_identifiers.Binding.t ->
  tag_texts:code_tag_text_norm list ->
  declarations:code_decl_norm array ->
  file_doc
(** [make_code_doc ...] builds a compact normalization state for a
    declaration-bearing code file. *)

type citation_resolver =
  origin:Sinter_text.Text.slice option -> Sinter_identifiers.Target.t -> string
(** Resolves an accepted inline citation to its canonical target content-ID
    string. *)

val normalize_item :
  file_doc ->
  declaration_index:int ->
  hashed_file_lines:int list ->
  resolve:citation_resolver ->
  (Sinter_text.Text.t, limit) result
(** [normalize_item doc ~declaration_index ~hashed_file_lines ~resolve] computes
    [documents#normalized-line@r1] for the declared item at 0-based
    [declaration_index] over sorted 0-based [hashed_file_lines].

    @raise Invalid_argument when [declaration_index] is out of range for [doc].
*)

val normalize_example :
  file_doc ->
  declaration_index:int ->
  example_index:int ->
  resolve:citation_resolver ->
  (Sinter_text.Text.t, limit) result
(** [normalize_example doc ~declaration_index ~example_index ~resolve] computes
    [documents#normalized-line@r1] for the 1-based [example_index]-th example
    block of the declared item at 0-based [declaration_index].

    @raise Invalid_argument
      when [declaration_index] or [example_index] is out of range for [doc]. *)
