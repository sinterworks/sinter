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

module type CALLS = sig
  type descr
  type kind = Directory | Regular_file | Symbolic_link | Other_kind

  val open_root : string -> descr
  val open_directory : descr -> string -> descr
  val open_file : descr -> string -> descr
  val kind : descr -> string -> kind
  val file_kind : descr -> Unix.file_kind
  val content : descr -> string
  val close : descr -> unit
  val mkdir_at : descr -> string -> unit
  val create_at : descr -> string -> descr
  val single_write : descr -> string -> int -> int -> int
  val rename_at : descr -> string -> string -> unit
  val unlink_at : descr -> string -> unit
  val eilseq : int
  val estale : int
  val enotsup : int
end

module Make (C : CALLS) = struct
  let close descr = try C.close descr with Unix.Unix_error _ -> ()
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
    | Unix.EUNKNOWNERR code -> code = C.eilseq
    | _ -> false

  let classify names = function
    | Unix.EACCES | Unix.EPERM | Unix.EIO | Unix.ENXIO | Unix.ENODEV
    | Unix.ETIMEDOUT | Unix.ECONNABORTED | Unix.ECONNRESET | Unix.ENOTCONN
    | Unix.ENETDOWN | Unix.ENETRESET | Unix.ENETUNREACH | Unix.EHOSTUNREACH
    | Unix.ENOSYS | Unix.EOPNOTSUPP ->
        Ok Cannot_read
    | Unix.EUNKNOWNERR code when code = C.estale || code = C.enotsup ->
        Ok Cannot_read
    | Unix.EMFILE | Unix.ENFILE ->
        Error (Stopped { limit = Descriptors; names })
    | Unix.ENOMEM -> Error (Stopped { limit = Memory; names })
    | Unix.EOVERFLOW -> Error (Stopped { limit = File_size; names })
    | error -> Error (Failed { names; error })

  let read_regular names file =
    match call (fun () -> C.file_kind file) with
    | Error error -> classify names error
    | Ok Unix.S_REG -> (
        match call (fun () -> C.content file) with
        | Ok bytes -> Ok (Regular bytes)
        | Error error -> classify names error)
    | Ok Unix.S_DIR -> Ok Directory
    | Ok _ -> Ok Other_kind

  let target directory names name =
    match call (fun () -> C.kind directory name) with
    | Error error when rejects_name error -> Ok Missing
    | Error error -> classify names error
    | Ok C.Directory -> Ok Directory
    | Ok C.Symbolic_link -> Ok Symbolic_link
    | Ok C.Other_kind -> Ok Other_kind
    | Ok C.Regular_file -> (
        match call (fun () -> C.open_file directory name) with
        | Error error -> classify names error
        | Ok file -> closing file (fun () -> read_regular names file))

  let ancestor directory names name =
    match call (fun () -> C.kind directory name) with
    | Error error when rejects_name error -> `Done (Ok Missing)
    | Error error -> `Done (classify names error)
    | Ok C.Directory -> (
        match call (fun () -> C.open_directory directory name) with
        | Ok inner -> `Enter inner
        | Error error -> `Done (classify names error))
    | Ok (C.Regular_file | C.Symbolic_link | C.Other_kind) ->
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
        match call (fun () -> C.open_root root) with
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
    let open_inner () = C.open_directory directory name in
    match call (fun () -> C.kind directory name) with
    | Ok C.Directory -> system names open_inner
    | Ok (C.Regular_file | C.Symbolic_link | C.Other_kind) ->
        Error (Ancestor_not_directory names)
    | Error Unix.ENOENT when create -> (
        match call (fun () -> C.mkdir_at directory name) with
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
    match system [] (fun () -> C.open_root root) with
    | Ok directory -> walk directory [] names
    | Error error -> Error error

  let any_store = function ".sinter" :: _ -> true | _ -> false
  let store_entry = function ".sinter" :: _ :: _ -> true | _ -> false

  let object_entry = function
    | ".sinter" :: "objects" :: _ :: _ -> true
    | _ -> false

  let local_entry = function
    | ".sinter" :: "local" :: _ :: _ -> true
    | _ -> false

  let in_store shape names = shape names && List.for_all is_entry_name names

  let with_parent ~create ~shape ~root names action =
    match List.rev names with
    | last :: reversed when in_store shape names -> (
        let parent = List.rev reversed in
        match open_directories ~create ~root parent with
        | Ok directory ->
            closing directory (fun () -> action directory parent last)
        | Error error -> Error error)
    | _ -> Error Not_in_store

  let ensure_dir ~root names =
    if in_store any_store names then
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
        from (offset + C.single_write file bytes offset (length - offset))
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
            call (fun () -> C.close file))

  let remove directory name =
    ignore (call (fun () -> C.unlink_at directory name))

  let write_new_object ~root names bytes =
    with_parent ~create:true ~shape:object_entry ~root names
      (fun directory _ last ->
        match call (fun () -> C.create_at directory last) with
        | Error Unix.EEXIST -> Error Target_exists
        | Error error -> Error (System { names; error })
        | Ok file ->
            let written = ref false in
            Fun.protect
              ~finally:(fun () -> if not !written then remove directory last)
              (fun () ->
                match write_and_close file bytes with
                | Ok () ->
                    written := true;
                    Ok ()
                | Error error -> Error (System { names; error })))

  let temporary directory parent =
    let rec create attempt =
      let name = Printf.sprintf ".sinter-temp-%d-%d" (Unix.getpid ()) attempt in
      match call (fun () -> C.create_at directory name) with
      | Error Unix.EEXIST -> create (attempt + 1)
      | Error error -> Error (System { names = parent @ [ name ]; error })
      | Ok file -> Ok (name, file)
    in
    create
      (0
      [@mutaml.skip
        "each attempt number gives a name that create_at tries until one is \
         free, and no caller sees the name, so another first number gives the \
         same results"])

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
                match call (fun () -> C.rename_at directory name last) with
                | Ok () ->
                    renamed := true;
                    Ok ()
                | Error error -> Error (System { names; error })))

  let write_local_file ~root names bytes =
    with_parent ~create:true ~shape:local_entry ~root names
      (fun directory parent last ->
        match call (fun () -> C.kind directory last) with
        | Ok C.Regular_file | Error Unix.ENOENT ->
            replace directory parent names last bytes
        | Ok (C.Directory | C.Symbolic_link | C.Other_kind) ->
            Error Target_not_regular
        | Error error -> Error (System { names; error }))

  let delete_regular_file ~root names =
    with_parent ~create:false ~shape:store_entry ~root names
      (fun directory _ last ->
        match call (fun () -> C.kind directory last) with
        | Error Unix.ENOENT -> Error Target_missing
        | Error error -> Error (System { names; error })
        | Ok (C.Directory | C.Symbolic_link | C.Other_kind) ->
            Error Target_not_regular
        | Ok C.Regular_file ->
            system names (fun () -> C.unlink_at directory last))
end

module Posix_calls = struct
  type descr = Unix.file_descr

  type kind = Calls.kind =
    | Directory
    | Regular_file
    | Symbolic_link
    | Other_kind

  let open_root = Calls.System.open_root
  let open_directory = Calls.System.open_directory
  let open_file = Calls.System.open_file
  let kind = Calls.System.kind
  let file_kind file = (Calls.again Unix.LargeFile.fstat file).st_kind
  let content = Calls.System.content
  let close = Calls.System.close
  let mkdir_at directory = Calls.again (Calls.mkdir_at directory)
  let create_at directory = Calls.again (Calls.create_at directory)

  let single_write file bytes offset =
    Calls.again (Unix.single_write_substring file bytes offset)

  let rename_at directory source =
    Calls.again (Calls.rename_at directory source)

  let unlink_at directory = Calls.again (Calls.unlink_at directory)
  let eilseq = Calls.System.eilseq
  let estale = Calls.System.estale
  let enotsup = Calls.System.enotsup
end

module Posix = Make (Posix_calls)
