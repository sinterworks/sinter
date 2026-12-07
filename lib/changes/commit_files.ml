(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_paths

type kind =
  | Tree_entry
  | Regular_file_entry
  | Symbolic_link_entry
  | Submodule_entry

let octal mode =
  String.for_all (function '0' .. '7' -> true | _ -> false) mode

let writes quotient value =
  String.ends_with ~suffix:value quotient
  && String.for_all (Char.equal '0')
       (String.sub quotient 0 (String.length quotient - String.length value))

(* @satisfies changes#give-commit-files@r1
   A mode of one or more of the bytes 0x30 to 0x37 writes a whole number in
   base 8, and its quotient by 4096, which is 8 to the power 4, is written by
   the bytes before the last four; the value that they write, whatever their
   leading zeros, gives the kind of the entry. Every other mode gives a
   submodule entry. *)
let kind mode =
  let quotient = String.sub mode 0 (Int.max 0 (String.length mode - 4)) in
  if not (octal mode) then Submodule_entry
  else if writes quotient "4" then Tree_entry
  else if writes quotient "10" then Regular_file_entry
  else if writes quotient "12" then Symbolic_link_entry
  else Submodule_entry

type 'blob entry =
  | Tree of { name : string; entries : 'blob entry list }
  | Regular_file of { name : string; blob : 'blob }
  | Other of { name : string }

module Counts = Map.Make (String)

let name_of = function
  | Tree { name; _ } | Regular_file { name; _ } | Other { name } -> name

let flatten entries =
  let rec walk found = function
    | [] -> found
    | (prefix, entry) :: pending -> (
        let path = prefix ^ name_of entry in
        match entry with
        | Tree { entries; _ } ->
            walk ((path, None) :: found)
              (List.rev_append
                 (List.rev_map (fun inner -> (path ^ "/", inner)) entries)
                 pending)
        | Regular_file { blob; _ } -> walk ((path, Some blob) :: found) pending
        | Other _ -> walk ((path, None) :: found) pending)
  in
  walk [] (List.map (fun entry -> ("", entry)) entries)

let valid_path bytes =
  match Text.decode bytes with
  | Error _ -> None
  | Ok text -> Result.to_option (Path.of_text text)

(* @satisfies changes#give-commit-files@r1
   Each entry has the byte path of the entries on the way to it, joined by
   the byte `/`. A regular-file entry gives a file only when its byte path is
   the UTF-8 encoding of a valid path and no other entry has that byte path,
   so a symbolic link, a submodule, a non-UTF-8 name, and an empty tree give
   no file, and every other regular-file entry gives its file once. *)
let files entries =
  let flat = flatten entries in
  let counts =
    List.fold_left
      (fun counts (path, _) ->
        Counts.update path
          (fun found -> Some (1 + Option.value ~default:0 found))
          counts)
      Counts.empty flat
  in
  List.sort
    (fun (a, _) (b, _) -> Path.compare a b)
    (List.filter_map
       (fun (bytes, blob) ->
         match (blob, Counts.find_opt bytes counts) with
         | Some blob, Some 1 ->
             Option.map (fun path -> (path, blob)) (valid_path bytes)
         | _ -> None)
       flat)

(* @satisfies changes#give-commit-files@r1
   A lookup gives the file of the valid path from the files of the tree, so
   it gives the blob of that file when the tree holds it and no file when
   the tree holds none. *)
let file entries path =
  List.find_map
    (fun (found, blob) -> if Path.equal found path then Some blob else None)
    (files entries)
