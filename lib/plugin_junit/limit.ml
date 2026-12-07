(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = Pattern_compile | Pattern_test | Number_size

let to_string = function
  | Pattern_compile -> "placeholder pattern size"
  | Pattern_test -> "placeholder pattern work"
  | Number_size -> "number size"
