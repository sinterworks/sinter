(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Resolution of canonical computed identity targets ([name], [pin], and [ext])
    for one tree ([documents#canonical-target@r1]). *)

val name_id : string -> Sinter_ontology.Content_id.t
(** [name_id name] returns the canonical ["name"] content ID for [name].

    @raise Invalid_argument when [name] is not a valid canonical item name. *)

val pin_id : name:string -> label:string -> Sinter_ontology.Content_id.t
(** [pin_id ~name ~label] returns the canonical ["pin"] content ID for [name] at
    [label].

    @raise Invalid_argument when [name] or [label] is invalid. *)

val ext_id : string -> Sinter_ontology.Content_id.t
(** [ext_id external_ref] returns the canonical ["ext"] content ID for
    [external_ref].

    @raise Invalid_argument when [external_ref] is invalid. *)

type resolved = {
  target_id : Sinter_ontology.Content_id.t;
      (** canonical ["name"], ["pin"], or ["ext"] content ID *)
  target_name : Sinter_text.Text.t option;
      (** expanded item name when [target_id] is ["pin"] or ["name"] *)
  target_label : Sinter_text.Text.t option;
      (** pinned revision label when [target_id] is ["pin"] *)
  external_ref : Sinter_text.Text.t option;
      (** external reference text when [target_id] is ["ext"] *)
  written_kind : Sinter_identifiers.Kind_word.t option;
      (** optional kind word written before the target *)
  is_part_without_home : bool;
      (** [true] when a part-only target had no home container *)
}
(** Resolved canonical target metadata for a citation entry or inline citation.
*)

val resolve : home:string option -> Sinter_identifiers.Target.t -> resolved
(** [resolve ~home target] resolves [target] under optional [home] container
    name into its canonical target content ID and metadata.

    @raise Invalid_argument
      when [target] expands to an invalid canonical target. *)
