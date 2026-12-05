(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Ids = Map.Make (Content_id)
module Id_set = Set.Make (Content_id)

module Pairs = Set.Make (struct
  type t = Content_id.t * Content_id.t

  let compare (a1, b1) (a2, b2) =
    match Content_id.compare a1 a2 with 0 -> Content_id.compare b1 b2 | c -> c
end)

type t = {
  accepted_voids : Id_set.t;
  counting_voids : Id_set.t;
  withdrawn : Id_set.t;
  accepted_judgments : Id_set.t;
  counting_judgments : Id_set.t;
  latest : Object.t list Ids.t;
}

let index objects =
  List.fold_left
    (fun map o -> Ids.add (Object.content_id o) o map)
    Ids.empty objects

let judgment o =
  match Object.view o with
  | Approval { by; judges; revises } | Decline { by; judges; revises } ->
      Some (by, judges, revises)
  | _ -> None

let revises_of o =
  match Object.view o with
  | Approval { revises; _ } | Decline { revises; _ } -> Some revises
  | Extension { edges = Some edges; _ } ->
      Some
        (List.filter_map
           (fun (e : Edge.t) ->
             match e.kind with Revises -> Some e.target | _ -> None)
           edges)
  | _ -> None

(* @cites {ontology#object-withdrawal@r1, object-store#accepted-record@r1}
   A void is accepted when the set of objects `U` does not hold the object
   that it withdraws, or holds an object whose `revises` targets the void
   copies exactly when that object is an `"approval"`, a `"decline"`, or an
   extension record with `v` equal to 1. Both lists of `revises` targets
   follow the order of the member `edges`, which is code point order without
   duplicates, so the two sets are equal exactly when the two lists are equal. *)
let void_ok universe ~withdraws ~revises =
  match Ids.find_opt withdraws universe with
  | None -> true
  | Some x -> (
      match revises_of x with
      | Some copied -> List.equal Content_id.equal copied revises
      | None -> true)

let is_judgment_target id =
  match Content_id.object_kind id with
  | Some (Object_kind.Core (Approval | Decline)) -> true
  | _ -> false

(* @satisfies ontology#compute-states-from-artifacts@r1
   Every set below is a function of the objects, the base objects, and the
   persons only: no state reads the order of the lists, `ts`, `subject`,
   `reason`, or an unlisted member, and `by` matters only through
   `Persons.includes`. *)
(* @cites {
       ontology#{object-withdrawal@r1, void-statement@r1, judgment@r1, topic@r1},
       approval#{judgment-acceptance-rule@r1, latest-judgment@r1},
   }
   A judgment is accepted when each of its `revises` targets is a judgment of
   `T` with the same `judges` target or is withdrawn by a counting void. It
   counts when it is also not withdrawn and by a listed person. A counting
   judgment is replaced when a counting judgment of the same topic revises it,
   or when a counting void that withdraws a judgment copies a `revises` edge
   to it. *)
let evaluate ~persons ~objects ~base =
  let held = index objects in
  let universe =
    Ids.union
      (fun _ own _ -> Some own)
      held
      (index (Option.value base ~default:[]))
  in
  let voids =
    Ids.filter_map
      (fun _ o ->
        match Object.view o with
        | Void { by; withdraws; revises } -> Some (by, withdraws, revises)
        | _ -> None)
      held
  in
  let accepted_voids =
    Ids.filter
      (fun _ (_, withdraws, revises) -> void_ok universe ~withdraws ~revises)
      voids
  in
  let counting_voids =
    Ids.filter (fun _ (by, _, _) -> Persons.includes persons by) accepted_voids
  in
  let withdrawn =
    Ids.fold
      (fun _ (_, w, _) set -> Id_set.add w set)
      counting_voids Id_set.empty
  in
  let replaced_by_voids =
    Ids.fold
      (fun _ (_, w, revises) set ->
        if is_judgment_target w then
          List.fold_left (fun set c -> Id_set.add c set) set revises
        else set)
      counting_voids Id_set.empty
  in
  let judgments =
    Ids.filter_map
      (fun _ o ->
        Option.map
          (fun (by, judges, revises) -> (o, by, judges, revises))
          (judgment o))
      held
  in
  let accepted_judgments =
    Ids.filter
      (fun _ (_, _, judges, revises) ->
        List.for_all
          (fun c ->
            Id_set.mem c withdrawn
            ||
            match Option.bind (Ids.find_opt c held) judgment with
            | Some (_, other, _) -> Content_id.equal other judges
            | None -> false)
          revises)
      judgments
  in
  let counting_judgments =
    Ids.filter
      (fun id (_, by, _, _) ->
        (not (Id_set.mem id withdrawn)) && Persons.includes persons by)
      accepted_judgments
  in
  let replaced =
    Ids.fold
      (fun _ (_, _, judges, revises) set ->
        List.fold_left (fun set c -> Pairs.add (judges, c) set) set revises)
      counting_judgments Pairs.empty
  in
  let latest =
    Ids.fold
      (fun id (o, _, judges, _) map ->
        if Pairs.mem (judges, id) replaced || Id_set.mem id replaced_by_voids
        then map
        else
          Ids.update judges
            (fun found -> Some (o :: Option.value found ~default:[]))
            map)
      counting_judgments Ids.empty
  in
  let keys map =
    Ids.fold (fun id _ set -> Id_set.add id set) map Id_set.empty
  in
  {
    accepted_voids = keys accepted_voids;
    counting_voids = keys counting_voids;
    withdrawn;
    accepted_judgments = keys accepted_judgments;
    counting_judgments = keys counting_judgments;
    latest = Ids.map List.rev latest;
  }

let void_accepted s o = Id_set.mem (Object.content_id o) s.accepted_voids
let void_counts s o = Id_set.mem (Object.content_id o) s.counting_voids
let withdrawn s id = Id_set.mem id s.withdrawn

let judgment_accepted s o =
  Id_set.mem (Object.content_id o) s.accepted_judgments

let judgment_counts s o = Id_set.mem (Object.content_id o) s.counting_judgments
let latest s topic = Option.value (Ids.find_opt topic s.latest) ~default:[]

(* @cites ontology#conflict@r1
   A conflict holds when the latest statements of a topic hold both an
   `"approval"` and a `"decline"`. *)
let conflict s topic =
  let statements = latest s topic in
  let has p = List.exists (fun o -> p (Object.view o)) statements in
  has (function Object.Approval _ -> true | _ -> false)
  && has (function Object.Decline _ -> true | _ -> false)
