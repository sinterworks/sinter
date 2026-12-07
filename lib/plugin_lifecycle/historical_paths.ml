(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_paths

type t = Path_set.valid

type error =
  | Invalid_glob of Path_set.glob_error
  | Invalid_path_set of Path_set.fault

let of_path_set set = set

let of_texts members =
  match Path_set.of_texts members with
  | Error e -> Error (Invalid_glob e)
  | Ok set -> (
      match Path_set.validate set with
      | Error fault -> Error (Invalid_path_set fault)
      | Ok valid -> Ok valid)

let empty =
  match of_texts [] with
  | Ok valid -> valid
  | Error _ ->
      invalid_arg "Historical_paths.empty: empty path set failed validation"

let is_under_sinter_dir file =
  match Path.segments file with
  | first :: _ :: _ -> String.equal (Sinter_text.Text.encode first) ".sinter"
  | _ -> false

let is_historical paths file =
  (not (is_under_sinter_dir file)) && Path_set.mem paths file
