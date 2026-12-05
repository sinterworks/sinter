(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Decoders and encoders for the members that the stream records of this
    library share. *)

open Sinter_json

val slot : string Decode.decoder
(** [slot] gives the text of a string that matches [segment], the form of a
    [slot-name]. *)

val content_id : Content_id.t Decode.decoder
(** [content_id] gives the content ID of a string. *)

val kind_word : Sinter_identifiers.Kind_word.t Decode.decoder
(** [kind_word] gives the declared-item kind of a string. *)

val text : Sinter_text.Text.t Decode.decoder
(** [text] gives the text of a string. *)

val declared_id : Sinter_identifiers.Kind_word.t -> Content_id.t -> bool
(** [declared_id kind id] is [true] when the object kind of [id] is the core
    kind of [kind]. *)

val run : 'a Decode.decoder -> t -> 'a option
(** [run decoder value] is [Some x] when [value] fits [decoder], and [None]
    otherwise. *)
