(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings
module J = Sinter_json

let key = Code_points.text
let word s = J.string (Code_points.text s)

let integer n =
  match J.integer n with
  | Some value -> value
  | None -> invalid_arg "Outcome_records: the number is not a JSON integer"

let obj members =
  match J.object_ (List.map (fun (k, v) -> (key k, v)) members) with
  | Some value -> value
  | None -> invalid_arg "Outcome_records: two members have the same key"

let evidence ~tree ~imports =
  if imports < 0 then invalid_arg "Outcome_records.evidence: negative count"
  else
    obj
      [
        ("record", word "evidence");
        ("tree", J.string (Slot_name.to_text tree));
        ("has-evidence", J.boolean (imports > 0));
        ("import-count", integer imports);
      ]

let hash (h : Sinter_hashes.Hash.t) = word (h :> string)
let reading bound = word (if bound then "bound" else "unreadable")

let source ids (s : Outcomes.source) =
  obj
    [
      ( "files",
        J.array
          (List.map
             (fun (h, bound) ->
               obj [ ("hash", hash h); ("reading", reading bound) ])
             s.files) );
      ( "narrowing",
        J.array
          (List.map
             (fun (t : Outcomes.triple) ->
               obj
                 [
                   ("report", integer t.report);
                   ("result", integer t.result);
                   ("test-id", J.string ids.(t.test));
                 ])
             s.narrowing) );
      ("outcome", word (Outcomes.outcome_to_string s.outcome));
      ( "results",
        J.array
          (List.map
             (fun (c : Outcomes.contributing) ->
               obj
                 [
                   ("report-number", integer c.report_number);
                   ("report", hash c.report);
                   ("n", integer c.n);
                   ("name", J.string c.name);
                   ("status", word (Status.to_string c.status));
                 ])
             s.results) );
    ]

let test ~tree ~id ~path ~ids evaluation i =
  obj
    [
      ("record", word "test");
      ("tree", J.string (Slot_name.to_text tree));
      ("test-id", J.string id);
      ("path", J.string (Sinter_paths.Path.to_text path));
      ( "outcome",
        word (Outcomes.outcome_to_string (Outcomes.outcome evaluation i)) );
      ("ambiguous", J.boolean (Outcomes.ambiguous evaluation i));
      ( "sources",
        J.array (List.map (source ids) (Outcomes.sources evaluation i)) );
    ]
