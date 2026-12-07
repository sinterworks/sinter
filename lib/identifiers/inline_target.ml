(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(* @satisfies identifiers#give-link-results@r1
   The target of an inline citation allows the revision `*` and external
   references whose namespace belongs to the binding. *)
let rules = { Grammar.any_revision = true }
let read binding target = Option.map fst (Grammar.single binding rules target)
