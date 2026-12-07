(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The runner of the vector groups [markdown] and [code] of the design
    [documents@r1]. The runner reads the member [input] of a vector line, gives
    the files of the input to [sinter.documents_extract] and [sinter.documents],
    and writes their outputs in the encoding of the schema [vector-encoding].
    The test suite and the generator of differential vectors share it. *)

type group =
  | Markdown  (** the group [markdown], which has no member [values.tests] *)
  | Code  (** the group [code], which has the member [values.tests] *)

val run :
  ?limits:Sinter_markdown_limits.Markdown_limits.t ->
  group ->
  Sinter_json.t ->
  (Sinter_json.t, string) result
(** [run group input] is [Ok values] with the values that the libraries give for
    the vector input [input] of [group], or [Error message] when the input does
    not follow the schema of [group] or when a library stops with an error.
    [limits] defaults to {!Sinter_markdown_limits.Markdown_limits.default}. *)

val values :
  ?lines:(Sinter_paths.Path.t -> Sinter_text.Lines.t option) ->
  group ->
  Sinter_documents.Tree.t ->
  Sinter_json.t
(** [values ?lines group tree] is the member [values] of the vector encoding of
    [tree] for [group]. [lines] gives the lines of the text of a file, which
    {!finding} uses for a location that holds no slice. *)

val reader :
  Sinter_json.t ->
  (Sinter_documents_extract.Code_parse.code_reader, string) result
(** [reader pack] is the pure code reader of the pack object [pack] of the group
    [code]: its line sigils, block pairs, inner sigils, foreign tag words, and
    the parses of its member [parses]. The parser of the reader raises [Failure]
    for a path that [parses] does not hold. *)

val files :
  Sinter_json.t -> ((Sinter_paths.Path.t * string) list, string) result
(** [files input] is each valid path of the member [files] of [input] with the
    bytes of its file content, in the key order of the member. *)

val position : Sinter_text.Lines.position -> Sinter_json.t
(** [position p] is the object [{"line": l, "column": c}] of [p]. *)

val slice : Sinter_text.Text.slice -> Sinter_json.t
(** [slice s] is the object [{"from": f, "to": t}] of [s]. *)

val finding :
  ?lines:(Sinter_paths.Path.t -> Sinter_text.Lines.t option) ->
  Sinter_findings.Finding_parts.t ->
  Sinter_json.t
(** [finding ?lines f] is the object of [f] with the members [class], [subject],
    and [location] when [f] has a location. When the location of [f] holds
    positions and no slice, [lines] gives the lines of the text of its file,
    from which [finding] finds the slice of the span. *)
