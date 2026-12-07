(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The patterns of a test entry under runner data, and the match of the name
    parts of a test result with them, as [junit#name-pattern@r1] defines them.
*)

type t
(** Every pattern of one test entry under one runner data. *)

val make : Runner_data.t -> Test_entry.t -> (t, Limit.t) result
(** [make data entry] is the patterns of [entry] under [data], from the five
    steps rewrite, placeholders, names, join, and sequence. The placeholder step
    tests each non-empty slice of each rewritten text piece with each member of
    [placeholders], and takes the longest slice at each boundary that a member
    matches. It is [Error Pattern_test] when such a test reaches the limit of
    its steps or of its memory.

    @raise Invalid_argument when the name path of [entry] has no name. *)

val matches : t -> Sinter_text.Text.t list -> bool
(** [matches patterns parts] is [true] when the name parts [parts] match at
    least one pattern of [patterns]: the number of name parts equals the number
    of pattern parts, and each name part is a concatenation of a choice of a
    text for each pattern element of the pattern part at the same index. A
    character element takes its own character, a placeholder takes any text, and
    an affix slot takes the empty text or an instance of a member of its key,
    where each [*] of the member stands for any text. The time is linear in the
    length of each name part for each pattern element and each member of an
    affix key. *)
