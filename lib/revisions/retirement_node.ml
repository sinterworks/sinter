(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_ontology
open Sinter_dataflow
module Records = Sinter_documents.Stream_records
module Id_map = Map.Make (Content_id)
module Slot_set = Set.Make (Slot_name)

type error =
  | Missing_state of Content_id.t
  | Conflicting_states of Content_id.t
  | Unknown_container of Content_id.t
  | Invalid_containment

let ( let* ) = Result.bind
let state_word = Approval_state.to_string

let state_map records =
  List.fold_left
    (fun acc (r : Approval_state.Record.t) ->
      let* map = acc in
      match Id_map.find_opt r.content_id map with
      | Some state
        when not (String.equal (state_word state) (state_word r.state)) ->
          Error (Conflicting_states r.content_id)
      | Some _ | None -> Ok (Id_map.add r.content_id r.state map))
    (Ok Id_map.empty) records

let positions_of items =
  Array.to_list items
  |> List.mapi (fun i (item : Records.Declared_item.t) -> (i, item))
  |> List.fold_left
       (fun map (i, (item : Records.Declared_item.t)) ->
         Id_map.add_to_list item.content_id i map)
       Id_map.empty

let compute ~tree items edges ~states =
  let items = Array.of_list items in
  let positions = positions_of items in
  let all id = Option.value (Id_map.find_opt id positions) ~default:[] in
  let container = function
    | None -> Ok None
    | Some (_, id) -> (
        match all id with
        | p :: _ -> Ok (Some p)
        | [] -> Error (Unknown_container id))
  in
  let* tree_items =
    Array.fold_right
      (fun (item : Records.Declared_item.t) acc ->
        let* rest = acc in
        let* design = container item.design in
        let* specification = container item.specification in
        Ok ({ Tree_items.object_ = item.object_; design; specification } :: rest))
      items (Ok [])
  in
  let* tree_items =
    Option.to_result ~none:Invalid_containment (Tree_items.make tree_items)
  in
  let* item_states =
    match states with
    | None -> Ok (Array.map (fun _ -> Approval_state.Approved) items)
    | Some records ->
        let* map = state_map records in
        Array.fold_right
          (fun (item : Records.Declared_item.t) acc ->
            let* rest = acc in
            match Id_map.find_opt item.content_id map with
            | Some state -> Ok (state :: rest)
            | None -> Error (Missing_state item.content_id))
          items (Ok [])
        |> Result.map Array.of_list
  in
  let supersedes =
    List.concat_map
      (fun (e : Records.Edge.t) ->
        match (e.kind, e.source, e.cited) with
        | ( Citation.Supersedes,
            Records.Edge.Declared source,
            Records.Edge.Cited_declared { id; _ } ) ->
            List.concat_map
              (fun s -> List.map (fun c -> (s, c)) (all id))
              (all source)
        | _ -> [])
      edges
  in
  let approved i =
    match item_states.(i) with
    | Approval_state.Approved -> true
    | Approval_state.Declined | Approval_state.Neither -> false
  in
  let retirement = Retirement.compute tree_items ~approved ~supersedes in
  let slot = Text.encode (Slot_name.to_text tree) in
  let item_records =
    Array.to_list
      (Array.mapi
         (fun i (item : Records.Declared_item.t) ->
           let status = Retirement.status retirement i in
           Retirement.Record.Item
             {
               tree = slot;
               content_id = item.content_id;
               kind = item.kind;
               name = item.name;
               state = item_states.(i);
               deprecated = status.deprecated_effective;
               in_force = status.in_force;
             })
         items)
  in
  let edge_records =
    List.map
      (fun (s, c) ->
        let (source : Records.Declared_item.t) = items.(s)
        and (cited : Records.Declared_item.t) = items.(c) in
        Retirement.Record.Effective_supersedes
          {
            tree = slot;
            source_id = source.content_id;
            cited_id = cited.content_id;
          })
      (Retirement.effective retirement)
  in
  Ok
    (List.map
       (fun r -> (Retirement.Record.to_json r, r))
       (item_records @ edge_records)
    |> List.sort_uniq (fun (a, _) (b, _) -> Sinter_json.compare_canonical a b)
    |> List.map snd)

let stream word =
  match Stream_name.of_string word with
  | Some name -> name
  | None -> invalid_arg "Retirement_node.stream: not a stream name"

let declared_items = stream "declared-items"
let edges_stream = stream "edges"
let approval_states = stream "approval-states"
let retirement = stream "retirement"

let descriptor =
  match
    Option.bind (Node_name.of_string "compute-retirement") (fun name ->
        Node_descriptor.make ~name ~role:Node_descriptor.Transform
          ~required_inputs:
            [ Stream_name.active_streams; declared_items; edges_stream ]
          ~optional_inputs:[ approval_states ] ~outputs:[ retirement ])
  with
  | Some descriptor -> descriptor
  | None -> invalid_arg "Retirement_node.descriptor: not a descriptor"

type state = {
  active : Stream_name.t list option;
  items : Records.Declared_item.t list;
  edges : Records.Edge.t list;
  states : Approval_state.Record.t list;
}

let invalid what detail = Run_fault.Invalid_input { what; detail }
let not_json what = Error (invalid what "the record is not a json-value record")

let decode what of_json = function
  | Record.Json value -> of_json value
  | Record.Active_streams _ | Record.Read_intent _ | Record.File_content _
  | Record.Canonical_object _ | Record.Finding _ | Record.Report _
  | Record.Store_write _ ->
      not_json what

let error_detail = function
  | Missing_state id ->
      "the stream approval-states holds no record of the declared item "
      ^ Content_id.to_string id
  | Conflicting_states id ->
      "the stream approval-states holds two different states of the declared \
       item " ^ Content_id.to_string id
  | Unknown_container id ->
      "the stream declared-items holds no record of the container "
      ^ Content_id.to_string id
  | Invalid_containment -> "the containment of the declared items is not valid"

let what = "compute-retirement node"

let node ~trees =
  let slots = Slot_set.of_list trees in
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor
    let init () = Ok { active = None; items = []; edges = []; states = [] }

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream Stream_name.active_streams then
        match record with
        | Record.Active_streams names -> Ok { state with active = Some names }
        | Record.Read_intent _ | Record.File_content _
        | Record.Canonical_object _ | Record.Finding _ | Record.Report _
        | Record.Store_write _ | Record.Json _ ->
            Error
              (invalid "active-streams record"
                 "the record is not an active-streams record")
      else if Stream_name.equal stream declared_items then
        Result.map
          (fun (item : Records.Declared_item.t) ->
            if Slot_set.mem item.tree slots then
              { state with items = item :: state.items }
            else state)
          (decode "declared-items record"
             (fun v ->
               Result.map_error
                 (fun e ->
                   invalid "declared-items record"
                     (Sinter_json.Decode.error_message e))
                 (Records.Declared_item.of_json v))
             record)
      else if Stream_name.equal stream edges_stream then
        Result.map
          (fun (edge : Records.Edge.t) ->
            if Slot_set.mem edge.tree slots then
              { state with edges = edge :: state.edges }
            else state)
          (decode "edges record"
             (fun v ->
               Result.map_error
                 (fun e ->
                   invalid "edges record" (Sinter_json.Decode.error_message e))
                 (Records.Edge.of_json v))
             record)
      else
        Result.map
          (fun (r : Approval_state.Record.t) ->
            if
              Slot_set.exists
                (fun s ->
                  String.equal r.tree (Text.encode (Slot_name.to_text s)))
                slots
            then { state with states = r :: state.states }
            else state)
          (decode "approval-states record"
             (fun v ->
               Option.to_result
                 ~none:
                   (invalid "approval-states record"
                      "the record is not an approval-states record")
                 (Approval_state.Record.of_json v))
             record)

    let slot_records state ~approval slot =
      let in_slot = Slot_name.equal slot in
      let slot_text = Text.encode (Slot_name.to_text slot) in
      let items =
        List.filter
          (fun (i : Records.Declared_item.t) -> in_slot i.tree)
          state.items
      and edges =
        List.filter (fun (e : Records.Edge.t) -> in_slot e.tree) state.edges
      and states =
        if approval then
          Some
            (List.filter
               (fun (r : Approval_state.Record.t) ->
                 String.equal r.tree slot_text)
               state.states)
        else None
      in
      Result.map_error
        (fun e -> invalid what (error_detail e))
        (compute ~tree:slot items edges ~states)

    let finish state ~emit =
      let* active =
        Option.to_result
          ~none:(invalid what "no active-streams record arrived")
          state.active
      in
      let approval = List.exists (Stream_name.equal approval_states) active in
      let* records =
        Slot_set.fold
          (fun slot acc ->
            let* records = acc in
            let* more = slot_records state ~approval slot in
            Ok (records @ more))
          slots (Ok [])
      in
      List.iter
        (fun r -> emit retirement (Record.json (Retirement.Record.to_json r)))
        records;
      Ok ()
  end in
  Node.transform (module M)
