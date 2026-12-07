(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Texts, byte sequences, UTF-8, and byte-to-character indices, as the design
    [text@r1] defines them.

    A text is a finite sequence of characters, each a Unicode scalar value. For
    a text of [n] characters, its 1-based character indices are the integers
    from 1 to [n], and its boundaries are the integers from 0 to [n]: boundary 0
    lies before character index 1, and boundary [k] lies right after character
    index [k]. A byte sequence is an OCaml [string] holding bytes from 0 to 255.
*)

type t
(** A text. Every value holds a valid UTF-8 byte sequence of Unicode scalar
    values. *)

type slice = { from : int; to_ : int }
(** A pair of character boundaries: [from] is the start boundary and [to_] is
    the end boundary. The pair is a slice of a text [t] when
    [0 <= from <= to_ <= length t]. The slice holds the characters at 1-based
    character indices [from + 1] through [to_]. *)

type decode_error =
  | Invalid_utf_8 of { place : int }
      (** The byte sequence is not valid UTF-8. [place] is the 1-based byte
          index of the first byte that no [UTF8-char] of RFC 3629 covers when
          matching in order from byte index 1. *)

val decode : string -> (t, decode_error) result
(** [decode bytes] is [Ok text] when [bytes] is valid UTF-8 under RFC 3629, and
    [text] keeps a leading U+FEFF, every carriage return, and every character
    without Unicode normalization. It is [Error (Invalid_utf_8 { place })] when
    [bytes] is not valid UTF-8. The time is linear in the byte length of [bytes]
    and the function does not copy [bytes]. *)

val encode : t -> string
(** [encode text] is the UTF-8 encoding of [text]: the bytes that encode each
    character of [text] in order, and no other bytes. The time is constant. *)

val empty : t
(** [empty] is the text of zero characters. *)

val byte_length : t -> int
(** [byte_length text] is the number of bytes in the UTF-8 encoding of [text].
    The time is constant. *)

val length : t -> int
(** [length text] is the number of characters (Unicode scalar values) of [text].
    The time is linear in [byte_length text]. *)

val is_ascii : t -> bool
(** [is_ascii text] is [true] when every byte of the UTF-8 encoding of [text] is
    at most 0x7F, and [false] otherwise. The time is linear in
    [byte_length text]. *)

val has_byte_order_mark : t -> bool
(** [has_byte_order_mark text] is [true] when the character at 1-based character
    index 1 of [text] is U+FEFF, and [false] otherwise. The time is constant. *)

val body : t -> slice
(** [body text] is the body of [text]: the slice from boundary 1 when [text] has
    a byte order mark, and from boundary 0 otherwise, to boundary [length text].
    The time is linear in [byte_length text]. *)

val sub : t -> slice -> t option
(** [sub text slice] is [Some s] where [s] is the text of [slice] when [slice]
    is a slice of [text], and [None] otherwise. The time is linear in the byte
    offset of [slice.to_]. *)

val concat : t list -> t
(** [concat texts] is the text formed by the characters of each element of
    [texts] in order. It is {!empty} when [texts] is [[]]. The time is linear in
    the sum of the byte lengths of the elements. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] hold the same number of characters
    and the same character at every 1-based character index, and [false]
    otherwise. No case folding or Unicode normalization applies. *)

val compare : t -> t -> int
(** [compare a b] compares [a] and [b] in code point order: it returns a
    negative integer when [a] comes before [b], [0] when [equal a b] holds, and
    a positive integer when [a] comes after [b]. *)

(** Byte-offset and character-boundary index over a {!type:t}.

    When every byte of the text is ASCII, the index stores no lookup table and
    all conversions run in constant time. When the text contains non-ASCII
    bytes, the index holds 16 bytes for each started 64-byte block plus a small
    constant header, so {!Indexed.boundary_of_byte} runs in constant time and
    {!Indexed.byte_of_boundary} runs in logarithmic time in the byte length. *)
module Indexed : sig
  type text := t

  type t
  (** An indexed text holding the text, its character length, and its byte-to-
      boundary index. *)

  val of_text : text -> t
  (** [of_text text] indexes [text] in one linear pass over its UTF-8 bytes. *)

  val text : t -> text
  (** [text indexed] is the text that {!of_text} took. *)

  val length : t -> int
  (** [length indexed] is the number of characters of the text. The time is
      constant. *)

  val byte_length : t -> int
  (** [byte_length indexed] is the number of UTF-8 bytes of the text. The time
      is constant. *)

  val is_ascii : t -> bool
  (** [is_ascii indexed] is [true] when every byte of the text is at most 0x7F,
      and [false] otherwise. The time is constant. *)

  val has_nul : t -> bool
  (** [has_nul indexed] is [true] when the text contains U+0000, and [false]
      otherwise. The time is constant. *)

  val body : t -> slice
  (** [body indexed] is the body of the text: the slice from boundary 1 when the
      text starts with a byte order mark (U+FEFF), and from boundary 0
      otherwise, to boundary [length indexed]. The time is constant. *)

  val boundary_of_byte : t -> int -> int option
  (** [boundary_of_byte indexed byte] is [Some b] when [byte] is a valid UTF-8
      character boundary of the text (0, [byte_length indexed], or the byte
      offset of a UTF-8 lead byte), where [b] is the corresponding character
      boundary. It is [None] when [byte] is out of range or lies inside a
      multi-byte UTF-8 sequence. The time is constant. *)

  val byte_of_boundary : t -> int -> int option
  (** [byte_of_boundary indexed boundary] is [Some byte] when
      [0 <= boundary <= length indexed], where [byte] is the UTF-8 byte offset
      of [boundary]. It is [None] otherwise. The time is constant for ASCII
      texts and logarithmic in [byte_length indexed] for non-ASCII texts. *)

  val sub : t -> slice -> text option
  (** [sub indexed slice] is [Some s] where [s] is the text of [slice] when
      [slice] is a slice of the text, and [None] otherwise. The time is
      logarithmic in [byte_length indexed] plus the byte length of [s]. *)
end
