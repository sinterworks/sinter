(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The terminal sink [finding], as [dataflow#evaluate-finding-sink@r1] defines
    it. *)

open Sinter_findings

type t
(** The findings that the sink accepted so far. *)

val empty : t
(** [empty] holds no finding. *)

val add :
  t -> producer:Node_name.t -> Finding_parts.t -> (t, Run_fault.t) result
(** [add sink ~producer finding] is the sink after the emission of [finding] by
    [producer]. It is [Error (Invalid_input _)] when [producer] is an extension
    node and the class of [finding] is not an extension class of its namespace,
    or when [sink] holds a different finding of the same finding ID and the same
    tree, or of the same finding ID and no tree. An equal finding collapses with
    the one that [sink] holds. The result does not depend on the order of the
    emissions. *)

val findings : t -> Finding_parts.t list
(** [findings sink] is each distinct finding of [sink] once, in the code point
    order of the canonical forms of their finding records. *)
