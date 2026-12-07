(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_identifiers
open Sinter_ontology
open Sinter_findings
open Sinter_dataflow
module String_map = Map.Make (String)
module Id_map = Map.Make (Content_id)

type subject = {
  kind : Kind_word.t;
  name : Sinter_text.Text.t;
  own_state : Approval_state.t;
  in_force : bool;
  specification : int option;
  design : int option;
  location : Location.t option;
}

type edge = {
  kind : Citation.kind;
  fits : bool;
  subject : Subject.t;
  cited : int option;
  location : Location.t option;
}

let class_slug word =
  match Class_slug.of_text (Stream_input.text word) with
  | Some slug -> slug
  | None -> invalid_arg "Approval_findings.class_slug: not a class slug"

let message words =
  match Message.of_text (Stream_input.text words) with
  | Ok m -> m
  | Error _ -> invalid_arg "Approval_findings.message: not a message"

let awaiting_class = class_slug "awaiting-approval"
let declined_class = class_slug "declined"
let unapproved_class = class_slug "unapproved-req"

let awaiting_message =
  message "The item needs approval by a person, and no person approved it."

let declined_message = message "A person declined the item."

let unapproved_message =
  message "The edge cites a requirement or schema that is not approved."

let finding ~tree ~class_slug ~message (subject, location) =
  match
    Finding_parts.make ~tree:(Some tree) ~class_slug ~subject ~message ~location
      ~mark:None ~related:[] ~ackable:false
  with
  | Ok finding -> finding
  | Error _ -> invalid_arg "Approval_findings.finding: the parts do not fit"

let subject_text (s : subject) =
  Kind_word.to_string s.kind ^ ":" ^ Sinter_text.Text.encode s.name

let finding_subject text =
  match Subject.of_text (Stream_input.text text) with
  | Ok subject -> subject
  | Error _ -> invalid_arg "Approval_findings: a subject text is not valid"

let is_approved = function
  | Approval_state.Approved -> true
  | Approval_state.Declined | Approval_state.Neither -> false

let is_declined = function
  | Approval_state.Declined -> true
  | Approval_state.Approved | Approval_state.Neither -> false

let is_neither = function
  | Approval_state.Neither -> true
  | Approval_state.Approved | Approval_state.Declined -> false

let is_cited_kind = function
  | Kind_word.Req | Kind_word.Schema -> true
  | Kind_word.Atom | Kind_word.Decision | Kind_word.Design | Kind_word.Spec
  | Kind_word.Term ->
      false

let is_approval_edge = function
  | Citation.Satisfies | Citation.Verifies -> true
  | Citation.Cites | Citation.Refines | Citation.Supersedes -> false

let check_position subjects = function
  | Some p when p < 0 || p >= Array.length subjects ->
      invalid_arg
        "Approval_findings.compute: a position is outside the subjects"
  | Some _ | None -> ()

let check_container (subjects : subject array) kind = function
  | Some p when p < 0 || p >= Array.length subjects || subjects.(p).kind <> kind
    ->
      invalid_arg
        "Approval_findings.compute: a container position names no container of \
         its kind"
  | Some _ | None -> ()

let first_locations subjects =
  Array.fold_right
    (fun s map -> String_map.add (subject_text s) s.location map)
    subjects String_map.empty

let subject_findings ~tree ~class_slug ~message subjects locations qualifies =
  Array.fold_left
    (fun texts s ->
      if qualifies s then String_map.add (subject_text s) () texts else texts)
    String_map.empty subjects
  |> String_map.bindings
  |> List.map (fun (text, ()) ->
      finding ~tree ~class_slug ~message
        (finding_subject text, String_map.find text locations))

let edge_groups qualifies edges =
  List.fold_left
    (fun map (e : edge) ->
      String_map.update
        (Sinter_text.Text.encode (Subject.to_text e.subject))
        (function
          | None -> Some (e.subject, qualifies e, e.location)
          | Some (subject, any, _) -> Some (subject, any || qualifies e, None))
        map)
    String_map.empty edges

(* @satisfies approval#give-approval-findings@r1
   The declined, awaiting-approval, and unapproved-req findings follow the own
   approval states, the needs of the binding, and the in-force items, with one
   finding per subject text or per distinct edge subject. *)
let compute ~tree kinds subjects edges =
  Array.iter
    (fun (s : subject) ->
      check_container subjects Kind_word.Spec s.specification;
      check_container subjects Kind_word.Design s.design)
    subjects;
  List.iter (fun (e : edge) -> check_position subjects e.cited) edges;
  let needs kind = Approval_kinds.needs_approval kinds kind in
  let holder_in_force = function
    | Some p -> subjects.(p).in_force
    | None -> false
  in
  let covered (s : subject) =
    s.in_force || holder_in_force s.specification || holder_in_force s.design
  in
  let locations = first_locations subjects in
  let awaiting =
    subject_findings ~tree ~class_slug:awaiting_class ~message:awaiting_message
      subjects locations (fun s ->
        needs s.kind && covered s && is_neither s.own_state)
  in
  let declined =
    subject_findings ~tree ~class_slug:declined_class ~message:declined_message
      subjects locations (fun s -> covered s && is_declined s.own_state)
  in
  let not_approved (s : subject) =
    needs s.kind && not (is_approved s.own_state)
  in
  let qualifies (e : edge) =
    is_approval_edge e.kind && e.fits
    &&
    match e.cited with
    | None -> false
    | Some c ->
        let cited = subjects.(c) in
        is_cited_kind cited.kind && cited.in_force
        && (not_approved cited
           ||
           match cited.specification with
           | Some p -> not_approved subjects.(p)
           | None -> false)
  in
  let unapproved =
    String_map.bindings (edge_groups qualifies edges)
    |> List.filter_map (fun (_, (subject, any, location)) ->
        if any then
          Some
            (finding ~tree ~class_slug:unapproved_class
               ~message:unapproved_message (subject, location))
        else None)
  in
  awaiting @ declined @ unapproved

let declared_items = Stream_input.stream "declared-items"
let edges_stream = Stream_input.stream "edges"
let approval_states = Stream_input.stream "approval-states"
let retirement = Stream_input.stream "retirement"
let raw_findings = Stream_input.stream "raw-findings"

let descriptor =
  Stream_input.descriptor ~name:"approval-findings"
    ~inputs:[ declared_items; edges_stream; approval_states; retirement ]
    ~outputs:[ raw_findings ]

type state = {
  declared : Stream_input.declared list;
  edges : Stream_input.edge list;
  states : Approval_state.Record.t list;
  retirement : Retirement.Record.t list;
}

let ( let* ) = Result.bind
let what = "approval-findings node"

let tree_findings kinds state slot =
  let in_slot = Stream_input.in_tree slot in
  let declared =
    List.filter
      (fun (d : Stream_input.declared) -> Slot_name.equal d.tree slot)
      state.declared
    |> List.sort Stream_input.subject_order
    |> Array.of_list
  in
  let find = Stream_input.positions declared in
  let own_states =
    List.fold_left
      (fun map (r : Approval_state.Record.t) ->
        if in_slot r.tree then Id_map.add r.content_id r.own_state map else map)
      Id_map.empty state.states
  in
  let in_force =
    List.fold_left
      (fun map -> function
        | Retirement.Record.Item { tree; content_id; in_force; _ }
          when in_slot tree ->
            Id_map.update content_id
              (fun known ->
                Some (in_force || Option.value known ~default:false))
              map
        | Retirement.Record.Item _ | Retirement.Record.Effective_supersedes _ ->
            map)
      Id_map.empty state.retirement
  in
  let missing stream id =
    Stream_input.invalid ~what
      (Printf.sprintf "the stream %s holds no record of the declared item %s"
         stream (Content_id.to_string id))
  in
  let container = function
    | None -> Ok None
    | Some id ->
        Option.to_result
          ~none:(missing "declared-items" id)
          (Option.map Option.some (find id))
  in
  let* subjects =
    Array.fold_right
      (fun (d : Stream_input.declared) acc ->
        let* subjects = acc in
        let* own_state =
          Option.to_result
            ~none:(missing "approval-states" d.content_id)
            (Id_map.find_opt d.content_id own_states)
        in
        let* in_force =
          Option.to_result
            ~none:(missing "retirement" d.content_id)
            (Id_map.find_opt d.content_id in_force)
        in
        let* specification = container d.specification_id in
        let* design = container d.design_id in
        Ok
          ({
             kind = d.kind;
             name = d.name;
             own_state;
             in_force;
             specification;
             design;
             location = Some d.location;
           }
          :: subjects))
      declared (Ok [])
  in
  let edges =
    List.filter_map
      (fun (e : Stream_input.edge) ->
        if Slot_name.equal e.tree slot then
          Some
            {
              kind = e.kind;
              fits = e.fits;
              subject = e.subject;
              cited = Option.bind e.cited_id find;
              location = Some e.location;
            }
        else None)
      state.edges
  in
  match compute ~tree:slot kinds (Array.of_list subjects) edges with
  | findings -> Ok findings
  | exception Invalid_argument detail ->
      Error (Stream_input.invalid ~what detail)

let node kinds ~trees =
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor
    let init () = Ok { declared = []; edges = []; states = []; retirement = [] }

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream declared_items then
        Result.map
          (fun d -> { state with declared = d :: state.declared })
          (Stream_input.declared record)
      else if Stream_name.equal stream edges_stream then
        Result.map
          (fun e -> { state with edges = e :: state.edges })
          (Stream_input.edge record)
      else if Stream_name.equal stream approval_states then
        Result.map
          (fun r -> { state with states = r :: state.states })
          (Stream_input.approval_state record)
      else
        Result.map
          (fun r -> { state with retirement = r :: state.retirement })
          (Stream_input.retirement record)

    let finish state ~emit =
      let* findings =
        List.fold_right
          (fun slot acc ->
            let* findings = acc in
            let* more = tree_findings kinds state slot in
            Ok (more @ findings))
          trees (Ok [])
      in
      List.iter (fun f -> emit raw_findings (Record.finding f)) findings;
      Ok ()
  end in
  Node.transform (module M)
