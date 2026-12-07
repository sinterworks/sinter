(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Path = Sinter_paths.Path

type entry = File of string | Directory | Symlink | Not_regular

type lookup =
  | Regular_file of string
  | Absent
  | Symbolic_link
  | Not_a_regular_file
  | Cannot_read of string list

module Key = struct
  type t = string list

  let compare = List.compare String.compare
end

module Entry_map = Map.Make (Key)
module Prefix_set = Set.Make (Key)

type t =
  | Fs of string
  | Logical of { entries : entry Entry_map.t; prefixes : Prefix_set.t }

let of_directory ~root = Fs root
let segments_of_path path = List.map Text.encode (Path.segments path)

let proper_prefixes segments =
  let rec go rev_prefix acc = function
    | [] | [ _ ] -> List.rev acc
    | seg :: rest ->
        let next = seg :: rev_prefix in
        go next (List.rev next :: acc) rest
  in
  go [] [] segments

let of_map pairs =
  let rec insert map = function
    | [] -> Ok map
    | (path, entry) :: rest ->
        let key = segments_of_path path in
        if Entry_map.mem key map then Error "duplicate path in logical pack map"
        else insert (Entry_map.add key entry map) rest
  in
  match insert Entry_map.empty pairs with
  | Error _ as err -> err
  | Ok entries ->
      let check_result =
        Entry_map.fold
          (fun key _ acc ->
            match acc with
            | Error _ -> acc
            | Ok prefixes ->
                List.fold_left
                  (fun acc prefix ->
                    match acc with
                    | Error _ -> acc
                    | Ok prefixes -> (
                        match Entry_map.find_opt prefix entries with
                        | Some (File _ | Symlink | Not_regular) ->
                            Error
                              "non-directory entry is a prefix of another path"
                        | Some Directory | None ->
                            Ok (Prefix_set.add prefix prefixes)))
                  (Ok prefixes) (proper_prefixes key))
          entries (Ok Prefix_set.empty)
      in
      Result.map (fun prefixes -> Logical { entries; prefixes }) check_result

let lookup_logical entries prefixes names =
  let rec check_prefixes = function
    | [] -> (
        match Entry_map.find_opt names entries with
        | Some (File bytes) -> Regular_file bytes
        | Some Symlink -> Symbolic_link
        | Some Directory | Some Not_regular -> Not_a_regular_file
        | None ->
            if Prefix_set.mem names prefixes then Not_a_regular_file else Absent
        )
    | prefix :: rest -> (
        match Entry_map.find_opt prefix entries with
        | Some Symlink -> Symbolic_link
        | Some (File _ | Not_regular) -> Absent
        | Some Directory | None -> check_prefixes rest)
  in
  match names with
  | [] -> Not_a_regular_file
  | _ -> check_prefixes (proper_prefixes names)

(* @satisfies packs#{follow-no-pack-links@r1, read-only-pack-files@r1, keep-packs-unchanged@r1, gain-no-pack-privileges@r1}
   Directory lookups delegate exclusively to [Sinter_file_read.content], which
   resolves segments without following symbolic links, reads only directories
   and regular files without blocking on FIFOs or devices, writes nothing, and
   uses only the process's existing POSIX permissions. *)
let lookup source names =
  match source with
  | Logical { entries; prefixes } -> Ok (lookup_logical entries prefixes names)
  | Fs root -> (
      match Sinter_file_read.content ~root names with
      | Error failure -> Error failure
      | Ok (Ok bytes) -> Ok (Regular_file bytes)
      | Ok (Error Sinter_file_read.No_content_file) -> Ok Absent
      | Ok (Error Sinter_file_read.Content_symbolic_link) -> Ok Symbolic_link
      | Ok (Error Sinter_file_read.Not_regular) -> Ok Not_a_regular_file
      | Ok (Error (Sinter_file_read.Cannot_take parts)) ->
          Ok (Cannot_read parts)
      | Ok (Error Sinter_file_read.Not_entry_names) -> Ok Absent)
