(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Edges, as [ontology#edge@r1] defines them: a kind of edge and a target
    content ID, held in the member [edges] of the source object. *)

type extension = private string
(** An extension edge kind: an [object-kind-word] that is none of the ten core
    words. Only {!other} and {!kind_of_string} give a value of this type. *)

(** A kind of edge. *)
type kind =
  | Cites  (** [cites], a citation kind *)
  | Satisfies  (** [satisfies], a citation kind *)
  | Verifies  (** [verifies], a citation kind *)
  | Refines  (** [refines], a citation kind *)
  | Supersedes  (** [supersedes], a citation kind *)
  | About  (** [about], a structural kind *)
  | Items  (** [items], a structural kind *)
  | Judges  (** [judges], a record kind *)
  | Revises  (** [revises], a record kind *)
  | Withdraws  (** [withdraws], a record kind *)
  | Other of extension  (** an extension edge kind *)

type t = { kind : kind; target : Content_id.t }
(** An edge: [kind] is its kind of edge, and [target] is the content ID in its
    member [to]. *)

val kind_of_string : string -> kind option
(** [kind_of_string word] is the kind of edge of [word]: one of the ten core
    kinds for its word, the extension edge kind [word] for any other
    [object-kind-word], and [None] when [word] is not an [object-kind-word]. *)

val other : string -> kind option
(** [other word] is the extension edge kind [word] when [word] is an
    [object-kind-word] that is none of the ten core words, and [None] otherwise.
*)

val kind_to_string : kind -> string
(** [kind_to_string kind] is the word of [kind], such as ["cites"]. *)

val to_json : t -> Sinter_json.t
(** [to_json edge] is the canonical edge object [{"kind": <word>, "to": <id>}].
*)

val compare : t -> t -> int
(** [compare a b] compares the canonical forms of [to_json a] and [to_json b] in
    code point order, as [Sinter_json.compare_canonical] does. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [to_json a] and [to_json b] are the same JSON
    value. *)
