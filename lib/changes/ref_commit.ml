(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type 'id target = Commit of 'id | Other | Ref of string
type ('id, 'e) refs = string -> ('id target option, 'e) result

module Names = Set.Make (String)

(* @satisfies changes#give-ref-commits@r1
   A ref resolves through the refs that it names in turn: a commit is its
   commit, and another git object, a name of no ref, or a name that the
   chain already named gives no commit. The result is one option, so it
   gives one commit of the ref or that the ref has no commit, never
   both. *)
let resolve refs target =
  let rec follow seen = function
    | Commit c -> Ok (Some c)
    | Other -> Ok None
    | Ref name -> (
        if Names.mem name seen then Ok None
        else
          match refs name with
          | Error e -> Error e
          | Ok None -> Ok None
          | Ok (Some next) -> follow (Names.add name seen) next)
  in
  follow Names.empty target

let commit refs name = resolve refs (Ref name)

(* @satisfies changes#give-head-commits@r1
   The head commit is the commit to which HEAD resolves, from what HEAD
   points to or names, as any ref resolves. The result is one option, so it
   gives one head commit or that the working tree has none, never both. *)
let head_commit refs head = resolve refs head
