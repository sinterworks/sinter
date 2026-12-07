(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings

type cited = Requirement | Schema | Other_kind | No_item

type edge = {
  source : int;
  subject : Subject.t;
  cited : cited;
  location : Location.t option;
}

type ambiguous_test = { subject : Subject.t; location : Location.t option }

let class_slug word =
  match Class_slug.of_text (Code_points.text word) with
  | Some slug -> slug
  | None -> invalid_arg "Evidence_findings.class_slug: not a class slug"

let message words =
  match Message.of_text (Code_points.text words) with
  | Ok m -> m
  | Error _ -> invalid_arg "Evidence_findings.message: not a message"

let never_ran =
  ( class_slug "never-ran",
    message "A test that verifies this item did not run in the test evidence."
  )

let failed =
  ( class_slug "failed",
    message "A test that verifies this item failed in the test evidence." )

let ambiguous_result =
  ( class_slug "ambiguous-result",
    message
      "A test result names this test and also a test with another name, file, \
       or kind." )

let finding ~tree (class_slug, message) subject location =
  match
    Finding_parts.make ~tree:(Some tree) ~class_slug ~subject ~message ~location
      ~mark:None ~related:[] ~ackable:false
  with
  | Ok finding -> finding
  | Error _ -> invalid_arg "Evidence_findings.finding: the parts do not fit"

let edge_class outcomes (e : edge) =
  if e.source < 0 || e.source >= Array.length outcomes then
    invalid_arg "Evidence_findings.compute: the source is not a position"
  else
    match (e.cited, outcomes.(e.source)) with
    | (Requirement | Schema), Some Outcomes.Not_run -> Some never_ran
    | (Requirement | Schema), Some Outcomes.Failed -> Some failed
    | (Requirement | Schema), (Some Outcomes.Passed | None)
    | (Other_kind | No_item), _ ->
        None

let order a b =
  match
    Class_slug.compare (Finding_parts.class_slug a) (Finding_parts.class_slug b)
  with
  | 0 -> Subject.compare (Finding_parts.subject a) (Finding_parts.subject b)
  | c -> c

(* @satisfies junit#give-evidence-findings@r1
   The function gives a never-ran or failed finding for each verifies edge
   from a test to a requirement or a schema whose test did not run or failed,
   and an ambiguous-result finding for each test with an ambiguous result. It
   gives no finding when the tree has no evidence, and it sorts the findings by
   class and then by subject. *)
let compute ~tree ~has_evidence ~outcomes ~edges ~ambiguous =
  let edge_findings =
    List.filter_map
      (fun (e : edge) ->
        Option.map
          (fun kind -> finding ~tree kind e.subject e.location)
          (edge_class outcomes e))
      edges
  in
  let test_findings =
    List.map
      (fun (t : ambiguous_test) ->
        finding ~tree ambiguous_result t.subject t.location)
      ambiguous
  in
  if has_evidence then List.sort_uniq order (edge_findings @ test_findings)
  else []
