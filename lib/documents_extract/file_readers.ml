(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_paths

type 'pack reader = Markdown | Pack of 'pack
type 'pack t = ('pack reader * Path_set.valid) list

type error =
  | Invalid_glob of { pair : int; error : Path_set.glob_error }
  | Invalid_path_set of { pair : int; fault : Path_set.fault }

let make pairs =
  let rec go index acc = function
    | [] -> Ok (List.rev acc)
    | (r, members) :: rest -> (
        match Path_set.of_texts members with
        | Error error -> Error (Invalid_glob { pair = index; error })
        | Ok path_set -> (
            match Path_set.validate path_set with
            | Error fault -> Error (Invalid_path_set { pair = index; fault })
            | Ok valid -> go (index + 1) ((r, valid) :: acc) rest))
  in
  go 1 [] pairs

let pairs binding = binding

let is_excluded_path path =
  match Path.segments path with
  | first :: _ :: _ -> String.equal (Text.encode first) ".sinter"
  | _ -> false

(* @satisfies documents#give-read-files@r1
   The reader of a valid path comes from the first pair in binding order whose
   valid path set contains that path. *)
let reader binding path =
  let rec go index = function
    | [] -> None
    | (r, valid) :: rest ->
        if Path_set.mem valid path then Some (index, r) else go (index + 1) rest
  in
  go 1 binding

(* @satisfies documents#give-read-files@r1
   A read file has a reader and does not start with `.sinter/`. *)
let read_file_reader binding path =
  if is_excluded_path path then None else reader binding path
