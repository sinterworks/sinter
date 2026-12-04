(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The values of a single target: a citation entry, or the target of an inline
    citation, as the design [identifiers@r1] defines them. Each text here is the
    UTF-8 encoding of a slice of the text of the tag line, or of the destination
    of the inline citation. *)

type t =
  | Internal of {
      kind_word : Kind_word.t option;
      slug : string option;
      part_name : string option;
      revision : string;
    }
      (** A name with [@] and a revision (a label, or ["*"]). [slug] and
          [part_name] are the slug and the part name of the name: a slug alone,
          a full name, or [#] and a part name, so at least one of them is
          present. *)
  | External of {
      kind_word : Kind_word.t option;
      namespace_name : string;
      id : string;
      part_name : string option;
    }
      (** An external reference, such as [rfc/8259#section-6]: its namespace
          name, its external ID text, and the part name after its [#] when there
          is one. *)

val custom_namespace : string -> string option
(** [custom_namespace slug] is the text of [slug] before its last [/], such as
    ["billing"] for ["billing/auth"], or [None] when [slug] holds no [/]. *)
