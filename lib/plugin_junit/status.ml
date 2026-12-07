(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = Pass | Fail | Error | Skip

let to_string = function
  | Pass -> "pass"
  | Fail -> "fail"
  | Error -> "error"
  | Skip -> "skip"

let of_string = function
  | "pass" -> Some Pass
  | "fail" -> Some Fail
  | "error" -> Some Error
  | "skip" -> Some Skip
  | _ -> None
