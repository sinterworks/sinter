(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The links and the images of the markdown document of a text, read under a
    binding of [external-namespaces], as the design [identifiers@r1] defines
    them.

    The markdown document of a text is the text of its body, with each U+0000
    replaced by U+FFFD. Its links and images are those of CommonMark 0.31.2, and
    an autolink in the link text of a link is a link too.

    Every entry point enforces {!Sinter_markdown_limits.Markdown_limits.check}
    before invoking [cmarkit] so deeply nested inputs stop before parsing.
    Callers that want the standard [commonmark-reader] bounds can pass
    {!Sinter_markdown_limits.Markdown_limits.default}. *)

(** The result of a link or an image, with the values that go with it. *)
type link_result =
  | Not_an_inline_citation
      (** an image, or a link whose destination does not start with [sinter:] *)
  | Invalid
      (** an inline citation whose destination has no match, or whose link text
          has a plain string content of blank characters only *)
  | Valid of { target : Target.t; link_text : string }
      (** a valid inline citation. [target] is the values of its target.
          [link_text] is the UTF-8 encoding of its link text. *)

type link = { slice : Sinter_text.Text.slice; result : link_result }
(** A link or an image. [slice] is the slice of the text that it covers, from
    the boundary right before its first character to the boundary right after
    its last character. *)

(* @satisfies identifiers#give-link-results@r1
   Every link and image of the checked markdown document is read under the
   binding in start order, and only valid inline citations hold values. *)
val read_within_limits :
  Binding.t -> Sinter_markdown_limits.Markdown_limits.text -> link list
(** [read_within_limits binding checked] is the links and the images of the
    markdown document of [checked] under [binding], in the order in which they
    start in the markdown document; a link in the link text of another link
    comes after that other link. *)

(* @satisfies identifiers#give-link-results@r1
   @satisfies conformance#end-runs-at-limits@r1
   Checks the markdown limits before invoking cmarkit; returns [Error limit]
   when a limit stops the text, and [Ok links] otherwise. *)
val read :
  limits:Sinter_markdown_limits.Markdown_limits.t ->
  Binding.t ->
  Sinter_text.Text.t ->
  (link list, Sinter_markdown_limits.Markdown_limits.limit) result
(** [read ~limits binding text] checks [text] against [limits] with
    {!Sinter_markdown_limits.Markdown_limits.check}. It returns [Error limit]
    without parsing when a limit stops [text], and [Ok links] otherwise, where
    [links] is the links and the images of the markdown document of [text] in
    start order. *)
