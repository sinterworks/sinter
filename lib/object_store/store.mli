(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The canonical objects that a valid object store holds
    ([object-store#tree-object-store@r1]): at most one object at each object
    path, and only objects of kinds allowed in [.sinter/objects/]. *)

type t
(** The canonical objects of a valid object store, each at its object path. *)

val empty : t
(** [empty] is the store of no object. *)

val add : t -> Sinter_ontology.Object.t -> t
(** [add store o] is [store] with [o] at its object path, in place of any object
    that [store] held at that path. It is [store] unchanged when the kind of [o]
    is not allowed in [.sinter/objects/]
    ({!Sinter_ontology.Object_kind.is_stored}). *)

val objects : t -> Sinter_ontology.Object.t list
(** [objects store] is the objects of [store], each once, in the code point
    order of their content IDs. *)

val find : t -> Object_path.t -> Sinter_ontology.Object.t option
(** [find store path] is the object of [store] at [path], or [None] when [store]
    holds no object at [path]. *)

val holds_file : t -> Object_path.t -> string -> bool
(** [holds_file store path bytes] is [true] when [store] holds at [path] an
    object whose canonical byte sequence is [bytes]: the tree of [store] holds a
    store file at [path] with the content [bytes]. *)
