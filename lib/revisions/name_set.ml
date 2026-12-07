(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Declared_item = Sinter_documents.Stream_records.Declared_item
module Kind_word = Sinter_identifiers.Kind_word

type t = Shared | Owned of Text.t

let of_item (item : Declared_item.t) =
  match (item.design, item.specification) with
  | Some (name, _), _ -> Some (Owned name)
  | None, Some (name, _) -> Some (Owned name)
  | None, None -> (
      match item.kind with
      | Kind_word.Design | Kind_word.Decision -> Some Shared
      | Kind_word.Spec | Kind_word.Req | Kind_word.Schema | Kind_word.Atom
      | Kind_word.Term ->
          if Sinter_identifiers.Slug_form.is_slug (Text.encode item.name) then
            Some Shared
          else None)

let equal a b =
  match (a, b) with
  | Shared, Shared -> true
  | Owned x, Owned y -> Text.equal x y
  | Shared, Owned _ | Owned _, Shared -> false
