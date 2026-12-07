(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
open Sinter_findings

let altered_class = Constant.class_slug "altered-store-file"
let withdrawn_class = Constant.class_slug "withdrawn-store-file"
let unaccepted_class = Constant.class_slug "unaccepted-statement"
let conflict_class = Constant.class_slug "statement-conflict"

let altered_message =
  Constant.message
    "The change deletes or alters a store file of the base tree, and no \
     counting void withdraws its object."

let withdrawn_message =
  Constant.message
    "The change adds a store file whose object a counting void withdraws."

let unaccepted_message =
  Constant.message "The statement is not accepted in this tree."

let conflict_message =
  Constant.message
    "The latest statements on this item hold both an approval and a decline."

let finding ~tree ~class_slug ~subject ~message ~location =
  match
    Finding_parts.make ~tree:(Some tree) ~class_slug ~subject ~message ~location
      ~mark:None ~related:[] ~ackable:false
  with
  | Ok finding -> finding
  | Error _ -> invalid_arg "Store_checks.finding: the parts do not fit"

let path_finding ~tree ~class_slug ~message path ~located =
  let path = Object_path.to_path path in
  finding ~tree ~class_slug ~subject:(Subject.of_path path) ~message
    ~location:(if located then Some (Location.whole_file path) else None)

let unaccepted_statement ~tree s =
  finding ~tree ~class_slug:unaccepted_class
    ~subject:(Constant.subject (Content_id.to_string (Object.content_id s)))
    ~message:unaccepted_message
    ~location:
      (Some
         (Location.whole_file (Object_path.to_path (Object_path.of_object s))))

let statement_conflict ~tree item =
  finding ~tree ~class_slug:conflict_class
    ~subject:(Constant.subject (Content_id.to_string item))
    ~message:conflict_message ~location:None

let by_subject a b =
  Subject.compare (Finding_parts.subject a) (Finding_parts.subject b)

let by_class_then_subject a b =
  match
    Class_slug.compare (Finding_parts.class_slug a) (Finding_parts.class_slug b)
  with
  | 0 -> by_subject a b
  | c -> c

(* @satisfies object-store#give-store-check-findings@r1
   Altered store files: each base store file whose path and content the head
   lacks gives one finding, unless the head holds no file at that path and a
   counting void of the head withdraws its object. *)
let altered_store_files ~tree ~statements ~base ~head =
  List.sort by_subject
    (List.filter_map
       (fun o ->
         let path = Object_path.of_object o in
         let in_head = Store.find head path in
         if Store.holds_file head path (Object.bytes o) then None
         else if
           Option.is_none in_head
           && Statements.withdrawn statements (Object.content_id o)
         then None
         else
           Some
             (path_finding ~tree ~class_slug:altered_class
                ~message:altered_message path ~located:(Option.is_some in_head)))
       (Store.objects base))

(* @satisfies object-store#give-store-check-findings@r1
   Withdrawn store files: each head store file whose path and content the base
   lacks and whose object a counting void of the head withdraws gives one
   finding. *)
let withdrawn_store_files ~tree ~statements ~base ~head =
  List.sort by_subject
    (List.filter_map
       (fun o ->
         let path = Object_path.of_object o in
         if
           (not (Store.holds_file base path (Object.bytes o)))
           && Statements.withdrawn statements (Object.content_id o)
         then
           Some
             (path_finding ~tree ~class_slug:withdrawn_class
                ~message:withdrawn_message path ~located:true)
         else None)
       (Store.objects head))

(* @satisfies object-store#give-store-check-findings@r1
   Void acceptance: each `"void"` of the head that its acceptance rule does not
   accept gives one `unaccepted-statement` finding. *)
let void_acceptance ~tree ~statements ~head =
  List.filter_map
    (fun o ->
      match Object.view o with
      | Void _ when not (Statements.void_accepted statements o) ->
          Some (unaccepted_statement ~tree o)
      | _ -> None)
    (Store.objects head)

(* @satisfies object-store#give-store-check-findings@r1
   A check with no base tree runs only void acceptance, so it gives no
   finding of altered or withdrawn store files. *)
let check ~tree ~persons ~base ~head =
  let statements =
    Statements.evaluate ~persons ~objects:(Store.objects head)
      ~base:(Option.map Store.objects base)
  in
  let two_tree =
    match base with
    | Some base ->
        altered_store_files ~tree ~statements ~base ~head
        @ withdrawn_store_files ~tree ~statements ~base ~head
    | None -> []
  in
  List.sort by_class_then_subject
    (two_tree @ void_acceptance ~tree ~statements ~head)
