(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = {
  kind : Sinter_identifiers.Kind_word.t;
  name : Sinter_text.Text.t;
  design : Sinter_text.Text.t option;
  specification : Sinter_text.Text.t option;
  slug_owner : bool;
  label : Sinter_text.Text.t option;
  in_force : bool;
}
