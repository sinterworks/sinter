(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Path = Sinter_paths.Path
module Slug_form = Sinter_identifiers.Slug_form
module Text_set = Set.Make (Text)
module Path_set = Set.Make (Path)

type t = { pairs : (Text.t * Path.t) list; paths : Path_set.t }

type error =
  | Not_a_target_name of Text.t
  | Not_a_path of Text.t
  | Store_path of Path.t
  | Repeated_target_name of Text.t
  | Repeated_path of Path.t

let empty = { pairs = []; paths = Path_set.empty }

let target_name name =
  let s = Text.encode name in
  Slug_form.is_slug s || Slug_form.is_full_name s

let store_path path =
  let s = Text.encode (Path.to_text path) in
  String.equal s ".sinter" || String.starts_with ~prefix:".sinter/" s

let check_pair (names, binding) (name, file) =
  if not (target_name name) then Error (Not_a_target_name name)
  else
    match Path.of_text file with
    | Error _ -> Error (Not_a_path file)
    | Ok path when store_path path -> Error (Store_path path)
    | Ok path ->
        if Text_set.mem name names then Error (Repeated_target_name name)
        else if Path_set.mem path binding.paths then Error (Repeated_path path)
        else
          Ok
            ( Text_set.add name names,
              {
                pairs = (name, path) :: binding.pairs;
                paths = Path_set.add path binding.paths;
              } )

(* @satisfies vectors#give-vector-files@r1
   The function accepts a binding of vector-files only when every target name
   is a slug or a full name, every file path is a valid path whose path
   segment 1 is not .sinter, and no two pairs share a target name or a file
   path. *)
let make pairs =
  List.fold_left
    (fun acc pair -> Result.bind acc (fun earlier -> check_pair earlier pair))
    (Ok (Text_set.empty, empty))
    pairs
  |> Result.map (fun (_, binding) ->
      {
        binding with
        pairs = List.sort (fun (a, _) (b, _) -> Text.compare a b) binding.pairs;
      })

let pairs binding = binding.pairs
let binds_path binding path = Path_set.mem path binding.paths
