(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type t = Upstream of string | No_upstream | Unspecified

type refspec =
  | Positive of { source : string; destination : string }
  | Negative of string

let stars text = List.length (String.split_on_char '*' text) - 1

let parse value =
  if String.starts_with ~prefix:"^" value then
    let source = String.sub value 1 (String.length value - 1) in
    if String.contains source ':' || stars source > 1 || source = "" then None
    else Some (Negative source)
  else
    let body =
      if String.starts_with ~prefix:"+" value then
        String.sub value 1 (String.length value - 1)
      else value
    in
    let source, destination =
      match String.index_opt body ':' with
      | Some colon ->
          ( String.sub body 0 colon,
            String.sub body (colon + 1) (String.length body - colon - 1) )
      | None -> (body, "")
    in
    let glob = stars source in
    if
      glob > 1
      || String.contains destination ':'
      || (destination <> "" && stars destination <> glob)
    then None
    else Some (Positive { source; destination })

let matched pattern name =
  match String.index_opt pattern '*' with
  | None -> if String.equal pattern name then Some "" else None
  | Some star ->
      let prefix = String.sub pattern 0 star in
      let suffix =
        String.sub pattern (star + 1) (String.length pattern - star - 1)
      in
      let middle =
        String.length name - String.length prefix - String.length suffix
      in
      if
        middle >= 0
        && String.starts_with ~prefix name
        && String.ends_with ~suffix name
      then Some (String.sub name (String.length prefix) middle)
      else None

let replace destination part =
  String.concat part (String.split_on_char '*' destination)

module Names = Set.Make (String)

(* @satisfies changes#give-default-branch-commits@r1
   The fetch refspecs of the remote map the merge ref name as git-fetch
   uses them as a mapping: each positive refspec whose source matches gives
   its destination, a negative refspec that matches removes every mapping,
   and remote `.` gives the merge ref name itself. *)
let map_merge refspecs merge =
  let excluded =
    List.exists
      (function
        | Negative source -> Option.is_some (matched source merge)
        | Positive _ -> false)
      refspecs
  in
  let targets =
    List.fold_left
      (fun found -> function
        | Positive { source; destination } when destination <> "" -> (
            match matched source merge with
            | Some part -> Names.add (replace destination part) found
            | None -> found)
        | Positive _ | Negative _ -> found)
      Names.empty refspecs
  in
  match Names.elements targets with
  | _ when excluded -> No_upstream
  | [] -> No_upstream
  | [ target ] -> Upstream target
  | _ -> Unspecified

let of_settings settings branch =
  let name = Text.encode (Branch_name.to_text branch) in
  let remote = Settings.last settings ("branch." ^ name ^ ".remote") in
  match (remote, Settings.values settings ("branch." ^ name ^ ".merge")) with
  | None, _ | _, [] -> No_upstream
  | Some _, _ :: _ :: _ -> Unspecified
  | Some ".", [ merge ] -> Upstream merge
  | Some remote, [ merge ] ->
      let parsed =
        List.map parse
          (Settings.values settings ("remote." ^ remote ^ ".fetch"))
      in
      if List.exists Option.is_none parsed then Unspecified
      else map_merge (List.filter_map Fun.id parsed) merge
