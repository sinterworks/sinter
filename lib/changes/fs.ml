(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type kind =
  | Directory
  | Regular_file of { executable : bool }
  | Symbolic_link
  | Other_kind

(* @satisfies changes#follow-no-working-tree-links@r1
   The root directory of a working tree opens for reading only; it is the top
   level that git gives, so no name on its pathname is a file of the working
   tree. *)
external open_root : string -> Unix.file_descr = "sinter_changes_open_root"

(* @satisfies changes#{follow-no-working-tree-links@r1, keep-working-tree-files-unchanged@r1}
   Each name of the relative path opens for reading only, relative to the
   directory before it, and the open fails when the name is a symbolic link
   or not a directory. *)
external open_directory : Unix.file_descr -> string -> Unix.file_descr
  = "sinter_changes_open_directory"

(* @satisfies changes#{follow-no-working-tree-links@r1, keep-working-tree-files-unchanged@r1}
   The kind of each entry and its owner execute bit come from the entry
   itself, not from the file that a symbolic link leads to, and the listing
   reads the directory without a change to it. *)
external list_codes : Unix.file_descr -> (string * int) list
  = "sinter_changes_list"

(* @satisfies changes#follow-no-working-tree-links@r1
   The target bytes of a symbolic link come from the link itself, and no file
   is resolved through the target. *)
external read_link : Unix.file_descr -> string -> string
  = "sinter_changes_read_link"

(* @satisfies changes#{follow-no-working-tree-links@r1, keep-working-tree-files-unchanged@r1}
   The file opens for reading only, the open fails when the name is a
   symbolic link, the open does not wait for another process to open a pipe,
   and the content is read only when the open file is a regular file. *)
external read_file : Unix.file_descr -> string -> string option
  = "sinter_changes_read_file"

let rec again f x =
  try f x with Unix.Unix_error (Unix.EINTR, _, _) -> again f x

let of_code = function
  | 0 -> Directory
  | 1 -> Regular_file { executable = false }
  | 2 -> Regular_file { executable = true }
  | 3 -> Symbolic_link
  | _ -> Other_kind

let open_root = again open_root
let open_directory root = again (open_directory root)

let list directory =
  List.map
    (fun (name, code) -> (name, of_code code))
    (again list_codes directory)

let read_link directory = again (read_link directory)
let read_file directory = again (read_file directory)

let with_directory root path f =
  let directory = open_directory root path in
  Fun.protect ~finally:(fun () -> Unix.close directory) (fun () -> f directory)
