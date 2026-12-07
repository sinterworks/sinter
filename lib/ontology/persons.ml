(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Names = Set.Make (String)

type t = Unbound | Listed of Names.t

let unbound = Unbound
let listed names = Listed (Names.of_list (List.map Text.encode names))

(* @cites {ontology#topic@r1, approval#listed-person@r1}
   With no binding, every `by` counts. Under a binding, only a `by` equal as a
   text to an element counts, so the empty binding lets nobody count. *)
let includes persons by =
  match persons with
  | Unbound -> true
  | Listed names -> Names.mem (Text.encode by) names
