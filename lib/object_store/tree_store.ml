(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Paths = Map.Make (Sinter_paths.Path)
module Entries = Set.Make (String)

type entry_kind =
  | Tree_entry
  | File_entry
  | Symbolic_link_entry
  | Submodule_entry

let entry_kind_of_mode = function
  | "40000" -> Some Tree_entry
  | "100644" | "100664" | "100755" -> Some File_entry
  | "120000" -> Some Symbolic_link_entry
  | "160000" -> Some Submodule_entry
  | _ -> None

type report =
  | Newer_release_required of Sinter_paths.Path.t
  | Broken_store_file of {
      path : Sinter_paths.Path.t;
      reason : Store_file.broken_reason;
    }
  | Disallowed_entry of string

type invalid = {
  failing_files : Store_file.t list;
  disallowed_entries : string list;
  report : report;
}

type failing_file =
  | Newer of Sinter_paths.Path.t * int
  | Broken of Sinter_paths.Path.t * Store_file.broken_reason

type t = {
  store : Store.t;
  failing : failing_file Paths.t;
  entries : Entries.t;
}

let empty =
  { store = Store.empty; failing = Paths.empty; entries = Entries.empty }

let add_file acc path bytes =
  match Store_layout.area path with
  | Store -> (
      match Store_file.classify path bytes with
      | Valid o -> { acc with store = Store.add acc.store o }
      | Newer_form { path; version } ->
          {
            acc with
            failing = Paths.add path (Newer (path, version)) acc.failing;
          }
      | Broken { path; reason } ->
          {
            acc with
            failing = Paths.add path (Broken (path, reason)) acc.failing;
          })
  | Local | Outside -> acc

(* @satisfies object-store#give-store-objects@r1
   A commit whose git tree object holds a non-tree entry at `.sinter` or
   `.sinter/objects`, or a symbolic link or submodule under
   `.sinter/objects/`, gives an invalid object store. *)
let disallowed byte_path kind =
  match kind with
  | Tree_entry -> false
  | File_entry ->
      String.equal byte_path ".sinter"
      || String.equal byte_path ".sinter/objects"
  | Symbolic_link_entry | Submodule_entry ->
      String.equal byte_path ".sinter"
      || String.equal byte_path ".sinter/objects"
      || String.starts_with ~prefix:".sinter/objects/" byte_path

let add_entry acc byte_path kind =
  if disallowed byte_path kind then
    { acc with entries = Entries.add byte_path acc.entries }
  else acc

let newer = function
  | Newer (path, _) -> Some (Newer_release_required path)
  | Broken _ -> None

let broken = function
  | Broken (path, reason) -> Some (Broken_store_file { path; reason })
  | Newer _ -> None

let store_file = function
  | Newer (path, version) -> Store_file.Newer_form { path; version }
  | Broken (path, reason) -> Store_file.Broken { path; reason }

(* @satisfies object-store#give-store-objects@r1
   An invalid object store gives no object and a report that names one
   failing file or entry, and that states that a newer release is required
   only when it names a newer object file. A valid object store gives the
   canonical object of each store file once. *)
let finish acc =
  let failing = List.map snd (Paths.bindings acc.failing) in
  let failing_files = List.map store_file failing in
  let disallowed_entries = Entries.elements acc.entries in
  let first_entry =
    match disallowed_entries with
    | entry :: _ -> Some (Disallowed_entry entry)
    | [] -> None
  in
  match
    List.concat
      [
        List.filter_map newer failing;
        List.filter_map broken failing;
        Option.to_list first_entry;
      ]
  with
  | report :: _ -> Error { failing_files; disallowed_entries; report }
  | [] -> Ok acc.store

let of_files files =
  finish
    (List.fold_left
       (fun acc (path, bytes) -> add_file acc path bytes)
       empty files)
