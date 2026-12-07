(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

let candidates ~upstream branch =
  let name = Text.encode (Branch_name.to_text branch) in
  let first =
    match upstream with
    | Upstream.Upstream ref_name -> [ ref_name ]
    | Upstream.No_upstream | Upstream.Unspecified -> []
  in
  first @ [ "refs/heads/" ^ name; "refs/remotes/origin/" ^ name ]

(* @satisfies changes#give-default-branch-commits@r1
   Under a binding that is a branch name, the first of the upstream, the
   branch, and the remote-tracking branch of `origin` that exists decides,
   and its commit, or its lack of one, is the result. The result is one
   option, so it gives one commit of the default branch or that the default
   branch has no commit, never both. *)
let commit ~upstream ~refs branch =
  let rec first = function
    | [] -> Ok None
    | ref_name :: later -> (
        match refs ref_name with
        | Error e -> Error e
        | Ok None -> first later
        | Ok (Some _) -> Ref_commit.commit refs ref_name)
  in
  first (candidates ~upstream branch)
