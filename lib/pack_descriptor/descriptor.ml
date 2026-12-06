(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Toml = Sinter_data_forms_toml.Data_forms_toml
module Hash = Sinter_hashes.Hash
module Glob = Sinter_paths.Glob
module Path = Sinter_paths.Path

type grammar = {
  grammar_name : Grammar_name.t;
  hash : Hash.t;
  license : string;
  globs : Glob.t list;
}

type t = {
  spec_version : Spec_version.t;
  name : Pack_name.t;
  release : Release_number.t;
  license : string;
  name_separator : string;
  foreign_tag_words : string list;
  line_sigils : string list;
  block_pairs : (string * string) list;
  inner_sigils : string list;
  grammars : grammar list;
}

let ( let* ) = Option.bind

let all f values =
  let rec go taken = function
    | [] -> Some (List.rev taken)
    | value :: rest -> (
        match f value with None -> None | Some y -> go (y :: taken) rest)
  in
  go [] values

let only keys table = List.for_all (fun (key, _) -> List.mem key keys) table
let string = function Toml.String text -> Some text | _ -> None
let table = function Toml.Table table -> Some table | _ -> None
let array = function Toml.Array values -> Some values | _ -> None

let strings value =
  let* values = array value in
  all string values

let required table key = List.assoc_opt key table

let optional table key ~absent f =
  match List.assoc_opt key table with
  | None -> Some absent
  | Some value -> f value

let checked check text = if check text then Some text else None

(* @satisfies packs#read-descriptor@r1
   Each entry of [foreign-tags] holds one or more ASCII letters, ASCII digits,
   or [-], and produces a foreign tag word prefixed with [@]. *)
let foreign_tag text =
  if
    text <> ""
    && String.for_all
         (function
           | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' -> true | _ -> false)
         text
  then Some ("@" ^ text)
  else None

let block_pair value =
  match array value with
  | Some [ opening; closing ] ->
      let* opening = string opening in
      let* closing = string closing in
      Some (opening, closing)
  | _ -> None

(* @satisfies packs#read-descriptor@r1
   Each string in [names] must decode as a valid glob. *)
let glob text =
  Option.bind
    (Result.to_option (Text.decode text))
    (fun text -> Result.to_option (Glob.of_text text))

(* @satisfies packs#read-descriptor@r1
   Each table of [grammar] holds only [name], [sha256], [license], and [names]
   meeting their rules, returning them in order. *)
let grammar value =
  let* entries = table value in
  if not (only [ "name"; "sha256"; "license"; "names" ] entries) then None
  else
    let* name = required entries "name" in
    let* name = string name in
    let* grammar_name = Grammar_name.of_string name in
    let* hash = required entries "sha256" in
    let* hash = string hash in
    let* hash = Hash.validate hash in
    let* license = required entries "license" in
    let* license = string license in
    let* names = required entries "names" in
    let* names = strings names in
    let* globs = all glob names in
    Some { grammar_name; hash; license; globs }

(* @satisfies packs#read-descriptor@r1
   No two grammar tables in a descriptor hold the same grammar name. *)
let distinct_names grammars =
  let names =
    List.sort String.compare
      (List.map (fun grammar -> (grammar.grammar_name :> string)) grammars)
  in
  let rec distinct = function
    | a :: (b :: _ as rest) -> if a = b then false else distinct rest
    | _ -> true
  in
  distinct names

let root_keys =
  [
    "sinter-spec";
    "name";
    "version";
    "license";
    "name-separator";
    "foreign-tags";
    "comments";
    "grammar";
  ]

(* @satisfies packs#read-descriptor@r1
   The descriptor reader validates the root table keys, comment sigils,
   foreign tag words, and non-empty distinct grammar list, returning [None]
   without values on any rule violation. *)
let descriptor root =
  if not (only root_keys root) then None
  else
    let* spec_version = required root "sinter-spec" in
    let* spec_version = string spec_version in
    let* spec_version = Spec_version.of_string spec_version in
    let* name = required root "name" in
    let* name = string name in
    let* name = Pack_name.of_string name in
    let* release = required root "version" in
    let* release = string release in
    let* release = Release_number.of_string release in
    let* license = required root "license" in
    let* license = string license in
    let* name_separator = required root "name-separator" in
    let* name_separator = string name_separator in
    let* name_separator = checked (fun text -> text <> "") name_separator in
    let* foreign_tag_words =
      optional root "foreign-tags" ~absent:[] (fun value ->
          let* texts = strings value in
          all foreign_tag texts)
    in
    let* comments = required root "comments" in
    let* comments = table comments in
    let* () =
      if only [ "line"; "block"; "inner" ] comments then Some () else None
    in
    let* line_sigils = optional comments "line" ~absent:[] strings in
    let* block_pairs =
      optional comments "block" ~absent:[] (fun value ->
          let* pairs = array value in
          all block_pair pairs)
    in
    let* inner_sigils = optional comments "inner" ~absent:[] strings in
    let* grammars = required root "grammar" in
    let* grammars = array grammars in
    let* grammars = all grammar grammars in
    let* grammars =
      checked
        (fun grammars -> grammars <> [] && distinct_names grammars)
        grammars
    in
    Some
      {
        spec_version;
        name;
        release;
        license;
        name_separator;
        foreign_tag_words;
        line_sigils;
        block_pairs;
        inner_sigils;
        grammars;
      }

(* @satisfies packs#read-descriptor@r1
   A byte sequence that is not a TOML document returns [None], and a valid TOML
   document returns [Some descriptor] only when its root table satisfies every
   schema rule. *)
let read bytes =
  match Toml.read bytes with
  | Toml.Valid document -> descriptor document.root_table
  | Toml.Invalid | Toml.No_result -> None

let spec_version descriptor = descriptor.spec_version
let name descriptor = descriptor.name
let release descriptor = descriptor.release
let license (descriptor : t) = descriptor.license
let name_separator descriptor = descriptor.name_separator
let foreign_tag_words descriptor = descriptor.foreign_tag_words
let line_sigils descriptor = descriptor.line_sigils
let block_pairs descriptor = descriptor.block_pairs
let inner_sigils descriptor = descriptor.inner_sigils
let grammars descriptor = descriptor.grammars

let find_grammar descriptor name =
  List.find_opt
    (fun grammar -> Grammar_name.equal grammar.grammar_name name)
    descriptor.grammars

(* @satisfies packs#give-file-grammars@r1
   File-grammar lookup matches each grammar's globs in order against the
   one-segment sequence holding only the last path segment (including segments
   starting with U+0020 or U+0009) and returns [None] when no grammar matches. *)
let file_grammar descriptor path =
  Option.bind
    (List.nth_opt (List.rev (Path.segments path)) 0)
    (fun last ->
      List.find_opt
        (fun grammar ->
          List.exists
            (fun glob -> Glob.matches_segments glob [ last ])
            grammar.globs)
        descriptor.grammars)
