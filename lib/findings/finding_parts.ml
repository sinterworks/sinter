(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Json = Sinter_json

type t = {
  tree : Slot_name.t option;
  id : Finding_id.t;
  message : Message.t;
  location : Location.t option;
  mark : Mark.t option;
  related : Related_message.t list;
  ackable : bool;
}

type error = Location_without_tree | Mark_of_other_location

let text_of_ascii s = Result.value ~default:Text.empty (Text.decode s)
let key_tree = text_of_ascii "tree"
let key_class = text_of_ascii "class"
let key_subject = text_of_ascii "subject"
let key_message = text_of_ascii "message"
let key_ackable = text_of_ascii "ackable"
let key_location = text_of_ascii "location"
let key_mark = text_of_ascii "mark"
let key_related = text_of_ascii "related"

let json_object members =
  Option.value ~default:(Json.array []) (Json.object_ members)

(* @satisfies findings#give-finding-parts@r1
   Refuses a location on a finding of no tree and refuses a mark that does not
   mark the finding's location. *)
let check ~tree ~location ~mark =
  match (tree, location, mark) with
  | None, Some _, _ -> Error Location_without_tree
  | _, _, Some mark
    when not (Option.equal Location.equal (Some (Mark.marked mark)) location) ->
      Error Mark_of_other_location
  | _ -> Ok ()

let make ~tree ~class_slug ~subject ~message ~location ~mark ~related ~ackable =
  Result.map
    (fun () ->
      {
        tree;
        id = Finding_id.make class_slug subject;
        message;
        location;
        mark;
        related = List.sort_uniq Related_message.compare related;
        ackable;
      })
    (check ~tree ~location ~mark)

(* @satisfies findings#give-finding-parts@r1
   Returns each finding part from its accessor, and None for any absent
   optional part. *)
let tree finding = finding.tree
let id finding = finding.id
let class_slug finding = Finding_id.class_slug finding.id
let subject finding = Finding_id.subject finding.id
let message finding = finding.message
let location finding = finding.location
let mark finding = finding.mark
let related finding = finding.related
let ackable finding = finding.ackable

let equal a b =
  Option.equal Slot_name.equal a.tree b.tree
  && Finding_id.equal a.id b.id
  && Message.equal a.message b.message
  && Option.equal Location.equal a.location b.location
  && Option.equal Mark.equal a.mark b.mark
  && List.equal Related_message.equal a.related b.related
  && Bool.equal a.ackable b.ackable

let to_json finding =
  let members =
    [
      (key_class, Json.string (Class_slug.to_text (class_slug finding)));
      (key_subject, Json.string (Subject.to_text (subject finding)));
      (key_message, Json.string (Message.to_text finding.message));
      (key_ackable, Json.boolean finding.ackable);
      ( key_related,
        Json.array (List.map Related_message.to_json finding.related) );
    ]
  in
  let members =
    match finding.tree with
    | None -> members
    | Some slot -> (key_tree, Json.string (Slot_name.to_text slot)) :: members
  in
  let members =
    match finding.location with
    | None -> members
    | Some loc -> (key_location, Location.to_json loc) :: members
  in
  let members =
    match finding.mark with
    | None -> members
    | Some m -> (key_mark, Mark.to_json m) :: members
  in
  json_object members

let slot_name_decoder =
  Json.Decode.check
    (fun text ->
      match Slot_name.of_text text with
      | Some slot -> Ok slot
      | None -> Error "not a valid slot name")
    Json.Decode.string

let class_slug_decoder =
  Json.Decode.check
    (fun text ->
      match Class_slug.of_text text with
      | Some slug -> Ok slug
      | None -> Error "not a valid finding class")
    Json.Decode.string

let subject_decoder =
  Json.Decode.check
    (fun text ->
      match Subject.of_text text with
      | Ok subj -> Ok subj
      | Error _ -> Error "not a valid finding subject")
    Json.Decode.string

let message_decoder =
  Json.Decode.check
    (fun text ->
      match Message.of_text text with
      | Ok msg -> Ok msg
      | Error _ -> Error "not a valid message")
    Json.Decode.string

let raw_mark_decoder =
  let open Json.Decode in
  object_
    (let+ span = required "span" Location.span_decoder
     and+ msg = required "message" message_decoder in
     (span, msg))

let rec strictly_ordered = function
  | [] | [ _ ] -> true
  | a :: (b :: _ as rest) ->
      Related_message.compare a b < 0 && strictly_ordered rest

let related_list_decoder =
  Json.Decode.check
    (fun items ->
      if strictly_ordered items then Ok items
      else
        Error
          "related messages must be sorted in canonical code point order \
           without duplicates")
    (Json.Decode.array Related_message.decoder)

let decoder =
  let open Json.Decode in
  check
    (fun ( tree,
           class_slug,
           subject,
           message,
           ackable,
           location,
           raw_mark,
           related ) ->
      if Option.is_some location && Option.is_none tree then
        Error "a finding without a tree cannot have a location"
      else
        let mark_res =
          match (location, raw_mark) with
          | _, None -> Ok None
          | None, Some _ ->
              Error "a finding without a location cannot have a mark"
          | Some loc, Some ((start, after), msg) -> (
              match Mark.of_positions loc ~start ~after msg with
              | Ok m -> Ok (Some m)
              | Error Mark.No_span ->
                  Error "a mark requires a location with a span"
              | Error _ ->
                  Error
                    "the mark span does not lie within the location's start \
                     line and span")
        in
        match mark_res with
        | Error _ as err -> err
        | Ok mark ->
            Ok
              {
                tree;
                id = Finding_id.make class_slug subject;
                message;
                location;
                mark;
                related;
                ackable;
              })
    (object_
       (let+ tree = optional "tree" slot_name_decoder
        and+ class_slug = required "class" class_slug_decoder
        and+ subject = required "subject" subject_decoder
        and+ message = required "message" message_decoder
        and+ ackable = required "ackable" boolean
        and+ location = optional "location" Location.decoder
        and+ raw_mark = optional "mark" raw_mark_decoder
        and+ related = required "related" related_list_decoder in
        ( tree,
          class_slug,
          subject,
          message,
          ackable,
          location,
          raw_mark,
          related )))

let of_json value = Json.Decode.run decoder value
