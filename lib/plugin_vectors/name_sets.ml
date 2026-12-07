(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Kind_word = Sinter_identifiers.Kind_word
module Slug_form = Sinter_identifiers.Slug_form
module Text_map = Map.Make (Text)

module Pair_map = Map.Make (struct
  type t = Text.t * Text.t

  let compare (a1, b1) (a2, b2) =
    match Text.compare a1 a2 with 0 -> Text.compare b1 b2 | c -> c
end)

type t = {
  items : Item.t array;
  names : int list Text_map.t;
  shared : int list Text_map.t;
  in_design : int Pair_map.t;
}

let in_shared (item : Item.t) =
  Option.is_none item.design
  && Option.is_none item.specification
  && (item.kind = Kind_word.Design
     || item.kind = Kind_word.Decision
     || Slug_form.is_slug (Text.encode item.name))

let top_level_spec (item : Item.t) =
  item.kind = Kind_word.Spec && item.slug_owner && in_shared item

let push key i map =
  Text_map.update key
    (fun list -> Some (i :: Option.value ~default:[] list))
    map

let make items =
  let add (i, names, shared, in_design) (item : Item.t) =
    let names = push item.name i names in
    let shared = if in_shared item then push item.name i shared else shared in
    let in_design =
      match item.design with
      | Some d ->
          Pair_map.update (d, item.name)
            (fun n -> Some (1 + Option.value ~default:0 n))
            in_design
      | None -> in_design
    in
    (i + 1, names, shared, in_design)
  in
  let _, names, shared, in_design =
    Array.fold_left add
      (0, Text_map.empty, Text_map.empty, Pair_map.empty)
      items
  in
  {
    items;
    names = Text_map.map List.rev names;
    shared = Text_map.map List.rev shared;
    in_design;
  }

let only_shared sets name =
  match Text_map.find_opt name sets.shared with
  | Some [ j ] -> Some (j, sets.items.(j))
  | Some _ | None -> None

let unique_in_design sets design name =
  Pair_map.find_opt (design, name) sets.in_design = Some 1

(* @satisfies vectors#give-vector-files@r1
   The function marks an item as eligible for a vector file when it is a
   design or a top-level specification with a unique name in the shared set,
   or a specification whose design is unique in the shared set and whose own
   name is unique in the set of that design. *)
let eligible sets i =
  let x = sets.items.(i) in
  match x.design with
  | None -> (
      (x.kind = Kind_word.Design || top_level_spec x)
      &&
      match only_shared sets x.name with
      | Some (j, _) -> j = i
      | None -> false)
  | Some d -> (
      x.kind = Kind_word.Spec
      && unique_in_design sets d x.name
      &&
      match only_shared sets d with
      | Some (_, owner) -> owner.kind = Kind_word.Design
      | None -> false)

let named sets name =
  Option.value ~default:[] (Text_map.find_opt name sets.names)

let owner sets name = List.find_opt (eligible sets) (named sets name)

let holds sets ~owner i =
  let o = sets.items.(owner) in
  let y = sets.items.(i) in
  let held_by = function Some n -> Text.equal n o.name | None -> false in
  match o.kind with
  | Kind_word.Design -> held_by y.design
  | Kind_word.Spec -> held_by y.specification
  | Kind_word.Atom | Kind_word.Decision | Kind_word.Req | Kind_word.Schema
  | Kind_word.Term ->
      false
