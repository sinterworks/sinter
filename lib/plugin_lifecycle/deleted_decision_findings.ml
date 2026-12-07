(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_identifiers
open Sinter_findings
module Text_set = Set.Make (Text)

type item = { kind : Kind_word.t; name : Text.t; in_shared_set : bool }

let text_of_utf8 s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Deleted_decision_findings: invalid UTF-8 constant"

let deleted_decision_class =
  match Class_slug.of_text (text_of_utf8 "deleted-decision") with
  | Some slug -> slug
  | None -> invalid_arg "Deleted_decision_findings: invalid class slug"

let deleted_decision_message =
  match
    Message.of_text
      (text_of_utf8
         "The decision record from the base tree is absent from the shared \
          name set of the tree.")
  with
  | Ok msg -> msg
  | Error _ -> invalid_arg "Deleted_decision_findings: invalid message"

let is_decision = function
  | Kind_word.Decision -> true
  | Kind_word.Atom | Kind_word.Design | Kind_word.Req | Kind_word.Schema
  | Kind_word.Spec | Kind_word.Term ->
      false

let make_finding ~tree name =
  let subject =
    match Subject.of_text name with
    | Ok s -> s
    | Error _ ->
        invalid_arg
          "Deleted_decision_findings.compute: a decision name is not a subject"
  in
  match
    Finding_parts.make ~tree:(Some tree) ~class_slug:deleted_decision_class
      ~subject ~message:deleted_decision_message ~location:None ~mark:None
      ~related:[] ~ackable:false
  with
  | Ok finding -> finding
  | Error _ -> invalid_arg "Deleted_decision_findings: invalid finding parts"

(* @satisfies lifecycle#give-deleted-decision-findings@r1
   The function collects distinct decision names from the base tree, removes
   every name held by any declared item in the shared name set of the target
   tree, and returns one locationless finding per remaining name in code point
   order. *)
let compute ~tree ~base ~tree_items =
  let base_decisions =
    List.fold_left
      (fun set (it : item) ->
        if is_decision it.kind then Text_set.add it.name set else set)
      Text_set.empty base
  in
  let head_shared =
    List.fold_left
      (fun set (it : item) ->
        if it.in_shared_set then Text_set.add it.name set else set)
      Text_set.empty tree_items
  in
  Text_set.diff base_decisions head_shared
  |> Text_set.elements
  |> List.map (make_finding ~tree)
