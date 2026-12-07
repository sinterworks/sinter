(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings
module String_map = Map.Make (String)

type source =
  | Declared of { in_force : bool }
  | Example of { parent_in_force : bool }
  | Other

type cited =
  | Cited_declared of { in_force : bool; has_successor : bool }
  | Cited_other

type edge = {
  kind : Citation.kind;
  fits : bool;
  source : source;
  cited : cited;
  path : Sinter_paths.Path.t;
  subject : Subject.t;
  location : Location.t option;
}

type group_state = Ignored | Qualifying of { ackable : bool }

type canonical_group = {
  subject : Subject.t;
  location : Location.t option;
  state : group_state;
}

let text_of_utf8 s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Retired_findings: invalid UTF-8 constant"

let retired_class =
  match Class_slug.of_text (text_of_utf8 "retired") with
  | Some slug -> slug
  | None -> invalid_arg "Retired_findings: invalid class slug"

let retired_message =
  match
    Message.of_text (text_of_utf8 "The edge cites a retired declared item.")
  with
  | Ok msg -> msg
  | Error _ -> invalid_arg "Retired_findings: invalid message"

let is_retired_edge_kind = function
  | Citation.Cites | Citation.Satisfies | Citation.Verifies | Citation.Refines
    ->
      true
  | Citation.Supersedes -> false

let is_cites_kind = function
  | Citation.Cites -> true
  | Citation.Satisfies | Citation.Verifies | Citation.Refines
  | Citation.Supersedes ->
      false

let cited_status = function
  | Cited_declared { in_force = false; has_successor } -> `Retired has_successor
  | Cited_declared { in_force = true; _ } | Cited_other -> `Not_retired

let merge_state prev next =
  match (prev, next) with
  | Ignored, s | s, Ignored -> s
  | Qualifying { ackable = a }, Qualifying { ackable = b } ->
      Qualifying { ackable = a || b }

let add_canonical canonical ~subject ~location state =
  let key = Text.encode (Subject.to_text subject) in
  String_map.update key
    (function
      | None -> Some { subject; location; state }
      | Some prev ->
          Some
            {
              subject = prev.subject;
              location = None;
              state = merge_state prev.state state;
            })
    canonical

let make_finding ~tree (subject, location, ackable) =
  match
    Finding_parts.make ~tree:(Some tree) ~class_slug:retired_class ~subject
      ~message:retired_message ~location ~mark:None ~related:[] ~ackable
  with
  | Ok finding -> finding
  | Error _ -> invalid_arg "Retired_findings: invalid finding parts"

let compare_entry (s1, l1, a1) (s2, l2, a2) =
  match Subject.compare s1 s2 with
  | 0 -> (
      match Option.compare Location.compare l1 l2 with
      | 0 -> Bool.compare a1 a2
      | c -> c)
  | c -> c

(* @satisfies lifecycle#give-retired-findings@r1
   The function evaluates declared, example, and site or test edges to retired
   items outside historical files and groups declared and example sources by
   canonical edge subject. It marks a finding ackable only when the source is a
   declared item and the cited item has no successor. *)
let compute ~tree ~historical_paths edges =
  let canonical, others =
    List.fold_left
      (fun (canonical, others) (e : edge) ->
        let live_file =
          not (Historical_paths.is_historical historical_paths e.path)
        in
        match e.source with
        | Declared { in_force } ->
            let state =
              match cited_status e.cited with
              | `Retired has_successor
                when e.fits
                     && is_retired_edge_kind e.kind
                     && in_force && live_file ->
                  Qualifying { ackable = not has_successor }
              | `Retired _ | `Not_retired -> Ignored
            in
            let canonical =
              add_canonical canonical ~subject:e.subject ~location:e.location
                state
            in
            (canonical, others)
        | Example { parent_in_force } ->
            let state =
              match cited_status e.cited with
              | `Retired _
                when e.fits && is_cites_kind e.kind && parent_in_force
                     && live_file ->
                  Qualifying { ackable = false }
              | `Retired _ | `Not_retired -> Ignored
            in
            let canonical =
              add_canonical canonical ~subject:e.subject ~location:e.location
                state
            in
            (canonical, others)
        | Other -> (
            match cited_status e.cited with
            | `Retired _ when e.fits && is_retired_edge_kind e.kind && live_file
              ->
                (canonical, (e.subject, e.location, false) :: others)
            | `Retired _ | `Not_retired -> (canonical, others)))
      (String_map.empty, []) edges
  in
  let canonical_entries =
    String_map.fold
      (fun _ g acc ->
        match g.state with
        | Qualifying { ackable } -> (g.subject, g.location, ackable) :: acc
        | Ignored -> acc)
      canonical []
  in
  List.sort compare_entry (canonical_entries @ others)
  |> List.map (make_finding ~tree)
