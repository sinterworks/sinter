(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Descriptors, as the specification [descriptor] of the design [packs@r1]
    defines them: whether a byte sequence is a valid descriptor, the values of a
    valid descriptor, and the file grammar of a valid path.

    A valid descriptor is a byte sequence that is a TOML document, as
    {!Sinter_data_forms_toml.Data_forms_toml.read} decides, whose root table
    meets every rule of the schema [valid-descriptor]. A text is an OCaml
    [string] that holds its UTF-8 encoding. Each list that comes from a TOML
    array is in the order of that array. *)

type grammar = private {
  grammar_name : Grammar_name.t;  (** the grammar name *)
  hash : Sinter_hashes.Hash.t;  (** the hash that the descriptor gives *)
  license : string;  (** the license *)
  globs : Sinter_paths.Glob.t list;  (** the file-name globs, in order *)
}
(** A grammar of a valid descriptor. *)

type t
(** A valid descriptor. *)

val read : string -> t option
(** [read bytes] is [Some descriptor] when [bytes] is a valid descriptor, and
    [None] otherwise. The function never raises, and its use of the call stack
    does not grow with the depth of nesting of [bytes]. *)

val spec_version : t -> Spec_version.t
(** [spec_version descriptor] is the text of the TOML string of [sinter-spec].
*)

val name : t -> Pack_name.t
(** [name descriptor] is the text of the TOML string of [name]: the pack name.
*)

val release : t -> Release_number.t
(** [release descriptor] is the text of the TOML string of [version]: the
    release number. *)

val license : t -> string
(** [license descriptor] is the text of the TOML string of [license]. *)

val name_separator : t -> string
(** [name_separator descriptor] is the text of the TOML string of
    [name-separator], which is not empty. *)

val foreign_tag_words : t -> string list
(** [foreign_tag_words descriptor] is, for each TOML string of [foreign-tags],
    [@] followed by its text; the empty list when the root table does not hold
    [foreign-tags]. *)

val line_sigils : t -> string list
(** [line_sigils descriptor] is the texts of the TOML strings of [line] in the
    table [comments]; the empty list when that table does not hold [line]. *)

val block_pairs : t -> (string * string) list
(** [block_pairs descriptor] is, for each TOML array of [block] in the table
    [comments], the texts of its first and its second TOML string: the opening
    sigil and the closing sigil; the empty list when that table does not hold
    [block]. *)

val inner_sigils : t -> string list
(** [inner_sigils descriptor] is the texts of the TOML strings of [inner] in the
    table [comments]; the empty list when that table does not hold [inner]. *)

val grammars : t -> grammar list
(** [grammars descriptor] is one grammar for each table of the array [grammar],
    in order: one or more, no two with the same name. *)

val find_grammar : t -> Grammar_name.t -> grammar option
(** [find_grammar descriptor name] is [Some grammar] when [descriptor] declares
    a grammar named [name], and [None] otherwise. *)

val file_grammar : t -> Sinter_paths.Path.t -> grammar option
(** [file_grammar descriptor path] is [Some grammar] when [grammar] is the file
    grammar of [path]: the first grammar of [descriptor], in the order of
    {!grammars}, that has a file-name glob matching the last path segment of
    [path] taken as a one-segment valid path. It is [None] when no grammar has
    such a glob or when the last path segment is not a valid one-segment path.
*)
