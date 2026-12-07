(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
open Sinter_findings
open Sinter_dataflow

type decision = Approve | Decline of { reason : Sinter_text.Text.t option }

type request = {
  by : Sinter_text.Text.t;
  item : Content_id.t;
  decision : decision;
  with_subject : bool;
  ts : Sinter_text.Text.t option;
}

type error =
  | No_such_item of Content_id.t
  | Invalid_timestamp of Sinter_text.Text.t

type prepared = {
  statement : Object.t;
  revised : Object.t list;
  intent : Store_write_intent.t;
}

let ( let* ) = Result.bind

let item_name item o =
  match Object.view o with
  | Object.Declared_item { name; _ }
    when Content_id.equal (Object.content_id o) item ->
      Some name
  | _ -> None

let built what = function Some x -> x | None -> invalid_arg what

let confirm_item j =
  built "Judgment_write: a canonical form is not a message"
    (Option.bind
       (Result.to_option (Sinter_text.Text.decode (Object.bytes j)))
       (fun text -> Result.to_option (Message.of_text text)))

let checked_ts = function
  | Some ts
    when not
           (Sinter_object_store.Timestamp.is_valid (Sinter_text.Text.encode ts))
    ->
      Error (Invalid_timestamp ts)
  | Some _ | None -> Ok ()

(* @satisfies approval#write-judgments@r1
   The judgment names the person, judges the item, revises exactly the latest
   counting judgments of the item, and carries one confirm item for each
   revised judgment. Each revised judgment judges the item in the tree, so the
   judgment-acceptance rule holds for the judgment. *)
let prepare ~persons ~items ~objects ~base request =
  let* name =
    Option.to_result ~none:(No_such_item request.item)
      (List.find_map (item_name request.item) items)
  in
  let* () = checked_ts request.ts in
  let revised =
    Statements.latest (Statements.evaluate ~persons ~objects ~base) request.item
  in
  let revises = List.map Object.content_id revised in
  let subject = if request.with_subject then Some name else None in
  let statement =
    built "Judgment_write: the members give no judgment"
      (match request.decision with
      | Approve ->
          Object.approval ~by:request.by ~judges:request.item ~revises ?subject
            ?ts:request.ts ()
      | Decline { reason } ->
          Object.decline ~by:request.by ~judges:request.item ~revises ?reason
            ?subject ?ts:request.ts ())
  in
  let intent =
    built "Judgment_write: the judgment gives no intent"
      (Store_write_intent.object_write
         ~confirm:(List.map confirm_item revised)
         statement)
  in
  Ok { statement; revised; intent }

let declared_items = Stream_input.stream "declared-items"
let store_objects = Stream_input.stream "store-objects"

let descriptor =
  Stream_input.descriptor ~name:"write-judgments"
    ~inputs:[ declared_items; store_objects ]
    ~outputs:[ Stream_name.store_write ]

type state = {
  items : (Slot_name.t * Object.t) list;
  objects : (Slot_name.t * Object.t) list;
}

let what = "write-judgments node"

let describe = function
  | No_such_item id ->
      "the tree holds no declared item " ^ Content_id.to_string id
  | Invalid_timestamp ts ->
      "the member \"ts\" is not a valid timestamp: "
      ^ Sinter_text.Text.encode ts

(* @satisfies approval#write-judgments@r1
   The node gives the intent of the judgment to the store-write sink, and to no
   other output.
   @satisfies ontology#write-judgments-only-for-persons@r1
   The intent goes only to the store-write sink, which writes the judgment only
   after the person confirms it outside the standard input, the arguments, and
   the environment, and never in an agent execution. *)
let node ~persons ~tree ~base request =
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor
    let init () = Ok { items = []; objects = [] }

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream declared_items then
        Result.map
          (fun (d : Stream_input.declared) ->
            { state with items = (d.tree, d.object_) :: state.items })
          (Stream_input.declared record)
      else
        Result.map
          (fun o -> { state with objects = o :: state.objects })
          (Stream_input.store_object record)

    let finish state ~emit =
      let in_slot slot list =
        List.filter_map
          (fun (s, o) -> if Slot_name.equal s slot then Some o else None)
          list
      in
      match
        prepare ~persons ~items:(in_slot tree state.items)
          ~objects:(in_slot tree state.objects)
          ~base:(Option.map (fun b -> in_slot b state.objects) base)
          request
      with
      | Ok prepared ->
          emit Stream_name.store_write (Record.store_write prepared.intent);
          Ok ()
      | Error error -> Error (Stream_input.invalid ~what (describe error))
  end in
  Node.transform (module M)
