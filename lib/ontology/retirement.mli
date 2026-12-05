(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Deprecated items ([ontology#deprecated-item@r1]), effective [supersedes]
    edges ([ontology#effective-supersedes-edge@r1]), cycles of [supersedes]
    edges, and retired and in-force items ([ontology#retired-item@r1]) of one
    tree, and the records of the stream [retirement]. *)

type status = {
  deprecated_self : bool;  (** the item's own [status] holds ["deprecated"] *)
  deprecated_effective : bool;
      (** the item, its design, or its specification is deprecated *)
  on_cycle : bool;
      (** the item is on a cycle of [supersedes] edges that fit their kind *)
  in_force : bool;  (** the item is not retired *)
}
(** The retirement status of one declared item. *)

type t
(** The retirement of the declared items of one tree. *)

val compute :
  Tree_items.t -> approved:(int -> bool) -> supersedes:(int * int) list -> t
(** [compute items ~approved ~supersedes] computes the retirement of [items].
    [approved i] is [true] when the item at position [i] is approved in the tree
    (its declared-item approval state, or [true] for every item when no approval
    states exist). [supersedes] holds the pair [(source, cited)] of positions of
    each [supersedes] edge whose source and cited item are declared items of the
    tree. A pair fits its kind when both items have the same kind; [compute]
    ignores the other pairs.

    - An edge is effective when it fits its kind, neither its source nor the
      design or specification that holds its source is deprecated, and
      [approved source] holds. Its source need not be in force.
    - An item is on a cycle when a cycle of fitting edges passes through it,
      including an edge from the item to itself.
    - An item is retired when it is deprecated, when it is the cited item of an
      effective edge and on no cycle, or when its design or its specification is
      retired.

    The time grows with [n log n] for [n] items and pairs, and the stack space
    does not grow with the length of a chain of edges.

    @raise Invalid_argument
      when a position of [supersedes] is outside
      [0 .. Tree_items.length items - 1]. *)

val status : t -> int -> status
(** [status r i] is the status of the item at position [i].

    @raise Invalid_argument when [i] is outside the positions of the items. *)

val effective : t -> (int * int) list
(** [effective r] is the pairs of the effective edges, sorted, with no
    duplicates. *)

(** Records of the stream [retirement]. Each record is a canonical JSON object
    with the member [record] and exactly the members of its case. *)
module Record : sig
  type t =
    | Item of {
        tree : string;  (** the tree slot, a [segment] *)
        content_id : Content_id.t;  (** the content ID of the declared item *)
        kind : Sinter_identifiers.Kind_word.t;  (** the declared-item kind *)
        name : Sinter_text.Text.t;  (** the name of the declared item *)
        state : Approval_state.t;  (** the declared-item approval state *)
        deprecated : bool;
            (** {!status.deprecated_effective}: the item or an enclosing design
                or specification is deprecated *)
        in_force : bool;  (** the member [in-force] *)
      }
        (** [{"record": "item", "tree", "content-id", "kind", "name", "state",
             "deprecated", "in-force"}] *)
    | Effective_supersedes of {
        tree : string;  (** the tree slot, a [segment] *)
        source_id : Content_id.t;  (** the content ID of the source *)
        cited_id : Content_id.t;  (** the content ID of the cited item *)
      }
        (** [{"record": "effective-supersedes", "tree", "source-id",
             "cited-id"}] *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] is the canonical JSON object of [record].

      @raise Invalid_argument
        when [record] has a member that {!of_json} rejects: a [tree] that is not
        a [segment]; on an item, a [content_id] whose object kind is not [kind],
        or a [name] that does not fit [kind]; on an effective edge, a
        [source_id] and a [cited_id] that are not content IDs of declared items
        of one kind. *)

  val of_json : Sinter_json.t -> t option
  (** [of_json value] is the record of [value], or [None] when [value] does not
      hold exactly the members of one case, or a member does not fit: a [tree]
      that is not a [segment]; on an item, a [content-id] whose object kind is
      not [kind], or a [name] that does not fit [kind]; on an effective edge, a
      [source-id] and a [cited-id] that are not content IDs of declared items of
      one kind. *)
end
