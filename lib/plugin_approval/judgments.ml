(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
open Sinter_object_store
module Id_map = Map.Make (Content_id)
module Id_set = Set.Make (Content_id)

type acceptance = Accepted | Not_accepted

let judges o =
  match Object.view o with
  | Object.Approval { judges; _ } | Object.Decline { judges; _ } -> Some judges
  | _ -> None

(* @satisfies approval#give-judgment-acceptance@r1
   A judgment is accepted exactly when the judgment-acceptance rule holds for
   it in the tree. *)
let acceptance statements e =
  match judges e with
  | None -> invalid_arg "Judgments.acceptance: the object is not a judgment"
  | Some _ ->
      if Statements.judgment_accepted statements e then Accepted
      else Not_accepted

(* @satisfies approval#give-judgment-check-findings@r1
   Each declared item whose latest counting judgments conflict gives one
   statement-conflict finding, and each judgment that the acceptance rule
   rejects gives one unaccepted-statement finding. *)
let check_findings ~tree statements ~objects =
  let judgments, topics =
    List.fold_left
      (fun (judgments, topics) o ->
        match judges o with
        | Some topic ->
            ( Id_map.add (Object.content_id o) o judgments,
              Id_set.add topic topics )
        | None -> (judgments, topics))
      (Id_map.empty, Id_set.empty)
      objects
  in
  let conflicts =
    Id_set.elements (Id_set.filter (Statements.conflict statements) topics)
    |> List.map (Store_checks.statement_conflict ~tree)
  in
  let unaccepted =
    Id_map.bindings
      (Id_map.filter
         (fun _ j -> not (Statements.judgment_accepted statements j))
         judgments)
    |> List.map (fun (_, j) -> Store_checks.unaccepted_statement ~tree j)
  in
  conflicts @ unaccepted
