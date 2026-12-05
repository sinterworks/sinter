(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Kind_word = Sinter_identifiers.Kind_word

type source = Declared of Kind_word.t | Example | Test | Site
type cited = Declared_item of Kind_word.t | External
type kind = Cites | Satisfies | Verifies | Refines | Supersedes

let of_edge_kind : Edge.kind -> kind option = function
  | Cites -> Some Cites
  | Satisfies -> Some Satisfies
  | Verifies -> Some Verifies
  | Refines -> Some Refines
  | Supersedes -> Some Supersedes
  | About | Items | Judges | Revises | Withdraws | Other _ -> None

let requirement_or_schema = function
  | Declared_item (Kind_word.Req | Schema) -> true
  | Declared_item _ | External -> false

type group = Design_group | Schema_group | Decision_group

let group : Kind_word.t -> group = function
  | Design | Spec | Req -> Design_group
  | Schema | Atom | Term -> Schema_group
  | Decision -> Decision_group

(* @cites ontology#{
       edge@r1, cites-edge@r1, satisfies-edge@r1, verifies-edge@r1,
       refines-edge@r1, supersedes-edge@r1,
   }
   Each citation kind of edge is for the sources and cited items that its term
   names; an edge that does not fit its kind states nothing. *)
let fits kind ~source ~cited =
  match (kind, source, cited) with
  | Cites, _, _ -> true
  | Satisfies, (Declared _ | Test | Site), _ -> requirement_or_schema cited
  | Verifies, Test, _ -> requirement_or_schema cited
  | Refines, Declared a, Declared_item b -> group a = group b
  | Supersedes, Declared a, Declared_item b -> a = b
  | (Satisfies | Verifies | Refines | Supersedes), _, _ -> false

type current = No_item | Duplicates | Current of Text.t option

(* @cites ontology#suspect-edge@r1
   A pinned edge is suspect when a declared item of its name exists and that
   name has no current object, the current object has no label, or the labels
   differ. *)
let suspect ~label = function
  | No_item -> false
  | Duplicates | Current None -> true
  | Current (Some current) -> not (Text.equal current label)
