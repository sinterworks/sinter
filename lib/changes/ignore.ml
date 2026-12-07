(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type pattern = {
  text : string;
  negated : bool;
  directory_only : bool;
  anchored : bool;
}

type source = { base : string; patterns : pattern list }
type compiled = { rule : pattern; glob : Wildmatch.t }
type level = { from : string; rules : compiled list }
type t = { case_fold : bool; levels : level list; fallback : level list }

let trim_trailing_spaces line =
  let rec last k = if k > 0 && line.[k - 1] = ' ' then last (k - 1) else k in
  let stop = last (String.length line) in
  let rec escaped k = k > 0 && line.[k - 1] = '\\' && not (escaped (k - 1)) in
  let keep =
    if stop < String.length line && escaped stop then stop + 1 else stop
  in
  String.sub line 0 keep

let strip_prefix prefix text =
  if String.starts_with ~prefix text then
    Some
      (String.sub text (String.length prefix)
         (String.length text - String.length prefix))
  else None

let pattern_of_line line =
  let line = trim_trailing_spaces line in
  if line = "" || String.starts_with ~prefix:"#" line then None
  else
    let negated, body =
      match strip_prefix "!" line with
      | Some rest -> (true, rest)
      | None -> (false, line)
    in
    let directory_only, body =
      match String.ends_with ~suffix:"/" body with
      | true -> (true, String.sub body 0 (String.length body - 1))
      | false -> (false, body)
    in
    let anchored = String.contains body '/' in
    let text = Option.value ~default:body (strip_prefix "/" body) in
    if text = "" then None else Some { text; negated; directory_only; anchored }

let lines content =
  let body =
    Option.value ~default:content (strip_prefix "\xEF\xBB\xBF" content)
  in
  List.map
    (fun line ->
      if String.ends_with ~suffix:"\r" line then
        String.sub line 0 (String.length line - 1)
      else line)
    (String.split_on_char '\n' body)

(* @satisfies changes#give-working-tree-files@r1
   The patterns of a source come from the lines of its UTF-8 text under the
   rules of gitignore, with a leading byte order mark and a carriage return
   before each line feed in no pattern; a content whose patterns the design
   does not specify gives no source. *)
let of_content ~base content =
  if
    Result.is_error (Text.decode content)
    || String.ends_with ~suffix:"\r" content
    || String.contains content '\000'
  then None
  else Some { base; patterns = List.filter_map pattern_of_line (lines content) }

let compile ~case_fold { base; patterns } =
  {
    from = base;
    rules =
      List.rev_map
        (fun rule -> { rule; glob = Wildmatch.compile ~case_fold rule.text })
        patterns;
  }

let empty ~case_fold = { case_fold; levels = []; fallback = [] }

let push t source =
  { t with levels = compile ~case_fold:t.case_fold source :: t.levels }

let with_fallback t sources =
  { t with fallback = List.map (compile ~case_fold:t.case_fold) sources }

let relative from path =
  if from = "" then Some path else strip_prefix (from ^ "/") path

let last_name path =
  match String.rindex_opt path '/' with
  | Some slash -> String.sub path (slash + 1) (String.length path - slash - 1)
  | None -> path

let decision level path ~is_directory =
  match relative level.from path with
  | None -> None
  | Some inner ->
      List.find_map
        (fun { rule; glob } ->
          if rule.directory_only && not is_directory then None
          else if
            Wildmatch.matches glob
              (if rule.anchored then inner else last_name inner)
          then Some (not rule.negated)
          else None)
        level.rules

(* @satisfies changes#{give-working-tree-files@r1, give-uncommitted-work@r1}
   The source of the highest precedence that holds a matching pattern
   decides, and within it the last matching pattern decides: a pattern with
   `!` re-includes the path, and any other pattern ignores it. *)
let ignored t path ~is_directory =
  Option.value ~default:false
    (List.find_map
       (fun level -> decision level path ~is_directory)
       (t.levels @ t.fallback))
