(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Path parts of texts and their matches with valid paths, as
    [junit#report-path-match@r1] defines them. *)

val parts : Sinter_text.Text.t -> Sinter_text.Text.t list
(** [parts text] is the path parts of [text]: each backslash becomes [/], the
    text splits at each [/], every empty text and every [.] goes, and then every
    leading [..] goes. *)

val match_length : Sinter_text.Text.t -> Sinter_paths.Path.t -> int option
(** [match_length text path] is [Some k] when [text] matches [path]: [text] has
    at least one path part, and the shorter of the sequence of its path parts
    and the sequence of the segments of [path] equals the end of the longer one.
    [k] is the length of the shorter sequence. It is [None] otherwise. *)
