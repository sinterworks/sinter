(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** JSON values, key order, canonical byte sequences, and the decoding of JSON
    texts, as the specification [json] of the design [data-forms@r1] defines
    them.

    A JSON value is a string, an integer, a boolean, an array, or an object. It
    is never null, and it is never a number that is not an integer. An integer
    is a whole number from [-(2^53 - 1)] to [2^53 - 1]. A byte sequence is an
    OCaml [string]. *)

open Sinter_text

(** A JSON value. Every value of this type is a JSON value, and each JSON value
    has exactly one value of this type. *)
type t = private
  | String of Text.t  (** a string: a text *)
  | Integer of int  (** an integer, from [min_integer] to [max_integer] *)
  | Boolean of bool  (** a boolean *)
  | Array of t list  (** an array: its elements in their order *)
  | Object of (Text.t * t) list
      (** an object: its members, each a key and a value, in the key order of
          their keys, with no two members of the same key *)

val min_integer : int
(** [min_integer] is [-9007199254740991], the least integer. *)

val max_integer : int
(** [max_integer] is [9007199254740991], the greatest integer. *)

val string : Text.t -> t
(** [string text] is the string [text]. *)

val integer : int -> t option
(** [integer number] is the integer [number], or [None] when [number] is less
    than [min_integer] or greater than [max_integer]. *)

val boolean : bool -> t
(** [boolean b] is the boolean [b]. *)

val array : t list -> t
(** [array elements] is the array of [elements], in their order. *)

val object_ : (Text.t * t) list -> t option
(** [object_ members] is the object of [members], each a key and a value, or
    [None] when two of [members] have the same key. The order of [members] is no
    part of the object. The time grows with [n log n] for [n] members. *)

val compare_keys : Text.t -> Text.t -> int
(** [compare_keys a b] compares [a] and [b] in key order: by their UTF-16 code
    units, at the first index at which they differ, and a text before every
    longer text whose code units start with all of its code units. It is
    negative when [a] comes before [b], [0] when [a] and [b] are the same text,
    and positive when [b] comes before [a]. In key order, U+10000 comes before
    U+E000. *)

val canonical_byte_sequence : t -> string
(** [canonical_byte_sequence value] is the canonical byte sequence of [value]:
    the UTF-8 encoding of its canonical form. The time is linear in the length
    of the result, and the function uses no stack space that grows with the
    depth of [value]. *)

val equal : t -> t -> bool
(** [equal a b] is [true] when, and only when, [a] and [b] are the same JSON
    value. It uses no stack space that grows with the depth of [a] or [b]. *)

val compare_canonical : t -> t -> int
(** [compare_canonical a b] compares the canonical forms of [a] and [b] in code
    point order: at the first character at which the two texts differ, the text
    with the smaller code point comes first, and a text comes before every
    longer text that starts with it. It is negative when the canonical form of
    [a] comes first, [0] when [equal a b] holds, and positive when the canonical
    form of [b] comes first. The order is total. It differs from the key order
    of {!compare_keys}: the string of U+E000 comes before the string of U+1F600
    in this order. The time is linear in the lengths of the two canonical byte
    sequences, and the function uses no stack space that grows with the depth of
    [a] or [b]. *)

val read : string -> t option
(** [read bytes] is [Some value] when [bytes] is the canonical byte sequence of
    the JSON value [value], and [None] for every other byte sequence. It never
    raises. The time is linear in the length of [bytes], and the function uses
    no stack space that grows with the depth of the JSON value. *)

val read_json_text : string -> t option
(** [read_json_text bytes] is [Some value] when [bytes] has a decoded JSON value
    [value], and [None] when [bytes] has none. A byte sequence has a decoded
    JSON value when it is valid UTF-8 and its text does not start with U+FEFF,
    its text matches the rule [JSON-text] of RFC 8259, and the value of that
    JSON text gives a JSON value: no value is [null]; each number has no
    fraction and no exponent and writes a whole number from [min_integer] to
    [max_integer], and [-0] gives [0]; each escape sequence [\u] of a number
    from 0xD800 to 0xDBFF is right before an escape sequence [\u] of a number
    from 0xDC00 to 0xDFFF, with which it writes one character, and no other
    escape sequence [\u] writes a number from 0xD800 to 0xDFFF; and no object
    has two names that stand for the same text. The JSON text can hold spaces,
    tabs, line feeds, and carriage returns around its values, braces, brackets,
    colons, and commas. The function never raises, it sets no limit on the depth
    of arrays and objects, and it uses no stack space that grows with that
    depth. The time grows with [n log n] for [n] bytes. *)

(** Byte sequences as hex texts, and as JSON values of the form
    [{"hex": <hex text>}].

    The hex text of a byte sequence holds two lowercase hex digits for each
    byte, in order: the digit of the quotient of the byte by 16, then the digit
    of the remainder. The hex digits are the characters [0] to [9] and [a] to
    [f]. The hex text of the empty byte sequence is the empty text. *)
module Hex_bytes : sig
  val encode : string -> Text.t
  (** [encode bytes] is the hex text of [bytes]. The time is linear in the
      length of [bytes]. *)

  val decode : Text.t -> string option
  (** [decode text] is [Some bytes] when [text] is the hex text of [bytes], and
      [None] otherwise: when [text] has an odd number of characters, or holds a
      character that is not a hex digit, such as an uppercase letter. The time
      is linear in the length of [text]. *)

  val to_json : string -> t
  (** [to_json bytes] is the object with the one member [hex], whose value is
      the string of the hex text of [bytes]. *)

  val of_json : t -> string option
  (** [of_json value] is [Some bytes] when [value] is the object with the one
      member [hex] whose value is the string of the hex text of [bytes], and
      [None] for every other JSON value. *)
end

(** Decoders that turn JSON values into typed values and check the exact set of
    members of each object.

    A decoder of an object names each member that the object can hold. It fails
    when a required member is missing, when the object holds a member that the
    decoder does not name, and when a member value has the wrong kind. *)
module Decode : sig
  type json := t

  (** A step from a JSON value to one of its parts. *)
  type step =
    | Key of Text.t  (** the value of the member with this key *)
    | Index of int  (** the element with this index, from 1 *)

  (** Why a JSON value does not fit a decoder. *)
  type problem =
    | Not_a_string  (** the value is not a string *)
    | Not_an_integer  (** the value is not an integer *)
    | Not_a_boolean  (** the value is not a boolean *)
    | Not_an_array  (** the value is not an array *)
    | Not_an_object  (** the value is not an object *)
    | Not_a_hex_text  (** the string is not the hex text of a byte sequence *)
    | Missing_key of Text.t  (** the object has no member with this key *)
    | Unexpected_key of Text.t
        (** the object has a member with this key, which the decoder does not
            name *)
    | Invalid of string
        (** a check of the caller failed, with the message of the check *)

  type error = { at : step list; problem : problem }
  (** A failure: [at] is the steps from the decoded value to the part that does
      not fit, in their order, and [problem] is why that part does not fit. *)

  type 'a decoder
  (** A decoder of values of type ['a]. *)

  val run : 'a decoder -> json -> ('a, error) result
  (** [run decoder value] is [Ok x] when [value] fits [decoder], with the value
      [x] that [decoder] gives, and [Error e] with the first failure otherwise.
      It never raises, unless a function that the caller gave to {!map},
      {!check}, or {!bind} raises. *)

  val error_message : error -> string
  (** [error_message error] is a sentence for a person, which names the steps of
      [error.at] and its problem, such as
      [In the member "tags", in element 2: the value is not a string]. *)

  val value : json decoder
  (** [value] gives each JSON value itself. *)

  val string : Text.t decoder
  (** [string] gives the text of a string, and fails with [Not_a_string] on
      other values. *)

  val integer : int decoder
  (** [integer] gives the number of an integer, and fails with [Not_an_integer]
      on other values. *)

  val boolean : bool decoder
  (** [boolean] gives the boolean of a boolean, and fails with [Not_a_boolean]
      on other values. *)

  val array : 'a decoder -> 'a list decoder
  (** [array element] gives the values that [element] gives for the elements of
      an array, in their order. It fails with [Not_an_array] on other values,
      and with the failure of the first element that does not fit [element],
      under the step [Index] of that element. *)

  val hex_bytes : string decoder
  (** [hex_bytes] gives the byte sequence of an object of the form
      [{"hex": <hex text>}], as {!Hex_bytes.of_json} reads it. It fails as
      [object_ (required "hex" ...)] fails, and with [Not_a_hex_text] under the
      step [Key "hex"] when the string is not a hex text. *)

  val map : ('a -> 'b) -> 'a decoder -> 'b decoder
  (** [map f decoder] gives [f x] where [decoder] gives [x]. *)

  val check : ('a -> ('b, string) result) -> 'a decoder -> 'b decoder
  (** [check f decoder] gives [y] where [decoder] gives [x] and [f x] is [Ok y].
      It fails with [Invalid message] where [f x] is [Error message]. *)

  val fail : string -> 'a decoder
  (** [fail message] fails on every value with [Invalid message]. *)

  val bind : 'a decoder -> ('a -> 'b decoder) -> 'b decoder
  (** [bind decoder f] decodes a value with [decoder], and then decodes the same
      value with [f x], where [decoder] gives [x]. *)

  val ( let* ) : 'a decoder -> ('a -> 'b decoder) -> 'b decoder
  (** [( let* )] is {!bind}. *)

  val member : string -> 'a decoder -> 'a decoder
  (** [member key decoder] gives what [decoder] gives for the value of the
      member [key] of an object, and checks no other member. It fails with
      [Not_an_object] on other values, with [Missing_key] when the object has no
      member [key], and with the failure of [decoder] under the step [Key]. Use
      it to choose a decoder from one member, such as a kind, and then decode
      the whole object with {!object_}.

      @raise Invalid_argument when [key] is not valid UTF-8. *)

  type 'a members
  (** A decoder of the members of an object, which names the keys of the members
      that it reads. *)

  val required : string -> 'a decoder -> 'a members
  (** [required key decoder] reads the member [key], which the object must hold,
      with [decoder].

      @raise Invalid_argument when [key] is not valid UTF-8. *)

  val optional : string -> 'a decoder -> 'a option members
  (** [optional key decoder] reads the member [key] with [decoder] and gives
      [Some x] when the object holds the member, and [None] when it does not.

      @raise Invalid_argument when [key] is not valid UTF-8. *)

  val empty : unit members
  (** [empty] reads no member and gives [()]. [object_ empty] takes only the
      object with no member. A fold over keys can start from [empty]. *)

  val ( let+ ) : 'a members -> ('a -> 'b) -> 'b members
  (** [let+ x = members in f x] reads [members] and gives [f x]. *)

  val ( and+ ) : 'a members -> 'b members -> ('a * 'b) members
  (** [let+ x = a and+ y = b in ...] reads the members of [a] and of [b].

      @raise Invalid_argument when [a] and [b] name the same key. *)

  val object_ : 'a members -> 'a decoder
  (** [object_ members] gives what [members] gives for an object that holds only
      members that [members] names. It fails with [Not_an_object] on other
      values. On an object, it fails with [Unexpected_key] for the first key of
      the object, in key order, that [members] does not name. Otherwise it fails
      with the first failure of the members, in the order in which [members]
      names them: [Missing_key] for a required member that the object does not
      hold, or the failure of the decoder of a member under the step [Key]. *)
end
