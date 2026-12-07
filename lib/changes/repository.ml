(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_paths
module Ids = Set.Make (Object_id)
module Graph = Commit_graph.Make (Object_id)
module Paths = Map.Make (String)
module Files = Map.Make (Path)

type error =
  | Not_a_repository of { directory : string; detail : string }
  | No_working_tree
  | Git_failed of {
      arguments : string list;
      status : Unix.process_status;
      stderr : string;
    }
  | Malformed_output of { arguments : string list; detail : string }
  | Missing_object of Object_id.t
  | Cannot_read of { path : string; detail : string }

type t = {
  environment : Environment.t;
  process : Git_process.t;
  format : Object_id.format;
  working : (string * (Unix.file_descr, error) result Lazy.t) option;
  exclude_path : string;
  attributes_path : string;
  batch : Git_process.batch;
  settings : (Settings.t, error) result Lazy.t;
  listing : (Object_id.t Ref_commit.target Paths.t, error) result Lazy.t;
  shallow : Ids.t Lazy.t;
}

let ( let* ) = Result.bind

let failed ({ arguments; status; stderr } : Git_process.failure) =
  Git_failed { arguments; status; stderr }

let decoded arguments = function
  | Ok value -> Ok value
  | Error detail -> Error (Malformed_output { arguments; detail })

let run process arguments =
  Result.map_error failed (Git_process.run process arguments)

let all f items =
  List.fold_right
    (fun item found ->
      let* found = found in
      let* value = f item in
      Ok (value :: found))
    items (Ok [])

let read_plain path =
  match In_channel.with_open_bin path In_channel.input_all with
  | content -> Some content
  | exception Sys_error _ -> None

let cannot_read path error =
  Cannot_read { path; detail = Unix.error_message error }

let join prefix name = if prefix = "" then name else prefix ^ "/" ^ name

let ref_format =
  "--format=%(refname)%00%(symref)%00%(objectname)%00%(objecttype)"

let open_context environment ~selecting ~arguments ~directory =
  let process =
    Git_process.make
      ~git:(Environment.git environment)
      ~environment:(Environment.child environment ~selecting)
      arguments
  in
  let locate =
    [
      "rev-parse";
      "--path-format=absolute";
      "--show-object-format";
      "--is-bare-repository";
      "--git-path";
      "shallow";
      "--git-path";
      "info/exclude";
      "--git-path";
      "info/attributes";
    ]
  in
  match Git_process.run process locate with
  | Error failure ->
      Error (Not_a_repository { directory; detail = failure.stderr })
  | Ok output -> (
      match Decode.lines output with
      | [ format; bare; shallow_path; exclude_path; attributes_path ] ->
          let* format =
            match format with
            | "sha1" -> Ok Object_id.Sha1
            | "sha256" -> Ok Object_id.Sha256
            | _ ->
                Error
                  (Malformed_output
                     { arguments = locate; detail = "an unknown object format" })
          in
          let top =
            if bare = "true" then None
            else
              match
                Git_process.run process [ "rev-parse"; "--show-toplevel" ]
              with
              | Ok output -> (
                  match Decode.lines output with
                  | [ top ] -> Some top
                  | _ -> None)
              | Error _ -> None
          in
          let* batch =
            Result.map_error failed (Git_process.start_batch process)
          in
          let settings =
            lazy
              (let arguments = [ "config"; "--list"; "-z" ] in
               let* output = run process arguments in
               let* entries = decoded arguments (Decode.config output) in
               Ok (Settings.of_entries entries))
          in
          let listing =
            lazy
              (let arguments = [ "for-each-ref"; ref_format ] in
               let* output = run process arguments in
               let* refs = decoded arguments (Decode.refs format output) in
               Ok
                 (List.fold_left
                    (fun found (name, target) -> Paths.add name target found)
                    Paths.empty refs))
          in
          let shallow =
            lazy
              (Ids.of_list
                 (Decode.shallow format
                    (Option.value ~default:"" (read_plain shallow_path))))
          in
          let working =
            Option.map
              (fun top ->
                ( top,
                  lazy
                    (match Fs.open_root top with
                    | fd -> Ok fd
                    | exception Unix.Unix_error (error, _, _) ->
                        Error (cannot_read "" error)) ))
              top
          in
          Ok
            {
              environment;
              process;
              format;
              working;
              exclude_path;
              attributes_path;
              batch;
              settings;
              listing;
              shallow;
            }
      | _ ->
          Error
            (Malformed_output
               { arguments = locate; detail = "an unexpected count of lines" }))

let using t f =
  Fun.protect
    ~finally:(fun () ->
      Git_process.close t.batch;
      match t.working with
      | Some (_, root) when Lazy.is_val root -> (
          match Lazy.force root with Ok fd -> Unix.close fd | Error _ -> ())
      | Some _ | None -> ())
    (fun () -> f t)

(* @satisfies changes#gain-no-repository-privileges@r1
   The read runs git as a child process with the user IDs and group IDs of
   the program, and changes neither. *)
let with_repository environment ~directory f =
  let* t =
    open_context environment ~selecting:true ~arguments:[ "-C"; directory ]
      ~directory
  in
  using t f

let object_format t = t.format
let batch_arguments = [ "cat-file"; "--batch-command" ]

let header t command id =
  let* line =
    Result.map_error failed
      (Git_process.ask t.batch (command ^ " " ^ Object_id.to_hex id))
  in
  decoded batch_arguments (Decode.header id line)

(* @satisfies changes#{perform-no-remote-transfers@r1, give-commit-files@r1}
   An object that the object databases do not hold gives the missing part,
   and no fetch runs to get it. *)
let object_of t id kind =
  let* found = header t "contents" id in
  match found with
  | Decode.Missing -> Error (Missing_object id)
  | Decode.Found { kind = found; size } ->
      let* bytes = Result.map_error failed (Git_process.take t.batch size) in
      if String.equal found kind then Ok bytes
      else
        Error
          (Malformed_output
             {
               arguments = batch_arguments;
               detail =
                 Printf.sprintf "%s is a %s, not a %s" (Object_id.to_hex id)
                   found kind;
             })

let commit_parts t id =
  let* content = object_of t id "commit" in
  decoded batch_arguments (Decode.commit t.format content)

(* @satisfies changes#give-commit-parents@r1
   The parents come from the commit object itself, in its order, read with
   replacement refs turned off, except that a commit that the file `shallow`
   names has none. *)
let parents t id =
  let* _, named = commit_parts t id in
  Ok (Graph.parents ~named ~shallow:(Ids.mem id (Lazy.force t.shallow)))

let merge_bases t a b = Graph.merge_bases (parents t) a b

let irregular_root_refs =
  [
    "AUTO_MERGE";
    "BISECT_EXPECTED_REV";
    "NOTES_MERGE_PARTIAL";
    "NOTES_MERGE_REF";
    "MERGE_AUTOSTASH";
  ]

let is_root_ref_name name =
  name = "HEAD"
  || List.mem name irregular_root_refs
  || String.ends_with ~suffix:"_HEAD" name
     && String.for_all (function 'A' .. 'Z' | '_' -> true | _ -> false) name

let symbolic_ref t name =
  let arguments = [ "symbolic-ref"; "--no-recurse"; "-q"; name ] in
  match Git_process.run t.process arguments with
  | Ok output -> (
      match Decode.lines output with
      | [ target ] -> Ok (Some (Ref_commit.Ref target))
      | _ -> Error (Malformed_output { arguments; detail = "not one ref name" })
      )
  | Error { status = Unix.WEXITED 1; _ } -> Ok None
  | Error failure -> Error (failed failure)

let direct_ref t name =
  match Git_process.run t.process [ "show-ref"; "--exists"; name ] with
  | Error { status = Unix.WEXITED 2; _ } -> Ok None
  | Error failure -> Error (failed failure)
  | Ok _ -> (
      let arguments =
        [ "rev-parse"; "--verify"; "--quiet"; "--end-of-options"; name ]
      in
      let* output = run t.process arguments in
      match Decode.lines output with
      | [ hex ] -> (
          match Object_id.of_hex t.format hex with
          | Some id -> (
              let* found = header t "info" id in
              match found with
              | Decode.Found { kind = "commit"; _ } ->
                  Ok (Some (Ref_commit.Commit id))
              | Decode.Found _ | Decode.Missing -> Ok (Some Ref_commit.Other))
          | None ->
              Error
                (Malformed_output
                   { arguments; detail = "not an object name: " ^ hex }))
      | _ ->
          Error (Malformed_output { arguments; detail = "not one object name" })
      )

(* @satisfies changes#{give-ref-commits@r1, give-head-commits@r1}
   The refs under `refs/` come from git's own listing. A name under `refs/`
   that the listing leaves out is a symbolic ref when git reads it as one, so a
   symbolic ref whose target does not exist still exists. A valid root ref name
   is a symbolic ref when git reads it as one, and otherwise a direct root ref
   when `show-ref --exists` reports that it exists, with its object name read
   through `rev-parse` and checked through `cat-file`. *)
let refs t name =
  let* listed = Lazy.force t.listing in
  match Paths.find_opt name listed with
  | Some target -> Ok (Some target)
  | None when String.starts_with ~prefix:"refs/" name -> symbolic_ref t name
  | None when is_root_ref_name name -> (
      let* found = symbolic_ref t name in
      match found with Some _ -> Ok found | None -> direct_ref t name)
  | None -> Ok None

let ref_commit t name = Ref_commit.commit (refs t) name

let head_commit t =
  let* head = refs t "HEAD" in
  match head with
  | Some target -> Ref_commit.head_commit (refs t) target
  | None -> Ok None

let default_branch_commit t branch =
  let* settings = Lazy.force t.settings in
  Default_branch.commit
    ~upstream:(Upstream.of_settings settings branch)
    ~refs:(refs t) branch

let change_base t branch h =
  let* default = default_branch_commit t branch in
  Graph.change_base (parents t) ~default h

let provided_state t = function
  | None -> Ok Base_comparison.Not_provided
  | Some text -> (
      match Object_id.of_hex t.format text with
      | None -> Ok Base_comparison.Not_an_object_name
      | Some id -> (
          let* found = header t "info" id in
          match found with
          | Decode.Missing -> Ok Base_comparison.Not_held
          | Decode.Found { kind = "commit"; _ } ->
              Ok (Base_comparison.Commit id)
          | Decode.Found _ -> Ok Base_comparison.Not_a_commit))

let base t mode ~default_branch ~head ~provided =
  let* provided = provided_state t provided in
  let* change_base =
    match (provided, mode, head) with
    | Base_comparison.Not_provided, Base_comparison.Branch_change, Some h ->
        change_base t default_branch h
    | _ -> Ok None
  in
  let* parents =
    match (provided, mode, head) with
    | Base_comparison.Not_provided, Base_comparison.Default_branch, Some h ->
        parents t h
    | _ -> Ok []
  in
  let shallow =
    Option.exists (fun h -> Ids.mem h (Lazy.force t.shallow)) head
  in
  Ok
    (Base_comparison.choose mode ~provided ~head ~shallow ~parents ~change_base)

let rec tree_entries t id =
  let* content = object_of t id "tree" in
  let* entries = decoded batch_arguments (Decode.tree t.format content) in
  all
    (fun (mode, name, id) ->
      match Commit_files.kind mode with
      | Commit_files.Tree_entry ->
          let* entries = tree_entries t id in
          Ok (Commit_files.Tree { name; entries })
      | Commit_files.Regular_file_entry ->
          Ok (Commit_files.Regular_file { name; blob = id })
      | Commit_files.Symbolic_link_entry | Commit_files.Submodule_entry ->
          Ok (Commit_files.Other { name }))
    entries

let normalized mode =
  match Uncommitted_work.mode_of_text mode with
  | Some mode -> mode
  | None -> (
      match Commit_files.kind mode with
      | Commit_files.Regular_file_entry -> Uncommitted_work.Regular
      | Commit_files.Symbolic_link_entry -> Uncommitted_work.Symbolic_link
      | Commit_files.Tree_entry | Commit_files.Submodule_entry ->
          Uncommitted_work.Submodule)

let rec head_entries t prefix id found =
  let* content = object_of t id "tree" in
  let* entries = decoded batch_arguments (Decode.tree t.format content) in
  List.fold_left
    (fun found (mode, name, id) ->
      let* found = found in
      let path = prefix ^ name in
      match Commit_files.kind mode with
      | Commit_files.Tree_entry -> head_entries t (path ^ "/") id (Ok found)
      | Commit_files.Regular_file_entry | Commit_files.Symbolic_link_entry
      | Commit_files.Submodule_entry ->
          Ok ({ Uncommitted_work.path; mode = normalized mode; id } :: found))
    found entries

let index_entries t =
  let arguments = [ "ls-files"; "-s"; "-v"; "-z"; "--full-name"; "--"; ":/" ] in
  let* output = run t.process arguments in
  let* lines = decoded arguments (Decode.index t.format output) in
  all
    (fun (line : Decode.index_line) ->
      match Uncommitted_work.mode_of_text line.mode with
      | Some mode ->
          Ok
            {
              Uncommitted_work.path = line.path;
              mode;
              id = line.id;
              stage = line.stage;
              skip_worktree = line.skip_worktree;
              assume_unchanged = line.assume_unchanged;
            }
      | None ->
          Error
            (Malformed_output
               { arguments; detail = "an unknown mode: " ^ line.mode }))
    lines

let git_var t name =
  match Git_process.run t.process [ "var"; name ] with
  | Ok output -> (
      match Decode.lines output with [ path ] -> Some path | _ -> None)
  | Error _ -> None

let expand t ~top path =
  if String.starts_with ~prefix:"~/" path then
    match Environment.variable t.environment "HOME" with
    | Some home ->
        Filename.concat home (String.sub path 2 (String.length path - 2))
    | None -> path
  else if Filename.is_relative path then Filename.concat top path
  else path

let excludes_file t settings ~top =
  match Settings.last settings "core.excludesfile" with
  | Some path -> Some (expand t ~top path)
  | None -> (
      match Environment.variable t.environment "XDG_CONFIG_HOME" with
      | Some config when config <> "" ->
          Some (Filename.concat config "git/ignore")
      | Some _ | None ->
          Option.map
            (fun home -> Filename.concat home ".config/git/ignore")
            (Environment.variable t.environment "HOME"))

(* @satisfies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The ignore patterns of a working tree come from the `.gitignore` files of
   its directories, then from `info/exclude` of the git directory, and then
   from the excludes file, with `core.ignoreCase` from the git
   configuration. *)
let ignore_base t settings ~top =
  let case_fold =
    Option.value ~default:false (Settings.bool settings "core.ignorecase")
  in
  let source path =
    Option.bind (read_plain path) (Ignore.of_content ~base:"")
  in
  Ignore.with_fallback (Ignore.empty ~case_fold)
    (List.filter_map source
       (t.exclude_path :: Option.to_list (excludes_file t settings ~top)))

type 'content producer = {
  context : t;
  root_fd : Unix.file_descr;
  index_blobs : Object_id.t Paths.t;
  convert :
    path:string ->
    attributes:(Checkin.attributes, error) result Lazy.t ->
    string ->
    ('content, error) result;
}

type own = Content of string | Absent | Unread

let read_own fd entries name =
  match List.assoc_opt name entries with
  | Some (Fs.Regular_file _) -> (
      match Fs.read_file fd name with
      | Some content -> Content content
      | None -> Unread)
  | Some (Fs.Directory | Fs.Symbolic_link | Fs.Other_kind) -> Unread
  | None -> Absent

let file_content producer ~directory ~name ~path ~attributes =
  match
    Fs.with_directory producer.root_fd directory (fun fd ->
        Fs.read_file fd name)
  with
  | exception Unix.Unix_error (error, _, _) -> Error (cannot_read path error)
  | None ->
      Error (Cannot_read { path; detail = "the file changed during the read" })
  | Some bytes -> producer.convert ~path ~attributes bytes

let link_target producer ~directory ~name ~path =
  match
    Fs.with_directory producer.root_fd directory (fun fd ->
        Fs.read_link fd name)
  with
  | target -> Ok target
  | exception Unix.Unix_error (error, _, _) -> Error (cannot_read path error)

(* @satisfies changes#{follow-no-working-tree-links@r1, keep-working-tree-files-unchanged@r1, run-no-configured-programs@r1}
   Each directory of the working tree opens through its names, one after
   another, relative to the root, with no symbolic link followed; each entry
   gets its kind from itself, and a `.gitignore` or `.gitattributes` file is
   read only when it is a regular file, so no file is reached through a
   link, no file is written, and no executable file of the working tree
   runs. *)
let rec directory producer ~path ~ignore ~attributes =
  let listing = lazy (list_directory producer ~path ~ignore ~attributes) in
  Working_tree.Directory (fun () -> Lazy.force listing)

and list_directory producer ~path ~ignore ~attributes =
  match
    Fs.with_directory producer.root_fd path (fun fd ->
        let entries = Fs.list fd in
        ( entries,
          read_own fd entries ".gitignore",
          read_own fd entries ".gitattributes" ))
  with
  | exception Unix.Unix_error (error, _, _) -> Error (cannot_read path error)
  | entries, gitignore, gitattributes ->
      let ignore =
        match gitignore with
        | Content content -> (
            match Ignore.of_content ~base:path content with
            | Some source -> Ignore.push ignore source
            | None -> ignore)
        | Absent | Unread -> ignore
      in
      let attributes =
        lazy
          (let* parent = Lazy.force attributes in
           let* own =
             match gitattributes with
             | Content content -> Ok (Some content)
             | Unread -> Ok None
             | Absent -> (
                 match
                   Paths.find_opt
                     (join path ".gitattributes")
                     producer.index_blobs
                 with
                 | Some id ->
                     Result.map Option.some
                       (object_of producer.context id "blob")
                 | None -> Ok None)
           in
           Ok
             (match own with
             | Some content ->
                 Checkin.stack
                   [ parent; Checkin.attributes_of_content ~base:path content ]
             | None -> parent))
      in
      Ok
        (List.map
           (fun (name, kind) ->
             let here = join path name in
             let node =
               match kind with
               | Fs.Directory ->
                   directory producer ~path:here ~ignore ~attributes
               | Fs.Regular_file { executable } ->
                   Working_tree.Regular_file
                     {
                       executable;
                       content =
                         (fun () ->
                           file_content producer ~directory:path ~name
                             ~path:here ~attributes);
                     }
               | Fs.Symbolic_link ->
                   Working_tree.Symbolic_link
                     (fun () ->
                       link_target producer ~directory:path ~name ~path:here)
               | Fs.Other_kind -> Working_tree.Other_kind
             in
             {
               Working_tree.name;
               ignored =
                 Ignore.ignored ignore here ~is_directory:(kind = Fs.Directory);
               node;
             })
           entries)

let attribute_file t ~top name =
  Option.map
    (Checkin.attributes_of_content ~base:"")
    (Option.bind (Option.map (expand t ~top) (git_var t name)) read_plain)

let working_root t ~settings ~root_fd ~top ~index_blobs ~convert =
  let producer = { context = t; root_fd; index_blobs; convert } in
  let lowest =
    lazy
      (Ok
         (Checkin.stack
            (List.filter_map (attribute_file t ~top)
               [ "GIT_ATTR_SYSTEM"; "GIT_ATTR_GLOBAL" ])))
  in
  directory producer ~path:""
    ~ignore:(ignore_base t settings ~top)
    ~attributes:lowest

module Tree = struct
  type source = Commit of Object_id.t | Working_tree

  type t = {
    paths : Path.t list;
    content : Path.t -> (string option, error) result;
  }

  let paths tree = tree.paths
  let content tree path = tree.content path
end

let tree t = function
  | Tree.Commit commit ->
      let* tree, _ = commit_parts t commit in
      let* entries = tree_entries t tree in
      let files = Commit_files.files entries in
      let by_path =
        List.fold_left
          (fun found (path, blob) -> Files.add path blob found)
          Files.empty files
      in
      Ok
        {
          Tree.paths = List.map fst files;
          content =
            (fun path ->
              match Files.find_opt path by_path with
              | Some blob -> Result.map Option.some (object_of t blob "blob")
              | None -> Ok None);
        }
  | Tree.Working_tree -> (
      match t.working with
      | None -> Error No_working_tree
      | Some (top, root) ->
          let* root_fd = Lazy.force root in
          let* settings = Lazy.force t.settings in
          let* index = index_entries t in
          let tracked =
            List.map
              (fun (entry : _ Uncommitted_work.index_entry) -> entry.path)
              index
          in
          let root =
            working_root t ~settings ~root_fd ~top ~index_blobs:Paths.empty
              ~convert:(fun ~path:_ ~attributes:_ bytes -> Ok bytes)
          in
          let* paths = Working_tree_files.paths ~root ~tracked in
          Ok { Tree.paths; content = Working_tree_files.find ~root ~tracked })

let same_blob t id bytes =
  let* found = header t "info" id in
  match found with
  | Decode.Missing -> Error (Missing_object id)
  | Decode.Found { size; _ } ->
      if size = String.length bytes then
        let* blob = object_of t id "blob" in
        Ok (String.equal blob bytes)
      else Ok false

let within ~outer path = String.starts_with ~prefix:(outer ^ "/") (path ^ "/")

(* @satisfies changes#follow-no-working-tree-links@r1
   A pathname from a `.git` file resolves one name after another: inside the
   outermost working tree, each name must be a directory that is not a
   symbolic link, and outside it, the name resolves through the system. *)
let rec resolve ~outer current = function
  | [] -> Some current
  | "." :: rest -> resolve ~outer current rest
  | ".." :: rest -> resolve ~outer (Filename.dirname current) rest
  | name :: rest -> (
      let next = Filename.concat current name in
      if within ~outer next then
        match Unix.lstat next with
        | { Unix.st_kind = Unix.S_DIR; _ } -> resolve ~outer next rest
        | _ -> None
        | exception Unix.Unix_error _ -> None
      else
        match Unix.realpath next with
        | real -> resolve ~outer real rest
        | exception Unix.Unix_error _ -> None)

let submodule_git_dir ~outer ~root_fd ~top path =
  let here = Filename.concat top path in
  match
    Fs.with_directory root_fd path (fun fd ->
        match List.assoc_opt ".git" (Fs.list fd) with
        | Some Fs.Directory -> Some (Filename.concat here ".git")
        | Some (Fs.Regular_file _) ->
            Option.bind
              (Option.bind (Fs.read_file fd ".git") Decode.gitdir)
              (fun named ->
                let start = if Filename.is_relative named then here else "/" in
                resolve ~outer start (String.split_on_char '/' named))
        | Some (Fs.Symbolic_link | Fs.Other_kind) | None -> None)
  with
  | found -> Ok found
  | exception Unix.Unix_error (error, _, _) -> Error (cannot_read path error)

let rec uncommitted t ~outer ~root_fd ~top ~excluded =
  let* settings = Lazy.force t.settings in
  let* head = head_commit t in
  let* head =
    match head with
    | None -> Ok []
    | Some commit ->
        let* tree, _ = commit_parts t commit in
        head_entries t "" tree (Ok [])
  in
  let* index = index_entries t in
  let index_blobs =
    List.fold_left
      (fun found (entry : _ Uncommitted_work.index_entry) ->
        if entry.stage = 0 then Paths.add entry.path entry.id found else found)
      Paths.empty index
  in
  let info = Checkin.attributes_of_content ~base:"" in
  let info =
    Option.value ~default:(info "")
      (Option.map info (read_plain t.attributes_path))
  in
  let convert ~path ~attributes bytes =
    let* chain = Lazy.force attributes in
    Checkin.convert settings
      (Checkin.stack [ chain; info ])
      ~path
      ~index_has_cr:(fun () ->
        let* blobs =
          all
            (fun id -> object_of t id "blob")
            (Option.to_list (Paths.find_opt path index_blobs))
        in
        Ok (List.exists (fun blob -> String.contains blob '\r') blobs))
      bytes
  in
  let root = working_root t ~settings ~root_fd ~top ~index_blobs ~convert in
  Uncommitted_work.check ~head ~index
    ~file_mode:
      (Option.value ~default:true (Settings.bool settings "core.filemode"))
    ~excluded ~equal_id:Object_id.equal ~same_blob:(same_blob t)
    ~submodule:(submodule t ~outer ~root_fd ~top)
    ~root

and submodule t ~outer ~root_fd ~top path =
  let inside f =
    let* git_dir = submodule_git_dir ~outer ~root_fd ~top path in
    match git_dir with
    | None -> Ok None
    | Some git_dir -> (
        match
          open_context t.environment ~selecting:false
            ~arguments:[ "--git-dir=" ^ git_dir; "--bare" ]
            ~directory:git_dir
        with
        | Error (Not_a_repository _) -> Ok None
        | Error e -> Error e
        | Ok sub -> Result.map Option.some (using sub f))
  in
  {
    Uncommitted_work.head =
      (fun () -> Result.map Option.join (inside head_commit));
    dirty =
      (fun () ->
        Result.map
          (fun dirty -> dirty <> Some false)
          (inside (fun sub ->
               match
                 Fs.with_directory root_fd path (fun sub_fd ->
                     uncommitted sub ~outer ~root_fd:sub_fd
                       ~top:(Filename.concat top path) ~excluded:[])
               with
               | result -> result
               | exception Unix.Unix_error (error, _, _) ->
                   Error (cannot_read path error))));
  }

(* @satisfies changes#give-uncommitted-work@r1
   The check reads the head entries from the git tree objects of the head
   commit, the entries of git's index with their flags from git, and the
   working tree through the reads that follow no link, and decides the three
   conditions of uncommitted work from them. *)
let uncommitted_work t ~excluded =
  match t.working with
  | None -> Error No_working_tree
  | Some (top, root) ->
      let* root_fd = Lazy.force root in
      uncommitted t ~outer:top ~root_fd ~top ~excluded
