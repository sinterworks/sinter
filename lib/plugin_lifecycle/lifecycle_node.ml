(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings
open Sinter_dataflow
module Id_map = Map.Make (Content_id)

let declared_items_stream = Stream_input.stream "declared-items"
let edges_stream = Stream_input.stream "edges"
let retirement_stream = Stream_input.stream "retirement"
let raw_findings_stream = Stream_input.stream "raw-findings"

let descriptor =
  Stream_input.descriptor ~name:"lifecycle"
    ~inputs:[ declared_items_stream; edges_stream; retirement_stream ]
    ~outputs:[ raw_findings_stream ]

let what = "lifecycle node"
let ( let* ) = Result.bind

type retirement_item = {
  name : Text.t;
  state : Approval_state.t;
  in_force : bool;
}

type state = {
  head_declared : Stream_input.declared list;
  base_declared : Stream_input.declared list;
  head_edges : Stream_input.edge list;
  head_retirement : Retirement.Record.t list;
}

let retirement_item_compatible (a : retirement_item) (b : retirement_item) =
  Text.equal a.name b.name && a.state = b.state

let collect_retirement records =
  List.fold_left
    (fun acc record ->
      let* items, supersedes = acc in
      match record with
      | Retirement.Record.Item { content_id; name; state; in_force; _ } -> (
          let entry = { name; state; in_force } in
          match Id_map.find_opt content_id items with
          | None -> Ok (Id_map.add content_id entry items, supersedes)
          | Some existing ->
              if retirement_item_compatible existing entry then
                let merged =
                  { existing with in_force = existing.in_force || in_force }
                in
                Ok (Id_map.add content_id merged items, supersedes)
              else
                Error
                  (Stream_input.invalid ~what
                     (Printf.sprintf
                        "conflicting retirement item records for %s"
                        (Content_id.to_string content_id))))
      | Retirement.Record.Effective_supersedes { source_id; cited_id; _ } ->
          Ok (items, (source_id, cited_id) :: supersedes))
    (Ok (Id_map.empty, []))
    records

let missing_record stream id =
  Stream_input.invalid ~what
    (Printf.sprintf "the stream %s holds no record of the declared item %s"
       stream (Content_id.to_string id))

let index_retirement retirement_items effective_supersedes =
  let bindings = Id_map.bindings retirement_items in
  let in_force =
    Array.of_list
      (List.map (fun (_, (item : retirement_item)) -> item.in_force) bindings)
  in
  let ret_by_id, _ =
    List.fold_left
      (fun (map, i) (cid, item) -> (Id_map.add cid (item, i) map, i + 1))
      (Id_map.empty, 0) bindings
  in
  let* succ_edges =
    List.fold_left
      (fun acc (source_id, cited_id) ->
        let* edges = acc in
        let* _, source =
          Option.to_result
            ~none:(missing_record "retirement" source_id)
            (Id_map.find_opt source_id ret_by_id)
        in
        let* _, cited =
          Option.to_result
            ~none:(missing_record "retirement" cited_id)
            (Id_map.find_opt cited_id ret_by_id)
        in
        Ok ({ Successors.source; cited; effective = true } :: edges))
      (Ok []) effective_supersedes
  in
  Ok (ret_by_id, Successors.compute ~in_force ~edges:succ_edges)

type declared_entry = { indices : int list; in_force : bool; ret_idx : int }

let validate_and_index_declared ~historical_paths ret_by_id sorted_head =
  let* live_in_force_file_by_id, entries_by_id, _ =
    Array.fold_left
      (fun acc (d : Stream_input.declared) ->
        let* live_map, entry_map, i = acc in
        let* ret, ret_idx =
          Option.to_result
            ~none:(missing_record "retirement" d.content_id)
            (Id_map.find_opt d.content_id ret_by_id)
        in
        if not (Text.equal ret.name d.name) then
          Error
            (Stream_input.invalid ~what
               (Printf.sprintf
                  "the retirement item name disagrees with declared-items for \
                   %s"
                  (Content_id.to_string d.content_id)))
        else
          let live_map =
            if
              ret.in_force
              && not (Historical_paths.is_historical historical_paths d.file)
            then Id_map.add d.content_id d.file live_map
            else live_map
          in
          let entry_map =
            Id_map.update d.content_id
              (function
                | None ->
                    Some { indices = [ i ]; in_force = ret.in_force; ret_idx }
                | Some prev -> Some { prev with indices = i :: prev.indices })
              entry_map
          in
          Ok (live_map, entry_map, i + 1))
      (Ok (Id_map.empty, Id_map.empty, 0))
      sorted_head
  in
  let* () =
    Id_map.fold
      (fun cid _ acc ->
        let* () = acc in
        if Id_map.mem cid entries_by_id then Ok ()
        else Error (missing_record "declared-items" cid))
      ret_by_id (Ok ())
  in
  Ok (live_in_force_file_by_id, entries_by_id)

let prepare_edges ~succ_graph ~live_in_force_file_by_id ~entries_by_id edges =
  let require_declared id =
    Option.to_result
      ~none:(missing_record "declared-items" id)
      (Id_map.find_opt id entries_by_id)
  in
  let* retired_rev, cycle_rev, _ =
    List.fold_left
      (fun acc (e : Stream_input.edge) ->
        let* retired_acc, cycle_acc, succ_cache = acc in
        let* cited_indices_opt, retired_cited, succ_cache =
          match e.cited with
          | Stream_input.Cited_declared cited_id ->
              let* cited_entry = require_declared cited_id in
              let has_successor, succ_cache =
                match Id_map.find_opt cited_id succ_cache with
                | Some cached -> (cached, succ_cache)
                | None ->
                    let computed =
                      Successors.has_successor succ_graph cited_entry.ret_idx
                    in
                    (computed, Id_map.add cited_id computed succ_cache)
              in
              Ok
                ( Some cited_entry.indices,
                  Retired_findings.Cited_declared
                    { in_force = cited_entry.in_force; has_successor },
                  succ_cache )
          | Stream_input.Cited_other ->
              Ok (None, Retired_findings.Cited_other, succ_cache)
        in
        match e.source with
        | Stream_input.Source_declared src_id ->
            let* src_entry = require_declared src_id in
            let live_in_force, source_path =
              match Id_map.find_opt src_id live_in_force_file_by_id with
              | Some live_path -> (true, live_path)
              | None -> (false, e.file)
            in
            let retired_edge : Retired_findings.edge =
              {
                kind = e.kind;
                fits = e.fits;
                source = Retired_findings.Declared { in_force = live_in_force };
                cited = retired_cited;
                path = source_path;
                subject = e.subject;
                location = Some e.location;
              }
            in
            let cycle_acc =
              match cited_indices_opt with
              | None -> cycle_acc
              | Some cited_indices ->
                  List.fold_left
                    (fun acc src_idx ->
                      List.fold_left
                        (fun acc cited_idx ->
                          {
                            Cycle_findings.kind = e.kind;
                            fits = e.fits;
                            source = src_idx;
                            cited = cited_idx;
                          }
                          :: acc)
                        acc cited_indices)
                    cycle_acc src_entry.indices
            in
            Ok (retired_edge :: retired_acc, cycle_acc, succ_cache)
        | Stream_input.Source_example { parent_id } ->
            let* _ = require_declared parent_id in
            let parent_live_in_force, parent_path =
              match Id_map.find_opt parent_id live_in_force_file_by_id with
              | Some live_path -> (true, live_path)
              | None -> (false, e.file)
            in
            let retired_edge : Retired_findings.edge =
              {
                kind = e.kind;
                fits = e.fits;
                source =
                  Retired_findings.Example
                    { parent_in_force = parent_live_in_force };
                cited = retired_cited;
                path = parent_path;
                subject = e.subject;
                location = Some e.location;
              }
            in
            Ok (retired_edge :: retired_acc, cycle_acc, succ_cache)
        | Stream_input.Source_other ->
            let retired_edge : Retired_findings.edge =
              {
                kind = e.kind;
                fits = e.fits;
                source = Retired_findings.Other;
                cited = retired_cited;
                path = e.file;
                subject = e.subject;
                location = Some e.location;
              }
            in
            Ok (retired_edge :: retired_acc, cycle_acc, succ_cache)
        | Stream_input.Source_none -> Ok (retired_acc, cycle_acc, succ_cache))
      (Ok ([], [], Id_map.empty))
      edges
  in
  Ok (List.rev retired_rev, List.rev cycle_rev)

let to_deleted_decision_item (d : Stream_input.declared) :
    Deleted_decision_findings.item =
  { kind = d.kind; name = d.name; in_shared_set = d.in_shared_set }

let compute_findings ~historical_paths ~head ~base state =
  let* retirement_items, effective_supersedes =
    collect_retirement state.head_retirement
  in
  let* ret_by_id, succ_graph =
    index_retirement retirement_items effective_supersedes
  in
  let sorted_head =
    List.sort Stream_input.compare_declared state.head_declared |> Array.of_list
  in
  let* live_in_force_file_by_id, entries_by_id =
    validate_and_index_declared ~historical_paths ret_by_id sorted_head
  in
  let* retired_edges, cycle_edges =
    prepare_edges ~succ_graph ~live_in_force_file_by_id ~entries_by_id
      state.head_edges
  in
  let cycle_items =
    Array.map
      (fun (d : Stream_input.declared) : Cycle_findings.item ->
        { name = d.name; path = d.file; location = Some d.location })
      sorted_head
  in
  let cycle_findings =
    Cycle_findings.compute ~tree:head ~historical_paths cycle_items cycle_edges
  in
  let deleted_findings =
    match base with
    | None -> []
    | Some _ ->
        Deleted_decision_findings.compute ~tree:head
          ~base:(List.map to_deleted_decision_item state.base_declared)
          ~tree_items:(List.map to_deleted_decision_item state.head_declared)
  in
  let retired_findings =
    Retired_findings.compute ~tree:head ~historical_paths retired_edges
  in
  Ok (cycle_findings @ deleted_findings @ retired_findings)

(* @satisfies lifecycle#give-retired-findings@r1
   @satisfies lifecycle#give-cycle-findings@r1
   @satisfies lifecycle#give-deleted-decision-findings@r1
   The lifecycle transform node decodes declared-items, edges, and retirement
   streams strictly and emits cycle, deleted-decision, and retired findings
   onto raw-findings in deterministic order after all validation succeeds. *)
let node ~historical_paths ~head ~base =
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor

    let init () =
      Ok
        {
          head_declared = [];
          base_declared = [];
          head_edges = [];
          head_retirement = [];
        }

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream declared_items_stream then
        let* d = Stream_input.declared record in
        let head_declared =
          if Slot_name.equal d.tree head then d :: state.head_declared
          else state.head_declared
        in
        let base_declared =
          match base with
          | Some b when Slot_name.equal d.tree b -> d :: state.base_declared
          | Some _ | None -> state.base_declared
        in
        Ok { state with head_declared; base_declared }
      else if Stream_name.equal stream edges_stream then
        let* e = Stream_input.edge record in
        if Slot_name.equal e.tree head then
          Ok { state with head_edges = e :: state.head_edges }
        else Ok state
      else if Stream_name.equal stream retirement_stream then
        let* r = Stream_input.retirement record in
        let record_tree =
          match r with
          | Retirement.Record.Item { tree; _ }
          | Retirement.Record.Effective_supersedes { tree; _ } ->
              tree
        in
        if Stream_input.in_tree head record_tree then
          Ok { state with head_retirement = r :: state.head_retirement }
        else Ok state
      else Error (Stream_input.invalid ~what "unexpected input stream")

    let finish state ~emit =
      let* findings = compute_findings ~historical_paths ~head ~base state in
      List.iter (fun f -> emit raw_findings_stream (Record.finding f)) findings;
      Ok ()
  end in
  Node.transform (module M)
