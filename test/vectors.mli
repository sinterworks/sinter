(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The conformance vectors of a design, read from its sidecar file
    [../docs/designs/<design>.test-vectors.jsonl]. *)

type vector = {
  line : int;  (** the number of the vector line in the file, from 1 *)
  group : string;  (** the member [group] *)
  input : Yojson.Basic.t;  (** the member [input] *)
  result : string option;  (** the member [result], when the line has it *)
  values : Yojson.Basic.t option;
      (** the member [values], when the line has it *)
  needs : string list;
      (** the strings of the member [needs], or [[]] when the line has no member
          [needs] *)
}
(** One vector line. *)

type t
(** The lines of one sidecar file. A value reads and checks its file the first
    time that a function needs the lines. *)

val form_pin_schema : string -> string option
(** [form_pin_schema form] is [Some part] when [form] is a form pin
    [#<part>@<label>]: [part] matches the production [segment] and [label]
    matches the production [label] of the design [data-forms]. It is [None] for
    every other text, such as a pin with [=] in place of [@], or a label with a
    double quote or a backslash. *)

val read : string -> t
(** [read design] is the lines of the sidecar file of [design], such as
    ["text"]. [read] reads no file. The first test of {!group} or {!covers} that
    runs on the value, or the first call of {!vectors}, reads the file and
    splits it on LF only. That test or call raises [Sys_error] when the file
    cannot be read. It raises [Failure] with the number of the line when the
    file is not empty and does not end with a line feed, when a line is not a
    JSON object, when a line lacks [form], [group], or [input], when a line has
    neither [result] nor [values], when a line has a member other than [form],
    [group], [input], [result], [values], [note], and [needs], when [form],
    [group], [result], or [note] is not a string, when [form] is not a form pin,
    when [needs] is not an array of strings, or when two lines with one group
    have forms with different schema part names. Each later test or call raises
    the same exception. *)

val equal_json : Yojson.Basic.t -> Yojson.Basic.t -> bool
(** [equal_json a b] holds when [a] and [b] are the same JSON value, with the
    members of each object in any order. *)

type group_test
(** The test of one vector group. *)

val group :
  t ->
  name:string ->
  form:string ->
  ?needs:(string * bool) list ->
  ?skipped:(int * string list) list ->
  (vector -> Yojson.Basic.t) ->
  group_test
(** [group set ~name ~form ~needs ~skipped give] is the test of the group [name]
    of [set]. [needs] is the need names that the Conformance part gives, each
    with [true] when the test can make its need hold on this machine and [false]
    when it cannot; by default it is empty. A string of the member [needs] of a
    vector that [needs] does not hold stands for no need. The test skips each
    vector of the group that has a need that the test cannot make hold, and
    prints the number of the line of the vector and each such need name.
    [skipped] is the skips that this machine must make: each the number of the
    line of a vector and its need names that the test cannot make hold, in the
    order of the lines; by default it is empty. For each other vector of the
    group, [give vector] is what the code under test gives for [vector.input],
    in the form of the vector: an object with the member [result], when the
    group has results, and the member [values]. A member that the vector line
    lacks is left out of the comparison. The test fails when a vector of the
    group has a form other than the form pin [form], when the group holds no
    vector, when the skips differ from [skipped], or when [give] gives another
    JSON value for one or more of the vectors; the message names each such
    vector, what it holds, and what [give] gave, or the exception that [give]
    raised. *)

val vectors : t -> string -> vector list
(** [vectors set name] is the vectors of the group [name] of [set], in the order
    of their lines. It raises the exceptions of {!read}. *)

val tests : string -> group_test list -> unit Alcotest.test_case list
(** [tests design groups] is one test case for each of [groups]. [design] names
    the test cases. *)

val covers : string -> t -> group_test list -> unit Alcotest.test_case
(** [covers design set groups] is a test case that fails unless [groups] holds
    exactly one test for each group of [set], in any order. *)
