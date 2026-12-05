(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The tag lines of a text, read under a binding of [external-namespaces], as
    the design [identifiers@r1] defines them.

    Each text here is the UTF-8 encoding of a slice of the text of the tag line,
    with its case unchanged. *)

(** A valid tag line, with its values. *)
type tag =
  | Declaration of {
      word : Tag_word.t;
      slug : string;
      part_name : string option;
      revision : string option;
      inline_description : string;
    }
      (** A declaration. [word] is [@atom], [@decision], [@design], [@req],
          [@schema], [@spec], or [@term]. [slug] is the slug of the target.
          [part_name] is the part name after the [#] of a full name. [revision]
          is the label; it is [None] only for [@term]. *)
  | Citation of {
      word : Tag_word.t;
      entries : Target.t list;
      inline_description : string;
    }
      (** A citation. [word] is [@cites], [@refines], [@satisfies],
          [@supersedes], or [@verifies]. [entries] is the values of each
          citation entry, in the order of the citation entries; it is never
          empty. *)
  | Status_tag of { word : Tag_word.t; inline_description : string }
      (** A status tag. [word] is [@deprecated]. *)
  | Extern of {
      kind_word : Kind_word.t;
      part_name : string;
      inline_description : string;
    }  (** An [@extern] line, a directive. *)
  | Ack of { slug : string; subject : string; hash_prefix : string }
      (** An [@ack] line, a directive. [slug] is the [ack-class], [subject] is
          the required non-empty subject, and [hash_prefix] is the 8 to 64
          lower-case hex digits. *)
  | Example of { inline_description : string }
      (** An [@example] line, an example tag. *)

(** The result of a line input of a text, with the values that go with it. *)
type line_result =
  | Not_a_tag_line
      (** the first character of the line after its spaces and tabs is not [@]
      *)
  | Other_tag_word of string
      (** a tag line whose tag word, given here, is not a Sinter tag word *)
  | Invalid of Tag_word.t
      (** a tag line with this Sinter tag word whose text has no valid tag-line
          match under the binding *)
  | Valid of tag
      (** a tag line whose text has a valid tag-line match under the binding,
          with its values *)

type input = { first_line : int; last_line : int; result : line_result }
(** A line input that the lines of a text make: a line, or a citation with its
    continuation lines. [first_line] and [last_line] are the 1-based line
    numbers of its first line and of its last line; they differ only for a
    citation with continuation lines. *)

val tag_word : tag -> Tag_word.t
(** [tag_word tag] is the tag word of [tag]. *)

(* @satisfies identifiers#give-line-results@r1
   `read` returns the line inputs of the text under the binding in first-line
   order, with no separate result for any continuation line. *)
val read : Binding.t -> Sinter_text.Text.t -> input list
(** [read binding text] is the line inputs of [text] under [binding], in the
    order of their first lines. Each line of [text] belongs to exactly one line
    input. Line splitting runs in one linear pass over the UTF-8 bytes of
    [text], and [read] runs in time linear in the byte length of [text] when
    each citation holds a bounded number of entries. *)
