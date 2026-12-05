(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings

type t = Finding_set.t

let empty = Finding_set.empty

let fault detail =
  Error (Run_fault.Invalid_input { what = "finding sink"; detail })

(* @satisfies dataflow#evaluate-finding-sink@r1
   Checks the class namespace of each emission of an extension node, collapses
   equal findings, and refuses two different findings of one finding ID and
   one tree, or of one finding ID and no tree. *)
let add sink ~producer finding =
  if not (Confinement.finding ~producer finding) then
    fault
      ("the extension node "
      ^ Node_name.to_string producer
      ^ " emits a finding of a class outside its namespace")
  else
    match Finding_set.add finding sink with
    | Ok sink -> Ok sink
    | Error (Conflict other) ->
        fault
          ("two findings disagree for "
          ^ Sinter_text.Text.encode
              (Finding_id.to_text (Finding_parts.id other)))

let findings sink =
  List.sort
    (fun a b ->
      Sinter_json.compare_canonical (Finding_parts.to_json a)
        (Finding_parts.to_json b))
    (Finding_set.elements sink)
