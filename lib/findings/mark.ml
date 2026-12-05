(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Json = Sinter_json

type t = {
  marked : Location.t;
  location : Location.t;
  start : Lines.position;
  after : Lines.position;
  message : Message.t;
}

type error = No_span | No_line | Invalid_location of Location.error | Outside

let text_of_ascii s = Result.value ~default:Text.empty (Text.decode s)
let key_span = text_of_ascii "span"
let key_message = text_of_ascii "message"

let json_object members =
  Option.value ~default:(Json.array []) (Json.object_ members)

let equal_slice (a : Text.slice) (b : Text.slice) =
  a.from = b.from && a.to_ = b.to_

let inside (span : Text.slice) (line : Text.slice) (slice : Text.slice) =
  slice.from >= span.from && slice.to_ <= span.to_ && slice.to_ <= line.to_

(* @satisfies findings#give-finding-parts@r1
   Refuses a mark for a location without a span or whose span starts at a
   boundary of no line, refuses a marked location whose positions do not
   resolve in lines or disagree with its stored slice, and refuses any mark
   span that leaves either the marked location's span or its start line. *)
let make marked lines (slice : Text.slice) message =
  match marked with
  | Location.Whole_file _ -> Error No_span
  | Location.Span
      { path; slice = marked_slice; start = s_start; after = s_after } -> (
      match Lines.line lines s_start.line with
      | None -> Error No_line
      | Some line -> (
          match
            Location.slice_of_positions lines ~start:s_start ~after:s_after
          with
          | Error err -> Error (Invalid_location err)
          | Ok span -> (
              match marked_slice with
              | Some stored when not (equal_slice stored span) ->
                  Error (Invalid_location Location.Invalid_position)
              | _ -> (
                  match Location.of_slice path lines slice with
                  | Error err -> Error (Invalid_location err)
                  | Ok location ->
                      if inside span line slice then
                        let start =
                          {
                            Lines.line = s_start.line;
                            column = slice.from - line.from + 1;
                          }
                        and after =
                          {
                            Lines.line = s_start.line;
                            column = slice.to_ - line.from + 1;
                          }
                        in
                        Ok { marked; location; start; after; message }
                      else Error Outside))))

(* @satisfies findings#give-finding-parts@r1
   Enforces the finding-mark position constraints against the marked location's
   start line and span when file lines are absent. *)
let of_positions marked ~start ~after message =
  match marked with
  | Location.Whole_file _ -> Error No_span
  | Location.Span { path; start = s_start; after = s_after; _ } -> (
      match Location.of_positions path ~start ~after with
      | Error err -> Error (Invalid_location err)
      | Ok location ->
          if
            start.line = s_start.line && after.line = s_start.line
            && start.column >= s_start.column
            && (s_after.line > s_start.line || after.column <= s_after.column)
          then Ok { marked; location; start; after; message }
          else Error Outside)

let marked mark = mark.marked
let location mark = mark.location
let message mark = mark.message

let equal a b =
  Location.equal a.marked b.marked
  && Location.equal a.location b.location
  && Message.equal a.message b.message

let to_json mark =
  json_object
    [
      (key_span, Location.span_to_json ~start:mark.start ~after:mark.after);
      (key_message, Json.string (Message.to_text mark.message));
    ]

let message_decoder =
  Json.Decode.check
    (fun text ->
      match Message.of_text text with
      | Ok msg -> Ok msg
      | Error _ -> Error "not a valid message")
    Json.Decode.string

let of_json marked json =
  let open Json.Decode in
  let decoder =
    check
      (fun ((start, after), msg) ->
        match of_positions marked ~start ~after msg with
        | Ok mark -> Ok mark
        | Error No_span -> Error "a mark requires a location with a span"
        | Error _ ->
            Error
              "the mark span does not lie within the location's start line and \
               span")
      (object_
         (let+ span = required "span" Location.span_decoder
          and+ msg = required "message" message_decoder in
          (span, msg)))
  in
  run decoder json
