(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_paths
open Sinter_changes
module Json = Sinter_json
module Gen = QCheck2.Gen
module String_graph = Commit_graph.Make (String)

let property ?(count = 200) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text_of s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> Alcotest.failf "not valid UTF-8: %S" s

let path_of s =
  match Path.of_text (text_of s) with
  | Ok p -> p
  | Error _ -> Alcotest.failf "not a valid path: %S" s

let branch_of s =
  match Branch_name.of_text (text_of s) with
  | Ok b -> b
  | Error (Branch_name.Condition k) ->
      Alcotest.failf "not a valid branch name (%d): %S" k s

let oid_of fmt s =
  match Object_id.of_hex fmt s with
  | Some id -> id
  | None -> Alcotest.failf "not a valid object id: %S" s

let byte_payload (v : Json.t) =
  match v with
  | Json.String t -> Text.encode t
  | Json.Object _ ->
      let hex =
        Text.encode (Set_vectors.to_text (Set_vectors.member "hex" v))
      in
      Vector_json.of_hex hex
  | other ->
      Alcotest.failf "expected byte payload, got %s" (Set_vectors.print other)

let to_bool = function
  | Json.Boolean b -> b
  | other -> Alcotest.failf "expected boolean, got %s" (Set_vectors.print other)

let string_list v =
  List.map
    (fun e -> Text.encode (Set_vectors.to_text e))
    (Set_vectors.elements v)

let member_bool_default key default obj =
  match Set_vectors.member_opt key obj with
  | None -> default
  | Some v -> to_bool v

let changes_set = Set_vectors.read "changes"
let host_non_utf8 = not (String.equal (Files_tree.system ()) "macos")
let host_needs_wt = [ ("names-kept", true); ("non-utf-8-names", host_non_utf8) ]
let host_needs_uw = [ ("non-utf-8-names", host_non_utf8) ]
let all_needs_met_wt = [ ("names-kept", true); ("non-utf-8-names", true) ]
let all_needs_met_uw = [ ("non-utf-8-names", true) ]

let skipped_for ~group ~needs =
  List.filter_map
    (fun (line, (v : Sinter_test_vectors.Test_vector_set.vector)) ->
      if not (String.equal v.group group) then None
      else
        match
          List.filter (fun n -> List.assoc_opt n needs = Some false) v.needs
        with
        | [] -> None
        | unmet -> Some (line, unmet))
    (List.mapi (fun i v -> (i + 1, v)) (Set_vectors.set changes_set).vectors)

let give_branch_name (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let input = Set_vectors.to_text vector.input in
  let result =
    match Branch_name.of_text input with
    | Ok name ->
        Alcotest.(check bool)
          "Branch_name.to_text round-trips" true
          (Text.equal (Branch_name.to_text name) input);
        "valid"
    | Error _ -> "invalid"
  in
  { Set_vectors.result = Some result; values = Set_vectors.object_ [] }

let give_parent (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let named = string_list (Set_vectors.member "named" vector.input) in
  let shallow = to_bool (Set_vectors.member "shallow" vector.input) in
  let parents = String_graph.parents ~named ~shallow in
  let values =
    Set_vectors.object_
      [ ("parents", Json.array (List.map Set_vectors.string parents)) ]
  in
  { Set_vectors.result = None; values }

let parse_ref_target (v : Json.t) : string Ref_commit.target =
  match Set_vectors.members v with
  | [ (k, value) ] -> (
      match Text.encode k with
      | "commit" -> Ref_commit.Commit (Text.encode (Set_vectors.to_text value))
      | "ref" -> Ref_commit.Ref (Text.encode (Set_vectors.to_text value))
      | "other" -> Ref_commit.Other
      | key -> Alcotest.failf "unknown ref target member %S" key)
  | _ ->
      Alcotest.failf "ref target must have one member: %s" (Set_vectors.print v)

let give_ref_commit (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let ref_name =
    Text.encode (Set_vectors.to_text (Set_vectors.member "ref" vector.input))
  in
  let table =
    List.map
      (fun (k, v) -> (Text.encode k, parse_ref_target v))
      (Set_vectors.members (Set_vectors.member "refs" vector.input))
  in
  let refs name = Ok (List.assoc_opt name table) in
  let values =
    match Ref_commit.commit refs ref_name with
    | Ok (Some c) -> Set_vectors.object_ [ ("commit", Set_vectors.string c) ]
    | Ok None -> Set_vectors.object_ []
    | Error () -> Alcotest.fail "unexpected error"
  in
  { Set_vectors.result = None; values }

let give_head_commit (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let head = parse_ref_target (Set_vectors.member "head" vector.input) in
  let table =
    List.map
      (fun (k, v) ->
        (Text.encode k, Ref_commit.Commit (Text.encode (Set_vectors.to_text v))))
      (Set_vectors.members (Set_vectors.member "refs" vector.input))
  in
  let refs name = Ok (List.assoc_opt name table) in
  let values =
    match Ref_commit.head_commit refs head with
    | Ok (Some c) -> Set_vectors.object_ [ ("commit", Set_vectors.string c) ]
    | Ok None -> Set_vectors.object_ []
    | Error () -> Alcotest.fail "unexpected error"
  in
  { Set_vectors.result = None; values }

let candidate_target = function
  | Json.String t -> Ref_commit.Commit (Text.encode t)
  | Json.Object [] -> Ref_commit.Other
  | other ->
      Alcotest.failf "expected commit string or empty object, got %s"
        (Set_vectors.print other)

let give_default_branch_commit
    (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let binding =
    branch_of
      (Text.encode
         (Set_vectors.to_text (Set_vectors.member "binding" vector.input)))
  in
  let b_str = Text.encode (Branch_name.to_text binding) in
  let up_ref = "refs/remotes/up/" ^ b_str in
  let local_ref = "refs/heads/" ^ b_str in
  let remote_ref = "refs/remotes/origin/" ^ b_str in
  let upstream, entries =
    match Set_vectors.member_opt "upstream" vector.input with
    | Some v -> (Upstream.Upstream up_ref, [ (up_ref, candidate_target v) ])
    | None -> (Upstream.No_upstream, [])
  in
  let entries =
    match Set_vectors.member_opt "local" vector.input with
    | Some v -> (local_ref, candidate_target v) :: entries
    | None -> entries
  in
  let entries =
    match Set_vectors.member_opt "remote" vector.input with
    | Some v -> (remote_ref, candidate_target v) :: entries
    | None -> entries
  in
  let refs name = Ok (List.assoc_opt name entries) in
  let values =
    match Default_branch.commit ~upstream ~refs binding with
    | Ok (Some c) -> Set_vectors.object_ [ ("commit", Set_vectors.string c) ]
    | Ok None -> Set_vectors.object_ []
    | Error () -> Alcotest.fail "unexpected error"
  in
  { Set_vectors.result = None; values }

let give_upstream (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let binding =
    branch_of
      (Text.encode
         (Set_vectors.to_text (Set_vectors.member "binding" vector.input)))
  in
  let setting_entries =
    List.concat_map
      (fun (k, v) ->
        let key = Text.encode k in
        List.map
          (fun item -> (key, Some (Text.encode (Set_vectors.to_text item))))
          (Set_vectors.elements v))
      (Set_vectors.members (Set_vectors.member "settings" vector.input))
  in
  let settings = Settings.of_entries setting_entries in
  let upstream = Upstream.of_settings settings binding in
  let table =
    List.map
      (fun (k, v) ->
        (Text.encode k, Ref_commit.Commit (Text.encode (Set_vectors.to_text v))))
      (Set_vectors.members (Set_vectors.member "refs" vector.input))
  in
  let refs name = Ok (List.assoc_opt name table) in
  let values =
    match Default_branch.commit ~upstream ~refs binding with
    | Ok (Some c) -> Set_vectors.object_ [ ("commit", Set_vectors.string c) ]
    | Ok None -> Set_vectors.object_ []
    | Error () -> Alcotest.fail "unexpected error"
  in
  { Set_vectors.result = None; values }

let give_change (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let commits =
    List.map
      (fun (k, v) -> (Text.encode k, string_list v))
      (Set_vectors.members (Set_vectors.member "commits" vector.input))
  in
  let graph id =
    match List.assoc_opt id commits with
    | Some parents -> Ok parents
    | None -> Error ("unknown commit " ^ id)
  in
  let default =
    Option.map
      (fun v -> Text.encode (Set_vectors.to_text v))
      (Set_vectors.member_opt "default" vector.input)
  in
  let last =
    Text.encode (Set_vectors.to_text (Set_vectors.member "last" vector.input))
  in
  let base =
    match String_graph.change_base graph ~default last with
    | Ok b -> b
    | Error e -> Alcotest.fail e
  in
  let members =
    (match base with
      | Some b -> [ ("base", Set_vectors.string b) ]
      | None -> [])
    @
    match default with
    | None -> []
    | Some d -> (
        match String_graph.merge_bases graph last d with
        | Ok mbs ->
            [ ("merge-bases", Json.array (List.map Set_vectors.string mbs)) ]
        | Error e -> Alcotest.fail e)
  in
  { Set_vectors.result = None; values = Set_vectors.object_ members }

let rec commit_entry_of_json (v : Json.t) =
  let name = byte_payload (Set_vectors.member "name" v) in
  let mode = Text.encode (Set_vectors.to_text (Set_vectors.member "mode" v)) in
  match Commit_files.kind mode with
  | Commit_files.Tree_entry ->
      let sub =
        List.map commit_entry_of_json
          (Set_vectors.elements (Set_vectors.member "entries" v))
      in
      Commit_files.Tree { name; entries = sub }
  | Commit_files.Regular_file_entry ->
      Commit_files.Regular_file { name; blob = "blob:" ^ name }
  | Commit_files.Symbolic_link_entry | Commit_files.Submodule_entry ->
      Commit_files.Other { name }

let give_commit_files (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let entries =
    List.map commit_entry_of_json
      (Set_vectors.elements (Set_vectors.member "entries" vector.input))
  in
  let files = Commit_files.files entries in
  List.iter
    (fun (p, blob) ->
      Alcotest.(check (option string))
        "Commit_files.file finds listed path" (Some blob)
        (Commit_files.file entries p))
    files;
  Alcotest.(check (option string))
    "Commit_files.file returns None for absent path" None
    (Commit_files.file entries (path_of "__nonexistent_probe__"));
  let paths = List.map (fun (p, _) -> Json.string (Path.to_text p)) files in
  let values = Set_vectors.object_ [ ("paths", Json.array paths) ] in
  { Set_vectors.result = None; values }

let rec wt_node_of_dir_tree ~ignored_set ~prefix (v : Json.t) :
    (string, unit) Working_tree.node =
  let kind = Text.encode (Set_vectors.to_text (Set_vectors.member "type" v)) in
  match kind with
  | "directory" ->
      let entries =
        List.map
          (fun item ->
            let name = byte_payload (Set_vectors.member "name" item) in
            let file_json = Set_vectors.member "file" item in
            let full = if prefix = "" then name else prefix ^ "/" ^ name in
            let node =
              wt_node_of_dir_tree ~ignored_set ~prefix:full file_json
            in
            let is_dir =
              match node with Working_tree.Directory _ -> true | _ -> false
            in
            let ignored =
              List.mem full ignored_set
              || (is_dir && List.mem (full ^ "/") ignored_set)
            in
            { Working_tree.name; ignored; node })
          (Set_vectors.elements (Set_vectors.member "entries" v))
      in
      Working_tree.Directory (fun () -> Ok entries)
  | "regular file" ->
      let content = byte_payload (Set_vectors.member "content" v) in
      Working_tree.Regular_file
        { executable = false; content = (fun () -> Ok content) }
  | "symbolic link" ->
      let target = byte_payload (Set_vectors.member "reference" v) in
      Working_tree.Symbolic_link (fun () -> Ok target)
  | "FIFO special file" -> Working_tree.Other_kind
  | other -> Alcotest.failf "unknown directory-tree file type %S" other

let give_working_tree_files
    (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let ignored_set = string_list (Set_vectors.member "ignored" vector.input) in
  let tracked = string_list (Set_vectors.member "tracked" vector.input) in
  let root =
    wt_node_of_dir_tree ~ignored_set ~prefix:""
      (Set_vectors.member "directory-tree" vector.input)
  in
  let paths =
    match Working_tree_files.paths ~root ~tracked with
    | Ok ps -> ps
    | Error () -> Alcotest.fail "unexpected Working_tree_files.paths error"
  in
  List.iter
    (fun p ->
      match Working_tree_files.find ~root ~tracked p with
      | Ok (Some _) -> ()
      | Ok None ->
          Alcotest.failf "Working_tree_files.find missed %s"
            (Text.encode (Path.to_text p))
      | Error () -> Alcotest.fail "unexpected Working_tree_files.find error")
    paths;
  Alcotest.(check (option string))
    "Working_tree_files.find returns None for absent path" None
    (Result.get_ok
       (Working_tree_files.find ~root ~tracked
          (path_of "__nonexistent_probe__")));
  let values =
    Set_vectors.object_
      [
        ( "paths",
          Json.array (List.map (fun p -> Json.string (Path.to_text p)) paths) );
      ]
  in
  { Set_vectors.result = None; values }

let give_ignore_files (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let gitignore =
    Text.encode
      (Set_vectors.to_text (Set_vectors.member "gitignore" vector.input))
  in
  let names = string_list (Set_vectors.member "names" vector.input) in
  let source =
    match Ignore.of_content ~base:"" gitignore with
    | Some s -> s
    | None -> Alcotest.fail "valid vector gitignore gave None"
  in
  let matcher = Ignore.push (Ignore.empty ~case_fold:false) source in
  let entries =
    {
      Working_tree.name = ".git";
      ignored = false;
      node = Working_tree.Directory (fun () -> Ok []);
    }
    :: {
         Working_tree.name = ".gitignore";
         ignored = Ignore.ignored matcher ".gitignore" ~is_directory:false;
         node =
           Working_tree.Regular_file
             { executable = false; content = (fun () -> Ok gitignore) };
       }
    :: List.map
         (fun name ->
           {
             Working_tree.name;
             ignored = Ignore.ignored matcher name ~is_directory:false;
             node =
               Working_tree.Regular_file
                 { executable = false; content = (fun () -> Ok "") };
           })
         names
  in
  let root = Working_tree.Directory (fun () -> Ok entries) in
  let paths =
    match Working_tree_files.paths ~root ~tracked:[] with
    | Ok ps -> ps
    | Error () -> Alcotest.fail "unexpected error"
  in
  let values =
    Set_vectors.object_
      [
        ( "paths",
          Json.array (List.map (fun p -> Json.string (Path.to_text p)) paths) );
      ]
  in
  { Set_vectors.result = None; values }

module Names = Map.Make (String)

type uw_tree_item =
  | Dir of uw_tree_item Names.t
  | Leaf of (Checkin.outcome, unit) Working_tree.node

let parse_uw_mode (v : Json.t) =
  let s = Text.encode (Set_vectors.to_text v) in
  match Uncommitted_work.mode_of_text s with
  | Some m -> m
  | None -> Alcotest.failf "invalid mode %S" s

let parse_uw_entry_id mode (v : Json.t) =
  match mode with
  | Uncommitted_work.Regular | Uncommitted_work.Executable ->
      byte_payload (Set_vectors.member "content" v)
  | Uncommitted_work.Symbolic_link ->
      byte_payload (Set_vectors.member "target" v)
  | Uncommitted_work.Submodule ->
      Text.encode (Set_vectors.to_text (Set_vectors.member "commit" v))

let build_uw_root ~ignored_set wt_entries =
  let rec insert tree parts leaf =
    match parts with
    | [] -> Alcotest.fail "empty working-tree path"
    | [ name ] -> Names.add name (Leaf leaf) tree
    | dir :: rest ->
        let sub =
          match Names.find_opt dir tree with
          | Some (Dir sub) -> sub
          | Some (Leaf _) -> Alcotest.failf "path conflict at %S" dir
          | None -> Names.empty
        in
        Names.add dir (Dir (insert sub rest leaf)) tree
  in
  let root_tree, submodules =
    List.fold_left
      (fun (root_tree, submodules) item ->
        let path = byte_payload (Set_vectors.member "path" item) in
        let kind =
          Text.encode (Set_vectors.to_text (Set_vectors.member "kind" item))
        in
        let submodules, leaf =
          match kind with
          | "regular" | "executable" ->
              let executable = String.equal kind "executable" in
              let raw = byte_payload (Set_vectors.member "content" item) in
              let clean_filtered =
                member_bool_default "clean-filtered" false item
              in
              let outcome =
                if clean_filtered then Checkin.Clean_filter
                else
                  let converted =
                    match Set_vectors.member_opt "converted-content" item with
                    | Some c -> byte_payload c
                    | None -> raw
                  in
                  Checkin.Converted converted
              in
              ( submodules,
                Working_tree.Regular_file
                  { executable; content = (fun () -> Ok outcome) } )
          | "symbolic-link" ->
              let target = byte_payload (Set_vectors.member "target" item) in
              (submodules, Working_tree.Symbolic_link (fun () -> Ok target))
          | "submodule" ->
              let commit =
                Text.encode
                  (Set_vectors.to_text (Set_vectors.member "commit" item))
              in
              let dirty = member_bool_default "dirty" false item in
              ( Names.add path (commit, dirty) submodules,
                Working_tree.Directory
                  (fun () ->
                    Ok
                      [
                        {
                          Working_tree.name = ".git";
                          ignored = false;
                          node =
                            Working_tree.Regular_file
                              {
                                executable = false;
                                content = (fun () -> Ok (Checkin.Converted ""));
                              };
                        };
                      ]) )
          | "nested-git" ->
              ( submodules,
                Working_tree.Directory
                  (fun () ->
                    Ok
                      [
                        {
                          Working_tree.name = ".git";
                          ignored = false;
                          node = Working_tree.Directory (fun () -> Ok []);
                        };
                      ]) )
          | "empty-directory" ->
              (submodules, Working_tree.Directory (fun () -> Ok []))
          | "other" -> (submodules, Working_tree.Other_kind)
          | other -> Alcotest.failf "unknown working-tree entry kind %S" other
        in
        (insert root_tree (String.split_on_char '/' path) leaf, submodules))
      (Names.empty, Names.empty) wt_entries
  in
  let rec to_node ~prefix tree =
    Working_tree.Directory
      (fun () ->
        let entries =
          Names.fold
            (fun name item acc ->
              let full = if prefix = "" then name else prefix ^ "/" ^ name in
              let node =
                match item with
                | Dir sub -> to_node ~prefix:full sub
                | Leaf n -> n
              in
              let is_dir =
                match node with Working_tree.Directory _ -> true | _ -> false
              in
              let ignored =
                List.mem full ignored_set
                || (is_dir && List.mem (full ^ "/") ignored_set)
              in
              { Working_tree.name; ignored; node } :: acc)
            tree []
        in
        Ok entries)
  in
  let submodule path =
    match Names.find_opt path submodules with
    | Some (commit, dirty) ->
        {
          Uncommitted_work.head = (fun () -> Ok (Some commit));
          dirty = (fun () -> Ok dirty);
        }
    | None ->
        {
          Uncommitted_work.head = (fun () -> Ok None);
          dirty = (fun () -> Ok false);
        }
  in
  (to_node ~prefix:"" root_tree, submodule)

let give_uncommitted_work (vector : Sinter_test_vectors.Test_vector_set.vector)
    =
  let head =
    match Set_vectors.member_opt "head" vector.input with
    | None -> []
    | Some v ->
        List.map
          (fun item ->
            let path = byte_payload (Set_vectors.member "path" item) in
            let mode = parse_uw_mode (Set_vectors.member "mode" item) in
            let id = parse_uw_entry_id mode item in
            { Uncommitted_work.path; mode; id })
          (Set_vectors.elements v)
  in
  let index =
    List.map
      (fun item ->
        let path = byte_payload (Set_vectors.member "path" item) in
        let mode = parse_uw_mode (Set_vectors.member "mode" item) in
        let id = parse_uw_entry_id mode item in
        let stage =
          match Set_vectors.member_opt "stage" item with
          | None -> 0
          | Some s -> Set_vectors.to_int s
        in
        let skip_worktree = member_bool_default "skip-worktree" false item in
        let assume_unchanged =
          member_bool_default "assume-unchanged" false item
        in
        {
          Uncommitted_work.path;
          mode;
          id;
          stage;
          skip_worktree;
          assume_unchanged;
        })
      (Set_vectors.elements (Set_vectors.member "index" vector.input))
  in
  let ignored_set =
    match Set_vectors.member_opt "ignored" vector.input with
    | None -> []
    | Some v -> List.map byte_payload (Set_vectors.elements v)
  in
  let excluded =
    match Set_vectors.member_opt "excluded-untracked-prefixes" vector.input with
    | None -> []
    | Some v -> List.map byte_payload (Set_vectors.elements v)
  in
  let file_mode = member_bool_default "file-mode" true vector.input in
  let wt_entries =
    Set_vectors.elements (Set_vectors.member "working-tree" vector.input)
  in
  let root, submodule = build_uw_root ~ignored_set wt_entries in
  let result =
    match
      Uncommitted_work.check ~head ~index ~file_mode ~excluded
        ~equal_id:String.equal
        ~same_blob:(fun id bytes -> Ok (String.equal id bytes))
        ~submodule ~root
    with
    | Ok b -> b
    | Error () -> Alcotest.fail "unexpected Uncommitted_work.check error"
  in
  let values =
    Set_vectors.object_ [ ("uncommitted-work", Json.boolean result) ]
  in
  { Set_vectors.result = None; values }

(* @verifies changes#{branch-name-vector@r1, validate-branch-names@r1, default-branch-name@r1}
   Each vector supplies a text input; the test passes that text to
   Branch_name.of_text and checks the valid or invalid result and to_text round
   trip against the vector. *)
let group_branch_names =
  Set_vectors.group changes_set ~name:"branch-names"
    ~form:"#branch-name-vector@r1" give_branch_name

(* @verifies changes#{parent-vector@r1, give-commit-parents@r1}
   Each vector supplies ordered parent names and a shallow flag; the test passes
   them to Commit_graph.Make.parents and checks the returned parent order. *)
let group_parents =
  Set_vectors.group changes_set ~name:"parents" ~form:"#parent-vector@r1"
    give_parent

(* @verifies changes#{ref-commit-vector@r1, give-ref-commits@r1}
   Each vector supplies a ref table and target ref name; the test resolves the
   ref with Ref_commit.commit and checks the resolved commit or absence. *)
let group_ref_commits =
  Set_vectors.group changes_set ~name:"ref-commits"
    ~form:"#ref-commit-vector@r1" give_ref_commit

(* @verifies changes#{head-commit-vector@r1, give-head-commits@r1}
   Each vector supplies a HEAD target and ref table; the test resolves HEAD with
   Ref_commit.head_commit and checks the resolved head commit or absence. *)
let group_head_commits =
  Set_vectors.group changes_set ~name:"head-commits"
    ~form:"#head-commit-vector@r1" give_head_commit

(* @verifies changes#{default-branch-commit-vector@r1, give-default-branch-commits@r1, default-branch-name@r1}
   Each vector supplies a default branch binding and optional upstream, local,
   and remote candidate refs; the test resolves the commit with
   Default_branch.commit and checks the precedence result. *)
let group_default_branch_commits =
  Set_vectors.group changes_set ~name:"default-branch-commits"
    ~form:"#default-branch-commit-vector@r1" give_default_branch_commit

(* @verifies changes#{upstream-vector@r1, give-default-branch-commits@r1, default-branch-name@r1}
   Each vector supplies git configuration settings, a ref map, and a default
   branch binding; the test derives the upstream with Upstream.of_settings and
   resolves the default branch commit with Default_branch.commit. *)
let group_upstreams =
  Set_vectors.group changes_set ~name:"upstreams" ~form:"#upstream-vector@r1"
    give_upstream

(* @verifies changes#{change-vector@r1, give-merge-bases@r1, give-change-bases@r1}
   Each vector supplies a commit parent graph, an optional default-branch commit,
   and a target commit; the test evaluates Commit_graph.Make.merge_bases and
   Commit_graph.Make.change_base against the vector values. *)
let group_changes =
  Set_vectors.group changes_set ~name:"changes" ~form:"#change-vector@r1"
    give_change

(* @verifies changes#{commit-file-vector@r1, give-commit-files@r1}
   Each vector supplies a git tree object entry hierarchy; the test checks both
   Commit_files.files and Commit_files.file against the expected sorted valid
   paths. *)
let group_commit_files =
  Set_vectors.group changes_set ~name:"commit-files"
    ~form:"#commit-file-vector@r1" give_commit_files

(* @verifies changes#{working-tree-file-vector@r1, give-working-tree-files@r1}
   Each vector supplies a working-tree directory tree, tracked paths, and
   ignored paths; the test checks both Working_tree_files.paths and
   Working_tree_files.find against the expected sorted valid paths. *)
let group_working_tree_files =
  Set_vectors.group changes_set ~name:"working-tree-files"
    ~form:"#working-tree-file-vector@r1" ~needs:all_needs_met_wt
    give_working_tree_files

(* @verifies changes#{ignore-file-vector@r1, give-working-tree-files@r1}
   Each vector supplies root .gitignore text and regular file names; the test
   parses the patterns with Ignore.of_content and checks Working_tree_files.paths
   against the expected non-ignored valid paths. *)
let group_ignore_files =
  Set_vectors.group changes_set ~name:"ignore-files"
    ~form:"#ignore-file-vector@r1" give_ignore_files

(* @verifies changes#{uncommitted-work-vector@r1, give-uncommitted-work@r1}
   Each vector supplies head entries, index entries, working-tree entries,
   ignored paths, excluded prefixes, and core.fileMode; the test runs
   Uncommitted_work.check and compares the boolean result with the vector. *)
let group_uncommitted_work =
  Set_vectors.group changes_set ~name:"uncommitted-work"
    ~form:"#uncommitted-work-vector@r1" ~needs:all_needs_met_uw
    give_uncommitted_work

let all_vector_groups =
  [
    group_branch_names;
    group_default_branch_commits;
    group_changes;
    group_commit_files;
    group_working_tree_files;
    group_head_commits;
    group_parents;
    group_ref_commits;
    group_upstreams;
    group_ignore_files;
    group_uncommitted_work;
  ]

let test_object_id_unit () =
  Alcotest.(check int)
    "sha1 hex length" 40
    (Object_id.hex_length Object_id.Sha1);
  Alcotest.(check int)
    "sha256 hex length" 64
    (Object_id.hex_length Object_id.Sha256);
  let sha1_hex = String.make 40 'a' in
  let sha256_hex = String.make 64 'f' in
  let id1 = oid_of Object_id.Sha1 sha1_hex in
  let id2 = oid_of Object_id.Sha256 sha256_hex in
  Alcotest.(check string) "sha1 to_hex" sha1_hex (Object_id.to_hex id1);
  Alcotest.(check string) "sha256 to_hex" sha256_hex (Object_id.to_hex id2);
  Alcotest.(check bool) "equal same" true (Object_id.equal id1 id1);
  Alcotest.(check bool) "equal diff" false (Object_id.equal id1 id2);
  Alcotest.(check int) "compare same" 0 (Object_id.compare id1 id1);
  Alcotest.(check bool)
    "compare order" true
    (Object_id.compare (oid_of Object_id.Sha1 (String.make 40 '0')) id1 < 0);
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("rejects sha1 " ^ String.escaped bad)
        true
        (Option.is_none (Object_id.of_hex Object_id.Sha1 bad)))
    [
      "";
      String.make 7 'a';
      String.make 39 'a';
      String.make 41 'a';
      String.make 64 'a';
      String.make 40 'A';
      String.make 39 'a' ^ "g";
      String.make 39 'a' ^ "/";
      String.make 39 'a' ^ ":";
      String.make 39 'a' ^ "`";
      String.make 39 'a' ^ "\x00";
    ];
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("rejects sha256 " ^ String.escaped bad)
        true
        (Option.is_none (Object_id.of_hex Object_id.Sha256 bad)))
    [
      "";
      String.make 40 'a';
      String.make 63 'a';
      String.make 65 'a';
      String.make 64 'F';
    ];
  let raw20 = String.init 20 (fun i -> Char.chr (i * 13)) in
  let raw32 = String.init 32 (fun i -> Char.chr (255 - (i * 7))) in
  (match Object_id.of_raw Object_id.Sha1 raw20 with
  | Some id ->
      Alcotest.(check string)
        "sha1 raw matches hex" (Vector_json.hex raw20) (Object_id.to_hex id)
  | None -> Alcotest.fail "valid 20-byte sha1 raw failed");
  (match Object_id.of_raw Object_id.Sha256 raw32 with
  | Some id ->
      Alcotest.(check string)
        "sha256 raw matches hex" (Vector_json.hex raw32) (Object_id.to_hex id)
  | None -> Alcotest.fail "valid 32-byte sha256 raw failed");
  Alcotest.(check bool)
    "wrong raw length 19" true
    (Option.is_none (Object_id.of_raw Object_id.Sha1 (String.make 19 '\x00')));
  Alcotest.(check bool)
    "wrong raw length 21" true
    (Option.is_none (Object_id.of_raw Object_id.Sha1 (String.make 21 '\x00')));
  Alcotest.(check bool)
    "wrong raw length 20 for sha256" true
    (Option.is_none (Object_id.of_raw Object_id.Sha256 raw20))

let prop_object_id_raw_roundtrip =
  let gen =
    Gen.pair
      (Gen.oneof_list [ Object_id.Sha1; Object_id.Sha256 ])
      (Gen.string_size ~gen:Gen.char (Gen.int_range 0 40))
  in
  property ~name:"Object_id.of_raw accepts exact byte lengths and encodes hex"
    ~print:(fun (fmt, s) ->
      Printf.sprintf "%s:%d"
        (match fmt with
        | Object_id.Sha1 -> "sha1"
        | Object_id.Sha256 -> "sha256")
        (String.length s))
    gen
    (fun (fmt, raw) ->
      let expected_len = Object_id.hex_length fmt / 2 in
      match Object_id.of_raw fmt raw with
      | None -> String.length raw <> expected_len
      | Some id -> (
          String.length raw = expected_len
          && String.equal (Object_id.to_hex id) (Vector_json.hex raw)
          &&
          match Object_id.of_hex fmt (Object_id.to_hex id) with
          | Some id2 -> Object_id.equal id id2 && Object_id.compare id id2 = 0
          | None -> false))

let ref_branch_name_condition s =
  let parts = String.split_on_char '/' s in
  let has_ctrl () =
    String.exists
      (fun c ->
        let code = Char.code c in
        code <= 31 || code = 127)
      s
  in
  let has_forbidden () =
    String.exists
      (function
        | ' ' | '~' | '^' | ':' | '?' | '*' | '[' | '\\' -> true | _ -> false)
      s
  in
  let contains sub =
    let n = String.length s and m = String.length sub in
    let rec loop i =
      if i + m > n then false
      else if String.sub s i m = sub then true
      else loop (i + 1)
    in
    loop 0
  in
  if s = "" || s.[0] = '/' || s.[String.length s - 1] = '/' || contains "//"
  then Error (Branch_name.Condition 1)
  else if
    List.exists
      (fun p ->
        (String.length p > 0 && p.[0] = '.')
        || String.ends_with ~suffix:".lock" p)
      parts
  then Error (Branch_name.Condition 2)
  else if contains ".." || contains "@{" then Error (Branch_name.Condition 3)
  else if s.[String.length s - 1] = '.' then Error (Branch_name.Condition 4)
  else if has_ctrl () then Error (Branch_name.Condition 5)
  else if has_forbidden () then Error (Branch_name.Condition 6)
  else if String.equal s "HEAD" || s.[0] = '-' then
    Error (Branch_name.Condition 7)
  else if String.starts_with ~prefix:"refs/" s then
    Error (Branch_name.Condition 8)
  else Ok ()

(* @verifies changes#{validate-branch-names@r1, default-branch-name@r1}
   The test checks every valid edge case, every one of the eight rejection
   conditions, and the lowest-numbered condition precedence of
   Branch_name.of_text. *)
let test_branch_name_unit () =
  let valid =
    [
      "main";
      "release/2.0";
      "@";
      "refs";
      "HEADx";
      "HEAD/sub";
      "sub/HEAD";
      "x-";
      "a/-b";
      "a./b";
      "a@b";
      "a{b";
      "a}b";
      "a]b";
      "café";
      "日本語/ブランチ";
      "a.lockx";
      "lock";
    ]
  in
  List.iter
    (fun s ->
      match Branch_name.of_text (text_of s) with
      | Ok b ->
          Alcotest.(check string)
            ("valid roundtrip " ^ s) s
            (Text.encode (Branch_name.to_text b))
      | Error (Branch_name.Condition k) ->
          Alcotest.failf "expected valid branch %S, got Condition %d" s k)
    valid;
  let invalid =
    [
      ("", 1);
      ("/a", 1);
      ("a/", 1);
      ("a//b", 1);
      ("/.a", 1);
      (".hidden", 2);
      ("a/.hidden", 2);
      ("topic.lock", 2);
      ("a.lock/b", 2);
      ("a/b.lock", 2);
      (".lock", 2);
      ("..", 2);
      (".a..b", 2);
      ("a..b", 3);
      ("a@{b}", 3);
      ("@{", 3);
      ("a..b.", 3);
      ("a.", 4);
      ("a/b.", 4);
      ("\x01.", 4);
      ("a.\x01", 5);
      ("a\x00b", 5);
      ("a\x01b", 5);
      ("a\tb", 5);
      ("a\nb", 5);
      ("a\rb", 5);
      ("a\x1fb", 5);
      ("a\x7fb", 5);
      ("\x01 ", 5);
      ("a b", 6);
      ("a~1", 6);
      ("a^2", 6);
      ("a:b", 6);
      ("a?b", 6);
      ("a*b", 6);
      ("a[b", 6);
      ("a\\b", 6);
      (" HEAD", 6);
      ("HEAD", 7);
      ("-", 7);
      ("-x", 7);
      ("-refs/x", 7);
      ("refs/", 1);
      ("refs/x", 8);
      ("refs/heads/main", 8);
    ]
  in
  List.iter
    (fun (s, expected_k) ->
      match Branch_name.of_text (text_of s) with
      | Ok _ ->
          Alcotest.failf "expected invalid %S (Condition %d), got Ok" s
            expected_k
      | Error (Branch_name.Condition k) ->
          Alcotest.(check int)
            ("condition for " ^ String.escaped s)
            expected_k k)
    invalid

(* @verifies changes#{validate-branch-names@r1, default-branch-name@r1}
   The property generates arbitrary UTF-8 strings built from branch-name edge
   tokens and verifies that Branch_name.of_text agrees with the independent
   eight-condition specification on both acceptance and exact condition number. *)
let prop_branch_name_oracle =
  let token =
    Gen.oneof_list
      [
        "a";
        "b";
        "/";
        ".";
        "..";
        ".lock";
        "@";
        "{";
        "@{";
        "-";
        "HEAD";
        "refs";
        "refs/";
        " ";
        "~";
        "^";
        ":";
        "?";
        "*";
        "[";
        "]";
        "\\";
        "\x00";
        "\x01";
        "\x1f";
        "\x7f";
        "é";
      ]
  in
  let gen =
    Gen.map (String.concat "") (Gen.list_size (Gen.int_range 0 6) token)
  in
  property ~count:400 ~name:"Branch_name.of_text matches eight-condition oracle"
    ~print:String.escaped gen (fun s ->
      let t = text_of s in
      match (Branch_name.of_text t, ref_branch_name_condition s) with
      | Ok b, Ok () -> Text.equal (Branch_name.to_text b) t
      | Error e1, Error e2 -> e1 = e2
      | _ -> false)

(* @verifies changes#{give-ref-commits@r1, give-head-commits@r1}
   The test checks direct commits, non-commit objects, multi-hop symbolic ref
   chains, dangling targets, self and multi-node cycles, and error propagation
   in Ref_commit.commit and Ref_commit.head_commit. *)
let test_ref_commit_unit () =
  let table =
    [
      ("refs/heads/main", Ref_commit.Commit "c1");
      ("refs/heads/sym1", Ref_commit.Ref "refs/heads/main");
      ("refs/heads/sym2", Ref_commit.Ref "refs/heads/sym1");
      ("refs/heads/dangling", Ref_commit.Ref "refs/heads/missing");
      ("refs/heads/self", Ref_commit.Ref "refs/heads/self");
      ("refs/heads/loop_a", Ref_commit.Ref "refs/heads/loop_b");
      ("refs/heads/loop_b", Ref_commit.Ref "refs/heads/loop_c");
      ("refs/heads/loop_c", Ref_commit.Ref "refs/heads/loop_a");
      ("refs/heads/into_loop", Ref_commit.Ref "refs/heads/loop_a");
      ("refs/tags/v1", Ref_commit.Other);
      ("refs/heads/to_other", Ref_commit.Ref "refs/tags/v1");
      ("refs/heads/to_err", Ref_commit.Ref "refs/heads/boom");
    ]
  in
  let refs name =
    if String.equal name "refs/heads/boom" then Error "io error"
    else Ok (List.assoc_opt name table)
  in
  let check_res msg expected actual =
    Alcotest.(check (result (option string) string)) msg expected actual
  in
  check_res "direct commit" (Ok (Some "c1"))
    (Ref_commit.commit refs "refs/heads/main");
  check_res "2-hop symref" (Ok (Some "c1"))
    (Ref_commit.commit refs "refs/heads/sym2");
  check_res "dangling" (Ok None) (Ref_commit.commit refs "refs/heads/dangling");
  check_res "missing" (Ok None) (Ref_commit.commit refs "refs/heads/absent");
  check_res "self loop" (Ok None) (Ref_commit.commit refs "refs/heads/self");
  check_res "3-cycle" (Ok None) (Ref_commit.commit refs "refs/heads/loop_a");
  check_res "into 3-cycle" (Ok None)
    (Ref_commit.commit refs "refs/heads/into_loop");
  check_res "other object" (Ok None) (Ref_commit.commit refs "refs/tags/v1");
  check_res "symref to other" (Ok None)
    (Ref_commit.commit refs "refs/heads/to_other");
  check_res "direct error" (Error "io error")
    (Ref_commit.commit refs "refs/heads/boom");
  check_res "chained error" (Error "io error")
    (Ref_commit.commit refs "refs/heads/to_err");
  check_res "detached HEAD commit" (Ok (Some "c9"))
    (Ref_commit.head_commit refs (Ref_commit.Commit "c9"));
  check_res "detached HEAD other" (Ok None)
    (Ref_commit.head_commit refs Ref_commit.Other);
  check_res "symbolic HEAD to sym2" (Ok (Some "c1"))
    (Ref_commit.head_commit refs (Ref_commit.Ref "refs/heads/sym2"));
  check_res "symbolic HEAD to unborn" (Ok None)
    (Ref_commit.head_commit refs (Ref_commit.Ref "refs/heads/unborn"));
  check_res "symbolic HEAD to error" (Error "io error")
    (Ref_commit.head_commit refs (Ref_commit.Ref "refs/heads/boom"))

let prop_ref_commit_random_graph =
  let names = [| "r0"; "r1"; "r2"; "r3"; "r4"; "r5" |] in
  let target_gen =
    Gen.oneof
      [
        Gen.map
          (fun i -> Ref_commit.Commit ("c" ^ string_of_int i))
          (Gen.int_bound 3);
        Gen.return Ref_commit.Other;
        Gen.map (fun i -> Ref_commit.Ref names.(i)) (Gen.int_bound 5);
        Gen.return (Ref_commit.Ref "missing");
      ]
  in
  let gen =
    Gen.pair
      (Gen.list_size (Gen.int_bound 6)
         (Gen.pair (Gen.oneof_array names) target_gen))
      (Gen.oneof_array names)
  in
  let ref_resolve tbl start =
    let rec go seen name =
      if List.mem name seen then None
      else
        match List.assoc_opt name tbl with
        | None | Some Ref_commit.Other -> None
        | Some (Ref_commit.Commit c) -> Some c
        | Some (Ref_commit.Ref next) -> go (name :: seen) next
    in
    go [] start
  in
  property ~name:"Ref_commit.commit matches cycle-safe reference resolver"
    ~print:(fun (_, start) -> start)
    gen
    (fun (tbl, start) ->
      let refs name = Ok (List.assoc_opt name tbl) in
      Ref_commit.commit refs start = Ok (ref_resolve tbl start))

let test_settings_unit () =
  let s =
    Settings.of_entries
      [
        ("Core.AutoCRLF", Some "true");
        ("core.autocrlf", Some "input");
        ("remote.Up.url", Some "https://upper");
        ("remote.up.url", Some "https://lower");
        ("branch.feat.a.b.remote", Some "origin");
        ("BRANCH.feat.a.b.REMOTE", Some "upstream");
        ("multi.key", Some "v1");
        ("MULTI.KEY", None);
        ("multi.key", Some "v2");
        ("valueless.end", Some "earlier");
        ("valueless.end", None);
        ("bool.noval", None);
        ("bool.empty", Some "");
        ("bool.true", Some "TrUe");
        ("bool.yes", Some "YES");
        ("bool.on", Some "on");
        ("bool.false", Some "FaLsE");
        ("bool.no", Some "NO");
        ("bool.off", Some "Off");
        ("bool.zero", Some "0");
        ("bool.negzero", Some "-0");
        ("bool.doublezero", Some "00");
        ("bool.pos", Some "42");
        ("bool.neg", Some "-7");
        ("bool.huge", Some "99999999999999999999999999999");
        ("bool.bad", Some "maybe");
        ("bool.badnum", Some "12x");
        ("bool.space", Some " ");
      ]
  in
  Alcotest.(check (list string))
    "values case-insensitive" [ "true"; "input" ]
    (Settings.values s "core.autocrlf");
  Alcotest.(check (option string))
    "last case-insensitive" (Some "input")
    (Settings.last s "CORE.AUTOCRLF");
  Alcotest.(check (option string))
    "subsection case-sensitive upper" (Some "https://upper")
    (Settings.last s "remote.Up.url");
  Alcotest.(check (option string))
    "subsection case-sensitive lower" (Some "https://lower")
    (Settings.last s "remote.up.url");
  Alcotest.(check (option string))
    "dotted subsection keeps case, section/var fold" (Some "upstream")
    (Settings.last s "branch.feat.a.b.remote");
  Alcotest.(check (option string))
    "dotted subsection different case misses" None
    (Settings.last s "branch.Feat.a.b.remote");
  Alcotest.(check (list string))
    "values skips valueless entry" [ "v1"; "v2" ]
    (Settings.values s "multi.key");
  Alcotest.(check (option string))
    "last returns None when last entry is valueless" None
    (Settings.last s "valueless.end");
  Alcotest.(check (option bool))
    "bool valueless is true" (Some true)
    (Settings.bool s "bool.noval");
  Alcotest.(check (option bool))
    "bool empty string is false" (Some false)
    (Settings.bool s "bool.empty");
  List.iter
    (fun (k, expected) ->
      Alcotest.(check (option bool)) k expected (Settings.bool s k))
    [
      ("bool.true", Some true);
      ("bool.yes", Some true);
      ("bool.on", Some true);
      ("bool.false", Some false);
      ("bool.no", Some false);
      ("bool.off", Some false);
      ("bool.zero", Some false);
      ("bool.negzero", Some false);
      ("bool.doublezero", Some false);
      ("bool.pos", Some true);
      ("bool.neg", Some true);
      ("bool.huge", None);
      ("bool.bad", None);
      ("bool.badnum", None);
      ("bool.space", None);
      ("bool.absent", None);
    ]

(* @verifies changes#give-default-branch-commits@r1
   The test checks Upstream.of_settings for missing settings, local remote,
   multiple merge entries, wildcard and exact refspecs, negative refspecs,
   conflicting and agreeing fetch refspecs, invalid refspecs, and
   Default_branch.candidates ordering. *)
let test_upstream_and_default_branch_unit () =
  let main = branch_of "main" in
  let check_up msg expected entries =
    let actual = Upstream.of_settings (Settings.of_entries entries) main in
    Alcotest.(check bool) msg true (actual = expected)
  in
  check_up "empty settings" Upstream.No_upstream [];
  check_up "remote only" Upstream.No_upstream
    [ ("branch.main.remote", Some "origin") ];
  check_up "merge only" Upstream.No_upstream
    [ ("branch.main.merge", Some "refs/heads/main") ];
  check_up "valueless remote" Upstream.No_upstream
    [
      ("branch.main.remote", None); ("branch.main.merge", Some "refs/heads/main");
    ];
  check_up "local remote dot" (Upstream.Upstream "refs/heads/dev")
    [
      ("branch.main.remote", Some ".");
      ("branch.main.merge", Some "refs/heads/dev");
    ];
  check_up "multiple remote takes last"
    (Upstream.Upstream "refs/remotes/up/main")
    [
      ("branch.main.remote", Some "old");
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "+refs/heads/*:refs/remotes/up/*");
    ];
  check_up "multiple merge is Unspecified" Upstream.Unspecified
    [
      ("branch.main.remote", Some ".");
      ("branch.main.merge", Some "refs/heads/a");
      ("branch.main.merge", Some "refs/heads/b");
    ];
  check_up "mid-wildcard mapping" (Upstream.Upstream "refs/remotes/up/f-main-x")
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/feat-main-x");
      ("remote.up.fetch", Some "refs/heads/feat-*:refs/remotes/up/f-*");
    ];
  check_up "two agreeing refspecs" (Upstream.Upstream "refs/remotes/up/main")
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "+refs/heads/*:refs/remotes/up/*");
      ("remote.up.fetch", Some "refs/heads/main:refs/remotes/up/main");
    ];
  check_up "two conflicting refspecs is Unspecified" Upstream.Unspecified
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "refs/heads/main:refs/remotes/up/a");
      ("remote.up.fetch", Some "refs/heads/main:refs/remotes/up/b");
    ];
  check_up "negative wildcard excludes match" Upstream.No_upstream
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "+refs/heads/*:refs/remotes/up/*");
      ("remote.up.fetch", Some "^refs/heads/*");
    ];
  check_up "negative before positive excludes match" Upstream.No_upstream
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "^refs/heads/main");
      ("remote.up.fetch", Some "+refs/heads/*:refs/remotes/up/*");
    ];
  check_up "negative refspec with colon is Unspecified" Upstream.Unspecified
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "^refs/heads/main:refs/remotes/up/main");
    ];
  check_up "wildcard mismatch is Unspecified" Upstream.Unspecified
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "refs/heads/*:refs/remotes/up/main");
    ];
  check_up "two wildcards in src is Unspecified" Upstream.Unspecified
    [
      ("branch.main.remote", Some "up");
      ("branch.main.merge", Some "refs/heads/main");
      ("remote.up.fetch", Some "refs/*/*:refs/remotes/*/*");
    ];
  Alcotest.(check (list string))
    "candidates with upstream"
    [ "refs/remotes/up/main"; "refs/heads/main"; "refs/remotes/origin/main" ]
    (Default_branch.candidates
       ~upstream:(Upstream.Upstream "refs/remotes/up/main") main);
  Alcotest.(check (list string))
    "candidates without upstream"
    [ "refs/heads/main"; "refs/remotes/origin/main" ]
    (Default_branch.candidates ~upstream:Upstream.No_upstream main);
  Alcotest.(check (list string))
    "candidates with Unspecified"
    [ "refs/heads/main"; "refs/remotes/origin/main" ]
    (Default_branch.candidates ~upstream:Upstream.Unspecified main);
  let err_refs name =
    if String.equal name "refs/heads/main" then Error "read fail" else Ok None
  in
  Alcotest.(check (result (option string) string))
    "Default_branch.commit propagates error" (Error "read fail")
    (Default_branch.commit ~upstream:Upstream.No_upstream ~refs:err_refs main)

(* @verifies changes#{give-commit-parents@r1, give-merge-bases@r1, give-change-bases@r1}
   The test checks deep chains, cycles, error propagation, and lazy graph
   access in Commit_graph.Make. *)
let test_commit_graph_unit () =
  let depth = 3000 in
  let deep_graph i = if i <= 0 then Ok [] else Ok [ i - 1 ] in
  let module Int_graph = Commit_graph.Make (Int) in
  Alcotest.(check (result (list int) unit))
    "deep chain merge_bases does not overflow stack" (Ok [ 1500 ])
    (Int_graph.merge_bases deep_graph depth 1500);
  Alcotest.(check (result (option int) unit))
    "deep chain change_base" (Ok (Some 1500))
    (Int_graph.change_base deep_graph ~default:(Some depth) 1500);
  let cyclic = function "a" -> Ok [ "b" ] | "b" -> Ok [ "a" ] | _ -> Ok [] in
  Alcotest.(check (result (list string) unit))
    "cyclic graph terminates with no merge base" (Ok [])
    (String_graph.merge_bases cyclic "a" "b");
  let untouched_called = ref false in
  let lazy_graph = function
    | "a" -> Ok []
    | "b" -> Ok [ "a" ]
    | "unreachable" ->
        untouched_called := true;
        Ok []
    | _ -> Error "missing"
  in
  Alcotest.(check (result (list string) string))
    "lazy graph reads only reachable" (Ok [ "a" ])
    (String_graph.merge_bases lazy_graph "a" "b");
  Alcotest.(check bool) "unreachable not queried" false !untouched_called;
  Alcotest.(check (result (option string) string))
    "change_base with None default" (Ok None)
    (String_graph.change_base lazy_graph ~default:None "missing");
  Alcotest.(check (result (list string) string))
    "merge_bases propagates error" (Error "missing")
    (String_graph.merge_bases lazy_graph "missing" "a")

(* @verifies changes#{give-merge-bases@r1, give-change-bases@r1}
   The property generates random commit DAGs and checks Commit_graph.Make
   merge_bases and change_base against an independent ancestry intersection
   reference implementation. *)
let prop_commit_graph_dag =
  let module Int_graph = Commit_graph.Make (Int) in
  let gen =
    let open Gen in
    let* n = int_range 1 18 in
    let* edges =
      flatten_list
        (List.init n (fun i ->
             if i = 0 then return []
             else
               let* k = int_range 0 (min 3 i) in
               list_size (return k) (int_bound (i - 1))))
    in
    let* a = int_bound (n - 1) in
    let* b = int_bound (n - 1) in
    return (Array.of_list edges, a, b)
  in
  let ancestry arr start =
    let rec dfs visited u =
      if List.mem u visited then visited
      else List.fold_left dfs (u :: visited) arr.(u)
    in
    dfs [] start
  in
  let ref_merge_bases arr a b =
    let anc_a = ancestry arr a in
    let anc_b = ancestry arr b in
    let common = List.filter (fun x -> List.mem x anc_b) anc_a in
    let maximal =
      List.filter
        (fun x ->
          not
            (List.exists
               (fun y -> y <> x && List.mem x (ancestry arr y))
               common))
        common
    in
    List.sort Int.compare maximal
  in
  property ~count:300
    ~name:"Commit_graph merge_bases and change_base match DAG oracle"
    ~print:(fun (arr, a, b) ->
      Printf.sprintf "n=%d a=%d b=%d" (Array.length arr) a b)
    gen
    (fun (arr, a, b) ->
      let graph u = Ok arr.(u) in
      let want = ref_merge_bases arr a b in
      let got_mb = Int_graph.merge_bases graph a b in
      let got_cb = Int_graph.change_base graph ~default:(Some b) a in
      let want_cb = match want with [ x ] -> Some x | _ -> None in
      got_mb = Ok want && got_cb = Ok want_cb)

let test_base_comparison_exhaustive () =
  let modes =
    [ Base_comparison.Branch_change; Base_comparison.Default_branch ]
  in
  let provideds =
    [
      Base_comparison.Not_provided;
      Base_comparison.Commit "p";
      Base_comparison.Not_a_commit;
      Base_comparison.Not_held;
      Base_comparison.Not_an_object_name;
    ]
  in
  let heads = [ None; Some "h" ] in
  let shallows = [ false; true ] in
  let parents_list = [ []; [ "p1" ]; [ "p1"; "p2" ] ] in
  let cbs = [ None; Some "cb" ] in
  let expected mode ~provided ~head ~shallow ~parents ~change_base =
    match provided with
    | Base_comparison.Commit c -> Base_comparison.Tree_of c
    | Base_comparison.Not_held -> Base_comparison.Lacking
    | Base_comparison.Not_a_commit | Base_comparison.Not_an_object_name ->
        Base_comparison.Invalid_base
    | Base_comparison.Not_provided -> (
        match mode with
        | Base_comparison.Branch_change -> (
            match (head, change_base) with
            | Some _, Some cb -> Base_comparison.Tree_of cb
            | _ -> Base_comparison.Lacking)
        | Base_comparison.Default_branch -> (
            match (head, shallow, parents) with
            | None, _, _ | _, true, _ -> Base_comparison.Lacking
            | Some _, false, [] -> Base_comparison.Empty
            | Some _, false, p :: _ -> Base_comparison.Tree_of p))
  in
  List.iter
    (fun mode ->
      List.iter
        (fun provided ->
          List.iter
            (fun head ->
              List.iter
                (fun shallow ->
                  List.iter
                    (fun parents ->
                      List.iter
                        (fun change_base ->
                          let want =
                            expected mode ~provided ~head ~shallow ~parents
                              ~change_base
                          in
                          let got =
                            Base_comparison.choose mode ~provided ~head ~shallow
                              ~parents ~change_base
                          in
                          Alcotest.(check bool)
                            "choose matches spec" true (want = got))
                        cbs)
                    parents_list)
                shallows)
            heads)
        provideds)
    modes

(* @verifies changes#give-commit-files@r1
   The test checks Commit_files.kind on all octal modes and invalid modes,
   duplicate byte-path handling, invalid valid-path filtering, and deep tree
   traversal without stack overflow. *)
let test_commit_files_unit () =
  let check_kind mode expected =
    Alcotest.(check bool)
      ("mode " ^ mode) true
      (Commit_files.kind mode = expected)
  in
  check_kind "40000" Commit_files.Tree_entry;
  check_kind "040000" Commit_files.Tree_entry;
  check_kind "100644" Commit_files.Regular_file_entry;
  check_kind "100664" Commit_files.Regular_file_entry;
  check_kind "100755" Commit_files.Regular_file_entry;
  check_kind "00100644" Commit_files.Regular_file_entry;
  check_kind "120000" Commit_files.Symbolic_link_entry;
  check_kind "160000" Commit_files.Submodule_entry;
  check_kind "" Commit_files.Submodule_entry;
  check_kind "100800" Commit_files.Submodule_entry;
  check_kind "abc" Commit_files.Submodule_entry;
  let dup_entries =
    [
      Commit_files.Regular_file { name = "dup.md"; blob = "1" };
      Commit_files.Regular_file { name = "dup.md"; blob = "2" };
      Commit_files.Regular_file { name = "ok.md"; blob = "ok" };
      Commit_files.Regular_file { name = " leading"; blob = "bad1" };
      Commit_files.Regular_file { name = "trailing "; blob = "bad2" };
      Commit_files.Regular_file { name = ".."; blob = "bad3" };
      Commit_files.Regular_file { name = "."; blob = "bad4" };
      Commit_files.Regular_file { name = "a\nb"; blob = "bad5" };
      Commit_files.Regular_file { name = "a\x00b"; blob = "bad6" };
    ]
  in
  let found = Commit_files.files dup_entries in
  Alcotest.(check (list (pair string string)))
    "filters duplicates and invalid paths"
    [ ("ok.md", "ok") ]
    (List.map (fun (p, b) -> (Text.encode (Path.to_text p), b)) found);
  let rec build_deep n acc =
    if n = 0 then acc
    else build_deep (n - 1) [ Commit_files.Tree { name = "d"; entries = acc } ]
  in
  let deep =
    build_deep 2500 [ Commit_files.Regular_file { name = "f"; blob = "end" } ]
  in
  let deep_files = Commit_files.files deep in
  Alcotest.(check int) "deep tree yields one file" 1 (List.length deep_files);
  let deep_path, deep_blob = List.hd deep_files in
  Alcotest.(check string) "deep blob" "end" deep_blob;
  Alcotest.(check (option string))
    "Commit_files.file finds deep path" (Some "end")
    (Commit_files.file deep deep_path)

let prop_commit_files_oracle =
  let name_gen =
    Gen.oneof_list
      [ "a"; "b"; "café"; "\xffbad"; " lead"; "trail "; "."; ".."; "x" ]
  in
  let entry_gen =
    Gen.fix
      (fun self depth ->
        let leaf =
          Gen.oneof
            [
              Gen.map2
                (fun name blob -> Commit_files.Regular_file { name; blob })
                name_gen
                (Gen.oneof_list [ "b1"; "b2" ]);
              Gen.map (fun name -> Commit_files.Other { name }) name_gen;
            ]
        in
        if depth <= 0 then leaf
        else
          Gen.oneof_weighted
            [
              (3, leaf);
              ( 2,
                Gen.map2
                  (fun name entries -> Commit_files.Tree { name; entries })
                  name_gen
                  (Gen.list_size (Gen.int_bound 3) (self (depth - 1))) );
            ])
      2
  in
  let gen = Gen.list_size (Gen.int_bound 5) entry_gen in
  property
    ~name:"Commit_files.files is sorted, unique, and matches Commit_files.file"
    ~print:(fun _ -> "<entries>")
    gen
    (fun entries ->
      let files = Commit_files.files entries in
      let rec is_strictly_sorted = function
        | [] | [ _ ] -> true
        | (p1, _) :: ((p2, _) :: _ as rest) ->
            Path.compare p1 p2 < 0 && is_strictly_sorted rest
      in
      is_strictly_sorted files
      && List.for_all (fun (p, b) -> Commit_files.file entries p = Some b) files)

let test_wildmatch_unit () =
  let check ?(case_fold = false) pat path expected =
    let compiled = Wildmatch.compile ~case_fold pat in
    Alcotest.(check bool)
      (Printf.sprintf "wildmatch %S on %S (fold=%b)" pat path case_fold)
      expected
      (Wildmatch.matches compiled path)
  in
  check "a" "a" true;
  check "a" "b" false;
  check "a?c" "abc" true;
  check "a?c" "a/c" false;
  check "a*c" "ac" true;
  check "a*c" "abbc" true;
  check "a*c" "a/c" false;
  check "a**c" "a/c" false;
  check "a**c" "abbc" true;
  check "**" "" true;
  check "**" "a/b/c" true;
  check "***" "a/b/c" true;
  check "**/a" "a" true;
  check "**/a" "x/a" true;
  check "**/a" "x/y/a" true;
  check "**/a" "xa" false;
  check "a/**" "a/x" true;
  check "a/**" "a/x/y" true;
  check "a/**" "a/" true;
  check "a/**" "a" false;
  check "a/**/b" "a/b" true;
  check "a/**/b" "a/x/b" true;
  check "a/**/b" "a/x/y/b" true;
  check "**\\/a" "/a" true;
  check "**\\/a" "x/a" true;
  check "**\\/a" "a" false;
  check "a\\*b" "a*b" true;
  check "a\\*b" "axb" false;
  check "a\\" "a\\" false;
  check "a\\" "a" false;
  check "[abc]" "b" true;
  check "[abc]" "d" false;
  check "[!abc]" "d" true;
  check "[!abc]" "a" false;
  check "[!abc]" "/" false;
  check "[^abc]" "d" true;
  check "[^abc]" "b" false;
  check "[^abc]" "/" false;
  check "[]a]" "]" true;
  check "[]a]" "a" true;
  check "[!]]" "]" false;
  check "[!]]" "x" true;
  check "[a-c]" "b" true;
  check "[a-c]" "d" false;
  check "[a-]" "-" true;
  check "[-a]" "-" true;
  check "[\\]]" "]" true;
  check "[[:alnum:]]" "7" true;
  check "[[:alnum:]]" "_" false;
  check "[[:alpha:]]" "Z" true;
  check "[[:alpha:]]" "5" false;
  check "[[:blank:]]" "\t" true;
  check "[[:blank:]]" "\n" false;
  check "[[:cntrl:]]" "\x01" true;
  check "[[:cntrl:]]" "a" false;
  check "[[:digit:]]" "9" true;
  check "[[:digit:]]" "a" false;
  check "[[:graph:]]" "!" true;
  check "[[:graph:]]" " " false;
  check "[[:lower:]]" "m" true;
  check "[[:lower:]]" "M" false;
  check "[[:print:]]" " " true;
  check "[[:print:]]" "\x07" false;
  check "[[:punct:]]" "!" true;
  check "[[:punct:]]" "a" false;
  check "[[:space:]]" "\n" true;
  check "[[:space:]]" "a" false;
  check "[[:upper:]]" "Q" true;
  check "[[:upper:]]" "q" false;
  check "[[:xdigit:]]" "f" true;
  check "[[:xdigit:]]" "g" false;
  check "[[:bogus:]]" "a" false;
  check "[abc" "a" false;
  check ~case_fold:true "Foo/Bar" "fOO/bAR" true;
  check ~case_fold:true "[a-c]" "B" true;
  check ~case_fold:true "[[:lower:]]" "M" true;
  check ~case_fold:true "[[:upper:]]" "m" true;
  check ~case_fold:true "[!A]" "a" false;
  let evil = String.concat "" (List.init 25 (fun _ -> "a*")) ^ "b" in
  let target = String.make 100 'a' in
  check evil target false

let prop_wildmatch_case_fold_and_totality =
  let toggle_ascii =
    String.map (fun c ->
        if c >= 'a' && c <= 'z' then Char.chr (Char.code c - 32)
        else if c >= 'A' && c <= 'Z' then Char.chr (Char.code c + 32)
        else c)
  in
  let char_gen =
    Gen.oneof_list
      [ 'a'; 'A'; 'b'; 'B'; '/'; '*'; '?'; '['; ']'; '!'; '^'; '-'; '\\'; ':' ]
  in
  let gen =
    Gen.pair
      (Gen.string_size ~gen:char_gen (Gen.int_bound 14))
      (Gen.string_size ~gen:char_gen (Gen.int_bound 14))
  in
  property ~name:"Wildmatch is total and case_fold is ASCII-case-invariant"
    ~print:(fun (p, s) -> Printf.sprintf "pat=%S path=%S" p s)
    gen
    (fun (pat, path) ->
      let m_plain = Wildmatch.compile ~case_fold:false pat in
      let _ = Wildmatch.matches m_plain path in
      let m_fold = Wildmatch.compile ~case_fold:true pat in
      Wildmatch.matches m_fold path
      = Wildmatch.matches m_fold (toggle_ascii path))

let test_ignore_unit () =
  Alcotest.(check bool)
    "invalid UTF-8 returns None" true
    (Option.is_none (Ignore.of_content ~base:"" "\xff\n"));
  Alcotest.(check bool)
    "trailing CR returns None" true
    (Option.is_none (Ignore.of_content ~base:"" "a.md\r"));
  Alcotest.(check bool)
    "embedded NUL returns None" true
    (Option.is_none (Ignore.of_content ~base:"" "a\x00b\n"));
  let src base text =
    match Ignore.of_content ~base text with
    | Some s -> s
    | None -> Alcotest.failf "expected Some source for %S" text
  in
  let root_src =
    src ""
      "\xef\xbb\xbf# comment\n\
       *.log   \n\
       !important.log\n\
       build/\n\
       /top.txt\n\
       trail\\ \n\
       \\#hash\n\
       \\!bang\n"
  in
  let sub_src = src "sub" "!a.log\nlocal.tmp\n/only_here\n" in
  let fb1 = src "" "*.fb\n!keep.fb\n" in
  let fb2 = src "" "keep.fb\nglobal.tmp\n" in
  let m =
    ( (Ignore.empty ~case_fold:false |> fun t -> Ignore.push t root_src)
    |> fun t -> Ignore.push t sub_src )
    |> fun t -> Ignore.with_fallback t [ fb1; fb2 ]
  in
  Alcotest.(check bool)
    "log ignored at root" true
    (Ignore.ignored m "a.log" ~is_directory:false);
  Alcotest.(check bool)
    "important.log negated" false
    (Ignore.ignored m "important.log" ~is_directory:false);
  Alcotest.(check bool)
    "sub overrides root for sub/a.log" false
    (Ignore.ignored m "sub/a.log" ~is_directory:false);
  Alcotest.(check bool)
    "sub pattern does not match outside sub" false
    (Ignore.ignored m "local.tmp" ~is_directory:false);
  Alcotest.(check bool)
    "sub pattern does not match sub2" false
    (Ignore.ignored m "sub2/local.tmp" ~is_directory:false);
  Alcotest.(check bool)
    "sub anchored matches sub/only_here" true
    (Ignore.ignored m "sub/only_here" ~is_directory:false);
  Alcotest.(check bool)
    "sub anchored does not match deeper" false
    (Ignore.ignored m "sub/deep/only_here" ~is_directory:false);
  Alcotest.(check bool)
    "build/ matches dir" true
    (Ignore.ignored m "build" ~is_directory:true);
  Alcotest.(check bool)
    "build/ does not match file" false
    (Ignore.ignored m "build" ~is_directory:false);
  Alcotest.(check bool)
    "/top.txt matches root" true
    (Ignore.ignored m "top.txt" ~is_directory:false);
  Alcotest.(check bool)
    "/top.txt does not match nested" false
    (Ignore.ignored m "d/top.txt" ~is_directory:false);
  Alcotest.(check bool)
    "escaped trailing space" true
    (Ignore.ignored m "trail " ~is_directory:false);
  Alcotest.(check bool)
    "escaped hash" true
    (Ignore.ignored m "#hash" ~is_directory:false);
  Alcotest.(check bool)
    "escaped bang" true
    (Ignore.ignored m "!bang" ~is_directory:false);
  Alcotest.(check bool)
    "fallback fb1 wins over fb2" false
    (Ignore.ignored m "keep.fb" ~is_directory:false);
  Alcotest.(check bool)
    "fallback fb2 applies" true
    (Ignore.ignored m "global.tmp" ~is_directory:false);
  let m_replaced = Ignore.with_fallback m [] in
  Alcotest.(check bool)
    "with_fallback replaces earlier fallbacks" false
    (Ignore.ignored m_replaced "global.tmp" ~is_directory:false);
  let m_fold = Ignore.push (Ignore.empty ~case_fold:true) root_src in
  Alcotest.(check bool)
    "case_fold matches uppercase" true
    (Ignore.ignored m_fold "FOO.LOG" ~is_directory:false);
  let non_utf8_src = Option.get (Ignore.of_content ~base:"" "/caf?.log\n") in
  let m_non_utf8 = Ignore.push (Ignore.empty ~case_fold:false) non_utf8_src in
  Alcotest.(check bool)
    "valid UTF-8 wildcard ignores non-UTF-8 byte path" true
    (Ignore.ignored m_non_utf8 "caf\xe9.log" ~is_directory:false);
  Alcotest.(check bool)
    "valid UTF-8 wildcard leaves unrelated path unignored" false
    (Ignore.ignored m_non_utf8 "a.md" ~is_directory:false)

let prop_ignore_of_content_validity =
  let gen =
    Gen.oneof
      [
        Gen.string_size ~gen:Gen.printable (Gen.int_bound 40);
        Gen.map
          (fun s -> s ^ "\r")
          (Gen.string_size ~gen:Gen.printable (Gen.int_bound 15));
        Gen.map
          (fun s -> s ^ "\x00x")
          (Gen.string_size ~gen:Gen.printable (Gen.int_bound 15));
        Gen.return "\xff\xfe";
      ]
  in
  property
    ~name:"Ignore.of_content accepts iff valid UTF-8 without trailing CR or NUL"
    ~print:String.escaped gen (fun s ->
      let valid =
        String.is_valid_utf_8 s
        && (not (String.contains s '\x00'))
        && (String.length s = 0 || s.[String.length s - 1] <> '\r')
      in
      Option.is_some (Ignore.of_content ~base:"" s) = valid)

(* @verifies changes#give-working-tree-files@r1
   The test checks lazy directory listing, tracked files inside ignored
   directories, non-directory roots, and error propagation in
   Working_tree_files.paths and Working_tree_files.find. *)
let test_working_tree_files_unit () =
  let ignored_dir_listed = ref false in
  let sibling_dir_listed = ref false in
  let root =
    Working_tree.Directory
      (fun () ->
        Ok
          [
            {
              Working_tree.name = "ignored_dir";
              ignored = true;
              node =
                Working_tree.Directory
                  (fun () ->
                    ignored_dir_listed := true;
                    Ok
                      [
                        {
                          Working_tree.name = "secret.md";
                          ignored = false;
                          node =
                            Working_tree.Regular_file
                              {
                                executable = false;
                                content = (fun () -> Ok "s");
                              };
                        };
                      ]);
            };
            {
              Working_tree.name = "sibling";
              ignored = false;
              node =
                Working_tree.Directory
                  (fun () ->
                    sibling_dir_listed := true;
                    Ok []);
            };
            {
              Working_tree.name = ".git";
              ignored = false;
              node = Working_tree.Directory (fun () -> Ok []);
            };
            {
              Working_tree.name = "nested";
              ignored = false;
              node =
                Working_tree.Directory
                  (fun () ->
                    Ok
                      [
                        {
                          Working_tree.name = ".git";
                          ignored = false;
                          node =
                            Working_tree.Regular_file
                              {
                                executable = false;
                                content =
                                  (fun () ->
                                    Ok "gitdir: ../.git/modules/nested\n");
                              };
                        };
                        {
                          Working_tree.name = "inner.md";
                          ignored = false;
                          node =
                            Working_tree.Regular_file
                              {
                                executable = false;
                                content = (fun () -> Ok "n");
                              };
                        };
                      ]);
            };
            {
              Working_tree.name = "keep.md";
              ignored = false;
              node =
                Working_tree.Regular_file
                  { executable = false; content = (fun () -> Ok "k") };
            };
          ])
  in
  let ps = Result.get_ok (Working_tree_files.paths ~root ~tracked:[]) in
  Alcotest.(check (list string))
    "paths omits ignored dir and nested git repo without tracked files"
    [ "keep.md" ]
    (List.map (fun p -> Text.encode (Path.to_text p)) ps);
  Alcotest.(check bool)
    "untracked ignored dir not listed" false !ignored_dir_listed;
  sibling_dir_listed := false;
  Alcotest.(check (option string))
    "find locates keep.md without listing sibling" (Some "k")
    (Result.get_ok
       (Working_tree_files.find ~root ~tracked:[] (path_of "keep.md")));
  Alcotest.(check (option string))
    "find omits file inside nested git repo" None
    (Result.get_ok
       (Working_tree_files.find ~root ~tracked:[ "nested/inner.md" ]
          (path_of "nested/inner.md")));
  Alcotest.(check bool)
    "sibling dir not listed by find" false !sibling_dir_listed;
  let ps_tracked =
    Result.get_ok
      (Working_tree_files.paths ~root ~tracked:[ "ignored_dir/secret.md" ])
  in
  Alcotest.(check (list string))
    "tracked file under ignored dir is included"
    [ "ignored_dir/secret.md"; "keep.md" ]
    (List.map (fun p -> Text.encode (Path.to_text p)) ps_tracked);
  Alcotest.(check bool)
    "ignored dir listed when tracked under it" true !ignored_dir_listed;
  let non_dir_root =
    Working_tree.Regular_file
      { executable = false; content = (fun () -> Ok "x") }
  in
  Alcotest.(check (list string))
    "non-directory root gives empty paths" []
    (List.map
       (fun p -> Text.encode (Path.to_text p))
       (Result.get_ok (Working_tree_files.paths ~root:non_dir_root ~tracked:[])));
  Alcotest.(check (option string))
    "non-directory root find gives None" None
    (Result.get_ok
       (Working_tree_files.find ~root:non_dir_root ~tracked:[] (path_of "a")));
  let err_root = Working_tree.Directory (fun () -> Error "read fail") in
  Alcotest.(check bool)
    "paths propagates error" true
    (Working_tree_files.paths ~root:err_root ~tracked:[] = Error "read fail");
  Alcotest.(check bool)
    "find propagates error" true
    (Working_tree_files.find ~root:err_root ~tracked:[] (path_of "a")
    = Error "read fail")

(* @verifies changes#{run-no-configured-programs@r1, give-uncommitted-work@r1}
   The test checks Checkin.convert for EOL attributes, text=auto binary
   heuristics, macro definitions and precedence, clean-filter refusal across
   every filter driver setting, and non-application of ident and
   working-tree-encoding. *)
let test_checkin_unit () =
  let empty_settings = Settings.of_entries [] in
  let empty_attrs = Checkin.stack [] in
  let no_cr () = Ok false in
  let has_cr () = Ok true in
  let boom_cr () = Alcotest.fail "index_has_cr must not be called" in
  let check_conv msg settings attrs path ~index_has_cr content expected =
    match Checkin.convert settings attrs ~path ~index_has_cr content with
    | Ok outcome -> Alcotest.(check bool) msg true (outcome = expected)
    | Error e -> Alcotest.failf "%s: unexpected error %s" msg e
  in
  check_conv "default leaves CRLF" empty_settings empty_attrs "a.txt"
    ~index_has_cr:boom_cr "a\r\nb\r\n" (Checkin.Converted "a\r\nb\r\n");
  let attrs_text =
    Checkin.attributes_of_content ~base:""
      "\xef\xbb\xbf*.txt text\n*.bin binary\n"
  in
  check_conv "text strips CRLF even with NUL" empty_settings attrs_text "a.txt"
    ~index_has_cr:boom_cr "a\x00\r\nb\r\n" (Checkin.Converted "a\x00\nb\n");
  check_conv "binary unsets text" empty_settings attrs_text "a.bin"
    ~index_has_cr:boom_cr "a\r\nb\r\n" (Checkin.Converted "a\r\nb\r\n");
  let attrs_eol =
    Checkin.attributes_of_content ~base:""
      "*.lf eol=lf\n\
       *.crlf eol=crlf\n\
       *.legacy crlf\n\
       *.legacyin crlf=input\n\
       *.noleg -crlf\n\
       *.id ident working-tree-encoding=UTF-16\n"
  in
  check_conv "eol=lf strips CRLF" empty_settings attrs_eol "a.lf"
    ~index_has_cr:boom_cr "a\r\nb" (Checkin.Converted "a\nb");
  check_conv "eol=crlf strips CRLF on check-in" empty_settings attrs_eol
    "a.crlf" ~index_has_cr:boom_cr "a\r\nb" (Checkin.Converted "a\nb");
  check_conv "legacy crlf strips CRLF" empty_settings attrs_eol "a.legacy"
    ~index_has_cr:boom_cr "a\r\nb" (Checkin.Converted "a\nb");
  check_conv "legacy crlf=input strips CRLF" empty_settings attrs_eol
    "a.legacyin" ~index_has_cr:boom_cr "a\r\nb" (Checkin.Converted "a\nb");
  check_conv "legacy -crlf keeps CRLF" empty_settings attrs_eol "a.noleg"
    ~index_has_cr:boom_cr "a\r\nb" (Checkin.Converted "a\r\nb");
  check_conv "ident and working-tree-encoding skipped" empty_settings attrs_eol
    "a.id" ~index_has_cr:boom_cr "$Id: 1234$\r\n"
    (Checkin.Converted "$Id: 1234$\r\n");
  let attrs_auto = Checkin.attributes_of_content ~base:"" "* text=auto\n" in
  check_conv "text=auto converts plain text when index has no CR" empty_settings
    attrs_auto "a.txt" ~index_has_cr:no_cr "hi\r\n" (Checkin.Converted "hi\n");
  check_conv "text=auto keeps CRLF when index has CR" empty_settings attrs_auto
    "a.txt" ~index_has_cr:has_cr "hi\r\n" (Checkin.Converted "hi\r\n");
  check_conv "text=auto binary on NUL" empty_settings attrs_auto "a.txt"
    ~index_has_cr:no_cr "hi\x00\r\n" (Checkin.Converted "hi\x00\r\n");
  check_conv "text=auto binary on lone CR" empty_settings attrs_auto "a.txt"
    ~index_has_cr:no_cr "hi\rthere\r\n" (Checkin.Converted "hi\rthere\r\n");
  check_conv "text=auto trailing 0x1A does not count as non-printable"
    empty_settings attrs_auto "a.txt" ~index_has_cr:no_cr "a\r\n\x1a"
    (Checkin.Converted "a\n\x1a");
  check_conv "text=auto 128 printable + 1 non-printable is text" empty_settings
    attrs_auto "a.txt" ~index_has_cr:no_cr
    (String.make 128 'a' ^ "\x01\r\n")
    (Checkin.Converted (String.make 128 'a' ^ "\x01\n"));
  check_conv "text=auto 127 printable + 1 non-printable is binary"
    empty_settings attrs_auto "a.txt" ~index_has_cr:no_cr
    (String.make 127 'a' ^ "\x01\r\n")
    (Checkin.Converted (String.make 127 'a' ^ "\x01\r\n"));
  let settings_autocrlf =
    Settings.of_entries [ ("core.autocrlf", Some "true") ]
  in
  check_conv "core.autocrlf=true converts plain text" settings_autocrlf
    empty_attrs "a.txt" ~index_has_cr:no_cr "a\r\n" (Checkin.Converted "a\n");
  let settings_autocrlf_in =
    Settings.of_entries [ ("core.autocrlf", Some "input") ]
  in
  check_conv "core.autocrlf=input converts plain text" settings_autocrlf_in
    empty_attrs "a.txt" ~index_has_cr:no_cr "a\r\n" (Checkin.Converted "a\n");
  let attrs_filter =
    Checkin.attributes_of_content ~base:""
      "*.sec filter=myfilt\n\
       !ignored.sec filter=myfilt\n\
       dir/ filter=myfilt\n\
       \"a b.sec\" filter=myfilt\n"
  in
  let s_clean = Settings.of_entries [ ("filter.myfilt.clean", Some "cat") ] in
  let s_proc = Settings.of_entries [ ("filter.myfilt.process", Some "proc") ] in
  let s_empty = Settings.of_entries [ ("filter.myfilt.clean", Some "") ] in
  check_conv "clean filter returns Clean_filter" s_clean attrs_filter "x.sec"
    ~index_has_cr:boom_cr "hi\r\n" Checkin.Clean_filter;
  check_conv "process filter returns Clean_filter" s_proc attrs_filter "x.sec"
    ~index_has_cr:boom_cr "hi\r\n" Checkin.Clean_filter;
  check_conv "quoted pattern matches space" s_clean attrs_filter "a b.sec"
    ~index_has_cr:boom_cr "hi\r\n" Checkin.Clean_filter;
  check_conv "empty clean command does not trigger Clean_filter" s_empty
    attrs_filter "x.sec" ~index_has_cr:boom_cr "hi\r\n"
    (Checkin.Converted "hi\r\n");
  check_conv "unconfigured filter driver does not trigger Clean_filter"
    empty_settings attrs_filter "x.sec" ~index_has_cr:boom_cr "hi\r\n"
    (Checkin.Converted "hi\r\n");
  let attrs_macro_root =
    Checkin.attributes_of_content ~base:"" "[attr]mytext text\n*.m mytext\n"
  in
  let attrs_macro_sub =
    Checkin.attributes_of_content ~base:"sub" "[attr]submac text\n*.s submac\n"
  in
  let stacked = Checkin.stack [ attrs_macro_root; attrs_macro_sub ] in
  check_conv "root macro applies" empty_settings stacked "a.m"
    ~index_has_cr:boom_cr "a\r\n" (Checkin.Converted "a\n");
  check_conv "subdirectory macro is ignored" empty_settings stacked "sub/a.s"
    ~index_has_cr:boom_cr "a\r\n" (Checkin.Converted "a\r\n");
  let attrs_override =
    Checkin.stack
      [
        Checkin.attributes_of_content ~base:"" "*.sec filter=myfilt\n";
        Checkin.attributes_of_content ~base:"sub" "*.sec -filter\n";
      ]
  in
  check_conv "higher precedence -filter cancels clean filter" s_clean
    attrs_override "sub/x.sec" ~index_has_cr:boom_cr "hi\r\n"
    (Checkin.Converted "hi\r\n");
  Alcotest.(check bool)
    "convert propagates index_has_cr error" true
    (Checkin.convert empty_settings attrs_auto ~path:"a.txt"
       ~index_has_cr:(fun () -> Error "blob err")
       "a\r\n"
    = Error "blob err")

let prop_checkin_text_crlf_single_pass =
  let attrs = Checkin.attributes_of_content ~base:"" "* text\n" in
  let settings = Settings.of_entries [] in
  let char_gen = Gen.oneof_list [ 'a'; 'b'; '\r'; '\n'; '\x00' ] in
  let gen = Gen.string_size ~gen:char_gen (Gen.int_bound 40) in
  let ref_strip s =
    let n = String.length s in
    let buf = Buffer.create n in
    for i = 0 to n - 1 do
      if s.[i] = '\r' && i + 1 < n && s.[i + 1] = '\n' then ()
      else Buffer.add_char buf s.[i]
    done;
    Buffer.contents buf
  in
  property ~name:"Checkin.convert with text removes each CR right before LF"
    ~print:String.escaped gen (fun s ->
      match
        Checkin.convert settings attrs ~path:"f"
          ~index_has_cr:(fun () -> Ok false)
          s
      with
      | Ok (Checkin.Converted c1) -> String.equal c1 (ref_strip s)
      | _ -> false)

(* @verifies changes#give-uncommitted-work@r1
   The test checks mode_of_text, excluded-prefix boundary matching, lazy
   traversal of ignored and submodule directories, and error propagation in
   Uncommitted_work.check. *)
let test_uncommitted_work_unit () =
  Alcotest.(check bool)
    "100644" true
    (Uncommitted_work.mode_of_text "100644" = Some Uncommitted_work.Regular);
  Alcotest.(check bool)
    "100664" true
    (Uncommitted_work.mode_of_text "100664" = Some Uncommitted_work.Regular);
  Alcotest.(check bool)
    "100755" true
    (Uncommitted_work.mode_of_text "100755" = Some Uncommitted_work.Executable);
  Alcotest.(check bool)
    "120000" true
    (Uncommitted_work.mode_of_text "120000"
    = Some Uncommitted_work.Symbolic_link);
  Alcotest.(check bool)
    "160000" true
    (Uncommitted_work.mode_of_text "160000" = Some Uncommitted_work.Submodule);
  Alcotest.(check bool)
    "invalid mode" true
    (Uncommitted_work.mode_of_text "40000" = None);
  let ignored_listed = ref false in
  let root =
    Working_tree.Directory
      (fun () ->
        Ok
          [
            {
              Working_tree.name = "build";
              ignored = true;
              node =
                Working_tree.Directory
                  (fun () ->
                    ignored_listed := true;
                    Ok []);
            };
            {
              Working_tree.name = "excl_extra";
              ignored = false;
              node =
                Working_tree.Regular_file
                  {
                    executable = false;
                    content = (fun () -> Ok (Checkin.Converted "x"));
                  };
            };
          ])
  in
  let dummy_sub _ =
    {
      Uncommitted_work.head = (fun () -> Ok None);
      dirty = (fun () -> Ok false);
    }
  in
  let dirty =
    Result.get_ok
      (Uncommitted_work.check ~head:[] ~index:[] ~file_mode:true
         ~excluded:[ "excl" ] ~equal_id:String.equal
         ~same_blob:(fun a b -> Ok (String.equal a b))
         ~submodule:dummy_sub ~root)
  in
  Alcotest.(check bool) "excluded prefix does not exclude excl_extra" true dirty;
  Alcotest.(check bool) "ignored untracked dir not listed" false !ignored_listed;
  let head_e =
    [
      { Uncommitted_work.path = "a"; mode = Uncommitted_work.Regular; id = "1" };
    ]
  in
  let idx_e =
    [
      {
        Uncommitted_work.path = "a";
        mode = Uncommitted_work.Regular;
        id = "1";
        stage = 0;
        skip_worktree = false;
        assume_unchanged = false;
      };
    ]
  in
  let root_a =
    Working_tree.Directory
      (fun () ->
        Ok
          [
            {
              Working_tree.name = "a";
              ignored = false;
              node =
                Working_tree.Regular_file
                  {
                    executable = false;
                    content = (fun () -> Ok (Checkin.Converted "1"));
                  };
            };
          ])
  in
  Alcotest.(check (result bool string))
    "propagates same_blob error" (Error "blob fail")
    (Uncommitted_work.check ~head:head_e ~index:idx_e ~file_mode:true
       ~excluded:[] ~equal_id:String.equal
       ~same_blob:(fun _ _ -> Error "blob fail")
       ~submodule:dummy_sub ~root:root_a)

let test_environment_unit () =
  Alcotest.(check bool)
    "relative git path rejected" true
    (Result.is_error (Environment.make ~variables:[] ~git:(Some "bin/git")));
  Alcotest.(check bool)
    "empty PATH gives No_git" true
    (Result.is_error
       (Environment.make ~variables:[ "PATH=rel:./bin" ] ~git:None));
  let env =
    match
      Environment.make
        ~variables:
          [
            "NOEQUALS";
            "FOO=first";
            "FOO=second";
            "PATH=relative:/usr/bin:.:/bin";
            "HOME=/tmp/home";
            "XDG_CONFIG_HOME=/tmp/xdg";
            "GIT_CONFIG_GLOBAL=/tmp/gcfg";
            "GIT_CONFIG_SYSTEM=/tmp/scfg";
            "GIT_CONFIG_NOSYSTEM=1";
            "GIT_CONFIG_COUNT=1";
            "GIT_CONFIG_KEY_0=user.name";
            "GIT_CONFIG_VALUE_0=test";
            "GIT_CONFIG_PARAMETERS='a=b'";
            "GIT_ATTR_NOSYSTEM=1";
            "GIT_CEILING_DIRECTORIES=/tmp";
            "GIT_DISCOVERY_ACROSS_FILESYSTEM=1";
            "GIT_DIR=/tmp/gd";
            "GIT_WORK_TREE=/tmp/wt";
            "GIT_COMMON_DIR=/tmp/cd";
            "GIT_INDEX_FILE=/tmp/idx";
            "GIT_OBJECT_DIRECTORY=/tmp/obj";
            "GIT_ALTERNATE_OBJECT_DIRECTORIES=/tmp/alt";
            "GIT_NO_LAZY_FETCH=0";
            "GIT_NO_REPLACE_OBJECTS=0";
            "GIT_OPTIONAL_LOCKS=1";
            "GIT_TERMINAL_PROMPT=1";
            "LC_ALL=en_US.UTF-8";
            "GIT_SSH_COMMAND=evil";
            "UNRELATED=secret";
          ]
        ~git:(Some "/usr/bin/git")
    with
    | Ok e -> e
    | Error (Environment.No_git m) -> Alcotest.fail m
  in
  Alcotest.(check string) "git path" "/usr/bin/git" (Environment.git env);
  Alcotest.(check (option string))
    "last duplicate wins" (Some "second")
    (Environment.variable env "FOO");
  Alcotest.(check (option string))
    "no-equals ignored" None
    (Environment.variable env "NOEQUALS");
  let to_pairs arr =
    Array.to_list arr
    |> List.map (fun s ->
        match String.index_opt s '=' with
        | Some i ->
            (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))
        | None -> (s, ""))
  in
  let sel = to_pairs (Environment.child env ~selecting:true) in
  let nosel = to_pairs (Environment.child env ~selecting:false) in
  List.iter
    (fun (k, v) ->
      Alcotest.(check (option string))
        ("fixed " ^ k) (Some v) (List.assoc_opt k sel);
      Alcotest.(check (option string))
        ("fixed nosel " ^ k) (Some v) (List.assoc_opt k nosel))
    [
      ("GIT_TERMINAL_PROMPT", "0");
      ("GIT_OPTIONAL_LOCKS", "0");
      ("GIT_NO_LAZY_FETCH", "1");
      ("GIT_NO_REPLACE_OBJECTS", "1");
      ("LC_ALL", "C");
      ("PATH", "/usr/bin:/bin");
      ("HOME", "/tmp/home");
      ("XDG_CONFIG_HOME", "/tmp/xdg");
      ("GIT_CONFIG_GLOBAL", "/tmp/gcfg");
      ("GIT_CONFIG_SYSTEM", "/tmp/scfg");
      ("GIT_CONFIG_NOSYSTEM", "1");
      ("GIT_CONFIG_COUNT", "1");
      ("GIT_CONFIG_KEY_0", "user.name");
      ("GIT_CONFIG_VALUE_0", "test");
      ("GIT_CONFIG_PARAMETERS", "'a=b'");
      ("GIT_ATTR_NOSYSTEM", "1");
      ("GIT_CEILING_DIRECTORIES", "/tmp");
      ("GIT_DISCOVERY_ACROSS_FILESYSTEM", "1");
    ];
  List.iter
    (fun k ->
      Alcotest.(check bool) ("stripped " ^ k) true (not (List.mem_assoc k sel));
      Alcotest.(check bool)
        ("stripped nosel " ^ k) true
        (not (List.mem_assoc k nosel)))
    [ "GIT_SSH_COMMAND"; "UNRELATED"; "FOO" ];
  List.iter
    (fun k ->
      Alcotest.(check bool) ("selecting keeps " ^ k) true (List.mem_assoc k sel);
      Alcotest.(check bool)
        ("non-selecting drops " ^ k)
        true
        (not (List.mem_assoc k nosel)))
    [
      "GIT_DIR";
      "GIT_WORK_TREE";
      "GIT_COMMON_DIR";
      "GIT_INDEX_FILE";
      "GIT_OBJECT_DIRECTORY";
      "GIT_ALTERNATE_OBJECT_DIRECTORIES";
    ]

let env_of_array arr =
  match Environment.make ~variables:(Array.to_list arr) ~git:None with
  | Ok e -> e
  | Error (Environment.No_git m) -> Alcotest.failf "no git in env: %s" m

let unwrap_repo msg = function
  | Ok v -> v
  | Error (Repository.Not_a_repository { directory; detail }) ->
      Alcotest.failf "%s: Not_a_repository (%s): %s" msg directory detail
  | Error Repository.No_working_tree -> Alcotest.failf "%s: No_working_tree" msg
  | Error (Repository.Git_failed { arguments; stderr; _ }) ->
      Alcotest.failf "%s: Git_failed (%s): %s" msg
        (String.concat " " arguments)
        stderr
  | Error (Repository.Malformed_output { arguments; detail }) ->
      Alcotest.failf "%s: Malformed_output (%s): %s" msg
        (String.concat " " arguments)
        detail
  | Error (Repository.Missing_object id) ->
      Alcotest.failf "%s: Missing_object %s" msg (Object_id.to_hex id)
  | Error (Repository.Cannot_read { path; detail }) ->
      Alcotest.failf "%s: Cannot_read (%s): %s" msg path detail

let write_exec path content =
  Out_channel.with_open_bin path (fun oc ->
      Out_channel.output_string oc content);
  Unix.chmod path 0o755

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks that a trailing space of an ignore line stays only when an
   odd count of backslashes comes right before it, as git reads the line. *)
let test_ignore_escaped_trailing_space () =
  let ignored text path =
    match Ignore.of_content ~base:"" text with
    | Some source ->
        Ignore.ignored
          (Ignore.push (Ignore.empty ~case_fold:false) source)
          path ~is_directory:false
    | None -> Alcotest.failf "no source for %S" text
  in
  List.iter
    (fun (text, path, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%S ignores %S" text path)
        expected (ignored text path))
    [
      ("bar\\\\ \n", "bar\\", true);
      ("bar\\\\ \n", "bar\\ ", false);
      ("bar\\\\\\ \n", "bar\\ ", true);
      ("bar\\\\\\ \n", "bar\\", false);
      ("bar\\\\\\ \n", "bar\\\\ ", false);
      ("\\ \n", " ", true);
      ("foo\\\n", "foo\\", false);
      ("foo\\\n", "foo", false);
      ("a\\  \n", "a ", true);
      ("a\\  \n", "a", false);
      ("a\\  \n", "a  ", false);
      ("x\\\\\\\\ \n", "x\\\\", true);
      ("x\\\\\\\\ \n", "x\\\\ ", false);
      ("q\\ \\ \n", "q  ", true);
      ("q\\ \\ \n", "q ", false);
    ]

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks Settings.bool on signed, hexadecimal, octal, and unit
   integers, on leading white space, and on the integer range of git-config,
   with the results of git config --type=bool. *)
let test_settings_bool_integers () =
  List.iter
    (fun (text, expected) ->
      let settings = Settings.of_entries [ ("a.b", Some text) ] in
      Alcotest.(check (option bool))
        (Printf.sprintf "%S" text) expected
        (Settings.bool settings "a.b"))
    [
      ("+0", Some false);
      ("+1", Some true);
      ("+42", Some true);
      ("-0", Some false);
      ("-1", Some true);
      ("0k", Some false);
      ("1k", Some true);
      ("1K", Some true);
      ("0M", Some false);
      ("1m", Some true);
      ("1g", Some true);
      ("1G", Some true);
      ("1x", None);
      ("0x1", Some true);
      ("0X1", Some true);
      ("0x0", Some false);
      ("0x", None);
      ("0xg", None);
      ("-0x1", Some true);
      ("0xa", Some true);
      ("0x7fffffff", Some true);
      ("0x80000000", None);
      ("010", Some true);
      ("08", None);
      ("00", Some false);
      (" 1", Some true);
      ("\t0", Some false);
      ("\n1", Some true);
      ("\0111", Some true);
      ("\0120", Some false);
      ("\r1", Some true);
      ("1 ", None);
      ("2147483647", Some true);
      ("2147483648", None);
      ("-2147483648", Some true);
      ("-2147483649", None);
      ("2097151k", Some true);
      ("2097152k", None);
      ("-2097152k", Some true);
      ("-2097153k", None);
      ("2047m", Some true);
      ("2048m", None);
      ("-2048m", Some true);
      ("-2049m", None);
      ("2g", None);
      ("-2g", Some true);
      ("-3g", None);
      ("+", None);
      ("-", None);
      ("k", None);
      ("+k", None);
      ("++1", None);
      ("+-1", None);
      ("0b1", None);
      ("1kk", None);
      ("1 k", None);
      ("99999999999999999999999999999", None);
      ("1024k", Some true);
      ("1048575m", None);
    ]

(* @verifies changes#{give-uncommitted-work@r1, run-no-configured-programs@r1}
   The test checks that core.autocrlf = input matches in any case, that the
   last entry of a filter setting decides whether the filter applies, and
   that an empty filter.<driver>.process turns off filter.<driver>.clean. *)
let test_checkin_overrides () =
  let attributes =
    Checkin.attributes_of_content ~base:"" "*.f filter=x\n*.t -text\n"
  in
  let convert entries path content =
    Checkin.convert
      (Settings.of_entries entries)
      attributes ~path
      ~index_has_cr:(fun () -> Ok false)
      content
  in
  let check name entries path content expected =
    Alcotest.(check bool) name true (convert entries path content = expected)
  in
  List.iter
    (fun value ->
      check
        ("core.autocrlf = " ^ value)
        [ ("core.autocrlf", Some value) ]
        "a.txt" "a\r\nb\r\n" (Ok (Checkin.Converted "a\nb\n")))
    [ "input"; "INPUT"; "Input" ];
  check "core.autocrlf = inputs is no setting"
    [ ("core.autocrlf", Some "inputs") ]
    "a.txt" "a\r\nb\r\n" (Ok (Checkin.Converted "a\r\nb\r\n"));
  check "a later empty clean turns the filter off"
    [ ("filter.x.clean", Some "false"); ("filter.x.clean", Some "") ]
    "a.f" "a\r\n" (Ok (Checkin.Converted "a\r\n"));
  check "a later clean turns the filter on"
    [ ("filter.x.clean", Some ""); ("filter.x.clean", Some "false") ]
    "a.f" "a\r\n" (Ok Checkin.Clean_filter);
  check "an empty process turns clean off"
    [ ("filter.x.clean", Some "false"); ("filter.x.process", Some "") ]
    "a.f" "a\r\n" (Ok (Checkin.Converted "a\r\n"));
  check "a process applies"
    [ ("filter.x.process", Some "p") ]
    "a.f" "a\r\n" (Ok Checkin.Clean_filter);
  check "a clean with no value does not apply"
    [ ("filter.x.clean", Some "false"); ("filter.x.clean", None) ]
    "a.f" "a\r\n" (Ok (Checkin.Converted "a\r\n"));
  check "the filter of another driver does not apply"
    [ ("filter.y.clean", Some "false") ]
    "a.f" "a\r\n" (Ok (Checkin.Converted "a\r\n"));
  let calls = ref 0 in
  let counted () =
    incr calls;
    Error "index read"
  in
  let auto = [ ("core.autocrlf", Some "true") ] in
  let run content =
    Checkin.convert (Settings.of_entries auto) attributes ~path:"a.txt"
      ~index_has_cr:counted content
  in
  Alcotest.(check bool)
    "content with no carriage return needs no index read" true
    (run "a\nb\n" = Ok (Checkin.Converted "a\nb\n"));
  Alcotest.(check bool)
    "binary content needs no index read" true
    (run "\000\r\n" = Ok (Checkin.Converted "\000\r\n"));
  Alcotest.(check int) "no index read ran" 0 !calls;
  Alcotest.(check bool)
    "text content with a carriage return reads the index" true
    (run "a\r\n" = Error "index read");
  Alcotest.(check int) "one index read ran" 1 !calls

(* @verifies changes#{give-uncommitted-work@r1, run-no-configured-programs@r1}
   The test checks the quoted and unquoted patterns of gitattributes lines,
   the separators of their attributes, the legacy attribute crlf, and the
   binary test of text=auto, with the results of git check-attr. *)
let test_checkin_patterns_and_binary () =
  let strips ?(settings = []) content path data =
    match
      Checkin.convert
        (Settings.of_entries settings)
        (Checkin.attributes_of_content ~base:"" content)
        ~path
        ~index_has_cr:(fun () -> Ok false)
        data
    with
    | Ok (Checkin.Converted converted) -> converted <> data
    | Ok Checkin.Clean_filter | Error () -> false
  in
  List.iter
    (fun (content, path, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%S on %S" content path)
        expected
        (strips content path "a\r\n"))
    [
      ("\"a\\nb\" text\n", "a\nb", true);
      ("\"a\\tb\" text\n", "a\tb", true);
      ("\"a\\rb\" text\n", "a\rb", true);
      ("\"a\\ab\" text\n", "a\007b", true);
      ("\"a\\bb\" text\n", "a\bb", true);
      ("\"a\\fb\" text\n", "a\012b", true);
      ("\"a\\vb\" text\n", "a\011b", true);
      ("\"a\\101b\" text\n", "aAb", true);
      ("\"a\\377b\" text\n", "a\255b", true);
      ("\"a\\001b\" text\n", "a\001b", true);
      ("\"a\\\"b\" text\n", "a\"b", true);
      ("\"a\\\\b\" text\n", "ab", true);
      ("\"a\\qb\" text\n", "\"aqb\"", true);
      ("\"a\\qb\" text\n", "aqb", false);
      ("\"a\\477\" text\n", "\"a477\"", true);
      ("\"a\\477\" text\n", "a?", false);
      ("\"a\\1b\" text\n", "\"a1b\"", true);
      ("\"a\\18\" text\n", "\"a18\"", true);
      ("\"a\\8b\" text\n", "\"a8b\"", true);
      ("\"a\\10", "\"a10", false);
      ("\"abc text\n", "\"abc", true);
      ("\"abc text\n", "abc", false);
      ("\"a\\\" text\n", "\"a\"", true);
      ("\"a\\", "\"a\\", false);
      ("\"a b\" text\n", "a b", true);
      ("\"a\"x text\n", "a", true);
      ("\"a\"x text\n", "ax", false);
      ("\t  a.t text\n", "a.t", true);
      ("  # a.t text\n", "a.t", false);
      ("a.t\ttext\n", "a.t", true);
      ("a.t\rtext\n", "a.t", true);
      ("a.t text -text\n", "a.t", false);
      ("a.t text !text\n", "a.t", false);
      ("a.t crlf\n", "a.t", true);
      ("a.t crlf=input\n", "a.t", true);
      ("a.t -crlf\n", "a.t", false);
      ("a.t crlf=other\n", "a.t", false);
      ("a.t text=other\n", "a.t", false);
      ("a.t text=other eol=lf\n", "a.t", true);
      ("a.t eol=other\n", "a.t", false);
      ("a.t -crlf\na.t text\n", "a.t", true);
    ];
  Alcotest.(check bool)
    "crlf unset beats core.autocrlf" false
    (strips
       ~settings:[ ("core.autocrlf", Some "true") ]
       "a.t -crlf\n" "a.t" "a\r\n");
  Alcotest.(check bool)
    "core.autocrlf false" false
    (strips ~settings:[ ("core.autocrlf", Some "false") ] "" "a.t" "a\r\n");
  let auto = "* text=auto\n" in
  List.iter
    (fun (data, expected) ->
      Alcotest.(check bool)
        (String.escaped data) expected (strips auto "a" data))
    [
      ("a\r\n", true);
      ("a\r\n\127", false);
      ("a\r\n\026", true);
      ("a\r\n\026b", false);
      ("a\b\t\027\012\r\n", true);
      ("a\rb\r\n", false);
      ("a\000\r\n", false);
      ("\r\n", true);
      (String.make 128 'x' ^ "\001\r\n", true);
      (String.make 127 'x' ^ "\001\r\n", false);
      (String.make 127 'x' ^ "\128\001\r\n", true);
      (String.make 127 'x' ^ "\031\r\n", false);
      (String.make 127 'x' ^ " \r\n", true);
    ]

(* @verifies changes#give-default-branch-commits@r1
   The test checks Upstream.of_settings with negative refspecs that are not
   valid, destinations that are not valid, patterns whose prefix and suffix
   overlap or do not match, and an empty match of the pattern. *)
let test_upstream_refspecs () =
  let branch =
    match Branch_name.of_text (text_of "main") with
    | Ok b -> b
    | Error _ -> Alcotest.fail "main is a branch name"
  in
  let show = function
    | Upstream.Upstream name -> "Upstream " ^ name
    | Upstream.No_upstream -> "No_upstream"
    | Upstream.Unspecified -> "Unspecified"
  in
  List.iter
    (fun (fetch, expected) ->
      let settings =
        Settings.of_entries
          ([
             ("branch.main.remote", Some "o");
             ("branch.main.merge", Some "refs/heads/main");
           ]
          @ List.map (fun value -> ("remote.o.fetch", Some value)) fetch)
      in
      Alcotest.(check string)
        (String.concat " " fetch) expected
        (show (Upstream.of_settings settings branch)))
    [
      ([ "^refs/heads/a:b" ], "Unspecified");
      ([ "^refs/*/x/*" ], "Unspecified");
      ([ "^" ], "Unspecified");
      ([ "^refs/heads/*" ], "No_upstream");
      ([ "refs/heads/*:refs/remotes/o/*:x" ], "Unspecified");
      ([ "refs/heads/*:refs/remotes/o/x" ], "Unspecified");
      ([ "refs/heads/*/*:refs/remotes/o/*/*" ], "Unspecified");
      ([ "refs/heads/m*n:refs/remotes/o/*" ], "Upstream refs/remotes/o/ai");
      ([ "refs/heads/mai*n:refs/remotes/o/*" ], "Upstream refs/remotes/o/");
      ([ "refs/heads/mai*ain:refs/remotes/o/*" ], "No_upstream");
      ([ "refs/heads/main-*:refs/remotes/o/*" ], "No_upstream");
      ([ "refs/heads/*x:refs/remotes/o/*" ], "No_upstream");
      ([ "refs/heads/main" ], "No_upstream");
      ([ "refs/heads/main:refs/remotes/o/m" ], "Upstream refs/remotes/o/m");
      ([ "refs/heads/mai:refs/remotes/o/m" ], "No_upstream");
      ([ "refs/heads/*:refs/remotes/o/*"; "^refs/heads/main" ], "No_upstream");
      ( [ "refs/heads/*:refs/remotes/o/*"; "^refs/heads/other" ],
        "Upstream refs/remotes/o/main" );
    ]

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks each character class of a bracket expression on every
   byte, with the members that git check-ignore gives. *)
let test_wildmatch_classes () =
  List.iter
    (fun (name, ranges) ->
      let pattern = Wildmatch.compile ("a[[:" ^ name ^ ":]]b") in
      for code = 1 to 255 do
        if code <> Char.code '/' then
          Alcotest.(check bool)
            (Printf.sprintf "[:%s:] on byte %d" name code)
            (List.exists
               (fun (low, high) -> low <= code && code <= high)
               ranges)
            (Wildmatch.matches pattern
               ("a" ^ String.make 1 (Char.chr code) ^ "b"))
      done)
    [
      ("alnum", [ (48, 57); (65, 90); (97, 122) ]);
      ("alpha", [ (65, 90); (97, 122) ]);
      ("blank", [ (9, 9); (32, 32) ]);
      ("cntrl", [ (1, 31); (127, 127) ]);
      ("digit", [ (48, 57) ]);
      ("graph", [ (33, 46); (48, 126) ]);
      ("lower", [ (97, 122) ]);
      ("print", [ (32, 46); (48, 126) ]);
      ("punct", [ (33, 46); (58, 64); (91, 96); (123, 126) ]);
      ("space", [ (9, 10); (13, 13); (32, 32) ]);
      ("upper", [ (65, 90) ]);
      ("xdigit", [ (48, 57); (65, 70); (97, 102) ]);
    ]

(* @verifies changes#give-working-tree-files@r1
   The test checks that Working_tree_files.find lists no ignored directory
   when the path is not tracked, and lists no root directory for a path under
   .git or .jj, as Working_tree_files.paths does. *)
let test_working_tree_files_find_lists_less () =
  let listed = ref [] in
  let directory name entries =
    Working_tree.Directory
      (fun () ->
        listed := name :: !listed;
        entries ())
  in
  let file text =
    Working_tree.Regular_file
      { executable = false; content = (fun () -> Ok text) }
  in
  let root =
    directory "root" (fun () ->
        Ok
          [
            {
              Working_tree.name = "ignored";
              ignored = true;
              node = directory "ignored" (fun () -> Error "unreadable");
            };
            {
              Working_tree.name = "open";
              ignored = false;
              node =
                directory "open" (fun () ->
                    Ok
                      [
                        {
                          Working_tree.name = "x";
                          ignored = false;
                          node = file "o";
                        };
                      ]);
            };
          ])
  in
  let find tracked path =
    listed := [];
    let found = Working_tree_files.find ~root ~tracked (path_of path) in
    (found, List.rev !listed)
  in
  Alcotest.(check bool)
    "an untracked path under an ignored directory gives None" true
    (find [] "ignored/x" = (Ok None, [ "root" ]));
  Alcotest.(check bool)
    "a tracked path under an ignored directory lists it" true
    (find [ "ignored/x" ] "ignored/x"
    = (Error "unreadable", [ "root"; "ignored" ]));
  Alcotest.(check bool)
    "a path under an open directory lists it" true
    (find [] "open/x" = (Ok (Some "o"), [ "root"; "open" ]));
  let unreadable = directory "root" (fun () -> Error "unreadable") in
  List.iter
    (fun path ->
      listed := [];
      Alcotest.(check bool)
        (path ^ " lists no root directory")
        true
        (Working_tree_files.find ~root:unreadable ~tracked:[ path ]
           (path_of path)
         = Ok None
        && !listed = []))
    [ ".git/config"; ".jj/repo" ]

let write_file path content =
  Out_channel.with_open_bin path (fun oc ->
      Out_channel.output_string oc content)

let shell_quote text =
  "'" ^ String.concat "'\\''" (String.split_on_char '\'' text) ^ "'"

let ( let*? ) = Result.bind

type fake = Output of string | Script of string

let real_git repo = Environment.git (env_of_array (Git_fixture.env repo))

let fake_git_env repo dir overrides =
  let script = Filename.concat dir "fake-git" in
  let cases =
    List.mapi
      (fun k (pattern, fake) ->
        let body =
          match fake with
          | Output bytes ->
              let file = Filename.concat dir (Printf.sprintf "output-%d" k) in
              write_file file bytes;
              "cat " ^ shell_quote file ^ "; exit 0"
          | Script text -> text ^ "; exit 0"
        in
        Printf.sprintf "  *\" %s \"*) %s ;;\n" pattern body)
      overrides
  in
  write_exec script
    ("#!/bin/sh\ncase \" $* \" in\n" ^ String.concat "" cases ^ "esac\nexec "
    ^ shell_quote (real_git repo)
    ^ " \"$@\"\n");
  match
    Environment.make
      ~variables:(Array.to_list (Git_fixture.env repo))
      ~git:(Some script)
  with
  | Ok env -> env
  | Error (Environment.No_git where) -> Alcotest.fail where

let show_status = function
  | Unix.WEXITED n -> Printf.sprintf "exit %d" n
  | Unix.WSIGNALED n -> Printf.sprintf "signal %d" n
  | Unix.WSTOPPED n -> Printf.sprintf "stop %d" n

let show_error = function
  | Repository.Not_a_repository { detail; _ } -> "Not_a_repository: " ^ detail
  | Repository.No_working_tree -> "No_working_tree"
  | Repository.Git_failed { arguments; status; stderr } ->
      Printf.sprintf "Git_failed %s, %s: %s"
        (String.concat " " arguments)
        (show_status status) stderr
  | Repository.Malformed_output { arguments; detail } ->
      Printf.sprintf "Malformed_output %s: %s"
        (String.concat " " arguments)
        detail
  | Repository.Missing_object id -> "Missing_object " ^ Object_id.to_hex id
  | Repository.Cannot_read { path; detail } ->
      Printf.sprintf "Cannot_read %s: %s" path detail

let show_result = function
  | Ok text -> "Ok " ^ text
  | Error e -> "Error " ^ show_error e

let base_repo () =
  let repo = Git_fixture.init () in
  Git_fixture.import repo
    [
      Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"init"
        [
          Git_fixture.File ("a.md", "hello\n");
          Git_fixture.File ("empty.md", "");
          Git_fixture.File ("sub/b.md", "b\n");
        ];
    ];
  Git_fixture.checkout repo;
  repo

let head_of repo = String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD" ])
let head_id repo = oid_of Object_id.Sha1 (head_of repo)

let uncommitted r =
  Result.map string_of_bool (Repository.uncommitted_work r ~excluded:[])

let show_ids ids = String.concat "," (List.map Object_id.to_hex ids)
let show_id = function None -> "None" | Some id -> Object_id.to_hex id

let tree_paths r =
  Result.map
    (fun tree ->
      String.concat ","
        (List.map
           (fun p -> Text.encode (Path.to_text p))
           (Repository.Tree.paths tree)))
    (Repository.tree r Repository.Tree.Working_tree)

let locate_arguments =
  "rev-parse --path-format=absolute --show-object-format --is-bare-repository \
   --git-path shallow --git-path info/exclude --git-path info/attributes"

let index_arguments = "ls-files -s -v -z --full-name -- :/"
let batch = "cat-file --batch-command"

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks the ends of a range, a [: that starts no class, a class
   after a negation, and runs of * before a /, a \/, a \, or another byte,
   with the results of git check-ignore where git can show them. *)
let test_wildmatch_brackets_and_runs () =
  List.iter
    (fun (pattern, pathname, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%S on %S" pattern pathname)
        expected
        (Wildmatch.matches (Wildmatch.compile pattern) pathname))
    [
      ("[a-c]", "a", true);
      ("[a-c]", "c", true);
      ("[a-c]", "d", false);
      ("[a-c]", "`", false);
      ("x[[:]", "x:", true);
      ("x[[:]", "x[", true);
      ("x[[:]", "x]", false);
      ("x[a:b]", "x:", true);
      ("x[a:b]", "xb", true);
      ("x[[:alpha]", "x:", true);
      ("x[[:alpha]", "xp", true);
      ("x[[:alpha]", "xb", false);
      ("x[[:alpha]", "x]", false);
      ("x[[:a]b]", "xab", false);
      ("x[[:a]b]", "x]b", false);
      ("[[:alpha:x:]]", "a", false);
      ("[[:alpha:", "a", false);
      ("[![:alpha:]]", "1", true);
      ("[![:alpha:]]", "a", false);
      ("[[:digit:]x]", "5", true);
      ("[[:digit:]x]", "x", true);
      ("[[:digit:]x]", "y", false);
      ("a/*", "a/b", true);
      ("a/*", "a/b/c", false);
      ("**\\/a", "x/y/a", true);
      ("**\\/a", "y/a", true);
      ("**\\/a", "a", false);
      ("**\\x", "bx", true);
      ("**\\x", "a/bx", false);
      ("**x/y", "bx/y", true);
      ("**x/y", "a/bx/y", false);
      ("**\\", "x", false);
      ("**\\", "\\", false);
    ]

(* @verifies changes#{give-uncommitted-work@r1, run-no-configured-programs@r1}
   The test checks quoted patterns whose octal escape breaks off, a byte
   order mark before a last line with no line feed, comment lines, negative
   patterns, patterns without a slash on files in subdirectories, the macro
   binary, the default of core.ignoreCase, and the byte counts of the binary
   test of text=auto. *)
let test_checkin_lines_and_counts () =
  let strips ?(settings = []) content path data =
    match
      Checkin.convert
        (Settings.of_entries settings)
        (Checkin.attributes_of_content ~base:"" content)
        ~path
        ~index_has_cr:(fun () -> Ok false)
        data
    with
    | Ok (Checkin.Converted converted) -> converted <> data
    | Ok Checkin.Clean_filter | Error () -> false
  in
  List.iter
    (fun (content, path, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%S on %S" content path)
        expected
        (strips content path "a\r\n"))
    [
      ("\"a\\101\" text\n", "aA", true);
      ("\"\\101\" text\n", "A", true);
      ("\"a\\108\" text\n", "\"a108\"", true);
      ("\"a\\1a7\" text\n", "\"a1a7\"", true);
      ("\"a\\18x\" text\n", "\"a18x\"", true);
      ("\xEF\xBB\xBFa.t text", "a.t", true);
      ("\xEF\xBB\xBFa.t text\n", "a.t", true);
      ("#a.t text\n", "#a.t", false);
      ("\n#a.t text\n\na.t text\n", "a.t", true);
      ("!a.t text\n", "!a.t", false);
      ("!a.t text\n", "a.t", false);
      ("a.t/ text\n", "a.t", false);
      ("a.t text\n", "d/a.t", true);
      ("a.t text\n", "d/xa.t", false);
      ("a.t text\n", "d/a.tt", false);
      ("d/a.t text\n", "d/a.t", true);
      ("d/a.t text\n", "e/d/a.t", false);
      ("[attr]X text\na.tX\n", "a.t", false);
      ("[attr]X text\na.tX\n", "a.tX", false);
      ("[attr]X text\na.t X\n", "a.t", true);
    ];
  Alcotest.(check bool)
    "binary unsets text under core.autocrlf" false
    (strips
       ~settings:[ ("core.autocrlf", Some "true") ]
       "*.t binary\n" "a.t" "a\r\n");
  Alcotest.(check bool)
    "core.autocrlf alone converts" true
    (strips ~settings:[ ("core.autocrlf", Some "true") ] "" "a.t" "a\r\n");
  Alcotest.(check bool)
    "patterns match in their case by default" false
    (strips "*.T text\n" "a.t" "a\r\n");
  Alcotest.(check bool)
    "core.ignoreCase folds the case" true
    (strips
       ~settings:[ ("core.ignorecase", Some "true") ]
       "*.T text\n" "a.t" "a\r\n");
  let auto = "* text=auto\n" in
  List.iter
    (fun (data, expected) ->
      Alcotest.(check bool)
        (String.escaped data) expected (strips auto "a" data))
    [
      ("a\r", false);
      ("\r", false);
      (String.make 128 '\t' ^ "\001\r\n", true);
      (String.make 128 '\b' ^ "\001\r\n", true);
      ("\n\r\n", true);
      ("\n\n\n\r\n", true);
      (String.make 200 'a' ^ "\000\r\n", false);
      (String.make 200 'a' ^ "\rb\r\n", false);
    ]

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks that the section and the variable name of a setting
   match in any case, that the subsection matches only in its own case, and
   that two sections with one variable name stay apart. *)
let test_settings_key_case () =
  let settings =
    Settings.of_entries
      [
        ("a.x", Some "1");
        ("b.x", Some "2");
        ("Core.AutoCRLF", Some "3");
        ("filter.Foo.Clean", Some "4");
        ("A.B.C.D", Some "5");
        ("Key", Some "6");
      ]
  in
  List.iter
    (fun (key, expected) ->
      Alcotest.(check (option string)) key expected (Settings.last settings key))
    [
      ("a.x", Some "1");
      ("b.x", Some "2");
      ("core.autocrlf", Some "3");
      ("CORE.AUTOCRLF", Some "3");
      ("filter.Foo.clean", Some "4");
      ("FILTER.Foo.CLEAN", Some "4");
      ("filter.foo.clean", None);
      ("a.B.C.d", Some "5");
      ("a.b.c.d", None);
      ("a.B.c.d", None);
      ("key", Some "6");
      ("KEY", Some "6");
    ];
  List.iter
    (fun (value, expected) ->
      Alcotest.(check (option bool))
        value expected
        (Settings.bool (Settings.of_entries [ ("a.b", Some value) ]) "a.b"))
    [
      ("0x", None);
      ("0xg", None);
      ("0x10", Some true);
      ("0X0", Some false);
      ("0xk", None);
    ]

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks that a line of spaces and a comment line give no pattern,
   that an escaped # starts a pattern, that a pattern with no slash matches
   the last name of a path in a subdirectory, and that a pattern with a
   trailing slash matches no file. *)
let test_ignore_lines_and_names () =
  let ignored content path ~is_directory =
    match Ignore.of_content ~base:"" content with
    | None -> Alcotest.failf "no source for %S" content
    | Some source ->
        Ignore.ignored
          (Ignore.push (Ignore.empty ~case_fold:false) source)
          path ~is_directory
  in
  List.iter
    (fun (content, path, is_directory, expected) ->
      Alcotest.(check bool)
        (Printf.sprintf "%S on %S" content path)
        expected
        (ignored content path ~is_directory))
    [
      (" \n", " ", false, false);
      ("   \n", " ", false, false);
      ("   \n", "  ", false, false);
      ("#a\n", "#a", false, false);
      ("\\#a\n", "#a", false, true);
      ("a.txt\n", "d/a.txt", false, true);
      ("a.txt\n", "d/xa.txt", false, false);
      ("a.txt\n", "d/a.txtx", false, false);
      ("a.txt\n", "d/a.tx", false, false);
      ("a/\n", "a", false, false);
      ("a/\n", "a", true, true);
    ]

let work_file ?(ignored = false) name content =
  {
    Working_tree.name;
    ignored;
    node =
      Working_tree.Regular_file
        {
          executable = false;
          content = (fun () -> Ok (Checkin.Converted content));
        };
  }

let work_directory ?(ignored = false) name entries =
  {
    Working_tree.name;
    ignored;
    node = Working_tree.Directory (fun () -> Ok entries);
  }

(* @verifies changes#give-uncommitted-work@r1
   The test checks a missing directory that holds a checked entry, a missing
   directory whose entries are all skip-worktree, and an ignored directory
   that holds tracked files, an untracked file, or .git. *)
let test_uncommitted_work_directories () =
  let check name ?(skip_worktree = false) paths entries expected =
    let head =
      List.map
        (fun path ->
          { Uncommitted_work.path; mode = Uncommitted_work.Regular; id = "1" })
        paths
    in
    let index =
      List.map
        (fun path ->
          {
            Uncommitted_work.path;
            mode = Uncommitted_work.Regular;
            id = "1";
            stage = 0;
            skip_worktree;
            assume_unchanged = false;
          })
        paths
    in
    Alcotest.(check (result bool string))
      name (Ok expected)
      (Uncommitted_work.check ~head ~index ~file_mode:true ~excluded:[]
         ~equal_id:String.equal
         ~same_blob:(fun id bytes -> Ok (String.equal id bytes))
         ~submodule:(fun _ ->
           {
             Uncommitted_work.head = (fun () -> Ok None);
             dirty = (fun () -> Ok false);
           })
         ~root:(Working_tree.Directory (fun () -> Ok entries)))
  in
  check "a missing directory with a checked file" [ "d/a" ] [] true;
  check "a missing directory with skip-worktree files" ~skip_worktree:true
    [ "d/e/a" ] [] false;
  check "an ignored directory with a tracked file and .git" [ "d/a" ]
    [
      work_directory ~ignored:true "d"
        [ work_file "a" "1"; work_directory ".git" [] ];
    ]
    false;
  check "an ignored directory with a tracked and an untracked file" [ "d/a" ]
    [
      work_directory ~ignored:true "d" [ work_file "a" "1"; work_file "b" "2" ];
    ]
    false;
  check "a directory with a tracked and an untracked file" [ "d/a" ]
    [ work_directory "d" [ work_file "a" "1"; work_file "b" "2" ] ]
    true

(* @verifies changes#run-no-configured-programs@r1
   The test checks that the search of PATH for git passes over a directory
   that holds no git and a directory that holds a directory named git, and
   takes the next regular file named git that can run. *)
let test_environment_path_directories () =
  Fixture.with_temporary_folder (fun dir ->
      let empty = Filename.concat dir "empty" in
      let first = Filename.concat dir "first" in
      let second = Filename.concat dir "second" in
      Sys.mkdir empty 0o755;
      Sys.mkdir first 0o755;
      Sys.mkdir second 0o755;
      Sys.mkdir (Filename.concat first "git") 0o755;
      let git = Filename.concat second "git" in
      Out_channel.with_open_bin git (fun oc ->
          Out_channel.output_string oc "#!/bin/sh\n");
      Unix.chmod git 0o755;
      match
        Environment.make
          ~variables:[ String.concat ":" [ "PATH=" ^ empty; first; second ] ]
          ~git:None
      with
      | Ok env -> Alcotest.(check string) "git" git (Environment.git env)
      | Error (Environment.No_git where) -> Alcotest.fail where)

(* @verifies changes#{give-uncommitted-work@r1, give-ref-commits@r1, give-head-commits@r1, give-commit-parents@r1, give-commit-files@r1}
   The test runs the repository reads with a git whose output for one
   command is malformed, and checks that each read gives the error that
   names the command and the defect, or the result that the well-formed
   parts give. *)
let test_repository_malformed_git_output () =
  let repo = base_repo () in
  let root = Git_fixture.root repo in
  let head = head_of repo in
  let id = head_id repo in
  let zero = String.make 40 '0' in
  let check name overrides f expected =
    Fixture.with_temporary_folder (fun dir ->
        let env = fake_git_env repo dir overrides in
        Alcotest.(check string)
          name expected
          (show_result (Repository.with_repository env ~directory:root f)))
  in
  let parents r = Result.map show_ids (Repository.parents r id) in
  let ref_commit name r = Result.map show_id (Repository.ref_commit r name) in
  let locate = "rev-parse --path-format=absolute" in
  check "an unknown object format"
    [ (locate, Output "sha3\nfalse\n/s\n/e\n/a\n") ]
    uncommitted
    ("Error Malformed_output " ^ locate_arguments ^ ": an unknown object format");
  check "a short answer of rev-parse"
    [ (locate, Output "sha1\n") ]
    uncommitted
    ("Error Malformed_output " ^ locate_arguments
   ^ ": an unexpected count of lines");
  check "a failed rev-parse"
    [ (locate, Script "echo boom >&2; exit 128") ]
    uncommitted "Error Not_a_repository: boom\n";
  check "a failed --show-toplevel gives no working tree"
    [ ("rev-parse --show-toplevel", Script "exit 1") ]
    uncommitted "Error No_working_tree";
  check "two lines of --show-toplevel give no working tree"
    [ ("rev-parse --show-toplevel", Output "/a\n/b\n") ]
    tree_paths "Error No_working_tree";
  check "a sha256 format reads the sha1 refs as malformed"
    [
      ( locate,
        Output
          (String.concat "\n"
             [
               "sha256";
               "false";
               root ^ "/.git/shallow";
               root ^ "/.git/info/exclude";
               root ^ "/.git/info/attributes";
               "";
             ]) );
    ]
    (ref_commit "refs/heads/main")
    (Printf.sprintf
       "Error Malformed_output for-each-ref \
        --format=%%(refname)%%00%%(symref)%%00%%(objectname)%%00%%(objecttype): \
        not an object name: %s"
       head);
  check "an empty configuration entry"
    [ ("config --list -z", Output "\000") ]
    uncommitted
    "Error Malformed_output config --list -z: an empty configuration entry";
  Unix.chmod (Filename.concat root "a.md") 0o755;
  check "core.filemode false ignores the execute bit"
    [ ("config --list -z", Output "core.filemode\nfalse\000") ]
    uncommitted "Ok false";
  check "core.filemode with no value is true"
    [ ("config --list -z", Output "core.filemode\000") ]
    uncommitted "Ok true";
  check "core.filemode with the value 1 is true"
    [ ("config --list -z", Output "core.filemode\n1\000") ]
    uncommitted "Ok true";
  Unix.chmod (Filename.concat root "a.md") 0o644;
  let refs_arguments =
    "for-each-ref \
     --format=%(refname)%00%(symref)%00%(objectname)%00%(objecttype)"
  in
  check "a malformed ref line"
    [ ("for-each-ref", Output "bad\n") ]
    (ref_commit "refs/heads/main")
    ("Error Malformed_output " ^ refs_arguments ^ ": not a ref line: bad");
  check "a commit ref with no object name"
    [ ("for-each-ref", Output "refs/heads/x\000\000nothex\000commit\n") ]
    (ref_commit "refs/heads/x")
    ("Error Malformed_output " ^ refs_arguments ^ ": not an object name: nothex");
  check "a tag ref with no object name"
    [ ("for-each-ref", Output "refs/tags/t\000\000nothex\000tag\n") ]
    (ref_commit "refs/tags/t")
    ("Error Malformed_output " ^ refs_arguments ^ ": not an object name: nothex");
  let listing =
    Printf.sprintf
      "refs/tags/t\000\000%s\000tag\n\
       refs/heads/s\000refs/heads/main\000%s\000commit\n\
       refs/heads/main\000\000%s\000commit\n"
      head head head
  in
  check "a tag ref has no commit"
    [ ("for-each-ref", Output listing) ]
    (ref_commit "refs/tags/t") "Ok None";
  check "a symbolic ref gives the commit of its target"
    [ ("for-each-ref", Output listing) ]
    (ref_commit "refs/heads/s")
    ("Ok " ^ head);
  check "a ref outside the listing that is no symbolic ref"
    [ ("symbolic-ref", Script "exit 1"); ("show-ref", Script "exit 2") ]
    (ref_commit "ORIG_HEAD") "Ok None";
  check "a symbolic ref outside the listing"
    [ ("symbolic-ref", Output "refs/heads/main\n") ]
    (ref_commit "ORIG_HEAD") ("Ok " ^ head);
  check "two lines of symbolic-ref"
    [ ("symbolic-ref", Output "a\nb\n") ]
    (ref_commit "ORIG_HEAD")
    "Error Malformed_output symbolic-ref --no-recurse -q ORIG_HEAD: not one \
     ref name";
  check "a failed symbolic-ref"
    [ ("symbolic-ref", Script "echo bad >&2; exit 2") ]
    (ref_commit "ORIG_HEAD")
    "Error Git_failed symbolic-ref --no-recurse -q ORIG_HEAD, exit 2: bad\n";
  List.iter
    (fun name ->
      check
        (Printf.sprintf "the name %S runs no symbolic-ref or show-ref" name)
        [
          ("symbolic-ref", Output "refs/heads/main\n");
          ("show-ref", Script "exit 0");
          ("rev-parse --verify", Output (head ^ "\n"));
        ]
        (ref_commit name) "Ok None")
    [ ""; "-x"; "MY_REF"; "orig_HEAD"; "1_HEAD" ];
  check "a failed show-ref --exists"
    [
      ("symbolic-ref", Script "exit 1");
      ("show-ref", Script "echo bad >&2; exit 1");
    ]
    (ref_commit "ORIG_HEAD")
    "Error Git_failed show-ref --exists ORIG_HEAD, exit 1: bad\n";
  check "a failed rev-parse --verify"
    [
      ("symbolic-ref", Script "exit 1");
      ("show-ref", Script "exit 0");
      ("rev-parse --verify", Script "echo bad >&2; exit 1");
    ]
    (ref_commit "ORIG_HEAD")
    "Error Git_failed rev-parse --verify --quiet --end-of-options ORIG_HEAD, \
     exit 1: bad\n";
  check "two lines of rev-parse --verify"
    [
      ("symbolic-ref", Script "exit 1");
      ("show-ref", Script "exit 0");
      ("rev-parse --verify", Output "a\nb\n");
    ]
    (ref_commit "ORIG_HEAD")
    "Error Malformed_output rev-parse --verify --quiet --end-of-options \
     ORIG_HEAD: not one object name";
  check "empty rev-parse --verify"
    [
      ("symbolic-ref", Script "exit 1");
      ("show-ref", Script "exit 0");
      ("rev-parse --verify", Output "");
    ]
    (ref_commit "ORIG_HEAD")
    "Error Malformed_output rev-parse --verify --quiet --end-of-options \
     ORIG_HEAD: not one object name";
  check "non-hex rev-parse --verify"
    [
      ("symbolic-ref", Script "exit 1");
      ("show-ref", Script "exit 0");
      ("rev-parse --verify", Output "nothex\n");
    ]
    (ref_commit "ORIG_HEAD")
    "Error Malformed_output rev-parse --verify --quiet --end-of-options \
     ORIG_HEAD: not an object name: nothex";
  check "a missing ref under refs/ runs no show-ref"
    [
      ("symbolic-ref", Script "exit 1");
      ("show-ref", Script "exit 0");
      ("rev-parse --verify", Output (head ^ "\n"));
    ]
    (ref_commit "refs/heads/missing")
    "Ok None";
  let blob = String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD:a.md" ]) in
  List.iter
    (fun (name, output, detail) ->
      check name
        [ ("ls-files", Output output) ]
        uncommitted
        ("Error Malformed_output " ^ index_arguments ^ ": " ^ detail))
    [
      ("an index entry with no tab", "bad\000", "not an index entry: bad");
      ( "an index entry with five fields",
        Printf.sprintf "H 100644 %s 0 x\ta.md\000" blob,
        Printf.sprintf "not an index entry: H 100644 %s 0 x\ta.md" blob );
      ( "an index entry with a long tag",
        Printf.sprintf "HH 100644 %s 0\ta.md\000" blob,
        Printf.sprintf "not an index entry: HH 100644 %s 0\ta.md" blob );
      ( "an index entry with stage 4",
        Printf.sprintf "H 100644 %s 4\ta.md\000" blob,
        "not a stage: 4" );
      ( "an index entry with stage -1",
        Printf.sprintf "H 100644 %s -1\ta.md\000" blob,
        "not a stage: -1" );
      ( "an index entry with no stage number",
        Printf.sprintf "H 100644 %s x\ta.md\000" blob,
        "not a stage: x" );
      ( "an index entry with no object name",
        "H 100644 zz 0\ta.md\000",
        "not an object name: zz" );
      ( "an index entry with an unknown mode",
        Printf.sprintf "H 100600 %s 0\ta.md\000" blob,
        "an unknown mode: 100600" );
    ];
  let index = Git_fixture.git repo [ "ls-files"; "-s"; "-v"; "-z" ] in
  let tagged tag =
    String.concat "\000"
      (List.map
         (fun record ->
           if record = "" then record
           else
             String.make 1 tag ^ String.sub record 1 (String.length record - 1))
         (String.split_on_char '\000' index))
  in
  Git_fixture.write repo "a.md" "changed\n";
  List.iter
    (fun (tag, expected) ->
      check
        (Printf.sprintf "the index tag %C" tag)
        [ ("ls-files", Output (tagged tag)) ]
        uncommitted expected)
    [
      ('H', "Ok true");
      ('a', "Ok false");
      ('h', "Ok false");
      ('z', "Ok false");
      ('`', "Ok true");
      ('{', "Ok true");
      ('S', "Ok false");
      ('s', "Ok false");
    ];
  Git_fixture.write repo "a.md" "hello\n";
  check "unmerged entries of stages 1 to 3"
    [
      ( "ls-files",
        Output
          (index
          ^ String.concat ""
              (List.map
                 (fun stage ->
                   Printf.sprintf "H 100644 %s %d\tc.md\000" blob stage)
                 [ 1; 2; 3 ])) );
    ]
    uncommitted "Ok true";
  let answer text = Script ("while read c id; do " ^ text ^ "; done") in
  check "an answer for another object"
    [ (batch, answer ("echo " ^ zero ^ " blob 3")) ]
    parents
    (Printf.sprintf
       "Error Malformed_output %s: not an answer for the object: %s blob 3"
       batch zero);
  List.iter
    (fun (size, detail) ->
      check
        ("an answer with the size " ^ size)
        [ (batch, answer ("echo \"$id commit " ^ size ^ "\"")) ]
        parents
        (Printf.sprintf "Error Malformed_output %s: %s" batch detail))
    [
      ("-1", Printf.sprintf "not a size: %s commit -1" head);
      ("x", Printf.sprintf "not a size: %s commit x" head);
    ];
  check "an answer with two fields"
    [ (batch, answer "echo \"$id weird\"") ]
    parents
    (Printf.sprintf
       "Error Malformed_output %s: not an answer for the object: %s weird" batch
       head);
  check "a missing object"
    [ (batch, answer "echo \"$id missing\"") ]
    parents
    ("Error Missing_object " ^ head);
  check "an object of another kind"
    [ (batch, answer "echo \"$id blob 3\"; echo abc") ]
    parents
    (Printf.sprintf "Error Malformed_output %s: %s is a blob, not a commit"
       batch head);
  check "an empty commit object"
    [ (batch, answer "echo \"$id commit 0\"; echo") ]
    parents
    (Printf.sprintf "Error Malformed_output %s: an empty commit object" batch);
  check "an answer cut short"
    [ (batch, Script "read c id; echo \"$id commit 100\"; printf abc") ]
    parents
    (Printf.sprintf "Error Git_failed %s, exit 128: the process ended" batch);
  check "an answer with no line feed after the content"
    [ (batch, Script "read c id; echo \"$id commit 3\"; printf abc") ]
    parents
    (Printf.sprintf "Error Git_failed %s, exit 128: the process ended" batch)

(* @verifies changes#{give-commit-parents@r1, give-commit-files@r1}
   The test writes malformed commit and tree objects with git hash-object
   --literally and checks that the parents and the tree of each such commit
   give the error that names the defect. *)
let test_repository_malformed_objects () =
  let repo = base_repo () in
  let env = env_of_array (Git_fixture.env repo) in
  let literal kind content =
    oid_of Object_id.Sha1
      (String.trim
         (Git_fixture.git_input repo
            [ "hash-object"; "-t"; kind; "--literally"; "-w"; "--stdin" ]
            content))
  in
  let raw20 = String.make 20 '\xab' in
  let tree_of content = literal "tree" content in
  let commit_of text = literal "commit" text in
  let commit_with_tree tree =
    commit_of (Printf.sprintf "tree %s\n\nm\n" (Object_id.to_hex tree))
  in
  let read f =
    show_result
      (Repository.with_repository env ~directory:(Git_fixture.root repo) f)
  in
  let files commit r =
    Result.map
      (fun tree ->
        String.concat ","
          (List.map
             (fun p -> Text.encode (Path.to_text p))
             (Repository.Tree.paths tree)))
      (Repository.tree r (Repository.Tree.Commit commit))
  in
  let parents commit r = Result.map show_ids (Repository.parents r commit) in
  let malformed detail =
    Printf.sprintf "Error Malformed_output %s: %s" batch detail
  in
  List.iter
    (fun (name, content, expected) ->
      Alcotest.(check string)
        name expected
        (read (files (commit_with_tree (tree_of content)))))
    [
      ( "a tree entry cut short",
        "100644 a.md\000short",
        malformed "a malformed tree entry" );
      ( "a tree entry one byte short",
        "100644 a.md\000" ^ String.sub raw20 0 19,
        malformed "a malformed tree entry" );
      ( "a tree entry with no space",
        "100644\000" ^ raw20,
        malformed "a malformed tree entry" );
      ( "a tree entry with the space after the name",
        "100644a\000.md " ^ raw20,
        malformed "a malformed tree entry" );
    ];
  let blob =
    String.trim
      (Git_fixture.git_input repo [ "hash-object"; "-w"; "--stdin" ] "x")
  in
  let raw =
    String.init 20 (fun k ->
        Char.chr (int_of_string ("0x" ^ String.sub blob (2 * k) 2)))
  in
  let exact = tree_of ("100644 a.md\000" ^ raw ^ "100644 b.md\000" ^ raw) in
  Alcotest.(check string)
    "a tree whose last entry ends the object" "Ok a.md,b.md"
    (read (files (commit_with_tree exact)));
  let tree = Object_id.to_hex exact in
  let p1 = head_of repo in
  List.iter
    (fun (name, text, expected) ->
      Alcotest.(check string) name expected (read (parents (commit_of text))))
    [
      ( "a commit with no tree line",
        "author A\n\nm\n",
        malformed "a commit object with no tree line" );
      ( "a commit whose tree is no object name",
        "tree nothex\n\nm\n",
        malformed "not an object name: nothex" );
      ( "a commit whose parent is no object name",
        Printf.sprintf "tree %s\nparent zz\n\nm\n" tree,
        malformed "not an object name: zz" );
      ("an empty commit", "", malformed "an empty commit object");
      ( "a commit whose message names a parent",
        Printf.sprintf "tree %s\nparent %s\nauthor A\n\nparent %s\n" tree p1
          tree,
        "Ok " ^ p1 );
    ]

let open_descriptors () = Array.length (Sys.readdir "/dev/fd")

(* @verifies changes#{give-uncommitted-work@r1, give-commit-parents@r1}
   The test checks that a git that cannot start, a batch process that ends,
   and a write to a batch process that closed its input give errors, that
   such a write raises no SIGPIPE, and that the reads leave no descriptor
   open. *)
let test_repository_git_processes () =
  let repo = base_repo () in
  let root = Git_fixture.root repo in
  let head = head_of repo in
  let id = head_id repo in
  let read env f =
    show_result (Repository.with_repository env ~directory:root f)
  in
  let missing =
    match
      Environment.make
        ~variables:(Array.to_list (Git_fixture.env repo))
        ~git:(Some "/nonexistent/sinter-git")
    with
    | Ok env -> env
    | Error (Environment.No_git where) -> Alcotest.fail where
  in
  Alcotest.(check string)
    "a git that cannot start"
    ("Error Not_a_repository: " ^ Unix.error_message Unix.ENOENT)
    (read missing uncommitted);
  Fixture.with_temporary_folder (fun dir ->
      let env =
        fake_git_env repo dir
          [
            ( "rev-parse --show-toplevel",
              Script
                ("out=$("
                ^ shell_quote (real_git repo)
                ^ " \"$@\"); rm -f \"$0\"; printf '%s\\n' \"$out\"; exit 0") );
          ]
      in
      Alcotest.(check string)
        "a batch process that cannot start"
        (Printf.sprintf "Error Git_failed %s, exit 127: %s" batch
           (Unix.error_message Unix.ENOENT))
        (read env uncommitted));
  let previous = Sys.signal Sys.sigpipe Sys.Signal_default in
  Fun.protect
    ~finally:(fun () -> Sys.set_signal Sys.sigpipe previous)
    (fun () ->
      Fixture.with_temporary_folder (fun dir ->
          let env =
            fake_git_env repo dir
              [
                ( batch,
                  Script "read c id; exec 0<&-; echo \"$id missing\"; exit 0" );
              ]
          in
          Alcotest.(check string)
            "a write after the process closed its input"
            (Printf.sprintf "Ok %s; Git_failed %s, exit 128: %s"
               ("Missing_object " ^ head) batch
               (Unix.error_message Unix.EPIPE))
            (read env (fun r ->
                 let first = Repository.parents r id in
                 let second = Repository.parents r id in
                 let show = function
                   | Ok ids -> show_ids ids
                   | Error e -> show_error e
                 in
                 Ok (show first ^ "; " ^ show second)))));
  Fixture.with_temporary_folder (fun dir ->
      let env = fake_git_env repo dir [ (batch, Script "exit 0") ] in
      Alcotest.(check bool)
        "a batch process that ended gives an error" true
        (List.mem
           (read env (fun r -> Result.map show_ids (Repository.parents r id)))
           [
             Printf.sprintf "Error Git_failed %s, exit 128: the process ended"
               batch;
             Printf.sprintf "Error Git_failed %s, exit 128: %s" batch
               (Unix.error_message Unix.EPIPE);
           ]));
  let env = env_of_array (Git_fixture.env repo) in
  let before = open_descriptors () in
  Git_fixture.write repo "c.md" "untracked\n";
  ignore
    (Repository.with_repository env ~directory:root (fun r ->
         let*? _ = Repository.uncommitted_work r ~excluded:[] in
         let*? tree = Repository.tree r Repository.Tree.Working_tree in
         let*? _ = Repository.Tree.content tree (path_of "a.md") in
         let*? _ =
           Repository.parents r (oid_of Object_id.Sha1 (String.make 40 '1'))
         in
         Ok ()));
  ignore (Repository.with_repository missing ~directory:root uncommitted);
  Git_fixture.remove repo "c.md";
  Alcotest.(check int) "no descriptor stays open" before (open_descriptors ())

let make_socket path =
  let previous = Sys.getcwd () in
  let socket = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Fun.protect
    ~finally:(fun () ->
      Unix.close socket;
      Sys.chdir previous)
    (fun () ->
      Sys.chdir (Filename.dirname path);
      Unix.bind socket (Unix.ADDR_UNIX (Filename.basename path)))

let kinds_fixture () =
  let repo = Git_fixture.init () in
  Git_fixture.import repo
    [
      Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"init"
        [
          Git_fixture.File ("a.md", "hello\n");
          Git_fixture.File ("c.md", "c\n");
          Git_fixture.Executable ("run.sh", "#!/bin/sh\n");
          Git_fixture.Link ("link", "a.md");
          Git_fixture.File ("sub/b.md", "b\n");
        ];
    ];
  Git_fixture.checkout repo;
  let root = Git_fixture.root repo in
  let env = env_of_array (Git_fixture.env repo) in
  let read f = show_result (Repository.with_repository env ~directory:root f) in
  let in_root name = Filename.concat root name in
  let content name r =
    let*? tree = Repository.tree r Repository.Tree.Working_tree in
    Result.map
      (function None -> "None" | Some text -> String.escaped text)
      (Repository.Tree.content tree (path_of name))
  in
  let check_contents =
    List.iter (fun (name, expected) ->
        Alcotest.(check string)
          ("the content of " ^ name) expected
          (read (content name)))
  in
  let replaced make =
    read (fun r ->
        let*? tree = Repository.tree r Repository.Tree.Working_tree in
        Sys.remove (in_root "c.md");
        make (in_root "c.md");
        Result.map
          (function None -> "None" | Some text -> text)
          (Repository.Tree.content tree (path_of "c.md")))
  in
  let changed = "Error Cannot_read c.md: the file changed during the read" in
  let reset () =
    Sys.remove (in_root "c.md");
    Git_fixture.write repo "c.md" "c\n"
  in
  (root, read, in_root, check_contents, replaced, changed, reset)

(* @verifies changes#{follow-no-working-tree-links@r1, give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks the tree of the working tree and the uncommitted work with
   an executable file, a symbolic link, and a FIFO special file in the working
   tree, and with a file that becomes a FIFO or a symbolic link after the
   listing. *)
let test_repository_working_tree_kinds () =
  let _, read, in_root, check_contents, replaced, changed, reset =
    kinds_fixture ()
  in
  Unix.mkfifo (in_root "pipe") 0o644;
  Alcotest.(check string)
    "only regular files are files of the working tree"
    "Ok a.md,c.md,run.sh,sub/b.md" (read tree_paths);
  Alcotest.(check string)
    "an untracked FIFO is no uncommitted work" "Ok false" (read uncommitted);
  check_contents
    [
      ("a.md", "Ok hello\\n");
      ("run.sh", "Ok #!/bin/sh\\n");
      ("link", "Ok None");
      ("pipe", "Ok None");
      ("absent", "Ok None");
    ];
  Alcotest.(check string)
    "a file that becomes a FIFO" changed
    (replaced (fun path -> Unix.mkfifo path 0o644));
  reset ();
  Alcotest.(check string)
    "a file that becomes a symbolic link" changed
    (replaced (fun path -> Unix.symlink "a.md" path));
  reset ();
  Alcotest.(check string)
    "the restored file is clean" "Ok false" (read uncommitted);
  Unix.rename (in_root "sub") (in_root "real-sub");
  Unix.symlink "real-sub" (in_root "sub");
  Alcotest.(check string)
    "a directory that is a symbolic link holds no files"
    "Ok a.md,c.md,real-sub/b.md,run.sh" (read tree_paths);
  Alcotest.(check string)
    "a tracked directory that is a symbolic link is uncommitted work" "Ok true"
    (read uncommitted);
  Sys.remove (in_root "sub");
  Unix.rename (in_root "real-sub") (in_root "sub");
  Unix.chmod (in_root "run.sh") 0o644;
  Alcotest.(check string)
    "a cleared execute bit is uncommitted work" "Ok true" (read uncommitted)

(* @verifies changes#{follow-no-working-tree-links@r1, give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks the tree of the working tree and the uncommitted work with
   a Unix domain socket in the working tree, and with a file that becomes a
   socket after the listing. *)
let test_repository_working_tree_sockets () =
  let _, read, in_root, check_contents, replaced, changed, _ =
    kinds_fixture ()
  in
  make_socket (in_root "sock");
  Alcotest.(check string)
    "a socket is no file of the working tree" "Ok a.md,c.md,run.sh,sub/b.md"
    (read tree_paths);
  Alcotest.(check string)
    "an untracked socket is no uncommitted work" "Ok false" (read uncommitted);
  check_contents [ ("sock", "Ok None") ];
  Alcotest.(check string)
    "a file that becomes a socket" changed (replaced make_socket);
  Alcotest.(check string)
    "a tracked socket is uncommitted work" "Ok true" (read uncommitted)

(* @verifies changes#{give-uncommitted-work@r1, give-working-tree-files@r1}
   The test opens the repository read from a subdirectory of the working
   tree and checks that the read covers the whole working tree and the whole
   of git's index. *)
let test_repository_from_subdirectory () =
  let repo = Git_fixture.init () in
  Git_fixture.import repo
    [
      Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"init"
        [
          Git_fixture.File (".gitignore", "*.log\n");
          Git_fixture.File ("kept.log", "tracked though ignored\n");
          Git_fixture.File ("a.md", "a\n");
          Git_fixture.File ("sub/in.md", "in\n");
        ];
    ];
  Git_fixture.checkout repo;
  let env = env_of_array (Git_fixture.env repo) in
  let read f =
    show_result
      (Repository.with_repository env
         ~directory:(Filename.concat (Git_fixture.root repo) "sub")
         f)
  in
  Alcotest.(check string) "a clean working tree" "Ok false" (read uncommitted);
  Alcotest.(check string)
    "the files of the whole working tree"
    "Ok .gitignore,a.md,kept.log,sub/in.md" (read tree_paths);
  Git_fixture.write repo "a.md" "changed\n";
  Alcotest.(check string)
    "a change outside the subdirectory" "Ok true" (read uncommitted)

let with_submodule_fixture f =
  Fixture.with_temporary_folder (fun tmp ->
      Sys.mkdir (Filename.concat tmp "source") 0o755;
      Sys.mkdir (Filename.concat tmp "super") 0o755;
      let source = Git_fixture.init_in (Filename.concat tmp "source") in
      Git_fixture.import source
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"s1"
            [ Git_fixture.File ("s.md", "s1\n") ];
        ];
      Git_fixture.checkout source;
      let commit = head_of source in
      let super = Git_fixture.init_in (Filename.concat tmp "super") in
      Git_fixture.import super
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"root"
            [
              Git_fixture.File ("a.md", "a\n");
              Git_fixture.Submodule ("sub", commit);
            ];
        ];
      Git_fixture.checkout super;
      let top = Git_fixture.root super in
      let sub = Filename.concat top "sub" in
      Git_fixture.remove super "sub";
      ignore
        (Git_fixture.git source [ "clone"; "-q"; Git_fixture.root source; sub ]);
      f ~super ~top ~sub)

(* @verifies changes#{give-uncommitted-work@r1, follow-no-working-tree-links@r1}
   The test checks submodules whose .git entry is a directory, an empty
   directory, or a file that names its git directory: relatively, with . and
   .. steps, absolutely, through a symbolic link outside the working tree,
   through a symbolic link inside the working tree, or not at all. *)
let test_repository_submodule_git_files () =
  with_submodule_fixture @@ fun ~super ~top ~sub ->
  let env = env_of_array (Git_fixture.env super) in
  let read () =
    show_result (Repository.with_repository env ~directory:top uncommitted)
  in
  Alcotest.(check string) "a .git directory" "Ok false" (read ());
  let modules = Filename.concat top ".git/modules" in
  Sys.mkdir modules 0o755;
  let moved = Filename.concat modules "sub" in
  Unix.rename (Filename.concat sub ".git") moved;
  let git_file = Filename.concat sub ".git" in
  List.iter
    (fun (content, expected) ->
      write_file git_file content;
      Alcotest.(check string) (String.escaped content) expected (read ()))
    [
      ("gitdir: ../.git/modules/sub\n", "Ok false");
      ("gitdir: ../.git/modules/sub\r\n", "Ok false");
      ("gitdir: ../.git/modules/sub", "Ok false");
      ("gitdir: ../.git/modules/sub\n\r\n\n", "Ok false");
      ("gitdir: ./../.git//modules/./sub/\n", "Ok false");
      ("gitdir: " ^ moved ^ "\n", "Ok false");
      ("gitdir: \n", "Ok true");
      ("\n\r", "Ok true");
      ("gitdir:../.git/modules/sub\n", "Ok true");
      ("gitdir: /nonexistent/sinter-module\n", "Ok true");
      ("gitdir: ../.git/modules/absent\n", "Ok true");
      ("gitdir: ..\n", "Ok true");
      ("gitdir: ../a.md\n", "Ok true");
    ];
  Unix.symlink "../.git/modules" (Filename.concat sub "link");
  write_file git_file "gitdir: link/sub\n";
  Alcotest.(check string)
    "a git directory through a symbolic link of the working tree" "Ok true"
    (read ());
  Sys.remove (Filename.concat sub "link");
  let outside = Filename.concat (Filename.dirname top) "outside-real" in
  Sys.mkdir outside 0o755;
  Unix.rename moved (Filename.concat outside "sub.git");
  Unix.symlink outside (Filename.concat (Filename.dirname top) "outside-link");
  List.iter
    (fun content ->
      write_file git_file content;
      Alcotest.(check string)
        ("through a symbolic link outside: " ^ String.escaped content)
        "Ok false" (read ()))
    [
      "gitdir: ../../outside-link/sub.git\n";
      "gitdir: "
      ^ Filename.concat (Filename.dirname top) "outside-link/sub.git"
      ^ "\n";
    ];
  Sys.remove git_file;
  Sys.mkdir git_file 0o755;
  Alcotest.(check string) "an empty .git directory" "Ok true" (read ());
  Sys.rmdir git_file;
  Unix.symlink (Filename.concat outside "sub.git") git_file;
  Alcotest.(check string) "a .git symbolic link" "Ok true" (read ())

(* @verifies changes#give-uncommitted-work@r1
   The test checks that a relative core.attributesFile names a file under the
   top directory of the working tree, whatever the current directory of the
   program. *)
let test_repository_relative_attributes_file () =
  let repo = base_repo () in
  let env = env_of_array (Git_fixture.env repo) in
  Git_fixture.write repo "attributes" "a.md filter=x\n";
  Git_fixture.append_config repo
    "[core]\n\tattributesFile = attributes\n[filter \"x\"]\n\tclean = false\n";
  Git_fixture.write repo "a.md" "changed\n";
  Git_fixture.write repo ".git/info/exclude" "attributes\n";
  Alcotest.(check string)
    "the filter of the relative attributes file applies" "Ok false"
    (show_result
       (Repository.with_repository env ~directory:(Git_fixture.root repo)
          uncommitted))

(* @verifies changes#{give-uncommitted-work@r1, give-commit-parents@r1, give-commit-files@r1, give-ref-commits@r1}
   The property feeds generated and corrupted bytes to the repository reads
   as the output of one git command, and checks that each read gives a value
   or an error and never raises. *)
let prop_repository_decoders_total =
  let repo = lazy (base_repo ()) in
  let samples =
    lazy
      (let repo = Lazy.force repo in
       let head = head_of repo in
       [
         Git_fixture.git repo [ "config"; "--list"; "-z" ];
         Git_fixture.git repo
           [
             "for-each-ref";
             "--format=%(refname)%00%(symref)%00%(objectname)%00%(objecttype)";
           ];
         Git_fixture.git repo [ "ls-files"; "-s"; "-v"; "-z" ];
         Git_fixture.git repo [ "cat-file"; "commit"; head ];
         Git_fixture.git repo [ "cat-file"; "tree"; head ^ "^{tree}" ];
       ])
  in
  let corrupt flips sample =
    let b = Bytes.of_string sample in
    List.iter
      (fun (at, c) ->
        if Bytes.length b > 0 then Bytes.set b (at mod Bytes.length b) c)
      flips;
    Bytes.to_string b
  in
  let gen =
    let open Gen in
    let* target = int_bound 4 in
    let* bytes =
      oneof
        [
          string_size ~gen:char (int_bound 80);
          (let* flips = list_size (int_range 1 4) (pair nat char) in
           return (corrupt flips (List.nth (Lazy.force samples) target)));
        ]
    in
    return (target, bytes)
  in
  property ~count:60 ~name:"repository reads are total on malformed git output"
    ~print:(fun (target, bytes) -> Printf.sprintf "%d %S" target bytes)
    gen
    (fun (target, bytes) ->
      let repo = Lazy.force repo in
      let id = head_id repo in
      Fixture.with_temporary_folder (fun dir ->
          let file = Filename.concat dir "bytes" in
          write_file file bytes;
          let size = String.length bytes in
          let tree_line = Printf.sprintf "tree %s\n\n" (String.make 40 '0') in
          let override, read =
            match target with
            | 0 -> ([ ("config --list -z", Output bytes) ], uncommitted)
            | 1 ->
                ( [ ("for-each-ref", Output bytes) ],
                  fun r ->
                    Result.map show_id
                      (Repository.ref_commit r "refs/heads/main") )
            | 2 -> ([ ("ls-files", Output bytes) ], uncommitted)
            | 3 ->
                ( [
                    ( batch,
                      Script
                        (Printf.sprintf
                           "read c id; echo \"$id commit %d\"; cat %s; echo; \
                            exit 0"
                           size (shell_quote file)) );
                  ],
                  fun r -> Result.map show_ids (Repository.parents r id) )
            | _ ->
                ( [
                    ( batch,
                      Script
                        (Printf.sprintf
                           "read c id; echo \"$id commit %d\"; printf '%s'; \
                            echo; read c id; echo \"$id tree %d\"; cat %s; \
                            echo; exit 0"
                           (String.length tree_line) (String.escaped tree_line)
                           size (shell_quote file)) );
                  ],
                  fun r ->
                    Result.map
                      (fun _ -> "tree")
                      (Repository.tree r (Repository.Tree.Commit id)) )
          in
          let env = fake_git_env repo dir override in
          match
            Repository.with_repository env ~directory:(Git_fixture.root repo)
              read
          with
          | Ok _ | Error _ -> true))

(* @verifies changes#{give-commit-files@r1, give-head-commits@r1}
   The test checks the base tree of each kind of provided base commit, the
   files of a commit tree with a subdirectory, a symbolic link, and a
   submodule, and a HEAD that no ref listing names. *)
let test_repository_base_and_commit_tree () =
  let repo = Git_fixture.init () in
  Git_fixture.import repo
    [
      Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"init"
        [
          Git_fixture.File ("a.md", "a\n");
          Git_fixture.File ("sub/b.md", "b\n");
          Git_fixture.Link ("link", "a.md");
          Git_fixture.Submodule ("module", String.make 40 '1');
        ];
    ];
  let env = env_of_array (Git_fixture.env repo) in
  let head = head_id repo in
  let tree =
    String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD^{tree}" ])
  in
  let read f =
    show_result
      (Repository.with_repository env ~directory:(Git_fixture.root repo) f)
  in
  let show_base = function
    | Base_comparison.Tree_of id -> "Tree_of " ^ Object_id.to_hex id
    | Base_comparison.Empty -> "Empty"
    | Base_comparison.Lacking -> "Lacking"
    | Base_comparison.Invalid_base -> "Invalid_base"
  in
  let base mode ~head ~provided r =
    Result.map show_base
      (Repository.base r mode ~default_branch:(branch_of "main") ~head ~provided)
  in
  List.iter
    (fun (name, mode, head_commit, provided, expected) ->
      Alcotest.(check string)
        name expected
        (read (base mode ~head:head_commit ~provided)))
    [
      ( "a provided commit",
        Base_comparison.Branch_change,
        Some head,
        Some (Object_id.to_hex head),
        "Ok Tree_of " ^ Object_id.to_hex head );
      ( "a provided tree",
        Base_comparison.Branch_change,
        Some head,
        Some tree,
        "Ok Invalid_base" );
      ( "no provided commit, the change base",
        Base_comparison.Branch_change,
        Some head,
        None,
        "Ok Tree_of " ^ Object_id.to_hex head );
      ( "no provided commit and no head",
        Base_comparison.Branch_change,
        None,
        None,
        "Ok Lacking" );
      ( "no provided commit and no head, default branch",
        Base_comparison.Default_branch,
        None,
        None,
        "Ok Lacking" );
    ];
  let files r =
    let*? tree = Repository.tree r (Repository.Tree.Commit head) in
    let paths =
      String.concat ","
        (List.map
           (fun p -> Text.encode (Path.to_text p))
           (Repository.Tree.paths tree))
    in
    let content name =
      match Repository.Tree.content tree (path_of name) with
      | Ok (Some text) -> String.escaped text
      | Ok None -> "None"
      | Error e -> show_error e
    in
    Ok
      (String.concat "; "
         [ paths; content "sub/b.md"; content "link"; content "absent" ])
  in
  Alcotest.(check string)
    "the files of a commit tree" "Ok a.md,sub/b.md; b\\n; None; None"
    (read files);
  Fixture.with_temporary_folder (fun dir ->
      let env =
        fake_git_env repo dir
          [
            ("for-each-ref", Output "");
            ("symbolic-ref", Script "exit 1");
            ("show-ref", Script "exit 2");
          ]
      in
      Alcotest.(check string)
        "a HEAD that is no ref" "Ok None"
        (show_result
           (Repository.with_repository env ~directory:(Git_fixture.root repo)
              (fun r -> Result.map show_id (Repository.head_commit r)))))

(* @verifies changes#give-uncommitted-work@r1
   The test checks head tree entries whose modes git writes in other forms:
   a regular file of mode 100600, a symbolic link of mode 120777, and a
   submodule of mode 170000. *)
let test_repository_other_tree_modes () =
  let repo = Git_fixture.init () in
  let hash content =
    String.trim
      (Git_fixture.git_input repo [ "hash-object"; "-w"; "--stdin" ] content)
  in
  let raw hex =
    String.init 20 (fun k ->
        Char.chr (int_of_string ("0x" ^ String.sub hex (2 * k) 2)))
  in
  let literal kind content =
    String.trim
      (Git_fixture.git_input repo
         [ "hash-object"; "-t"; kind; "--literally"; "-w"; "--stdin" ]
         content)
  in
  let file = hash "a\n" and target = hash "a.md" in
  let module_commit = String.make 40 '2' in
  let tree =
    literal "tree"
      ("100600 a.md\000" ^ raw file ^ "120777 link\000" ^ raw target
     ^ "170000 module\000" ^ raw module_commit)
  in
  let commit = literal "commit" (Printf.sprintf "tree %s\n\nm\n" tree) in
  ignore (Git_fixture.git repo [ "update-ref"; "refs/heads/main"; commit ]);
  ignore (Git_fixture.git repo [ "symbolic-ref"; "HEAD"; "refs/heads/main" ]);
  List.iter
    (fun info ->
      ignore
        (Git_fixture.git repo [ "update-index"; "--add"; "--cacheinfo"; info ]))
    [
      "100644," ^ file ^ ",a.md";
      "120000," ^ target ^ ",link";
      "160000," ^ module_commit ^ ",module";
    ];
  Git_fixture.write repo "a.md" "a\n";
  Unix.symlink "a.md" (Filename.concat (Git_fixture.root repo) "link");
  Sys.mkdir (Filename.concat (Git_fixture.root repo) "module") 0o755;
  let env = env_of_array (Git_fixture.env repo) in
  Alcotest.(check string)
    "entries of other modes match the index" "Ok false"
    (show_result
       (Repository.with_repository env ~directory:(Git_fixture.root repo)
          uncommitted))

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks the excludes file of a working tree: core.excludesFile
   with a leading ~/ under HOME, the file git/ignore under
   XDG_CONFIG_HOME, and the file .config/git/ignore under HOME when
   XDG_CONFIG_HOME is empty or not set. *)
let test_repository_excludes_file () =
  let repo = base_repo () in
  Git_fixture.write repo "untracked.txt" "x\n";
  Fixture.with_temporary_folder (fun home ->
      let write relative =
        let path = Filename.concat home relative in
        ignore
          (Sys.command ("mkdir -p " ^ Filename.quote (Filename.dirname path)));
        write_file path "untracked.txt\n"
      in
      write "ignore";
      write "xdg/git/ignore";
      write ".config/git/ignore";
      let base =
        List.filter
          (fun v ->
            not
              (List.exists
                 (fun prefix -> String.starts_with ~prefix v)
                 [ "HOME="; "XDG_CONFIG_HOME="; "GIT_CONFIG_" ]))
          (Array.to_list (Git_fixture.env repo))
      in
      let read variables config =
        let env =
          match Environment.make ~variables:(base @ variables) ~git:None with
          | Ok env -> env
          | Error (Environment.No_git where) -> Alcotest.fail where
        in
        Git_fixture.write repo ".git/config"
          ("[core]\n\trepositoryformatversion = 0\n" ^ config);
        show_result
          (Repository.with_repository env ~directory:(Git_fixture.root repo)
             uncommitted)
      in
      let nosystem = "GIT_CONFIG_NOSYSTEM=1" in
      List.iter
        (fun (name, variables, config, expected) ->
          Alcotest.(check string)
            name expected
            (read (nosystem :: variables) config))
        [
          ( "core.excludesFile under HOME",
            [ "HOME=" ^ home ],
            "\texcludesFile = ~/ignore\n",
            "Ok false" );
          ( "git/ignore under XDG_CONFIG_HOME",
            [
              "HOME=/nonexistent";
              "XDG_CONFIG_HOME=" ^ Filename.concat home "xdg";
            ],
            "",
            "Ok false" );
          ( "an empty XDG_CONFIG_HOME",
            [ "HOME=" ^ home; "XDG_CONFIG_HOME=" ],
            "",
            "Ok false" );
          ("HOME with no XDG_CONFIG_HOME", [ "HOME=" ^ home ], "", "Ok false");
          ("neither HOME nor XDG_CONFIG_HOME", [], "", "Ok true");
        ])

(* @verifies changes#give-uncommitted-work@r1
   The test checks core.autocrlf against index blobs: a working tree file
   with CR LF line ends matches an index blob with LF line ends, and matches
   an index blob that holds a carriage return only with the same bytes. *)
let test_repository_autocrlf_index () =
  let repo = Git_fixture.init () in
  Git_fixture.import repo
    [
      Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"init"
        [
          Git_fixture.File ("lf.txt", "a\nb\n");
          Git_fixture.File ("cr.txt", "a\r\nb\n");
        ];
    ];
  Git_fixture.checkout repo;
  Git_fixture.append_config repo "[core]\n\tautocrlf = true\n";
  let env = env_of_array (Git_fixture.env repo) in
  let read () =
    show_result
      (Repository.with_repository env ~directory:(Git_fixture.root repo)
         uncommitted)
  in
  Git_fixture.write repo "lf.txt" "a\r\nb\r\n";
  Alcotest.(check string) "CR LF over an LF blob" "Ok false" (read ());
  Git_fixture.write repo "cr.txt" "a\r\nb\r\n";
  Alcotest.(check string)
    "CR LF over a blob that holds a carriage return" "Ok true" (read ());
  Git_fixture.write repo "cr.txt" "a\r\nb\n";
  Alcotest.(check string) "the same bytes as such a blob" "Ok false" (read ())

(* @verifies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The test checks that core.ignoreCase and core.fileMode take their
   defaults when the git configuration does not set them, and that an ignore
   pattern with a trailing slash ignores a directory but no regular file and
   no symbolic link. *)
let test_repository_setting_defaults () =
  let repo = base_repo () in
  let root = Git_fixture.root repo in
  List.iter
    (fun name ->
      ignore (Git_fixture.git_status repo [ "config"; "--unset-all"; name ]))
    [ "core.ignorecase"; "core.filemode" ];
  let env = env_of_array (Git_fixture.env repo) in
  let check name expected =
    Alcotest.(check string)
      name expected
      (show_result (Repository.with_repository env ~directory:root uncommitted))
  in
  check "a clean working tree" "Ok false";
  Git_fixture.write repo ".git/info/exclude" "*.TXT\nx/\ny/\n";
  Git_fixture.write repo "a.txt" "a\n";
  check "an untracked file that a pattern names in another case" "Ok true";
  Git_fixture.remove repo "a.txt";
  Git_fixture.write repo "x" "x\n";
  check "a regular file under a pattern with a trailing slash" "Ok true";
  Git_fixture.remove repo "x";
  Git_fixture.write repo "x/f" "f\n";
  check "a directory under a pattern with a trailing slash" "Ok false";
  Git_fixture.remove repo "x";
  Git_fixture.symlink repo ~target:"a.md" "y";
  check "a symbolic link under a pattern with a trailing slash" "Ok true";
  Git_fixture.remove repo "y";
  Git_fixture.make_executable repo "a.md";
  check "an execute bit that core.fileMode does not turn off" "Ok true"

(* @verifies changes#give-uncommitted-work@r1
   The test checks that a variable that selects a repository, here
   GIT_INDEX_FILE, applies to the outer repository and not to the reads of a
   submodule. *)
let test_repository_submodule_variables () =
  with_submodule_fixture @@ fun ~super ~top ~sub:_ ->
  let env =
    env_of_array
      (Array.append (Git_fixture.env super)
         [| "GIT_INDEX_FILE=" ^ Filename.concat top ".git/index" |])
  in
  Alcotest.(check string)
    "a clean submodule" "Ok false"
    (show_result (Repository.with_repository env ~directory:top uncommitted))

(* @verifies changes#give-uncommitted-work@r1
   The test counts the pipes that a git process holds, and checks that the
   count is the same as for a process that starts with only its own standard
   descriptors, so that no git process inherits a pipe that the reads made
   for another one. *)
let test_repository_inherited_descriptors () =
  let repo = base_repo () in
  Fixture.with_temporary_folder (fun dir ->
      let count = Filename.concat dir "count" in
      let counting =
        "n=0; for f in /dev/fd/*; do if [ -p \"$f\" ]; then n=$((n+1)); fi; \
         done; echo $n > " ^ shell_quote count
      in
      let env =
        fake_git_env repo dir
          [
            ( "ls-files",
              Script
                (counting ^ "; exec " ^ shell_quote (real_git repo) ^ " \"$@\"")
            );
          ]
      in
      Alcotest.(check string)
        "the read" "Ok false"
        (show_result
           (Repository.with_repository env ~directory:(Git_fixture.root repo)
              uncommitted));
      let in_git =
        String.trim (In_channel.with_open_bin count In_channel.input_all)
      in
      let null =
        Unix.openfile "/dev/null" [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0
      in
      let out_r, out_w = Unix.pipe ~cloexec:true () in
      let err_r, err_w = Unix.pipe ~cloexec:true () in
      let pid =
        Unix.create_process "/bin/sh"
          [| "/bin/sh"; "-c"; counting |]
          null out_w err_w
      in
      List.iter Unix.close [ null; out_w; err_w ];
      ignore (Unix.waitpid [] pid);
      List.iter Unix.close [ out_r; err_r ];
      Alcotest.(check string)
        "the pipes of git"
        (String.trim (In_channel.with_open_bin count In_channel.input_all))
        in_git)

let marker_script marker =
  Printf.sprintf "#!/bin/sh\necho triggered >> %s\nexit 0\n"
    (Filename.quote marker)

let snapshot_working_tree root =
  let rec walk rel acc =
    let dir = if rel = "" then root else Filename.concat root rel in
    let names = Array.to_list (Sys.readdir dir) |> List.sort String.compare in
    List.fold_left
      (fun acc name ->
        if rel = "" && String.equal name ".git" then acc
        else
          let sub_rel = if rel = "" then name else rel ^ "/" ^ name in
          let full = Filename.concat dir name in
          let st = Unix.lstat full in
          match st.Unix.st_kind with
          | Unix.S_DIR ->
              let acc = (sub_rel, Printf.sprintf "dir:%o" st.st_perm) :: acc in
              walk sub_rel acc
          | Unix.S_REG ->
              let bytes = In_channel.with_open_bin full In_channel.input_all in
              let entry =
                Printf.sprintf "reg:%o:%.6f:%s" st.st_perm st.st_mtime
                  (Vector_json.hex bytes)
              in
              (sub_rel, entry) :: acc
          | Unix.S_LNK ->
              let target = Unix.readlink full in
              (sub_rel, "lnk:" ^ target) :: acc
          | _ -> (sub_rel, "other") :: acc)
      acc names
  in
  List.rev (walk "" [])

let snapshot_refs repo =
  let for_each = Git_fixture.git repo [ "for-each-ref" ] in
  let head_file =
    In_channel.with_open_bin
      (Filename.concat (Git_fixture.root repo) ".git/HEAD")
      In_channel.input_all
  in
  let git_dir = Filename.concat (Git_fixture.root repo) ".git" in
  let rec walk_sub sub =
    let path = Filename.concat git_dir sub in
    if not (Sys.file_exists path) then []
    else if Sys.is_directory path then
      Sys.readdir path |> Array.to_list |> List.sort String.compare
      |> List.concat_map (fun n -> walk_sub (Filename.concat sub n))
    else [ (sub, In_channel.with_open_bin path In_channel.input_all) ]
  in
  let packed =
    let p = Filename.concat git_dir "packed-refs" in
    if Sys.file_exists p then In_channel.with_open_bin p In_channel.input_all
    else ""
  in
  (for_each, head_file, packed, walk_sub "refs", walk_sub "logs")

(* @verifies changes#perform-no-remote-transfers@r1
   The test creates a partial clone with a missing blob and a fake remote
   uploadpack marker script, runs Repository operations without GIT_NO_LAZY_FETCH
   in the caller environment, and asserts Missing_object without triggering any
   remote transfer. *)
let test_safety_no_remote_transfers () =
  Fixture.with_temporary_folder (fun tmp ->
      let remote_dir = Filename.concat tmp "remote" in
      let local_dir = Filename.concat tmp "local" in
      let marker = Filename.concat tmp "uploadpack.marker" in
      let script = Filename.concat tmp "fake-upload-pack.sh" in
      Sys.mkdir remote_dir 0o755;
      let remote = Git_fixture.init_in remote_dir in
      Git_fixture.import remote
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.File ("a.md", "remote blob content\n") ];
        ];
      Git_fixture.checkout remote;
      ignore
        (Git_fixture.git remote [ "config"; "uploadpack.allowFilter"; "true" ]);
      ignore
        (Git_fixture.git remote
           [
             "clone";
             "--filter=blob:none";
             "--no-checkout";
             "file://" ^ Git_fixture.root remote;
             local_dir;
           ]);
      write_exec script (marker_script marker);
      ignore
        (Git_fixture.git remote
           [ "-C"; local_dir; "config"; "remote.origin.uploadpack"; script ]);
      let caller_env =
        Array.to_list (Git_fixture.env remote)
        |> List.filter (fun s ->
            not (String.starts_with ~prefix:"GIT_NO_LAZY_FETCH=" s))
        |> fun l -> "GIT_NO_LAZY_FETCH=0" :: l
      in
      let env =
        match Environment.make ~variables:caller_env ~git:None with
        | Ok e -> e
        | Error (Environment.No_git m) -> Alcotest.fail m
      in
      unwrap_repo "open partial clone"
        (Repository.with_repository env ~directory:local_dir (fun r ->
             let head =
               Option.get (unwrap_repo "head" (Repository.head_commit r))
             in
             let tree =
               unwrap_repo "commit tree"
                 (Repository.tree r (Repository.Tree.Commit head))
             in
             (match Repository.Tree.content tree (path_of "a.md") with
             | Error (Repository.Missing_object _) -> ()
             | Ok _ -> Alcotest.fail "expected Missing_object for lazy blob"
             | Error _ -> Alcotest.fail "unexpected error kind");
             ignore (Repository.uncommitted_work r ~excluded:[]);
             Ok ()));
      Alcotest.(check bool)
        "uploadpack marker was not created" false (Sys.file_exists marker))

let git_option_guard_env repo dir =
  let wrapper = Filename.concat dir "git-option-guard" in
  write_exec wrapper
    (Printf.sprintf
       "#!/bin/sh\n\
        if [ \"${GIT_NO_LAZY_FETCH:-}\" != \"1\" ]; then\n\
        echo 'missing GIT_NO_LAZY_FETCH=1' >&2\n\
        exit 129\n\
        fi\n\
        in_show_ref=0\n\
        for arg in \"$@\"; do\n\
        case \"$arg\" in\n\
        --no-lazy-fetch|--include-root-refs)\n\
        echo \"disallowed option: $arg\" >&2\n\
        exit 129\n\
        ;;\n\
        show-ref)\n\
        in_show_ref=1\n\
        ;;\n\
        --verify)\n\
        if [ \"$in_show_ref\" = \"1\" ]; then\n\
        echo \"disallowed show-ref --verify\" >&2\n\
        exit 129\n\
        fi\n\
        ;;\n\
        esac\n\
        done\n\
        exec %s \"$@\"\n"
       (shell_quote (real_git repo)));
  let caller_env =
    Array.to_list (Git_fixture.env repo)
    |> List.filter (fun s ->
        not (String.starts_with ~prefix:"GIT_NO_LAZY_FETCH=" s))
    |> fun l -> "GIT_NO_LAZY_FETCH=0" :: l
  in
  match Environment.make ~variables:caller_env ~git:(Some wrapper) with
  | Ok env -> env
  | Error (Environment.No_git m) -> Alcotest.fail m

(* @verifies changes#{give-ref-commits@r1, give-head-commits@r1, give-default-branch-commits@r1, perform-no-remote-transfers@r1}
   The test wraps git in a script that verifies that --no-lazy-fetch,
   --include-root-refs, and show-ref --verify are absent and that every git
   process receives GIT_NO_LAZY_FETCH=1 even when the caller sets
   GIT_NO_LAZY_FETCH=0. It checks symbolic and detached HEAD, valid root ref
   names including all five irregular root refs, non-ref root files, colliding
   branch names, non-commit root refs, and a root ref that points to a missing
   object. *)
let test_repository_root_refs_and_option_guard () =
  Fixture.with_temporary_folder (fun tmp ->
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.File ("a.md", "v1\n") ];
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:2 ~parents:[ 1 ]
            ~message:"c2"
            [ Git_fixture.File ("a.md", "v2\n") ];
        ];
      Git_fixture.checkout repo;
      let root = Git_fixture.root repo in
      let c2 = head_of repo in
      let c1 = String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD~1" ]) in
      let blob =
        String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD:a.md" ])
      in
      ignore (Git_fixture.git repo [ "tag"; "-a"; "-m"; "msg"; "v1"; c1 ]);
      let tag =
        String.trim (Git_fixture.git repo [ "rev-parse"; "refs/tags/v1" ])
      in
      ignore (Git_fixture.git repo [ "update-ref"; "-d"; "ORIG_HEAD" ]);
      ignore (Git_fixture.git repo [ "update-ref"; "refs/heads/ORIG_HEAD"; c2 ]);
      let env = git_option_guard_env repo tmp in
      let main_branch = branch_of "main" in
      let c1_id = oid_of Object_id.Sha1 c1 in
      let c2_id = oid_of Object_id.Sha1 c2 in
      unwrap_repo "absent root ORIG_HEAD does not match refs/heads/ORIG_HEAD"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "missing root ORIG_HEAD ignores branch of same name" "None"
               (show_id
                  (unwrap_repo "absent ORIG_HEAD"
                     (Repository.ref_commit r "ORIG_HEAD")));
             Ok ()));
      let irregulars =
        [
          "AUTO_MERGE";
          "BISECT_EXPECTED_REV";
          "NOTES_MERGE_PARTIAL";
          "NOTES_MERGE_REF";
          "MERGE_AUTOSTASH";
        ]
      in
      List.iter
        (fun name ->
          write_file (Filename.concat root (".git/" ^ name)) (c1 ^ "\n"))
        ("ORIG_HEAD" :: "CHERRY_PICK_HEAD" :: "_HEAD" :: irregulars);
      List.iter
        (fun name ->
          write_file (Filename.concat root (".git/" ^ name)) (c1 ^ "\n"))
        [ "MY_REF"; "orig_HEAD"; "1_HEAD" ];
      unwrap_repo "symbolic HEAD and root refs under option guard"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "symbolic head_commit" c2
               (show_id (unwrap_repo "head" (Repository.head_commit r)));
             Alcotest.(check string)
               "ref_commit refs/heads/main" c2
               (show_id
                  (unwrap_repo "main"
                     (Repository.ref_commit r "refs/heads/main")));
             Alcotest.(check string)
               "root ORIG_HEAD wins over refs/heads/ORIG_HEAD" c1
               (show_id
                  (unwrap_repo "ORIG_HEAD"
                     (Repository.ref_commit r "ORIG_HEAD")));
             List.iter
               (fun name ->
                 Alcotest.(check string)
                   ("ref_commit " ^ name) c1
                   (show_id (unwrap_repo name (Repository.ref_commit r name))))
               ("CHERRY_PICK_HEAD" :: "_HEAD" :: irregulars);
             List.iter
               (fun name ->
                 Alcotest.(check string)
                   ("non-ref " ^ name ^ " gives None")
                   "None"
                   (show_id (unwrap_repo name (Repository.ref_commit r name))))
               [ "MY_REF"; "orig_HEAD"; "1_HEAD"; "NONEXISTENT"; c2 ];
             Alcotest.(check string)
               "default_branch_commit" c2
               (show_id
                  (unwrap_repo "default"
                     (Repository.default_branch_commit r main_branch)));
             Alcotest.(check bool)
               "base on symbolic HEAD" true
               (unwrap_repo "base"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:main_branch ~head:(Some c2_id)
                     ~provided:None)
               = Base_comparison.Tree_of c2_id);
             let ct =
               unwrap_repo "commit tree"
                 (Repository.tree r (Repository.Tree.Commit c2_id))
             in
             Alcotest.(check (option string))
               "commit tree content" (Some "v2\n")
               (unwrap_repo "content"
                  (Repository.Tree.content ct (path_of "a.md")));
             let wt =
               unwrap_repo "working tree"
                 (Repository.tree r Repository.Tree.Working_tree)
             in
             Alcotest.(check (option string))
               "working tree content" (Some "v2\n")
               (unwrap_repo "wt content"
                  (Repository.Tree.content wt (path_of "a.md")));
             Alcotest.(check bool)
               "clean working tree" false
               (unwrap_repo "uncommitted"
                  (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      ignore (Git_fixture.git repo [ "checkout"; "--detach"; c1 ]);
      unwrap_repo "detached HEAD read under option guard"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "detached head_commit" c1
               (show_id (unwrap_repo "head" (Repository.head_commit r)));
             Alcotest.(check string)
               "detached ref_commit HEAD" c1
               (show_id (unwrap_repo "HEAD" (Repository.ref_commit r "HEAD")));
             Alcotest.(check string)
               "default_branch_commit when detached" c2
               (show_id
                  (unwrap_repo "default"
                     (Repository.default_branch_commit r main_branch)));
             Alcotest.(check bool)
               "base on detached HEAD" true
               (unwrap_repo "base"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:main_branch ~head:(Some c1_id)
                     ~provided:None)
               = Base_comparison.Tree_of c1_id);
             let wt =
               unwrap_repo "detached working tree"
                 (Repository.tree r Repository.Tree.Working_tree)
             in
             Alcotest.(check (option string))
               "detached working tree content" (Some "v1\n")
               (unwrap_repo "detached wt content"
                  (Repository.Tree.content wt (path_of "a.md")));
             Alcotest.(check bool)
               "detached clean working tree" false
               (unwrap_repo "detached uncommitted"
                  (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      write_file (Filename.concat root ".git/HEAD") (tag ^ "\n");
      unwrap_repo "detached HEAD pointing to annotated tag"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "tag HEAD has no head_commit" "None"
               (show_id (unwrap_repo "tag head" (Repository.head_commit r)));
             Alcotest.(check string)
               "tag HEAD has no ref_commit" "None"
               (show_id
                  (unwrap_repo "tag ref" (Repository.ref_commit r "HEAD")));
             Ok ()));
      write_file (Filename.concat root ".git/HEAD") (blob ^ "\n");
      unwrap_repo "detached HEAD pointing to blob"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "blob HEAD has no head_commit" "None"
               (show_id (unwrap_repo "blob head" (Repository.head_commit r)));
             Ok ()));
      ignore (Git_fixture.git repo [ "config"; "branch.main.remote"; "." ]);
      ignore (Git_fixture.git repo [ "config"; "branch.main.merge"; "MY_REF" ]);
      unwrap_repo "non-ref upstream MY_REF falls back to refs/heads/main"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "non-ref upstream MY_REF falls back" c2
               (show_id
                  (unwrap_repo "default"
                     (Repository.default_branch_commit r main_branch)));
             Ok ()));
      write_file (Filename.concat root ".git/ORIG_HEAD") (blob ^ "\n");
      ignore
        (Git_fixture.git repo [ "config"; "branch.main.merge"; "ORIG_HEAD" ]);
      unwrap_repo "non-commit direct root ref as upstream blocks local fallback"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "non-commit upstream ORIG_HEAD gives None" "None"
               (show_id
                  (unwrap_repo "default"
                     (Repository.default_branch_commit r main_branch)));
             Ok ()));
      let missing_oid = String.make 40 '1' in
      write_file (Filename.concat root ".git/MISS_HEAD") (missing_oid ^ "\n");
      ignore
        (Git_fixture.git repo [ "config"; "branch.main.merge"; "MISS_HEAD" ]);
      unwrap_repo "root ref to missing object exists and blocks local fallback"
        (Repository.with_repository env ~directory:root (fun r ->
             Alcotest.(check string)
               "ref_commit MISS_HEAD gives None" "None"
               (show_id
                  (unwrap_repo "MISS_HEAD"
                     (Repository.ref_commit r "MISS_HEAD")));
             Alcotest.(check string)
               "missing-object upstream MISS_HEAD blocks fallback" "None"
               (show_id
                  (unwrap_repo "default"
                     (Repository.default_branch_commit r main_branch)));
             Ok ())))

(* @verifies changes#{give-ref-commits@r1, give-head-commits@r1}
   The test checks detached HEAD and per-worktree ORIG_HEAD in a linked
   worktree and detached HEAD in a bare repository under the git option guard. *)
let test_repository_worktree_and_bare_root_refs () =
  Fixture.with_temporary_folder (fun tmp ->
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.File ("a.md", "v1\n") ];
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:2 ~parents:[ 1 ]
            ~message:"c2"
            [ Git_fixture.File ("a.md", "v2\n") ];
        ];
      Git_fixture.checkout repo;
      let root = Git_fixture.root repo in
      let c2 = head_of repo in
      let c1 = String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD~1" ]) in
      let env = git_option_guard_env repo tmp in
      let linked = Filename.concat tmp "linked-wt" in
      ignore
        (Git_fixture.git repo [ "worktree"; "add"; "--detach"; linked; c2 ]);
      let linked_git_dir =
        String.trim
          (Git_fixture.git repo
             [
               "-C"; linked; "rev-parse"; "--path-format=absolute"; "--git-dir";
             ])
      in
      write_file (Filename.concat linked_git_dir "ORIG_HEAD") (c2 ^ "\n");
      write_file (Filename.concat root ".git/ORIG_HEAD") (c1 ^ "\n");
      unwrap_repo "linked worktree detached HEAD and own ORIG_HEAD"
        (Repository.with_repository env ~directory:linked (fun r ->
             Alcotest.(check string)
               "linked worktree head_commit" c2
               (show_id (unwrap_repo "linked head" (Repository.head_commit r)));
             Alcotest.(check string)
               "linked worktree own ORIG_HEAD" c2
               (show_id
                  (unwrap_repo "linked ORIG_HEAD"
                     (Repository.ref_commit r "ORIG_HEAD")));
             Ok ()));
      let bare = Filename.concat tmp "bare.git" in
      ignore (Git_fixture.git repo [ "clone"; "--bare"; root; bare ]);
      ignore
        (Git_fixture.git repo
           [ "--git-dir=" ^ bare; "update-ref"; "--no-deref"; "HEAD"; c1 ]);
      unwrap_repo "bare repo detached HEAD"
        (Repository.with_repository env ~directory:bare (fun r ->
             Alcotest.(check string)
               "bare detached head_commit" c1
               (show_id (unwrap_repo "bare head" (Repository.head_commit r)));
             Ok ())))

(* @verifies changes#{give-head-commits@r1, perform-no-remote-transfers@r1}
   The test checks that a detached HEAD pointing to a missing object in a
   partial clone returns no commit and starts no lazy fetch under the git
   option guard. *)
let test_repository_partial_clone_missing_head () =
  Fixture.with_temporary_folder (fun tmp ->
      let remote_dir = Filename.concat tmp "partial-remote" in
      let partial_dir = Filename.concat tmp "partial-local" in
      let marker = Filename.concat tmp "partial-head.marker" in
      let script = Filename.concat tmp "partial-upload-pack.sh" in
      Sys.mkdir remote_dir 0o755;
      let remote = Git_fixture.init_in remote_dir in
      Git_fixture.import remote
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.File ("a.md", "lazy\n") ];
        ];
      Git_fixture.checkout remote;
      let remote_blob =
        String.trim (Git_fixture.git remote [ "rev-parse"; "HEAD:a.md" ])
      in
      ignore
        (Git_fixture.git remote [ "config"; "uploadpack.allowFilter"; "true" ]);
      ignore
        (Git_fixture.git remote
           [
             "clone";
             "--filter=blob:none";
             "--no-checkout";
             "file://" ^ Git_fixture.root remote;
             partial_dir;
           ]);
      write_exec script (marker_script marker);
      ignore
        (Git_fixture.git remote
           [ "-C"; partial_dir; "config"; "remote.origin.uploadpack"; script ]);
      write_file (Filename.concat partial_dir ".git/HEAD") (remote_blob ^ "\n");
      let partial_env = git_option_guard_env remote tmp in
      unwrap_repo "detached HEAD pointing to missing object in partial clone"
        (Repository.with_repository partial_env ~directory:partial_dir (fun r ->
             Alcotest.(check string)
               "missing object HEAD gives None" "None"
               (show_id (unwrap_repo "missing head" (Repository.head_commit r)));
             Ok ()));
      Alcotest.(check bool)
        "missing object HEAD triggers no lazy fetch" false
        (Sys.file_exists marker))

(* @verifies changes#give-head-commits@r1
   The test checks unborn and cyclic symbolic HEAD under the git option guard. *)
let test_repository_unborn_and_cyclic_head () =
  Fixture.with_temporary_folder (fun tmp ->
      let unborn = Git_fixture.init () in
      let unborn_env = git_option_guard_env unborn tmp in
      unwrap_repo "unborn HEAD"
        (Repository.with_repository unborn_env
           ~directory:(Git_fixture.root unborn) (fun r ->
             Alcotest.(check string)
               "unborn HEAD gives None" "None"
               (show_id (unwrap_repo "unborn" (Repository.head_commit r)));
             Ok ()));
      ignore
        (Git_fixture.git unborn [ "symbolic-ref"; "HEAD"; "refs/heads/cycle" ]);
      ignore
        (Git_fixture.git unborn [ "symbolic-ref"; "refs/heads/cycle"; "HEAD" ]);
      unwrap_repo "cyclic symbolic HEAD"
        (Repository.with_repository unborn_env
           ~directory:(Git_fixture.root unborn) (fun r ->
             Alcotest.(check string)
               "cyclic HEAD gives None" "None"
               (show_id (unwrap_repo "cyclic" (Repository.head_commit r)));
             Ok ())))

(* @verifies changes#{give-ref-commits@r1, give-head-commits@r1}
   The test checks detached HEAD and raw 64-hex OID rejection in a SHA-256
   repository under the git option guard. *)
let test_repository_sha256_detached_head () =
  Fixture.with_temporary_folder (fun tmp ->
      let sha256 = Git_fixture.init ~object_format:"sha256" () in
      Git_fixture.import sha256
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.File ("a.md", "s256\n") ];
        ];
      let sha256_head = head_of sha256 in
      ignore (Git_fixture.git sha256 [ "checkout"; "--detach"; sha256_head ]);
      let sha256_env = git_option_guard_env sha256 tmp in
      unwrap_repo "sha256 detached HEAD and raw 64-hex OID rejection"
        (Repository.with_repository sha256_env
           ~directory:(Git_fixture.root sha256) (fun r ->
             Alcotest.(check string)
               "sha256 detached head_commit" sha256_head
               (show_id (unwrap_repo "sha256 head" (Repository.head_commit r)));
             Alcotest.(check string)
               "ref_commit raw sha256 oid" "None"
               (show_id
                  (unwrap_repo "raw sha256 oid"
                     (Repository.ref_commit r sha256_head)));
             Ok ())))

(* @verifies changes#run-no-configured-programs@r1
   The test installs marker scripts across fsmonitor, hooks, repo and global
   clean/process filters, diff.external, alternateRefsCommand, packObjectsHook,
   included config files, and GIT_CONFIG_PARAMETERS/GIT_CONFIG_COUNT, runs all
   Repository reads, and verifies that zero marker files are created. *)
let test_safety_no_configured_programs () =
  Fixture.with_temporary_folder (fun tmp ->
      let marker = Filename.concat tmp "triggered.marker" in
      let script = Filename.concat tmp "trigger.sh" in
      let inc_cfg = Filename.concat tmp "included.gitconfig" in
      let global_cfg = Filename.concat tmp "global.gitconfig" in
      let hooks_dir = Filename.concat tmp "hooks" in
      Sys.mkdir hooks_dir 0o755;
      write_exec script (marker_script marker);
      List.iter
        (fun h ->
          write_exec (Filename.concat hooks_dir h) (marker_script marker))
        [
          "pre-commit";
          "post-checkout";
          "fsmonitor-watchman";
          "reference-transaction";
        ];
      Out_channel.with_open_bin inc_cfg (fun oc ->
          Printf.fprintf oc
            "[core]\n\tfsmonitor = %s\n[filter \"inc\"]\n\tclean = %s\n" script
            script);
      Out_channel.with_open_bin global_cfg (fun oc ->
          Printf.fprintf oc
            "[filter \"glob\"]\n\
             \tclean = %s\n\
             \tprocess = %s\n\
             [core]\n\
             \tfsmonitor = %s\n"
            script script script);
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [
              Git_fixture.File
                ( ".gitattributes",
                  "*.sec filter=loc\n\
                   *.glb filter=glob\n\
                   *.inc filter=inc\n\
                   *.prm filter=prm\n" );
              Git_fixture.File ("a.sec", "CLEAN\n");
              Git_fixture.File ("b.glb", "CLEAN\n");
              Git_fixture.File ("c.inc", "CLEAN\n");
              Git_fixture.File ("d.prm", "CLEAN\n");
            ];
        ];
      Git_fixture.checkout repo;
      Git_fixture.write repo "a.sec" "dirty local\n";
      Git_fixture.write repo "b.glb" "dirty global\n";
      Git_fixture.write repo "c.inc" "dirty included\n";
      Git_fixture.write repo "d.prm" "dirty param\n";
      Git_fixture.append_config repo
        (Printf.sprintf
           "[core]\n\
            \tfsmonitor = %s\n\
            \thooksPath = %s\n\
            \talternateRefsCommand = %s\n\
            [diff]\n\
            \texternal = %s\n\
            [uploadpack]\n\
            \tpackObjectsHook = %s\n\
            [filter \"loc\"]\n\
            \tclean = %s\n\
            \tprocess = %s\n\
            [include]\n\
            \tpath = %s\n"
           script hooks_dir script script script script script inc_cfg);
      let base_env =
        Array.to_list (Git_fixture.env repo)
        |> List.filter (fun s ->
            (not (String.starts_with ~prefix:"GIT_CONFIG_GLOBAL=" s))
            && (not (String.starts_with ~prefix:"GIT_CONFIG_COUNT=" s))
            && (not (String.starts_with ~prefix:"GIT_CONFIG_KEY_" s))
            && (not (String.starts_with ~prefix:"GIT_CONFIG_VALUE_" s))
            && not (String.starts_with ~prefix:"GIT_CONFIG_PARAMETERS=" s))
      in
      let vars =
        base_env
        @ [
            "GIT_CONFIG_GLOBAL=" ^ global_cfg;
            "GIT_CONFIG_COUNT=1";
            "GIT_CONFIG_KEY_0=filter.prm.clean";
            "GIT_CONFIG_VALUE_0=" ^ script;
          ]
      in
      let env =
        match Environment.make ~variables:vars ~git:None with
        | Ok e -> e
        | Error (Environment.No_git m) -> Alcotest.fail m
      in
      unwrap_repo "open configured repo"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             let head =
               Option.get (unwrap_repo "head" (Repository.head_commit r))
             in
             ignore
               (unwrap_repo "ref" (Repository.ref_commit r "refs/heads/main"));
             ignore
               (unwrap_repo "default"
                  (Repository.default_branch_commit r (branch_of "main")));
             ignore (unwrap_repo "parents" (Repository.parents r head));
             ignore (unwrap_repo "mb" (Repository.merge_bases r head head));
             ignore
               (unwrap_repo "cb"
                  (Repository.change_base r (branch_of "main") head));
             ignore
               (unwrap_repo "base"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:(branch_of "main") ~head:(Some head)
                     ~provided:None));
             let ct =
               unwrap_repo "ct"
                 (Repository.tree r (Repository.Tree.Commit head))
             in
             ignore
               (unwrap_repo "ct content"
                  (Repository.Tree.content ct (path_of "a.sec")));
             let wt =
               unwrap_repo "wt" (Repository.tree r Repository.Tree.Working_tree)
             in
             ignore
               (unwrap_repo "wt content"
                  (Repository.Tree.content wt (path_of "a.sec")));
             let dirty =
               unwrap_repo "uncommitted_work"
                 (Repository.uncommitted_work r ~excluded:[])
             in
             Alcotest.(check bool)
               "all four scopes clean-filtered count as matching blob" false
               dirty;
             Ok ()));
      Alcotest.(check bool)
        "no configured program executed" false (Sys.file_exists marker);
      Git_fixture.make_executable repo "b.glb";
      unwrap_repo "global clean-filter still detects exec mode change"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             let dirty =
               unwrap_repo "uncommitted_work exec"
                 (Repository.uncommitted_work r ~excluded:[])
             in
             Alcotest.(check bool)
               "global clean-filter detects exec bit change" true dirty;
             Ok ()));
      Alcotest.(check bool)
        "still no configured program executed" false (Sys.file_exists marker))

(* @verifies changes#{keep-working-tree-files-unchanged@r1, keep-refs-unchanged@r1}
   The test snapshots working-tree files, mtimes, index state, refs, packed-refs,
   and reflogs before and after Repository reads (including with an outdated
   index stat cache, core.untrackedCache=true, and a linked worktree) and
   verifies zero mutations. *)
let test_safety_keep_wt_and_refs_unchanged () =
  Fixture.with_temporary_folder (fun tmp ->
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [
              Git_fixture.File ("a.md", "alpha\n");
              Git_fixture.File ("docs/b.md", "beta\n");
            ];
          Git_fixture.commit ~parents:[ 1 ] ~ref:"refs/heads/topic" ~mark:2
            ~message:"c2"
            [ Git_fixture.File ("a.md", "alpha2\n") ];
        ];
      Git_fixture.checkout repo;
      Git_fixture.append_config repo "[core]\n\tuntrackedCache = true\n";
      let a_path = Filename.concat (Git_fixture.root repo) "a.md" in
      Unix.utimes a_path 1000000.0 1000000.0;
      let linked = Filename.concat tmp "linked-wt" in
      ignore (Git_fixture.git repo [ "worktree"; "add"; linked; "topic" ]);
      let wt_before = snapshot_working_tree (Git_fixture.root repo) in
      let linked_before = snapshot_working_tree linked in
      let idx_before = Git_fixture.index_state repo in
      let refs_before = snapshot_refs repo in
      let env = env_of_array (Git_fixture.env repo) in
      List.iter
        (fun dir ->
          unwrap_repo ("read " ^ dir)
            (Repository.with_repository env ~directory:dir (fun r ->
                 let head =
                   Option.get (unwrap_repo "head" (Repository.head_commit r))
                 in
                 ignore
                   (unwrap_repo "default"
                      (Repository.default_branch_commit r (branch_of "main")));
                 ignore (unwrap_repo "parents" (Repository.parents r head));
                 ignore
                   (unwrap_repo "cb"
                      (Repository.change_base r (branch_of "main") head));
                 let wt =
                   unwrap_repo "wt"
                     (Repository.tree r Repository.Tree.Working_tree)
                 in
                 List.iter
                   (fun p ->
                     ignore
                       (unwrap_repo "content" (Repository.Tree.content wt p)))
                   (Repository.Tree.paths wt);
                 ignore
                   (unwrap_repo "uw"
                      (Repository.uncommitted_work r ~excluded:[]));
                 Ok ())))
        [ Git_fixture.root repo; linked ];
      Alcotest.(check (list (pair string string)))
        "main working tree unchanged" wt_before
        (snapshot_working_tree (Git_fixture.root repo));
      Alcotest.(check (list (pair string string)))
        "linked working tree unchanged" linked_before
        (snapshot_working_tree linked);
      Alcotest.(check string)
        "index unchanged" idx_before
        (Git_fixture.index_state repo);
      Alcotest.(check bool)
        "refs and reflogs unchanged" true
        (refs_before = snapshot_refs repo))

(* @verifies changes#follow-no-working-tree-links@r1
   The test places symlinks to an outside directory, a FIFO, .gitignore,
   .gitattributes, a tracked directory path, and a submodule .git entry in a
   working tree and verifies that Repository never follows any of them. *)
let test_safety_follow_no_working_tree_links () =
  Fixture.with_temporary_folder (fun tmp ->
      let outside_dir = Filename.concat tmp "outside" in
      Sys.mkdir outside_dir 0o755;
      let write p s =
        Out_channel.with_open_bin p (fun oc -> Out_channel.output_string oc s)
      in
      write (Filename.concat outside_dir "secret.md") "top secret";
      write (Filename.concat outside_dir "evil.gitignore") "visible.md\n";
      write (Filename.concat outside_dir "evil.gitattributes") "*.txt text\n";
      let fifo_path = Filename.concat tmp "outside.fifo" in
      Unix.mkfifo fifo_path 0o644;
      let sub_outside = Filename.concat tmp "sub-outside" in
      Sys.mkdir sub_outside 0o755;
      let sub_repo = Git_fixture.init_in sub_outside in
      Git_fixture.import sub_repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"sub"
            [ Git_fixture.File ("s.txt", "s\n") ];
        ];
      Git_fixture.checkout sub_repo;
      let sub_oid =
        String.trim (Git_fixture.git sub_repo [ "rev-parse"; "HEAD" ])
      in
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [
              Git_fixture.File ("a.txt", "line\r\n");
              Git_fixture.File ("docs/b.md", "b\n");
              Git_fixture.Submodule ("sub", sub_oid);
            ];
        ];
      Git_fixture.checkout repo;
      Git_fixture.write repo "visible.md" "untracked visible\n";
      Git_fixture.symlink repo ~target:outside_dir "escape_dir";
      Git_fixture.symlink repo ~target:fifo_path "fifo_link";
      Git_fixture.symlink repo
        ~target:(Filename.concat outside_dir "evil.gitignore")
        ".gitignore";
      Git_fixture.symlink repo
        ~target:(Filename.concat outside_dir "evil.gitattributes")
        ".gitattributes";
      Git_fixture.remove repo "docs";
      Git_fixture.symlink repo ~target:outside_dir "docs";
      write (Filename.concat outside_dir "b.md") "outside b\n";
      Git_fixture.remove repo "sub";
      Sys.mkdir (Filename.concat (Git_fixture.root repo) "sub") 0o755;
      Git_fixture.symlink repo
        ~target:(Filename.concat (Git_fixture.root sub_repo) ".git")
        "sub/.git";
      let env = env_of_array (Git_fixture.env repo) in
      unwrap_repo "open symlink test repo"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             let wt =
               unwrap_repo "wt" (Repository.tree r Repository.Tree.Working_tree)
             in
             let paths =
               List.map
                 (fun p -> Text.encode (Path.to_text p))
                 (Repository.Tree.paths wt)
             in
             Alcotest.(check (list string))
               "symlinked dir, fifo, gitignore, tracked-under-symlink not \
                followed"
               [ "a.txt"; "visible.md" ] paths;
             Alcotest.(check (option string))
               "tracked file under symlinked dir returns None" None
               (unwrap_repo "content docs/b.md"
                  (Repository.Tree.content wt (path_of "docs/b.md")));
             let dirty =
               unwrap_repo "uncommitted_work"
                 (Repository.uncommitted_work r ~excluded:[])
             in
             Alcotest.(check bool) "working tree is dirty" true dirty;
             Ok ()));
      let repo2 = Git_fixture.init () in
      Git_fixture.import repo2
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.Submodule ("sub", sub_oid) ];
        ];
      Git_fixture.checkout repo2;
      Git_fixture.remove repo2 "sub";
      Sys.mkdir (Filename.concat (Git_fixture.root repo2) "sub") 0o755;
      Git_fixture.symlink repo2
        ~target:(Filename.concat (Git_fixture.root sub_repo) ".git")
        "sub/.git";
      let env2 = env_of_array (Git_fixture.env repo2) in
      unwrap_repo "submodule with symlink .git is dirty"
        (Repository.with_repository env2 ~directory:(Git_fixture.root repo2)
           (fun r ->
             let dirty =
               unwrap_repo "uw sub symlink"
                 (Repository.uncommitted_work r ~excluded:[])
             in
             Alcotest.(check bool)
               "symlinked submodule .git counts as dirty" true dirty;
             Ok ()));
      let repo3 = Git_fixture.init () in
      Git_fixture.import repo3
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.File ("a.txt", "line\n") ];
        ];
      Git_fixture.checkout repo3;
      Git_fixture.write repo3 "a.txt" "line\r\n";
      Git_fixture.symlink repo3
        ~target:(Filename.concat outside_dir "evil.gitattributes")
        ".gitattributes";
      let env3 = env_of_array (Git_fixture.env repo3) in
      unwrap_repo "symlinked .gitattributes is not followed"
        (Repository.with_repository env3 ~directory:(Git_fixture.root repo3)
           (fun r ->
             let dirty =
               unwrap_repo "uw symlink gitattributes"
                 (Repository.uncommitted_work r ~excluded:[ ".gitattributes" ])
             in
             Alcotest.(check bool)
               "CRLF differs because symlinked .gitattributes is ignored" true
               dirty;
             Ok ())))

(* @verifies changes#gain-no-repository-privileges@r1
   The test checks that process real and effective user and group IDs stay
   unchanged across Repository reads and that reading a mode-000 file without
   root privilege fails with Cannot_read rather than escalating privileges. *)
let test_safety_gain_no_privileges () =
  let uid0 = Unix.getuid ()
  and euid0 = Unix.geteuid ()
  and gid0 = Unix.getgid ()
  and egid0 = Unix.getegid () in
  let repo = Git_fixture.init () in
  Git_fixture.import repo
    [
      Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
        [ Git_fixture.File ("a.md", "hi\n") ];
    ];
  Git_fixture.checkout repo;
  let secret = Filename.concat (Git_fixture.root repo) "a.md" in
  let env = env_of_array (Git_fixture.env repo) in
  Fun.protect
    ~finally:(fun () ->
      try Unix.chmod secret 0o644 with Unix.Unix_error _ -> ())
    (fun () ->
      if euid0 <> 0 then (
        Unix.chmod secret 0o000;
        unwrap_repo "open repo with unreadable file"
          (Repository.with_repository env ~directory:(Git_fixture.root repo)
             (fun r ->
               let wt =
                 unwrap_repo "wt"
                   (Repository.tree r Repository.Tree.Working_tree)
               in
               (match Repository.Tree.content wt (path_of "a.md") with
               | Error (Repository.Cannot_read _) -> ()
               | _ -> Alcotest.fail "expected Cannot_read on mode-000 file");
               Ok ())));
      Alcotest.(check int) "uid unchanged" uid0 (Unix.getuid ());
      Alcotest.(check int) "euid unchanged" euid0 (Unix.geteuid ());
      Alcotest.(check int) "gid unchanged" gid0 (Unix.getgid ());
      Alcotest.(check int) "egid unchanged" egid0 (Unix.getegid ()))

(* @verifies changes#{give-commit-parents@r1, give-ref-commits@r1, give-head-commits@r1, give-default-branch-commits@r1, give-commit-files@r1, give-working-tree-files@r1, give-uncommitted-work@r1, give-merge-bases@r1, give-change-bases@r1}
   The test exercises Repository across SHA-256 repositories, bare repositories,
   non-repositories, GIT_DIR/GIT_WORK_TREE/GIT_INDEX_FILE/GIT_OBJECT_DIRECTORY/
   GIT_ALTERNATE_OBJECT_DIRECTORIES, replacement refs, dangling and self-naming
   symbolic refs, shallow commits, submodules, EOL conversion, and Base_comparison. *)
let test_repository_integration () =
  Fixture.with_temporary_folder (fun tmp ->
      let plain = Filename.concat tmp "plain" in
      Sys.mkdir plain 0o755;
      let env_plain =
        match
          Environment.make
            ~variables:
              [
                "PATH="
                ^ Option.value (Sys.getenv_opt "PATH") ~default:"/usr/bin:/bin";
                "GIT_CEILING_DIRECTORIES=" ^ tmp;
                "GIT_CONFIG_GLOBAL=/dev/null";
                "GIT_CONFIG_NOSYSTEM=1";
              ]
            ~git:None
        with
        | Ok e -> e
        | Error (Environment.No_git m) -> Alcotest.fail m
      in
      (match
         Repository.with_repository env_plain ~directory:plain (fun _ -> Ok ())
       with
      | Error (Repository.Not_a_repository _) -> ()
      | _ -> Alcotest.fail "expected Not_a_repository for plain dir");
      let bare_dir = Filename.concat tmp "bare.git" in
      let repo_sha256 = Git_fixture.init ~object_format:"sha256" () in
      Git_fixture.import repo_sha256
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"root"
            [ Git_fixture.File ("a.md", "root\n") ];
          Git_fixture.commit ~parents:[ 1 ] ~ref:"refs/heads/topic" ~mark:2
            ~message:"topic"
            [ Git_fixture.File ("b.md", "topic\n") ];
        ];
      Git_fixture.checkout repo_sha256;
      ignore
        (Git_fixture.git repo_sha256
           [ "clone"; "--bare"; Git_fixture.root repo_sha256; bare_dir ]);
      let env256 = env_of_array (Git_fixture.env repo_sha256) in
      unwrap_repo "bare repo"
        (Repository.with_repository env256 ~directory:bare_dir (fun r ->
             Alcotest.(check bool)
               "sha256 bare format" true
               (Repository.object_format r = Object_id.Sha256);
             Alcotest.(check bool)
               "bare working tree error" true
               (Repository.tree r Repository.Tree.Working_tree
               = Error Repository.No_working_tree);
             Alcotest.(check bool)
               "bare uncommitted_work error" true
               (Repository.uncommitted_work r ~excluded:[]
               = Error Repository.No_working_tree);
             Ok ()));
      unwrap_repo "sha256 working repo"
        (Repository.with_repository env256
           ~directory:(Git_fixture.root repo_sha256) (fun r ->
             Alcotest.(check bool)
               "sha256 format" true
               (Repository.object_format r = Object_id.Sha256);
             let main_id =
               Option.get
                 (unwrap_repo "main ref"
                    (Repository.ref_commit r "refs/heads/main"))
             in
             let topic_id =
               Option.get
                 (unwrap_repo "topic ref"
                    (Repository.ref_commit r "refs/heads/topic"))
             in
             Alcotest.(check int)
               "sha256 oid len" 64
               (String.length (Object_id.to_hex main_id));
             Alcotest.(check (list string))
               "topic parents"
               [ Object_id.to_hex main_id ]
               (List.map Object_id.to_hex
                  (unwrap_repo "parents" (Repository.parents r topic_id)));
             let abbrev = String.sub (Object_id.to_hex main_id) 0 12 in
             Alcotest.(check bool)
               "abbreviated provided base is Invalid_base" true
               (unwrap_repo "base abbrev"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:(branch_of "main") ~head:(Some topic_id)
                     ~provided:(Some abbrev))
               = Base_comparison.Invalid_base);
             Alcotest.(check bool)
               "default_branch root commit gives Empty" true
               (unwrap_repo "base root"
                  (Repository.base r Base_comparison.Default_branch
                     ~default_branch:(branch_of "main") ~head:(Some main_id)
                     ~provided:None)
               = Base_comparison.Empty);
             Alcotest.(check bool)
               "default_branch child commit gives first parent" true
               (unwrap_repo "base child"
                  (Repository.base r Base_comparison.Default_branch
                     ~default_branch:(branch_of "main") ~head:(Some topic_id)
                     ~provided:None)
               = Base_comparison.Tree_of main_id);
             let unknown64 = String.make 64 '0' in
             Alcotest.(check bool)
               "unknown valid 64-hex base gives Lacking" true
               (unwrap_repo "base unknown"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:(branch_of "main") ~head:(Some topic_id)
                     ~provided:(Some unknown64))
               = Base_comparison.Lacking);
             Ok ()));
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [ Git_fixture.File ("a.md", "v1\n") ];
          Git_fixture.commit ~parents:[ 1 ] ~ref:"refs/heads/main" ~mark:2
            ~message:"c2"
            [ Git_fixture.File ("a.md", "v2\n") ];
        ];
      Git_fixture.checkout repo;
      let c1 = String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD~1" ]) in
      let c2 = String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD" ]) in
      let blob_oid =
        String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD:a.md" ])
      in
      ignore (Git_fixture.git repo [ "update-ref"; "refs/replace/" ^ c2; c1 ]);
      ignore
        (Git_fixture.git repo
           [ "symbolic-ref"; "refs/heads/dangling"; "refs/heads/nope" ]);
      ignore
        (Git_fixture.git repo
           [ "symbolic-ref"; "refs/heads/selfloop"; "refs/heads/selfloop" ]);
      let env = env_of_array (Git_fixture.env repo) in
      unwrap_repo "replace refs and symrefs"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             let id_c2 = oid_of Object_id.Sha1 c2 in
             let ct =
               unwrap_repo "ct c2"
                 (Repository.tree r (Repository.Tree.Commit id_c2))
             in
             Alcotest.(check (option string))
               "replacement ref ignored" (Some "v2\n")
               (unwrap_repo "c2 content"
                  (Repository.Tree.content ct (path_of "a.md")));
             Alcotest.(check bool)
               "dangling symref gives None" true
               (unwrap_repo "dangling"
                  (Repository.ref_commit r "refs/heads/dangling")
               = None);
             Alcotest.(check bool)
               "self-naming symref gives None" true
               (unwrap_repo "selfloop"
                  (Repository.ref_commit r "refs/heads/selfloop")
               = None);
             Alcotest.(check bool)
               "provided blob oid gives Invalid_base" true
               (unwrap_repo "base blob"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:(branch_of "main") ~head:(Some id_c2)
                     ~provided:(Some blob_oid))
               = Base_comparison.Invalid_base);
             Ok ()));
      Out_channel.with_open_bin
        (Filename.concat (Git_fixture.root repo) ".git/shallow")
        (fun oc -> Out_channel.output_string oc (c2 ^ "\n"));
      unwrap_repo "shallow commit"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             let id_c2 = oid_of Object_id.Sha1 c2 in
             Alcotest.(check (list string))
               "shallow commit has no parents" []
               (List.map Object_id.to_hex
                  (unwrap_repo "shallow parents" (Repository.parents r id_c2)));
             Alcotest.(check bool)
               "shallow root in Default_branch gives Lacking" true
               (unwrap_repo "shallow base"
                  (Repository.base r Base_comparison.Default_branch
                     ~default_branch:(branch_of "main") ~head:(Some id_c2)
                     ~provided:None)
               = Base_comparison.Lacking);
             Ok ()));
      let ext_wt = Filename.concat tmp "ext-wt" in
      let ext_idx = Filename.concat tmp "ext.index" in
      let ext_obj = Filename.concat tmp "ext-obj" in
      Sys.mkdir ext_wt 0o755;
      Sys.mkdir ext_obj 0o755;
      Out_channel.with_open_bin (Filename.concat ext_wt "a.md") (fun oc ->
          Out_channel.output_string oc "v2\n");
      let git_dir = Filename.concat (Git_fixture.root repo) ".git" in
      let orig_obj = Filename.concat git_dir "objects" in
      let orig_idx = Filename.concat git_dir "index" in
      Out_channel.with_open_bin ext_idx (fun oc ->
          Out_channel.output_string oc
            (In_channel.with_open_bin orig_idx In_channel.input_all));
      let env_override =
        match
          Environment.make
            ~variables:
              (Array.to_list (Git_fixture.env repo)
              @ [
                  "GIT_DIR=" ^ git_dir;
                  "GIT_WORK_TREE=" ^ ext_wt;
                  "GIT_INDEX_FILE=" ^ ext_idx;
                  "GIT_OBJECT_DIRECTORY=" ^ ext_obj;
                  "GIT_ALTERNATE_OBJECT_DIRECTORIES=" ^ orig_obj;
                ])
            ~git:None
        with
        | Ok e -> e
        | Error (Environment.No_git m) -> Alcotest.fail m
      in
      unwrap_repo "GIT_* environment overrides"
        (Repository.with_repository env_override ~directory:plain (fun r ->
             let wt =
               unwrap_repo "wt override"
                 (Repository.tree r Repository.Tree.Working_tree)
             in
             Alcotest.(check (option string))
               "reads from GIT_WORK_TREE" (Some "v2\n")
               (unwrap_repo "content"
                  (Repository.Tree.content wt (path_of "a.md")));
             let dirty =
               unwrap_repo "uw override"
                 (Repository.uncommitted_work r ~excluded:[])
             in
             Alcotest.(check bool) "external work tree clean" false dirty;
             Ok ())))

(* @verifies changes#{give-uncommitted-work@r1, give-working-tree-files@r1}
   The test verifies real-git submodule states (clean, dirty, wrong commit,
   uninitialized) and pure-OCaml EOL check-in conversion (eol=crlf, text=auto,
   index .gitattributes fallback, info/attributes) through Repository. *)
let test_repository_submodules_and_eol () =
  Fixture.with_temporary_folder (fun tmp ->
      let sub_parent = Filename.concat tmp "sub-src" in
      Sys.mkdir sub_parent 0o755;
      let sub = Git_fixture.init_in sub_parent in
      Git_fixture.import sub
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"s1"
            [ Git_fixture.File ("s.md", "s1\n") ];
          Git_fixture.commit ~parents:[ 1 ] ~ref:"refs/heads/main" ~mark:2
            ~message:"s2"
            [ Git_fixture.File ("s.md", "s2\n") ];
        ];
      Git_fixture.checkout sub;
      let s1 = String.trim (Git_fixture.git sub [ "rev-parse"; "HEAD~1" ]) in
      let s2 = String.trim (Git_fixture.git sub [ "rev-parse"; "HEAD" ]) in
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"root"
            [
              Git_fixture.File (".gitattributes", "*.bat eol=crlf\n");
              Git_fixture.File ("run.bat", "echo hi\n");
              Git_fixture.Submodule ("sub", s2);
            ];
        ];
      Git_fixture.checkout repo;
      Git_fixture.write repo "run.bat" "echo hi\r\n";
      let env = env_of_array (Git_fixture.env repo) in
      let check_uw msg expected =
        unwrap_repo msg
          (Repository.with_repository env ~directory:(Git_fixture.root repo)
             (fun r ->
               let got =
                 unwrap_repo msg (Repository.uncommitted_work r ~excluded:[])
               in
               Alcotest.(check bool) msg expected got;
               Ok ()))
      in
      check_uw "uninitialized submodule + eol=crlf file is clean" false;
      Git_fixture.remove repo ".gitattributes";
      ignore
        (Git_fixture.git repo
           [ "update-index"; "--skip-worktree"; ".gitattributes" ]);
      check_uw "missing .gitattributes falls back to index .gitattributes" false;
      ignore
        (Git_fixture.git repo
           [ "update-index"; "--no-skip-worktree"; ".gitattributes" ]);
      Git_fixture.checkout repo;
      Git_fixture.write repo "run.bat" "echo hi\r\n";
      let sub_dest = Filename.concat (Git_fixture.root repo) "sub" in
      Git_fixture.remove repo "sub";
      ignore (Git_fixture.git sub [ "clone"; Git_fixture.root sub; sub_dest ]);
      check_uw "clean initialized submodule at s2" false;
      Out_channel.with_open_bin (Filename.concat sub_dest "untracked.txt")
        (fun oc -> Out_channel.output_string oc "dirty");
      check_uw "dirty submodule makes parent dirty" true;
      Sys.remove (Filename.concat sub_dest "untracked.txt");
      check_uw "cleaned submodule is clean again" false;
      ignore (Git_fixture.git sub [ "-C"; sub_dest; "checkout"; s1 ]);
      check_uw "submodule at wrong commit s1 makes parent dirty" true)

let gitignore_pattern_of_path path =
  let valid_utf8 = String.is_valid_utf_8 path in
  let buf = Buffer.create (String.length path + 4) in
  Buffer.add_char buf '/';
  String.iter
    (fun c ->
      if (not valid_utf8) && Char.code c >= 0x80 then Buffer.add_char buf '?'
      else
        match c with
        | '\\' | '*' | '?' | '[' | ']' ->
            Buffer.add_char buf '\\';
            Buffer.add_char buf c
        | _ -> Buffer.add_char buf c)
    path;
  Buffer.contents buf

let give_working_tree_files_real
    (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let tracked = string_list (Set_vectors.member "tracked" vector.input) in
  let ignored = string_list (Set_vectors.member "ignored" vector.input) in
  let dir_tree = Set_vectors.member "directory-tree" vector.input in
  Fixture.with_temporary_folder (fun tmp ->
      let git_dir = Filename.concat tmp "ext.git" in
      let work_dir = Filename.concat tmp "wt" in
      Sys.mkdir work_dir 0o755;
      let helper = Git_fixture.init_in tmp in
      ignore (Git_fixture.git helper [ "init"; "--bare"; git_dir ]);
      ignore
        (Git_fixture.git helper
           [ "--git-dir=" ^ git_dir; "config"; "core.bare"; "false" ]);
      let root_entries =
        Set_vectors.elements (Set_vectors.member "entries" dir_tree)
      in
      let root_git_kind =
        List.find_map
          (fun item ->
            let name = byte_payload (Set_vectors.member "name" item) in
            if String.equal name ".git" then
              Some
                (Text.encode
                   (Set_vectors.to_text
                      (Set_vectors.member "type"
                         (Set_vectors.member "file" item))))
            else None)
          root_entries
      in
      let effective_git_dir =
        match root_git_kind with
        | Some "directory" ->
            ignore (Git_fixture.git helper [ "init"; work_dir ]);
            Filename.concat work_dir ".git"
        | Some "regular file" ->
            Out_channel.with_open_bin (Filename.concat work_dir ".git")
              (fun oc -> Printf.fprintf oc "gitdir: %s\n" git_dir);
            git_dir
        | _ -> git_dir
      in
      let rec populate ~at_root dir v =
        List.iter
          (fun item ->
            let name = byte_payload (Set_vectors.member "name" item) in
            if at_root && String.equal name ".git" then ()
            else
              let file_json = Set_vectors.member "file" item in
              let path = Filename.concat dir name in
              match
                Text.encode
                  (Set_vectors.to_text (Set_vectors.member "type" file_json))
              with
              | "directory" ->
                  Sys.mkdir path 0o755;
                  populate ~at_root:false path file_json
              | "regular file" ->
                  let content =
                    byte_payload (Set_vectors.member "content" file_json)
                  in
                  Out_channel.with_open_bin path (fun oc ->
                      Out_channel.output_string oc content)
              | "symbolic link" ->
                  let target =
                    byte_payload (Set_vectors.member "reference" file_json)
                  in
                  Unix.symlink target path
              | "FIFO special file" -> Unix.mkfifo path 0o644
              | other -> Alcotest.failf "unknown file type %S" other)
          (Set_vectors.elements (Set_vectors.member "entries" v))
      in
      populate ~at_root:true work_dir dir_tree;
      let info_dir = Filename.concat effective_git_dir "info" in
      if not (Sys.file_exists info_dir) then Sys.mkdir info_dir 0o755;
      if ignored <> [] then
        Out_channel.with_open_bin (Filename.concat info_dir "exclude")
          (fun oc ->
            List.iter
              (fun p -> Printf.fprintf oc "%s\n" (gitignore_pattern_of_path p))
              ignored);
      let empty_blob =
        String.trim
          (Git_fixture.git_input helper
             [
               "--git-dir=" ^ effective_git_dir; "hash-object"; "-w"; "--stdin";
             ]
             "")
      in
      List.iter
        (fun p ->
          let is_sub =
            let full = Filename.concat work_dir p in
            Sys.file_exists full && Sys.is_directory full
            && Sys.file_exists (Filename.concat full ".git")
          in
          let mode = if is_sub then "160000" else "100644" in
          let oid = if is_sub then String.make 40 '1' else empty_blob in
          ignore
            (Git_fixture.git helper
               [
                 "--git-dir=" ^ effective_git_dir;
                 "--work-tree=" ^ work_dir;
                 "update-index";
                 "--add";
                 "--cacheinfo";
                 Printf.sprintf "%s,%s,%s" mode oid p;
               ]))
        tracked;
      let extra_vars =
        match root_git_kind with
        | None ->
            [ "GIT_DIR=" ^ effective_git_dir; "GIT_WORK_TREE=" ^ work_dir ]
        | Some _ -> []
      in
      let env =
        match
          Environment.make
            ~variables:(Array.to_list (Git_fixture.env helper) @ extra_vars)
            ~git:None
        with
        | Ok e -> e
        | Error (Environment.No_git m) -> Alcotest.fail m
      in
      let paths =
        unwrap_repo "real wt vector"
          (Repository.with_repository env ~directory:work_dir (fun r ->
               let wt =
                 unwrap_repo "wt"
                   (Repository.tree r Repository.Tree.Working_tree)
               in
               Ok (Repository.Tree.paths wt)))
      in
      let values =
        Set_vectors.object_
          [
            ( "paths",
              Json.array
                (List.map (fun p -> Json.string (Path.to_text p)) paths) );
          ]
      in
      { Set_vectors.result = None; values })

(* @verifies changes#{working-tree-file-vector@r1, give-working-tree-files@r1}
   The test materializes each working-tree-files vector whose host filesystem
   needs hold into a real git repository on disk and verifies Repository.tree
   Working_tree against the vector. *)
let group_working_tree_files_real =
  Set_vectors.group changes_set ~name:"working-tree-files"
    ~form:"#working-tree-file-vector@r1" ~needs:host_needs_wt
    ~skipped:(skipped_for ~group:"working-tree-files" ~needs:host_needs_wt)
    give_working_tree_files_real

let give_ignore_files_real (vector : Sinter_test_vectors.Test_vector_set.vector)
    =
  let gitignore =
    Text.encode
      (Set_vectors.to_text (Set_vectors.member "gitignore" vector.input))
  in
  let names = string_list (Set_vectors.member "names" vector.input) in
  let repo = Git_fixture.init () in
  Git_fixture.write repo ".gitignore" gitignore;
  List.iter (fun n -> Git_fixture.write repo n "") names;
  let env = env_of_array (Git_fixture.env repo) in
  let paths =
    unwrap_repo "real ignore vector"
      (Repository.with_repository env ~directory:(Git_fixture.root repo)
         (fun r ->
           let wt =
             unwrap_repo "wt" (Repository.tree r Repository.Tree.Working_tree)
           in
           Ok (Repository.Tree.paths wt)))
  in
  let values =
    Set_vectors.object_
      [
        ( "paths",
          Json.array (List.map (fun p -> Json.string (Path.to_text p)) paths) );
      ]
  in
  { Set_vectors.result = None; values }

(* @verifies changes#{ignore-file-vector@r1, give-working-tree-files@r1}
   The test materializes each ignore-files vector into a real git repository on
   disk and checks Repository.tree Working_tree against the vector. *)
let group_ignore_files_real =
  Set_vectors.group changes_set ~name:"ignore-files"
    ~form:"#ignore-file-vector@r1" give_ignore_files_real

let test_edge_cases_pure () =
  let s_settings =
    Settings.of_entries
      [ ("filter.MyFilt.clean", Some "cmd"); ("core.ignoreCase", Some "true") ]
  in
  let attrs =
    Checkin.attributes_of_content ~base:""
      "*.t text=bogus eol=lf\n\
       *.au text=auto eol=lf\n\
       *.ov text -text !text eol=lf\n\
       [attr]m1 text\n\
       [attr]m2 m1\n\
       *.m2 m2\n\
       [attr]cyc1 cyc2\n\
       [attr]cyc2 cyc1\n\
       *.cyc cyc1\n\
       \"\\141.oct\" text\n\
       *.bf filter\n\
       *.sf filter=MyFilt\n\
       *.lf filter=myfilt\n"
  in
  let conv p c =
    Result.get_ok
      (Checkin.convert s_settings attrs ~path:p
         ~index_has_cr:(fun () -> Ok false)
         c)
  in
  Alcotest.(check bool)
    "text=bogus counts as unspecified, eol=lf converts" true
    (conv "x.t" "a\r\n" = Checkin.Converted "a\n");
  Alcotest.(check bool)
    "text=auto eol=lf still treats NUL as binary" true
    (conv "x.au" "a\x00\r\n" = Checkin.Converted "a\x00\r\n");
  Alcotest.(check bool)
    "same-line text -text !text leaves unspecified so eol=lf wins" true
    (conv "x.ov" "a\r\n" = Checkin.Converted "a\n");
  Alcotest.(check bool)
    "nested macro applies" true
    (conv "x.m2" "a\r\n" = Checkin.Converted "a\n");
  Alcotest.(check bool)
    "cyclic macro terminates" true
    (conv "x.cyc" "a\r\n" = Checkin.Converted "a\r\n");
  Alcotest.(check bool)
    "octal quoted pattern matches with ignoreCase" true
    (conv "A.OCT" "a\r\n" = Checkin.Converted "a\n");
  Alcotest.(check bool)
    "boolean filter without value does not trigger Clean_filter" true
    (conv "x.bf" "a\r\n" = Checkin.Converted "a\r\n");
  Alcotest.(check bool)
    "case-sensitive filter driver matches MyFilt" true
    (conv "x.sf" "a\r\n" = Checkin.Clean_filter);
  Alcotest.(check bool)
    "case-sensitive filter driver does not match myfilt" true
    (conv "x.lf" "a\r\n" = Checkin.Converted "a\r\n");
  let check_wm pat p expected =
    Alcotest.(check bool)
      (Printf.sprintf "wm %S on %S" pat p)
      expected
      (Wildmatch.matches (Wildmatch.compile pat) p)
  in
  check_wm "[]]" "]" true;
  check_wm "[!]]" "]" false;
  check_wm "[!]]" "a" true;
  check_wm "[-]" "-" true;
  check_wm "[a-z-]" "-" true;
  check_wm "[a\\-z]" "b" false;
  check_wm "[a\\-z]" "-" true;
  check_wm "[z-a]" "m" false;
  check_wm "a/**/" "a/" true;
  check_wm "a/**/" "a/b/" true;
  check_wm "a/**/" "a/b" false;
  check_wm "**/a/**" "a/x" true;
  check_wm "**/a/**" "x/a/y/z" true;
  check_wm "[!a]" "\xff" true;
  check_wm "[\x80-\xff]" "\x90" true;
  let ign s =
    match Ignore.of_content ~base:"" s with
    | Some src -> Ignore.push (Ignore.empty ~case_fold:false) src
    | None -> Alcotest.failf "expected valid ignore %S" s
  in
  let m = ign "foo\\   \n!\n/\n!/\na/b/\nend\\" in
  Alcotest.(check bool)
    "escaped space followed by unescaped spaces" true
    (Ignore.ignored m "foo " ~is_directory:false);
  Alcotest.(check bool)
    "a/b/ matches dir a/b" true
    (Ignore.ignored m "a/b" ~is_directory:true);
  Alcotest.(check bool)
    "a/b/ does not match file a/b" false
    (Ignore.ignored m "a/b" ~is_directory:false);
  Alcotest.(check bool)
    "a/b/ does not match nested x/a/b" false
    (Ignore.ignored m "x/a/b" ~is_directory:true);
  Alcotest.(check bool)
    "trailing unescaped backslash matches nothing" false
    (Ignore.ignored m "end\\" ~is_directory:false);
  let main = branch_of "main" in
  Alcotest.(check bool)
    "empty remote gives No_upstream" true
    (Upstream.of_settings
       (Settings.of_entries
          [
            ("branch.main.remote", Some "");
            ("branch.main.merge", Some "refs/heads/main");
          ])
       main
    = Upstream.No_upstream);
  Alcotest.(check bool)
    "empty fetch refspec gives No_upstream" true
    (Upstream.of_settings
       (Settings.of_entries
          [
            ("branch.main.remote", Some "up");
            ("branch.main.merge", Some "refs/heads/main");
            ("remote.up.fetch", Some "");
          ])
       main
    = Upstream.No_upstream);
  Alcotest.(check bool)
    "empty src refspec :dst gives No_upstream" true
    (Upstream.of_settings
       (Settings.of_entries
          [
            ("branch.main.remote", Some "up");
            ("branch.main.merge", Some "refs/heads/main");
            ("remote.up.fetch", Some ":refs/remotes/up/main");
          ])
       main
    = Upstream.No_upstream);
  Fixture.with_temporary_folder (fun tmp ->
      let d1 = Filename.concat tmp "d1" in
      let d2 = Filename.concat tmp "d2" in
      let d3 = Filename.concat tmp "d3" in
      Sys.mkdir d1 0o755;
      Sys.mkdir d2 0o755;
      Sys.mkdir d3 0o755;
      Sys.mkdir (Filename.concat d1 "git") 0o755;
      Out_channel.with_open_bin (Filename.concat d2 "git") (fun oc ->
          Out_channel.output_string oc "#!/bin/sh\n");
      Unix.chmod (Filename.concat d2 "git") 0o644;
      let real_git = Filename.concat d3 "git" in
      write_exec real_git "#!/bin/sh\nexit 0\n";
      let path_val = Printf.sprintf "relative:%s:%s:%s" d1 d2 d3 in
      match Environment.make ~variables:[ "PATH=" ^ path_val ] ~git:None with
      | Ok env ->
          Alcotest.(check string)
            "skips dir and non-exec to find git" real_git (Environment.git env)
      | Error (Environment.No_git m) -> Alcotest.fail m)

let prop_settings_oracle =
  let normalize_key key =
    match String.index_opt key '.' with
    | None -> String.lowercase_ascii key
    | Some first ->
        let last = String.rindex key '.' in
        if first = last then String.lowercase_ascii key
        else
          String.lowercase_ascii (String.sub key 0 first)
          ^ String.sub key first (last - first)
          ^ String.lowercase_ascii
              (String.sub key last (String.length key - last))
  in
  let seg = Gen.oneof_list [ "core"; "Core"; "CORE"; "remote"; "Remote" ] in
  let sub = Gen.oneof_list [ "up"; "Up"; "a.b"; "A.b" ] in
  let var = Gen.oneof_list [ "url"; "URL"; "fetch"; "AutoCRLF" ] in
  let key_gen =
    Gen.oneof
      [
        Gen.map2 (fun s v -> s ^ "." ^ v) seg var;
        Gen.map3 (fun s u v -> s ^ "." ^ u ^ "." ^ v) seg sub var;
      ]
  in
  let val_gen = Gen.option (Gen.oneof_list [ "a"; "b"; "true"; "false"; "" ]) in
  let gen =
    Gen.pair
      (Gen.list_size (Gen.int_bound 12) (Gen.pair key_gen val_gen))
      key_gen
  in
  property ~name:"Settings values and last match case-rule oracle"
    ~print:(fun (_, k) -> k)
    gen
    (fun (entries, query) ->
      let s = Settings.of_entries entries in
      let qn = normalize_key query in
      let matching =
        List.filter_map
          (fun (k, v) ->
            if String.equal (normalize_key k) qn then Some v else None)
          entries
      in
      let want_values = List.filter_map Fun.id matching in
      let want_last = match List.rev matching with [] -> None | v :: _ -> v in
      Settings.values s query = want_values && Settings.last s query = want_last)

let first_of_each_name entries =
  List.rev
    (List.fold_left
       (fun kept (entry : (string, unit) Working_tree.entry) ->
         if
           List.exists
             (fun (other : (string, unit) Working_tree.entry) ->
               other.name = entry.name)
             kept
         then kept
         else entry :: kept)
       [] entries)

let prop_working_tree_files_find_agrees_with_paths =
  let name_gen =
    Gen.oneof_list
      [ "a.md"; "b.md"; ".git"; ".jj"; "sub"; "café.md"; "\xffbad" ]
  in
  let node_gen =
    Gen.fix
      (fun self depth ->
        let leaf =
          Gen.oneof
            [
              Gen.map
                (fun c ->
                  Working_tree.Regular_file
                    { executable = false; content = (fun () -> Ok c) })
                (Gen.oneof_list [ "c1"; "c2" ]);
              Gen.return (Working_tree.Symbolic_link (fun () -> Ok "target"));
              Gen.return Working_tree.Other_kind;
            ]
        in
        if depth <= 0 then leaf
        else
          Gen.oneof_weighted
            [
              (2, leaf);
              ( 3,
                Gen.map
                  (fun raw_entries ->
                    let dedup = first_of_each_name raw_entries in
                    Working_tree.Directory (fun () -> Ok dedup))
                  (Gen.list_size (Gen.int_bound 4)
                     (Gen.map3
                        (fun name ignored node ->
                          { Working_tree.name; ignored; node })
                        name_gen Gen.bool
                        (self (depth - 1)))) );
            ])
      2
  in
  let gen =
    Gen.pair
      (Gen.map
         (fun entries ->
           let dedup = first_of_each_name entries in
           Working_tree.Directory (fun () -> Ok dedup))
         (Gen.list_size (Gen.int_bound 5)
            (Gen.map3
               (fun name ignored node -> { Working_tree.name; ignored; node })
               name_gen Gen.bool node_gen)))
      (Gen.list_size (Gen.int_bound 4)
         (Gen.oneof_list
            [
              "a.md"; "b.md"; "sub/a.md"; "sub/b.md"; ".jj/a.md"; "sub/.jj/a.md";
            ]))
  in
  property
    ~name:"Working_tree_files.paths and find agree on every candidate path"
    ~print:(fun (_, tracked) -> String.concat "," tracked)
    gen
    (fun (root, tracked) ->
      let paths = Result.get_ok (Working_tree_files.paths ~root ~tracked) in
      let rec strictly_sorted = function
        | [] | [ _ ] -> true
        | a :: (b :: _ as rest) -> Path.compare a b < 0 && strictly_sorted rest
      in
      let probes =
        List.map path_of
          [
            "a.md";
            "b.md";
            "sub/a.md";
            "sub/b.md";
            ".jj/a.md";
            "sub/.jj/a.md";
            "café.md";
          ]
      in
      strictly_sorted paths
      && List.for_all
           (fun p ->
             Option.is_some
               (Result.get_ok (Working_tree_files.find ~root ~tracked p)))
           paths
      && List.for_all
           (fun p ->
             let in_paths = List.exists (Path.equal p) paths in
             let found =
               Option.is_some
                 (Result.get_ok (Working_tree_files.find ~root ~tracked p))
             in
             in_paths = found)
           probes)

(* @verifies changes#{give-ref-commits@r1, give-head-commits@r1, give-default-branch-commits@r1, give-commit-files@r1, give-working-tree-files@r1, give-uncommitted-work@r1, give-merge-bases@r1, give-change-bases@r1, run-no-configured-programs@r1}
   The test verifies unborn HEAD, annotated and lightweight tags, packed refs,
   nested gitignore, symlinked info/exclude and core.excludesFile, ignoreCase,
   core.fileMode=false, conflict stages, skip-worktree, assume-unchanged,
   tracked symlinks, colocated .jj, info/attributes, core.attributesFile,
   worktreeConfig clean-filter refusal, missing commit and tree objects, and
   criss-cross merge bases on real git repositories. *)
let test_repository_rich_scenarios () =
  Fixture.with_temporary_folder (fun tmp ->
      let unborn = Git_fixture.init () in
      let env_unborn = env_of_array (Git_fixture.env unborn) in
      unwrap_repo "unborn empty"
        (Repository.with_repository env_unborn
           ~directory:(Git_fixture.root unborn) (fun r ->
             Alcotest.(check bool)
               "unborn head is None" true
               (unwrap_repo "head" (Repository.head_commit r) = None);
             Alcotest.(check bool)
               "unborn branch_change base is Lacking" true
               (unwrap_repo "bc base"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:(branch_of "main") ~head:None
                     ~provided:None)
               = Base_comparison.Lacking);
             Alcotest.(check bool)
               "unborn default_branch base is Lacking" true
               (unwrap_repo "db base"
                  (Repository.base r Base_comparison.Default_branch
                     ~default_branch:(branch_of "main") ~head:None
                     ~provided:None)
               = Base_comparison.Lacking);
             Alcotest.(check bool)
               "unborn empty has no uncommitted work" false
               (unwrap_repo "uw" (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      Git_fixture.write unborn ".gitignore" "*.ign\n";
      Git_fixture.write unborn "skip.ign" "x";
      Git_fixture.write unborn ".jj/repo/store" "jj";
      Git_fixture.write unborn "x/.jj/keep.md" "keep";
      unwrap_repo "unborn with untracked and .jj"
        (Repository.with_repository env_unborn
           ~directory:(Git_fixture.root unborn) (fun r ->
             let wt =
               unwrap_repo "wt" (Repository.tree r Repository.Tree.Working_tree)
             in
             Alcotest.(check (list string))
               "excludes root .jj and ignored, keeps x/.jj/keep.md"
               [ ".gitignore"; "x/.jj/keep.md" ]
               (List.map
                  (fun p -> Text.encode (Path.to_text p))
                  (Repository.Tree.paths wt));
             Alcotest.(check bool)
               "unborn with untracked is dirty" true
               (unwrap_repo "uw" (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      let repo = Git_fixture.init () in
      Git_fixture.import repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"a"
            [
              Git_fixture.File ("a.md", "a\n");
              Git_fixture.File ("sub/c.md", "c\n");
              Git_fixture.Link ("lnk", "a.md");
            ];
          Git_fixture.commit ~parents:[ 1 ] ~ref:"refs/heads/b1" ~mark:2
            ~message:"b"
            [ Git_fixture.File ("b.md", "b\n") ];
          Git_fixture.commit ~parents:[ 1 ] ~ref:"refs/heads/c1" ~mark:3
            ~message:"c"
            [ Git_fixture.File ("c.md", "c\n") ];
          Git_fixture.commit ~parents:[ 2; 3 ] ~ref:"refs/heads/m1" ~mark:4
            ~message:"m1"
            [ Git_fixture.File ("m1.md", "m1\n") ];
          Git_fixture.commit ~parents:[ 3; 2 ] ~ref:"refs/heads/m2" ~mark:5
            ~message:"m2"
            [ Git_fixture.File ("m2.md", "m2\n") ];
        ];
      Git_fixture.checkout repo;
      ignore (Git_fixture.git repo [ "tag"; "light-v0"; "refs/heads/main" ]);
      ignore
        (Git_fixture.git repo
           [ "tag"; "-a"; "annot-v1"; "-m"; "annotated"; "refs/heads/main" ]);
      ignore (Git_fixture.git repo [ "pack-refs"; "--all" ]);
      let annot_oid =
        String.trim (Git_fixture.git repo [ "rev-parse"; "refs/tags/annot-v1" ])
      in
      let main_oid =
        String.trim (Git_fixture.git repo [ "rev-parse"; "refs/heads/main" ])
      in
      let m1_oid =
        String.trim (Git_fixture.git repo [ "rev-parse"; "refs/heads/m1" ])
      in
      let m2_oid =
        String.trim (Git_fixture.git repo [ "rev-parse"; "refs/heads/m2" ])
      in
      let b1_oid =
        String.trim (Git_fixture.git repo [ "rev-parse"; "refs/heads/b1" ])
      in
      let c1_oid =
        String.trim (Git_fixture.git repo [ "rev-parse"; "refs/heads/c1" ])
      in
      let env = env_of_array (Git_fixture.env repo) in
      unwrap_repo "tags, packed refs, criss-cross merge bases, missing commit"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             Alcotest.(check (option string))
               "lightweight packed tag resolves" (Some main_oid)
               (Option.map Object_id.to_hex
                  (unwrap_repo "light tag"
                     (Repository.ref_commit r "refs/tags/light-v0")));
             Alcotest.(check bool)
               "annotated tag gives None" true
               (unwrap_repo "annot tag"
                  (Repository.ref_commit r "refs/tags/annot-v1")
               = None);
             Alcotest.(check bool)
               "provided annotated tag oid gives Invalid_base" true
               (unwrap_repo "base annot tag"
                  (Repository.base r Base_comparison.Branch_change
                     ~default_branch:(branch_of "main")
                     ~head:(Some (oid_of Object_id.Sha1 main_oid))
                     ~provided:(Some annot_oid))
               = Base_comparison.Invalid_base);
             let mbs =
               unwrap_repo "criss-cross mbs"
                 (Repository.merge_bases r
                    (oid_of Object_id.Sha1 m1_oid)
                    (oid_of Object_id.Sha1 m2_oid))
               |> List.map Object_id.to_hex
             in
             Alcotest.(check (list string))
               "criss-cross has 2 merge bases sorted"
               (List.sort String.compare [ b1_oid; c1_oid ])
               mbs;
             Alcotest.(check bool)
               "criss-cross change_base is None" true
               (unwrap_repo "criss-cross cb"
                  (Repository.change_base r (branch_of "m2")
                     (oid_of Object_id.Sha1 m1_oid))
               = None);
             let missing_oid = oid_of Object_id.Sha1 (String.make 40 'e') in
             Alcotest.(check bool)
               "parents of missing commit gives Missing_object" true
               (Repository.parents r missing_oid
               = Error (Repository.Missing_object missing_oid));
             Alcotest.(check bool)
               "tree of missing commit gives Missing_object" true
               (match
                  Repository.tree r (Repository.Tree.Commit missing_oid)
                with
               | Error (Repository.Missing_object id) ->
                   Object_id.equal id missing_oid
               | _ -> false);
             Ok ()));
      let target_exclude = Filename.concat tmp "target.exclude" in
      let link_exclude = Filename.concat tmp "link.exclude" in
      let target_info_exclude = Filename.concat tmp "target.info.exclude" in
      Out_channel.with_open_bin target_exclude (fun oc ->
          Out_channel.output_string oc "*.globign\n");
      Out_channel.with_open_bin target_info_exclude (fun oc ->
          Out_channel.output_string oc "*.infoign\n");
      Unix.symlink target_exclude link_exclude;
      let info_dir = Filename.concat (Git_fixture.root repo) ".git/info" in
      if not (Sys.file_exists info_dir) then Sys.mkdir info_dir 0o755;
      let info_ex_path = Filename.concat info_dir "exclude" in
      if Sys.file_exists info_ex_path then Sys.remove info_ex_path;
      Unix.symlink target_info_exclude info_ex_path;
      Git_fixture.append_config repo
        (Printf.sprintf
           "[core]\n\
            \texcludesFile = %s\n\
            \tignoreCase = true\n\
            \tfileMode = false\n"
           link_exclude);
      Git_fixture.write repo "x.GLOBIGN" "ignored by symlinked excludesFile";
      Git_fixture.write repo "y.INFOIGN" "ignored by symlinked info/exclude";
      Git_fixture.make_executable repo "a.md";
      unwrap_repo "symlinked excludes + ignoreCase + fileMode=false"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             Alcotest.(check bool)
               "clean despite exec bit and ignored files" false
               (unwrap_repo "uw" (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      ignore
        (Git_fixture.git repo [ "update-index"; "--skip-worktree"; "a.md" ]);
      Git_fixture.remove repo "a.md";
      ignore
        (Git_fixture.git repo
           [ "update-index"; "--assume-unchanged"; "sub/c.md" ]);
      Git_fixture.write repo "sub/c.md" "modified assume-unchanged\n";
      unwrap_repo "skip-worktree and assume-unchanged"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             Alcotest.(check bool)
               "clean with skip-worktree and assume-unchanged" false
               (unwrap_repo "uw" (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      Git_fixture.remove repo "lnk";
      Git_fixture.symlink repo ~target:"sub/c.md" "lnk";
      unwrap_repo "changed tracked symlink target"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             Alcotest.(check bool)
               "changed symlink target is dirty" true
               (unwrap_repo "uw" (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      Git_fixture.remove repo "lnk";
      Git_fixture.symlink repo ~target:"a.md" "lnk";
      let blob_a =
        String.trim (Git_fixture.git repo [ "rev-parse"; "HEAD:a.md" ])
      in
      ignore
        (Git_fixture.git_input repo
           [ "update-index"; "--index-info" ]
           (Printf.sprintf
              "100644 %s 1\tconflict.md\n100644 %s 2\tconflict.md\n" blob_a
              blob_a));
      unwrap_repo "unmerged conflict stage"
        (Repository.with_repository env ~directory:(Git_fixture.root repo)
           (fun r ->
             Alcotest.(check bool)
               "unmerged stage 1/2 is dirty" true
               (unwrap_repo "uw" (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      let wt_cfg_repo = Git_fixture.init () in
      let marker = Filename.concat tmp "wtcfg.marker" in
      let script = Filename.concat tmp "wtcfg.sh" in
      write_exec script (marker_script marker);
      Git_fixture.import wt_cfg_repo
        [
          Git_fixture.commit ~ref:"refs/heads/main" ~mark:1 ~message:"c1"
            [
              Git_fixture.File (".gitattributes", "*.wt filter=wtfilt\n");
              Git_fixture.File ("x.wt", "CLEAN\n");
            ];
        ];
      Git_fixture.checkout wt_cfg_repo;
      Git_fixture.write wt_cfg_repo "x.wt" "dirty\n";
      Git_fixture.append_config wt_cfg_repo
        "[core]\n\
         \trepositoryformatversion = 1\n\
         [extensions]\n\
         \tworktreeConfig = true\n";
      Out_channel.with_open_bin
        (Filename.concat (Git_fixture.root wt_cfg_repo) ".git/config.worktree")
        (fun oc ->
          Printf.fprintf oc "[filter \"wtfilt\"]\n\tclean = %s\n" script);
      let env_wt = env_of_array (Git_fixture.env wt_cfg_repo) in
      unwrap_repo "worktreeConfig clean filter refused"
        (Repository.with_repository env_wt
           ~directory:(Git_fixture.root wt_cfg_repo) (fun r ->
             Alcotest.(check bool)
               "worktreeConfig clean filter counts as clean" false
               (unwrap_repo "uw" (Repository.uncommitted_work r ~excluded:[]));
             Ok ()));
      Alcotest.(check bool)
        "worktreeConfig filter script never ran" false (Sys.file_exists marker);
      let miss_tree_repo = Git_fixture.init () in
      Git_fixture.write miss_tree_repo "d/f.txt" "hello\n";
      ignore (Git_fixture.git miss_tree_repo [ "add"; "d/f.txt" ]);
      ignore (Git_fixture.git miss_tree_repo [ "commit"; "-m"; "loose" ]);
      let c_oid =
        String.trim (Git_fixture.git miss_tree_repo [ "rev-parse"; "HEAD" ])
      in
      let sub_tree_oid =
        String.trim (Git_fixture.git miss_tree_repo [ "rev-parse"; "HEAD:d" ])
      in
      let loose_path =
        Filename.concat
          (Git_fixture.root miss_tree_repo)
          (Printf.sprintf ".git/objects/%s/%s"
             (String.sub sub_tree_oid 0 2)
             (String.sub sub_tree_oid 2 38))
      in
      Sys.remove loose_path;
      let env_mt = env_of_array (Git_fixture.env miss_tree_repo) in
      unwrap_repo "missing subtree object"
        (Repository.with_repository env_mt
           ~directory:(Git_fixture.root miss_tree_repo) (fun r ->
             let id_c = oid_of Object_id.Sha1 c_oid in
             let id_st = oid_of Object_id.Sha1 sub_tree_oid in
             Alcotest.(check bool)
               "missing subtree returns Missing_object" true
               (match Repository.tree r (Repository.Tree.Commit id_c) with
               | Error (Repository.Missing_object got) ->
                   Object_id.equal got id_st
               | _ -> false);
             Ok ())))

let give_uncommitted_work_real
    (vector : Sinter_test_vectors.Test_vector_set.vector) =
  Fixture.with_temporary_folder (fun tmp ->
      let repo_dir = Filename.concat tmp "main-repo" in
      Sys.mkdir repo_dir 0o755;
      let repo = Git_fixture.init_in repo_dir in
      let sub_commits = ref Names.empty in
      let sub_src_dir = Filename.concat tmp "sub-src" in
      Sys.mkdir sub_src_dir 0o755;
      let sub_src = Git_fixture.init_in sub_src_dir in
      let ensure_sub_commit tag =
        match Names.find_opt tag !sub_commits with
        | Some oid -> oid
        | None ->
            Git_fixture.write sub_src "tag.txt" tag;
            ignore (Git_fixture.git sub_src [ "add"; "tag.txt" ]);
            ignore (Git_fixture.git sub_src [ "commit"; "-m"; tag ]);
            let oid =
              String.trim (Git_fixture.git sub_src [ "rev-parse"; "HEAD" ])
            in
            sub_commits := Names.add tag oid !sub_commits;
            oid
      in
      let hash_blob content =
        String.trim
          (Git_fixture.git_input repo
             [ "hash-object"; "-w"; "--stdin" ]
             content)
      in
      let rec ensure_parent_dir p =
        let dir = Filename.dirname p in
        if dir <> p && dir <> "" && not (Sys.file_exists dir) then (
          ensure_parent_dir dir;
          Sys.mkdir dir 0o755)
      in
      let index_line_of item stage =
        let path = byte_payload (Set_vectors.member "path" item) in
        let mode =
          Text.encode (Set_vectors.to_text (Set_vectors.member "mode" item))
        in
        let norm_mode = if String.equal mode "100664" then "100644" else mode in
        let oid =
          match mode with
          | "100644" | "100664" | "100755" ->
              hash_blob (byte_payload (Set_vectors.member "content" item))
          | "120000" ->
              hash_blob (byte_payload (Set_vectors.member "target" item))
          | "160000" ->
              ensure_sub_commit
                (Text.encode
                   (Set_vectors.to_text (Set_vectors.member "commit" item)))
          | other -> Alcotest.failf "unknown mode %S" other
        in
        Printf.sprintf "%s %s %d\t%s\n" norm_mode oid stage path
      in
      (match Set_vectors.member_opt "head" vector.input with
      | None -> ()
      | Some head_arr ->
          let lines =
            List.map
              (fun it -> index_line_of it 0)
              (Set_vectors.elements head_arr)
          in
          if lines <> [] then
            ignore
              (Git_fixture.git_input repo
                 [ "update-index"; "--index-info" ]
                 (String.concat "" lines));
          let tree_oid = String.trim (Git_fixture.git repo [ "write-tree" ]) in
          let commit_oid =
            String.trim
              (Git_fixture.git_input repo [ "commit-tree"; tree_oid ] "head\n")
          in
          ignore
            (Git_fixture.git repo
               [ "update-ref"; "refs/heads/main"; commit_oid ]);
          ignore (Git_fixture.git repo [ "read-tree"; "--empty" ]));
      let idx_items =
        Set_vectors.elements (Set_vectors.member "index" vector.input)
      in
      let idx_lines =
        List.map
          (fun it ->
            let stage =
              match Set_vectors.member_opt "stage" it with
              | None -> 0
              | Some s -> Set_vectors.to_int s
            in
            index_line_of it stage)
          idx_items
      in
      if idx_lines <> [] then
        ignore
          (Git_fixture.git_input repo
             [ "update-index"; "--index-info" ]
             (String.concat "" idx_lines));
      List.iter
        (fun it ->
          let path = byte_payload (Set_vectors.member "path" it) in
          if member_bool_default "skip-worktree" false it then
            ignore
              (Git_fixture.git repo [ "update-index"; "--skip-worktree"; path ]);
          if member_bool_default "assume-unchanged" false it then
            ignore
              (Git_fixture.git repo
                 [ "update-index"; "--assume-unchanged"; path ]))
        idx_items;
      let file_mode = member_bool_default "file-mode" true vector.input in
      Git_fixture.append_config repo
        (Printf.sprintf "[core]\n\tfileMode = %b\n" file_mode);
      (match Set_vectors.member_opt "ignored" vector.input with
      | None -> ()
      | Some ign_arr ->
          let pats = List.map byte_payload (Set_vectors.elements ign_arr) in
          let info_dir = Filename.concat (Git_fixture.root repo) ".git/info" in
          if not (Sys.file_exists info_dir) then Sys.mkdir info_dir 0o755;
          Out_channel.with_open_bin (Filename.concat info_dir "exclude")
            (fun oc ->
              List.iter
                (fun p ->
                  Printf.fprintf oc "%s\n" (gitignore_pattern_of_path p))
                pats));
      let attrs_lines = ref [] in
      let need_filter_cfg = ref false in
      List.iter
        (fun item ->
          let rel = byte_payload (Set_vectors.member "path" item) in
          let full = Filename.concat (Git_fixture.root repo) rel in
          let kind =
            Text.encode (Set_vectors.to_text (Set_vectors.member "kind" item))
          in
          match kind with
          | "regular" | "executable" ->
              ensure_parent_dir full;
              let raw = byte_payload (Set_vectors.member "content" item) in
              Out_channel.with_open_bin full (fun oc ->
                  Out_channel.output_string oc raw);
              Unix.chmod full
                (if String.equal kind "executable" then 0o755 else 0o644);
              if member_bool_default "clean-filtered" false item then (
                need_filter_cfg := true;
                attrs_lines :=
                  Printf.sprintf "/%s filter=vecfilt\n" rel :: !attrs_lines)
              else if
                Option.is_some (Set_vectors.member_opt "converted-content" item)
              then
                attrs_lines :=
                  Printf.sprintf "/%s eol=crlf\n" rel :: !attrs_lines
          | "symbolic-link" ->
              ensure_parent_dir full;
              let target = byte_payload (Set_vectors.member "target" item) in
              Unix.symlink target full
          | "submodule" ->
              ensure_parent_dir full;
              let tag =
                Text.encode
                  (Set_vectors.to_text (Set_vectors.member "commit" item))
              in
              let oid = ensure_sub_commit tag in
              ignore
                (Git_fixture.git sub_src
                   [ "clone"; Git_fixture.root sub_src; full ]);
              ignore (Git_fixture.git sub_src [ "-C"; full; "checkout"; oid ]);
              if member_bool_default "dirty" false item then
                Out_channel.with_open_bin (Filename.concat full "dirty.txt")
                  (fun oc -> Out_channel.output_string oc "x")
          | "nested-git" ->
              ensure_parent_dir full;
              Sys.mkdir full 0o755;
              ignore (Git_fixture.git repo [ "init"; full ])
          | "empty-directory" ->
              ensure_parent_dir full;
              Sys.mkdir full 0o755
          | "other" ->
              ensure_parent_dir full;
              Unix.mkfifo full 0o644
          | other -> Alcotest.failf "unknown kind %S" other)
        (Set_vectors.elements (Set_vectors.member "working-tree" vector.input));
      if !attrs_lines <> [] then (
        let info_dir = Filename.concat (Git_fixture.root repo) ".git/info" in
        if not (Sys.file_exists info_dir) then Sys.mkdir info_dir 0o755;
        Out_channel.with_open_bin (Filename.concat info_dir "attributes")
          (fun oc -> List.iter (Out_channel.output_string oc) !attrs_lines));
      if !need_filter_cfg then
        Git_fixture.append_config repo "[filter \"vecfilt\"]\n\tclean = false\n";
      let excluded =
        match
          Set_vectors.member_opt "excluded-untracked-prefixes" vector.input
        with
        | None -> []
        | Some v -> List.map byte_payload (Set_vectors.elements v)
      in
      let env = env_of_array (Git_fixture.env repo) in
      let got =
        unwrap_repo "real uw vector"
          (Repository.with_repository env ~directory:(Git_fixture.root repo)
             (fun r -> Repository.uncommitted_work r ~excluded))
      in
      let values =
        Set_vectors.object_ [ ("uncommitted-work", Json.boolean got) ]
      in
      { Set_vectors.result = None; values })

(* @verifies changes#{uncommitted-work-vector@r1, give-uncommitted-work@r1}
   The test materializes each uncommitted-work vector whose host filesystem
   needs hold into a real git repository on disk and verifies
   Repository.uncommitted_work against the vector. *)
let group_uncommitted_work_real =
  Set_vectors.group changes_set ~name:"uncommitted-work"
    ~form:"#uncommitted-work-vector@r1" ~needs:host_needs_uw
    ~skipped:(skipped_for ~group:"uncommitted-work" ~needs:host_needs_uw)
    give_uncommitted_work_real

let tests =
  [ Set_vectors.covers "changes" changes_set all_vector_groups ]
  @ Set_vectors.tests "changes" all_vector_groups
  @ [
      Alcotest.test_case "Object_id unit" `Quick test_object_id_unit;
      prop_object_id_raw_roundtrip;
      Alcotest.test_case "Branch_name unit" `Quick test_branch_name_unit;
      prop_branch_name_oracle;
      Alcotest.test_case "Ref_commit unit" `Quick test_ref_commit_unit;
      prop_ref_commit_random_graph;
      Alcotest.test_case "Settings unit" `Quick test_settings_unit;
      prop_settings_oracle;
      Alcotest.test_case "Upstream and Default_branch unit" `Quick
        test_upstream_and_default_branch_unit;
      Alcotest.test_case "Commit_graph unit" `Quick test_commit_graph_unit;
      prop_commit_graph_dag;
      Alcotest.test_case "Base_comparison exhaustive" `Quick
        test_base_comparison_exhaustive;
      Alcotest.test_case "Commit_files unit" `Quick test_commit_files_unit;
      prop_commit_files_oracle;
      Alcotest.test_case "Wildmatch unit" `Quick test_wildmatch_unit;
      prop_wildmatch_case_fold_and_totality;
      Alcotest.test_case "Ignore unit" `Quick test_ignore_unit;
      prop_ignore_of_content_validity;
      Alcotest.test_case "Working_tree_files unit" `Quick
        test_working_tree_files_unit;
      prop_working_tree_files_find_agrees_with_paths;
      Alcotest.test_case "Checkin unit" `Quick test_checkin_unit;
      prop_checkin_text_crlf_single_pass;
      Alcotest.test_case "Uncommitted_work unit" `Quick
        test_uncommitted_work_unit;
      Alcotest.test_case "Pure edge cases" `Quick test_edge_cases_pure;
      Alcotest.test_case "Environment unit" `Quick test_environment_unit;
      Alcotest.test_case "Ignore escaped trailing space" `Quick
        test_ignore_escaped_trailing_space;
      Alcotest.test_case "Settings.bool integers" `Quick
        test_settings_bool_integers;
      Alcotest.test_case "Checkin overrides" `Quick test_checkin_overrides;
      Alcotest.test_case "Upstream refspecs" `Quick test_upstream_refspecs;
      Alcotest.test_case "Wildmatch classes" `Quick test_wildmatch_classes;
      Alcotest.test_case "Checkin patterns and binary test" `Quick
        test_checkin_patterns_and_binary;
      Alcotest.test_case "Working_tree_files.find lists less" `Quick
        test_working_tree_files_find_lists_less;
      Alcotest.test_case "Wildmatch brackets and runs" `Quick
        test_wildmatch_brackets_and_runs;
      Alcotest.test_case "Checkin lines and counts" `Quick
        test_checkin_lines_and_counts;
      Alcotest.test_case "Settings key case" `Quick test_settings_key_case;
      Alcotest.test_case "Ignore lines and names" `Quick
        test_ignore_lines_and_names;
      Alcotest.test_case "Uncommitted_work directories" `Quick
        test_uncommitted_work_directories;
      Alcotest.test_case "Environment PATH directories" `Quick
        test_environment_path_directories;
      Alcotest.test_case "changes real-git vectors of ignore-files" `Quick
        (fun () ->
          match
            Set_vectors.tests "changes-real" [ group_ignore_files_real ]
          with
          | [ (_, _, run) ] -> run ()
          | _ -> assert false);
      Alcotest.test_case "Repository relative attributes file" `Quick
        test_repository_relative_attributes_file;
      Alcotest.test_case "Safety: gain no repository privileges" `Quick
        test_safety_gain_no_privileges;
      Alcotest.test_case "Repository other tree modes" `Quick
        test_repository_other_tree_modes;
      Alcotest.test_case "Repository from a subdirectory" `Quick
        test_repository_from_subdirectory;
      Alcotest.test_case "Repository autocrlf and index blobs" `Quick
        test_repository_autocrlf_index;
      Alcotest.test_case "Safety: no remote transfers" `Quick
        test_safety_no_remote_transfers;
      Alcotest.test_case "Repository root refs and git option guard" `Quick
        test_repository_root_refs_and_option_guard;
      Alcotest.test_case "Repository worktree and bare root refs" `Quick
        test_repository_worktree_and_bare_root_refs;
      Alcotest.test_case "Repository partial clone missing HEAD" `Quick
        test_repository_partial_clone_missing_head;
      Alcotest.test_case "Repository unborn and cyclic HEAD" `Quick
        test_repository_unborn_and_cyclic_head;
      Alcotest.test_case "Repository SHA-256 detached HEAD" `Quick
        test_repository_sha256_detached_head;
      Alcotest.test_case "Safety: no configured programs" `Quick
        test_safety_no_configured_programs;
      Alcotest.test_case "Safety: keep working tree and refs unchanged" `Quick
        test_safety_keep_wt_and_refs_unchanged;
      Alcotest.test_case "Safety: follow no working-tree links" `Quick
        test_safety_follow_no_working_tree_links;
      Alcotest.test_case "Repository excludes file" `Quick
        test_repository_excludes_file;
      Alcotest.test_case "Repository setting defaults" `Quick
        test_repository_setting_defaults;
      Alcotest.test_case "Repository inherited descriptors" `Quick
        test_repository_inherited_descriptors;
      Alcotest.test_case "Repository integration" `Quick
        test_repository_integration;
      Alcotest.test_case "Repository malformed objects" `Quick
        test_repository_malformed_objects;
      Alcotest.test_case "Repository base and commit tree" `Quick
        test_repository_base_and_commit_tree;
      Alcotest.test_case "Repository working tree kinds" `Quick
        test_repository_working_tree_kinds;
      Alcotest.test_case "Repository working tree sockets" `Quick
        test_repository_working_tree_sockets;
      Alcotest.test_case "Repository rich scenarios" `Quick
        test_repository_rich_scenarios;
      Alcotest.test_case "Repository submodules and EOL" `Quick
        test_repository_submodules_and_eol;
      Alcotest.test_case "Repository git processes" `Quick
        test_repository_git_processes;
      Alcotest.test_case "changes real-git vectors of working-tree-files" `Quick
        (fun () ->
          match
            Set_vectors.tests "changes-real" [ group_working_tree_files_real ]
          with
          | [ (_, _, run) ] -> run ()
          | _ -> assert false);
      Alcotest.test_case "Repository submodule git files" `Quick
        test_repository_submodule_git_files;
      Alcotest.test_case "Repository submodule variables" `Quick
        test_repository_submodule_variables;
      Alcotest.test_case "changes real-git vectors of uncommitted-work" `Quick
        (fun () ->
          match
            Set_vectors.tests "changes-real" [ group_uncommitted_work_real ]
          with
          | [ (_, _, run) ] -> run ()
          | _ -> assert false);
      Alcotest.test_case "Repository malformed git output" `Quick
        test_repository_malformed_git_output;
      prop_repository_decoders_total;
    ]
