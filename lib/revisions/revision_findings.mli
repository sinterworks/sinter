(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The findings of the classes [needs-revision]
    ([revisions#needs-revision-finding@r1]) and [suspect]
    ([revisions#suspect-finding@r1]) of a tree. The functions compute them from
    the records of the streams [declared-items] and [edges], or from resolved
    document trees. The member [tree] of a record has no effect on them. *)

(** The class of a finding. *)
type finding_class =
  | Needs_revision  (** the class [needs-revision] *)
  | Suspect  (** the class [suspect] *)

type location = {
  path : Sinter_paths.Path.t;  (** the valid path of the file *)
  span : Sinter_text.Text.slice;
      (** the origin slice in the text of the file *)
  at : Sinter_text.Lines.position;  (** the position of the start of [span] *)
  after : Sinter_text.Lines.position;  (** the position of the end of [span] *)
}
(** A slice location ([documents#slice-location@r1]) with its two positions. *)

type t = {
  class_ : finding_class;  (** the finding class *)
  subject : Sinter_findings.Subject.t;  (** the finding subject *)
  location : location option;  (** the location, when the finding has one *)
}
(** One tree finding of one of the two classes. *)

val compare : t -> t -> int
(** [compare a b] orders [a] and [b] by the code point order of their class
    slugs, then of their subjects, and then by their locations: no location
    first, then by path in code point order, then by the start and the end of
    the span. *)

val class_slug : finding_class -> Sinter_findings.Class_slug.t
(** [class_slug c] is the class slug ["needs-revision"] or ["suspect"]. *)

val needs_revision :
  tree:Sinter_documents.Stream_records.Declared_item.t list ->
  base:Sinter_documents.Stream_records.Declared_item.t list ->
  t list
(** [needs_revision ~tree ~base] is the [needs-revision] findings of the tree
    whose declared items are [tree] against the base tree whose declared items
    are [base].

    Each item belongs to at most one set of names. An item with a [design]
    belongs to the set of that design name. Otherwise, an item with a
    [specification] belongs to the set of that specification name. Otherwise, a
    design, a decision, and a [spec], [req], [schema], [atom], or [term] whose
    name is a slug belong to the shared set. Every other item belongs to no set.
    The two shared sets correspond. The set of the name [n] in [tree]
    corresponds to the set of [n] in [base] when [tree] holds exactly one slug
    owner named [n] and [base] holds exactly one slug owner named [n].

    The result holds one finding for each item [d] of [tree] that meets all of
    these conditions:
    - [d] belongs to a set [N] whose corresponding set in [base] is [M];
    - [d] is the only item of [tree] with its name, and [base] holds exactly one
      item [e] with that name;
    - [e] belongs to [M];
    - the objects of [d] and [e] both have a label, and the two labels are equal
      texts;
    - the kinds of [d] and [e] differ, or their content hashes differ.

    The subject of the finding is the name of [d]. Its location is the
    declaration span of [d] in the file of [d], with the positions [at] and
    [after] of [d]. The list is sorted by {!compare}, and the order of the input
    lists has no effect on it.

    @raise Invalid_argument
      when an item [d] that meets these conditions has a name that
      {!Sinter_findings.Subject.of_text} rejects. *)

val suspect :
  items:Sinter_documents.Stream_records.Declared_item.t list ->
  edges:Sinter_documents.Stream_records.Edge.t list ->
  t list
(** [suspect ~items ~edges] is the [suspect] findings of the tree whose declared
    items are [items] and whose tree edges are [edges].

    An edge counts when all of these conditions hold:
    - its target [to_] has the object kind word ["pin"], and the edge has a
      [target_name] and a [target_label];
    - its source is not [No_source];
    - {!Sinter_ontology.Citation.suspect} holds for its [target_label] and for
      what [items] hold for its [target_name]: [No_item] when no item has that
      name, [Duplicates] when two or more items have it, and the label of the
      object of the one item otherwise.

    The result holds one finding for each distinct subject among the edges that
    count. For a declared item or an example object as source, that subject is
    the edge finding subject; for a site or a test, it is the position subject.
    A finding has the location of an edge with its subject ([file], [span],
    [at], and [after]) when the edges that count with that subject have exactly
    one distinct ([file], [span]), and no location otherwise. The list is sorted
    by {!compare}, and the order of the input lists has no effect on it. *)

val of_trees :
  tree:Sinter_documents.Tree.t -> base:Sinter_documents.Tree.t option -> t list
(** [of_trees ~tree ~base] is {!needs_revision} of the declared items of [tree]
    against those of [base], with no finding of that class when [base] is
    [None], together with {!suspect} of the declared items and the edges of
    [tree], sorted by {!compare}.

    @raise Not_found
      when {!Sinter_documents.Stream_records.Edge.of_tree} finds a broken
      internal invariant of [tree]. *)

val to_finding_parts :
  tree:Sinter_findings.Slot_name.t -> t -> Sinter_findings.Finding_parts.t
(** [to_finding_parts ~tree f] is the tree finding of [f]: the tree [tree], the
    class slug and the subject of [f], a fixed message for the class, the
    location from [at] to [after] at [path] without a slice when [f] has a
    location, no mark, no related message, and not ackable.

    @raise Invalid_argument
      when a position of the location of [f] has a line or a column outside
      [1..Sinter_json.max_integer], or when [at] comes after [after]. *)
