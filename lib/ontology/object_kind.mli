(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Object kinds, as [ontology#object-kind@r1] defines them: the fourteen core
    object kinds and the extension record kinds [<namespace>/<name>]. *)

(** A core object kind. *)
type core =
  | Design  (** ["design"], a declared item *)
  | Spec  (** ["spec"], a declared item *)
  | Schema  (** ["schema"], a declared item *)
  | Req  (** ["req"], a declared item *)
  | Atom  (** ["atom"], a declared item *)
  | Term  (** ["term"], a declared item *)
  | Decision  (** ["decision"], a declared item *)
  | Example  (** ["example"], an example *)
  | Name  (** ["name"], a computed identity object *)
  | Pin  (** ["pin"], a computed identity object *)
  | Ext  (** ["ext"], a computed identity object *)
  | Approval  (** ["approval"], a core record *)
  | Decline  (** ["decline"], a core record *)
  | Void  (** ["void"], a core record *)

(** An object kind. Every value names a core object kind or an extension record
    kind whose namespace name is not ["sinter"]. *)
type t = private
  | Core of core  (** a core object kind *)
  | Extension of { namespace : string; name : string }
      (** the extension record kind [namespace ^ "/" ^ name], where [namespace]
          matches [namespace-name], [namespace <> "sinter"], and [name] matches
          [bare-kind-word] *)

val core : core -> t
(** [core c] is the object kind [Core c]. *)

val all_core : core list
(** [all_core] is the fourteen core object kinds, each once. *)

val of_string : string -> t option
(** [of_string word] is the object kind whose object kind word is [word]. It is
    [None] when [word] is neither a core object kind word nor an extension
    object kind word, such as ["task"], ["sinter/review"], or ["Acme/review"].
*)

val to_string : t -> string
(** [to_string kind] is the object kind word of [kind], such as ["req"] or
    ["acme/review"]. *)

val of_kind_word : Sinter_identifiers.Kind_word.t -> core
(** [of_kind_word word] is the declared-item core kind with the same word as
    [word]. *)

val to_kind_word : core -> Sinter_identifiers.Kind_word.t option
(** [to_kind_word c] is [Some word] for the seven declared-item kinds, and
    [None] for the seven other core kinds. *)

val is_declared_item : t -> bool
(** [is_declared_item kind] is [true] for the seven declared-item kinds. *)

val is_computed_identity : t -> bool
(** [is_computed_identity kind] is [true] for ["name"], ["pin"], and ["ext"]. *)

val is_withdrawable : t -> bool
(** [is_withdrawable kind] is [true] for ["approval"], ["decline"], and every
    extension record kind. *)

val is_stored : t -> bool
(** [is_stored kind] is [true] for the kinds that [ontology#object-kind@r1]
    allows in [.sinter/objects/]: ["approval"], ["decline"], ["void"], and every
    extension record kind. *)

val compare : t -> t -> int
(** [compare a b] compares the object kind words of [a] and [b] in code point
    order. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are the same object kind. *)
