(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_ontology
module Path = Sinter_paths.Path
module Store_fs = Sinter_file_read.Store_fs

type op =
  | Write_object of Object.t
  | Delete_object of { id : Content_id.t; void : Content_id.t }
  | Write_local of { path : Path.t; bytes : string }
  | Delete_local of Path.t

type step = Create | Unchanged | Replace | Delete | Already_absent

type refusal =
  | Not_stored_kind of Content_id.t
  | Agent_statement of Content_id.t
  | Invalid_timestamp of Content_id.t
  | Void_not_accepted of Content_id.t
  | Delete_not_withdrawn of Content_id.t
  | Not_local_path of Path.t
  | Conflict of Path.t
  | Blocked of { path : Path.t; at : string list }
  | Read_error of { names : string list }
  | Limit of { limit : Store_fs.limit; names : string list }

type failure = { path : Path.t; error : Store_fs.write_error; applied : int }
type op_kind = Object_write | Object_delete | Local_write | Local_delete

let kind = function
  | Write_object _ -> Object_write
  | Delete_object _ -> Object_delete
  | Write_local _ -> Local_write
  | Delete_local _ -> Local_delete

let compare_op a b =
  match (a, b) with
  | Write_object a, Write_object b -> Object.compare a b
  | Delete_object a, Delete_object b -> (
      match Content_id.compare a.id b.id with
      | 0 -> Content_id.compare a.void b.void
      | c -> c)
  | Write_local a, Write_local b -> (
      match Path.compare a.path b.path with
      | 0 -> String.compare a.bytes b.bytes
      | c -> c)
  | Delete_local a, Delete_local b -> Path.compare a b
  | _ -> Stdlib.compare (kind a) (kind b)

let ( let* ) = Result.bind

let rec first = function
  | [] -> Ok ()
  | check :: rest ->
      let* () = check () in
      first rest

let names_of path = List.map Sinter_text.Text.encode (Path.segments path)

let is_statement o =
  match Object.view o with
  | Approval _ | Decline _ | Void _ -> true
  | _ -> false

let ts_ok o =
  match
    Sinter_json.Decode.run
      (Sinter_json.Decode.member "ts" Sinter_json.Decode.string)
      (Object.json o)
  with
  | Ok ts -> Timestamp.is_valid (Sinter_text.Text.encode ts)
  | Error _ -> true

(* @satisfies object-store#write-only-accepted-records@r1
   A batch writes a record only of a kind allowed in `.sinter/objects/`, and
   a statement only when its `ts`, when present, has the narrowed RFC 3339
   form. *)
(* @satisfies object-store#write-no-agent-statements@r1
   In an agent execution, a batch that writes an `"approval"`, a
   `"decline"`, or a `"void"` changes nothing. *)
let check_static ~agent_execution = function
  | Write_object o ->
      let id = Object.content_id o in
      if not (Object_kind.is_stored (Object.kind o)) then
        Error (Not_stored_kind id)
      else if is_statement o && agent_execution then Error (Agent_statement id)
      else if is_statement o && not (ts_ok o) then Error (Invalid_timestamp id)
      else Ok ()
  | Write_local { path; _ } | Delete_local path -> (
      match Store_layout.area path with
      | Local -> Ok ()
      | Store | Outside -> Error (Not_local_path path))
  | Delete_object _ -> Ok ()

let rec prefixes_conflict a b =
  match (a, b) with
  | x :: a, y :: b -> String.equal x y && prefixes_conflict a b
  | _ -> true

let rec adjacent_conflict = function
  | (a, path) :: ((b, _) :: _ as rest) ->
      if prefixes_conflict a b then Error (Conflict path)
      else adjacent_conflict rest
  | [ _ ] | [] -> Ok ()

(* @satisfies object-store#limit-store-deletions@r1
   A batch that writes and deletes one object path, or one local path, or
   that nests one local path inside another, changes nothing. *)
let check_conflicts ops =
  let written =
    List.filter_map
      (function Write_object o -> Some (Object_path.of_object o) | _ -> None)
      ops
  in
  let deleted =
    List.filter_map
      (function
        | Delete_object { id; _ } -> Some (Object_path.of_content_id id)
        | _ -> None)
      ops
  in
  let local =
    List.filter_map
      (function
        | Write_local { path; _ } | Delete_local path -> Some path
        | Write_object _ | Delete_object _ -> None)
      ops
  in
  let* () =
    match
      List.find_opt (fun p -> List.exists (Object_path.equal p) deleted) written
    with
    | Some p -> Error (Conflict (Object_path.to_path p))
    | None -> Ok ()
  in
  adjacent_conflict
    (List.sort
       (fun (a, _) (b, _) -> List.compare String.compare a b)
       (List.map (fun path -> (names_of path, path)) local))

type found = Regular of string | Missing | Not_regular of string list

(* @satisfies object-store#write-no-file-after-read-error@r1
   An inspection that cannot read a file refuses the whole batch before any
   write or deletion. *)
(* @satisfies object-store#write-no-file-after-stop@r1
   An inspection that stops at a limit refuses the whole batch before any
   write or deletion. *)
let found_of names = function
  | Ok (Store_fs.Regular bytes) -> Ok (Regular bytes)
  | Ok Missing -> Ok Missing
  | Ok (Directory | Symbolic_link | Other_kind) -> Ok (Not_regular names)
  | Ok (Blocked_ancestor at) -> Ok (Not_regular at)
  | Ok Cannot_read | Error (Store_fs.Invalid_names | Failed _) ->
      Error (Read_error { names })
  | Error (Stopped { limit; names }) -> Error (Limit { limit; names })

let valid_object path bytes id =
  match Store_file.classify (Object_path.to_path path) bytes with
  | Valid x when Content_id.equal (Object.content_id x) id -> Some x
  | _ -> None

let copied_revises x =
  match Object.view x with
  | Approval { revises; _ } | Decline { revises; _ } -> Some revises
  | Extension { edges = Some edges; _ } ->
      Some
        (List.filter_map
           (fun (e : Edge.t) ->
             match e.kind with Revises -> Some e.target | _ -> None)
           edges)
  | _ -> None

let copies revises x =
  match copied_revises x with
  | Some copied -> List.equal Content_id.equal copied revises
  | None -> true

type action = { path : Path.t; step : step; change : change option }

and change =
  | Write_new of string list * string
  | Write_file of string list * string
  | Remove of string list

module Make (Fs : Store_fs.S) = struct
  type prepared = { root : string; actions : action list }

  let inspect ~root names = found_of names (Fs.inspect ~root names)

  let object_at ~root path id =
    let* found = inspect ~root (Object_path.names path) in
    match found with
    | Regular bytes -> Ok (valid_object path bytes id)
    | Missing | Not_regular _ -> Ok None

  (* @satisfies object-store#write-only-accepted-records@r1
     The batch writes a `"void"` only when its withdrawn object stands as a valid
     object file at its object path in the working tree, or nothing stands
     there and the base store holds it, and when the `"void"` copies the
     `revises` edges that the acceptance rule asks it to copy. *)
  let check_void ~root ~base o =
    match Object.view o with
    | Void { withdraws; revises; _ } -> (
        let path = Object_path.of_content_id withdraws in
        let* found = inspect ~root (Object_path.names path) in
        let target =
          match (found, base) with
          | Regular bytes, _ -> valid_object path bytes withdraws
          | Missing, Some base -> (
              match Store.find base path with
              | Some x when Content_id.equal (Object.content_id x) withdraws ->
                  Some x
              | _ -> None)
          | Missing, None | Not_regular _, _ -> None
        in
        match target with
        | Some x when copies revises x -> Ok ()
        | _ -> Error (Void_not_accepted (Object.content_id o)))
    | _ -> Ok ()

  (* @satisfies object-store#write-object-files@r1
     An object path that holds nothing gets a new file, one that holds an
     equal regular file stays unchanged, and every other file at the path or
     at an ancestor blocks the write. *)
  (* @satisfies object-store#keep-store-files-unchanged@r1
     An existing store file is never a target of a write: an equal file stays
     unchanged, and a different file blocks the batch. *)
  let write_object ~root ~base o =
    let* () = check_void ~root ~base o in
    let path = Object_path.of_object o in
    let names = Object_path.names path in
    let bytes = Object.bytes o in
    let* found = inspect ~root names in
    let path = Object_path.to_path path in
    match found with
    | Regular existing when String.equal existing bytes ->
        Ok { path; step = Unchanged; change = None }
    | Missing ->
        Ok { path; step = Create; change = Some (Write_new (names, bytes)) }
    | Regular _ -> Error (Blocked { path; at = names })
    | Not_regular at -> Error (Blocked { path; at })

  (* @satisfies object-store#limit-store-deletions@r1
     The batch deletes a store file only when it is a valid object file of the
     named object and a counting `"void"` of the batch or of the working tree
     withdraws that object. *)
  let delete_object ~root ~persons ~writes ~id ~void =
    let refused = Error (Delete_not_withdrawn id) in
    let path = Object_path.of_content_id id in
    let* target = object_at ~root path id in
    match target with
    | None -> refused
    | Some x -> (
        let* voiding =
          match
            List.find_opt
              (fun o -> Content_id.equal (Object.content_id o) void)
              writes
          with
          | Some v -> Ok (Some v)
          | None -> object_at ~root (Object_path.of_content_id void) void
        in
        match Option.map Object.view voiding with
        | Some (Void { by; withdraws; revises })
          when Content_id.equal withdraws id
               && copies revises x
               && Persons.includes persons by ->
            let names = Object_path.names path in
            Ok
              {
                path = Object_path.to_path path;
                step = Delete;
                change = Some (Remove names);
              }
        | _ -> refused)

  (* @satisfies object-store#limit-store-writes@r1
     Every write and deletion names a path under `.sinter/`, and goes through
     calls that follow no symbolic link. *)
  let local_write ~root path bytes =
    let names = names_of path in
    let* found = inspect ~root names in
    match found with
    | Regular _ ->
        Ok { path; step = Replace; change = Some (Write_file (names, bytes)) }
    | Missing ->
        Ok { path; step = Create; change = Some (Write_file (names, bytes)) }
    | Not_regular at -> Error (Blocked { path; at })

  let local_delete ~root path =
    let names = names_of path in
    let* found = inspect ~root names in
    match found with
    | Regular _ -> Ok { path; step = Delete; change = Some (Remove names) }
    | Missing -> Ok { path; step = Already_absent; change = None }
    | Not_regular at -> Error (Blocked { path; at })

  let action ~root ~base ~persons ~writes = function
    | Write_object o -> write_object ~root ~base o
    | Delete_object { id; void } ->
        delete_object ~root ~persons ~writes ~id ~void
    | Write_local { path; bytes } -> local_write ~root path bytes
    | Delete_local path -> local_delete ~root path

  let prepare ~root ~base ~persons ~agent_execution ops =
    let ops = List.sort_uniq compare_op ops in
    let* () =
      first (List.map (fun op () -> check_static ~agent_execution op) ops)
    in
    let* () = check_conflicts ops in
    let writes =
      List.filter_map (function Write_object o -> Some o | _ -> None) ops
    in
    let* actions =
      List.fold_left
        (fun acc op ->
          let* actions = acc in
          let* action = action ~root ~base ~persons ~writes op in
          Ok (action :: actions))
        (Ok []) ops
    in
    Ok
      {
        root;
        actions =
          List.sort_uniq
            (fun (a : action) b -> Path.compare a.path b.path)
            actions;
      }

  let plan prepared =
    List.map (fun (a : action) -> (a.path, a.step)) prepared.actions

  let run ~root = function
    | Write_new (names, bytes) -> Fs.write_new_object ~root names bytes
    | Write_file (names, bytes) -> Fs.write_local_file ~root names bytes
    | Remove names -> Fs.delete_regular_file ~root names

  (* @satisfies object-store#write-object-files@r1
     The second phase writes before it deletes, and it stops at the first
     error of the system, so a refused write leaves no file for its object
     and changes nothing after it. *)
  let apply prepared =
    let writes, removals =
      List.partition
        (fun (a : action) ->
          match a.change with Some (Remove _) -> false | _ -> true)
        prepared.actions
    in
    List.fold_left
      (fun acc (a : action) ->
        let* applied = acc in
        match a.change with
        | None -> Ok applied
        | Some change -> (
            match run ~root:prepared.root change with
            | Ok () -> Ok (applied + 1)
            | Error error -> Error { path = a.path; error; applied }))
      (Ok 0) (writes @ removals)
    |> Result.map ignore
end
