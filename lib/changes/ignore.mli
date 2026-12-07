(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Ignore patterns and the decision whether a byte path is ignored in a working
    tree, as the term [ignored-path] of the design [changes@r1] defines it with
    the rules of [gitignore].

    A byte path is a byte sequence of names with the byte [/] between each two
    of them, relative to the root directory of the working tree. *)

type source
(** The patterns of one source of ignore patterns, in their order, with the byte
    path of the directory against which they match. *)

val of_content : base:string -> string -> source option
(** [of_content ~base content] is [Some source], the patterns of a source whose
    content is [content]. [base] is the byte path of the directory that holds a
    [.gitignore] file, and the empty byte sequence for the root directory, for
    the file [info/exclude], and for the excludes file. It is [None], for a
    source whose patterns the design does not specify, when [content] is not
    valid UTF-8, ends with U+000D, or holds U+0000.

    A leading U+FEFF is in no pattern, and a U+000D right before a U+000A is in
    no pattern. Each line gives at most one pattern, under the rules of
    [gitignore]: a blank line and a line that starts with [#] give none;
    trailing spaces are in no pattern unless a [\ ] quotes them; a leading [!]
    makes the pattern re-include the paths that it matches; a trailing [/] makes
    the pattern match only a directory; a pattern with a [/] at its start or in
    its middle matches the byte path relative to [base], and any other pattern
    matches the last name of the byte path. {!Wildmatch} matches each pattern.
*)

type t
(** The ignore patterns that apply in one directory of a working tree. *)

val empty : case_fold:bool -> t
(** [empty ~case_fold] holds no pattern. When [case_fold] is [true], as when
    [core.ignoreCase] is true, a pattern also matches each byte path that
    differs from a byte path that it matches only in the case of the ASCII
    letters [A] to [Z]. *)

val push : t -> source -> t
(** [push patterns source] is [patterns] with the patterns of [source] added at
    a higher precedence than each source of [patterns], as the [.gitignore] file
    of a directory has a higher precedence than the [.gitignore] file of a
    directory that holds it. *)

val with_fallback : t -> source list -> t
(** [with_fallback patterns sources] is [patterns] with [sources] at a lower
    precedence than each source that {!push} adds, the first of [sources] at the
    highest precedence among them: the file [info/exclude] and then the excludes
    file. It replaces the sources that an earlier [with_fallback] gave. *)

val ignored : t -> string -> is_directory:bool -> bool
(** [ignored patterns path ~is_directory] is [true] when the last pattern that
    matches [path] in the source of the highest precedence that holds a matching
    pattern does not start with [!], and [false] when that pattern starts with
    [!] or no pattern matches. A pattern of a source matches only a byte path
    under the [base] of that source. [is_directory] tells whether [path] is a
    directory. A path under an ignored directory is ignored too; this function
    does not decide that, and its caller does. *)
