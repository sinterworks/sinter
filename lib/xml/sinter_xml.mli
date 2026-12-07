(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** A reader of XML 1.0 (Fifth Edition) documents that have no document type
    declaration.

    {!read} takes a byte sequence, an OCaml [string]. When the byte sequence is
    a document that this reader accepts, {!read} gives the root element of the
    document as a tree of elements and text. When the byte sequence is not such
    a document, {!read} gives the kind of the first fault that it found and a
    byte offset. {!read} can also stop at a limit that the caller sets on the
    depth of nesting of elements, to protect a program from hostile input.

    A byte offset is a whole number from 0 to the length of the byte sequence:
    offset [k] is the place right before the byte at index [k], and the offset
    that equals the length is the place after the last byte. Offsets count every
    byte of the byte sequence, the bytes of a byte order mark at its start
    included.

    The reader accepts a byte sequence when, and only when, all of these
    conditions hold:

    + The byte sequence is UTF-8 or UTF-16, as section 4.3.3 of XML 1.0 (Fifth
      Edition) uses those names. A byte sequence that starts with the bytes 0xFE
      0xFF is UTF-16 with the big-endian byte order, and one that starts with
      0xFF 0xFE is UTF-16 with the little-endian byte order. Every other byte
      sequence is UTF-8, with or without the byte order mark 0xEF 0xBB 0xBF at
      its start. So a UTF-16 byte sequence without a byte order mark is not
      accepted.
    + Every character of the text matches the production [Char] of XML 1.0:
      U+0009, U+000A, U+000D, U+0020 to U+D7FF, U+E000 to U+FFFD, and U+10000 to
      U+10FFFF. The {e text} is the sequence of characters that the bytes after
      the byte order mark encode.
    + The text matches the production [document] of XML 1.0 (Fifth Edition), and
      the document meets every well-formedness constraint of XML 1.0 that
      applies to a document with no document type declaration.
    + The text holds no document type declaration.
    + Every entity reference names one of the five predefined entities [lt],
      [gt], [amp], [apos], and [quot].
    + When the text starts with an XML declaration, an encoding declaration in
      it, if any, names [UTF-8] or [UTF-16] when the reader compares the names
      with no regard to the case of ASCII letters, and names the encoding of the
      byte sequence.

    The production [VersionNum] of XML 1.0 (Fifth Edition) is [1.] followed by
    one or more ASCII digits, so [version="1.1"] is accepted and [version="2.0"]
    is not. The reader does not apply Namespaces in XML: a colon is an ordinary
    character of a name, and an attribute whose name starts with [xmlns] is an
    ordinary attribute.

    Before the reader reads the grammar, it applies the rule of section 2.11 of
    XML 1.0 to the text: each carriage return (U+000D) followed by a line feed
    (U+000A), and each other carriage return, becomes one line feed. A character
    reference is not part of this rule: [&#13;] gives U+000D.

    The reader reads nothing but the byte sequence. It opens no file and no
    network resource. *)

type element = {
  name : string;
  attributes : (string * string) list;
  children : node list;
}
(** An element of a document.

    [name] is the UTF-8 encoding of the name of the element, as its start tag or
    empty-element tag writes it.

    [attributes] holds one pair for each attribute specification of that tag, in
    the order of the tag. The first string of a pair is the UTF-8 encoding of
    the name of the attribute. The second string is the UTF-8 encoding of the
    normalized value of the attribute for an attribute of type CDATA, as section
    3.3.3 of XML 1.0 (Fifth Edition) defines it:
    - each tab (U+0009) and each line feed (U+000A) that the value writes as a
      character becomes one space (U+0020), and so does each carriage return,
      which the rule of section 2.11 already makes a line feed; so a carriage
      return followed by a line feed becomes one space;
    - each character reference gives its character, also when that character is
      a tab, a line feed, or a carriage return;
    - each reference to a predefined entity gives its character: [&lt;] gives
      [<], [&gt;] gives [>], [&amp;] gives [&], [&apos;] gives the apostrophe
      (U+0027), and [&quot;] gives the quotation mark (U+0022).

    The reader removes no space and joins no spaces. No two pairs have the same
    name.

    [children] is the content of the element, in the order of the document. An
    empty-element tag and a start tag directly followed by its end tag both give
    [children = []]. *)

and node =
  | Element of element  (** a child element *)
  | Text of string
      (** the UTF-8 encoding of the characters that the content gives between
          two child elements, before the first child element, or after the last
          child element. These characters come from the character data, from the
          content of each CDATA section, from each character reference, and from
          each reference to a predefined entity, in the order of the document.
          Comments and processing instructions give no characters. So [children]
          never holds two [Text] nodes next to each other, and never holds a
          [Text ""]. A [Text] that holds only spaces, tabs, and line feeds is a
          node like every other [Text]. *)

(** The kind of fault in a byte sequence that {!read} does not accept. *)
type error =
  | Not_decodable
      (** The bytes are not an encoding of a sequence of code points. For UTF-8,
          the offset is the place of the first byte that does not start a UTF-8
          encoding of a code point that the bytes after it complete; overlong
          forms and the encodings of U+D800 to U+DFFF are not UTF-8. For UTF-16,
          the reader takes the bytes after the byte order mark as code units of
          two bytes, in order. The offset is the place of the first code unit
          from 0xD800 to 0xDBFF that is not followed by a code unit from 0xDC00
          to 0xDFFF, of the first code unit from 0xDC00 to 0xDFFF that does not
          follow such a code unit, or of the last byte when an odd number of
          bytes follow the byte order mark, whichever comes first. *)
  | Not_a_character
      (** A character of the text, or the character that a character reference
          gives, does not match the production [Char]. A character reference to
          a number greater than 0x10FFFF is such a reference. For a character of
          the text, the offset is the place of its first byte. For a character
          reference, the offset is the place of its [&]. *)
  | Encoding_declaration
      (** The encoding declaration of the XML declaration names an encoding that
          is not [UTF-8] or [UTF-16] with no regard to the case of ASCII
          letters, such as [UTF-16LE] or [ISO-8859-1], or names [UTF-8] in a
          UTF-16 byte sequence, or names [UTF-16] in a UTF-8 byte sequence. The
          offset is the place of the first character of the name, after its
          quote. *)
  | Document_type_declaration
      (** The text holds the characters [<!DOCTYPE] at a place where the
          production [prolog] of XML 1.0 allows a document type declaration. The
          offset is the place of the [<]. *)
  | Undeclared_entity
      (** An entity reference, [&] then a [Name] then [;], names an entity other
          than [lt], [gt], [amp], [apos], and [quot]. The offset is the place of
          the [&]. *)
  | End_tag_mismatch
      (** The name in an end tag differs from the name of the element that the
          end tag closes. The offset is the place of the [<] of the end tag. *)
  | Duplicate_attribute
      (** A start tag or an empty-element tag holds two attribute specifications
          with the same name. The offset is the place of the first character of
          the name of the second of them. *)
  | Syntax
      (** The text does not match the grammar of XML 1.0 (Fifth Edition) for the
          production [document]. The offset is the place where the reader found
          that the text does not match, from 0 to the length of the byte
          sequence. In this grammar, the target of a processing instruction is
          never [xml] in any case of its ASCII letters, so an XML declaration
          after the start of the text is a [Syntax] fault. *)

(** A limit that the caller of {!read} set. *)
type limit =
  | Depth
      (** An element has a depth greater than [max_depth]. The root element has
          depth 1, and a child element has the depth of its parent plus 1. The
          offset is the place of the [<] of the start tag or the empty-element
          tag of the first such element. *)

type failure =
  | Invalid of { error : error; offset : int }
      (** The byte sequence is not a document that the reader accepts. *)
  | Limit_reached of { limit : limit; offset : int }
      (** The reader stopped at a limit before it found whether the reader
          accepts the byte sequence. This says nothing about whether the reader
          accepts it. *)

val read : ?max_depth:int -> string -> (element, failure) result
(** [read bytes] is [Ok root] when the reader accepts [bytes], with [root] the
    root element of the document. It is [Error (Invalid _)] when the reader does
    not accept [bytes] and found that before it reached a limit. It is
    [Error (Limit_reached _)] when the reader reached a limit first.

    Without [max_depth], no depth reaches a limit, and [read] gives [Ok _] or
    [Error (Invalid _)] for every byte sequence, however deep its nesting. With
    [max_depth], [read] gives the result that it gives without [max_depth], or
    [Error (Limit_reached _)]. A [max_depth] of 0 or less makes the root element
    reach the limit.

    The reader works in two passes, and stops at the first fault or limit that
    it finds:
    + The first pass decodes the whole byte sequence from its start and checks
      each character against the production [Char]. It finds a [Not_decodable]
      fault or a [Not_a_character] fault of a character of the text, whichever
      comes first.
    + The second pass reads the text from its start against the grammar. It
      finds each other fault, and the limit, in the order of their offsets.

    The function never raises an exception. For [n] the length of [bytes], the
    time grows no faster than [n log n]. The stack space that [read] uses does
    not grow with the depth of nesting. The tree that [read] gives is as deep as
    the document, so a caller that walks the tree with recursion uses stack
    space that grows with that depth. *)

val attribute : string -> element -> string option
(** [attribute name e] is [Some v] when [e] has an attribute whose name is
    [name], with [v] its value from [e.attributes], and [None] otherwise. The
    names compare byte for byte. *)

val child_elements : element -> element list
(** [child_elements e] is the elements of [e.children], in their order, without
    the [Text] nodes. *)
