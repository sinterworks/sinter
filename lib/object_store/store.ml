(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
module Paths = Map.Make (Object_path)

type t = Object.t Paths.t

let empty = Paths.empty

let add store o =
  if Object_kind.is_stored (Object.kind o) then
    Paths.add (Object_path.of_object o) o store
  else store

let objects store =
  List.sort
    (fun a b -> Content_id.compare (Object.content_id a) (Object.content_id b))
    (List.map snd (Paths.bindings store))

let find store path = Paths.find_opt path store

let holds_file store path bytes =
  match find store path with
  | Some o -> String.equal (Object.bytes o) bytes
  | None -> false
