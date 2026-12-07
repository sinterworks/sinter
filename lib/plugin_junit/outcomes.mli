(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Test outcomes and outcome sources across the imports of the evidence for a
    tree, as the specification [outcomes] of [junit@r1] defines them.

    The caller gives the tests of the tree as an array; a test is named by its
    position in that array. The caller gives the imports that are given for the
    tree, each once for each time it is given, in import order. Each report file
    of each import has a report read result. *)

(** An outcome in an import or in the evidence for a tree. *)
type outcome =
  | Passed  (** ["passed"] *)
  | Failed  (** ["failed"] *)
  | Not_run  (** ["not run"] *)

type test = {
  path : Sinter_paths.Path.t;  (** the valid path of the file of the test *)
  name : Sinter_json.t;  (** the test-name of the test *)
  suite : bool;  (** [true] when the test node is a test suite *)
  enclosing : int list;
      (** the positions of the tests whose test nodes are the test suites that
          enclose the test node of this test, in its file *)
}
(** A test of the tree. Two tests are alike when their paths, their names
    ({!Sinter_json.equal}), and their [suite] are equal. *)

type report_result = {
  name : Sinter_text.Text.t;  (** the name of the test result *)
  status : Status.t;  (** the status of the test result *)
  file : Sinter_text.Text.t option;  (** the file, when it has one *)
  links : int list;
      (** the positions of the tests whose path, name, and kind equal those of
          the test entry of a result link of the test result *)
}
(** A test result of a reading of a report file. *)

(** The reading result of a report file, with its test results. *)
type reading =
  | Unreadable  (** ["unreadable"] *)
  | Bound of report_result list
      (** ["bound"], with the test results in order *)

type report = { hash : Sinter_hashes.Hash.t; reading : reading }
(** A report file of an import: the hash of its report content and its reading.
*)

type triple = { report : int; result : int; test : int }
(** A triple of a narrowing: the 1-based number of a report file, the 1-based
    number of a test result in the reading of that file, and the position of a
    test. *)

type import = { reports : report list; narrowing : triple list }
(** An import: its report files in order, and its narrowing. The narrowing is a
    set: two equal triples count as one triple. *)

type contributing = {
  report_number : int;  (** the number of the report file *)
  report : Sinter_hashes.Hash.t;  (** the hash of its report content *)
  n : int;  (** the number of the test result *)
  name : Sinter_text.Text.t;  (** the name of the test result *)
  status : Status.t;  (** the status of the test result *)
}
(** A contributing test result of an outcome source. *)

type source = {
  files : (Sinter_hashes.Hash.t * bool) list;
      (** for each report file of the import, in order: the hash of its report
          content, and [true] when its reading result is ["bound"] *)
  outcome : outcome;  (** the outcome of the test in the import *)
  narrowing : triple list;
      (** the triples of the narrowing that stand for a pair of a test result
          and the test, a test that it encloses, or a test alike to one of
          these, each once, sorted by [report], then [result], then [test] *)
  results : contributing list;
      (** the contributing test results, by report number and then by number *)
}
(** An outcome source: one for each import. *)

type evaluation
(** The outcomes, the ambiguous-result statuses, and the sources of every test
    of a tree. *)

(** Why the imports give no outcome. *)
type error =
  | Invalid_narrowing of { import : int }
      (** the narrowing of the import at this 1-based position is not valid *)

val evaluate : test array -> import list -> (evaluation, error) result
(** [evaluate tests imports] is the evaluation of [tests] in the evidence
    [imports]. It is [Error] for the first import whose narrowing is not valid:
    a triple stands for no pair of a test result and a test, a pair is not
    linked, or a test result of a pair is linked to no test that is not alike to
    a test that a triple pairs with it.

    @raise Invalid_argument
      when a position in [enclosing], in [links], or in a triple is not a
      position of [tests]. *)

val has_evidence : evaluation -> bool
(** [has_evidence e] is [true] when the evidence holds at least one import. *)

val outcome : evaluation -> int -> outcome
(** [outcome e i] is the outcome of the test at position [i] in the evidence for
    the tree.

    @raise Invalid_argument when [i] is not a position of the tests. *)

val ambiguous : evaluation -> int -> bool
(** [ambiguous e i] is [true] when the test at position [i] has an ambiguous
    result in at least one import.

    @raise Invalid_argument when [i] is not a position of the tests. *)

val sources : evaluation -> int -> source list
(** [sources e i] is the sources of the outcome of the test at position [i], one
    for each import, in import order.

    @raise Invalid_argument when [i] is not a position of the tests. *)

val outcome_to_string : outcome -> string
(** [outcome_to_string o] is the word of [o], such as ["not run"]. *)
