(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Kind_word = Sinter_identifiers.Kind_word

type core =
  | Design
  | Spec
  | Schema
  | Req
  | Atom
  | Term
  | Decision
  | Example
  | Name
  | Pin
  | Ext
  | Approval
  | Decline
  | Void

type t = Core of core | Extension of { namespace : string; name : string }

let core c = Core c

let all_core =
  [
    Design;
    Spec;
    Schema;
    Req;
    Atom;
    Term;
    Decision;
    Example;
    Name;
    Pin;
    Ext;
    Approval;
    Decline;
    Void;
  ]

let core_to_string = function
  | Design -> "design"
  | Spec -> "spec"
  | Schema -> "schema"
  | Req -> "req"
  | Atom -> "atom"
  | Term -> "term"
  | Decision -> "decision"
  | Example -> "example"
  | Name -> "name"
  | Pin -> "pin"
  | Ext -> "ext"
  | Approval -> "approval"
  | Decline -> "decline"
  | Void -> "void"

(* @cites ontology#object-kind@r1
   An object kind word names a core object kind when it is one of the
   fourteen core words, and an extension record kind when it matches
   `namespace-name "/" bare-kind-word` with a namespace name other than
   `sinter`. *)
let of_string word =
  match Sinter_identifiers.Content_id.split_object_kind_word word with
  | Some (None, bare) ->
      List.find_map
        (fun c ->
          if String.equal (core_to_string c) bare then Some (Core c) else None)
        all_core
  | Some (Some namespace, name) -> Some (Extension { namespace; name })
  | None -> None

let to_string = function
  | Core c -> core_to_string c
  | Extension { namespace; name } -> namespace ^ "/" ^ name

let of_kind_word : Kind_word.t -> core = function
  | Design -> Design
  | Spec -> Spec
  | Schema -> Schema
  | Req -> Req
  | Atom -> Atom
  | Term -> Term
  | Decision -> Decision

let to_kind_word : core -> Kind_word.t option = function
  | Design -> Some Design
  | Spec -> Some Spec
  | Schema -> Some Schema
  | Req -> Some Req
  | Atom -> Some Atom
  | Term -> Some Term
  | Decision -> Some Decision
  | Example | Name | Pin | Ext | Approval | Decline | Void -> None

let is_declared_item = function
  | Core c -> Option.is_some (to_kind_word c)
  | Extension _ -> false

let is_computed_identity = function
  | Core (Name | Pin | Ext) -> true
  | Core _ | Extension _ -> false

let is_withdrawable = function
  | Core (Approval | Decline) | Extension _ -> true
  | Core _ -> false

let is_stored = function
  | Core (Approval | Decline | Void) | Extension _ -> true
  | Core _ -> false

let compare a b = String.compare (to_string a) (to_string b)
let equal a b = compare a b = 0
