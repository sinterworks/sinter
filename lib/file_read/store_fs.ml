(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(* @cites file-read-calls *)

type limit = Descriptors | Memory | File_size | Pathname_length

type inspected =
  | Regular of string
  | Missing
  | Directory
  | Symbolic_link
  | Other_kind
  | Blocked_ancestor of string list
  | Cannot_read

type failure =
  | Invalid_names
  | Stopped of { limit : limit; names : string list }
  | Failed of { names : string list; error : Unix.error }

type write_error =
  | Not_in_store
  | Ancestor_not_directory of string list
  | Ancestor_missing of string list
  | Target_exists
  | Target_missing
  | Target_not_regular
  | System of { names : string list; error : Unix.error }

module type S = sig
  val inspect : root:string -> string list -> (inspected, failure) result
  val ensure_dir : root:string -> string list -> (unit, write_error) result

  val write_new_object :
    root:string -> string list -> string -> (unit, write_error) result

  val write_local_file :
    root:string -> string list -> string -> (unit, write_error) result

  val delete_regular_file :
    root:string -> string list -> (unit, write_error) result
end

module Posix = struct
  module System = Calls.System

  let close descr = try System.close descr with Unix.Unix_error _ -> ()
  let closing descr f = Fun.protect ~finally:(fun () -> close descr) f

  let call f =
    match f () with
    | value -> Ok value
    | exception Unix.Unix_error (error, _, _) -> Error error
    | exception Out_of_memory -> Error Unix.ENOMEM

  let is_entry_name name =
    name <> "" && name <> "." && name <> ".."
    && not (String.exists (fun c -> c = '/' || c = '\000') name)

  let rejects_name = function
    | Unix.ENOENT | Unix.ENAMETOOLONG | Unix.EINVAL -> true
    | Unix.EUNKNOWNERR code -> code = System.eilseq
    | _ -> false

  let classify names = function
    | Unix.EACCES | Unix.EPERM | Unix.EIO | Unix.ENXIO | Unix.ENODEV
    | Unix.ETIMEDOUT | Unix.ECONNABORTED | Unix.ECONNRESET | Unix.ENOTCONN
    | Unix.ENETDOWN | Unix.ENETRESET | Unix.ENETUNREACH | Unix.EHOSTUNREACH
    | Unix.ENOSYS | Unix.EOPNOTSUPP ->
        Ok Cannot_read
    | Unix.EUNKNOWNERR code when code = System.estale || code = System.enotsup
      ->
        Ok Cannot_read
    | Unix.EMFILE | Unix.ENFILE ->
        Error (Stopped { limit = Descriptors; names })
    | Unix.ENOMEM -> Error (Stopped { limit = Memory; names })
    | Unix.EOVERFLOW -> Error (Stopped { limit = File_size; names })
    | error -> Error (Failed { names; error })

  let read_regular names file =
    match call (fun () -> System.again Unix.LargeFile.fstat file) with
    | Error error -> classify names error
    | Ok { st_kind = Unix.S_REG; _ } -> (
        match call (fun () -> System.content file) with
        | Ok bytes -> Ok (Regular bytes)
        | Error error -> classify names error)
    | Ok { st_kind = Unix.S_DIR; _ } -> Ok Directory
    | Ok _ -> Ok Other_kind

  let target directory names name =
    match call (fun () -> System.kind directory name) with
    | Error error when rejects_name error -> Ok Missing
    | Error error -> classify names error
    | Ok Calls.Directory -> Ok Directory
    | Ok Calls.Symbolic_link -> Ok Symbolic_link
    | Ok Calls.Other_kind -> Ok Other_kind
    | Ok Calls.Regular_file -> (
        match call (fun () -> System.open_file directory name) with
        | Error error -> classify names error
        | Ok file -> closing file (fun () -> read_regular names file))

  let ancestor directory names name =
    match call (fun () -> System.kind directory name) with
    | Error error when rejects_name error -> `Done (Ok Missing)
    | Error error -> `Done (classify names error)
    | Ok Calls.Directory -> (
        match call (fun () -> System.open_directory directory name) with
        | Ok inner -> `Enter inner
        | Error error -> `Done (classify names error))
    | Ok (Calls.Regular_file | Calls.Symbolic_link | Calls.Other_kind) ->
        `Done (Ok (Blocked_ancestor names))

  let rec descend directory above name rest =
    let names = above @ [ name ] in
    match rest with
    | [] -> closing directory (fun () -> target directory names name)
    | next :: rest -> (
        match closing directory (fun () -> ancestor directory names name) with
        | `Done result -> result
        | `Enter inner -> descend inner names next rest)

  let inspect ~root names =
    match names with
    | name :: rest when List.for_all is_entry_name names -> (
        match call (fun () -> System.open_root root) with
        | Error Unix.ENAMETOOLONG ->
            Error (Stopped { limit = Pathname_length; names = [] })
        | Error error -> classify [] error
        | Ok directory -> descend directory [] name rest)
    | _ -> Error Invalid_names

  let system names f =
    match call f with
    | Ok value -> Ok value
    | Error error -> Error (System { names; error })

  let enter ~create directory names name =
    let open_inner () = System.open_directory directory name in
    match call (fun () -> System.kind directory name) with
    | Ok Calls.Directory -> system names open_inner
    | Ok (Calls.Regular_file | Calls.Symbolic_link | Calls.Other_kind) ->
        Error (Ancestor_not_directory names)
    | Error Unix.ENOENT when create -> (
        match call (fun () -> Calls.again (Calls.mkdir_at directory) name) with
        | Ok () | Error Unix.EEXIST -> system names open_inner
        | Error error -> Error (System { names; error }))
    | Error Unix.ENOENT -> Error (Ancestor_missing names)
    | Error error -> Error (System { names; error })

  let open_directories ~create ~root names =
    let rec walk directory above = function
      | [] -> Ok directory
      | name :: rest -> (
          let names = above @ [ name ] in
          match
            closing directory (fun () -> enter ~create directory names name)
          with
          | Ok inner -> walk inner names rest
          | Error error -> Error error)
    in
    match system [] (fun () -> System.open_root root) with
    | Ok directory -> walk directory [] names
    | Error error -> Error error

  let in_store ~least names =
    match names with
    | ".sinter" :: _ ->
        List.length names >= least && List.for_all is_entry_name names
    | _ -> false

  let with_parent ~create ~least ~root names action =
    match List.rev names with
    | last :: reversed when in_store ~least names -> (
        let parent = List.rev reversed in
        match open_directories ~create ~root parent with
        | Ok directory ->
            closing directory (fun () -> action directory parent last)
        | Error error -> Error error)
    | _ -> Error Not_in_store

  let ensure_dir ~root names =
    if in_store ~least:1 names then
      match open_directories ~create:true ~root names with
      | Ok directory ->
          close directory;
          Ok ()
      | Error error -> Error error
    else Error Not_in_store

  let write_all file bytes =
    let length = String.length bytes in
    let rec from offset =
      if offset < length then
        from
          (offset
          + Calls.again
              (fun () ->
                Unix.single_write_substring file bytes offset (length - offset))
              ())
    in
    from 0

  let write_and_close file bytes =
    let closed = ref false in
    Fun.protect
      ~finally:(fun () -> if not !closed then close file)
      (fun () ->
        match call (fun () -> write_all file bytes) with
        | Error error -> Error error
        | Ok () ->
            closed := true;
            call (fun () -> System.close file))

  let remove directory name =
    ignore (call (fun () -> Calls.again (Calls.unlink_at directory) name))

  let write_new_object ~root names bytes =
    match names with
    | ".sinter" :: "objects" :: _ ->
        with_parent ~create:true ~least:3 ~root names (fun directory _ last ->
            match
              call (fun () -> Calls.again (Calls.create_at directory) last)
            with
            | Error Unix.EEXIST -> Error Target_exists
            | Error error -> Error (System { names; error })
            | Ok file -> (
                match write_and_close file bytes with
                | Ok () -> Ok ()
                | Error error ->
                    remove directory last;
                    Error (System { names; error })))
    | _ -> Error Not_in_store

  let temporary directory parent =
    let rec create attempt =
      let name = Printf.sprintf ".sinter-temp-%d-%d" (Unix.getpid ()) attempt in
      match call (fun () -> Calls.again (Calls.create_at directory) name) with
      | Error Unix.EEXIST -> create (attempt + 1)
      | Error error -> Error (System { names = parent @ [ name ]; error })
      | Ok file -> Ok (name, file)
    in
    create 0

  let replace directory parent names last bytes =
    match temporary directory parent with
    | Error error -> Error error
    | Ok (name, file) ->
        let renamed = ref false in
        Fun.protect
          ~finally:(fun () -> if not !renamed then remove directory name)
          (fun () ->
            match write_and_close file bytes with
            | Error error -> Error (System { names; error })
            | Ok () -> (
                match
                  call (fun () ->
                      Calls.again (Calls.rename_at directory name) last)
                with
                | Ok () ->
                    renamed := true;
                    Ok ()
                | Error error -> Error (System { names; error })))

  let write_local_file ~root names bytes =
    with_parent ~create:true ~least:2 ~root names (fun directory parent last ->
        match call (fun () -> System.kind directory last) with
        | Ok Calls.Regular_file | Error Unix.ENOENT ->
            replace directory parent names last bytes
        | Ok (Calls.Directory | Calls.Symbolic_link | Calls.Other_kind) ->
            Error Target_not_regular
        | Error error -> Error (System { names; error }))

  let delete_regular_file ~root names =
    with_parent ~create:false ~least:2 ~root names (fun directory _ last ->
        match call (fun () -> System.kind directory last) with
        | Error Unix.ENOENT -> Error Target_missing
        | Error error -> Error (System { names; error })
        | Ok (Calls.Directory | Calls.Symbolic_link | Calls.Other_kind) ->
            Error Target_not_regular
        | Ok Calls.Regular_file ->
            system names (fun () ->
                Calls.again (Calls.unlink_at directory) last))
end
