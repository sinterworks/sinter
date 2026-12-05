(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Canonical objects, as [ontology#object@r1] defines them, with their content
    hashes ([ontology#content-hash@r1]) and content IDs
    ([ontology#content-id@r1]).

    A value of {!t} is a JSON object that meets [ontology#object-kind@r1]: it
    meets its row of the schema table, or it meets the extension-record rule.
    Every value is immutable and holds its canonical byte sequence, its content
    hash, its content ID, and a typed view. *)

open Sinter_text

(** The typed view of an object. It holds the members and edges that states
    read. It holds no [ts], no [subject], no [reason], and no member that no row
    of [ontology#object-kind@r1] names, so that no state can depend on them
    ([ontology#compute-states-from-artifacts@r1]). *)
type view =
  | Declared_item of {
      kind : Sinter_identifiers.Kind_word.t;  (** the declared-item kind *)
      name : Text.t;  (** the member [name] *)
      label : Text.t option;  (** the member [label], when present *)
      text : Text.t;  (** the member [text] *)
      deprecated : bool;  (** [true] when the member [status] holds the word *)
      about : Content_id.t;  (** the target of the one [about] edge *)
      items : Content_id.t list;
          (** the targets of the [items] edges, in code point order; [[]] on
              every kind other than ["spec"] *)
      citations : Edge.t list;
          (** the edges of the five citation kinds, in the order of the member
              [edges] *)
    }  (** one of the seven declared-item kinds *)
  | Example of {
      index : int;  (** the member [index], at least 1 *)
      text : Text.t;  (** the member [text] *)
      about : Content_id.t;  (** the target of the one [about] edge *)
      cites : Content_id.t list;
          (** the targets of the [cites] edges, in code point order *)
    }  (** an ["example"] object *)
  | Name of { name : Text.t }  (** a ["name"] object and its member [name] *)
  | Pin of { name : Text.t; label : Text.t }
      (** a ["pin"] object and its members [name] and [label] *)
  | Ext of { external_ref : Text.t }
      (** an ["ext"] object and its member [external-ref] *)
  | Approval of {
      by : Text.t;  (** the member [by] *)
      judges : Content_id.t;  (** the target of the one [judges] edge *)
      revises : Content_id.t list;
          (** the targets of the [revises] edges, in code point order *)
    }  (** an ["approval"] judgment *)
  | Decline of {
      by : Text.t;  (** the member [by] *)
      judges : Content_id.t;  (** the target of the one [judges] edge *)
      revises : Content_id.t list;
          (** the targets of the [revises] edges, in code point order *)
    }  (** a ["decline"] judgment *)
  | Void of {
      by : Text.t;  (** the member [by] *)
      withdraws : Content_id.t;  (** the target of the one [withdraws] edge *)
      revises : Content_id.t list;
          (** the targets of the [revises] edges, in code point order *)
    }  (** a ["void"] statement *)
  | Extension of {
      kind : Object_kind.t;  (** the extension record kind *)
      v : int;  (** the member [v], at least 1 *)
      edges : Edge.t list option;
          (** [Some edges] when [v] is 1, with [[]] when the member [edges] is
              absent; [None] when [v] is 2 or greater *)
    }  (** an extension record *)

type t
(** A canonical object. *)

val of_json : Sinter_json.t -> t option
(** [of_json value] is the object [value] when [value] meets
    [ontology#object-kind@r1], and [None] otherwise.

    For one of the fourteen core kinds, [value] meets its row: [v] is 1, it
    holds no [id], every required member is present, every listed member has its
    type and constraint, it holds no unlisted member unless it is a core record,
    a core record holds no [agent], [by] is present on the three core records
    only, [edges] and [status] are non-empty sorted sets without duplicates when
    present, each edge holds exactly [kind] and [to] with a kind and a target
    kind that the row allows, each [(1: ...)] edge occurs once, and the [about]
    edge of a declared item targets the ["name"] object of its member [name].

    For an extension record kind, [value] holds an integer [v >= 1] and no [id].
    When [v] is 1, [edges] is absent or a non-empty sorted set without
    duplicates, and each edge holds exactly [kind] (an [object-kind-word]) and
    [to] (a content ID). The time grows with [n log n] for [n] bytes of the
    canonical byte sequence of [value]. *)

val of_bytes : string -> t option
(** [of_bytes bytes] is [of_json value] when [bytes] is the canonical byte
    sequence of the JSON value [value], and [None] otherwise. *)

val json : t -> Sinter_json.t
(** [json o] is the canonical JSON object of [o]. *)

val bytes : t -> string
(** [bytes o] is the canonical byte sequence of [o], with no member [id] and no
    final line feed. *)

val content_hash : t -> Sinter_hashes.Hash.t
(** [content_hash o] is the SHA-256 hash of [bytes o]. *)

val content_id : t -> Content_id.t
(** [content_id o] is the object kind word of [o], [:], and the first 32 hex
    digits of [content_hash o]. *)

val kind : t -> Object_kind.t
(** [kind o] is the object kind of [o]. *)

val view : t -> view
(** [view o] is the typed view of [o]. *)

val compare : t -> t -> int
(** [compare a b] compares the canonical forms of [a] and [b] in code point
    order. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] are the same JSON object. *)

(** {1 Constructors}

    Each constructor builds the canonical JSON object, sorts every set and
    removes its duplicates, leaves out an empty member [edges], and returns
    [Some o] when the object meets its row, and [None] otherwise. *)

val name : Text.t -> t option
(** [name n] is the ["name"] object [{"kind":"name","name":n,"v":1}], or [None]
    when [n] does not match [identifiers#name]. *)

val pin : name:Text.t -> label:Text.t -> t option
(** [pin ~name ~label] is the ["pin"] object for [name] at [label], or [None]
    when [name] does not match [identifiers#name] or [label] is not a [label].
*)

val ext : external_ref:Text.t -> t option
(** [ext ~external_ref] is the ["ext"] object for [external_ref], or [None] when
    [external_ref] does not match [external-ref]. *)

val declared_item :
  kind:Sinter_identifiers.Kind_word.t ->
  name:Text.t ->
  label:Text.t option ->
  text:Text.t ->
  deprecated:bool ->
  items:Content_id.t list ->
  citations:Edge.t list ->
  t option
(** [declared_item ~kind ~name ~label ~text ~deprecated ~items ~citations] is
    the declared-item object of [kind] with the members [name], [label] when
    [Some], [text], and [status] [["deprecated"]] when [deprecated] holds. Its
    edges are the [about] edge to the ["name"] object of [name], an [items] edge
    to each element of [items], and [citations]. It is [None] when [name] does
    not fit [kind], when [label] is [None] on a kind other than ["term"] or is
    not a [label], when [items] is not empty on a kind other than ["spec"] or
    names a kind other than ["name"], or when an element of [citations] has a
    kind other than the five citation kinds or a target that is not a computed
    identity object. *)

val example :
  parent_name:Text.t ->
  index:int ->
  text:Text.t ->
  cites:Content_id.t list ->
  t option
(** [example ~parent_name ~index ~text ~cites] is the ["example"] object with
    the members [index] and [text], an [about] edge to the ["name"] object of
    [parent_name], and a [cites] edge to each element of [cites]. It is [None]
    when [parent_name] does not match [identifiers#name], when [index] is less
    than 1 or greater than [Sinter_json.max_integer], or when an element of
    [cites] is not the content ID of a computed identity object. *)

val approval :
  by:Text.t ->
  judges:Content_id.t ->
  revises:Content_id.t list ->
  ?subject:Text.t ->
  ?ts:Text.t ->
  unit ->
  t option
(** [approval ~by ~judges ~revises ?subject ?ts ()] is the ["approval"] judgment
    of the person [by] with a [judges] edge to [judges] and a [revises] edge to
    each element of [revises]. It is [None] when [judges] is not the content ID
    of a declared item, when an element of [revises] is not the content ID of an
    ["approval"] or a ["decline"], or when [subject] is neither a [slug] nor a
    [full-name]. Building the object writes nothing: a program writes a judgment
    only at the store-write boundary, after a person confirms it
    ([ontology#write-judgments-only-for-persons@r1], enforced by the
    [write-judgments] producer of [sinter.plugin_approval], the confirmation of
    the [store-write] sink of [sinter.dataflow], and the terminal confirmation
    of [bin/]). *)

val decline :
  by:Text.t ->
  judges:Content_id.t ->
  revises:Content_id.t list ->
  ?reason:Text.t ->
  ?subject:Text.t ->
  ?ts:Text.t ->
  unit ->
  t option
(** [decline ~by ~judges ~revises ?reason ?subject ?ts ()] is the ["decline"]
    judgment that {!approval} describes, with the optional member [reason]. The
    same conditions give [None], and the same write boundary applies. *)

val void :
  by:Text.t ->
  reason:Text.t ->
  withdraws:Content_id.t ->
  revises:Content_id.t list ->
  ?ts:Text.t ->
  unit ->
  t option
(** [void ~by ~reason ~withdraws ~revises ?ts ()] is the ["void"] statement of
    the person [by] with a [withdraws] edge to [withdraws] and a [revises] edge
    to each element of [revises]. It is [None] when [withdraws] is not the
    content ID of an ["approval"], a ["decline"], or an extension record. The
    caller supplies the [revises] edges of the withdrawn object. The write
    boundary of {!approval} applies. *)
