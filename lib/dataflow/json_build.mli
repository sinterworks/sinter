(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The building of JSON values from members whose keys are distinct ASCII
    texts. *)

val text : string -> Sinter_text.Text.t
(** [text s] is the text of the UTF-8 byte sequence [s].

    @raise Invalid_argument when [s] is not valid UTF-8. *)

val string : string -> Sinter_json.t
(** [string s] is the JSON string of the UTF-8 byte sequence [s].

    @raise Invalid_argument when [s] is not valid UTF-8. *)

val obj : (string * Sinter_json.t) list -> Sinter_json.t
(** [obj members] is the JSON object of [members].

    @raise Invalid_argument
      when a key is not valid UTF-8, or when two keys are equal. *)

val text_decoder : string Sinter_json.Decode.decoder
(** [text_decoder] gives the UTF-8 byte sequence of a JSON string. *)

val option_decoder :
  string ->
  ('a -> 'b option) ->
  'a Sinter_json.Decode.decoder ->
  'b Sinter_json.Decode.decoder
(** [option_decoder what f decoder] gives [y] where [decoder] gives [x] and
    [f x] is [Some y], and fails with the message [what] where [f x] is [None].
*)

val run : 'a Sinter_json.Decode.decoder -> Sinter_json.t -> 'a option
(** [run decoder value] is [Some x] when [value] fits [decoder] with [x], and
    [None] otherwise. *)

val slot_decoder : Sinter_findings.Slot_name.t Sinter_json.Decode.decoder
(** [slot_decoder] gives the slot name of a JSON string that is a slot name. *)

val message_decoder : Sinter_findings.Message.t Sinter_json.Decode.decoder
(** [message_decoder] gives the message of a JSON string that is a message. *)

val path_decoder : Sinter_paths.Path.t Sinter_json.Decode.decoder
(** [path_decoder] gives the valid path of a JSON string that is a valid path.
*)
