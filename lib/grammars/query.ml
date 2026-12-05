(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Pattern = Sinter_ecma_pattern.Pattern
module Grammar_name = Sinter_pack_descriptor.Grammar_name

type kind = Comment | Definition | Test

type ts_error_kind =
  | Syntax
  | Node_type
  | Field
  | Capture
  | Structure
  | Language

type invalid =
  | Not_utf_8 of Text.decode_error
  | Tree_sitter of { kind : ts_error_kind; byte_offset : int }
  | Unknown_predicate of string
  | Invalid_predicate_arguments of string
  | Invalid_pattern of { pattern : string; detail : string }
  | Disallowed_capture of string
  | Invalid_role_quantifier of { pattern_index : int }

type compile_error =
  | Invalid of invalid
  | Stopped of Grammar.limit_stop
  | Engine_fault of string

type role =
  | Role_comment
  | Role_untagged
  | Role_definition
  | Role_decoration
  | Role_case
  | Role_suite

type capture_kind =
  | Private
  | Role of role
  | Test_name
  | Test_placeholder
  | Ignored

type quantifier = All | Any

type predicate =
  | Eq_string of {
      quantifier : quantifier;
      negated : bool;
      capture : int;
      expected : Text.t;
    }
  | Eq_capture of {
      quantifier : quantifier;
      negated : bool;
      left : int;
      right : int;
    }
  | Match of {
      quantifier : quantifier;
      negated : bool;
      capture : int;
      pattern : Pattern.t;
    }
  | Any_of of { negated : bool; capture : int; values : Text.t list }

type t = {
  kind : kind;
  grammar_name : Grammar_name.t;
  source : string;
  captures : capture_kind array;
  pattern_roles : (role * int) array;
  pattern_predicates : predicate list array;
}

let ( let* ) = Result.bind

let read_u32 bytes pos =
  if pos < 0 || pos > String.length bytes - 4 then None
  else Some (Int32.to_int (String.get_int32_le bytes pos) land 0xFFFF_FFFF)

let read_bytes bytes pos len =
  if len < 0 || pos < 0 || pos > String.length bytes - len then None
  else Some (String.sub bytes pos len)

let read_strings bytes pos count =
  let rec go i at acc =
    if i = count then Some (Array.of_list (List.rev acc), at)
    else
      match read_u32 bytes at with
      | None -> None
      | Some len -> (
          match read_bytes bytes (at + 4) len with
          | None -> None
          | Some s -> go (i + 1) (at + 4 + len) (s :: acc))
  in
  go 0 pos []

let read_steps bytes pos count =
  let rec go i at acc =
    if i = count then Some (List.rev acc, at)
    else
      match (read_u32 bytes at, read_u32 bytes (at + 4)) with
      | Some step_type, Some value_id ->
          go (i + 1) (at + 8) ((step_type, value_id) :: acc)
      | _ -> None
  in
  go 0 pos []

let read_pattern_steps bytes pos pattern_count =
  let rec go p at acc =
    if p = pattern_count then Some (Array.of_list (List.rev acc), at)
    else
      match read_u32 bytes at with
      | None -> None
      | Some step_count -> (
          match read_steps bytes (at + 4) step_count with
          | None -> None
          | Some (steps, next) -> go (p + 1) next (steps :: acc))
  in
  go 0 pos []

let ts_error_of_code = function
  | 1 -> Some Syntax
  | 2 -> Some Node_type
  | 3 -> Some Field
  | 4 -> Some Capture
  | 5 -> Some Structure
  | 6 -> Some Language
  | _ -> None

type inspected =
  | Inspect_error of ts_error_kind * int
  | Inspect_too_many_patterns
  | Inspect_ok of {
      pattern_count : int;
      capture_names : string array;
      string_values : string array;
      quantifiers : string;
      raw_steps : (int * int) list array;
    }

let decode_inspect record =
  let total = String.length record in
  match (read_u32 record 0, read_u32 record 4) with
  | Some declared, Some status when declared = total -> (
      match status with
      | 0 -> (
          match (read_u32 record 8, read_u32 record 12) with
          | Some err_code, Some byte_offset when total = 16 -> (
              match ts_error_of_code err_code with
              | Some kind -> Some (Inspect_error (kind, byte_offset))
              | None -> None)
          | _ -> None)
      | 2 when total = 8 -> Some Inspect_too_many_patterns
      | 1 -> (
          match (read_u32 record 8, read_u32 record 12, read_u32 record 16) with
          | Some pattern_count, Some capture_count, Some string_count -> (
              match read_strings record 20 capture_count with
              | None -> None
              | Some (capture_names, pos1) -> (
                  match read_strings record pos1 string_count with
                  | None -> None
                  | Some (string_values, pos2) -> (
                      let qlen = pattern_count * capture_count in
                      match read_bytes record pos2 qlen with
                      | None -> None
                      | Some quantifiers -> (
                          match
                            read_pattern_steps record (pos2 + qlen)
                              pattern_count
                          with
                          | Some (raw_steps, pos_end) when pos_end = total ->
                              Some
                                (Inspect_ok
                                   {
                                     pattern_count;
                                     capture_names;
                                     string_values;
                                     quantifiers;
                                     raw_steps;
                                   })
                          | _ -> None))))
          | _ -> None)
      | _ -> None)
  | _ -> None

let is_label_capture name =
  let prefix = "label." in
  let plen = String.length prefix in
  let nlen = String.length name in
  if nlen <= plen || not (String.starts_with ~prefix name) then false
  else
    let first = name.[plen] in
    first >= 'a' && first <= 'z'
    &&
    let rec check i =
      if i >= nlen then true
      else
        let c = name.[i] in
        ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '-')
        && check (i + 1)
    in
    check (plen + 1)

(* @satisfies packs#validate-packs@r1
   Every non-private capture name in a query file must be a role name or a
   permitted other capture name for that query kind. *)
let classify_capture kind name =
  if name <> "" && name.[0] = '_' then Ok Private
  else
    match (kind, name) with
    | Comment, "comment" -> Ok (Role Role_comment)
    | Comment, "untagged" -> Ok (Role Role_untagged)
    | Definition, "definition" -> Ok (Role Role_definition)
    | Definition, "decoration" -> Ok (Role Role_decoration)
    | Definition, ("name" | "body") -> Ok Ignored
    | Test, "case" -> Ok (Role Role_case)
    | Test, "suite" -> Ok (Role Role_suite)
    | Test, "name" -> Ok Test_name
    | Test, "placeholder" -> Ok Test_placeholder
    | Test, _ when is_label_capture name -> Ok Ignored
    | _ -> Error (Invalid (Disallowed_capture name))

let classify_captures kind capture_names =
  let n = Array.length capture_names in
  let rec go i acc =
    if i = n then Ok (Array.of_list (List.rev acc))
    else
      let* cls = classify_capture kind capture_names.(i) in
      go (i + 1) (cls :: acc)
  in
  go 0 []

let roles_of_kind = function
  | Comment -> (Role_comment, Role_untagged)
  | Definition -> (Role_definition, Role_decoration)
  | Test -> (Role_case, Role_suite)

let find_role_capture captures target =
  let n = Array.length captures in
  let rec go i =
    if i = n then None
    else
      match captures.(i) with
      | Role r when r = target -> Some i
      | _ -> go (i + 1)
  in
  go 0

(* @satisfies packs#validate-packs@r1
   Every pattern in a query file must give quantifier [one] to exactly one role
   capture of its kind and quantifier [zero] to the other role capture. *)
let check_role_quantifiers kind captures ~pattern_count ~capture_count
    quantifiers =
  let role_a, role_b = roles_of_kind kind in
  let id_a = find_role_capture captures role_a in
  let id_b = find_role_capture captures role_b in
  let quant p = function
    | None -> 0
    | Some cid -> Char.code quantifiers.[(p * capture_count) + cid]
  in
  let rec go p acc =
    if p = pattern_count then Ok (Array.of_list (List.rev acc))
    else
      let qa = quant p id_a and qb = quant p id_b in
      match (qa, qb, id_a, id_b) with
      | 3, 0, Some cid, _ -> go (p + 1) ((role_a, cid) :: acc)
      | 0, 3, _, Some cid -> go (p + 1) ((role_b, cid) :: acc)
      | _ -> Error (Invalid (Invalid_role_quantifier { pattern_index = p }))
  in
  go 0 []

let split_predicates steps =
  let rec go cur acc = function
    | [] -> if cur = [] then List.rev acc else List.rev (List.rev cur :: acc)
    | (0, _) :: rest ->
        let acc = if cur = [] then acc else List.rev cur :: acc in
        go [] acc rest
    | step :: rest -> go (step :: cur) acc rest
  in
  go [] [] steps

let text_of_string string_values name sid =
  if sid < 0 || sid >= Array.length string_values then
    Error (Engine_fault "query string index out of bounds")
  else
    let raw = string_values.(sid) in
    match Text.decode raw with
    | Ok text -> Ok (raw, text)
    | Error _ -> Error (Invalid (Invalid_predicate_arguments name))

let check_capture capture_count cid =
  if cid < 0 || cid >= capture_count then
    Error (Engine_fault "query capture index out of bounds")
  else Ok cid

let decode_string_args string_values name args =
  let rec go acc = function
    | [] -> Ok (List.rev acc)
    | (2, sid) :: rest ->
        let* _, text = text_of_string string_values name sid in
        go (text :: acc) rest
    | _ -> Error (Invalid (Invalid_predicate_arguments name))
  in
  go [] args

(* @satisfies packs#validate-packs@r1
   Every predicate or directive in a query file must be one of the ten text
   predicates with valid argument counts, argument kinds, and valid ECMA-262
   2025 [u]-flag regex patterns. *)
let compile_predicate ?pattern_depth ?pattern_memory ~capture_count
    string_values steps =
  match steps with
  | (2, name_id) :: args -> (
      if name_id < 0 || name_id >= Array.length string_values then
        Error (Engine_fault "query predicate name index out of bounds")
      else
        let name = string_values.(name_id) in
        match name with
        | "eq?" | "any-eq?" | "not-eq?" | "any-not-eq?" -> (
            let quantifier =
              match name with "any-eq?" | "any-not-eq?" -> Any | _ -> All
            in
            let negated =
              match name with "not-eq?" | "any-not-eq?" -> true | _ -> false
            in
            match args with
            | [ (1, c1); (1, c2) ] ->
                let* left = check_capture capture_count c1 in
                let* right = check_capture capture_count c2 in
                Ok (Eq_capture { quantifier; negated; left; right })
            | [ (1, c1); (2, sid) ] ->
                let* capture = check_capture capture_count c1 in
                let* _, expected = text_of_string string_values name sid in
                Ok (Eq_string { quantifier; negated; capture; expected })
            | _ -> Error (Invalid (Invalid_predicate_arguments name)))
        | "match?" | "any-match?" | "not-match?" | "any-not-match?" -> (
            let quantifier =
              match name with
              | "any-match?" | "any-not-match?" -> Any
              | _ -> All
            in
            let negated =
              match name with
              | "not-match?" | "any-not-match?" -> true
              | _ -> false
            in
            match args with
            | [ (1, c1); (2, sid) ] -> (
                let* capture = check_capture capture_count c1 in
                let* raw, pattern_text =
                  text_of_string string_values name sid
                in
                match
                  Pattern.compile ?depth:pattern_depth ?memory:pattern_memory
                    pattern_text
                with
                | Ok pattern ->
                    Ok (Match { quantifier; negated; capture; pattern })
                | Error (Pattern.Not_valid detail) ->
                    Error (Invalid (Invalid_pattern { pattern = raw; detail }))
                | Error Pattern.Too_deep -> Error (Stopped Pattern_depth)
                | Error Pattern.Too_large -> Error (Stopped Pattern_memory))
            | _ -> Error (Invalid (Invalid_predicate_arguments name)))
        | "any-of?" | "not-any-of?" -> (
            let negated = String.equal name "not-any-of?" in
            match args with
            | (1, c1) :: (_ :: _ as rest) ->
                let* capture = check_capture capture_count c1 in
                let* values = decode_string_args string_values name rest in
                Ok (Any_of { negated; capture; values })
            | _ -> Error (Invalid (Invalid_predicate_arguments name)))
        | _ -> Error (Invalid (Unknown_predicate name)))
  | _ -> Error (Invalid (Unknown_predicate ""))

let compile_all_predicates ?pattern_depth ?pattern_memory ~capture_count
    string_values raw_steps =
  let pattern_count = Array.length raw_steps in
  let rec go_pattern p acc =
    if p = pattern_count then Ok (Array.of_list (List.rev acc))
    else
      let groups = split_predicates raw_steps.(p) in
      let rec go_pred preds = function
        | [] -> Ok (List.rev preds)
        | group :: rest ->
            let* pred =
              compile_predicate ?pattern_depth ?pattern_memory ~capture_count
                string_values group
            in
            go_pred (pred :: preds) rest
      in
      let* preds = go_pred [] groups in
      go_pattern (p + 1) (preds :: acc)
  in
  go_pattern 0 []

let inspect_in_instance source (linked : Grammar.linked) =
  let { Grammar.store; core_instance = core; language } = linked in
  let* addr, len = Grammar.write_guest store core source in
  let* record_ptr =
    Grammar.call store core "sinter_query_inspect" [ language; addr; len ]
  in
  Grammar.read_record store core record_ptr ~length_of:Fun.id

(* @satisfies packs#{validate-packs@r1, end-parses@r1}
   Query compilation validates UTF-8, runs [ts_query_new] inside a fresh
   bounded grammar store, checks captures, role quantifiers, and all ten text
   predicates, and pre-compiles ECMA-262 2025 regex patterns under depth and
   memory limits. *)
let compile ?limits ?pattern_depth ?pattern_memory grammar kind source =
  match Text.decode source with
  | Error err -> Error (Invalid (Not_utf_8 err))
  | Ok _ -> (
      let len = String.length source in
      if Grammar.too_long len then Error (Stopped Query_too_long)
      else
        let limits =
          match limits with
          | Some limits -> limits
          | None -> Limits.query_default ~byte_length:len
        in
        let inspected_result =
          Grammar.with_instance ~limits grammar (fun linked ->
              match Result.bind linked (inspect_in_instance source) with
              | Error failure -> (
                  match Grammar.classify_failure failure with
                  | `Trap msg -> Error (Engine_fault msg)
                  | `Stopped stop -> Error (Stopped stop)
                  | `Fault msg -> Error (Engine_fault msg))
              | Ok None ->
                  Error (Engine_fault "query inspection record outside memory")
              | Ok (Some record) -> (
                  match decode_inspect record with
                  | None ->
                      Error (Engine_fault "malformed query inspect record")
                  | Some inspected -> Ok inspected))
        in
        let* inspected = inspected_result in
        match inspected with
        | Inspect_error (kind, byte_offset) ->
            Error (Invalid (Tree_sitter { kind; byte_offset }))
        | Inspect_too_many_patterns -> Error (Stopped Too_many_patterns)
        | Inspect_ok
            {
              pattern_count;
              capture_names;
              string_values;
              quantifiers;
              raw_steps;
            } ->
            let capture_count = Array.length capture_names in
            let* captures = classify_captures kind capture_names in
            let* pattern_roles =
              check_role_quantifiers kind captures ~pattern_count ~capture_count
                quantifiers
            in
            let* pattern_predicates =
              compile_all_predicates ?pattern_depth ?pattern_memory
                ~capture_count string_values raw_steps
            in
            Ok
              {
                kind;
                grammar_name = Grammar.grammar_name grammar;
                source;
                captures;
                pattern_roles;
                pattern_predicates;
              })

let kind query = query.kind
let grammar_name query = query.grammar_name
let pattern_count query = Array.length query.pattern_roles
let source query = query.source
let capture_count query = Array.length query.captures
let capture_kind query id = query.captures.(id)
let pattern_role query pattern_index = query.pattern_roles.(pattern_index)

let nodes_of captures target_cid =
  List.filter_map
    (fun (cid, node_order) ->
      if cid = target_cid then Some node_order else None)
    captures
  |> List.sort_uniq Int.compare

let eval_one ?pattern_steps ?pattern_memory captures node_text = function
  | Eq_string { quantifier; negated; capture; expected } ->
      let nodes = nodes_of captures capture in
      let check node =
        let eq = Text.equal (node_text node) expected in
        if negated then not eq else eq
      in
      Ok
        (match quantifier with
        | All -> List.for_all check nodes
        | Any -> List.exists check nodes)
  | Eq_capture { quantifier; negated; left; right } ->
      let lefts = nodes_of captures left in
      let rights = nodes_of captures right in
      let check l r =
        let eq = Text.equal (node_text l) (node_text r) in
        if negated then not eq else eq
      in
      let rec pair_all ls rs =
        match (ls, rs) with
        | l :: lt, r :: rt -> check l r && pair_all lt rt
        | _ -> true
      in
      let rec pair_any ls rs =
        match (ls, rs) with
        | l :: lt, r :: rt -> check l r || pair_any lt rt
        | _ -> false
      in
      Ok
        (match quantifier with
        | All -> pair_all lefts rights
        | Any -> pair_any lefts rights)
  | Match { quantifier; negated; capture; pattern } -> (
      let nodes = nodes_of captures capture in
      let rec go_all = function
        | [] -> Ok true
        | node :: rest -> (
            match
              Pattern.test ?steps:pattern_steps ?memory:pattern_memory pattern
                (node_text node)
            with
            | Error Pattern.Steps -> Error Grammar.Pattern_steps
            | Error Pattern.Memory -> Error Grammar.Pattern_memory
            | Ok matched ->
                let ok = if negated then not matched else matched in
                if ok then go_all rest else Ok false)
      in
      let rec go_any = function
        | [] -> Ok false
        | node :: rest -> (
            match
              Pattern.test ?steps:pattern_steps ?memory:pattern_memory pattern
                (node_text node)
            with
            | Error Pattern.Steps -> Error Grammar.Pattern_steps
            | Error Pattern.Memory -> Error Grammar.Pattern_memory
            | Ok matched ->
                let ok = if negated then not matched else matched in
                if ok then Ok true else go_any rest)
      in
      match quantifier with All -> go_all nodes | Any -> go_any nodes)
  | Any_of { negated; capture; values } ->
      let nodes = nodes_of captures capture in
      let check node =
        let text = node_text node in
        let in_set = List.exists (Text.equal text) values in
        if negated then not in_set else in_set
      in
      Ok (List.for_all check nodes)

(* @satisfies packs#parse-files@r1
   Text predicates pair captures in parse-tree order, evaluate universal
   predicates vacuously on zero pairs and existential predicates as [false] on
   zero pairs, and propagate RegExp resource limits as stops. *)
let eval_predicates ?pattern_steps ?pattern_memory query ~pattern_index
    ~captures ~node_text =
  let rec go = function
    | [] -> Ok true
    | pred :: rest -> (
        match
          eval_one ?pattern_steps ?pattern_memory captures node_text pred
        with
        | Error _ as err -> err
        | Ok true -> go rest
        | Ok false -> Ok false)
  in
  go query.pattern_predicates.(pattern_index)
