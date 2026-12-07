(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type case = { element : Sinter_xml.element; outer : Sinter_xml.element list }

type t = {
  root : Sinter_xml.element;
  suites : Sinter_xml.element list;
  cases : case list;
}

type work =
  | Suite of Sinter_xml.element * Sinter_xml.element list
  | Case of Sinter_xml.element * Sinter_xml.element list

let named name (e : Sinter_xml.element) = String.equal e.name name

let child_work suite outer_reversed =
  List.filter_map
    (fun (child : Sinter_xml.element) ->
      if named "testsuite" child then
        Some (Suite (child, suite :: outer_reversed))
      else if named "testcase" child then
        Some (Case (child, suite :: outer_reversed))
      else None)
    (Sinter_xml.child_elements suite)

let rec walk stack suites cases =
  match stack with
  | [] -> (List.rev suites, List.rev cases)
  | Suite (suite, outer_reversed) :: rest ->
      walk (child_work suite outer_reversed @ rest) (suite :: suites) cases
  | Case (element, outer_reversed) :: rest ->
      walk rest suites ({ element; outer = List.rev outer_reversed } :: cases)

let start (root : Sinter_xml.element) =
  if named "testsuite" root then Some [ Suite (root, []) ]
  else if named "testsuites" root then
    Some
      (List.filter_map
         (fun child ->
           if named "testsuite" child then Some (Suite (child, [])) else None)
         (Sinter_xml.child_elements root))
  else None

(* @satisfies junit#read-only-report-content@r1
   The function reads the report bytes with an XML reader that refuses every
   document type declaration and opens no external entity, so a report cannot
   make the reader open a file or a network resource. *)
let read bytes =
  match Sinter_xml.read bytes with
  | Error _ -> None
  | Ok root ->
      Option.map
        (fun stack ->
          let suites, cases = walk stack [] [] in
          { root; suites; cases })
        (start root)
