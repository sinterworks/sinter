(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Int_set = Set.Make (Int)

type t = Int_set.t

let empty = Int_set.empty
let of_list = Int_set.of_list
let elements = Int_set.elements
let is_empty = Int_set.is_empty
let mem = Int_set.mem
let add = Int_set.add
let union = Int_set.union
let diff = Int_set.diff
let disjoint = Int_set.disjoint
let subset = Int_set.subset
let equal = Int_set.equal

let innermost candidates thing =
  if is_empty thing then None
  else
    let holders = List.filter (fun (_, s) -> subset thing s) candidates in
    let mins =
      List.filter
        (fun (_, s) -> List.for_all (fun (_, other) -> subset s other) holders)
        holders
    in
    match mins with [ (x, _) ] -> Some x | _ -> None
