(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type piece =
  | Text_piece of Sinter_text.Text.t
  | Placeholder_piece of Sinter_text.Text.t

type t = {
  id : Sinter_text.Text.t;
  path : Sinter_paths.Path.t;
  suite : bool;
  names : piece list list;
}
