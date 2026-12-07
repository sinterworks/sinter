(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Path = Sinter_paths.Path
module Kind_word = Sinter_identifiers.Kind_word

type pin = {
  owner : int;
  path : Path.t;
  line : Vector_file.pin;
  resolved : int option;
}

let item (items : Item.t array) i : Item.t =
  if i < 0 || i >= Array.length items then
    invalid_arg "Form_pins: the integer is not a position"
  else items.(i)

let pin_name (owner : Item.t) (line : Vector_file.pin) =
  Text.concat
    [
      Option.value ~default:owner.name owner.design;
      Vector_finding.text "#";
      line.part;
    ]

(* @satisfies vectors#give-form-pin-findings@r1
   The function resolves a form pin only when exactly one item of the whole
   tree has the pin name and the owner of the vector file holds that item, so
   a duplicated name or an item of another specification leaves the pin
   without a resolved item. *)
let resolve items files =
  let sets = Name_sets.make items in
  List.concat_map
    (fun (owner, (file : Vector_file.t)) ->
      let o = item items owner in
      match file.content with
      | Vector_file.Not_a_vector_set -> []
      | Vector_file.Vector_set { pins; _ } ->
          List.map
            (fun (line : Vector_file.pin) ->
              let resolved =
                match Name_sets.named sets (pin_name o line) with
                | [ y ] when Name_sets.holds sets ~owner y -> Some y
                | _ -> None
              in
              { owner; path = file.path; line; resolved })
            pins)
    files

let under_store path =
  String.starts_with ~prefix:".sinter/" (Text.encode (Path.to_text path))

(* @satisfies vectors#give-retired-form-findings@r1
   The function treats a file as historical when the historical-paths set holds
   its path and the path does not lie under the .sinter folder, and it treats
   an unbound set as the empty set. *)
let historical paths path =
  match paths with
  | Some set -> Sinter_paths.Path_set.mem set path && not (under_store path)
  | None -> false

let finding ~tree ~class_name ~message (pin : pin) =
  Vector_finding.make ~tree ~class_name ~message pin.line.subject
    (Some pin.line.location)

let words list = String.concat "" (List.map Text.encode list)

let pin_finding ~tree items (pin : pin) =
  match pin.resolved with
  | None ->
      Some
        (finding ~tree ~class_name:"dangling-form"
           ~message:
             "The form pin names no item that the owner of this vector file \
              holds."
           pin)
  | Some y -> (
      let y = item items y in
      match y.kind with
      | Kind_word.Schema -> (
          match y.label with
          | Some label when not (Text.equal label pin.line.label) ->
              Some
                (finding ~tree ~class_name:"suspect-form"
                   ~message:
                     (words
                        [
                          Vector_finding.text "The form pin names revision ";
                          pin.line.label;
                          Vector_finding.text " of the schema ";
                          y.name;
                          Vector_finding.text
                            ", and the current revision of the schema is ";
                          label;
                          Vector_finding.text ".";
                        ])
                   pin)
          | Some _ | None -> None)
      | Kind_word.Atom | Kind_word.Decision | Kind_word.Design | Kind_word.Req
      | Kind_word.Spec | Kind_word.Term ->
          Some
            (finding ~tree ~class_name:"invalid-form"
               ~message:
                 (words
                    [
                      Vector_finding.text "The form pin names ";
                      y.name;
                      Vector_finding.text ", which is not a schema.";
                    ])
               pin))

(* @satisfies vectors#give-form-pin-findings@r1
   The function gives a dangling-form finding for a pin without a resolved
   item, an invalid-form finding for a pin whose resolved item is not a
   schema, and a suspect-form finding for a pin whose schema label differs
   from the current revision of its schema. *)
let findings ~tree items pins =
  Vector_finding.sort (List.filter_map (pin_finding ~tree items) pins)

let retired ~tree items ~historical (pin : pin) =
  let owner = item items pin.owner in
  match pin.resolved with
  | Some y ->
      let y = item items y in
      if
        y.kind = Kind_word.Schema && (not y.in_force) && owner.in_force
        && not (historical pin.path)
      then
        Some
          (finding ~tree ~class_name:"retired-form"
             ~message:
               (words
                  [
                    Vector_finding.text "The form pin names the schema ";
                    y.name;
                    Vector_finding.text ", which is retired.";
                  ])
             pin)
      else None
  | None -> None

(* @satisfies vectors#give-retired-form-findings@r1
   The function gives a non-ackable retired-form finding for each pin whose
   resolved schema is retired, when the owner of the vector file is in force
   and the vector file is not historical. *)
let retired_findings ~tree items ~historical pins =
  Vector_finding.sort (List.filter_map (retired ~tree items ~historical) pins)
