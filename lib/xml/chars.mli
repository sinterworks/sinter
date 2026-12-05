(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The classes of characters of XML 1.0 (Fifth Edition), over code points. Each
    function takes any [int] and gives [false] for an [int] that is not a code
    point. *)

val is_char : int -> bool
(** [is_char c] is [true] when [c] matches the production [Char]: U+0009,
    U+000A, U+000D, U+0020 to U+D7FF, U+E000 to U+FFFD, or U+10000 to U+10FFFF.
*)

val is_space : int -> bool
(** [is_space c] is [true] when [c] is U+0020, U+0009, or U+000A. These are the
    characters of the production [S] after the rule of section 2.11 of XML 1.0
    makes each carriage return (U+000D) a line feed. *)

val is_name_start : int -> bool
(** [is_name_start c] is [true] when [c] matches the production [NameStartChar].
*)

val is_name_char : int -> bool
(** [is_name_char c] is [true] when [c] matches the production [NameChar]. *)
