(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings
open Sinter_dataflow
module Records = Sinter_documents.Stream_records

let stream word =
  match Stream_name.of_string word with
  | Some name -> name
  | None -> invalid_arg "Revisions_node.stream: not a stream name"

let declared_items = stream "declared-items"
let edges = stream "edges"
let raw_findings = stream "raw-findings"

let descriptor =
  match
    Option.bind (Node_name.of_string "revisions") (fun name ->
        Node_descriptor.make ~name ~role:Node_descriptor.Transform
          ~required_inputs:[ declared_items; edges ] ~optional_inputs:[]
          ~outputs:[ raw_findings ])
  with
  | Some descriptor -> descriptor
  | None -> invalid_arg "Revisions_node.descriptor: not a descriptor"

type state = {
  head_items : Records.Declared_item.t list;
  base_items : Records.Declared_item.t list;
  head_edges : Records.Edge.t list;
}

let invalid what detail = Run_fault.Invalid_input { what; detail }

let decode what of_json = function
  | Record.Json value ->
      Result.map_error
        (fun e -> invalid what (Sinter_json.Decode.error_message e))
        (of_json value)
  | Record.Active_streams _ | Record.Read_intent _ | Record.File_content _
  | Record.Canonical_object _ | Record.Finding _ | Record.Report _
  | Record.Store_write _ ->
      Error (invalid what "the record is not a json-value record")

(* @satisfies revisions#give-needs-revision-findings@r1
   @satisfies revisions#give-suspect-findings@r1
   The node gives the findings of both classes of the head tree, against the
   base tree for needs-revision, as finding records onto raw-findings. *)
let node ~head ~base =
  let base_slots = Option.to_list base in
  let in_base slot = List.exists (Slot_name.equal slot) base_slots in
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor
    let init () = Ok { head_items = []; base_items = []; head_edges = [] }

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream declared_items then
        Result.map
          (fun (item : Records.Declared_item.t) ->
            let state =
              if Slot_name.equal item.tree head then
                { state with head_items = item :: state.head_items }
              else state
            in
            if in_base item.tree then
              { state with base_items = item :: state.base_items }
            else state)
          (decode "declared-items record" Records.Declared_item.of_json record)
      else
        Result.map
          (fun (edge : Records.Edge.t) ->
            if Slot_name.equal edge.tree head then
              { state with head_edges = edge :: state.head_edges }
            else state)
          (decode "edges record" Records.Edge.of_json record)

    let finish state ~emit =
      let revisions =
        Revision_findings.needs_revision ~tree:state.head_items
          ~base:state.base_items
      in
      let suspects =
        Revision_findings.suspect ~items:state.head_items
          ~edges:state.head_edges
      in
      List.iter
        (fun f ->
          emit raw_findings
            (Record.finding (Revision_findings.to_finding_parts ~tree:head f)))
        (List.merge Revision_findings.compare revisions suspects);
      Ok ()
  end in
  Node.transform (module M)
