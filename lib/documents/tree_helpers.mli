(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Shared helpers for whole-tree analysis: position ordering, validated UTF-8
    decoding, finding subjects, class slugs, messages, span locations, and ASCII
    case folding
    ([documents#{position-order, position-subject, duplicate-finding}@r1]). *)

val compare_position :
  Sinter_text.Lines.position -> Sinter_text.Lines.position -> int
(** [compare_position a b] compares [a] and [b] in
    [documents#position-order@r1]. *)

val text_of_valid_utf8 : string -> Sinter_text.Text.t
(** [text_of_valid_utf8 s] decodes valid UTF-8 [s].

    @raise Invalid_argument when [s] is not valid UTF-8. *)

val position_subject :
  Sinter_paths.Path.t -> Sinter_text.Lines.position -> Sinter_findings.Subject.t
(** [position_subject path pos] is [<path>@L<line>C<column>].

    @raise Invalid_argument when the formatted subject is invalid. *)

val subject_of_string : string -> Sinter_findings.Subject.t
(** [subject_of_string s] validates [s] as a finding subject.

    @raise Invalid_argument when [s] is not a valid finding subject. *)

val class_slug_of_string : string -> Sinter_findings.Class_slug.t
(** [class_slug_of_string s] validates [s] as a finding class slug.

    @raise Invalid_argument when [s] is not a valid class slug. *)

val message_of_string : string -> Sinter_findings.Message.t
(** [message_of_string s] validates [s] as a finding message.

    @raise Invalid_argument when [s] is not a valid finding message. *)

val location_of_span :
  Sinter_paths.Path.t ->
  Sinter_documents_extract.File_extraction.span ->
  Sinter_findings.Location.t
(** [location_of_span path span] creates a span location from [span.at] and
    [span.after] at [path].

    @raise Invalid_argument
      when [span.at] and [span.after] do not form a valid span location. *)

val ascii_lowercase : string -> string
(** [ascii_lowercase s] folds ASCII uppercase letters ['A'..'Z'] to ['a'..'z']
    and leaves all other characters unchanged. *)
