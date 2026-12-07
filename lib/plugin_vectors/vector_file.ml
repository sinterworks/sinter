(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
module Path = Sinter_paths.Path
module Test_vector_set = Sinter_test_vectors.Test_vector_set

type pin = {
  line : int;
  part : Text.t;
  label : Text.t;
  location : Location.t;
  subject : Subject.t;
}

type content =
  | Vector_set of { lines : int; pins : pin list }
  | Not_a_vector_set

type t = { path : Path.t; content : content }

let ( let* ) = Option.bind
let form_start = 9

let pin_text form =
  let* at = String.index_opt form '@' in
  let* part = Result.to_option (Text.decode (String.sub form 1 (at - 1))) in
  let* label =
    Result.to_option
      (Text.decode (String.sub form (at + 1) (String.length form - at - 1)))
  in
  Some (part, label)

let subject path (position : Lines.position) =
  let* text =
    Result.to_option
      (Text.decode
         (Printf.sprintf "%s@L%dC%d"
            (Text.encode (Path.to_text path))
            position.line position.column))
  in
  Result.to_option (Subject.of_text text)

(* @satisfies vectors#give-form-pin-findings@r1
   The function places the form slice of each vector line right after the
   opening quote of the form member, which a canonical vector line puts at
   column 10, and counts the boundaries of the slice in code points. *)
let line_pin path lines k (vector : Test_vector_set.vector) =
  let n = k + 1 in
  let* line = Lines.line lines n in
  let from = line.from + form_start in
  let slice = { Text.from; to_ = from + String.length vector.form } in
  let* location = Result.to_option (Location.of_slice path lines slice) in
  let* start = Location.start location in
  let* subject = subject path start in
  let* part, label = pin_text vector.form in
  Some { line = n; part; label; location; subject }

let all list =
  Option.map List.rev
    (List.fold_left
       (fun acc x ->
         let* acc = acc in
         let* x = x in
         Some (x :: acc))
       (Some []) list)

let vector_set path bytes =
  Option.value ~default:Not_a_vector_set
    (let* set = Result.to_option (Test_vector_set.read bytes) in
     let* text = Result.to_option (Text.decode bytes) in
     let lines = Lines.of_text text in
     let* pins = all (List.mapi (line_pin path lines) set.vectors) in
     Some (Vector_set { lines = List.length set.vectors; pins }))

(* @satisfies vectors#give-vector-files@r1
   The function reads a vector file as a test-vector set, and it treats a file
   without available bytes, or with bytes that are not a test-vector set, as a
   file that has no vector set. *)
let read path bytes =
  {
    path;
    content =
      (match bytes with
      | Some bytes -> vector_set path bytes
      | None -> Not_a_vector_set);
  }
