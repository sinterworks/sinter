(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let core_object_kinds =
  [
    "approval";
    "atom";
    "decision";
    "decline";
    "design";
    "example";
    "ext";
    "name";
    "pin";
    "req";
    "schema";
    "spec";
    "term";
    "void";
  ]

let is_bare_kind_word = Lexical.is_bare_kind_word
let is_core_object_kind s = List.mem s core_object_kinds

let is_extension_object_kind s =
  match Lexical.split_object_kind_word s with
  | Some (Some _, _) -> true
  | _ -> false

let is_object_kind_word = Lexical.is_object_kind_word
let split_object_kind_word = Lexical.split_object_kind_word
let is_content_id = Lexical.is_content_id
let parse = Lexical.parse_content_id

let has_kind ~kind s =
  match parse s with Some (k, _) -> String.equal k kind | None -> false
