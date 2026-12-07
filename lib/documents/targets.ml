(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_identifiers
open Sinter_ontology

let name_id name =
  match Object.name (Tree_helpers.text_of_valid_utf8 name) with
  | Some obj -> Object.content_id obj
  | None -> invalid_arg ("invalid canonical name: " ^ name)

let pin_id ~name ~label =
  match
    Object.pin
      ~name:(Tree_helpers.text_of_valid_utf8 name)
      ~label:(Tree_helpers.text_of_valid_utf8 label)
  with
  | Some obj -> Object.content_id obj
  | None -> invalid_arg ("invalid canonical pin: " ^ name ^ "@" ^ label)

let ext_id external_ref =
  match
    Object.ext ~external_ref:(Tree_helpers.text_of_valid_utf8 external_ref)
  with
  | Some obj -> Object.content_id obj
  | None -> invalid_arg ("invalid external ref: " ^ external_ref)

type resolved = {
  target_id : Content_id.t;
  target_name : Sinter_text.Text.t option;
  target_label : Sinter_text.Text.t option;
  external_ref : Sinter_text.Text.t option;
  written_kind : Kind_word.t option;
  is_part_without_home : bool;
}

let resolve ~home (target : Target.t) =
  match target with
  | Target.Internal { kind_word; slug; part_name; revision } ->
      let entry_name = Canonical.entry target in
      let is_part_without_home =
        Option.is_none slug && Option.is_some part_name && Option.is_none home
      in
      let expanded =
        if String.starts_with ~prefix:"#" entry_name then
          match home with Some h -> h ^ entry_name | None -> entry_name
        else entry_name
      in
      let expanded_text = Tree_helpers.text_of_valid_utf8 expanded in
      if String.equal revision "*" then
        {
          target_id = name_id expanded;
          target_name = Some expanded_text;
          target_label = None;
          external_ref = None;
          written_kind = kind_word;
          is_part_without_home;
        }
      else
        {
          target_id = pin_id ~name:expanded ~label:revision;
          target_name = Some expanded_text;
          target_label = Some (Tree_helpers.text_of_valid_utf8 revision);
          external_ref = None;
          written_kind = kind_word;
          is_part_without_home;
        }
  | Target.External { kind_word; _ } ->
      let ext_ref = Canonical.entry target in
      {
        target_id = ext_id ext_ref;
        target_name = None;
        target_label = None;
        external_ref = Some (Tree_helpers.text_of_valid_utf8 ext_ref);
        written_kind = kind_word;
        is_part_without_home = false;
      }
