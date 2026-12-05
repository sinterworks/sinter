(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology

type broken_reason =
  | Not_object_path
  | Not_canonical_object
  | Hash_mismatch
  | Not_store_object
  | Fails_object_kind

type t =
  | Valid of Object.t
  | Newer_form of { path : Sinter_paths.Path.t; version : int }
  | Broken of { path : Sinter_paths.Path.t; reason : broken_reason }

let member key members =
  List.find_map
    (fun (k, value) ->
      if String.equal (Sinter_text.Text.encode k) key then Some value else None)
    members

let stored_kind members =
  match member "kind" members with
  | Some (Sinter_json.String word) -> (
      match Object_kind.of_string (Sinter_text.Text.encode word) with
      | Some kind when Object_kind.is_stored kind -> Some kind
      | _ -> None)
  | _ -> None

(* @satisfies object-store#validate-store-object-files@r1
   The object holds no member `id`, its member `kind` names a kind allowed in
   `.sinter/objects/`, and its member `v` is the integer 1 for a core record
   kind or an integer of at least 1 for an extension record kind. *)
let meets_member_rule members =
  Option.is_none (member "id" members)
  &&
  match (stored_kind members, member "v" members) with
  | Some (Object_kind.Core _), Some (Sinter_json.Integer v) -> v = 1
  | Some (Object_kind.Extension _), Some (Sinter_json.Integer v) -> v >= 1
  | _ -> false

let hash_matches op bytes =
  Object_path.equal (Object_path.of_hash (Sinter_hashes.Hash.compute bytes)) op

let stored_object path bytes =
  match (Object_path.of_path path, Sinter_json.read bytes) with
  | Some op, Some (Sinter_json.Object members as value)
    when hash_matches op bytes && meets_member_rule members ->
      Some value
  | _ -> None

let newer_version bytes =
  match Sinter_json.read_json_text bytes with
  | Some (Sinter_json.Object members) -> (
      match member "v" members with
      | Some (Sinter_json.Integer v) when v > 1 -> Some v
      | _ -> None)
  | _ -> None

(* @satisfies object-store#give-store-objects@r1
   A file is valid when it meets `store-object-file` and its object meets
   `ontology#object-kind`. Otherwise it is of a newer form when its hash
   matches its object path and its decoded JSON object holds an integer `v`
   greater than 1, and broken in every other case. *)
let classify path bytes =
  match Object_path.of_path path with
  | None -> Broken { path; reason = Not_object_path }
  | Some op -> (
      let hash_ok = hash_matches op bytes in
      let invalid reason =
        if hash_ok then
          match newer_version bytes with
          | Some version -> Newer_form { path; version }
          | None -> Broken { path; reason }
        else Broken { path; reason }
      in
      match Sinter_json.read bytes with
      | Some (Sinter_json.Object members as value) -> (
          if not hash_ok then invalid Hash_mismatch
          else if not (meets_member_rule members) then invalid Not_store_object
          else
            match Object.of_json value with
            | Some o -> Valid o
            | None -> invalid Fails_object_kind)
      | _ -> invalid Not_canonical_object)
