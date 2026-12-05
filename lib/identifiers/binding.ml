(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Names = Set.Make (String)

type t = Names.t

type error =
  | Malformed_namespace_name of string
  | Repeated_namespace_name of string

(* @satisfies identifiers#validate-bindings@r1
   `make` returns [Ok] only when every element matches `namespace-name`, and
   returns [Error (Malformed_namespace_name _)] when any element does not. As
   `Binding.mli` promises, `make` also returns
   [Error (Repeated_namespace_name _)] when a name appears more than once. *)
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
