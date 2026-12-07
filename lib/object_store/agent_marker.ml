(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(* @satisfies object-store#write-no-agent-statements@r1
   An execution is an agent execution when an environment variable of the
   process has a name of the bound `agent-markers`; with no binding, no
   execution is. *)
let is_agent_execution ~markers ~variable_names =
  match markers with
  | Some names -> List.exists (fun name -> List.mem name names) variable_names
  | None -> false
