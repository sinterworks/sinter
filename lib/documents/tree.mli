(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Whole-tree document resolution: declarations, containment, extents, sites,
    canonical objects, example objects, tests, edges, extern directives, acks,
    and all nine document finding classes, as the specifications [declarations],
    [canonical-objects], and [edges-and-findings] of the design [documents@r1]
    define them. *)

(** Why {!analyze} fails. *)
type error =
  | Repeated_path of Sinter_paths.Path.t
      (** two extractions carry the same valid path; names the least such path
          in code point order *)
  | Markdown_limit of Sinter_documents_extract.Markdown_norm.limit
      (** Markdown re-parsing during normalization reached a resource limit *)

type read_file = {
  path : Sinter_paths.Path.t;
  reader_index : int;
  readable : bool;
}
(** One [documents#read-file@r1] entry paired with its 1-based reader index. *)

type declared_item = {
  index : int;  (** 1-based index in {!items} *)
  kind : Sinter_identifiers.Kind_word.t;
  name : Sinter_text.Text.t;
  file : Sinter_paths.Path.t;
  label : Sinter_text.Text.t option;
  at : Sinter_text.Lines.position;
  after : Sinter_text.Lines.position;
  declaration_span : Sinter_text.Text.slice;
  extent : Sinter_text.Text.slice list;
  design : int option;
      (** 1-based index in {!items} of the containing design, if any *)
  specification : int option;
      (** 1-based index in {!items} of the containing spec, if any *)
  slug_owner : bool;
      (** [true] for a [design] or a top-level [spec]
          ([documents#slug-owner@r1]) *)
  deprecated : bool;
      (** [true] when [@deprecated] stands directly in this item *)
  object_ : Sinter_ontology.Object.t;
}
(** One resolved declared item ([documents#give-declared-items@r1],
    [documents#give-containment@r1], [documents#give-canonical-objects@r1]). *)

type example = {
  of_item : int;  (** 1-based index in {!items} of the parent declared item *)
  index : int;  (** 1-based index among the parent's example blocks *)
  object_ : Sinter_ontology.Object.t;
}
(** One resolved trailing example object
    ([documents#give-canonical-objects@r1]). *)

type test = {
  index : int;  (** 1-based index in {!tests} across the tree *)
  file_index : int;  (** 1-based index among [file]'s tests *)
  test_id : Sinter_text.Text.t;
      (** deterministic [<file>#<file_index>] identifier *)
  file : Sinter_paths.Path.t;
  kind : Sinter_documents_extract.Code_parse.test_kind;
  name : Sinter_documents_extract.Code_parse.name_path;
  code : Sinter_text.Text.slice;
  at : Sinter_text.Lines.position;
  after : Sinter_text.Lines.position;
  enclosing_suites : int list;
      (** 1-based indices in {!tests} of enclosing suites in parse-tree order *)
  enclosing_suite_ids : Sinter_text.Text.t list;
      (** [test_id] values of enclosing suites in parse-tree order *)
  comments : Sinter_text.Text.slice list;
      (** slices of attached comment sequences, sorted by start boundary *)
}
(** One resolved code test ([documents#give-tests@r1]). *)

type site = {
  index : int;  (** 1-based index in {!sites} *)
  file : Sinter_paths.Path.t;
  lines : Sinter_text.Text.slice list;
}
(** One resolved site ([documents#give-sites@r1]). *)

(** Source of a tree edge or status tag ([ontology#edge-source@r1]). *)
type edge_source =
  | Source_item of int  (** 1-based index in {!items} *)
  | Source_example of { of_item : int; index : int }
      (** 1-based parent item index and 1-based example index *)
  | Source_test of int  (** 1-based index in {!tests} *)
  | Source_site of int  (** 1-based index in {!sites} *)

(** Resolved cited item of a tree edge ([documents#tree-edge@r1]). *)
type edge_cited =
  | Cited_item of int  (** 1-based index in {!items} *)
  | Cited_external of Sinter_text.Text.t  (** [external-ref] text *)

type edge = {
  kind : Sinter_ontology.Citation.kind;
  file : Sinter_paths.Path.t;
  at : Sinter_text.Lines.position;
  after : Sinter_text.Lines.position;
  span : Sinter_text.Text.slice;
  target : Sinter_ontology.Content_id.t;
  target_name : Sinter_text.Text.t option;
      (** expanded item name when [target] is ["pin"] or ["name"] *)
  target_label : Sinter_text.Text.t option;
      (** pinned revision label when [target] is ["pin"] *)
  source : edge_source option;
  cited : edge_cited option;
  fits : bool;
      (** [true] when [source] and [cited] are both present and
          {!Sinter_ontology.Citation.fits} holds *)
  subject : Sinter_findings.Subject.t;
      (** [edge-finding-subject] for item/example sources, or [position-subject]
          for test/site/none sources *)
}
(** One resolved tree edge ([documents#give-edges@r1]). *)

type status_tag = {
  file : Sinter_paths.Path.t;
  at : Sinter_text.Lines.position;
  word : Sinter_identifiers.Tag_word.t;
  standing_in : edge_source option;
}
(** One accepted status tag outside every example block
    ([documents#give-status-tag-items@r1]). *)

type extern_directive = {
  file : Sinter_paths.Path.t;
  at : Sinter_text.Lines.position;
  owner : int;  (** 1-based index in {!items} of the design or top-level spec *)
  kind_word : Sinter_identifiers.Kind_word.t;
  part_name : Sinter_text.Text.t;
  valid : bool;
}
(** One extern directive ([documents#give-extern-directives@r1]). *)

type ack = {
  file : Sinter_paths.Path.t;
  at : Sinter_text.Lines.position;
  after : Sinter_text.Lines.position;
  span : Sinter_text.Text.slice;
  finding_class : Sinter_findings.Class_slug.t;
  subject : Sinter_findings.Subject.t;
  hash_prefix : Sinter_text.Text.t;
}
(** One accepted [@ack] directive outside every example block. *)

type t
(** Immutable resolved document analysis of one tree. *)

val analyze :
  Sinter_documents_extract.File_extraction.t list -> (t, error) result
(** [analyze files] resolves all cross-file declarations, containment, extents,
    sites, canonical objects, example objects, tests, edges, extern directives,
    acks, and findings across [files]. Input order has no effect on the result.

    @raise Invalid_argument on a broken internal invariant. *)

(* @satisfies documents#give-read-files@r1
   Returns each read file of the tree once with its reader index, sorted by
   valid path in code point order. *)
val read_files : t -> read_file list
(** [read_files t] returns all read files sorted by
    {!Sinter_paths.Path.compare}. *)

(* @satisfies documents#give-declared-items@r1
   @satisfies documents#give-containment@r1
   @satisfies documents#give-canonical-objects@r1
   Returns each declared item once with its kind, name, file, label, origin
   position, extent, design and specification containment, and canonical object. *)
val items : t -> declared_item list
(** [items t] returns all declared items sorted by file path in code point
    order, then [at] in position order. *)

(* @satisfies documents#give-canonical-objects@r1
   Returns each trailing example block of each declared item once with its
   parent item index, 1-based example index, and canonical object. *)
val examples : t -> example list
(** [examples t] returns all example objects sorted by [(of_item, index)]. *)

(* @satisfies documents#give-tests@r1
   Returns each file-test of each readable code file once, sorted by file path
   then parse-tree order, with kind, name path, code slice, enclosing suites,
   and attached comment sequences. *)
val tests : t -> test list
(** [tests t] returns all code tests sorted by file path in code point order,
    then parse-tree order. *)

(* @satisfies documents#give-sites@r1
   Returns each tree-site of each readable file once with its file and file
   lines in file-line order. *)
val sites : t -> site list
(** [sites t] returns all sites sorted by file path in code point order, then
    start boundary of the first line. *)

(* @satisfies documents#give-edges@r1
   Returns each tree-edge once with its file, origin position, kind, canonical
   target, source, and cited item. *)
val edges : t -> edge list
(** [edges t] returns all tree edges sorted by file path, [at] in position
    order, edge kind word, then target content ID. *)

(* @satisfies documents#give-status-tag-items@r1
   Returns each accepted status tag outside example blocks once with its file,
   origin position, and what it stands in. *)
val status_tags : t -> status_tag list
(** [status_tags t] returns all status tags sorted by file path in code point
    order, then [at] in position order. *)

(* @satisfies documents#give-extern-directives@r1
   Returns each extern directive once with its file, origin position, owner
   design or top-level spec, and validity. *)
val extern_directives : t -> extern_directive list
(** [extern_directives t] returns all extern directives sorted by file path in
    code point order, then [at] in position order. *)

val acks : t -> ack list
(** [acks t] returns all accepted [@ack] lines outside example blocks, sorted by
    file path in code point order, then [at] in position order. *)

(* @satisfies documents#give-file-findings@r1
   Returns all findings of the three file classes (`parse-error`, `typo-tag`,
   `ignored-tag`) for the tree. *)
val file_findings :
  tree:Sinter_findings.Slot_name.t -> t -> Sinter_findings.Finding_parts.t list
(** [file_findings ~tree t] returns findings of the three file classes
    ([parse-error], [typo-tag], [ignored-tag]), sorted by class slug then
    subject.

    @raise Invalid_argument on a broken internal invariant. *)

(* @satisfies documents#give-tree-findings@r1
   Returns all findings of the six tree classes (`invalid-target`, `duplicate`,
   `dangling`, `invalid-edge`, `misplaced-declaration`, `extern-mismatch`). *)
val tree_findings :
  tree:Sinter_findings.Slot_name.t -> t -> Sinter_findings.Finding_parts.t list
(** [tree_findings ~tree t] returns findings of the six tree classes
    ([invalid-target], [duplicate], [dangling], [invalid-edge],
    [misplaced-declaration], [extern-mismatch]), sorted by class slug then
    subject.

    @raise Invalid_argument on a broken internal invariant. *)

(* @satisfies documents#give-file-findings@r1
   @satisfies documents#give-tree-findings@r1
   Returns all findings of all nine document classes sorted by class slug then
   subject. *)
val findings :
  tree:Sinter_findings.Slot_name.t -> t -> Sinter_findings.Finding_parts.t list
(** [findings ~tree t] returns all findings of all nine document classes, sorted
    by class slug then subject.

    @raise Invalid_argument on a broken internal invariant. *)
