(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Full object names of git objects, as [gitglossary] defines object names, for
    the two object formats of git. *)

(** An object format of a git repository. *)
type format =
  | Sha1  (** SHA-1: an object name has 40 hexadecimal digits *)
  | Sha256  (** SHA-256: an object name has 64 hexadecimal digits *)

type t = private string
(** A full object name: 40 or 64 lowercase hexadecimal digits ([0] to [9] and
    [a] to [f]). *)

val hex_length : format -> int
(** [hex_length format] is the number of hexadecimal digits of an object name of
    [format]: 40 for [Sha1] and 64 for [Sha256]. *)

val of_hex : format -> string -> t option
(** [of_hex format text] is [Some id] when [text] holds exactly
    [hex_length format] lowercase hexadecimal digits and no other byte, and
    [None] otherwise. An abbreviated object name, an object name with an
    uppercase digit, and an object name of the other format give [None]. *)

val of_raw : format -> string -> t option
(** [of_raw format bytes] is the object name whose binary form is [bytes], as a
    git tree object stores it: [Some id] when [bytes] holds exactly
    [hex_length format / 2] bytes, and [None] otherwise. *)

val to_hex : t -> string
(** [to_hex id] is the hexadecimal digits of [id]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when [a] and [b] hold the same digits. *)

val compare : t -> t -> int
(** [compare a b] orders object names by the bytes of their digits. It is [0]
    when [equal a b] holds. *)
