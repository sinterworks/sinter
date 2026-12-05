(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Texts, JSON objects, and name rules that several modules of this library
    share. *)

open Sinter_text

val text : string -> Text.t
(** [text s] is the text whose UTF-8 encoding is [s].

    @raise Invalid_argument when [s] is not valid UTF-8. *)

val string : string -> Sinter_json.t
(** [string s] is the JSON string of [text s].

    @raise Invalid_argument when [s] is not valid UTF-8. *)

val object_of : (string * Sinter_json.t) list -> Sinter_json.t
(** [object_of members] is the JSON object of [members], each a key and a value.

    @raise Invalid_argument
      when two of [members] have the same key or a key is not valid UTF-8. *)

val all_map : ('a -> 'b option) -> 'a list -> 'b list option
(** [all_map f elements] is [Some] of the results of [f] on each element of
    [elements], in order, when [f] gives [Some] on every element, and [None]
    otherwise. Its stack space does not grow with the length of [elements]. *)

val find : string -> (Text.t * Sinter_json.t) list -> Sinter_json.t option
(** [find key members] is the value of the member [key] of [members], or [None]
    when [members] has no member [key]. *)

val name_fits_kind : Sinter_identifiers.Kind_word.t -> string -> bool
(** [name_fits_kind kind name] is [true] when [name] is a valid member [name] of
    a declared item of [kind] under [ontology#object-kind@r1]: a [slug] for a
    design or a decision record, and a [slug] or a [full-name] for the five
    other kinds. *)
