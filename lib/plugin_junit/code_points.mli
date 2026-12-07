(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Conversions between texts, UTF-8 byte sequences, and arrays of code points.
*)

val text : string -> Sinter_text.Text.t
(** [text bytes] is the text of the UTF-8 byte sequence [bytes].

    @raise Invalid_argument when [bytes] is not valid UTF-8. *)

val of_string : string -> int array
(** [of_string bytes] is the code points of the valid UTF-8 byte sequence
    [bytes], in order. A byte that starts no UTF-8 encoding gives U+FFFD. *)

val offsets : string -> int array
(** [offsets bytes] is the byte offsets of the boundaries of the code points of
    the valid UTF-8 byte sequence [bytes], in order: [0], the byte offset of the
    start of each later code point, and [String.length bytes]. It holds one more
    element than [of_string bytes]. *)
