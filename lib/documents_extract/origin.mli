(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Origin tracking and file-text spans for
    [documents#{origin, origin-position, slice-location}@r1]. *)

type span = {
  slice : Sinter_text.Text.slice;
  at : Sinter_text.Lines.position;
  after : Sinter_text.Lines.position;
}
(** A file-text slice paired with its 1-based start and end positions. *)

val span_of_slice : Sinter_text.Lines.t -> Sinter_text.Text.slice -> span option
(** [span_of_slice lines slice] computes the start and after positions of
    [slice] in [lines]. *)

val location_of_span :
  Sinter_paths.Path.t ->
  Sinter_text.Lines.t ->
  span ->
  Sinter_findings.Location.t
(** [location_of_span path lines span] builds the validated span location of
    [span] in [path].

    @raise Invalid_argument when [span.slice] is not a valid span of [lines]. *)

type source
(** A derived text (a file slice, a tag text, or a tag-line text) together with
    a piecewise mapping from its character boundaries to file-text character
    boundaries. *)

val of_file_slice :
  Sinter_text.Text.Indexed.t -> Sinter_text.Text.slice -> source
(** [of_file_slice file_indexed slice] creates a source for [slice] of
    [file_indexed]. *)

val join_file_slices :
  Sinter_text.Text.Indexed.t -> Sinter_text.Text.slice list -> source
(** [join_file_slices file_indexed slices] joins the texts of [slices] with line
    feeds (each inserted line feed having no file origin). *)

val join_sub_slices : source -> Sinter_text.Text.slice list -> source
(** [join_sub_slices src slices] joins sub-slices of [src] with line feeds,
    preserving the file origins of each character. *)

val text : source -> Sinter_text.Text.t
(** [text src] is the derived text of [src]. *)

val indexed : source -> Sinter_text.Text.Indexed.t
(** [indexed src] is the indexed derived text of [src]. *)

val origin_slice :
  source -> Sinter_text.Text.slice -> Sinter_text.Text.slice option
(** [origin_slice src sub] is [Some { from = min - 1; to_ = max }] where [min]
    and [max] are the least and greatest 1-based file character indices of the
    origin of [sub], or [None] when the origin is empty. *)

val file_lines_of_slice :
  Sinter_text.Text.slice array -> source -> Sinter_text.Text.slice -> int list
(** [file_lines_of_slice file_lines src sub] returns the sorted 0-based indices
    into [file_lines] (which must be sorted by start boundary then end boundary)
    that contain at least one 1-based character index of the origin of [sub]. *)
