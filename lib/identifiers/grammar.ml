(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type rules = { any_revision : bool }
type key = string option * string option
type scope = { kind_word : Kind_word.t option; slug : string option }

(* @satisfies identifiers#{give-line-results@r1, give-link-results@r1}
   A target or a citation entry starts with a kind word when the text before
   its first `:` is a kind word; that kind word is a value of its match. *)
let kind_word s =
  match String.index_opt s ':' with
  | Some i -> (
      match Kind_word.of_string (String.sub s 0 i) with
      | Some word -> Some (word, i + 1)
      | None -> None)
  | None -> None

let after_kind_word s =
  match kind_word s with
  | Some (word, i) -> (Some word, String.sub s i (String.length s - i))
  | None -> (None, s)

let prefix_until s stops =
  let n = String.length s in
  let rec go i =
    if i < n && not (List.mem s.[i] stops) then go (i + 1) else i
  in
  String.sub s 0 (go 0)

let namespace_of s =
  let head = prefix_until (snd (after_kind_word s)) [ '#'; '@' ] in
  prefix_until head [ '/' ]

(* @satisfies identifiers#{give-line-results@r1, give-link-results@r1}
   A text is an external target when the prefix of its head before its first
   `/`, or its whole head when the head holds no `/`, belongs to the binding. *)
let is_external binding s = Binding.mem binding (namespace_of s)
let ends s i = i = String.length s
let peek s i = if i < String.length s then Some s.[i] else None
let sub s i j = String.sub s i (j - i)

(* @satisfies identifiers#{give-line-results@r1, give-link-results@r1}
   An external target matches only as `external-ref` whose namespace name
   belongs to the binding; its entry name is the external ID with its optional
   `#` and part name. *)
let external_ref binding kind_word r =
  let namespace_name = prefix_until r [ '/' ] in
  let i = String.length namespace_name in
  if not (Binding.mem binding namespace_name && peek r i = Some '/') then None
  else
    match Lexical.id_text r (i + 1) with
    | None -> None
    | Some j -> (
        let id = sub r (i + 1) j in
        let part_name =
          if ends r j then Some None
          else if peek r j = Some '#' then
            match Lexical.segment r (j + 1) with
            | Some k when ends r k -> Some (Some (sub r (j + 1) k))
            | _ -> None
          else None
        in
        match part_name with
        | Some part_name ->
            Some
              ( Target.External { kind_word; namespace_name; id; part_name },
                (Some (sub r 0 j), part_name) )
        | None -> None)

(* @satisfies identifiers#{give-line-results@r1, give-link-results@r1}
   A name is a slug, a full name, or `#` and a part name, and its slug and
   its part name are values of its match. *)
let name r =
  if peek r 0 = Some '#' then
    Option.map (fun j -> (None, Some (sub r 1 j), j)) (Lexical.segment r 1)
  else
    match Lexical.slug r 0 with
    | None -> None
    | Some i when peek r i = Some '#' -> (
        match Lexical.segment r (i + 1) with
        | Some j -> Some (Some (sub r 0 i), Some (sub r (i + 1) j), j)
        | None -> None)
    | Some i -> Some (Some (sub r 0 i), None, i)

(* @satisfies identifiers#{give-line-results@r1, give-link-results@r1}
   After the name comes `@` and a revision that the rules allow. The key is
   the entry name, which `citation-line` compares between entries. *)
let finish rules kind_word slug part_name r i =
  let revision =
    if peek r i <> Some '@' then None
    else if rules.any_revision && peek r (i + 1) = Some '*' then Some (i + 2)
    else Lexical.label r (i + 1)
  in
  match revision with
  | Some k when ends r k ->
      Some
        ( Target.Internal
            { kind_word; slug; part_name; revision = sub r (i + 1) k },
          (slug, part_name) )
  | _ -> None

let internal rules kind_word r =
  match name r with
  | None -> None
  | Some (slug, part_name, i) -> finish rules kind_word slug part_name r i

(* @satisfies identifiers#give-line-results@r1
   A scoped list starts with an optional kind word and `:` and an optional
   slug; each part stands for a single target with that kind word and slug,
   so a part never matches when that single target is external. *)
let scope binding prefix =
  let kind_word, r = after_kind_word prefix in
  if is_external binding prefix then None
  else if r = "" then Some { kind_word; slug = None }
  else if Lexical.slug r 0 = Some (String.length r) then
    Some { kind_word; slug = Some r }
  else None

(* @satisfies identifiers#give-line-results@r1
   A part of a scoped list is a part name followed by `@` and a revision that
   the rules allow. *)
let part rules scope text =
  match Lexical.segment text 0 with
  | Some i ->
      finish rules scope.kind_word scope.slug
        (Some (String.sub text 0 i))
        text i
  | None -> None

(* @satisfies identifiers#{give-line-results@r1, give-link-results@r1}
   A single target is an external reference when it is an external target, and
   a name with `@` and a revision otherwise. *)
let single binding rules s =
  let kind_word, r = after_kind_word s in
  if is_external binding s then external_ref binding kind_word r
  else internal rules kind_word r
