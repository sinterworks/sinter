(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Make (Id : Map.OrderedType) = struct
  module Ids = Set.Make (Id)
  module Parents = Map.Make (Id)

  type 'e graph = Id.t -> (Id.t list, 'e) result

  (* @satisfies changes#give-commit-parents@r1
     A commit that the file `shallow` names has no parents; any other has the
     commits that its commit object names, in their order, with no commit
     added or left out. *)
  let parents ~named ~shallow = if shallow then [] else named

  let ancestry graph start =
    let rec walk known = function
      | [] -> Ok known
      | commit :: pending -> (
          if Parents.mem commit known then walk known pending
          else
            match graph commit with
            | Error e -> Error e
            | Ok parents ->
                walk
                  (Parents.add commit parents known)
                  (List.rev_append parents pending))
    in
    walk Parents.empty [ start ]

  (* @satisfies changes#give-merge-bases@r1
     The common ancestors are the commits of the ancestry of [b] that the
     ancestry of [a] holds. Every commit in the ancestry of a common ancestor
     is a common ancestor, so a common ancestor that another common ancestor
     reaches is a parent of a common ancestor other than itself, and the merge
     bases are the common ancestors that are no such parent. *)
  let merge_bases graph a b =
    Result.bind (ancestry graph a) (fun of_a ->
        Result.map
          (fun of_b ->
            let common = Parents.filter (fun c _ -> Parents.mem c of_a) of_b in
            let reached =
              Parents.fold
                (fun commit parents reached ->
                  List.fold_left
                    (fun reached parent ->
                      if Id.compare parent commit = 0 then reached
                      else Ids.add parent reached)
                    reached parents)
                common Ids.empty
            in
            List.filter_map
              (fun (commit, _) ->
                if Ids.mem commit reached then None else Some commit)
              (Parents.bindings common))
          (ancestry graph b))

  (* @satisfies changes#give-change-bases@r1
     The change of [h] has a base only when the default branch has a commit
     and [h] and that commit have exactly one merge base, and then that merge
     base is the base. The result is one option, so it gives one base or no
     base, never both. *)
  let change_base graph ~default h =
    match default with
    | None -> Ok None
    | Some d ->
        Result.map
          (function [ base ] -> Some base | _ -> None)
          (merge_bases graph h d)
end
