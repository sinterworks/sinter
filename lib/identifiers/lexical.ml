(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let is_wsp c = c = ' ' || c = '\t'

let rec skip_wsp s i =
  if i < String.length s && is_wsp s.[i] then skip_wsp s (i + 1) else i

let is_alnum = function
  | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' -> true
  | _ -> false

let is_lower_alnum = function 'a' .. 'z' | '0' .. '9' -> true | _ -> false
let at s i p = i < String.length s && p s.[i]

let run s i p =
  let rec go j = if at s j p then go (j + 1) else j in
  go i

let one_or_more s i p = if at s i p then Some (run s i p) else None

let separated s i ~first ~member ~separator =
  if not (at s i first) then None
  else
    let rec go j =
      if at s j separator && at s (j + 1) member then go (run s (j + 1) member)
      else j
    in
    Some (go (run s i member))

let segment s i =
  separated s i ~first:is_alnum ~member:is_alnum ~separator:(function
    | '-' | '_' | '.' -> true
    | _ -> false)

let slug s i =
  match segment s i with
  | None -> None
  | Some j ->
      let rec go j =
        if at s j (( = ) '/') then
          match segment s (j + 1) with Some k -> go k | None -> j
        else j
      in
      Some (go j)

let is_label_char = function
  | '!'
  | '$' .. ')'
  | '+'
  | '-' .. '.'
  | '0' .. '<'
  | '>' .. '?'
  | 'A' .. 'Z'
  | '^' .. 'z'
  | '|' | '~' ->
      true
  | _ -> false

let label s i = one_or_more s i is_label_char

let is_id_char = function
  | '!'
  | '$' .. '+'
  | '-' .. '.'
  | '0' .. '<'
  | '>' .. '?'
  | 'A' .. 'Z'
  | '_' .. 'z'
  | '|' | '~' ->
      true
  | _ -> false

let id_text s i = one_or_more s i is_id_char

let lower_name s i =
  separated s i
    ~first:(function 'a' .. 'z' -> true | _ -> false)
    ~member:is_lower_alnum ~separator:(( = ) '-')

let is_hex_digit = function '0' .. '9' | 'a' .. 'f' -> true | _ -> false

(* @satisfies identifiers#give-line-results@r1
   The tag word of a tag line is its `@` and the longest run of ASCII
   letters, ASCII digits, and `-` right after that `@`. *)
let tag_word s i = run s (i + 1) (fun c -> is_alnum c || c = '-')
let is_segment s = segment s 0 = Some (String.length s)
let is_slug s = slug s 0 = Some (String.length s)

let is_full_name s =
  match slug s 0 with
  | Some i when at s i (( = ) '#') -> segment s (i + 1) = Some (String.length s)
  | _ -> false

let is_name s =
  if at s 0 (( = ) '#') then segment s 1 = Some (String.length s)
  else
    match slug s 0 with
    | Some i when i = String.length s -> true
    | Some i when at s i (( = ) '#') ->
        segment s (i + 1) = Some (String.length s)
    | _ -> false

let is_label s = label s 0 = Some (String.length s)
let is_revision s = String.equal s "*" || is_label s

(* @satisfies identifiers#validate-bindings@r1
   A binding meets the schema `external-namespaces` only when each of its
   namespace names matches the production `namespace-name`. *)
let is_namespace_name s = lower_name s 0 = Some (String.length s)

let is_external_id s =
  match lower_name s 0 with
  | Some i when at s i (( = ) '/') -> id_text s (i + 1) = Some (String.length s)
  | _ -> false

let is_external_ref s =
  match lower_name s 0 with
  | Some i when at s i (( = ) '/') -> (
      match id_text s (i + 1) with
      | Some j when j = String.length s -> true
      | Some j when at s j (( = ) '#') ->
          segment s (j + 1) = Some (String.length s)
      | _ -> false)
  | _ -> false

let is_bare_kind_word = is_namespace_name

let split_object_kind_word s =
  let n = String.length s in
  match lower_name s 0 with
  | Some i when i = n -> Some (None, s)
  | Some i when at s i (( = ) '/') ->
      let ns = String.sub s 0 i in
      if String.equal ns "sinter" then None
      else if lower_name s (i + 1) = Some n then
        Some (Some ns, String.sub s (i + 1) (n - i - 1))
      else None
  | _ -> None

let is_object_kind_word s = Option.is_some (split_object_kind_word s)

let parse_content_id s =
  match String.index_opt s ':' with
  | Some colon when String.length s = colon + 33 ->
      let kind = String.sub s 0 colon in
      let hex = String.sub s (colon + 1) 32 in
      if is_object_kind_word kind && String.for_all is_hex_digit hex then
        Some (kind, hex)
      else None
  | _ -> None

let is_content_id s = Option.is_some (parse_content_id s)
let is_ack_class = is_object_kind_word

let is_hash_prefix s =
  let n = String.length s in
  n >= 8 && n <= 64 && String.for_all is_hex_digit s
