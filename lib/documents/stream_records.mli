(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Canonical JSON stream record codecs for the six [json-value] streams
    produced by [documents] under [stream-contracts.md] v3: [declared-items],
    [examples], [sites], [edges], [tests], and [acks]. Every [decoder] checks
    exact object keys and cross-field invariants; every [to_json] raises
    [Invalid_argument] when a hand-built value violates those invariants. *)

(** Records of the [declared-items] stream. *)
module Declared_item : sig
  type t = {
    tree : Sinter_findings.Slot_name.t;
    kind : Sinter_identifiers.Kind_word.t;
    name : Sinter_text.Text.t;
    file : Sinter_paths.Path.t;
    at : Sinter_text.Lines.position;
    after : Sinter_text.Lines.position;
    declaration_span : Sinter_text.Text.slice;
    content_id : Sinter_ontology.Content_id.t;
    content_hash : Sinter_hashes.Hash.t;
    object_ : Sinter_ontology.Object.t;
    deprecated : bool;
    slug_owner : bool;
    design : (Sinter_text.Text.t * Sinter_ontology.Content_id.t) option;
    specification : (Sinter_text.Text.t * Sinter_ontology.Content_id.t) option;
  }
  (** One [declared-items] stream record. *)

  val of_tree : tree:Sinter_findings.Slot_name.t -> Tree.t -> t list
  (** [of_tree ~tree analysis] converts all declared items of [analysis] into
      stream records tagged with [tree]. *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] encodes [record] as a canonical JSON object.

      @raise Invalid_argument
        when [record] violates position, slice, object-consistency, or
        containment invariants. *)

  val decoder : t Sinter_json.Decode.decoder
  (** [decoder] decodes a [declared-items] JSON object with exact keys and full
      invariant validation. *)

  val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
  (** [of_json value] runs {!decoder} on [value]. *)
end

(** Records of the [examples] stream. *)
module Example : sig
  type t = {
    tree : Sinter_findings.Slot_name.t;
    of_ : Sinter_ontology.Content_id.t;
    index : int;
    content_id : Sinter_ontology.Content_id.t;
    object_ : Sinter_ontology.Object.t;
  }
  (** One [examples] stream record. *)

  val of_tree : tree:Sinter_findings.Slot_name.t -> Tree.t -> t list
  (** [of_tree ~tree analysis] converts all example objects of [analysis] into
      stream records tagged with [tree]. *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] encodes [record] as a canonical JSON object.

      @raise Invalid_argument
        when [record] violates parent-kind, index, or object-consistency
        invariants. *)

  val decoder : t Sinter_json.Decode.decoder
  (** [decoder] decodes an [examples] JSON object with exact keys and invariant
      validation. *)

  val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
  (** [of_json value] runs {!decoder} on [value]. *)
end

(** Records of the [sites] stream. *)
module Site : sig
  type t = {
    tree : Sinter_findings.Slot_name.t;
    file : Sinter_paths.Path.t;
    lines : Sinter_text.Text.slice list;
  }
  (** One [sites] stream record. *)

  val of_tree : tree:Sinter_findings.Slot_name.t -> Tree.t -> t list
  (** [of_tree ~tree analysis] converts all sites of [analysis] into stream
      records tagged with [tree]. *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] encodes [record] as a canonical JSON object.

      @raise Invalid_argument
        when [lines] is empty, holds an invalid slice, or is not strictly
        ordered in file-line order without duplicates or overlaps. *)

  val decoder : t Sinter_json.Decode.decoder
  (** [decoder] decodes a [sites] JSON object with exact keys and slice
      validation. *)

  val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
  (** [of_json value] runs {!decoder} on [value]. *)
end

(** Records of the [edges] stream. *)
module Edge : sig
  (** Edge source encoded by [source-kind], [source-id], and [source-parent-id].
  *)
  type source =
    | Declared of Sinter_ontology.Content_id.t
    | Example of {
        id : Sinter_ontology.Content_id.t;
        parent_id : Sinter_ontology.Content_id.t;
      }
    | Site
    | Test of Sinter_text.Text.t
    | No_source

  (** Cited item encoded by [cited-kind], [cited-id], and [cited-item-kind]. *)
  type cited =
    | Cited_declared of {
        id : Sinter_ontology.Content_id.t;
        item_kind : Sinter_identifiers.Kind_word.t;
      }
    | Cited_external of Sinter_text.Text.t
    | No_cited

  type t = {
    tree : Sinter_findings.Slot_name.t;
    kind : Sinter_ontology.Citation.kind;
    file : Sinter_paths.Path.t;
    at : Sinter_text.Lines.position;
    after : Sinter_text.Lines.position;
    span : Sinter_text.Text.slice;
    to_ : Sinter_ontology.Content_id.t;
    target_name : Sinter_text.Text.t option;
    target_label : Sinter_text.Text.t option;
    fits : bool;
    source : source;
    cited : cited;
    subject : Sinter_findings.Subject.t;
  }
  (** One [edges] stream record. *)

  val of_tree : tree:Sinter_findings.Slot_name.t -> Tree.t -> t list
  (** [of_tree ~tree analysis] converts all tree edges of [analysis] into stream
      records tagged with [tree].

      @raise Not_found on a broken internal invariant. *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] encodes [record] as a canonical JSON object.

      @raise Invalid_argument
        when [record] violates position, slice, target, source, cited, fits, or
        subject invariants. *)

  val decoder : t Sinter_json.Decode.decoder
  (** [decoder] decodes an [edges] JSON object with exact keys and cross-field
      validation. *)

  val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
  (** [of_json value] runs {!decoder} on [value]. *)
end

(** Records of the [tests] stream. *)
module Test : sig
  type t = {
    tree : Sinter_findings.Slot_name.t;
    test_id : Sinter_text.Text.t;
    path : Sinter_paths.Path.t;
    kind : Sinter_documents_extract.Code_parse.test_kind;
    at : Sinter_text.Lines.position;
    after : Sinter_text.Lines.position;
    code : Sinter_text.Text.slice;
    name : Sinter_documents_extract.Code_parse.name_path;
    enclosing_suites : Sinter_text.Text.t list;
  }
  (** One [tests] stream record. *)

  val of_tree : tree:Sinter_findings.Slot_name.t -> Tree.t -> t list
  (** [of_tree ~tree analysis] converts all code tests of [analysis] into stream
      records tagged with [tree]. *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] encodes [record] as a canonical JSON object.

      @raise Invalid_argument
        when [record] violates position, slice, test-id, enclosing-suites, or
        name-path invariants. *)

  val decoder : t Sinter_json.Decode.decoder
  (** [decoder] decodes a [tests] JSON object with exact keys and invariant
      validation. *)

  val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
  (** [of_json value] runs {!decoder} on [value]. *)
end

(** Records of the [acks] stream. *)
module Ack : sig
  type t = {
    tree : Sinter_findings.Slot_name.t;
    file : Sinter_paths.Path.t;
    at : Sinter_text.Lines.position;
    after : Sinter_text.Lines.position;
    span : Sinter_text.Text.slice;
    finding_class : Sinter_findings.Class_slug.t;
    subject : Sinter_findings.Subject.t;
    hash_prefix : Sinter_text.Text.t;
  }
  (** One [acks] stream record. *)

  val of_tree : tree:Sinter_findings.Slot_name.t -> Tree.t -> t list
  (** [of_tree ~tree analysis] converts all accepted [@ack] lines of [analysis]
      into stream records tagged with [tree]. *)

  val to_json : t -> Sinter_json.t
  (** [to_json record] encodes [record] as a canonical JSON object.

      @raise Invalid_argument
        when [record] violates position, slice, or hash-prefix invariants. *)

  val decoder : t Sinter_json.Decode.decoder
  (** [decoder] decodes an [acks] JSON object with exact keys and invariant
      validation. *)

  val of_json : Sinter_json.t -> (t, Sinter_json.Decode.error) result
  (** [of_json value] runs {!decoder} on [value]. *)
end
