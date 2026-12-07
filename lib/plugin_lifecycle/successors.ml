(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Int_set = Set.Make (Int)

type edge = { source : int; cited : int; effective : bool }
type t = { in_force : bool array; direct_replacers : int list array }

let check_index count idx =
  if idx < 0 || idx >= count then
    invalid_arg "Successors: an item index is outside the declared items"

let compute ~in_force ~edges =
  let count = Array.length in_force in
  let direct_replacers = Array.make count [] in
  List.iter
    (fun (e : edge) ->
      check_index count e.source;
      check_index count e.cited;
      if e.effective then
        direct_replacers.(e.cited) <- e.source :: direct_replacers.(e.cited))
    edges;
  { in_force = Array.copy in_force; direct_replacers }

(* @satisfies lifecycle#give-successors@r1
   Starting from a retired item, the traversal follows effective direct
   replacements through retired intermediates and stops at each in-force item,
   returning every reached in-force successor once in ascending index order. *)
let of_item graph item =
  let count = Array.length graph.in_force in
  check_index count item;
  if graph.in_force.(item) then []
  else
    let visited = Array.make count false in
    let rec walk found = function
      | [] -> Int_set.elements found
      | u :: rest ->
          let found, next =
            List.fold_left
              (fun (found, stack) v ->
                if graph.in_force.(v) then (Int_set.add v found, stack)
                else if visited.(v) then (found, stack)
                else (
                  visited.(v) <- true;
                  (found, v :: stack)))
              (found, rest) graph.direct_replacers.(u)
          in
          walk found next
    in
    walk Int_set.empty [ item ]

let has_successor graph item =
  match of_item graph item with [] -> false | _ :: _ -> true
