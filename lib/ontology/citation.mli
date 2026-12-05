(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The five citation kinds of edge: the sources and cited items each kind is
    for
    ([ontology#{cites-edge, satisfies-edge, verifies-edge, refines-edge,
      supersedes-edge}@r1]), and suspect pinned edges
    ([ontology#suspect-edge@r1]). *)

open Sinter_text

(** The kind of item or object in which a citation stands. *)
type source =
  | Declared of Sinter_identifiers.Kind_word.t
      (** a declared item of this kind *)
  | Example  (** an ["example"] object *)
  | Test  (** a test *)
  | Site  (** a site *)

(** The cited item of a citation edge. *)
type cited =
  | Declared_item of Sinter_identifiers.Kind_word.t
      (** a declared item of this kind *)
  | External  (** an external item *)

(** A citation kind of edge. *)
type kind =
  | Cites  (** [cites] *)
  | Satisfies  (** [satisfies] *)
  | Verifies  (** [verifies] *)
  | Refines  (** [refines] *)
  | Supersedes  (** [supersedes] *)

val of_edge_kind : Edge.kind -> kind option
(** [of_edge_kind kind] is the citation kind of [kind], or [None] for the five
    structural and record kinds and every extension edge kind. *)

val fits : kind -> source:source -> cited:cited -> bool
(** [fits kind ~source ~cited] is [true] when a citation edge of [kind] fits its
    kind with [source] as its source and [cited] as its cited item:

    - [Cites]: any source, and any cited item.
    - [Satisfies]: a declared item, a test, or a site, citing a requirement or a
      schema.
    - [Verifies]: a test, citing a requirement or a schema.
    - [Refines]: a declared item, citing a declared item of the same group among
      design, specification, and requirement; schema, atom, and term; and
      decision record.
    - [Supersedes]: a declared item, citing a declared item of the same kind. *)

(** What a tree holds for the name [n] of the ["pin"] object of a pinned edge.
*)
type current =
  | No_item  (** no declared item named [n] *)
  | Duplicates  (** two or more declared items named [n] *)
  | Current of Text.t option
      (** exactly one declared item named [n], with its label when it has one *)

val suspect : label:Text.t -> current -> bool
(** [suspect ~label current] is [true] when a pinned edge whose ["pin"] object
    holds [label] is suspect in a tree that holds [current]: for [Duplicates],
    for [Current None], and for [Current (Some l)] when [l] differs from
    [label]. It is [false] for [No_item]. *)
