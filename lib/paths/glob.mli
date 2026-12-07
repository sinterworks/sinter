(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Valid globs, and the valid paths that match them, as the design [files@r1]
    defines them.

    A valid glob is a text that matches the production [glob]: one or more glob
    segments, with [/] between each two of them, and maybe a [/] at the end. A
    glob segment is [**], or a text that is not empty, that holds no U+0000,
    [/], [?], [[], [\]], [{], [}], or backslash, that holds no two [*] together,
    and that is not [.] or [..]. The parts of a text are the texts that its [/]
    characters separate, in order, with numbers from 1: part 1 is the text
    before the first [/], and the last part is the text after the last [/]. *)

type t
(** A valid glob. *)

type error =
  | Empty_part of int
      (** part [k] is the empty text, and it is part 1 or not the last part: the
          text is empty, starts with [/], or holds two [/] together *)
  | Dot_part of int  (** part [k] is [.] or [..] *)
  | Forbidden_character of int
      (** part [k] holds U+0000, [?], [[], [\]], [{], [}], or a backslash *)
  | Adjacent_stars of int
      (** part [k] holds two [*] together and is not [**]; it holds none of the
          characters of [Forbidden_character] *)

(* @satisfies conformance#reject-invalid-inputs@r1
   A text that is not a valid glob gives its fault with the number of the part
   that has it, and no value of the type [t], so nothing that needs a valid
   glob depends on it. *)
val of_text : Sinter_text.Text.t -> (t, error) result
(** [of_text text] is [Ok glob] when [text] is a valid glob, and [glob] then
    holds [text]. It is [Error] when [text] is not a valid glob, with the fault
    of the part with the lowest number that has a fault. The time is linear in
    the byte length of [text]. *)

val to_text : t -> Sinter_text.Text.t
(** [to_text glob] is the text of [glob]. *)

val segments : t -> Sinter_text.Text.t list
(** [segments glob] is the glob segments of [glob], in the order of their
    numbers: the parts of the text of [glob], except that the empty last part of
    a text that ends with [/] is the glob segment [**]. *)

val matches_segments : t -> Sinter_text.Text.t list -> bool
(** [matches_segments glob segments] is [true] when the sequence [segments]
    matches [glob] under the glob-matching rules of [files#glob-match@r1], and
    [false] otherwise. Unlike {!matches}, this accepts a one-segment sequence
    holding the last segment of a valid path even when that segment starts with
    U+0020 or U+0009 (as [packs#file-grammar@r1] requires). *)

val matches : t -> Path.t -> bool
(** [matches glob path] is [true] when [path] matches [glob], and [false]
    otherwise. The path segments of [path] must divide into one group for each
    glob segment of [glob], in order. A last glob segment [**] takes one or more
    path segments, any other [**] takes zero or more, and each other glob
    segment takes one path segment that matches it. In a glob segment, [*]
    matches zero or more characters, and each other character matches only that
    same character. Letter case matters, no Unicode normalization applies, and a
    leading [.] has no special treatment. The time is at most proportional to
    the byte length of the text of [glob] times the byte length of the text of
    [path]. *)
