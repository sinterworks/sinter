(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Run faults, as [dataflow#graph-execution@r1] defines them: the conditions
    that end a run of a dataflow graph with no finding results, no report
    notices, and no further durable change. *)

(** A run fault. *)
type t =
  | Invalid_input of { what : string; detail : string }
      (** an input of the run is not valid
          ([conformance#reject-invalid-inputs@r1]): [what] names the input, such
          as ["caller source map"], and [detail] says what is wrong with it *)
  | Newer_store_file of Sinter_paths.Path.t
      (** a newer object file at this path needs a newer release of the program
      *)
  | Broken_store_file of { path : Sinter_paths.Path.t; detail : string }
      (** the store file at [path] is broken, for the reason [detail] *)
  | Missing_part of { what : string; recovery_hint : string }
      (** the input lacks the part [what] that a result needs
          ([conformance#report-missing-parts@r1]); [recovery_hint] says how a
          person can supply it *)
  | Read_error of { path : Sinter_paths.Path.t option; detail : string }
      (** a read error at [path], when known: the system refused a permission,
          reported an input or output error, or offers no safe read operation *)
  | Resource_limit of { limit : string; where : string }
      (** the run reached the limit [limit] of the program, such as
          ["file descriptors"], at [where] *)
  | Store_apply_failed of {
      path : Sinter_paths.Path.t;
      error : Sinter_file_read.Store_fs.write_error;
      partial_writes_applied : bool;
    }
      (** the system refused or failed the write or deletion at [path] with
          [error] while the sink [store-write] applied its batch;
          [partial_writes_applied] is [true] when earlier writes or deletions of
          the batch changed the tree *)

val of_limit : Sinter_file_read.Store_fs.limit -> where:string -> t
(** [of_limit limit ~where] is the run fault [Resource_limit] of the limit
    [limit] at [where]: ["file descriptors"], ["memory"], ["file size"], or
    ["pathname length"]. *)
