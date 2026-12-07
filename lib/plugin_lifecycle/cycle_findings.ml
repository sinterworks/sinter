(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_ontology
open Sinter_findings

type item = {
  name : Text.t;
  path : Sinter_paths.Path.t;
  location : Location.t option;
}

type edge = { kind : Citation.kind; fits : bool; source : int; cited : int }

module Item_set = Set.Make (struct
  type t = item

  let compare a b =
    match Text.compare a.name b.name with
    | 0 -> (
        match Sinter_paths.Path.compare a.path b.path with
        | 0 -> Option.compare Location.compare a.location b.location
        | c -> c)
    | c -> c
end)

let text_of_utf8 s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Cycle_findings: invalid UTF-8 constant"

let cycle_class =
  match Class_slug.of_text (text_of_utf8 "cycle") with
  | Some slug -> slug
  | None -> invalid_arg "Cycle_findings: invalid class slug"

let cycle_message =
  match
    Message.of_text
      (text_of_utf8
         "The declared item is part of a cycle of supersedes or refines edges.")
  with
  | Ok msg -> msg
  | Error _ -> invalid_arg "Cycle_findings: invalid message"

let is_cycle_edge_kind = function
  | Citation.Supersedes | Citation.Refines -> true
  | Citation.Cites | Citation.Satisfies | Citation.Verifies -> false

let check_index count idx =
  if idx < 0 || idx >= count then
    invalid_arg "Cycle_findings.compute: an item index is outside the items"

let compute_sccs n adj rev_adj =
  let visited = Array.make n false in
  let order = ref [] in
  let rec dfs1 = function
    | [] -> ()
    | (true, v) :: rest ->
        order := v :: !order;
        dfs1 rest
    | (false, v) :: rest ->
        if visited.(v) then dfs1 rest
        else (
          visited.(v) <- true;
          let next =
            List.fold_left
              (fun acc w -> (false, w) :: acc)
              ((true, v) :: rest) adj.(v)
          in
          dfs1 next)
  in
  for v = 0 to n - 1 do
    if not visited.(v) then dfs1 [ (false, v) ]
  done;
  let seen = Array.make n false in
  let rec dfs2 acc = function
    | [] -> acc
    | u :: rest ->
        let next =
          List.fold_left
            (fun stack w ->
              if seen.(w) then stack
              else (
                seen.(w) <- true;
                w :: stack))
            rest rev_adj.(u)
        in
        dfs2 (u :: acc) next
  in
  List.fold_left
    (fun acc v ->
      if seen.(v) then acc
      else (
        seen.(v) <- true;
        dfs2 [] [ v ] :: acc))
    [] !order

let finding_of_anchor ~tree (anchor : item) =
  let subject =
    match Subject.of_text anchor.name with
    | Ok s -> s
    | Error _ ->
        invalid_arg "Cycle_findings.compute: an anchor name is not a subject"
  in
  match
    Finding_parts.make ~tree:(Some tree) ~class_slug:cycle_class ~subject
      ~message:cycle_message ~location:anchor.location ~mark:None ~related:[]
      ~ackable:false
  with
  | Ok finding -> (subject, anchor.location, finding)
  | Error _ -> invalid_arg "Cycle_findings: invalid finding parts"

let compare_entry (s1, l1, _) (s2, l2, _) =
  match Subject.compare s1 s2 with
  | 0 -> Option.compare Location.compare l1 l2
  | c -> c

(* @satisfies lifecycle#give-cycle-findings@r1
   Iterative Kosaraju strongly connected components find every maximal cycle of
   fitting supersedes and refines edges, select the lowest-named anchor in code
   point order, and emit one cycle finding when the anchor file is not
   historical. *)
let compute ~tree ~historical_paths items edges =
  let n = Array.length items in
  let adj = Array.make n [] in
  let rev_adj = Array.make n [] in
  let self_loop = Array.make n false in
  List.iter
    (fun (e : edge) ->
      check_index n e.source;
      check_index n e.cited;
      if e.fits && is_cycle_edge_kind e.kind then
        if Int.equal e.source e.cited then self_loop.(e.source) <- true
        else (
          adj.(e.source) <- e.cited :: adj.(e.source);
          rev_adj.(e.cited) <- e.source :: rev_adj.(e.cited)))
    edges;
  let components = compute_sccs n adj rev_adj in
  List.filter_map
    (fun comp ->
      let is_cycle =
        match comp with [ single ] -> self_loop.(single) | _ -> true
      in
      if not is_cycle then None
      else
        let member_set =
          List.fold_left
            (fun set idx -> Item_set.add items.(idx) set)
            Item_set.empty comp
        in
        let anchor = Item_set.min_elt member_set in
        if Historical_paths.is_historical historical_paths anchor.path then None
        else Some (finding_of_anchor ~tree anchor))
    components
  |> List.sort compare_entry
  |> List.map (fun (_, _, f) -> f)
