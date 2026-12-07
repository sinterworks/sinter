(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Names = Map.Make (String)

type t = { git : string; variables : string Names.t }
type error = No_git of string

let parse variables =
  List.fold_left
    (fun found entry ->
      match String.index_opt entry '=' with
      | Some equal ->
          Names.add (String.sub entry 0 equal)
            (String.sub entry (equal + 1) (String.length entry - equal - 1))
            found
      | None -> found)
    Names.empty variables

let absolute_directories path =
  List.filter
    (fun directory -> not (Filename.is_relative directory))
    (String.split_on_char ':' path)

let executable path =
  match Unix.stat path with
  | { Unix.st_kind = Unix.S_REG; _ } -> (
      match Unix.access path [ Unix.X_OK ] with
      | () -> true
      | exception Unix.Unix_error _ -> false)
  | _ -> false
  | exception Unix.Unix_error _ -> false

let make ~variables ~git =
  let variables = parse variables in
  match git with
  | Some path when Filename.is_relative path -> Error (No_git path)
  | Some path -> Ok { git = path; variables }
  | None -> (
      let directories =
        absolute_directories
          (Option.value ~default:"" (Names.find_opt "PATH" variables))
      in
      match
        List.find_opt executable
          (List.map
             (fun directory -> Filename.concat directory "git")
             directories)
      with
      | Some path -> Ok { git = path; variables }
      | None -> Error (No_git (String.concat ":" directories)))

let git t = t.git
let variable t name = Names.find_opt name t.variables

let fixed =
  [
    "GIT_TERMINAL_PROMPT=0";
    "GIT_OPTIONAL_LOCKS=0";
    "GIT_NO_LAZY_FETCH=1";
    "GIT_NO_REPLACE_OBJECTS=1";
    "LC_ALL=C";
  ]

let passed =
  [
    "HOME";
    "XDG_CONFIG_HOME";
    "GIT_CONFIG_GLOBAL";
    "GIT_CONFIG_SYSTEM";
    "GIT_CONFIG_NOSYSTEM";
    "GIT_CONFIG_COUNT";
    "GIT_CONFIG_PARAMETERS";
    "GIT_ATTR_NOSYSTEM";
    "GIT_CEILING_DIRECTORIES";
    "GIT_DISCOVERY_ACROSS_FILESYSTEM";
  ]

let selecting_names =
  [
    "GIT_DIR";
    "GIT_WORK_TREE";
    "GIT_COMMON_DIR";
    "GIT_INDEX_FILE";
    "GIT_OBJECT_DIRECTORY";
    "GIT_ALTERNATE_OBJECT_DIRECTORIES";
  ]

let numbered name =
  List.exists
    (fun prefix -> String.starts_with ~prefix name)
    [ "GIT_CONFIG_KEY_"; "GIT_CONFIG_VALUE_" ]

(* @satisfies changes#{perform-no-remote-transfers@r1, run-no-configured-programs@r1, gain-no-repository-privileges@r1}
   Each git process gets only the variables that select the repository and
   its configuration, with a lazy fetch, a prompt, and replacement refs
   turned off; no variable of the starting environment names a program for
   git to run. *)
let child t ~selecting =
  let keep name =
    List.mem name passed || numbered name
    || (selecting && List.mem name selecting_names)
  in
  let caller =
    Names.fold
      (fun name value found ->
        if name = "PATH" then
          ("PATH=" ^ String.concat ":" (absolute_directories value)) :: found
        else if keep name then (name ^ "=" ^ value) :: found
        else found)
      t.variables []
  in
  Array.of_list (fixed @ List.rev caller)
