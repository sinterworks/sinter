(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type t = { text : Text.t; segments : Text.t list }

type error =
  | Blank_edge
  | Empty_part of int
  | Dot_part of int
  | Forbidden_character of int

let is_blank = function ' ' | '\t' -> true | _ -> false

(* @satisfies files#validate-paths@r1
   A part is a path segment when it is not empty, is not `.` or `..`, and holds
   neither U+0000 nor a line feed, which the production `name-char` excludes;
   one or more dots followed by any other character, and three or more dots,
   are path segments. *)
let fault number (part : Parts.t) =
  match part.bytes with
  | "" -> Some (Empty_part number)
  | "." | ".." -> Some (Dot_part number)
  | bytes when String.exists (fun c -> c = '\000' || c = '\n') bytes ->
      Some (Forbidden_character number)
  | _ -> None

(* @satisfies files#validate-paths@r1
   A text is a valid path when it neither starts nor ends with a space or a
   horizontal tab and every part between its `/` characters is a path
   segment. *)
let of_text text =
  let bytes = Text.encode text in
  let length = String.length bytes in
  if length > 0 && (is_blank bytes.[0] || is_blank bytes.[length - 1]) then
    Error Blank_edge
  else
    let parts = Parts.split text in
    match List.find_mapi (fun i part -> fault (i + 1) part) parts with
    | Some error -> Error error
    | None ->
        Ok
          {
            text;
            segments = List.map (fun (part : Parts.t) -> part.text) parts;
          }

let to_text path = path.text
let segments path = path.segments
let equal a b = Text.equal a.text b.text
let compare a b = Text.compare a.text b.text
