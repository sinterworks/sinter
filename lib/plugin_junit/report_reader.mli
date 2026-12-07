(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** JUnit recognition and JUnit readings of report contents, as
    [junit#junit-recognition@r1] and [junit#junit-reader-result@r1] define them.

    A report content is a byte sequence, an OCaml [string]. Each function reads
    the XML document solely from that byte sequence, and it reads no file and no
    network resource that the document names. Each function ends: it gives a
    result or a {!Limit.t}. *)

(** A JUnit recognition result. *)
type recognition =
  | Recognized  (** ["recognized"] *)
  | Not_recognized  (** ["not recognized"] *)

val recognize : Runner_data.t -> string -> recognition
(** [recognize data bytes] is [Recognized] when [bytes] is a JUnit XML report
    and either the member [recognize] of [data] is empty or at least one of its
    members applies to the root element, and [Not_recognized] otherwise. *)

type entries
(** Test entries with their patterns under one runner data. *)

val entries : Runner_data.t -> Test_entry.t list -> (entries, Limit.t) result
(** [entries data tests] is [tests] with the patterns of each under [data]
    ({!Name_pattern.make}). It is [Error Pattern_test] when a pattern test
    reaches a limit.

    @raise Invalid_argument
      when two elements of [tests] have equal ids, or when an element has no
      name. *)

(** A JUnit reading. *)
type reading =
  | Unreadable  (** the report content is not a JUnit XML report *)
  | Bound of {
      results : Test_result.t list;
          (** one test result for each case element, in document order *)
      links : (int * Sinter_text.Text.t) list;
          (** each result link [(n, id)]: the test result at 1-based index [n]
              of [results] and the test entry whose id is [id], sorted by [n]
              and then by the code point order of [id] *)
    }  (** the report content is a JUnit XML report *)

val read : entries -> string -> (reading, Limit.t) result
(** [read entries bytes] is the JUnit reading of [bytes] against [entries]. A
    test result with name parts has a result link to each entry that keeps
    through path filtering and that has a pattern which its name parts match. It
    is [Error Number_size] when a line or a duration of a test result is greater
    than [Sinter_json.max_integer]. *)
