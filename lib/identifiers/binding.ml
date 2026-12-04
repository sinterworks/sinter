(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Names = Set.Make (String)

type t = Names.t

type error =
  | Malformed_namespace_name of string
  | Repeated_namespace_name of string

(* @satisfies identifiers#validate-bindings@r1
   A binding meets `external-namespaces` when every element matches
   `namespace-name` and no two elements are equal; otherwise `make` returns
   [Error]. *)
let make names =
  let add acc name =
    match acc with
    | Error _ -> acc
    | Ok set ->
        if not (Lexical.is_namespace_name name) then
          Error (Malformed_namespace_name name)
        else if Names.mem name set then Error (Repeated_namespace_name name)
        else Ok (Names.add name set)
  in
  List.fold_left add (Ok Names.empty) names

let empty = Names.empty
let mem binding name = Names.mem name binding
let names binding = Names.elements binding
