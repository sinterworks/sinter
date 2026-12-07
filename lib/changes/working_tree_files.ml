(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_paths
module Tracked = Set.Make (String)

let has_git entries =
  List.exists
    (fun (entry : _ Working_tree.entry) -> entry.name = ".git")
    entries

let excluded_at_root name = name = ".git" || name = ".jj"

let tracked_under tracked path =
  let prefix = path ^ "/" in
  match Seq.uncons (Tracked.to_seq_from prefix tracked) with
  | Some (found, _) -> String.starts_with ~prefix found
  | None -> false

let valid_path bytes =
  match Text.decode bytes with
  | Error _ -> None
  | Ok text -> Result.to_option (Path.of_text text)

let join prefix name = if prefix = "" then name else prefix ^ "/" ^ name

(* @satisfies changes#{give-working-tree-files@r1, follow-no-working-tree-links@r1}
   The walk enters only directories, so it reaches no file through a
   symbolic link. It leaves out the entries `.git` and `.jj` of the root,
   every directory other than the root that holds `.git`, and each ignored
   file that git's index does not hold, and it gives each regular file whose
   byte path is the UTF-8 encoding of a valid path. *)
let paths ~root ~tracked =
  let tracked = Tracked.of_list tracked in
  let rec walk found = function
    | [] -> Ok found
    | (prefix, ignored, list) :: pending -> (
        match list () with
        | Error e -> Error e
        | Ok entries when prefix <> "" && has_git entries -> walk found pending
        | Ok entries ->
            let found, pending =
              List.fold_left
                (fun (found, pending) (entry : _ Working_tree.entry) ->
                  let path = join prefix entry.name in
                  let ignored = ignored || entry.ignored in
                  if prefix = "" && excluded_at_root entry.name then
                    (found, pending)
                  else
                    match entry.node with
                    | Working_tree.Directory list
                      when (not ignored) || tracked_under tracked path ->
                        (found, (path, ignored, list) :: pending)
                    | Working_tree.Regular_file _
                      when Tracked.mem path tracked || not ignored -> (
                        match valid_path path with
                        | Some valid -> (valid :: found, pending)
                        | None -> (found, pending))
                    | Working_tree.Directory _ | Working_tree.Regular_file _
                    | Working_tree.Symbolic_link _ | Working_tree.Other_kind ->
                        (found, pending))
                (found, pending) entries
            in
            walk found pending)
  in
  match root with
  | Working_tree.Directory list ->
      Result.map (List.sort Path.compare) (walk [] [ ("", false, list) ])
  | Working_tree.Regular_file _ | Working_tree.Symbolic_link _
  | Working_tree.Other_kind ->
      Ok []

(* @satisfies changes#{give-working-tree-files@r1, follow-no-working-tree-links@r1}
   A lookup follows the path segments through directories only and applies
   the same three conditions as the walk, so it gives the file at the valid
   path when the tree holds it and no file when the tree holds none. *)
let find ~root ~tracked path =
  let tracked = Tracked.of_list tracked in
  let bytes = Text.encode (Path.to_text path) in
  let rec down prefix ignored node = function
    | [] -> Ok None
    | name :: rest -> (
        match node with
        | Working_tree.Directory _ when prefix = "" && excluded_at_root name ->
            Ok None
        | Working_tree.Directory list -> (
            match list () with
            | Error e -> Error e
            | Ok entries when prefix <> "" && has_git entries -> Ok None
            | Ok entries -> (
                match
                  List.find_opt
                    (fun (entry : _ Working_tree.entry) -> entry.name = name)
                    entries
                with
                | None -> Ok None
                | Some entry -> (
                    let ignored = ignored || entry.ignored in
                    let here = join prefix name in
                    match (entry.node, rest) with
                    | Working_tree.Regular_file { content; _ }, []
                      when Tracked.mem bytes tracked || not ignored ->
                        Result.map Option.some (content ())
                    | Working_tree.Directory _, _ :: _
                      when (not ignored) || Tracked.mem bytes tracked ->
                        down here ignored entry.node rest
                    | _ -> Ok None)))
        | Working_tree.Regular_file _ | Working_tree.Symbolic_link _
        | Working_tree.Other_kind ->
            Ok None)
  in
  down "" false root (String.split_on_char '/' bytes)
