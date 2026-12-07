(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = {
  parts : Sinter_text.Text.t list;
  name : Sinter_text.Text.t;
  status : Status.t;
  file : Sinter_text.Text.t option;
  line : int option;
  duration : int option;
}
