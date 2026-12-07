(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type extension = string

type kind =
  | Cites
  | Satisfies
  | Verifies
  | Refines
  | Supersedes
  | About
  | Items
  | Judges
  | Revises
  | Withdraws
  | Other of extension

type t = { kind : kind; target : Content_id.t }

let core_kinds =
  [
    ("cites", Cites);
    ("satisfies", Satisfies);
    ("verifies", Verifies);
    ("refines", Refines);
    ("supersedes", Supersedes);
    ("about", About);
    ("items", Items);
    ("judges", Judges);
    ("revises", Revises);
    ("withdraws", Withdraws);
  ]

(* @cites ontology#edge@r1
   The ten core kinds of edge keep their own constructors; every other
   `object-kind-word` is an extension edge kind. *)
let kind_of_string word =
  match List.assoc_opt word core_kinds with
  | Some kind -> Some kind
  | None ->
      if Sinter_identifiers.Content_id.is_object_kind_word word then
        Some (Other word)
      else None

let other word =
  match kind_of_string word with Some (Other _) as kind -> kind | _ -> None

let kind_to_string = function
  | Cites -> "cites"
  | Satisfies -> "satisfies"
  | Verifies -> "verifies"
  | Refines -> "refines"
  | Supersedes -> "supersedes"
  | About -> "about"
  | Items -> "items"
  | Judges -> "judges"
  | Revises -> "revises"
  | Withdraws -> "withdraws"
  | Other word -> word

let to_json { kind; target } =
  Rules.object_of
    [
      ("kind", Rules.string (kind_to_string kind));
      ("to", Content_id.to_json target);
    ]

let compare a b = Sinter_json.compare_canonical (to_json a) (to_json b)
let equal a b = compare a b = 0
