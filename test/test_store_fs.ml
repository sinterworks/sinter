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
        (fun names bytes -> Local (".sinter" :: names, bytes))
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
  ]
