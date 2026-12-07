(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t =
  | Json_value
  | Read_intent
  | File_content
  | Canonical_object
  | Finding
  | Report
  | Store_write
  | Active_streams

let all =
  [
    Json_value;
    Read_intent;
    File_content;
    Canonical_object;
    Finding;
    Report;
    Store_write;
    Active_streams;
  ]

let to_string = function
  | Json_value -> "json-value"
  | Read_intent -> "read-intent"
  | File_content -> "file-content"
  | Canonical_object -> "canonical-object"
  | Finding -> "finding"
  | Report -> "report"
  | Store_write -> "store-write"
  | Active_streams -> "active-streams"

let of_string s = List.find_opt (fun k -> String.equal (to_string k) s) all

let is_declarable = function
  | Json_value | Read_intent | File_content | Canonical_object | Finding -> true
  | Report | Store_write | Active_streams -> false
