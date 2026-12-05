(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings

let text bytes =
  match Sinter_text.Text.decode bytes with
  | Ok text -> text
  | Error _ -> invalid_arg "Constant.text: the bytes are not valid UTF-8"

let path bytes =
  match Sinter_paths.Path.of_text (text bytes) with
  | Ok path -> path
  | Error _ -> invalid_arg "Constant.path: the text is not a valid path"

let message bytes =
  match Message.of_text (text bytes) with
  | Ok message -> message
  | Error _ -> invalid_arg "Constant.message: the text is not a message"

let class_slug bytes =
  match Class_slug.of_text (text bytes) with
  | Some slug -> slug
  | None -> invalid_arg "Constant.class_slug: the text is not a class name"

let subject bytes =
  match Subject.of_text (text bytes) with
  | Ok subject -> subject
  | Error _ -> invalid_arg "Constant.subject: the text is not a subject"
