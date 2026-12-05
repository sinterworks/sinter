(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_findings
module Json = Sinter_json
module Path = Sinter_paths.Path

type file_status =
  | Found of string
  | No_file
  | Symbolic_link
  | Not_a_regular_file

type t =
  | Active_streams of Stream_name.t list
  | Read_intent of { source : Slot_name.t; path : Path.t }
  | File_content of {
      source : Slot_name.t;
      path : Path.t;
      status : file_status;
    }
  | Canonical_object of Object_envelope.t
  | Finding of Finding_parts.t
  | Report of Report_record.t
  | Store_write of Store_write_intent.t
  | Json of Json.t

let active_streams g = Active_streams (Graph_descriptor.active_streams g)
let read_intent ~source path = Read_intent { source; path }
let file_content ~source path status = File_content { source; path; status }
let canonical_object e = Canonical_object e
let finding f = Finding f
let report r = Report r
let store_write intent = Store_write intent
let json value = Json value

let kind = function
  | Active_streams _ -> Stream_kind.Active_streams
  | Read_intent _ -> Read_intent
  | File_content _ -> File_content
  | Canonical_object _ -> Canonical_object
  | Finding _ -> Finding
  | Report _ -> Report
  | Store_write _ -> Store_write
  | Json _ -> Json_value

let status_text = function
  | Found _ -> "found"
  | No_file -> "no-file"
  | Symbolic_link -> "symbolic-link"
  | Not_a_regular_file -> "not-a-regular-file"

let source_path source path =
  [
    ("source", Json.string (Slot_name.to_text source));
    ("path", Json.string (Path.to_text path));
  ]

let to_json = function
  | Active_streams names ->
      Json_build.obj
        [
          ( "streams",
            Json.array
              (List.map
                 (fun n -> Json_build.string (Stream_name.to_string n))
                 names) );
        ]
  | Read_intent { source; path } -> Json_build.obj (source_path source path)
  | File_content { source; path; status } ->
      Json_build.obj
        (source_path source path
        @ [ ("status", Json_build.string (status_text status)) ]
        @
        match status with
        | Found bytes -> [ ("content", Json.Hex_bytes.to_json bytes) ]
        | No_file | Symbolic_link | Not_a_regular_file -> [])
  | Canonical_object e -> Object_envelope.to_json e
  | Finding f -> Finding_parts.to_json f
  | Report r -> Report_record.to_json r
  | Store_write intent -> Store_write_intent.to_json intent
  | Json value -> value

let rec strictly_ordered = function
  | a :: (b :: _ as rest) ->
      Stream_name.compare a b < 0 && strictly_ordered rest
  | [] | [ _ ] -> true

let stream_decoder =
  Json_build.option_decoder "not a stream name other than active-streams"
    (fun s ->
      Option.bind (Stream_name.of_string s) (fun n ->
          if Stream_name.equal n Stream_name.active_streams then None
          else Some n))
    Json_build.text_decoder

let active_streams_decoder =
  let open Json.Decode in
  object_
    (let+ names =
       required "streams"
         (Json_build.option_decoder "not sorted without duplicates"
            (fun names -> if strictly_ordered names then Some names else None)
            (array stream_decoder))
     in
     Active_streams names)

let read_intent_decoder =
  let open Json.Decode in
  object_
    (let+ source = required "source" Json_build.slot_decoder
     and+ path = required "path" Json_build.path_decoder in
     Read_intent { source; path })

let file_content_decoder =
  let open Json.Decode in
  Json_build.option_decoder "not a file-content record"
    (fun (source, path, status, content) ->
      let status =
        match (status, content) with
        | "found", Some bytes -> Some (Found bytes)
        | "no-file", None -> Some No_file
        | "symbolic-link", None -> Some Symbolic_link
        | "not-a-regular-file", None -> Some Not_a_regular_file
        | _ -> None
      in
      Option.map (fun status -> File_content { source; path; status }) status)
    (object_
       (let+ source = required "source" Json_build.slot_decoder
        and+ path = required "path" Json_build.path_decoder
        and+ status = required "status" Json_build.text_decoder
        and+ content = optional "content" hex_bytes in
        (source, path, status, content)))

(* @satisfies dataflow#validate-stream-record@r1
   Gives a record only for a JSON value that meets the schema of its stream
   kind: closed member sets, byte payloads of lowercase hex, sorted
   duplicate-free active streams, envelopes whose ID is the content ID of their
   object, and the finding, report, and store-write schemas. *)
let of_json kind value =
  match (kind : Stream_kind.t) with
  | Json_value -> Some (Json value)
  | Active_streams -> Json_build.run active_streams_decoder value
  | Read_intent -> Json_build.run read_intent_decoder value
  | File_content -> Json_build.run file_content_decoder value
  | Canonical_object ->
      Option.map canonical_object (Object_envelope.of_json value)
  | Finding ->
      Option.map finding (Result.to_option (Finding_parts.of_json value))
  | Report -> Option.map report (Report_record.of_json value)
  | Store_write -> Option.map store_write (Store_write_intent.of_json value)

(* @satisfies dataflow#validate-stream-record@r1
   Is valid exactly when the value meets the schema of the kind. *)
let validate kind value = Option.is_some (of_json kind value)
