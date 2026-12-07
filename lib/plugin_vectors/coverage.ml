(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings
module Path_set = Set.Make (Sinter_paths.Path)
module Int_map = Map.Make (Int)
module Kind_word = Sinter_identifiers.Kind_word

type outcome = Passed | Failed | Not_run
type verifies = { source : int; cited : int; fits : bool }

let check_position length i =
  if i < 0 || i >= length then
    invalid_arg "Coverage.findings: the integer is not a position"

let pinned items pins =
  List.fold_left
    (fun map (pin : Form_pins.pin) ->
      match pin.resolved with
      | Some q ->
          check_position (Array.length items) q;
          let item : Item.t = items.(q) in
          if item.kind = Kind_word.Schema && item.in_force then
            Int_map.update q
              (fun set ->
                Some
                  (Path_set.add pin.path
                     (Option.value ~default:Path_set.empty set)))
              map
          else map
      | None -> map)
    Int_map.empty pins

let fitting_sources ~outcomes edges =
  List.fold_left
    (fun map e ->
      if e.fits then
        Int_map.update e.cited
          (fun sources ->
            Some (outcomes.(e.source) :: Option.value ~default:[] sources))
          map
      else map)
    Int_map.empty edges

let unverified sources q =
  let sources = Option.value ~default:[] (Int_map.find_opt q sources) in
  (not (List.mem (Some Passed) sources)) && not (List.mem None sources)

(* @satisfies vectors#give-unverified-vector-findings@r1
   The function gives one unverified-vector finding for each in-force schema
   that a vector line of a valid vector file resolves to, when the tree has
   evidence, no passing test verifies the schema through a fitting edge, and
   every test that verifies it through a fitting edge has an outcome. *)
let findings ~tree ~has_evidence items pins ~outcomes edges =
  List.iter
    (fun e ->
      check_position (Array.length outcomes) e.source;
      check_position (Array.length items) e.cited)
    edges;
  let pinned = pinned items pins in
  if not has_evidence then []
  else
    let sources = fitting_sources ~outcomes edges in
    Int_map.fold
      (fun q paths acc ->
        if unverified sources q then
          let location =
            match Path_set.elements paths with
            | [ path ] -> Some (Location.whole_file path)
            | _ -> None
          in
          let item : Item.t = items.(q) in
          Vector_finding.make ~tree ~class_name:"unverified-vector"
            ~message:
              "No passing test verifies this schema, and conformance test \
               vectors pin it."
            (Vector_finding.subject_of_text item.name)
            location
          :: acc
        else acc)
      pinned []
    |> Vector_finding.sort
