(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type mode = Branch_change | Default_branch
type 'id base = Tree_of of 'id | Empty | Lacking | Invalid_base

type 'id provided =
  | Not_provided
  | Commit of 'id
  | Not_a_commit
  | Not_held
  | Not_an_object_name

let choose mode ~provided ~head ~shallow ~parents ~change_base =
  match (provided, mode, head) with
  | Commit c, _, _ -> Tree_of c
  | Not_held, _, _ -> Lacking
  | (Not_a_commit | Not_an_object_name), _, _ -> Invalid_base
  | Not_provided, _, None -> Lacking
  | Not_provided, Branch_change, Some _ -> (
      match change_base with Some b -> Tree_of b | None -> Lacking)
  | Not_provided, Default_branch, Some _ -> (
      match parents with
      | _ when shallow -> Lacking
      | first :: _ -> Tree_of first
      | [] -> Empty)
