(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(* @cites file-read-calls *)

open Sinter_text

type outcome =
  | Invalid
  | Found of Text.t
  | No_file
  | Symbolic_link
  | Not_a_regular_file
  | Not_utf_8
  | Cannot_read

type kind = Calls.kind = Directory | Regular_file | Symbolic_link | Other_kind

type limit = Store_fs.limit =
  | Descriptors
  | Memory
  | File_size
  | Pathname_length

type failure =
  | Stopped of { limit : limit; names : string list }
  | Failed of { names : string list; error : Unix.error }
  | Changed of string list

module Tree = struct
  type 'a file =
    | Directory of 'a entry list
    | Regular_file of 'a
    | Symbolic_link
    | Other_kind
    | Unread_directory
    | Unread_file

  and 'a entry = { name : string; file : 'a file }
end

type content_failure =
  | Not_entry_names
  | No_content_file
  | Content_symbolic_link
  | Not_regular
  | Cannot_take of string list

module Store_fs = Store_fs

module type SYSTEM = sig
  type descr

  val open_root : string -> descr
  val open_directory : descr -> string -> descr
  val open_file : descr -> string -> descr
  val kind : descr -> string -> kind
  val check_search : descr -> unit
  val listing : descr -> string list
  val is_regular_file : descr -> bool
  val content : descr -> string
  val close : descr -> unit
  val eilseq : int
  val estale : int
  val enotsup : int
end

module Walk (S : SYSTEM) = struct
  type miss = Absent | Link | Not_regular_file | Unread of string list

  type step =
    | Done of (string, miss) result
    | Enter of {
        directory : S.descr;
        path : string list;
        name : string;
        rest : string list;
      }

  type taken = Content of string | Not_regular_open | Call_error of Unix.error

  exception Stop of failure

  (* @satisfies conformance#end-runs-at-limits@r1
     A stop at a limit of the program's own raises [Stop], so the call takes
     no further byte and makes no further call of the system other than the
     close of each open descriptor; [read], [content], and the walks catch it
     only to give [Error] with that limit and the names of the file where the
     call stopped, and no other result. *)
  let stop names limit = raise (Stop (Stopped { limit; names }))
  let close descr = try S.close descr with Unix.Unix_error _ -> ()
  let closing descr f = Fun.protect ~finally:(fun () -> close descr) f

  let call f =
    match f () with
    | value -> Ok value
    | exception Unix.Unix_error (error, _, _) -> Error error
    | exception Out_of_memory -> Error Unix.ENOMEM

  (* @satisfies conformance#{report-missing-parts@r1, end-runs-at-limits@r1}
     A refused permission, an input or output error, or a call that the system
     or a file system does not support makes the content of the call a missing
     part, which the caller reports by its names; no free file descriptor, no
     memory, and a file too large to read whole stop the read at a limit of the
     program's own, at the names of the file of the call; every other error
     gives no result and is no report of a missing part. *)
  (* @satisfies files#read-file@r1
     A call that the system or a file system does not support makes the part
     that the call takes a part that the directory tree lacks, not a stop at a
     limit of the program's own. *)
  let missing names = function
    | Unix.EACCES | Unix.EPERM | Unix.EIO | Unix.ENXIO | Unix.ENODEV
    | Unix.ETIMEDOUT | Unix.ECONNABORTED | Unix.ECONNRESET | Unix.ENOTCONN
    | Unix.ENETDOWN | Unix.ENETRESET | Unix.ENETUNREACH | Unix.EHOSTUNREACH
    | Unix.ENOSYS | Unix.EOPNOTSUPP ->
        ()
    | Unix.EUNKNOWNERR code when code = S.estale || code = S.enotsup -> ()
    | Unix.EMFILE | Unix.ENFILE -> stop names Descriptors
    | Unix.ENOMEM -> stop names Memory
    | Unix.EOVERFLOW -> stop names File_size
    | error -> raise (Stop (Failed { names; error }))

  let unread ~names ~part error =
    missing names error;
    Error (Unread part)

  (* @satisfies files#read-file@r1
     A name that is not there, or that the system or the file system does not
     accept as one entry name, names no directory entry; it is no failure of the
     system and no limit of the program's own. *)
  let rejects_name = function
    | Unix.ENOENT | Unix.ENAMETOOLONG | Unix.EINVAL -> true
    | Unix.EUNKNOWNERR code -> code = S.eilseq
    | _ -> false

  (* @satisfies files#{read-file@r1, read-only-named-files@r1, avoid-blocking-on-special-files@r1}
     Bytes come only from the last file, and only when it is still a regular
     file once open, and the bytes are the whole content. *)
  (* @satisfies packs#read-only-pack-files@r1
     The read takes the content of a file only when the open file is still a
     regular file. *)
  let read_file directory name =
    match call (fun () -> S.open_file directory name) with
    | Error error -> Call_error error
    | Ok file -> (
        closing file @@ fun () ->
        match call (fun () -> S.is_regular_file file) with
        | Error error -> Call_error error
        | Ok false -> Not_regular_open
        | Ok true -> (
            match call (fun () -> S.content file) with
            | Error error -> Call_error error
            | Ok bytes -> Content bytes))

  (* @satisfies files#{read-file@r1, follow-no-symbolic-links@r1, read-only-named-files@r1, avoid-blocking-on-special-files@r1}
     For path segment k, the cases of the file-read result apply in their
     order: no search or read permission for directory k, a name that the
     listing of directory k does not hold byte for byte, a symbolic link, a
     file that is not a directory before the last path segment, and a last
     path segment that is not a regular file each end the read before any open
     of that file; the read enters only a directory before the last path
     segment.
     When the read cannot take the search permission, the listing, or the kind
     of a name of a directory, or the content of the last file, because the
     system refuses a permission, reports an input or output error, or does not
     support the call, that part is a missing part, which gives "cannot
     read". *)
  let step directory path name rest =
    let names = path @ [ name ] in
    match call (fun () -> S.check_search directory) with
    | Error error -> Done (unread ~names:path ~part:path error)
    | Ok () -> (
        match call (fun () -> S.listing directory) with
        | Error error -> Done (unread ~names:path ~part:path error)
        | Ok listing when not (List.mem name listing) -> Done (Error Absent)
        | Ok _ -> (
            match call (fun () -> S.kind directory name) with
            | Error error when rejects_name error -> Done (Error Absent)
            | Error error -> Done (unread ~names ~part:path error)
            | Ok kind -> (
                match (kind, rest) with
                | Symbolic_link, _ -> Done (Error Link)
                | (Regular_file | Other_kind), _ :: _ -> Done (Error Absent)
                | (Directory | Other_kind), [] -> Done (Error Not_regular_file)
                | Regular_file, [] -> (
                    match read_file directory name with
                    | Content bytes -> Done (Ok bytes)
                    | Not_regular_open -> Done (Error Not_regular_file)
                    | Call_error error -> Done (unread ~names ~part:names error)
                    )
                | Directory, next :: rest -> (
                    match call (fun () -> S.open_directory directory name) with
                    | Error error -> Done (unread ~names ~part:names error)
                    | Ok directory ->
                        Enter { directory; path = names; name = next; rest }))))

  let rec descend directory path name rest =
    match closing directory (fun () -> step directory path name rest) with
    | Done result -> result
    | Enter { directory; path; name; rest } -> descend directory path name rest

  (* @satisfies conformance#end-runs-at-limits@r1
     A pathname of the root that is too long for the system stops the read at
     a limit of the program's own, at the root. *)
  let take root name rest =
    match call (fun () -> S.open_root root) with
    | Error Unix.ENAMETOOLONG -> stop [] Pathname_length
    | Error error -> unread ~names:[] ~part:[] error
    | Ok directory -> descend directory [] name rest

  (* @satisfies files#{read-file@r1, read-only-named-files@r1, gain-no-privileges@r1}
     A text that is not a valid path gives "invalid" before any call of the
     system; a content that is not valid UTF-8 gives "not UTF-8", and only
     "found" carries a text, the text of the whole content; every call runs
     with the user IDs, the group IDs, and the privileges that the process
     has. *)
  (* @satisfies files#read-file@r1
     "Cannot read", given once, is the report of the missing parts that the
     result needs. *)
  (* @satisfies conformance#end-runs-at-limits@r1
     A read that stops at a limit of the program's own gives an error in place
     of an outcome, so it gives none of the results and no text. *)
  let read ~root text =
    match Sinter_paths.Path.of_text text with
    | Error _ -> Ok Invalid
    | Ok path -> (
        let names = List.map Text.encode (Sinter_paths.Path.segments path) in
        match names with
        | [] -> Ok Invalid
        | name :: rest -> (
            match take root name rest with
            | exception Stop failure -> Error failure
            | Error Absent -> Ok No_file
            | Error Link -> Ok Symbolic_link
            | Error Not_regular_file -> Ok Not_a_regular_file
            | Error (Unread _) -> Ok Cannot_read
            | Ok bytes -> (
                match Text.decode bytes with
                | Ok text -> Ok (Found text)
                | Error (Text.Invalid_utf_8 _) -> Ok Not_utf_8)))

  let entry_name name =
    name <> "" && name <> "." && name <> ".."
    && not (String.exists (fun c -> c = '/' || c = '\000') name)

  let content ~root names =
    match names with
    | name :: rest when List.for_all entry_name names -> (
        match take root name rest with
        | exception Stop failure -> Error failure
        | Ok bytes -> Ok (Ok bytes)
        | Error Absent -> Ok (Error No_content_file)
        | Error Link -> Ok (Error Content_symbolic_link)
        | Error Not_regular_file -> Ok (Error Not_regular)
        | Error (Unread part) -> Ok (Error (Cannot_take part)))
    | _ -> Ok (Error Not_entry_names)

  type 'a frame = {
    descr : S.descr;
    name : string;
    names : string list;
    mutable pending : string list;
    mutable entries : 'a Tree.entry list;
  }

  (* @satisfies packs#{follow-no-pack-links@r1, read-only-pack-files@r1}
     The kind of each name comes from [kind] before any open of its file; only
     a directory opens, by [open_directory], and the walk hands only a regular
     file to the reading of its content, so no symbolic link and no file of
     another kind opens. *)
  (* @satisfies conformance#report-missing-parts@r1
     A directory whose listing, or the kind of one of whose names, the walk cannot
     take, because the system refuses a permission, reports an input or output
     error, or does not support the call, is one missing part, which the walk
     marks once at its place; the walk keeps none of its entries and goes on with the rest of
     the tree, so a caller can give each thing that does not need that part. *)
  let traverse ~root regular =
    let stack = ref [] in
    let rec loop frame below =
      match frame.pending with
      | [] -> pop below frame (Tree.Directory (List.rev frame.entries))
      | name :: rest -> (
          frame.pending <- rest;
          let names = name :: frame.names in
          match call (fun () -> S.kind frame.descr name) with
          | Error error ->
              missing (List.rev names) error;
              pop below frame Tree.Unread_directory
          | Ok Directory -> (
              match call (fun () -> S.open_directory frame.descr name) with
              | Error error ->
                  missing (List.rev names) error;
                  add frame below name Tree.Unread_directory
              | Ok descr -> enter descr name names (frame :: below))
          | Ok Regular_file ->
              add frame below name (regular frame.descr name names)
          | Ok Symbolic_link -> add frame below name Tree.Symbolic_link
          | Ok Other_kind -> add frame below name Tree.Other_kind)
    and pop below frame file =
      stack := below;
      close frame.descr;
      match below with
      | [] -> file
      | parent :: above -> add parent above frame.name file
    and add frame below name file =
      frame.entries <- { Tree.name; file } :: frame.entries;
      loop frame below
    and enter descr name names below =
      let frame = { descr; name; names; pending = []; entries = [] } in
      stack := frame :: below;
      match call (fun () -> S.listing descr) with
      | Error error ->
          missing (List.rev names) error;
          pop below frame Tree.Unread_directory
      | Ok listing ->
          frame.pending <-
            List.sort String.compare
              (List.filter (fun name -> name <> "." && name <> "..") listing);
          loop frame below
    in
    let close_all () =
      List.iter (fun frame -> close frame.descr) !stack;
      stack := []
    in
    Fun.protect ~finally:close_all @@ fun () ->
    match
      match call (fun () -> S.open_root root) with
      | Error Unix.ENAMETOOLONG -> stop [] Pathname_length
      | Error error ->
          missing [] error;
          Tree.Unread_directory
      | Ok descr -> enter descr "" [] []
    with
    | file -> Ok file
    | exception Stop failure -> Error failure

  let walk ~root = traverse ~root (fun _ _ _ -> Tree.Regular_file ())

  (* @satisfies conformance#report-missing-parts@r1
     A regular file whose content the walk cannot take, because the system
     refuses a permission, reports an input or output error, or does not
     support the call, is one missing part, which the walk marks at its place,
     and the walk goes on. *)
  let walk_contents ~root value =
    traverse ~root (fun directory name names ->
        match read_file directory name with
        | Content bytes -> Tree.Regular_file (value bytes)
        | Call_error error ->
            missing (List.rev names) error;
            Tree.Unread_file
        | Not_regular_open -> raise (Stop (Changed (List.rev names))))
end

module Real = Walk (Calls.System)

let read = Real.read
let walk = Real.walk
let walk_contents = Real.walk_contents
let content = Real.content
