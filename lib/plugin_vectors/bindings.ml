(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
module Path = Sinter_paths.Path
module Path_set = Set.Make (Path)
module Path_map = Map.Make (Path)

let owned sets binding held =
  List.filter_map
    (fun (name, path) ->
      if Path_set.mem path held then
        Option.map (fun i -> (i, path)) (Name_sets.owner sets name)
      else None)
    (Vector_files.pairs binding)

(* @satisfies vectors#give-vector-files@r1
   The function returns each eligible item whose name the binding maps to a
   path of a file of the tree, once, with that path, in the order of the item
   names. *)
let owners items binding ~paths =
  owned (Name_sets.make items) binding (Path_set.of_list paths)

let no_file =
  "The binding of vector files names a path at which the tree holds no file."

let no_owner =
  "The binding of vector files names no design or specification that can own a \
   vector file."

let not_a_set = "The vector file is not a valid test-vector set."

let invalid ~tree sets held contents (name, path) =
  let holds = Path_set.mem path held in
  let message =
    if not holds then Some no_file
    else if Option.is_none (Name_sets.owner sets name) then Some no_owner
    else
      match Path_map.find_opt path contents with
      | Some Vector_file.Not_a_vector_set -> Some not_a_set
      | Some (Vector_file.Vector_set _) | None -> None
  in
  Option.map
    (fun message ->
      Vector_finding.make ~tree ~class_name:"invalid-vector-file" ~message
        (Subject.of_path path)
        (if holds then Some (Location.whole_file path) else None))
    message

let suffix = ".test-vectors.jsonl"

let under_store path =
  String.starts_with ~prefix:".sinter/" (Text.encode (Path.to_text path))

let orphan ~tree binding path =
  if
    String.ends_with ~suffix (Text.encode (Path.to_text path))
    && (not (under_store path))
    && not (Vector_files.binds_path binding path)
  then
    Some
      (Vector_finding.make ~tree ~class_name:"orphan-vector-file"
         ~message:"No binding of vector files names this test-vector file."
         (Subject.of_path path)
         (Some (Location.whole_file path)))
  else None

(* @satisfies vectors#give-vector-file-findings@r1
   The function gives an invalid-vector-file finding for each pair of the
   binding whose path holds no file, whose target names no eligible item, or
   whose vector file is not a test-vector set, and an orphan-vector-file
   finding for each unbound test-vector file outside the .sinter folder. *)
let findings ~tree items binding ~paths ~files =
  let sets = Name_sets.make items in
  let held = Path_set.of_list paths in
  let contents =
    List.fold_left
      (fun map (file : Vector_file.t) ->
        Path_map.add file.path file.content map)
      Path_map.empty files
  in
  Vector_finding.sort
    (List.filter_map
       (invalid ~tree sets held contents)
       (Vector_files.pairs binding)
    @ List.filter_map (orphan ~tree binding) (Path_set.elements held))
