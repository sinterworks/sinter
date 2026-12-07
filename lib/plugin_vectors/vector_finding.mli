(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The finding records that the checks of [vectors@r1] give. *)

val text : string -> Sinter_text.Text.t
(** [text bytes] is the text of the UTF-8 byte sequence [bytes].

    @raise Invalid_argument when [bytes] is not valid UTF-8. *)

val make :
  tree:Sinter_findings.Slot_name.t ->
  class_name:string ->
  message:string ->
  Sinter_findings.Subject.t ->
  Sinter_findings.Location.t option ->
  Sinter_findings.Finding_parts.t
(** [make ~tree ~class_name ~message subject location] is the finding of the
    tree slot [tree], of the class [class_name], with the message [message], the
    subject [subject], and the location [location]. It has no mark and no
    related message, and it is not ackable.

    @raise Invalid_argument
      when [class_name] is not a class name or [message] is not a message. *)

val subject_of_text : Sinter_text.Text.t -> Sinter_findings.Subject.t
(** [subject_of_text text] is the subject [text].

    @raise Invalid_argument when [text] is not a subject. *)

val sort :
  Sinter_findings.Finding_parts.t list -> Sinter_findings.Finding_parts.t list
(** [sort findings] is [findings] in the code point order of the class names and
    then of the subjects, with one finding for each pair of a class name and a
    subject. *)
