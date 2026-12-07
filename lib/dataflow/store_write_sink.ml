(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings
open Sinter_ontology
module Store_write = Sinter_object_store.Store_write
module Path = Sinter_paths.Path

type target = {
  root : string;
  base : Sinter_object_store.Store.t option;
  persons : Persons.t;
  agent_execution : bool;
  confirm : Message.t list -> bool;
}

type outcome = {
  confirm_items : Message.t list;
  steps : (Path.t * Store_write.step) list;
}

let ( let* ) = Result.bind

let invalid detail =
  Run_fault.Invalid_input { what = "store-write sink"; detail }

let id_text id = Content_id.to_string id
let path_text path = Sinter_text.Text.encode (Path.to_text path)
let names_text names = String.concat "/" names

let refusal_fault = function
  | Store_write.Agent_statement id ->
      invalid ("an agent execution cannot write the statement " ^ id_text id)
  | Invalid_timestamp id ->
      invalid ("the statement " ^ id_text id ^ " has an invalid ts")
  | Void_not_accepted id ->
      invalid ("the void " ^ id_text id ^ " withdraws no accepted record")
  | Delete_not_withdrawn id ->
      invalid ("no counting void withdraws " ^ id_text id)
  | Conflict path -> invalid ("the batch conflicts at " ^ path_text path)
  | Blocked { path; at } ->
      invalid
        ("the entry " ^ names_text at ^ " blocks the change at "
       ^ path_text path)
  | Read_error { names } ->
      Run_fault.Read_error
        { path = None; detail = "the system cannot read " ^ names_text names }
  | Limit { limit; names } -> Run_fault.of_limit limit ~where:(names_text names)
  | Not_stored_kind _ | Not_local_path _ ->
      invalid "the store does not take an operation of the batch"

let local_path slot path =
  let text =
    Sinter_text.Text.concat
      [
        Json_build.text ".sinter/local/";
        Slot_name.to_text slot;
        Json_build.text "/";
        Path.to_text path;
      ]
  in
  Result.get_ok (Path.of_text text)

let op_of = function
  | Store_write_intent.Object_write { object_; _ } ->
      Store_write.Write_object object_
  | Object_delete { id; void } -> Store_write.Delete_object { id; void }
  | Local_write { slot; path; bytes } ->
      Store_write.Write_local { path = local_path slot path; bytes }
  | Local_delete { slot; path } ->
      Store_write.Delete_local (local_path slot path)

let is_statement o =
  match Object.view o with
  | Approval _ | Decline _ | Void _ -> true
  | _ -> false

let needs_person intents =
  List.exists
    (function
      | Store_write_intent.Object_write { object_; confirm } ->
          is_statement object_ || confirm <> []
      | Object_delete _ | Local_write _ | Local_delete _ -> false)
    intents

let confirm_items intents =
  List.sort_uniq Message.compare
    (List.concat_map
       (function
         | Store_write_intent.Object_write { confirm; _ } -> confirm
         | Object_delete _ | Local_write _ | Local_delete _ -> [])
       intents)

module Make (Fs : Sinter_file_read.Store_fs.S) = struct
  module Phases = Store_write.Make (Fs)

  (* @satisfies dataflow#evaluate-store-write-sink@r1
     Checks the slot confinement of each producer, the batch conflicts, the
     agent execution, the timestamps, the voids and withdrawals, and the
     targeted paths on the pre-write state, and asks for a person's
     confirmation after it shows every display item, all before any write or
     deletion; it then writes before it deletes and stops at the first refusal
     of the system. *)
  let evaluate target emissions =
    let* () =
      match
        List.find_opt
          (fun (producer, intent) ->
            not (Confinement.store_write ~producer intent))
          emissions
      with
      | Some (producer, _) ->
          Error
            (invalid
               ("the node "
               ^ Node_name.to_string producer
               ^ " writes outside its own area"))
      | None -> Ok ()
    in
    let intents = List.map snd emissions in
    let ops =
      List.fold_left (fun ops intent -> op_of intent :: ops) [] intents
    in
    let* prepared =
      Result.map_error refusal_fault
        (Phases.prepare ~root:target.root ~base:target.base
           ~persons:target.persons ~agent_execution:target.agent_execution ops)
    in
    let items = confirm_items intents in
    let* () =
      if needs_person intents && not (target.confirm items) then
        Error (invalid "no person confirmed the batch")
      else Ok ()
    in
    let* () =
      Result.map_error
        (fun (f : Store_write.failure) ->
          Run_fault.Store_apply_failed
            {
              path = f.path;
              error = f.error;
              partial_writes_applied = f.applied > 0;
            })
        (Phases.apply prepared)
    in
    Ok { confirm_items = items; steps = Phases.plan prepared }
end
