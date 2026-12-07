(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Runs of the [git] executable with a fixed argument prefix and environment.

    Each run starts [git] directly with [Unix.create_process_env], with no
    shell. The arguments of every run start with the options that turn off a
    pager, a lazy fetch, replacement refs, optional locks, the file system
    monitor, hooks, every transport protocol, the command for alternate refs,
    and the untracked cache. *)

type t
(** The [git] executable, its environment, and the arguments that follow the
    fixed options in every run. *)

type failure = {
  arguments : string list;  (** the arguments after the fixed options *)
  status : Unix.process_status;  (** the status of the process *)
  stderr : string;  (** the bytes of its standard error *)
}
(** A run that did not exit with status 0. A process that cannot start has the
    status [WEXITED 127] and the message of the system as [stderr]. *)

val make : git:string -> environment:string array -> string list -> t
(** [make ~git ~environment arguments] is the [git] executable at the absolute
    pathname [git] with the environment [environment], whose runs take
    [arguments] after the fixed options. *)

val run : t -> string list -> (string, failure) result
(** [run git arguments] runs [git] with [arguments], with [/dev/null] as
    standard input, and gives the bytes of its standard output when it exits
    with status 0. It reads standard output and standard error together, so a
    full pipe does not block the process. It waits for the process to end on
    every path. *)

type batch
(** A running [git cat-file --batch-command] process. The owner closes it with
    {!close}. *)

val start_batch : t -> (batch, failure) result
(** [start_batch git] starts [git cat-file --batch-command], whose standard
    error goes to [/dev/null]. Its standard input is one end of a pair of
    connected sockets, and the requests go through the other end. *)

val ask : batch -> string -> (string, failure) result
(** [ask batch command] writes [command] and a line feed to the process and
    gives the next line of its answer, without the line feed. A process that
    ends, or a write that fails, gives an error. The write raises no signal
    [SIGPIPE], and [ask] changes no state of the program, such as the handling
    of a signal. *)

val take : batch -> int -> (string, failure) result
(** [take batch size] gives the next [size] bytes of the answer and reads the
    line feed after them. *)

val close : batch -> unit
(** [close batch] ends the input of the process and waits for the process to
    end. *)
