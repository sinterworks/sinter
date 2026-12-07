(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type limit = Norm_state.limit = Size | Brackets | Containers
type file_doc = Norm_state.file_doc

type citation_resolver =
  origin:Sinter_text.Text.slice option -> Sinter_identifiers.Target.t -> string

(* @satisfies documents#give-canonical-objects@r1
   Computes the normalized text of one declared item over its hashed lines. *)
let normalize_item = Norm_state.normalize_item

(* @satisfies documents#give-canonical-objects@r1
   Computes the normalized text of one trailing example block at depth 0 and
   base level 0. *)
let normalize_example = Norm_state.normalize_example
