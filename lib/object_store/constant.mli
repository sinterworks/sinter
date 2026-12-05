(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Values that the library builds from fixed texts of its own, and from texts
    that a valid value of another type gives. *)

val text : string -> Sinter_text.Text.t
(** [text bytes] is the text of the UTF-8 bytes [bytes].

    @raise Invalid_argument when [bytes] is not valid UTF-8. *)

val path : string -> Sinter_paths.Path.t
(** [path bytes] is the valid path of the UTF-8 bytes [bytes].

    @raise Invalid_argument when [bytes] is not a valid path. *)

val message : string -> Sinter_findings.Message.t
(** [message bytes] is the message of the UTF-8 bytes [bytes].

    @raise Invalid_argument when [bytes] is not a message. *)

val class_slug : string -> Sinter_findings.Class_slug.t
(** [class_slug bytes] is the finding class name of the UTF-8 bytes [bytes].

    @raise Invalid_argument when [bytes] is not a finding class name. *)

val subject : string -> Sinter_findings.Subject.t
(** [subject bytes] is the finding subject of the UTF-8 bytes [bytes].

    @raise Invalid_argument when [bytes] is not a finding subject. *)
