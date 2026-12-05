(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Grammar_name = Sinter_pack_descriptor.Grammar_name
module Int_map = Map.Make (Int)

module Role_key = struct
  type t = Query.role * int

  let compare = Stdlib.compare
end

module Role_map = Map.Make (Role_key)

type comment_node = {
  node_order : int;
  slice : Text.slice;
  node_type : Text.t;
  tagged : bool;
}

type definition_node = {
  node_order : int;
  slice : Text.slice;
  node_type : Text.t;
}

type decoration_node = {
  node_order : int;
  slice : Text.slice;
  node_type : Text.t;
}

type test_kind = Test_case | Test_suite
type name_piece = Text_piece of Text.t | Placeholder of Text.t
type own_name = name_piece list
type name_path = own_name list

type test_node = {
  node_order : int;
  slice : Text.slice;
  node_type : Text.t;
  kind : test_kind;
  own_name : own_name;
  name_path : name_path;
  enclosing_suites : int list;
}

type nodes = {
  comments : comment_node list;
  definitions : definition_node list;
  decorations : decoration_node list;
  tests : test_node list;
}

type outcome = Parsed of nodes | Parse_failure
type run_error = Stopped of Grammar.limit_stop | Engine_fault of string

type queries = {
  grammar_name : Grammar_name.t;
  comment : Query.t;
  definition : Query.t option;
  test : Query.t option;
}

let equal_name_piece a b =
  match (a, b) with
  | Text_piece x, Text_piece y | Placeholder x, Placeholder y -> Text.equal x y
  | Text_piece _, Placeholder _ | Placeholder _, Text_piece _ -> false

let equal_own_name a b = List.equal equal_name_piece a b
let equal_name_path a b = List.equal equal_own_name a b

(* @satisfies packs#parse-files@r1
   Node enclosure checks parse-tree order and slice containment per
   [packs#enclosed-node@r1]. *)
let encloses = Parse_tree.encloses_slice

let check_query expected_grammar expected_kind label query =
  if Query.kind query <> expected_kind then
    invalid_arg
      ("Sinter_grammars.File_parse.make_queries: wrong query kind for " ^ label)
  else if not (Grammar_name.equal (Query.grammar_name query) expected_grammar)
  then
    invalid_arg
      ("Sinter_grammars.File_parse.make_queries: grammar mismatch for " ^ label)
  else ()

let make_queries grammar ~comment ?definition ?test () =
  let gname = Grammar.grammar_name grammar in
  check_query gname Query.Comment "comment" comment;
  Option.iter (check_query gname Query.Definition "definition") definition;
  Option.iter (check_query gname Query.Test "test") test;
  { grammar_name = gname; comment; definition; test }

let ( let* ) = Result.bind

module Opt = struct
  let ( let* ) = Option.bind
end

let read_u32 bytes pos =
  if pos > String.length bytes - 4 then None
  else Some (Int32.to_int (String.get_int32_le bytes pos) land 0xFFFF_FFFF)

type raw_match = { pattern_index : int; captures : (int * int) list }
type exec_decoded = Exec_error | Exec_match_limit | Exec_ok of raw_match list

let decode_matches record ~pattern_count ~capture_count ~node_count =
  let open Opt in
  let total = String.length record in
  let* declared = read_u32 record 0 in
  let* status = read_u32 record 4 in
  if declared <> total then None
  else
    match status with
    | 0 when total = 8 -> Some Exec_error
    | 2 when total = 8 -> Some Exec_match_limit
    | 1 ->
        let* match_count = read_u32 record 8 in
        let rec read_caps at remaining acc =
          if remaining = 0 then Some (List.rev acc, at)
          else
            let* cid = read_u32 record at in
            let* nid = read_u32 record (at + 4) in
            if cid < capture_count && nid < node_count then
              read_caps (at + 8) (remaining - 1) ((cid, nid) :: acc)
            else None
        in
        let rec read_all at remaining acc =
          if remaining = 0 then
            if at = total then Some (Exec_ok (List.rev acc)) else None
          else
            let* pat = read_u32 record at in
            let* cap_cnt = read_u32 record (at + 4) in
            if pat < pattern_count then
              let* captures, next = read_caps (at + 8) cap_cnt [] in
              read_all next (remaining - 1)
                ({ pattern_index = pat; captures } :: acc)
            else None
        in
        read_all 12 match_count []
    | _ -> None

type instance_error = Instance_parse_failure | Instance_error of run_error

let lift_wasm = function
  | Ok v -> Ok v
  | Error failure -> (
      match Grammar.classify_failure failure with
      | `Trap _ -> Error Instance_parse_failure
      | `Stopped stop -> Error (Instance_error (Stopped stop))
      | `Fault msg -> Error (Instance_error (Engine_fault msg)))

let exec_query_in_instance store core language idx_ptr tree query =
  let src = Query.source query in
  let* addr, len = lift_wasm (Grammar.write_guest store core src) in
  let* rec_ptr =
    lift_wasm
      (Grammar.call store core "sinter_query_exec"
         [ language; idx_ptr; addr; len ])
  in
  let* record_opt =
    lift_wasm (Grammar.read_record store core rec_ptr ~length_of:Fun.id)
  in
  let* () = lift_wasm (Grammar.call_void store core "free" [ addr ]) in
  let* () = lift_wasm (Grammar.call_void store core "free" [ rec_ptr ]) in
  match record_opt with
  | None ->
      Error
        (Instance_error (Engine_fault "query match record lies outside memory"))
  | Some record -> (
      match
        decode_matches record
          ~pattern_count:(Query.pattern_count query)
          ~capture_count:(Query.capture_count query)
          ~node_count:(Parse_tree.node_count tree)
      with
      | None ->
          Error (Instance_error (Engine_fault "malformed query match record"))
      | Some Exec_error ->
          Error
            (Instance_error
               (Engine_fault "validated query failed in parse instance"))
      | Some Exec_match_limit ->
          Error (Instance_error (Stopped Grammar.Match_limit))
      | Some (Exec_ok matches) -> Ok matches)

let exec_optional_query store core language idx_ptr tree = function
  | None -> Ok None
  | Some query ->
      Result.map
        (fun ms -> Some (query, ms))
        (exec_query_in_instance store core language idx_ptr tree query)

type instance_run = {
  tree : Parse_tree.t;
  comment_matches : raw_match list;
  definition_matches : (Query.t * raw_match list) option;
  test_matches : (Query.t * raw_match list) option;
}

let run_in_instance grammar queries indexed bytes (linked : Grammar.linked) =
  let { Grammar.store; core_instance = core; language } = linked in
  let* addr, len = lift_wasm (Grammar.write_guest store core bytes) in
  let* tree_ptr =
    lift_wasm
      (Grammar.call store core "sinter_parse_tree" [ language; addr; len ])
  in
  if tree_ptr = 0 then Error Instance_parse_failure
  else
    let* idx_ptr =
      lift_wasm
        (Grammar.call store core "sinter_tree_index" [ language; tree_ptr ])
    in
    let* rec_ptr =
      lift_wasm (Grammar.call store core "sinter_tree_index_record" [ idx_ptr ])
    in
    let* tree_record =
      lift_wasm
        (Grammar.read_record store core rec_ptr ~length_of:(fun count ->
             8 + (16 * count)))
    in
    match tree_record with
    | None -> Error Instance_parse_failure
    | Some tree_record -> (
        match
          Parse_tree.decode
            ~node_types:(Grammar.raw_node_types grammar)
            indexed tree_record
        with
        | Error _ -> Error Instance_parse_failure
        | Ok tree ->
            if Parse_tree.root_has_error tree then Error Instance_parse_failure
            else
              let* comment_matches =
                exec_query_in_instance store core language idx_ptr tree
                  queries.comment
              in
              let* definition_matches =
                exec_optional_query store core language idx_ptr tree
                  queries.definition
              in
              let* test_matches =
                exec_optional_query store core language idx_ptr tree
                  queries.test
              in
              Ok { tree; comment_matches; definition_matches; test_matches })

type validated_match = {
  pattern_index : int;
  captures : (int * int * Text.t) list;
  role : Query.role;
  role_node : int;
  role_slice : Text.slice;
  role_type : Text.t;
}

(* @satisfies packs#parse-files@r1
   Raw matches from every query file are checked before predicate evaluation so
   any captured node without a valid slice or any role-captured node without a
   valid UTF-8 symbol name produces a parse failure with no nodes. *)
let check_raw_matches tree indexed query matches =
  let open Opt in
  let validate_match ({ pattern_index; captures } : raw_match) =
    let role, role_cid = Query.pattern_role query pattern_index in
    let rec go role_info acc = function
      | [] ->
          let* role_node, role_slice, role_type = role_info in
          Some
            {
              pattern_index;
              captures = List.rev acc;
              role;
              role_node;
              role_slice;
              role_type;
            }
      | (cid, nid) :: rest ->
          let* node = Parse_tree.node tree nid in
          let* slice = Parse_tree.slice tree node in
          let* text = Text.Indexed.sub indexed slice in
          if cid = role_cid then
            let* node_type = Parse_tree.node_type tree node in
            go (Some (nid, slice, node_type)) ((cid, nid, text) :: acc) rest
          else go role_info ((cid, nid, text) :: acc) rest
    in
    go None [] captures
  in
  let rec go acc = function
    | [] -> Some (List.rev acc)
    | m :: rest ->
        let* vm = validate_match m in
        go (vm :: acc) rest
  in
  go [] matches

let check_optional_matches tree indexed = function
  | None -> Some None
  | Some (query, matches) ->
      Option.map
        (fun validated -> Some (query, validated))
        (check_raw_matches tree indexed query matches)

type kept_entry = {
  min_pattern : int;
  slice : Text.slice;
  node_type : Text.t;
  captures : (Query.capture_kind * int * Text.t) list;
}

let collect_kept ?pattern_steps ?pattern_memory query validated_matches =
  let rec go kept = function
    | [] -> Ok kept
    | { pattern_index; captures; role; role_node; role_slice; role_type }
      :: rest -> (
        match
          Query.eval_predicates ?pattern_steps ?pattern_memory query
            ~pattern_index ~captures
        with
        | Error stop -> Error (Stopped stop)
        | Ok false -> go kept rest
        | Ok true ->
            let public_caps =
              List.filter_map
                (fun (cid, nid, text) ->
                  match Query.capture_kind query cid with
                  | Query.Private -> None
                  | kind -> Some (kind, nid, text))
                captures
            in
            let key = (role, role_node) in
            let kept =
              match Role_map.find_opt key kept with
              | None ->
                  Role_map.add key
                    {
                      min_pattern = pattern_index;
                      slice = role_slice;
                      node_type = role_type;
                      captures = public_caps;
                    }
                    kept
              | Some entry ->
                  if pattern_index < entry.min_pattern then
                    Role_map.add key
                      {
                        min_pattern = pattern_index;
                        slice = role_slice;
                        node_type = role_type;
                        captures = public_caps;
                      }
                      kept
                  else if pattern_index = entry.min_pattern then
                    Role_map.add key
                      {
                        entry with
                        captures = List.rev_append public_caps entry.captures;
                      }
                      kept
                  else kept
            in
            go kept rest)
  in
  go Role_map.empty validated_matches

let extract_comments kept =
  let by_order =
    Role_map.fold
      (fun (_, nid) entry acc ->
        Int_map.add nid (entry.slice, entry.node_type) acc)
      kept Int_map.empty
  in
  Int_map.bindings by_order
  |> List.map (fun (node_order, (slice, node_type)) ->
      let has_comment = Role_map.mem (Query.Role_comment, node_order) kept in
      let has_untagged = Role_map.mem (Query.Role_untagged, node_order) kept in
      { node_order; slice; node_type; tagged = has_comment && not has_untagged })

let extract_role_nodes kept target_role build =
  Role_map.fold
    (fun (role, node_order) entry acc ->
      if role = target_role then
        build node_order entry.slice entry.node_type :: acc
      else acc)
    kept []
  |> List.rev

let extract_tests kept =
  let by_order =
    Role_map.fold
      (fun (_, nid) entry acc ->
        Int_map.add nid (entry.slice, entry.node_type) acc)
      kept Int_map.empty
  in
  let items =
    Int_map.bindings by_order
    |> List.map (fun (node_order, (slice, node_type)) ->
        (node_order, slice, node_type))
    |> Array.of_list
  in
  let count = Array.length items in
  let index_list = List.init count Fun.id in
  let indices = Array.init count Fun.id in
  let has_suite_role =
    Array.init count (fun i ->
        let nid, _, _ = items.(i) in
        Role_map.mem (Query.Role_suite, nid) kept)
  in
  let has_case_role =
    Array.init count (fun i ->
        let nid, _, _ = items.(i) in
        Role_map.mem (Query.Role_case, nid) kept)
  in
  let own_names =
    Array.init count (fun i ->
        let nid, _, _ = items.(i) in
        let add_from pieces role =
          match Role_map.find_opt (role, nid) kept with
          | None -> pieces
          | Some entry ->
              List.fold_left
                (fun acc (ckind, cap_nid, txt) ->
                  match ckind with
                  | Query.Test_placeholder ->
                      Int_map.add cap_nid (Placeholder txt) acc
                  | Query.Test_name ->
                      if Int_map.mem cap_nid acc then acc
                      else Int_map.add cap_nid (Text_piece txt) acc
                  | _ -> acc)
                pieces entry.captures
        in
        let pieces = add_from Int_map.empty Query.Role_case in
        let pieces = add_from pieces Query.Role_suite in
        List.map snd (Int_map.bindings pieces))
  in
  let is_enclosed i j =
    let ord_i, slice_i, _ = items.(i) and ord_j, slice_j, _ = items.(j) in
    encloses ~node_order:ord_i ~slice:slice_i ~other_order:ord_j
      ~other_slice:slice_j
  in
  let is_suite =
    Array.init count (fun i ->
        has_suite_role.(i)
        || Array.exists (fun j -> has_case_role.(j) && is_enclosed i j) indices)
  in
  List.init count (fun i ->
      let node_order, slice, node_type = items.(i) in
      let enclosing_suites =
        List.filter (fun s -> is_suite.(s) && is_enclosed s i) index_list
      in
      let own_name = own_names.(i) in
      let name_path =
        List.map (fun s -> own_names.(s)) enclosing_suites @ [ own_name ]
      in
      let kind = if is_suite.(i) then Test_suite else Test_case in
      {
        node_order;
        slice;
        node_type;
        kind;
        own_name;
        name_path;
        enclosing_suites;
      })

let total_query_bytes queries =
  let base = String.length (Query.source queries.comment) in
  let def =
    match queries.definition with
    | None -> 0
    | Some q -> String.length (Query.source q)
  in
  let test =
    match queries.test with
    | None -> 0
    | Some q -> String.length (Query.source q)
  in
  base + def + test

(* @satisfies packs#{parse-files@r1, isolate-grammars@r1, end-parses@r1}
   File parsing executes the grammar parser and all present query files inside
   one fresh isolated bounded WebAssembly store (keeping tree-sitter's default
   UINT32_MAX query-cursor match limit so no in-progress match is dropped),
   validates all captured slices and role symbol names before predicate
   evaluation, joins and filters kept matches, and extracts comment,
   definition, decoration, and test nodes in parse-tree order. *)
let parse_indexed ?limits ?pattern_steps ?pattern_memory grammar queries indexed
    =
  if
    not (Grammar_name.equal (Grammar.grammar_name grammar) queries.grammar_name)
  then
    invalid_arg
      "Sinter_grammars.File_parse.parse_indexed: query bundle belongs to a \
       different grammar"
  else
    let bytes = Parse_tree.parse_text (Text.Indexed.text indexed) in
    let text_len = String.length bytes in
    if Grammar.too_long text_len then Error (Stopped Grammar.Text_too_long)
    else
      let limits =
        match limits with
        | Some limits -> limits
        | None ->
            let byte_length = text_len + total_query_bytes queries in
            Limits.parse_default ~byte_length
      in
      let run_result =
        Grammar.with_instance ~limits grammar (fun linked ->
            let* linked = lift_wasm linked in
            run_in_instance grammar queries indexed bytes linked)
      in
      match run_result with
      | Error Instance_parse_failure -> Ok Parse_failure
      | Error (Instance_error err) -> Error err
      | Ok { tree; comment_matches; definition_matches; test_matches } -> (
          let validated =
            let open Opt in
            let* comment_valid =
              check_raw_matches tree indexed queries.comment comment_matches
            in
            let* def_valid =
              check_optional_matches tree indexed definition_matches
            in
            let* test_valid =
              check_optional_matches tree indexed test_matches
            in
            Some (comment_valid, def_valid, test_valid)
          in
          match validated with
          | None -> Ok Parse_failure
          | Some (comment_valid, def_valid, test_valid) ->
              let* comment_kept =
                collect_kept ?pattern_steps ?pattern_memory queries.comment
                  comment_valid
              in
              let* def_kept_opt =
                match def_valid with
                | None -> Ok None
                | Some (q, ms) ->
                    Result.map Option.some
                      (collect_kept ?pattern_steps ?pattern_memory q ms)
              in
              let* test_kept_opt =
                match test_valid with
                | None -> Ok None
                | Some (q, ms) ->
                    Result.map Option.some
                      (collect_kept ?pattern_steps ?pattern_memory q ms)
              in
              let comments = extract_comments comment_kept in
              let definitions =
                match def_kept_opt with
                | None -> []
                | Some kept ->
                    extract_role_nodes kept Query.Role_definition
                      (fun node_order slice node_type ->
                        ({ node_order; slice; node_type } : definition_node))
              in
              let decorations =
                match def_kept_opt with
                | None -> []
                | Some kept ->
                    extract_role_nodes kept Query.Role_decoration
                      (fun node_order slice node_type ->
                        { node_order; slice; node_type })
              in
              let tests =
                match test_kept_opt with
                | None -> []
                | Some kept -> extract_tests kept
              in
              Ok (Parsed { comments; definitions; decorations; tests }))

let parse ?limits ?pattern_steps ?pattern_memory grammar queries text =
  parse_indexed ?limits ?pattern_steps ?pattern_memory grammar queries
    (Text.Indexed.of_text text)
