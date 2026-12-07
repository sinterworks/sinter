(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Json = Sinter_json

let text s = Result.get_ok (Sinter_text.Text.decode s)
let string s = Json.string (text s)

let obj members =
  Result.get_ok
    (Option.to_result ~none:()
       (Json.object_ (List.map (fun (k, v) -> (text k, v)) members)))

let text_decoder = Json.Decode.map Sinter_text.Text.encode Json.Decode.string

let option_decoder what f decoder =
  Json.Decode.check
    (fun x -> match f x with Some y -> Ok y | None -> Error what)
    decoder

let run decoder value = Result.to_option (Json.Decode.run decoder value)

let slot_decoder =
  option_decoder "not a slot name" Sinter_findings.Slot_name.of_text
    Json.Decode.string

let message_decoder =
  option_decoder "not a message"
    (fun t -> Result.to_option (Sinter_findings.Message.of_text t))
    Json.Decode.string

let path_decoder =
  option_decoder "not a valid path"
    (fun t -> Result.to_option (Sinter_paths.Path.of_text t))
    Json.Decode.string
