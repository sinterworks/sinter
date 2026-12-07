(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The conformance vectors of a design, read from its sidecar file
    [../docs/designs/<design>.test-vectors.jsonl] with
    [Sinter_test_vectors.Test_vector_set.read], and run group by group.

    The reader takes only form pins of the form [#<part>@<label>], as the design
    [data-forms@r1] defines them, and checks that the vector lines of one group
    share one schema part name. *)

open Sinter_text
open Sinter_test_vectors

type t
(** The test-vector set of one sidecar file. A value reads and checks its file
    the first time that a function needs the lines. *)

val read : string -> t
(** [read design] is the test-vector set of the sidecar file of [design], such
    as ["findings"] or ["data-forms.json"]. [read] reads no file. The first test
    of {!group} or {!covers} that runs on the value, or the first call of
    {!vectors} or {!set}, reads the file. That test or call raises [Sys_error]
    when the file cannot be read, and [Failure] with the number of the line and
    the error when the file is not a test-vector set. Each later test or call
    raises the same exception. *)

val set : t -> Test_vector_set.t
(** [set vectors] is the test-vector set of the file. It raises the exceptions
    of {!read}. *)

val vectors : t -> string -> Test_vector_set.vector list
(** [vectors set name] is the vectors of the group [name], in their order. It
    raises the exceptions of {!read}. *)

(** {1 JSON values for the answers} *)

val string : string -> Sinter_json.t
(** [string bytes] is the JSON string of the text whose UTF-8 encoding is
    [bytes]. It raises [Invalid_argument] when [bytes] is not valid UTF-8. *)

val text : Text.t -> Sinter_json.t
(** [text t] is the JSON string of [t]. *)

val integer : int -> Sinter_json.t
(** [integer k] is the JSON number of [k]. It raises [Invalid_argument] when [k]
    is not a JSON integer. *)

val object_ : (string * Sinter_json.t) list -> Sinter_json.t
(** [object_ members] is the object of [members]. It raises [Invalid_argument]
    when two members have one key. *)

val member : string -> Sinter_json.t -> Sinter_json.t
(** [member key value] is the value of the member [key] of the object [value].
    It fails the test when [value] is not an object or has no such member. *)

val member_opt : string -> Sinter_json.t -> Sinter_json.t option
(** [member_opt key value] is the value of the member [key] of the object
    [value], or [None] when it has none. It fails the test when [value] is not
    an object. *)

val members : Sinter_json.t -> (Text.t * Sinter_json.t) list
(** [members value] is the members of the object [value]. It fails the test when
    [value] is not an object. *)

val elements : Sinter_json.t -> Sinter_json.t list
(** [elements value] is the elements of the array [value]. It fails the test
    when [value] is not an array. *)

val to_text : Sinter_json.t -> Text.t
(** [to_text value] is the text of the JSON string [value]. It fails the test
    when [value] is not a string. *)

val to_int : Sinter_json.t -> int
(** [to_int value] is the whole number of the JSON number [value]. It fails the
    test when [value] is not an integer. *)

val print : Sinter_json.t -> string
(** [print value] is the canonical byte sequence of [value], for messages. *)

(** {1 Groups} *)

type answer = { result : string option; values : Sinter_json.t }
(** What the code under test gives for the input of a vector: the result, when
    the group has results and the code gives one, and the values. *)

type group_test
(** The test of one vector group. *)

val group :
  t ->
  name:string ->
  form:string ->
  ?needs:(string * bool) list ->
  ?skipped:(int * string list) list ->
  (Test_vector_set.vector -> answer) ->
  group_test
(** [group set ~name ~form ~needs ~skipped give] is the test of the group [name]
    of [set]. [needs] maps each valid need name of the group to [true] when the
    need holds in this environment and [false] when it does not; by default it
    is empty. The test skips each vector whose [needs] holds a name mapped to
    [false], and checks that the skipped lines and their unmet need names equal
    [skipped] (empty by default). The test fails when a vector of the group has
    a form other than the form pin [form], when a vector names a need not listed
    in [needs], when the group holds no vector, when the skipped vectors differ
    from [skipped], or when, for one or more remaining vectors, [give] gives a
    result other than the member [result] of the vector, values that are not the
    JSON value of the member [values], or raises. A member that the vector line
    lacks is left out of the comparison. The message names each such vector by
    the number of its line, what it holds, and what [give] gave. *)

val tests : string -> group_test list -> unit Alcotest.test_case list
(** [tests design groups] is one test case for each of [groups]. *)

val covers : string -> t -> group_test list -> unit Alcotest.test_case
(** [covers design set groups] is a test case that fails unless [groups] holds
    exactly one test for each group of [set], in any order. *)
