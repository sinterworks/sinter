(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module String_map = Map.Make (String)

type t = Runner_data.t String_map.t

type error =
  | Not_a_table
  | Bad_name of string
  | Bad_profile of { profile : string; error : Runner_data.error }

let add map (key, value) =
  Result.bind map (fun map ->
      let profile = Sinter_text.Text.encode key in
      if Option.is_some (Sinter_findings.Slot_name.of_text key) then
        match Runner_data.of_json value with
        | Ok data -> Ok (String_map.add profile data map)
        | Error error -> Error (Bad_profile { profile; error })
      else Error (Bad_name profile))

(* @satisfies junit#read-report-file@r1
   The function accepts a table whose keys are segments and whose values are
   valid runner data, so that each report entry of an import names the runner
   data with which the node reads its report file. *)
let of_json = function
  | Sinter_json.Object members ->
      List.fold_left add (Ok String_map.empty) members
  | Sinter_json.String _ | Sinter_json.Integer _ | Sinter_json.Boolean _
  | Sinter_json.Array _ ->
      Error Not_a_table

let find profiles name = String_map.find_opt name profiles
let names profiles = List.map fst (String_map.bindings profiles)
