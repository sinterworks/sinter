(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let canonical_id kind_word name =
  match kind_word with
  | None -> name
  | Some word -> Kind_word.to_string word ^ ":" ^ name

let part = function None -> "" | Some part_name -> "#" ^ part_name

let named ?slug ?kind_word name =
  let name =
    match slug with
    | Some slug when String.starts_with ~prefix:"#" name -> slug ^ name
    | _ -> name
  in
  canonical_id kind_word name

(* @satisfies identifiers#give-canonical-entries@r1
   The slug goes before an entry name that starts with `#`, the kind word
   that the caller gives replaces any kind word of the target, and the
   revision is omitted. *)
let entry ?slug ?kind_word target =
  match target with
  | Target.Internal { slug = own; part_name; _ } ->
      named ?slug ?kind_word (Option.value own ~default:"" ^ part part_name)
  | Target.External { namespace_name; id; part_name; _ } ->
      named ?slug ?kind_word (namespace_name ^ "/" ^ id ^ part part_name)
