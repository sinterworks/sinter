(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The characters of a byte sequence that holds an XML document, as section
    4.3.3 of XML 1.0 (Fifth Edition) gives them for UTF-8 and UTF-16. *)

(** The encoding of a byte sequence. *)
type encoding =
  | Utf_8  (** UTF-8, with or without the byte order mark 0xEF 0xBB 0xBF *)
  | Utf_16_be  (** UTF-16 after the byte order mark 0xFE 0xFF *)
  | Utf_16_le  (** UTF-16 after the byte order mark 0xFF 0xFE *)

type t = { bytes : string; encoding : encoding; start : int }
(** A byte sequence with its encoding. [start] is the offset of the first byte
    after the byte order mark, or 0 when the byte sequence has no byte order
    mark. *)

val detect : string -> t
(** [detect bytes] is [bytes] with the encoding that its first bytes give: a
    byte sequence that starts with 0xFE 0xFF is [Utf_16_be], one that starts
    with 0xFF 0xFE is [Utf_16_le], and every other byte sequence is [Utf_8]. *)

(** A fault of the characters of a byte sequence. *)
type fault =
  | Not_decodable of int
      (** The bytes at the offset do not start an encoding of a code point in
          the encoding of the byte sequence. *)
  | Not_a_character of int
      (** The bytes at the offset encode a code point that does not match the
          production [Char]. *)

val check : t -> fault option
(** [check t] decodes the bytes of [t] from [start] to the end, and is the first
    fault that it finds, or [None] when it finds no fault. For UTF-16, an odd
    number of bytes after the byte order mark is a fault at the last byte, found
    after every fault before that byte. *)

val decode : t -> int -> int
(** [decode t i] decodes the code point whose encoding starts at offset [i], and
    is that code point times 8 plus the number of bytes of its encoding. [t]
    must be a byte sequence for which [check t] is [None], and [i] must be the
    offset of the start of the encoding of a code point, from [start] to before
    the end of the byte sequence. *)
