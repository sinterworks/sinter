(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Pattern = Sinter_ecma_pattern.Pattern

type glob_element = Literal of int | Star

type element =
  | Character of int
  | Placeholder
  | Affix of glob_element array list

type item = Element of element | Break
type t = element array list list

let star = Char.code '*'

let glob member =
  Array.map
    (fun c -> if c = star then Star else Literal c)
    (Code_points.of_string (Text.encode member))

let find_from s i a =
  let n = String.length s and m = String.length a in
  let rec go j =
    if j + m > n then None
    else if String.equal (String.sub s j m) a then Some j
    else go (j + 1)
  in
  go i

let replace_all s (a, b) =
  let a = Text.encode a and b = Text.encode b in
  let m = String.length a in
  let rec go i pieces =
    match find_from s i a with
    | Some j -> go (j + m) (b :: String.sub s i (j - i) :: pieces)
    | None ->
        String.concat ""
          (List.rev (String.sub s i (String.length s - i) :: pieces))
  in
  if m = 0 then s else go 0 []

let test pattern subject =
  Result.map_error
    (fun (_ : Pattern.stop) -> Limit.Pattern_test)
    (Pattern.test pattern subject)

let rec longest pattern slice i best j =
  if j = best then Ok best
  else
    Result.bind
      (test pattern (slice i j))
      (fun found ->
        if found then Ok j else longest pattern slice i best (j - 1))

let scan patterns text =
  let points = Code_points.of_string text in
  let offsets = Code_points.offsets text in
  let n = Array.length points in
  let slice i j =
    Code_points.text (String.sub text offsets.(i) (offsets.(j) - offsets.(i)))
  in
  let rec go i acc =
    if i = n then Ok (List.rev acc)
    else
      Result.bind
        (List.fold_left
           (fun best pattern ->
             Result.bind best (fun best -> longest pattern slice i best n))
           (Ok i) patterns)
        (fun j ->
          if j = i then go (i + 1) (Character points.(i) :: acc)
          else go j (Placeholder :: acc))
  in
  go 0 []

let piece_elements (data : Runner_data.t) = function
  | Test_entry.Placeholder_piece _ -> Ok [ Placeholder ]
  | Test_entry.Text_piece text ->
      scan data.placeholders
        (List.fold_left replace_all (Text.encode text) data.rewrite)

let name_elements data pieces =
  List.fold_left
    (fun acc piece ->
      Result.bind acc (fun acc ->
          Result.map (fun e -> acc @ e) (piece_elements data piece)))
    (Ok []) pieces

let characters text =
  Array.to_list
    (Array.map
       (fun c -> Character c)
       (Code_points.of_string (Text.encode text)))

let stem segment =
  let s = Text.encode segment in
  match String.rindex_opt s '.' with
  | Some k when k > 0 -> Code_points.text (String.sub s 0 k)
  | Some _ | None -> segment

let prefix_names (data : Runner_data.t) path =
  let reversed = List.rev (Sinter_paths.Path.segments path) in
  match data.prefix with
  | Runner_data.No_prefix -> []
  | Runner_data.Directory_prefix ->
      List.rev (List.filteri (fun k _ -> k > 0) reversed)
  | Runner_data.Path_prefix ->
      List.rev (List.mapi (fun k s -> if k = 0 then stem s else s) reversed)

type role = Prefix_name | Suite_name | Own_name

let separator (data : Runner_data.t) previous role =
  match (previous, role) with
  | _, Own_name -> data.test_separator
  | Prefix_name, _ -> data.prefix_separator
  | _ -> data.suite_separator

let separator_items = function
  | None -> [ Break ]
  | Some text -> List.map (fun e -> Element e) (characters text)

let slot (data : Runner_data.t) = function
  | Prefix_name -> []
  | Suite_name -> [ Element (Affix (List.map glob data.suite_suffixes)) ]
  | Own_name -> [ Element (Affix (List.map glob data.name_suffixes)) ]

let sequence (data : Runner_data.t) names =
  let lead = Element (Affix (List.map glob data.lead)) in
  let _, items =
    List.fold_left
      (fun (previous, items) (role, elements) ->
        let separator =
          match previous with
          | None -> []
          | Some previous -> separator_items (separator data previous role)
        in
        ( Some role,
          items @ separator
          @ List.map (fun e -> Element e) elements
          @ slot data role ))
      (None, [ lead ]) names
  in
  let parts, current =
    List.fold_left
      (fun (parts, current) -> function
        | Break -> (Array.of_list (List.rev current) :: parts, [])
        | Element e -> (parts, e :: current))
      ([], []) items
  in
  List.rev (Array.of_list (List.rev current) :: parts)

let rec drop n list =
  match list with _ :: rest when n > 0 -> drop (n - 1) rest | _ -> list

let patterns (data : Runner_data.t) prefix suites own =
  let m = List.length prefix in
  let starts =
    match data.anchor with
    | Runner_data.Whole -> [ 0 ]
    | Runner_data.Tail -> List.init (m + 1) Fun.id
  in
  let tagged role = List.map (fun e -> (role, e)) in
  List.map
    (fun k ->
      sequence data
        (tagged Prefix_name (drop k prefix)
        @ tagged Suite_name suites
        @ [ (Own_name, own) ]))
    starts

(* @satisfies junit#read-report-file@r1
   @satisfies junit#end-report-readings@r1
   The function builds the patterns of a test entry from its rewritten name
   pieces, its placeholders, its path prefix, and the separators and affixes of
   the runner data. It ends each placeholder test within the limit of the
   pattern work, and it gives the limit Pattern_test when a test reaches it. *)
let make data (entry : Test_entry.t) =
  let names =
    List.fold_left
      (fun acc pieces ->
        Result.bind acc (fun acc ->
            Result.map (fun e -> e :: acc) (name_elements data pieces)))
      (Ok []) entry.names
  in
  Result.map
    (fun reversed ->
      match reversed with
      | [] -> invalid_arg "Name_pattern.make: the name path has no name"
      | own :: suites_reversed ->
          patterns data
            (List.map characters (prefix_names data entry.path))
            (List.rev suites_reversed) own)
    names

let step points current = function
  | Literal c ->
      let n = Array.length points in
      Array.init (n + 1) (fun q ->
          q > 0 && current.(q - 1) && points.(q - 1) = c)
  | Star ->
      let reached = ref false in
      Array.map
        (fun here ->
          reached := !reached || here;
          !reached)
        current

let union a b = Array.map2 ( || ) a b

let apply points current = function
  | Character c -> step points current (Literal c)
  | Placeholder -> step points current Star
  | Affix members ->
      List.fold_left
        (fun acc member ->
          union acc (Array.fold_left (step points) current member))
        current members

let part_matches part text =
  let points = Code_points.of_string (Text.encode text) in
  let n = Array.length points in
  let start = Array.init (n + 1) (fun q -> q = 0) in
  (Array.fold_left (apply points) start part).(n)

let matches patterns parts =
  List.exists
    (fun pattern ->
      List.compare_lengths pattern parts = 0
      && List.for_all2 part_matches pattern parts)
    patterns
