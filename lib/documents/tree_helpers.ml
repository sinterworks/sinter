(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

let compare_position (a : Lines.position) (b : Lines.position) =
  let c = Int.compare a.line b.line in
  if c <> 0 then c else Int.compare a.column b.column

let text_of_valid_utf8 s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "expected valid UTF-8 text"

let subject_of_string s =
  match Sinter_findings.Subject.of_text (text_of_valid_utf8 s) with
  | Ok subj -> subj
  | Error _ -> invalid_arg ("invalid finding subject: " ^ s)

let position_subject path (pos : Lines.position) =
  let s =
    Printf.sprintf "%s@L%dC%d"
      (Text.encode (Sinter_paths.Path.to_text path))
      pos.line pos.column
  in
  subject_of_string s

let class_slug_of_string s =
  match Sinter_findings.Class_slug.of_text (text_of_valid_utf8 s) with
  | Some slug -> slug
  | None -> invalid_arg ("invalid class slug: " ^ s)

let message_of_string s =
  match Sinter_findings.Message.of_text (text_of_valid_utf8 s) with
  | Ok msg -> msg
  | Error _ -> invalid_arg ("invalid message: " ^ s)

let location_of_span path (span : Sinter_documents_extract.File_extraction.span)
    =
  match
    Sinter_findings.Location.of_positions path ~start:span.at ~after:span.after
  with
  | Ok loc -> loc
  | Error _ ->
      invalid_arg "Tree_helpers.location_of_span: invalid span positions"

let ascii_lowercase = String.lowercase_ascii
