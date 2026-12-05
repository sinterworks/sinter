(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Kind_word = Sinter_identifiers.Kind_word
module Slug_form = Sinter_identifiers.Slug_form

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Rules.text: the bytes are not valid UTF-8"

let string s = Sinter_json.string (text s)

let object_of members =
  match Sinter_json.object_ (List.map (fun (k, v) -> (text k, v)) members) with
  | Some json -> json
  | None -> invalid_arg "Rules.object_of: two members have the same key"

let all_map f elements =
  let rec map_rest mapped = function
    | [] -> Some (List.rev mapped)
    | x :: rest -> (
        match f x with Some y -> map_rest (y :: mapped) rest | None -> None)
  in
  map_rest [] elements

let find key members =
  List.find_map
    (fun (k, v) -> if String.equal (Text.encode k) key then Some v else None)
    members

(* @cites ontology#object-kind@r1
   A design and a decision record take a `slug` as their name. A
   specification, a schema, a requirement, an atom, and a term take a `slug`
   or a `full-name`. *)
let name_fits_kind kind name =
  match (kind : Kind_word.t) with
  | Design | Decision -> Slug_form.is_slug name
  | Spec | Schema | Req | Atom | Term ->
      Slug_form.is_slug name || Slug_form.is_full_name name
