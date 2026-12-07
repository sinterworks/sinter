(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type state = Set | Unset | Value of string | Unspecified
type matcher = { anchored : bool; exact : Wildmatch.t; folded : Wildmatch.t }
type line = { matcher : matcher option; assignments : (string * state) list }

type source = {
  base : string;
  lines : line list;
  macros : (string * (string * state) list) list;
}

type attributes = source list
type outcome = Converted of string | Clean_filter

let is_blank c = c = ' ' || c = '\t' || c = '\r'
let spaced text = String.map (fun c -> if is_blank c then ' ' else c) text

let words text =
  List.filter (fun word -> word <> "") (String.split_on_char ' ' (spaced text))

let escaped = function
  | 'a' -> Some '\007'
  | 'b' -> Some '\b'
  | 'f' -> Some '\012'
  | 'n' -> Some '\n'
  | 'r' -> Some '\r'
  | 't' -> Some '\t'
  | 'v' -> Some '\011'
  | ('"' | '\\') as c -> Some c
  | _ -> None

let unquote text =
  let length = String.length text in
  let buffer = Buffer.create length in
  let at k = if k < length then Some text.[k] else None in
  let digit k =
    match at k with Some '0' .. '7' -> true | Some _ | None -> false
  in
  let octal k =
    (match at k with Some '0' .. '3' -> true | Some _ | None -> false)
    && digit (k + 1)
    && digit (k + 2)
  in
  let rec from k =
    match at k with
    | None -> None
    | Some '"' ->
        Some (Buffer.contents buffer, String.sub text (k + 1) (length - k - 1))
    | Some '\\' when octal (k + 1) ->
        Buffer.add_char buffer
          (Char.chr (int_of_string ("0o" ^ String.sub text (k + 1) 3)));
        from (k + 4)
    | Some '\\' -> (
        match Option.bind (at (k + 1)) escaped with
        | Some c ->
            Buffer.add_char buffer c;
            from (k + 2)
        | None -> None)
    | Some c ->
        Buffer.add_char buffer c;
        from (k + 1)
  in
  from 1

let split_pattern line =
  let unquoted () =
    let length = String.length line in
    let stop =
      Option.value ~default:length (String.index_opt (spaced line) ' ')
    in
    (String.sub line 0 stop, String.sub line stop (length - stop))
  in
  if String.starts_with ~prefix:"\"" line then
    match unquote line with Some found -> found | None -> unquoted ()
  else unquoted ()

let assignment word =
  match word.[0] with
  | '-' -> (String.sub word 1 (String.length word - 1), Unset)
  | '!' -> (String.sub word 1 (String.length word - 1), Unspecified)
  | _ -> (
      match String.index_opt word '=' with
      | Some equal ->
          ( String.sub word 0 equal,
            Value (String.sub word (equal + 1) (String.length word - equal - 1))
          )
      | None -> (word, Set))

let matcher_of pattern =
  if
    String.starts_with ~prefix:"!" pattern
    || String.ends_with ~suffix:"/" pattern
  then None
  else
    let anchored = String.contains pattern '/' in
    let text =
      if String.starts_with ~prefix:"/" pattern then
        String.sub pattern 1 (String.length pattern - 1)
      else pattern
    in
    Some
      {
        anchored;
        exact = Wildmatch.compile text;
        folded = Wildmatch.compile ~case_fold:true text;
      }

let strip_bom content =
  if String.starts_with ~prefix:"\xEF\xBB\xBF" content then
    String.sub content 3 (String.length content - 3)
  else content

let skip_blanks line =
  let length = String.length line in
  let rec from k =
    if k < length && is_blank line.[k] then from (k + 1) else k
  in
  let k = from 0 in
  String.sub line k (length - k)

let attributes_of_content ~base content =
  let lines, macros =
    List.fold_left
      (fun (lines, macros) raw ->
        let line = skip_blanks raw in
        if line = "" || String.starts_with ~prefix:"#" line then (lines, macros)
        else
          let pattern, rest = split_pattern line in
          let assignments = List.map assignment (words rest) in
          match String.starts_with ~prefix:"[attr]" pattern with
          | true ->
              if base = "" then
                ( lines,
                  (String.sub pattern 6 (String.length pattern - 6), assignments)
                  :: macros )
              else (lines, macros)
          | false ->
              ({ matcher = matcher_of pattern; assignments } :: lines, macros))
      ([], [])
      (String.split_on_char '\n' (strip_bom content))
  in
  [ { base; lines; macros } ]

let stack sources = List.concat (List.rev sources)
let binary = [ ("diff", Unset); ("merge", Unset); ("text", Unset) ]

let relative base path =
  if base = "" then Some path
  else
    let prefix = base ^ "/" in
    if String.starts_with ~prefix path then
      Some
        (String.sub path (String.length prefix)
           (String.length path - String.length prefix))
    else None

let last_name path =
  match String.rindex_opt path '/' with
  | Some slash -> String.sub path (slash + 1) (String.length path - slash - 1)
  | None -> path

module States = Map.Make (String)

(* @satisfies changes#give-uncommitted-work@r1
   Each attribute takes its state from the line of the highest precedence
   that matches the path and names it, as gitattributes orders the files and
   the lines, and a line that sets a macro names the attributes of that
   macro at the same precedence. *)
let resolve attributes ~case_fold path =
  let macro name =
    match
      List.find_map (fun source -> List.assoc_opt name source.macros) attributes
    with
    | Some found -> Some found
    | None -> if name = "binary" then Some binary else None
  in
  let rec assign states (name, state) =
    if States.mem name states then states
    else
      let states = States.add name state states in
      match (state, macro name) with
      | Set, Some expansion -> List.fold_left assign states (List.rev expansion)
      | _ -> states
  in
  List.fold_left
    (fun states source ->
      match relative source.base path with
      | None -> states
      | Some inner ->
          List.fold_left
            (fun states line ->
              match line.matcher with
              | Some { anchored; exact; folded } ->
                  let glob = if case_fold then folded else exact in
                  if
                    Wildmatch.matches glob
                      (if anchored then inner else last_name inner)
                  then List.fold_left assign states (List.rev line.assignments)
                  else states
              | None -> states)
            states source.lines)
    States.empty attributes

let binary_content content =
  let length = String.length content in
  let rec count k printable nonprintable =
    if k >= length then (printable, nonprintable)
    else
      match content.[k] with
      | '\r' when k + 1 < length && content.[k + 1] = '\n' ->
          count (k + 2) printable nonprintable
      | '\r' | '\000' -> (printable, max_int)
      | '\n' -> count (k + 1) printable nonprintable
      | '\b' | '\t' | '\027' | '\012' ->
          count (k + 1) (printable + 1) nonprintable
      | '\026' when k + 1 = length -> (printable, nonprintable)
      | c when Char.code c < 32 || Char.code c = 127 ->
          count (k + 1) printable (nonprintable + 1)
      | _ -> count (k + 1) (printable + 1) nonprintable
  in
  let printable, nonprintable = count 0 0 0 in
  printable lsr 7 < nonprintable

let without_cr_before_lf content =
  let length = String.length content in
  let buffer = Buffer.create length in
  String.iteri
    (fun k c ->
      if not (c = '\r' && k + 1 < length && content.[k + 1] = '\n') then
        Buffer.add_char buffer c)
    content;
  Buffer.contents buffer

type action = Always | Test | Never

let clean_filter settings driver =
  let value variable =
    Settings.last settings ("filter." ^ driver ^ "." ^ variable)
  in
  match (value "process", value "clean") with
  | Some process, _ -> process <> ""
  | None, Some clean -> clean <> ""
  | None, None -> false

let action settings states =
  let text =
    match (States.find_opt "text" states, States.find_opt "crlf" states) with
    | Some ((Set | Unset | Value "auto") as state), _ -> state
    | (None | Some (Unspecified | Value _)), Some (Set | Value "input") -> Set
    | (None | Some (Unspecified | Value _)), Some Unset -> Unset
    | ( (None | Some (Unspecified | Value _)),
        (Some (Unspecified | Value _) | None) ) ->
        Unspecified
  in
  match text with
  | Set -> Always
  | Unset -> Never
  | Value "auto" -> Test
  | Value _ | Unspecified -> (
      match States.find_opt "eol" states with
      | Some (Value ("lf" | "crlf")) -> Always
      | _ -> (
          match
            Option.map String.lowercase_ascii
              (Settings.last settings "core.autocrlf")
          with
          | Some "input" -> Test
          | _ -> (
              match Settings.bool settings "core.autocrlf" with
              | Some true -> Test
              | Some false | None -> Never)))

(* @satisfies changes#{give-uncommitted-work@r1, run-no-configured-programs@r1}
   A file whose filter attribute names a configured clean filter gives no
   blob and runs no program, so its content counts as matching its index
   blob; for every other file, the end-of-line conversion of gitattributes
   gives the blob that git would store, and the conversion of `text=auto` and
   `core.autocrlf` leaves binary content and content whose index blob holds
   a carriage return unchanged. *)
let convert settings attributes ~path ~index_has_cr content =
  let case_fold =
    Option.value ~default:false (Settings.bool settings "core.ignorecase")
  in
  let states = resolve attributes ~case_fold path in
  match States.find_opt "filter" states with
  | Some (Value driver) when clean_filter settings driver -> Ok Clean_filter
  | _ -> (
      match action settings states with
      | Never -> Ok (Converted content)
      | Always -> Ok (Converted (without_cr_before_lf content))
      | Test ->
          if binary_content content || not (String.contains content '\r') then
            Ok (Converted content)
          else
            Result.map
              (fun has_cr ->
                Converted
                  (if has_cr then content else without_cr_before_lf content))
              (index_has_cr ()))
