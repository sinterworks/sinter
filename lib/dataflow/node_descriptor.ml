(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Json = Sinter_json

type role = Transform | Host_reader

type t = {
  name : Node_name.t;
  role : role;
  required_inputs : Stream_name.t list;
  optional_inputs : Stream_name.t list;
  outputs : Stream_name.t list;
}

let distinct names =
  List.length (List.sort_uniq Stream_name.compare names) = List.length names

let make ~name ~role ~required_inputs ~optional_inputs ~outputs =
  if distinct (required_inputs @ optional_inputs) && distinct outputs then
    Some { name; role; required_inputs; optional_inputs; outputs }
  else None

let name d = d.name
let role d = d.role
let required_inputs d = d.required_inputs
let optional_inputs d = d.optional_inputs
let outputs d = d.outputs

let role_text = function
  | Transform -> "transform"
  | Host_reader -> "host-reader"

let names_json names =
  Json.array
    (List.map (fun n -> Json_build.string (Stream_name.to_string n)) names)

let to_json d =
  Json_build.obj
    [
      ("name", Json_build.string (Node_name.to_string d.name));
      ("role", Json_build.string (role_text d.role));
      ("required-inputs", names_json d.required_inputs);
      ("optional-inputs", names_json d.optional_inputs);
      ("outputs", names_json d.outputs);
    ]

let names_decoder =
  Json.Decode.array
    (Json_build.option_decoder "not a stream name" Stream_name.of_string
       Json_build.text_decoder)

let role_decoder =
  Json_build.option_decoder "not a role"
    (function
      | "transform" -> Some Transform
      | "host-reader" -> Some Host_reader
      | _ -> None)
    Json_build.text_decoder

let decoder =
  let open Json.Decode in
  Json_build.option_decoder "not a node descriptor"
    (fun (name, role, required_inputs, optional_inputs, outputs) ->
      make ~name ~role ~required_inputs ~optional_inputs ~outputs)
    (object_
       (let+ name =
          required "name"
            (Json_build.option_decoder "not a node name" Node_name.of_string
               Json_build.text_decoder)
        and+ role = required "role" role_decoder
        and+ required_inputs = required "required-inputs" names_decoder
        and+ optional_inputs = required "optional-inputs" names_decoder
        and+ outputs = required "outputs" names_decoder in
        (name, role, required_inputs, optional_inputs, outputs)))

let of_json value = Json_build.run decoder value
