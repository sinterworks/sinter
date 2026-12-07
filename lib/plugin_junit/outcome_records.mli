(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The records of the stream [test-outcomes]. *)

open Sinter_findings

val evidence : tree:Slot_name.t -> imports:int -> Sinter_json.t
(** [evidence ~tree ~imports] is the evidence marker record of the tree slot
    [tree] whose evidence holds [imports] imports: the members [record]
    (["evidence"]), [tree], [has-evidence] ([true] when [imports] is more than
    0), and [import-count].

    @raise Invalid_argument when [imports] is negative. *)

val test :
  tree:Slot_name.t ->
  id:Sinter_text.Text.t ->
  path:Sinter_paths.Path.t ->
  ids:Sinter_text.Text.t array ->
  Outcomes.evaluation ->
  int ->
  Sinter_json.t
(** [test ~tree ~id ~path ~ids evaluation i] is the test outcome record of the
    test at position [i] of [evaluation], whose test ID is [id] and whose file
    is at [path]: the members [record] (["test"]), [tree], [test-id], [path],
    [outcome], [ambiguous], and [sources]. A narrowing triple of a source names
    its test by the element of [ids] at its position.

    @raise Invalid_argument
      when [i] or a position of a triple is not a position of the tests, or a
      number is greater than [Sinter_json.max_integer]. *)
