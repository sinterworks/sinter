(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type mode = Regular | Executable | Symbolic_link | Submodule

let mode_of_text = function
  | "100644" | "100664" -> Some Regular
  | "100755" -> Some Executable
  | "120000" -> Some Symbolic_link
  | "160000" -> Some Submodule
  | _ -> None

type 'id head_entry = { path : string; mode : mode; id : 'id }

type 'id index_entry = {
  path : string;
  mode : mode;
  id : 'id;
  stage : int;
  skip_worktree : bool;
  assume_unchanged : bool;
}

type ('id, 'e) submodule = {
  head : unit -> ('id option, 'e) result;
  dirty : unit -> (bool, 'e) result;
}

module Paths = Map.Make (String)

let ( let* ) = Result.bind

let rec any f = function
  | [] -> Ok false
  | x :: rest -> (
      match f x with
      | Ok false -> any f rest
      | (Ok true | Error _) as found -> found)

(* @satisfies changes#give-uncommitted-work@r1
   Condition 1: an entry of a stage other than 0 counts, and otherwise the
   stage-0 entries and the head entries must agree in every byte path,
   normalized mode, and blob or commit. *)
let index_differs ~equal_id ~head ~index =
  List.exists (fun (entry : _ index_entry) -> entry.stage <> 0) index
  ||
  let of_head =
    List.fold_left
      (fun map ({ path; mode; id } : _ head_entry) ->
        Paths.add path (mode, id) map)
      Paths.empty head
  in
  let of_index =
    List.fold_left
      (fun map (entry : _ index_entry) ->
        Paths.add entry.path (entry.mode, entry.id) map)
      Paths.empty index
  in
  not
    (Paths.equal
       (fun (mode, id) (mode', id') -> mode = mode' && equal_id id id')
       of_head of_index)

type 'id trie = { entry : 'id index_entry option; children : 'id trie Paths.t }

let empty_trie = { entry = None; children = Paths.empty }

let trie_of index =
  let rec insert node parts entry =
    match parts with
    | [] -> { node with entry = Some entry }
    | name :: rest ->
        let child =
          Option.value ~default:empty_trie (Paths.find_opt name node.children)
        in
        {
          node with
          children = Paths.add name (insert child rest entry) node.children;
        }
  in
  List.fold_left
    (fun root (entry : _ index_entry) ->
      insert root (String.split_on_char '/' entry.path) entry)
    empty_trie index

let checked (entry : _ index_entry) =
  not (entry.skip_worktree || entry.assume_unchanged)

let rec unflagged children =
  Paths.exists
    (fun _ node ->
      (match node.entry with Some entry -> checked entry | None -> false)
      || unflagged node.children)
    children

let has_git entries =
  List.exists
    (fun (entry : _ Working_tree.entry) -> entry.name = ".git")
    entries

let join prefix name = if prefix = "" then name else prefix ^ "/" ^ name

let excluded_path excluded path =
  List.exists
    (fun prefix ->
      String.equal path prefix || String.starts_with ~prefix:(prefix ^ "/") path)
    excluded

(* @satisfies changes#{give-uncommitted-work@r1, follow-no-working-tree-links@r1}
   Condition 2: each checked stage-0 entry needs an entry of its own kind at
   its byte path, reached through directories only, so a symbolic link on
   the way makes the entry absent. A regular file must agree in the owner
   execute bit while core.fileMode is true and in its converted blob, unless
   a clean filter applies; a symbolic link must agree in its target bytes,
   read from the link; a submodule directory that holds `.git` must agree in
   its HEAD commit and have no uncommitted work of its own. *)
let entry_differs ~file_mode ~equal_id ~same_blob ~submodule path
    (entry : _ index_entry) (found : _ Working_tree.entry option) =
  let node =
    Option.map (fun (found : _ Working_tree.entry) -> found.node) found
  in
  match (entry.mode, node) with
  | ( (Regular | Executable),
      Some (Working_tree.Regular_file { executable; content }) ) -> (
      if file_mode && executable <> (entry.mode = Executable) then Ok true
      else
        let* outcome = content () in
        match outcome with
        | Checkin.Converted blob -> Result.map not (same_blob entry.id blob)
        | Checkin.Clean_filter -> Ok false)
  | Symbolic_link, Some (Working_tree.Symbolic_link target) ->
      let* target = target () in
      Result.map not (same_blob entry.id target)
  | Submodule, Some (Working_tree.Directory list) -> (
      let* entries = list () in
      if not (has_git entries) then Ok false
      else
        let state = submodule path in
        let* head = state.head () in
        match head with
        | Some commit when equal_id commit entry.id -> state.dirty ()
        | Some _ | None -> Ok true)
  | (Regular | Executable | Symbolic_link | Submodule), _ -> Ok true

(* @satisfies changes#{give-uncommitted-work@r1, follow-no-working-tree-links@r1}
   Condition 3: a regular file, a symbolic link, or a directory that holds
   `.git` counts when git's index does not hold its byte path, it is not
   ignored, it lies under no ignored directory, and no excluded untracked
   directory prefix covers it. The walk enters only directories, never the
   root `.git`, a directory that holds `.git`, or a submodule directory, and
   it counts an untracked directory that holds `.git` once. *)
let rec listing_differs context ~prefix ~trie ~active entries =
  let entries =
    if prefix = "" then
      List.filter
        (fun (entry : _ Working_tree.entry) -> entry.name <> ".git")
        entries
    else entries
  in
  let by_name =
    List.fold_left
      (fun map (entry : _ Working_tree.entry) -> Paths.add entry.name entry map)
      Paths.empty entries
  in
  let* tracked =
    any
      (fun (name, node) ->
        place_differs context ~prefix ~active name node
          (Paths.find_opt name by_name))
      (Paths.bindings trie)
  in
  if tracked then Ok true
  else
    any
      (fun (entry : _ Working_tree.entry) ->
        if Paths.mem entry.name trie then Ok false
        else
          place_differs context ~prefix ~active entry.name empty_trie
            (Some entry))
      entries

and place_differs
    ((excluded, file_mode, equal_id, same_blob, submodule) as context) ~prefix
    ~active name node found =
  let path = join prefix name in
  let* itself =
    match node.entry with
    | Some entry when checked entry ->
        entry_differs ~file_mode ~equal_id ~same_blob ~submodule path entry
          found
    | Some _ | None -> Ok false
  in
  if itself then Ok true
  else
    match found with
    | None -> Ok (unflagged node.children)
    | Some found -> (
        let counts =
          active && (not found.ignored) && not (excluded_path excluded path)
        in
        let untracked = Option.is_none node.entry in
        match found.node with
        | Working_tree.Regular_file _ | Working_tree.Symbolic_link _ ->
            Ok ((untracked && counts) || unflagged node.children)
        | Working_tree.Other_kind -> Ok (unflagged node.children)
        | Working_tree.Directory list -> (
            match node.entry with
            | Some { mode = Submodule; _ } -> Ok false
            | Some _ | None ->
                if (not counts) && Paths.is_empty node.children then Ok false
                else
                  let* entries = list () in
                  let holds_git = has_git entries in
                  if holds_git && untracked && counts then Ok true
                  else
                    listing_differs context ~prefix:path ~trie:node.children
                      ~active:(counts && not holds_git) entries))

let check ~head ~index ~file_mode ~excluded ~equal_id ~same_blob ~submodule
    ~root =
  if index_differs ~equal_id ~head ~index then Ok true
  else
    let trie = trie_of index in
    let context = (excluded, file_mode, equal_id, same_blob, submodule) in
    let* entries =
      match root with
      | Working_tree.Directory list -> list ()
      | Working_tree.Regular_file _ | Working_tree.Symbolic_link _
      | Working_tree.Other_kind ->
          Ok []
    in
    listing_differs context ~prefix:"" ~trie:trie.children ~active:true entries
