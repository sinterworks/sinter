(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Agent executions, as [object-store#agent-marker@r1] defines them under a
    binding of the parameter [agent-markers]. The library reads no environment:
    the caller gives the names of the environment variables of the process. *)

val is_agent_execution :
  markers:string list option -> variable_names:string list -> bool
(** [is_agent_execution ~markers ~variable_names] is [true] when [markers] is
    [Some names] and an element of [variable_names] equals an element of
    [names], whatever the value of that variable. It is [false] when [markers]
    is [None], the unbound parameter. *)
