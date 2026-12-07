(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Store files and their classes, as [object-store#store-object-file@r1] and
    [object-store#valid-object-file@r1] define them.

    A store file is a store path and a content byte sequence. Every store file
    is a valid object file, a newer object file, or a broken store file, and
    belongs to exactly one of these classes. *)

(** The first condition that a broken store file fails, in this order. *)
type broken_reason =
  | Not_object_path  (** the path is not an object path *)
  | Not_canonical_object
      (** the content is not the canonical byte sequence of a JSON object *)
  | Hash_mismatch
      (** the object path of the hash of the content is not the path *)
  | Not_store_object
      (** the object holds a member [id], or its member [kind] does not name a
          kind allowed in [.sinter/objects/], or its member [v] is not an
          integer equal to 1 for a core record kind or at least 1 for an
          extension record kind *)
  | Fails_object_kind
      (** the file meets [store-object-file], and its object fails its row of
          [ontology#object-kind@r1] or the extension-record rule *)

(** The class of a store file. *)
type t =
  | Valid of Sinter_ontology.Object.t
      (** a valid object file, with its canonical object; its path is the object
          path of that object *)
  | Newer_form of { path : Sinter_paths.Path.t; version : int }
      (** a newer object file at [path], whose decoded JSON object holds the
          integer member [v] equal to [version], greater than 1 *)
  | Broken of { path : Sinter_paths.Path.t; reason : broken_reason }
      (** a broken store file at [path], with the first condition that it fails
      *)

val classify : Sinter_paths.Path.t -> string -> t
(** [classify path bytes] is the class of the store file of [path] and the
    content [bytes]. It is [Valid] when the file meets [store-object-file] and
    its object meets [ontology#object-kind@r1]. Otherwise it is [Newer_form]
    when [path] is the object path of the hash of [bytes] and [bytes] has a
    decoded JSON value that is an object with an integer member [v] greater than
    1. Otherwise it is [Broken]. A path that is not a store path gives [Broken]
    with [Not_object_path], so the function is total. *)

val stored_object : Sinter_paths.Path.t -> string -> Sinter_json.t option
(** [stored_object path bytes] is [Some] of the stored object when the store
    file of [path] and the content [bytes] meets [store-object-file], and [None]
    otherwise. It does not apply the rows of [ontology#object-kind@r1], so
    [{"kind":"approval","v":1}] at its object path gives [Some]. *)
