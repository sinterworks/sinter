(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_identifiers
open Sinter_ontology
open Sinter_findings
open Sinter_dataflow
module Int_map = Map.Make (Int)

let kind_of id =
  match Stream_input.declared_kind id with
  | Some kind -> kind
  | None -> invalid_arg "Subject_states: the content ID is not a declared item"

let is_approval o =
  match Object.view o with Object.Approval _ -> true | _ -> false

let is_approved = function
  | Approval_state.Approved -> true
  | Approval_state.Declined | Approval_state.Neither -> false

(* @satisfies approval#give-subject-states@r1
   The own approval state of an item that needs approval follows its latest
   counting judgments, and an item that needs no approval is approved
   directly. *)
let own kinds statements id =
  if not (Approval_kinds.needs_approval kinds (kind_of id)) then
    Approval_state.Approved
  else
    let latest = Statements.latest statements id in
    match List.partition is_approval latest with
    | _ :: _, [] -> Approval_state.Approved
    | [], _ :: _ -> Approval_state.Declined
    | _ -> Approval_state.Neither

(* @satisfies approval#give-subject-states@r1
   A design or a specification is approved only when its own state and the
   state of every item that it holds are approved, and declined only when its
   own state is declined. *)
let conjoin kind ~own ~held =
  match (kind, own) with
  | (Kind_word.Design | Kind_word.Spec), Approval_state.Approved ->
      if List.for_all is_approved held then Approval_state.Approved
      else Approval_state.Neither
  | _ -> own

type item = {
  content_id : Content_id.t;
  design : int option;
  specification : int option;
}

let holders select items =
  Array.fold_right
    (fun item (i, map) ->
      ( i - 1,
        match select item with
        | Some h ->
            Int_map.update h
              (fun held -> Some (i :: Option.value held ~default:[]))
              map
        | None -> map ))
    items
    (Array.length items - 1, Int_map.empty)
  |> snd

(* @satisfies approval#give-subject-states@r1
   Each declared item gets its own approval state and its declared-item
   approval state, with specifications conjoined before designs. *)
let compute kinds statements items =
  let kinds_of = Array.map (fun item -> kind_of item.content_id) items in
  let check expected = function
    | None -> ()
    | Some p ->
        if p < 0 || p >= Array.length items || kinds_of.(p) <> expected then
          invalid_arg "Subject_states.compute: the containment is not valid"
  in
  Array.iter
    (fun item ->
      check Kind_word.Design item.design;
      check Kind_word.Spec item.specification)
    items;
  let owns =
    Array.map (fun item -> own kinds statements item.content_id) items
  in
  let states = Array.copy owns in
  let conjoin_all held_by =
    Int_map.iter
      (fun h held ->
        states.(h) <-
          conjoin kinds_of.(h) ~own:owns.(h)
            ~held:(List.map (fun i -> states.(i)) held))
      held_by
  in
  conjoin_all (holders (fun item -> item.specification) items);
  conjoin_all (holders (fun item -> item.design) items);
  Array.mapi (fun i own -> { Approval_state.own; state = states.(i) }) owns

let declared_items = Stream_input.stream "declared-items"
let store_objects = Stream_input.stream "store-objects"
let approval_states = Stream_input.stream "approval-states"
let raw_findings = Stream_input.stream "raw-findings"

let descriptor =
  Stream_input.descriptor ~name:"approval-states"
    ~inputs:[ declared_items; store_objects ]
    ~outputs:[ approval_states; raw_findings ]

type state = {
  declared : Stream_input.declared list;
  objects : (Slot_name.t * Object.t) list;
}

let ( let* ) = Result.bind
let what = "approval-states node"

let position find id =
  match id with
  | None -> Ok None
  | Some id ->
      Option.to_result
        ~none:
          (Stream_input.invalid ~what
             ("no declared item of the tree has the container "
            ^ Content_id.to_string id))
        (Option.map Option.some (find id))

let tree_output kinds ~persons state (slot, base) =
  let in_slot s =
    List.filter_map
      (fun (t, o) -> if Slot_name.equal t s then Some o else None)
      state.objects
  in
  let objects = in_slot slot in
  let statements =
    Statements.evaluate ~persons ~objects ~base:(Option.map in_slot base)
  in
  let declared =
    List.filter
      (fun (d : Stream_input.declared) -> Slot_name.equal d.tree slot)
      state.declared
    |> List.sort Stream_input.subject_order
    |> Array.of_list
  in
  let find = Stream_input.positions declared in
  let* items =
    Array.fold_right
      (fun (d : Stream_input.declared) acc ->
        let* items = acc in
        let* design = position find d.design_id in
        let* specification = position find d.specification_id in
        Ok ({ content_id = d.content_id; design; specification } :: items))
      declared (Ok [])
  in
  let tree = Sinter_text.Text.encode (Slot_name.to_text slot) in
  match
    let states = compute kinds statements (Array.of_list items) in
    List.filter_map
      (fun (i, (d : Stream_input.declared)) ->
        if Option.equal Int.equal (find d.content_id) (Some i) then
          Some
            (Approval_state.Record.to_json
               {
                 Approval_state.Record.tree;
                 content_id = d.content_id;
                 kind = d.kind;
                 name = d.name;
                 own_state = states.(i).Approval_state.own;
                 state = states.(i).Approval_state.state;
               })
        else None)
      (List.mapi (fun i d -> (i, d)) (Array.to_list declared))
  with
  | records ->
      Ok (records, Judgments.check_findings ~tree:slot statements ~objects)
  | exception Invalid_argument detail ->
      Error (Stream_input.invalid ~what detail)

let node kinds ~persons ~trees =
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor
    let init () = Ok { declared = []; objects = [] }

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream declared_items then
        Result.map
          (fun d -> { state with declared = d :: state.declared })
          (Stream_input.declared record)
      else
        Result.map
          (fun o -> { state with objects = o :: state.objects })
          (Stream_input.store_object record)

    let finish state ~emit =
      let* outputs =
        List.fold_right
          (fun tree acc ->
            let* outputs = acc in
            let* output = tree_output kinds ~persons state tree in
            Ok (output :: outputs))
          trees (Ok [])
      in
      List.iter
        (fun (records, findings) ->
          List.iter (fun r -> emit approval_states (Record.json r)) records;
          List.iter (fun f -> emit raw_findings (Record.finding f)) findings)
        outputs;
      Ok ()
  end in
  Node.transform (module M)
