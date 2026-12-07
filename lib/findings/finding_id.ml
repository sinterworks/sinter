(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type t = { class_slug : Class_slug.t; subject : Subject.t }

let make class_slug subject = { class_slug; subject }
let class_slug id = id.class_slug
let subject id = id.subject
let finding_prefix = Result.value ~default:Text.empty (Text.decode "finding:")
let colon = Result.value ~default:Text.empty (Text.decode ":")

(* @satisfies findings#give-finding-ids@r1
   Joins `finding:`, the finding class name, `:`, and the subject in order with
   no separator or escaping between them. *)
let to_text id =
  Text.concat
    [
      finding_prefix;
      Class_slug.to_text id.class_slug;
      colon;
      Subject.to_text id.subject;
    ]

let equal a b =
  Class_slug.equal a.class_slug b.class_slug
  && Subject.equal a.subject b.subject

let compare a b = Text.compare (to_text a) (to_text b)
