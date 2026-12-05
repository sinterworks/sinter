(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Paths = Map.Make (Sinter_paths.Path)

type files = string Paths.t

let empty = Paths.empty

let add files path bytes =
  match Store_layout.area path with
  | Store -> Paths.add path bytes files
  | Local | Outside -> files

(* @satisfies object-store#report-uncommitted-statements@r1
   The notice compares only store files, path by path and byte by byte; with
   no head commit, any store file of the working tree gives the notice. *)
let notice ~head ~work =
  match head with
  | Some head -> not (Paths.equal String.equal head work)
  | None -> not (Paths.is_empty work)
