(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Store_fs = Sinter_file_read.Store_fs
module Posix = Store_fs.Posix
module Gen = QCheck2.Gen

let ( / ) = Filename.concat

type node =
  | Dir of (string * node) list
  | File of string
  | Link of string
  | Fifo
  | Mode of int * node

let rec build path = function
  | Dir entries ->
      Unix.mkdir path 0o755;
      List.iter (fun (name, node) -> build (path / name) node) entries
  | File content ->
      Out_channel.with_open_bin path (fun channel ->
          Out_channel.output_string channel content)
  | Link target -> Unix.symlink target path
  | Fifo -> Unix.mkfifo path 0o644
  | Mode (mode, node) ->
      build path node;
      Unix.chmod path mode

let rec remove path =
  match Unix.lstat path with
  | { Unix.st_kind = Unix.S_DIR; _ } ->
      Unix.chmod path 0o700;
      Array.iter (fun name -> remove (path / name)) (Sys.readdir path);
      Unix.rmdir path
  | _ -> Unix.unlink path
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()

let as_root = Unix.geteuid () = 0

let with_trees ~tree ~outside action =
  let base = Filename.temp_dir "store-fs" "" in
  Fun.protect
    ~finally:(fun () -> remove base)
    (fun () ->
      build (base / "outside") outside;
      build (base / "tree") tree;
      action ~base ~root:(base / "tree"))

let read_whole path =
  match In_channel.with_open_bin path In_channel.input_all with
  | content -> content
  | exception Sys_error _ -> "<unreadable>"

let rec snapshot ~skip path =
  if skip path then []
  else
    match Unix.lstat path with
    | { Unix.st_kind = Unix.S_DIR; st_perm; _ } ->
        let names =
          match Sys.readdir path with
          | names -> List.sort String.compare (Array.to_list names)
          | exception Sys_error _ -> [ "<unreadable>" ]
        in
        (path, Printf.sprintf "directory %o" st_perm)
        :: List.concat_map
             (fun name ->
               if name = "<unreadable>" then [] else snapshot ~skip (path / name))
             names
    | { Unix.st_kind = Unix.S_REG; st_perm; _ } ->
        [ (path, Printf.sprintf "file %o %S" st_perm (read_whole path)) ]
    | { Unix.st_kind = Unix.S_LNK; _ } ->
        [ (path, "link " ^ Unix.readlink path) ]
    | { Unix.st_perm; _ } -> [ (path, Printf.sprintf "other %o" st_perm) ]

let whole base = snapshot ~skip:(fun _ -> false) base

let outside_store base =
  let store = base / "tree" / ".sinter" in
  snapshot ~skip:(String.equal store) base

let check_unchanged label before after =
  Alcotest.(check (list (pair string string))) label before after

let show_names names =
  "[" ^ String.concat "; " (List.map String.escaped names) ^ "]"

let show_inspected = function
  | Store_fs.Regular bytes -> Printf.sprintf "Regular %S" bytes
  | Store_fs.Missing -> "Missing"
  | Store_fs.Directory -> "Directory"
  | Store_fs.Symbolic_link -> "Symbolic_link"
  | Store_fs.Other_kind -> "Other_kind"
  | Store_fs.Blocked_ancestor names -> "Blocked_ancestor " ^ show_names names
  | Store_fs.Cannot_read -> "Cannot_read"

let show_limit = function
  | Store_fs.Descriptors -> "Descriptors"
  | Store_fs.Memory -> "Memory"
  | Store_fs.File_size -> "File_size"
  | Store_fs.Pathname_length -> "Pathname_length"

let show_failure = function
  | Store_fs.Invalid_names -> "Invalid_names"
  | Store_fs.Stopped { limit; names } ->
      Printf.sprintf "Stopped (%s, %s)" (show_limit limit) (show_names names)
  | Store_fs.Failed { names; error } ->
      Printf.sprintf "Failed (%s, %s)" (show_names names)
        (Unix.error_message error)

let show_write_error = function
  | Store_fs.Not_in_store -> "Not_in_store"
  | Store_fs.Ancestor_not_directory names ->
      "Ancestor_not_directory " ^ show_names names
  | Store_fs.Ancestor_missing names -> "Ancestor_missing " ^ show_names names
  | Store_fs.Target_exists -> "Target_exists"
  | Store_fs.Target_missing -> "Target_missing"
  | Store_fs.Target_not_regular -> "Target_not_regular"
  | Store_fs.System { names; error } ->
      Printf.sprintf "System (%s, %s)" (show_names names)
        (Unix.error_message error)

let testable show = Alcotest.testable (Fmt.of_to_string show) ( = )

let inspection =
  Alcotest.result (testable show_inspected) (testable show_failure)

let writing = Alcotest.result Alcotest.unit (testable show_write_error)

let check_inspect ~root names expected =
  Alcotest.check inspection (show_names names) expected
    (Posix.inspect ~root names)

let check_write label expected actual =
  Alcotest.check writing label expected actual

let objects = [ ".sinter"; "objects" ]
let object_names = objects @ [ "ab"; "cdef.json" ]
let local_names = [ ".sinter"; "local"; "sinter"; "state.json" ]
let empty_outside = Dir [ ("secret", File "outside bytes") ]
let store_tree entries = Dir [ (".sinter", Dir entries) ]

let object_tree content =
  store_tree [ ("objects", Dir [ ("ab", Dir [ ("cdef.json", content) ]) ]) ]

let inspect_gives_each_kind () =
  with_trees ~outside:empty_outside
    ~tree:
      (Dir
         [
           ("file", File "\xff\x00bytes");
           ("dir", Dir []);
           ("link", Link "file");
           ("pipe", Fifo);
           ("blocked", File "x");
           ("hop", Link "../outside");
         ])
    (fun ~base:_ ~root ->
      check_inspect ~root [ "file" ] (Ok (Store_fs.Regular "\xff\x00bytes"));
      check_inspect ~root [ "dir" ] (Ok Store_fs.Directory);
      check_inspect ~root [ "link" ] (Ok Store_fs.Symbolic_link);
      check_inspect ~root [ "pipe" ] (Ok Store_fs.Other_kind);
      check_inspect ~root [ "absent" ] (Ok Store_fs.Missing);
      check_inspect ~root [ "absent"; "deeper"; "x" ] (Ok Store_fs.Missing);
      check_inspect ~root [ "dir"; "absent" ] (Ok Store_fs.Missing);
      check_inspect ~root [ "blocked"; "x" ]
        (Ok (Store_fs.Blocked_ancestor [ "blocked" ]));
      check_inspect ~root [ "pipe"; "x"; "y" ]
        (Ok (Store_fs.Blocked_ancestor [ "pipe" ]));
      check_inspect ~root [ "hop"; "secret" ]
        (Ok (Store_fs.Blocked_ancestor [ "hop" ]));
      check_inspect ~root [ "link"; "x" ]
        (Ok (Store_fs.Blocked_ancestor [ "link" ])))

let inspect_rejects_names_that_are_not_entry_names () =
  with_trees ~outside:empty_outside
    ~tree:(Dir [ ("a", File "x") ])
    (fun ~base:_ ~root ->
      List.iter
        (fun names -> check_inspect ~root names (Error Store_fs.Invalid_names))
        [ []; [ "" ]; [ "." ]; [ ".." ]; [ "a/b" ]; [ "a\000" ]; [ "a"; "" ] ])

let inspect_of_a_missing_root_fails () =
  with_trees ~outside:empty_outside ~tree:(Dir []) (fun ~base ~root:_ ->
      check_inspect ~root:(base / "nothing") [ "a" ]
        (Error (Store_fs.Failed { names = []; error = Unix.ENOENT })))

let inspect_without_permission_cannot_read () =
  if not as_root then
    with_trees ~outside:empty_outside
      ~tree:
        (Dir
           [
             ("closed", Mode (0o000, Dir [ ("a", File "x") ]));
             ("secret", Mode (0o000, File "x"));
           ])
      (fun ~base:_ ~root ->
        check_inspect ~root [ "closed"; "a" ] (Ok Store_fs.Cannot_read);
        check_inspect ~root [ "secret" ] (Ok Store_fs.Cannot_read))

let read_only = 0o555

let read_only_store =
  Dir
    [
      ( ".sinter",
        Mode
          ( read_only,
            Dir
              [
                ( "objects",
                  Mode
                    ( read_only,
                      Dir
                        [
                          ( "ab",
                            Mode (read_only, Dir [ ("cdef.json", File "{}") ])
                          );
                        ] ) );
                ( "local",
                  Mode (read_only, Dir [ ("sinter", Mode (read_only, Dir [])) ])
                );
              ] ) );
    ]

let read_only_store_gives_no_op_answers () =
  if not as_root then
    with_trees ~outside:empty_outside ~tree:read_only_store (fun ~base ~root ->
        let before = whole base in
        check_inspect ~root object_names (Ok (Store_fs.Regular "{}"));
        check_inspect ~root local_names (Ok Store_fs.Missing);
        check_write "existing directories" (Ok ())
          (Posix.ensure_dir ~root [ ".sinter"; "objects"; "ab" ]);
        check_write "existing object" (Error Store_fs.Target_exists)
          (Posix.write_new_object ~root object_names "{}");
        check_write "absent local file" (Error Store_fs.Target_missing)
          (Posix.delete_regular_file ~root local_names);
        check_unchanged "the read-only store" before (whole base))

let read_only_store_refuses_new_files () =
  if not as_root then
    with_trees ~outside:empty_outside ~tree:read_only_store (fun ~base ~root ->
        let before = whole base in
        let refused label result =
          match result with
          | Error (Store_fs.System { error = Unix.EACCES; _ }) -> ()
          | other ->
              Alcotest.failf "%s: %s" label
                (match other with
                | Ok () -> "Ok"
                | Error error -> show_write_error error)
        in
        refused "new object"
          (Posix.write_new_object ~root (objects @ [ "ab"; "other.json" ]) "{}");
        refused "new local file"
          (Posix.write_local_file ~root local_names "state");
        refused "deletion" (Posix.delete_regular_file ~root object_names);
        check_unchanged "the read-only store" before (whole base))

let ensure_dir_creates_missing_directories () =
  with_trees ~outside:empty_outside ~tree:(Dir []) (fun ~base:_ ~root ->
      check_write "first" (Ok ())
        (Posix.ensure_dir ~root [ ".sinter"; "local"; "x" ]);
      check_inspect ~root [ ".sinter"; "local"; "x" ] (Ok Store_fs.Directory);
      check_write "again" (Ok ())
        (Posix.ensure_dir ~root [ ".sinter"; "local"; "x" ]))

let symbolic_links_are_refused () =
  let cases =
    [
      ( "symbolic link .sinter",
        Dir [ (".sinter", Link "../outside") ],
        Error (Store_fs.Ancestor_not_directory [ ".sinter" ]),
        Error (Store_fs.Ancestor_not_directory [ ".sinter" ]),
        Error (Store_fs.Ancestor_not_directory [ ".sinter" ]) );
      ( "symbolic link parent",
        store_tree
          [
            ("objects", Dir [ ("ab", Link "../../../outside") ]);
            ("local", Dir [ ("sinter", Link "../../../outside") ]);
          ],
        Error (Store_fs.Ancestor_not_directory [ ".sinter"; "objects"; "ab" ]),
        Error (Store_fs.Ancestor_not_directory [ ".sinter"; "local"; "sinter" ]),
        Error (Store_fs.Ancestor_not_directory [ ".sinter"; "local"; "sinter" ])
      );
      ( "symbolic link target",
        store_tree
          [
            ( "objects",
              Dir
                [
                  ( "ab",
                    Dir [ ("cdef.json", Link "../../../../outside/secret") ] );
                ] );
            ( "local",
              Dir
                [
                  ( "sinter",
                    Dir [ ("state.json", Link "../../../../outside/secret") ] );
                ] );
          ],
        Error Store_fs.Target_exists,
        Error Store_fs.Target_not_regular,
        Error Store_fs.Target_not_regular );
    ]
  in
  List.iter
    (fun (label, tree, new_object, local, delete) ->
      with_trees ~outside:empty_outside ~tree (fun ~base ~root ->
          let before = whole base in
          check_write (label ^ ": new object") new_object
            (Posix.write_new_object ~root object_names "{}");
          check_write (label ^ ": local file") local
            (Posix.write_local_file ~root local_names "state");
          check_write (label ^ ": deletion") delete
            (Posix.delete_regular_file ~root local_names);
          check_unchanged label before (whole base)))
    cases

let directories_and_fifos_are_refused () =
  List.iter
    (fun (label, node, ensured) ->
      with_trees ~outside:empty_outside
        ~tree:
          (store_tree
             [
               ("objects", Dir [ ("ab", Dir [ ("cdef.json", node) ]) ]);
               ("local", Dir [ ("sinter", Dir [ ("state.json", node) ]) ]);
             ])
        (fun ~base ~root ->
          let before = whole base in
          check_write (label ^ ": new object") (Error Store_fs.Target_exists)
            (Posix.write_new_object ~root object_names "{}");
          check_write (label ^ ": local file")
            (Error Store_fs.Target_not_regular)
            (Posix.write_local_file ~root local_names "state");
          check_write (label ^ ": deletion") (Error Store_fs.Target_not_regular)
            (Posix.delete_regular_file ~root local_names);
          check_write (label ^ ": directory") ensured
            (Posix.ensure_dir ~root local_names);
          check_unchanged label before (whole base)))
    [
      ("directory", Dir [ ("x", File "kept") ], Ok ());
      ( "FIFO",
        Fifo,
        Error
          (Store_fs.Ancestor_not_directory
             [ ".sinter"; "local"; "sinter"; "state.json" ]) );
    ]

let write_new_object_creates_each_directory () =
  with_trees ~outside:empty_outside ~tree:(Dir []) (fun ~base ~root ->
      let before = outside_store base in
      check_write "new object" (Ok ())
        (Posix.write_new_object ~root object_names "{\"a\":1}");
      check_inspect ~root object_names (Ok (Store_fs.Regular "{\"a\":1}"));
      check_unchanged "outside .sinter" before (outside_store base))

let write_new_object_keeps_an_existing_file () =
  with_trees ~outside:empty_outside ~tree:(object_tree (File "old"))
    (fun ~base ~root ->
      let before = whole base in
      check_write "differing object" (Error Store_fs.Target_exists)
        (Posix.write_new_object ~root object_names "new");
      check_write "equal object" (Error Store_fs.Target_exists)
        (Posix.write_new_object ~root object_names "old");
      check_unchanged "the store" before (whole base))

let names_outside_the_store_are_refused () =
  with_trees ~outside:empty_outside
    ~tree:(Dir [ ("a", File "x") ])
    (fun ~base ~root ->
      let before = whole base in
      List.iter
        (fun names ->
          check_write
            ("new object " ^ show_names names)
            (Error Store_fs.Not_in_store)
            (Posix.write_new_object ~root names "{}"))
        [
          [ ".sinter"; "objects" ];
          [ ".sinter"; "local"; "x" ];
          [ "a"; "objects"; "x" ];
          [ ".sinter"; "objects"; ".." ];
          [ ".sinter"; "objects"; "a/b" ];
        ];
      List.iter
        (fun names ->
          check_write
            ("local file " ^ show_names names)
            (Error Store_fs.Not_in_store)
            (Posix.write_local_file ~root names "x");
          check_write
            ("deletion " ^ show_names names)
            (Error Store_fs.Not_in_store)
            (Posix.delete_regular_file ~root names))
        [ []; [ ".sinter" ]; [ "a" ]; [ "a"; "b" ]; [ ".sinter"; "." ] ];
      List.iter
        (fun names ->
          check_write
            ("local file " ^ show_names names)
            (Error Store_fs.Not_in_store)
            (Posix.write_local_file ~root names "x"))
        [
          [ ".sinter"; "local" ];
          [ ".sinter"; "objects"; "ab"; "x" ];
          [ ".sinter"; "x"; "y" ];
          [ ".sinter"; "local"; "." ];
        ];
      List.iter
        (fun names ->
          check_write
            ("directory " ^ show_names names)
            (Error Store_fs.Not_in_store)
            (Posix.ensure_dir ~root names))
        [ []; [ "a" ]; [ ".sinter"; "" ]; [ ".sinter"; "x\000" ] ];
      check_unchanged "the tree" before (whole base))

let entries root names =
  List.sort String.compare
    (Array.to_list (Sys.readdir (List.fold_left ( / ) root names)))

let write_local_file_replaces_a_regular_file () =
  with_trees ~outside:empty_outside
    ~tree:
      (store_tree
         [ ("local", Dir [ ("sinter", Dir [ ("state.json", File "old") ]) ]) ])
    (fun ~base ~root ->
      let before = outside_store base in
      check_write "replace" (Ok ())
        (Posix.write_local_file ~root local_names "new");
      check_inspect ~root local_names (Ok (Store_fs.Regular "new"));
      check_write "create" (Ok ())
        (Posix.write_local_file ~root [ ".sinter"; "local"; "x"; "y" ] "");
      check_inspect ~root
        [ ".sinter"; "local"; "x"; "y" ]
        (Ok (Store_fs.Regular ""));
      Alcotest.(check (list string))
        "no temporary file" [ "state.json" ]
        (entries root [ ".sinter"; "local"; "sinter" ]);
      check_unchanged "outside .sinter" before (outside_store base))

let delete_regular_file_removes_only_a_regular_file () =
  with_trees ~outside:empty_outside ~tree:(object_tree (File "{}"))
    (fun ~base ~root ->
      let before = outside_store base in
      check_write "deletion" (Ok ())
        (Posix.delete_regular_file ~root object_names);
      check_inspect ~root object_names (Ok Store_fs.Missing);
      check_write "again" (Error Store_fs.Target_missing)
        (Posix.delete_regular_file ~root object_names);
      check_write "absent directory"
        (Error (Store_fs.Ancestor_missing [ ".sinter"; "local" ]))
        (Posix.delete_regular_file ~root local_names);
      check_inspect ~root [ ".sinter"; "local" ] (Ok Store_fs.Missing);
      check_unchanged "outside .sinter" before (outside_store base))

let open_descriptors () = Array.length (Sys.readdir "/dev/fd")

let each_call_closes_its_descriptors () =
  with_trees ~outside:empty_outside ~tree:(object_tree (File "{}"))
    (fun ~base:_ ~root ->
      let before = open_descriptors () in
      for _ = 1 to 20 do
        ignore (Posix.inspect ~root object_names);
        ignore (Posix.inspect ~root [ ".sinter"; "objects"; "ab"; "x"; "y" ]);
        ignore (Posix.ensure_dir ~root [ ".sinter"; "local"; "d" ]);
        ignore (Posix.write_new_object ~root object_names "{}");
        ignore (Posix.write_local_file ~root local_names "x");
        ignore (Posix.delete_regular_file ~root local_names)
      done;
      Alcotest.(check int) "open descriptors" before (open_descriptors ()))

let name_gen = Gen.oneof_list [ ".sinter"; "objects"; "local"; "a"; "b" ]
let names_gen = Gen.list_size (Gen.int_range 1 4) name_gen

let node_gen =
  Gen.fix (fun self depth ->
      let leaves =
        [
          (3, Gen.map (fun c -> File c) (Gen.oneof_list [ ""; "x"; "{}" ]));
          ( 2,
            Gen.map
              (fun target -> Link target)
              (Gen.oneof_list
                 [ "../outside"; "../../outside/secret"; "a"; "missing"; "/" ])
          );
          (1, Gen.return Fifo);
        ]
      in
      if depth = 0 then Gen.oneof_weighted leaves
      else
        Gen.oneof_weighted
          (( 4,
             Gen.map
               (fun entries ->
                 Dir (List.sort_uniq (fun (a, _) (b, _) -> compare a b) entries))
               (Gen.list_size (Gen.int_bound 3)
                  (Gen.pair name_gen (self (depth - 1)))) )
          :: leaves))

let tree_gen =
  Gen.map
    (fun entries ->
      Dir (List.sort_uniq (fun (a, _) (b, _) -> compare a b) entries))
    (Gen.list_size (Gen.int_bound 3) (Gen.pair name_gen (node_gen 3)))

type operation =
  | Ensure of string list
  | New_object of string list * string
  | Local of string list * string
  | Delete of string list

let operation_gen =
  let bytes = Gen.oneof_list [ ""; "x"; "{}" ] in
  Gen.oneof
    [
      Gen.map (fun names -> Ensure (".sinter" :: names)) names_gen;
      Gen.map2
        (fun names bytes -> New_object (".sinter" :: "objects" :: names, bytes))
        names_gen bytes;
      Gen.map2
        (fun names bytes -> Local (".sinter" :: "local" :: names, bytes))
        names_gen bytes;
      Gen.map (fun names -> Delete (".sinter" :: names)) names_gen;
    ]

let rec show_node = function
  | Dir entries ->
      "{"
      ^ String.concat "; "
          (List.map (fun (name, node) -> name ^ ": " ^ show_node node) entries)
      ^ "}"
  | File content -> Printf.sprintf "%S" content
  | Link target -> "-> " ^ target
  | Fifo -> "fifo"
  | Mode (mode, node) -> Printf.sprintf "%o %s" mode (show_node node)

let show_operation = function
  | Ensure names -> "ensure_dir " ^ show_names names
  | New_object (names, bytes) ->
      Printf.sprintf "write_new_object %s %S" (show_names names) bytes
  | Local (names, bytes) ->
      Printf.sprintf "write_local_file %s %S" (show_names names) bytes
  | Delete names -> "delete_regular_file " ^ show_names names

let expected_by_inspection ~root operation =
  let inspect names = Posix.inspect ~root names in
  let ancestors names =
    List.filteri (fun i _ -> i < List.length names - 1) names
  in
  let rec first_blocked names =
    match List.rev names with
    | [] -> None
    | _ :: _ -> (
        match first_blocked (ancestors names) with
        | Some blocked -> Some blocked
        | None -> (
            match inspect names with
            | Ok
                ( Store_fs.Regular _ | Store_fs.Symbolic_link
                | Store_fs.Other_kind ) ->
                Some names
            | _ -> None))
  in
  match operation with
  | Ensure names -> (
      match first_blocked names with
      | Some blocked -> Error (Store_fs.Ancestor_not_directory blocked)
      | None -> Ok ())
  | New_object (names, _) | Local (names, _) | Delete names -> (
      match first_blocked (ancestors names) with
      | Some blocked -> Error (Store_fs.Ancestor_not_directory blocked)
      | None -> (
          match (operation, inspect names) with
          | New_object _, Ok Store_fs.Missing -> Ok ()
          | New_object _, _ -> Error Store_fs.Target_exists
          | Local _, Ok (Store_fs.Missing | Store_fs.Regular _) -> Ok ()
          | Local _, _ -> Error Store_fs.Target_not_regular
          | Delete _, Ok (Store_fs.Regular _) -> Ok ()
          | Delete _, Ok Store_fs.Missing ->
              let rec missing_ancestor prefix = function
                | [] | [ _ ] -> Error Store_fs.Target_missing
                | name :: rest -> (
                    let here = prefix @ [ name ] in
                    match inspect here with
                    | Ok Store_fs.Missing ->
                        Error (Store_fs.Ancestor_missing here)
                    | _ -> missing_ancestor here rest)
              in
              missing_ancestor [] names
          | Delete _, _ -> Error Store_fs.Target_not_regular
          | Ensure _, _ -> Ok ()))

let apply ~root = function
  | Ensure names -> Posix.ensure_dir ~root names
  | New_object (names, bytes) -> Posix.write_new_object ~root names bytes
  | Local (names, bytes) -> Posix.write_local_file ~root names bytes
  | Delete names -> Posix.delete_regular_file ~root names

let rec temporaries path =
  match Unix.lstat path with
  | { Unix.st_kind = Unix.S_DIR; _ } ->
      List.concat_map
        (fun name ->
          if String.starts_with ~prefix:".sinter-temp-" name then
            [ path / name ]
          else temporaries (path / name))
        (Array.to_list (Sys.readdir path))
  | _ -> []

let operations_follow_their_inspection =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count:300
       ~name:"a store call answers as the inspection of its names predicts"
       ~print:(fun ((tree, store), operation) ->
         Printf.sprintf "%s with .sinter %s: %s" (show_node tree)
           (show_node store) (show_operation operation))
       (Gen.pair (Gen.pair tree_gen (node_gen 3)) operation_gen)
       (fun ((tree, store), operation) ->
         let tree =
           match tree with
           | Dir entries ->
               Dir
                 ((".sinter", store)
                 :: List.filter (fun (name, _) -> name <> ".sinter") entries)
           | other -> other
         in
         with_trees ~outside:empty_outside ~tree (fun ~base ~root ->
             let expected = expected_by_inspection ~root operation in
             let before = outside_store base in
             let actual = apply ~root operation in
             let after =
               match (operation, actual) with
               | (New_object (names, bytes) | Local (names, bytes)), Ok () ->
                   Posix.inspect ~root names = Ok (Store_fs.Regular bytes)
               | Delete names, Ok () ->
                   Posix.inspect ~root names = Ok Store_fs.Missing
               | Ensure names, Ok () ->
                   Posix.inspect ~root names = Ok Store_fs.Directory
               | _, Error _ -> true
             in
             if actual <> expected then
               QCheck2.Test.fail_reportf "expected %s, got %s"
                 (match expected with
                 | Ok () -> "Ok"
                 | Error e -> show_write_error e)
                 (match actual with
                 | Ok () -> "Ok"
                 | Error e -> show_write_error e);
             after
             && outside_store base = before
             && temporaries (base / "tree") = [])))

module Fake = struct
  type node = Directory_node | File_node of string | Link_node | Fifo_node

  type call =
    | Open_root
    | Open_directory of string list
    | Open_file of string list
    | Kind of string list
    | File_kind of string list
    | Content of string list
    | Close of string list
    | Mkdir of string list
    | Create of string list
    | Write of string list
    | Rename of string list * string list
    | Unlink of string list

  let files : (string list, node) Hashtbl.t = Hashtbl.create 16
  let opened : (int, string list) Hashtbl.t = Hashtbl.create 16
  let next = ref 3
  let double_closes = ref 0
  let calls = ref []
  let fault = ref (fun (_ : call) -> ())
  let chunk = ref max_int
  let open_kind = ref None

  let reset ?(on = fun _ -> ()) ?(most = max_int) ?seen nodes =
    Hashtbl.reset files;
    Hashtbl.reset opened;
    next := 3;
    double_closes := 0;
    calls := [];
    fault := on;
    chunk := most;
    open_kind := seen;
    Hashtbl.replace files [] Directory_node;
    List.iter (fun (path, node) -> Hashtbl.replace files path node) nodes

  let fail error = raise (Unix.Unix_error (error, "fake", ""))

  let happen call =
    calls := call :: !calls;
    !fault call

  let path_of descr =
    match Hashtbl.find_opt opened descr with
    | Some path -> path
    | None -> fail Unix.EBADF

  let open_path path =
    let descr = !next in
    incr next;
    Hashtbl.replace opened descr path;
    descr

  let child directory name = path_of directory @ [ name ]

  let unlinks () =
    List.rev
      (List.filter_map (function Unlink path -> Some path | _ -> None) !calls)

  let creates () =
    List.rev
      (List.filter_map (function Create path -> Some path | _ -> None) !calls)

  let temporaries () =
    Hashtbl.fold
      (fun path _ found ->
        match List.rev path with
        | last :: _ when String.starts_with ~prefix:".sinter-temp-" last ->
            path :: found
        | _ -> found)
      files []
end

module Fake_calls = struct
  type descr = int
  type kind = Directory | Regular_file | Symbolic_link | Other_kind

  let open_root _ =
    Fake.happen Fake.Open_root;
    Fake.open_path []

  let open_directory directory name =
    let path = Fake.child directory name in
    Fake.happen (Fake.Open_directory path);
    match Hashtbl.find_opt Fake.files path with
    | Some Fake.Directory_node -> Fake.open_path path
    | Some Fake.Link_node -> Fake.fail Unix.ELOOP
    | Some (Fake.File_node _ | Fake.Fifo_node) -> Fake.fail Unix.ENOTDIR
    | None -> Fake.fail Unix.ENOENT

  let open_file directory name =
    let path = Fake.child directory name in
    Fake.happen (Fake.Open_file path);
    match Hashtbl.find_opt Fake.files path with
    | Some Fake.Link_node -> Fake.fail Unix.ELOOP
    | Some _ -> Fake.open_path path
    | None -> Fake.fail Unix.ENOENT

  let kind directory name =
    let path = Fake.child directory name in
    Fake.happen (Fake.Kind path);
    match Hashtbl.find_opt Fake.files path with
    | Some Fake.Directory_node -> Directory
    | Some (Fake.File_node _) -> Regular_file
    | Some Fake.Link_node -> Symbolic_link
    | Some Fake.Fifo_node -> Other_kind
    | None -> Fake.fail Unix.ENOENT

  let file_kind file =
    let path = Fake.path_of file in
    Fake.happen (Fake.File_kind path);
    match (!Fake.open_kind, Hashtbl.find_opt Fake.files path) with
    | Some kind, _ -> kind
    | None, Some Fake.Directory_node -> Unix.S_DIR
    | None, Some Fake.Fifo_node -> Unix.S_FIFO
    | None, _ -> Unix.S_REG

  let content file =
    let path = Fake.path_of file in
    Fake.happen (Fake.Content path);
    match Hashtbl.find_opt Fake.files path with
    | Some (Fake.File_node bytes) -> bytes
    | _ -> Fake.fail Unix.EISDIR

  let close file =
    match Hashtbl.find_opt Fake.opened file with
    | None ->
        incr Fake.double_closes;
        Fake.fail Unix.EBADF
    | Some path ->
        Hashtbl.remove Fake.opened file;
        Fake.happen (Fake.Close path)

  let mkdir_at directory name =
    let path = Fake.child directory name in
    Fake.happen (Fake.Mkdir path);
    if Hashtbl.mem Fake.files path then Fake.fail Unix.EEXIST
    else Hashtbl.replace Fake.files path Fake.Directory_node

  let create_at directory name =
    let path = Fake.child directory name in
    Fake.happen (Fake.Create path);
    if Hashtbl.mem Fake.files path then Fake.fail Unix.EEXIST
    else (
      Hashtbl.replace Fake.files path (Fake.File_node "");
      Fake.open_path path)

  let single_write file bytes offset length =
    let path = Fake.path_of file in
    Fake.happen (Fake.Write path);
    if offset < 0 || length < 1 || offset + length > String.length bytes then
      invalid_arg "single_write";
    let count = min !Fake.chunk length in
    (match Hashtbl.find_opt Fake.files path with
    | Some (Fake.File_node before) ->
        Hashtbl.replace Fake.files path
          (Fake.File_node (before ^ String.sub bytes offset count))
    | _ -> Fake.fail Unix.EBADF);
    count

  let rename_at directory source target =
    let from = Fake.child directory source in
    let into = Fake.child directory target in
    Fake.happen (Fake.Rename (from, into));
    match
      (Hashtbl.find_opt Fake.files from, Hashtbl.find_opt Fake.files into)
    with
    | None, _ -> Fake.fail Unix.ENOENT
    | Some _, Some Fake.Directory_node -> Fake.fail Unix.EISDIR
    | Some node, _ ->
        Hashtbl.remove Fake.files from;
        Hashtbl.replace Fake.files into node

  let unlink_at directory name =
    let path = Fake.child directory name in
    Fake.happen (Fake.Unlink path);
    match Hashtbl.find_opt Fake.files path with
    | None -> Fake.fail Unix.ENOENT
    | Some Fake.Directory_node -> Fake.fail Unix.EPERM
    | Some _ -> Hashtbl.remove Fake.files path

  let eilseq = 1001
  let estale = 1002
  let enotsup = 1003
end

module Faked = Store_fs.Make (Fake_calls)

let fails error = raise (Unix.Unix_error (error, "fake", ""))
let fault_at target error call = if call = target then raise error

let check_descriptors () =
  Alcotest.(check int) "open descriptors" 0 (Hashtbl.length Fake.opened);
  Alcotest.(check int) "double closes" 0 !Fake.double_closes

let content_at path =
  match Hashtbl.find_opt Fake.files path with
  | Some (Fake.File_node bytes) -> Some bytes
  | _ -> None

let check_content label expected path =
  Alcotest.(check (option string)) label expected (content_at path)

let faked_names = [ "a"; "b" ]

let faked_nodes =
  [ ([ "a" ], Fake.Directory_node); (faked_names, Fake.File_node "x") ]

let unix error = Unix.Unix_error (error, "fake", "")

let cannot_read_errors =
  Unix.
    [
      EACCES;
      EPERM;
      EIO;
      ENXIO;
      ENODEV;
      ETIMEDOUT;
      ECONNABORTED;
      ECONNRESET;
      ENOTCONN;
      ENETDOWN;
      ENETRESET;
      ENETUNREACH;
      EHOSTUNREACH;
      ENOSYS;
      EOPNOTSUPP;
      EUNKNOWNERR Fake_calls.estale;
      EUNKNOWNERR Fake_calls.enotsup;
    ]

let stopped limit names = Error (Store_fs.Stopped { limit; names })
let failed names error = Error (Store_fs.Failed { names; error })

let inspect_cases =
  let target = Fake.Kind faked_names in
  List.map
    (fun error -> (target, unix error, Ok Store_fs.Missing))
    Unix.[ ENOENT; ENAMETOOLONG; EINVAL; EUNKNOWNERR Fake_calls.eilseq ]
  @ List.map
      (fun error -> (target, unix error, Ok Store_fs.Cannot_read))
      cannot_read_errors
  @ [
      (target, unix Unix.EMFILE, stopped Store_fs.Descriptors faked_names);
      (target, unix Unix.ENFILE, stopped Store_fs.Descriptors faked_names);
      (target, unix Unix.ENOMEM, stopped Store_fs.Memory faked_names);
      (target, Out_of_memory, stopped Store_fs.Memory faked_names);
      (target, unix Unix.EOVERFLOW, stopped Store_fs.File_size faked_names);
      (target, unix Unix.EBADF, failed faked_names Unix.EBADF);
      ( target,
        unix (Unix.EUNKNOWNERR 4242),
        failed faked_names (Unix.EUNKNOWNERR 4242) );
      (Fake.Kind [ "a" ], unix Unix.ENOENT, Ok Store_fs.Missing);
      ( Fake.Kind [ "a" ],
        unix (Unix.EUNKNOWNERR Fake_calls.eilseq),
        Ok Store_fs.Missing );
      (Fake.Kind [ "a" ], unix Unix.EACCES, Ok Store_fs.Cannot_read);
      (Fake.Kind [ "a" ], unix Unix.EMFILE, stopped Store_fs.Descriptors [ "a" ]);
      (Fake.Kind [ "a" ], unix Unix.EBADF, failed [ "a" ] Unix.EBADF);
      (Fake.Open_directory [ "a" ], unix Unix.EACCES, Ok Store_fs.Cannot_read);
      ( Fake.Open_directory [ "a" ],
        unix Unix.ENFILE,
        stopped Store_fs.Descriptors [ "a" ] );
      ( Fake.Open_root,
        unix Unix.ENAMETOOLONG,
        stopped Store_fs.Pathname_length [] );
      (Fake.Open_root, unix Unix.EACCES, Ok Store_fs.Cannot_read);
      (Fake.Open_root, unix Unix.ENOENT, failed [] Unix.ENOENT);
      (Fake.Open_file faked_names, unix Unix.EIO, Ok Store_fs.Cannot_read);
      ( Fake.Open_file faked_names,
        unix Unix.EMFILE,
        stopped Store_fs.Descriptors faked_names );
      (Fake.File_kind faked_names, unix Unix.EIO, Ok Store_fs.Cannot_read);
      ( Fake.File_kind faked_names,
        unix Unix.ENOMEM,
        stopped Store_fs.Memory faked_names );
      ( Fake.Content faked_names,
        unix Unix.EOVERFLOW,
        stopped Store_fs.File_size faked_names );
      (Fake.Content faked_names, unix Unix.EIO, Ok Store_fs.Cannot_read);
      (Fake.Close faked_names, unix Unix.EIO, Ok (Store_fs.Regular "x"));
      (Fake.Close [ "a" ], unix Unix.EIO, Ok (Store_fs.Regular "x"));
    ]

let show_call = function
  | Fake.Open_root -> "open_root"
  | Fake.Open_directory path -> "open_directory " ^ show_names path
  | Fake.Open_file path -> "open_file " ^ show_names path
  | Fake.Kind path -> "kind " ^ show_names path
  | Fake.File_kind path -> "file_kind " ^ show_names path
  | Fake.Content path -> "content " ^ show_names path
  | Fake.Close path -> "close " ^ show_names path
  | Fake.Mkdir path -> "mkdir_at " ^ show_names path
  | Fake.Create path -> "create_at " ^ show_names path
  | Fake.Write path -> "single_write " ^ show_names path
  | Fake.Rename (from, into) ->
      "rename_at " ^ show_names from ^ " " ^ show_names into
  | Fake.Unlink path -> "unlink_at " ^ show_names path

let inspect_classifies_each_error_of_a_call () =
  Fake.reset faked_nodes;
  Alcotest.check inspection "no fault" (Ok (Store_fs.Regular "x"))
    (Faked.inspect ~root:"r" faked_names);
  check_descriptors ();
  List.iter
    (fun (call, error, expected) ->
      Fake.reset ~on:(fault_at call error) faked_nodes;
      Alcotest.check inspection
        (show_call call ^ ": " ^ Printexc.to_string error)
        expected
        (Faked.inspect ~root:"r" faked_names);
      check_descriptors ())
    inspect_cases

let inspect_takes_the_kind_of_the_open_file () =
  List.iter
    (fun (seen, expected) ->
      Fake.reset ~seen faked_nodes;
      Alcotest.check inspection "the kind once open" expected
        (Faked.inspect ~root:"r" faked_names);
      check_descriptors ())
    [
      (Unix.S_DIR, Ok Store_fs.Directory);
      (Unix.S_FIFO, Ok Store_fs.Other_kind);
      (Unix.S_LNK, Ok Store_fs.Other_kind);
      (Unix.S_REG, Ok (Store_fs.Regular "x"));
    ]

let faked_object = [ ".sinter"; "objects"; "ab"; "cd.json" ]

let write_new_object_writes_each_short_write () =
  Fake.reset ~most:2 [];
  check_write "write" (Ok ())
    (Faked.write_new_object ~root:"r" faked_object "abcdefg");
  check_content "the content" (Some "abcdefg") faked_object;
  Alcotest.(check int)
    "writes" 4
    (List.length
       (List.filter (function Fake.Write _ -> true | _ -> false) !Fake.calls));
  Alcotest.(check (list (list string))) "removals" [] (Fake.unlinks ());
  check_descriptors ()

let write_new_object_removes_a_partial_file () =
  List.iter
    (fun (label, call, error) ->
      Fake.reset ~most:1 ~on:(fault_at call (unix error)) [];
      check_write label
        (Error (Store_fs.System { names = faked_object; error }))
        (Faked.write_new_object ~root:"r" faked_object "{}");
      check_content label None faked_object;
      Alcotest.(check (list (list string)))
        label [ faked_object ] (Fake.unlinks ());
      check_descriptors ())
    [
      ("a failed write", Fake.Write faked_object, Unix.ENOSPC);
      ("a failed close", Fake.Close faked_object, Unix.EIO);
    ];
  let writes = ref 0 in
  Fake.reset ~most:1
    ~on:(function
      | Fake.Write _ ->
          incr writes;
          if !writes = 2 then raise Exit
      | _ -> ())
    [];
  (match Faked.write_new_object ~root:"r" faked_object "{}" with
  | _ -> Alcotest.fail "the exception of the write does not leave the call"
  | exception Exit -> ());
  check_content "an exception" None faked_object;
  Alcotest.(check (list (list string)))
    "an exception" [ faked_object ] (Fake.unlinks ());
  check_descriptors ()

let write_new_object_reports_a_failed_create () =
  Fake.reset ~on:(fault_at (Fake.Create faked_object) (unix Unix.EACCES)) [];
  check_write "create"
    (Error (Store_fs.System { names = faked_object; error = Unix.EACCES }))
    (Faked.write_new_object ~root:"r" faked_object "{}");
  Alcotest.(check (list (list string))) "removals" [] (Fake.unlinks ());
  check_descriptors ()

let faked_local = [ ".sinter"; "local"; "s"; "state.json" ]
let faked_local_parent = [ ".sinter"; "local"; "s" ]

let faked_local_nodes =
  [
    ([ ".sinter" ], Fake.Directory_node);
    ([ ".sinter"; "local" ], Fake.Directory_node);
    (faked_local_parent, Fake.Directory_node);
    (faked_local, Fake.File_node "old");
  ]

let is_temporary = function
  | Fake.Create path -> path <> faked_local
  | _ -> false

let write_local_file_retries_a_taken_name () =
  let first = ref true in
  Fake.reset
    ~on:(fun call ->
      if is_temporary call && !first then (
        first := false;
        fails Unix.EEXIST))
    faked_local_nodes;
  check_write "write" (Ok ())
    (Faked.write_local_file ~root:"r" faked_local "new");
  check_content "the content" (Some "new") faked_local;
  (match Fake.creates () with
  | [ taken; free ] ->
      Alcotest.(check bool) "distinct names" false (taken = free);
      Alcotest.(check (list string))
        "the directory of the first name" faked_local_parent
        (List.filteri (fun i _ -> i < 3) taken)
  | creates ->
      Alcotest.failf "creates: %s"
        (String.concat ", " (List.map show_names creates)));
  Alcotest.(check (list (list string))) "removals" [] (Fake.unlinks ());
  Alcotest.(check (list (list string))) "temporaries" [] (Fake.temporaries ());
  check_descriptors ()

let write_local_file_removes_its_temporary_file () =
  List.iter
    (fun (label, matches, error) ->
      Fake.reset ~most:2
        ~on:(fun call -> if matches call then fails error)
        faked_local_nodes;
      check_write label
        (Error (Store_fs.System { names = faked_local; error }))
        (Faked.write_local_file ~root:"r" faked_local "new");
      check_content label (Some "old") faked_local;
      (match Fake.unlinks () with
      | [ removed ] ->
          Alcotest.(check bool) label true (Fake.creates () = [ removed ])
      | removed ->
          Alcotest.failf "%s: removals %s" label
            (String.concat ", " (List.map show_names removed)));
      Alcotest.(check (list (list string))) label [] (Fake.temporaries ());
      check_descriptors ())
    [
      ( "a failed write",
        (function Fake.Write _ -> true | _ -> false),
        Unix.ENOSPC );
      ( "a failed close",
        (function
        | Fake.Close path -> List.mem (Fake.Create path) !Fake.calls
        | _ -> false),
        Unix.EIO );
      ( "a failed rename",
        (function Fake.Rename _ -> true | _ -> false),
        Unix.EXDEV );
    ]

let write_local_file_removes_nothing_after_a_rename () =
  Fake.reset ~most:2 faked_local_nodes;
  check_write "write" (Ok ())
    (Faked.write_local_file ~root:"r" faked_local "abcde");
  check_content "the content" (Some "abcde") faked_local;
  Alcotest.(check (list (list string))) "removals" [] (Fake.unlinks ());
  Alcotest.(check (list (list string))) "temporaries" [] (Fake.temporaries ());
  check_descriptors ()

let write_local_file_reports_failed_calls () =
  Fake.reset
    ~on:(fun call -> if is_temporary call then fails Unix.EACCES)
    faked_local_nodes;
  (match Faked.write_local_file ~root:"r" faked_local "new" with
  | Error (Store_fs.System { names; error = Unix.EACCES }) ->
      Alcotest.(check (list string))
        "the directory of the temporary file" faked_local_parent
        (List.filteri (fun i _ -> i < 3) names);
      Alcotest.(check int) "names" 4 (List.length names)
  | Ok () -> Alcotest.fail "the create gives Ok"
  | Error error -> Alcotest.failf "the create gives %s" (show_write_error error));
  check_descriptors ();
  Fake.reset
    ~on:(fault_at (Fake.Kind faked_local) (unix Unix.EIO))
    faked_local_nodes;
  check_write "kind"
    (Error (Store_fs.System { names = faked_local; error = Unix.EIO }))
    (Faked.write_local_file ~root:"r" faked_local "new");
  check_content "the content" (Some "old") faked_local;
  check_descriptors ()

let ensure_dir_accepts_a_directory_made_meanwhile () =
  Fake.reset
    ~on:(function
      | Fake.Mkdir path ->
          Hashtbl.replace Fake.files path Fake.Directory_node;
          fails Unix.EEXIST
      | _ -> ())
    [];
  check_write "race" (Ok ()) (Faked.ensure_dir ~root:"r" [ ".sinter"; "x" ]);
  check_descriptors ();
  List.iter
    (fun (call, error, names) ->
      Fake.reset
        ~on:(fault_at call (unix error))
        [ ([ ".sinter" ], Fake.Directory_node) ];
      check_write (show_call call)
        (Error (Store_fs.System { names; error }))
        (Faked.ensure_dir ~root:"r" [ ".sinter"; "x" ]);
      check_descriptors ())
    [
      (Fake.Mkdir [ ".sinter"; "x" ], Unix.EACCES, [ ".sinter"; "x" ]);
      (Fake.Kind [ ".sinter" ], Unix.EIO, [ ".sinter" ]);
      (Fake.Open_directory [ ".sinter" ], Unix.EMFILE, [ ".sinter" ]);
      (Fake.Open_root, Unix.ENOENT, []);
    ]

let delete_regular_file_reports_failed_calls () =
  List.iter
    (fun (call, error) ->
      Fake.reset ~on:(fault_at call (unix error)) faked_local_nodes;
      check_write (show_call call)
        (Error (Store_fs.System { names = faked_local; error }))
        (Faked.delete_regular_file ~root:"r" faked_local);
      check_content "the content" (Some "old") faked_local;
      check_descriptors ())
    [
      (Fake.Kind faked_local, Unix.EIO); (Fake.Unlink faked_local, Unix.EACCES);
    ]

let tests =
  [
    Alcotest.test_case "inspect gives each kind of file" `Quick
      inspect_gives_each_kind;
    Alcotest.test_case "inspect rejects names that are not entry names" `Quick
      inspect_rejects_names_that_are_not_entry_names;
    Alcotest.test_case "inspect of a missing root fails" `Quick
      inspect_of_a_missing_root_fails;
    Alcotest.test_case "inspect without permission cannot read" `Quick
      inspect_without_permission_cannot_read;
    Alcotest.test_case "a read-only store gives the answers of a no-op" `Quick
      read_only_store_gives_no_op_answers;
    Alcotest.test_case "a read-only store refuses new files" `Quick
      read_only_store_refuses_new_files;
    Alcotest.test_case "ensure_dir creates missing directories" `Quick
      ensure_dir_creates_missing_directories;
    Alcotest.test_case "symbolic links are refused" `Quick
      symbolic_links_are_refused;
    Alcotest.test_case "directories and FIFOs are refused" `Quick
      directories_and_fifos_are_refused;
    Alcotest.test_case "write_new_object creates each directory" `Quick
      write_new_object_creates_each_directory;
    Alcotest.test_case "write_new_object keeps an existing file" `Quick
      write_new_object_keeps_an_existing_file;
    Alcotest.test_case "names outside the store are refused" `Quick
      names_outside_the_store_are_refused;
    Alcotest.test_case "write_local_file replaces a regular file" `Quick
      write_local_file_replaces_a_regular_file;
    Alcotest.test_case "delete_regular_file removes only a regular file" `Quick
      delete_regular_file_removes_only_a_regular_file;
    Alcotest.test_case "each call closes its descriptors" `Quick
      each_call_closes_its_descriptors;
    operations_follow_their_inspection;
    Alcotest.test_case "inspect classifies each error of a call" `Quick
      inspect_classifies_each_error_of_a_call;
    Alcotest.test_case "inspect takes the kind of the open file" `Quick
      inspect_takes_the_kind_of_the_open_file;
    Alcotest.test_case "write_new_object writes each short write" `Quick
      write_new_object_writes_each_short_write;
    Alcotest.test_case "write_new_object removes a partial file" `Quick
      write_new_object_removes_a_partial_file;
    Alcotest.test_case "write_new_object reports a failed create" `Quick
      write_new_object_reports_a_failed_create;
    Alcotest.test_case "write_local_file retries a taken name" `Quick
      write_local_file_retries_a_taken_name;
    Alcotest.test_case "write_local_file removes its temporary file" `Quick
      write_local_file_removes_its_temporary_file;
    Alcotest.test_case "write_local_file removes nothing after a rename" `Quick
      write_local_file_removes_nothing_after_a_rename;
    Alcotest.test_case "write_local_file reports failed calls" `Quick
      write_local_file_reports_failed_calls;
    Alcotest.test_case "ensure_dir accepts a directory made meanwhile" `Quick
      ensure_dir_accepts_a_directory_made_meanwhile;
    Alcotest.test_case "delete_regular_file reports failed calls" `Quick
      delete_regular_file_reports_failed_calls;
  ]
