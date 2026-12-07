(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let ( let* ) = Result.bind

let lines output =
  match List.rev (String.split_on_char '\n' output) with
  | "" :: rest -> List.rev rest
  | all -> List.rev all

let records output =
  match List.rev (String.split_on_char '\000' output) with
  | "" :: rest -> List.rev rest
  | all -> List.rev all

let all f items =
  List.fold_right
    (fun item found ->
      let* found = found in
      let* value = f item in
      Ok (value :: found))
    items (Ok [])

let config output =
  all
    (fun record ->
      match String.index_opt record '\n' with
      | Some newline ->
          Ok
            ( String.sub record 0 newline,
              Some
                (String.sub record (newline + 1)
                   (String.length record - newline - 1)) )
      | None when record <> "" -> Ok (record, None)
      | None -> Error "an empty configuration entry")
    (records output)

let object_id format text =
  match Object_id.of_hex format text with
  | Some id -> Ok id
  | None -> Error ("not an object name: " ^ text)

let refs format output =
  all
    (fun line ->
      match String.split_on_char '\000' line with
      | [ name; target; _; _ ] when target <> "" ->
          Ok (name, Ref_commit.Ref target)
      | [ name; ""; id; "commit" ] ->
          let* id = object_id format id in
          Ok (name, Ref_commit.Commit id)
      | [ name; ""; id; _ ] ->
          let* _ = object_id format id in
          Ok (name, Ref_commit.Other)
      | _ -> Error ("not a ref line: " ^ line))
    (lines output)

type index_line = {
  path : string;
  mode : string;
  id : Object_id.t;
  stage : int;
  skip_worktree : bool;
  assume_unchanged : bool;
}

let index format output =
  all
    (fun record ->
      match String.index_opt record '\t' with
      | None -> Error ("not an index entry: " ^ record)
      | Some tab -> (
          let path =
            String.sub record (tab + 1) (String.length record - tab - 1)
          in
          match String.split_on_char ' ' (String.sub record 0 tab) with
          | [ tag; mode; id; stage ] when String.length tag = 1 -> (
              let* id = object_id format id in
              match int_of_string_opt stage with
              | Some stage when stage >= 0 && stage <= 3 ->
                  let tag = tag.[0] in
                  Ok
                    {
                      path;
                      mode;
                      id;
                      stage;
                      skip_worktree = Char.uppercase_ascii tag = 'S';
                      assume_unchanged = 'a' <= tag && tag <= 'z';
                    }
              | Some _ | None -> Error ("not a stage: " ^ stage))
          | _ -> Error ("not an index entry: " ^ record)))
    (records output)

type header = Missing | Found of { kind : string; size : int }

let header id line =
  match String.split_on_char ' ' line with
  | [ name; "missing" ] when name = Object_id.to_hex id -> Ok Missing
  | [ name; kind; size ] when name = Object_id.to_hex id -> (
      match int_of_string_opt size with
      | Some size when size >= 0 -> Ok (Found { kind; size })
      | Some _ | None -> Error ("not a size: " ^ line))
  | _ -> Error ("not an answer for the object: " ^ line)

let commit format content =
  let header =
    let rec take found = function
      | [] | "" :: _ -> List.rev found
      | line :: rest -> take (line :: found) rest
    in
    take [] (String.split_on_char '\n' content)
  in
  let field prefix line =
    if String.starts_with ~prefix line then
      Some
        (String.sub line (String.length prefix)
           (String.length line - String.length prefix))
    else None
  in
  match header with
  | first :: rest -> (
      match field "tree " first with
      | None -> Error "a commit object with no tree line"
      | Some tree ->
          let* tree = object_id format tree in
          let* parents =
            all (object_id format) (List.filter_map (field "parent ") rest)
          in
          Ok (tree, parents))
  | [] -> Error "an empty commit object"

let tree format content =
  let width = Object_id.hex_length format / 2 in
  let length = String.length content in
  let rec entries at found =
    if at >= length then Ok (List.rev found)
    else
      match String.index_from_opt content at '\000' with
      | Some nul when nul + width < length -> (
          let header = String.sub content at (nul - at) in
          match String.index_opt header ' ' with
          | Some space -> (
              let mode = String.sub header 0 space in
              let name =
                String.sub header (space + 1) (String.length header - space - 1)
              in
              match
                Object_id.of_raw format (String.sub content (nul + 1) width)
              with
              | Some id -> entries (nul + 1 + width) ((mode, name, id) :: found)
              | None -> Error "a tree entry with a short object name")
          | None -> Error "a malformed tree entry")
      | Some _ | None -> Error "a malformed tree entry"
  in
  entries 0 []

let shallow format content =
  List.filter_map (Object_id.of_hex format) (lines content)

let gitdir content =
  if String.starts_with ~prefix:"gitdir: " content then
    let rec stop k =
      if content.[k - 1] = '\n' || content.[k - 1] = '\r' then stop (k - 1)
      else k
    in
    let path = String.sub content 8 (stop (String.length content) - 8) in
    if path = "" then None else Some path
  else None
