(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

include Name_word

let core word = Result.get_ok (Option.to_result ~none:() (of_string word))
let finding = core "finding"
let report = core "report"
let store_write = core "store-write"
let active_streams = core "active-streams"

let is_reserved_sink name =
  List.exists (equal name) [ finding; report; store_write ]
