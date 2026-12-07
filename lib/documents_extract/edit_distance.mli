(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Unrestricted Damerau–Levenshtein distance and Sinter tag-word typo
    detection, as [documents#edit-distance@r1] defines them. *)

val distance : string -> string -> int
(** [distance a b] is the edit distance between UTF-8 texts [a] and [b], where
    each edit inserts, deletes, substitutes one Unicode scalar value, or swaps
    two adjacent scalar values. *)

val is_near_sinter_tag_word : string -> bool
(** [is_near_sinter_tag_word word] is [true] when [word] is not a
    [sinter-tag-word] and has {!distance} 1 or 2 from at least one
    [sinter-tag-word]. *)

val is_sinter_or_near_tag_word : string -> bool
(** [is_sinter_or_near_tag_word word] is [true] when [word] is a
    [sinter-tag-word] or {!is_near_sinter_tag_word}[ word] holds. *)
