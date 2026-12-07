(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Kind_word = Sinter_identifiers.Kind_word

type item = {
  object_ : Object.t;
  design : int option;
  specification : int option;
}

type declared = { item : item; kind : Kind_word.t; deprecated : bool }
type t = declared array

let declared item =
  match Object.view item.object_ with
  | Declared_item { kind; deprecated; _ } -> Some { item; kind; deprecated }
  | _ -> None

let ( let* ) = Option.bind

(* @cites ontology#containment@r1
   A design holds specifications, schemas, requirements, atoms, and terms; a
   specification holds schemas, requirements, atoms, and terms; and an item
   held by a specification that belongs to a design also belongs to that
   design. *)
let valid items =
  let n = Array.length items in
  let has_kind kind = function
    | None -> true
    | Some p -> p >= 0 && p < n && items.(p).kind = kind
  in
  Array.for_all
    (fun d ->
      has_kind Kind_word.Design d.item.design
      && has_kind Kind_word.Spec d.item.specification
      && (match d.kind with
        | Design | Decision ->
            Option.is_none d.item.design && Option.is_none d.item.specification
        | Spec -> Option.is_none d.item.specification
        | Schema | Req | Atom | Term -> true)
      &&
      match d.item.specification with
      | Some s -> Option.equal Int.equal items.(s).item.design d.item.design
      | None -> true)
    items

let make items =
  let* declared = Rules.all_map declared items in
  let items = Array.of_list declared in
  if valid items then Some items else None

let length = Array.length
let at items i = items.(i)
let get items i = (at items i).item
let kind items i = (at items i).kind
let deprecated items i = (at items i).deprecated
