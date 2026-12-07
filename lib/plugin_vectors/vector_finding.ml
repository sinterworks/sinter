(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings

let text bytes =
  match Text.decode bytes with
  | Ok t -> t
  | Error _ -> invalid_arg "Vector_finding.text: not valid UTF-8"

let ( let* ) = Option.bind

let make ~tree ~class_name ~message subject location =
  let finding =
    let* class_slug = Class_slug.of_text (text class_name) in
    let* message = Result.to_option (Message.of_text (text message)) in
    Result.to_option
      (Finding_parts.make ~tree:(Some tree) ~class_slug ~subject ~message
         ~location ~mark:None ~related:[] ~ackable:false)
  in
  match finding with
  | Some finding -> finding
  | None ->
      invalid_arg
        "Vector_finding.make: not a class name, not a message, or parts that \
         do not fit"

let subject_of_text t =
  match Subject.of_text t with
  | Ok subject -> subject
  | Error _ -> invalid_arg "Vector_finding.subject_of_text: not a subject"

let order a b =
  match
    Class_slug.compare (Finding_parts.class_slug a) (Finding_parts.class_slug b)
  with
  | 0 -> Subject.compare (Finding_parts.subject a) (Finding_parts.subject b)
  | c -> c

let sort findings = List.sort_uniq order findings
