(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(* @cites file-read-calls *)

type kind = Directory | Regular_file | Symbolic_link | Other_kind

external open_root : string -> Unix.file_descr = "sinter_file_read_open_root"

(* @satisfies files#{follow-no-symbolic-links@r1, keep-directory-trees-unchanged@r1}
   A directory opens for reading only, relative to the directory before it, and the
   open fails when the name is a symbolic link. *)
(* @satisfies packs#{follow-no-pack-links@r1, keep-packs-unchanged@r1}
   A directory of a pack opens for reading only, relative to the directory that
   holds it, and the open fails when the name is a symbolic link. *)
external open_directory : Unix.file_descr -> string -> Unix.file_descr
  = "sinter_file_read_open_directory"

(* @satisfies files#{follow-no-symbolic-links@r1, avoid-blocking-on-special-files@r1, keep-directory-trees-unchanged@r1}
   The last file opens for reading only, fails when it is a symbolic link,
   and does not wait for another process to open a pipe. *)
(* @satisfies packs#{follow-no-pack-links@r1, read-only-pack-files@r1, keep-packs-unchanged@r1}
   A regular file of a pack opens for reading only, fails when it is a
   symbolic link, and does not wait for another process to open a pipe. *)
external open_file : Unix.file_descr -> string -> Unix.file_descr
  = "sinter_file_read_open_file"

(* @satisfies files#follow-no-symbolic-links@r1
   The file type of a name comes from the name itself, not from the file that
   a symbolic link leads to. *)
(* @satisfies packs#follow-no-pack-links@r1
   The kind of a file of a pack comes from the name itself, not from the file
   that a symbolic link leads to. *)
external kind_code : Unix.file_descr -> string -> int
  = "sinter_file_read_kind_at"

(* @satisfies files#read-file@r1
   The check of the search permission uses the effective IDs. When the system
   does not support that check, the check looks up "." in the directory, which
   needs the same search permission and follows no symbolic link, so a missing
   search permission still gives its error, and the lack of support for the
   first check makes no part of the directory tree a missing part. *)
external check_search : Unix.file_descr -> unit
  = "sinter_file_read_check_search"

external listing : Unix.file_descr -> string list = "sinter_file_read_list"
external eilseq : unit -> int = "sinter_file_read_eilseq" [@@noalloc]
external estale : unit -> int = "sinter_file_read_estale" [@@noalloc]
external enotsup : unit -> int = "sinter_file_read_enotsup" [@@noalloc]

module System = struct
  type descr = Unix.file_descr

  (* @satisfies conformance#report-missing-parts@r1
     A call that a signal interrupts runs again, so the content that a later
     attempt takes is no missing part. *)
  let rec again f x =
    try f x with Unix.Unix_error (Unix.EINTR, _, _) -> again f x

  let open_root = again open_root
  let open_directory directory = again (open_directory directory)
  let open_file directory = again (open_file directory)

  (* @satisfies files#read-file@r1
     The file type of a file gives the kind of that file: a file of the type
     directory is a directory, a file of the type regular file is a regular file,
     a file of the type symbolic link is a symbolic link, and a file of each
     other type is a file of another kind. *)
  let kind directory name =
    match again (kind_code directory) name with
    | 0 -> Directory
    | 1 -> Regular_file
    | 2 -> Symbolic_link
    | _ -> Other_kind

  let check_search = again check_search
  let listing = again listing

  (* @satisfies files#{read-file@r1, read-only-named-files@r1}
     The open last file counts as a regular file only when its file type is
     regular file. *)
  let is_regular_file file =
    (again Unix.LargeFile.fstat file).st_kind = Unix.S_REG

  (* @satisfies conformance#report-missing-parts@r1
     The content comes from reads of the system up to the end of the file, so
     a read that fails gives the error of the system, which tells a missing
     part from a stop at a limit of the program's own. *)
  let content file =
    let size = (again Unix.LargeFile.fstat file).st_size in
    let buffer =
      Buffer.create
        (Int64.to_int (Int64.min size (Int64.of_int Sys.max_string_length)))
    in
    let chunk =
      Bytes.create
        (65536
        [@mutaml.skip
          "Unix.read takes at most 65536 bytes in one call, so a larger chunk \
           makes the same reads, and the loop adds every byte that each read \
           gives"])
    in
    let rec fill () =
      match again (Unix.read file chunk 0) (Bytes.length chunk) with
      | 0 -> Buffer.contents buffer
      | count ->
          Buffer.add_subbytes buffer chunk 0 count;
          fill ()
    in
    fill ()

  let close = Unix.close
  let eilseq = eilseq ()
  let estale = estale ()
  let enotsup = enotsup ()
end

let again = System.again

external mkdir_at : Unix.file_descr -> string -> unit
  = "sinter_store_fs_mkdir_at"

external create_at : Unix.file_descr -> string -> Unix.file_descr
  = "sinter_store_fs_create_at"

external rename_at : Unix.file_descr -> string -> string -> unit
  = "sinter_store_fs_rename_at"

external unlink_at : Unix.file_descr -> string -> unit
  = "sinter_store_fs_unlink_at"
