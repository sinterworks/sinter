(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Object paths, as [object-store#object-path@r1] defines them.

    An object path is [.sinter/objects/], two lowercase hex digits, [/], 32
    lowercase hex digits, and [.json], where the two digits of the directory
    equal the first two of the 32 digits. An object path holds no object kind
    word. Every object path is a valid path. *)

type t
(** An object path. *)

val of_string : string -> t option
(** [of_string bytes] is the object path [bytes], or [None] when [bytes] is not
    an object path, such as when a hex digit is upper case, the directory digits
    differ from the first two file digits, or the path starts with [/]. It never
    raises. *)

val of_path : Sinter_paths.Path.t -> t option
(** [of_path path] is [of_string] of the text of [path]. *)

val of_hash : Sinter_hashes.Hash.t -> t
(** [of_hash hash] is the object path of [hash]: [.sinter/objects/], the first
    two hex digits of [hash], [/], the first 32 hex digits of [hash], and
    [.json]. *)

val of_content_id : Sinter_ontology.Content_id.t -> t
(** [of_content_id id] is the object path formed from the 32 hex digits of [id].
*)

val of_object : Sinter_ontology.Object.t -> t
(** [of_object o] is the object path of the content hash of [o]. *)

val to_path : t -> Sinter_paths.Path.t
(** [to_path p] is the valid path of [p]. *)

val to_string : t -> string
(** [to_string p] is the text of [p]. *)

val hex : t -> string
(** [hex p] is the 32 hex digits of the file name of [p]. *)

val names : t -> string list
(** [names p] is the four path segments of [p]: [".sinter"], ["objects"], the
    two hex digits, and the file name. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are the same text. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their texts. *)
