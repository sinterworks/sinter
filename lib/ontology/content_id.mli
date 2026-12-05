(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Content IDs, as [identifiers#content-id@r1] and [ontology#content-id@r1]
    define them: an object kind word, [:], and 32 lowercase hex digits. *)

type t
(** A content ID. Every value is a valid content ID of
    [identifiers#content-id@r1], whose object kind word can be any
    [object-kind-word], such as ["task"], and not only an {!Object_kind.t}. *)

val of_string : string -> t option
(** [of_string s] is the content ID [s], or [None] when [s] is not a content ID,
    such as when its hex digits are upper case or fewer than 32. *)

val of_hash : Object_kind.t -> Sinter_hashes.Hash.t -> t
(** [of_hash kind hash] is the content ID that joins the object kind word of
    [kind], [:], and the first 32 hex digits of [hash]. *)

val to_string : t -> string
(** [to_string id] is the text of [id], such as
    ["name:6b0304008f2b8f613ff8a27edbf38909"]. *)

val kind_word : t -> string
(** [kind_word id] is the object kind word of [id]: the text before its [:]. *)

val object_kind : t -> Object_kind.t option
(** [object_kind id] is the object kind of {!kind_word}[ id], or [None] when
    that word names no core object kind and no extension record kind, such as
    ["task"]. *)

val hex : t -> string
(** [hex id] is the 32 hex digits of [id]. *)

val object_path_string : t -> string
(** [object_path_string id] is the object path of [id] in a tree, as
    [object-store@r1] writes it: [".sinter/objects/"], the first two hex digits
    of [id], ["/"], the 32 hex digits of [id], and [".json"]. The path holds no
    object kind word. *)

val compare : t -> t -> int
(** [compare a b] compares the texts of [a] and [b] in code point order. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are the same text. *)

val to_json : t -> Sinter_json.t
(** [to_json id] is the JSON string of the text of [id]. *)

val of_json : Sinter_json.t -> t option
(** [of_json value] is the content ID of the JSON string [value], or [None] when
    [value] is not a string or its text is not a content ID. *)
