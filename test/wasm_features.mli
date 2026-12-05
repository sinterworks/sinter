(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** WebAssembly modules, as bytes, for the tests of which features the engine
    compiles. *)

val core_2_features : (string * string) list
(** One valid module for each feature of Core 2.0 beyond the first version of
    WebAssembly, each with the name of the feature. The [sinter_interface] of
    each runs code of the feature and gives 1 only when each value that the code
    computes is the one that Core 2.0 defines. *)

val later_proposals : (string * string) list
(** For each proposal of WebAssembly that came after Core 2.0, other than
    multiple memories, a byte sequence that is a valid module except for one
    construct of the proposal, with the name of the proposal. Core 2.0 makes
    each of them not valid. *)
