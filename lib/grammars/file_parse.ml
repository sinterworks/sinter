(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Grammar_name = Sinter_pack_descriptor.Grammar_name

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
let encloses ~node_order ~slice ~other_order ~other_slice =
  node_order < other_order
  && slice.Text.from <= other_slice.Text.from
  && slice.Text.to_ >= other_slice.Text.to_

let check_query expected_grammar expected_kind label query =
  if Query.kind query <> expected_kind then
    invalid_arg
      ("Sinter_grammars.File_parse.make_queries: wrong query kind for " ^ label);
  if not (Grammar_name.equal (Query.grammar_name query) expected_grammar) then
    invalid_arg
      ("Sinter_grammars.File_parse.make_queries: grammar mismatch for " ^ label)

let make_queries grammar ~comment ?definition ?test () =
  let gname = Grammar.grammar_name grammar in
  check_query gname Query.Comment "comment" comment;
  Option.iter (check_query gname Query.Definition "definition") definition;
  Option.iter (check_query gname Query.Test "test") test;
  { grammar_name = gname; comment; definition; test }

let ( let* ) = Result.bind

let read_u32 bytes pos =
  if pos < 0 || pos > String.length bytes - 4 then None
  else Some (Int32.to_int (String.get_int32_le bytes pos) land 0xFFFF_FFFF)

type raw_match = { pattern_index : int; captures : (int * int) list }
type exec_decoded = Exec_error | Exec_match_limit | Exec_ok of raw_match list

let decode_matches record ~pattern_count ~capture_count ~node_count =
  let total = String.length record in
  match (read_u32 record 0, read_u32 record 4) with
  | Some declared, Some status when declared = total -> (
      match status with
      | 0 when total = 8 -> Some Exec_error
      | 2 when total = 8 -> Some Exec_match_limit
      | 1 -> (
          match read_u32 record 8 with
          | None -> None
          | Some match_count ->
              let rec read_caps at remaining acc =
                if remaining = 0 then Some (List.rev acc, at)
                else
                  match (read_u32 record at, read_u32 record (at + 4)) with
                  | Some cid, Some nid
                    when cid < capture_count && nid < node_count ->
                      read_caps (at + 8) (remaining - 1) ((cid, nid) :: acc)
                  | _ -> None
              in
              let rec read_all at remaining acc =
                if remaining = 0 then
                  if at = total then Some (Exec_ok (List.rev acc)) else None
                else
                  match (read_u32 record at, read_u32 record (at + 4)) with
                  | Some pat, Some cap_cnt when pat < pattern_count -> (
                      match read_caps (at + 8) cap_cnt [] with
                      | None -> None
                      | Some (captures, next) ->
                          read_all next (remaining - 1)
                            ({ pattern_index = pat; captures } :: acc))
                  | _ -> None
              in
              read_all 12 match_count [])
      | _ -> None)
  | _ -> None

let exec_query_in_instance store core language idx_ptr tree query =
  let src = Query.source query in
  let* addr, len = Grammar.write_guest store core src in
  let* rec_ptr =
    Grammar.call store core "sinter_query_exec" [ language; idx_ptr; addr; len ]
  in
  let* record_opt = Grammar.read_record store core rec_ptr ~length_of:Fun.id in
  let* () = Grammar.call_void store core "free" [ addr ] in
  let* () = Grammar.call_void store core "free" [ rec_ptr ] in
  match record_opt with
  | None -> Ok (Error (Engine_fault "query match record lies outside memory"))
  | Some record -> (
      match
        decode_matches record
          ~pattern_count:(Query.pattern_count query)
          ~capture_count:(Query.capture_count query)
          ~node_count:(Parse_tree.node_count tree)
      with
      | None -> Ok (Error (Engine_fault "malformed query match record"))
      | Some Exec_error ->
          Ok (Error (Engine_fault "validated query failed in parse instance"))
      | Some Exec_match_limit -> Ok (Error (Stopped Grammar.Match_limit))
      | Some (Exec_ok matches) -> Ok (Ok matches))

type instance_run =
  | Run_parse_failure
  | Run_matches of {
      tree : Parse_tree.t;
      comment_matches : raw_match list;
      definition_matches : raw_match list option;
      test_matches : raw_match list option;
    }

let run_in_instance grammar queries indexed bytes (linked : Grammar.linked) =
  let { Grammar.store; core_instance = core; language } = linked in
  let* parser = Grammar.call store core "sinter_parser" [ language ] in
  if parser = 0 then Ok (Ok Run_parse_failure)
  else
    let* addr, len = Grammar.write_guest store core bytes in
    let* tree_ptr =
      Grammar.call store core "sinter_parse_tree" [ parser; addr; len ]
    in
    if tree_ptr = 0 then Ok (Ok Run_parse_failure)
    else
      let* idx_ptr =
        Grammar.call store core "sinter_tree_index" [ language; tree_ptr ]
      in
      let* rec_ptr =
        Grammar.call store core "sinter_tree_index_record" [ idx_ptr ]
      in
      let* tree_record =
        Grammar.read_record store core rec_ptr ~length_of:(fun count ->
            8 + (16 * count))
      in
      match tree_record with
      | None -> Ok (Ok Run_parse_failure)
      | Some tree_record -> (
          match
            Parse_tree.decode
              ~node_types:(Grammar.raw_node_types grammar)
              indexed tree_record
          with
          | Error _ -> Ok (Ok Run_parse_failure)
          | Ok tree -> (
              if Parse_tree.root_has_error tree then Ok (Ok Run_parse_failure)
              else
                let* comment_res =
                  exec_query_in_instance store core language idx_ptr tree
                    queries.comment
                in
                match comment_res with
                | Error err -> Ok (Error err)
                | Ok comment_matches -> (
                    let* def_res =
                      match queries.definition with
                      | None -> Ok (Ok None)
                      | Some q ->
                          Result.map (Result.map Option.some)
                            (exec_query_in_instance store core language idx_ptr
                               tree q)
                    in
                    match def_res with
                    | Error err -> Ok (Error err)
                    | Ok definition_matches -> (
                        let* test_res =
                          match queries.test with
                          | None -> Ok (Ok None)
                          | Some q ->
                              Result.map (Result.map Option.some)
                                (exec_query_in_instance store core language
                                   idx_ptr tree q)
                        in
                        match test_res with
                        | Error err -> Ok (Error err)
                        | Ok test_matches ->
                            Ok
                              (Ok
                                 (Run_matches
                                    {
                                      tree;
                                      comment_matches;
                                      definition_matches;
                                      test_matches;
                                    }))))))

let node_slice_of tree node_order =
  match Parse_tree.node tree node_order with
  | None -> None
  | Some node -> Parse_tree.slice tree node

let node_type_of tree node_order =
  match Parse_tree.node tree node_order with
  | None -> None
  | Some node -> Parse_tree.node_type tree node

(* @satisfies packs#parse-files@r1
   Raw matches from every query file are checked before predicate evaluation so
   any captured node without a valid slice or any role-captured node without a
   valid UTF-8 symbol name produces a parse failure with no nodes. *)
let check_raw_matches tree query matches =
  List.for_all
    (fun { captures; _ } ->
      List.for_all
        (fun (cid, nid) ->
          match node_slice_of tree nid with
          | None -> false
          | Some _ -> (
              match Query.capture_kind query cid with
              | Query.Role _ -> Option.is_some (node_type_of tree nid)
              | _ -> true))
        captures)
    matches

type kept_entry = {
  min_pattern : int;
  mutable captures : (Query.capture_kind * int) list;
}

let collect_kept ?pattern_steps ?pattern_memory query ~node_text raw_matches =
  let table : (Query.role * int, kept_entry) Hashtbl.t = Hashtbl.create 16 in
  let rec go = function
    | [] -> Ok table
    | { pattern_index; captures } :: rest -> (
        match
          Query.eval_predicates ?pattern_steps ?pattern_memory query
            ~pattern_index ~captures ~node_text
        with
        | Error stop -> Error (Stopped stop)
        | Ok false -> go rest
        | Ok true ->
            let role, role_cid = Query.pattern_role query pattern_index in
            let role_node_opt =
              List.find_map
                (fun (cid, nid) -> if cid = role_cid then Some nid else None)
                captures
            in
            (match role_node_opt with
            | None -> ()
            | Some role_node -> (
                let public_caps =
                  List.filter_map
                    (fun (cid, nid) ->
                      match Query.capture_kind query cid with
                      | Query.Private -> None
                      | kind -> Some (kind, nid))
                    captures
                in
                let key = (role, role_node) in
                match Hashtbl.find_opt table key with
                | None ->
                    Hashtbl.add table key
                      { min_pattern = pattern_index; captures = public_caps }
                | Some entry ->
                    if pattern_index < entry.min_pattern then
                      Hashtbl.replace table key
                        { min_pattern = pattern_index; captures = public_caps }
                    else if pattern_index = entry.min_pattern then
                      entry.captures <-
                        List.rev_append public_caps entry.captures));
            go rest)
  in
  go raw_matches

let require_slice_and_type tree node_order =
  match (node_slice_of tree node_order, node_type_of tree node_order) with
  | Some slice, Some node_type -> Some (slice, node_type)
  | _ -> None

let extract_comments tree kept =
  let orders =
    Hashtbl.fold (fun (_, nid) _ acc -> nid :: acc) kept []
    |> List.sort_uniq Int.compare
  in
  List.filter_map
    (fun node_order ->
      Option.map
        (fun (slice, node_type) ->
          let has_comment = Hashtbl.mem kept (Query.Role_comment, node_order) in
          let has_untagged =
            Hashtbl.mem kept (Query.Role_untagged, node_order)
          in
          {
            node_order;
            slice;
            node_type;
            tagged = has_comment && not has_untagged;
          })
        (require_slice_and_type tree node_order))
    orders

let extract_role_nodes tree kept target_role build =
  let orders =
    Hashtbl.fold
      (fun (role, nid) _ acc -> if role = target_role then nid :: acc else acc)
      kept []
    |> List.sort_uniq Int.compare
  in
  List.filter_map
    (fun node_order ->
      Option.map
        (fun (slice, node_type) -> build node_order slice node_type)
        (require_slice_and_type tree node_order))
    orders

let extract_tests tree kept ~node_text =
  let orders =
    Hashtbl.fold (fun (_, nid) _ acc -> nid :: acc) kept []
    |> List.sort_uniq Int.compare
  in
  let items =
    List.filter_map
      (fun node_order ->
        Option.map
          (fun (slice, node_type) -> (node_order, slice, node_type))
          (require_slice_and_type tree node_order))
      orders
    |> Array.of_list
  in
  let count = Array.length items in
  let has_suite_role =
    Array.init count (fun i ->
        let nid, _, _ = items.(i) in
        Hashtbl.mem kept (Query.Role_suite, nid))
  in
  let has_case_role =
    Array.init count (fun i ->
        let nid, _, _ = items.(i) in
        Hashtbl.mem kept (Query.Role_case, nid))
  in
  let own_names =
    Array.init count (fun i ->
        let nid, _, _ = items.(i) in
        let pieces : (int, bool) Hashtbl.t = Hashtbl.create 4 in
        let add_from role =
          match Hashtbl.find_opt kept (role, nid) with
          | None -> ()
          | Some entry ->
              List.iter
                (fun (ckind, cap_nid) ->
                  match ckind with
                  | Query.Test_placeholder ->
                      Hashtbl.replace pieces cap_nid true
                  | Query.Test_name ->
                      if not (Hashtbl.mem pieces cap_nid) then
                        Hashtbl.add pieces cap_nid false
                  | _ -> ())
                entry.captures
        in
        add_from Query.Role_case;
        add_from Query.Role_suite;
        let cap_orders =
          Hashtbl.fold (fun cap_nid _ acc -> cap_nid :: acc) pieces []
          |> List.sort_uniq Int.compare
        in
        List.map
          (fun cap_nid ->
            let txt = node_text cap_nid in
            if Hashtbl.find pieces cap_nid then Placeholder txt
            else Text_piece txt)
          cap_orders)
  in
  let is_enclosed i j =
    let ord_i, slice_i, _ = items.(i) and ord_j, slice_j, _ = items.(j) in
    encloses ~node_order:ord_i ~slice:slice_i ~other_order:ord_j
      ~other_slice:slice_j
  in
  let is_suite =
    Array.init count (fun i ->
        if has_suite_role.(i) then true
        else
          let rec check j =
            if j >= count then false
            else if has_case_role.(j) && is_enclosed i j then true
            else check (j + 1)
          in
          check (i + 1))
  in
  List.init count (fun i ->
      let node_order, slice, node_type = items.(i) in
      let rec suites s acc =
        if s >= i then List.rev acc
        else if is_suite.(s) && is_enclosed s i then suites (s + 1) (s :: acc)
        else suites (s + 1) acc
      in
      let enclosing_suites = suites 0 [] in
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
   one fresh isolated bounded WebAssembly store, validates all captured slices
   and role symbol names before predicate evaluation, joins and filters kept
   matches, and extracts comment, definition, decoration, and test nodes in
   parse-tree order. *)
let parse_indexed ?limits ?pattern_steps ?pattern_memory grammar queries indexed
    =
  if
    not (Grammar_name.equal (Grammar.grammar_name grammar) queries.grammar_name)
  then
    invalid_arg
      "Sinter_grammars.File_parse.parse_indexed: query bundle belongs to a \
       different grammar";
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
          match
            Result.bind linked (run_in_instance grammar queries indexed bytes)
          with
          | Error failure -> (
              match Grammar.classify_failure failure with
              | `Trap _ -> Ok Run_parse_failure
              | `Stopped stop -> Error (Stopped stop)
              | `Fault msg -> Error (Engine_fault msg))
          | Ok (Error err) -> Error err
          | Ok (Ok run) -> Ok run)
    in
    let* run = run_result in
    match run with
    | Run_parse_failure -> Ok Parse_failure
    | Run_matches { tree; comment_matches; definition_matches; test_matches } ->
        let all_valid =
          check_raw_matches tree queries.comment comment_matches
          && (match (queries.definition, definition_matches) with
            | Some q, Some ms -> check_raw_matches tree q ms
            | _ -> true)
          &&
          match (queries.test, test_matches) with
          | Some q, Some ms -> check_raw_matches tree q ms
          | _ -> true
        in
        if not all_valid then Ok Parse_failure
        else
          let text_cache : (int, Text.t) Hashtbl.t = Hashtbl.create 32 in
          let node_text node_order =
            match Hashtbl.find_opt text_cache node_order with
            | Some txt -> txt
            | None ->
                let txt =
                  match node_slice_of tree node_order with
                  | None -> Text.empty
                  | Some slice -> (
                      match Text.Indexed.sub indexed slice with
                      | Some sub -> sub
                      | None -> Text.empty)
                in
                Hashtbl.add text_cache node_order txt;
                txt
          in
          let* comment_kept =
            collect_kept ?pattern_steps ?pattern_memory queries.comment
              ~node_text comment_matches
          in
          let* def_kept_opt =
            match (queries.definition, definition_matches) with
            | Some q, Some ms ->
                Result.map Option.some
                  (collect_kept ?pattern_steps ?pattern_memory q ~node_text ms)
            | _ -> Ok None
          in
          let* test_kept_opt =
            match (queries.test, test_matches) with
            | Some q, Some ms ->
                Result.map Option.some
                  (collect_kept ?pattern_steps ?pattern_memory q ~node_text ms)
            | _ -> Ok None
          in
          let comments = extract_comments tree comment_kept in
          let definitions =
            match def_kept_opt with
            | None -> []
            | Some kept ->
                extract_role_nodes tree kept Query.Role_definition
                  (fun node_order slice node_type ->
                    ({ node_order; slice; node_type } : definition_node))
          in
          let decorations =
            match def_kept_opt with
            | None -> []
            | Some kept ->
                extract_role_nodes tree kept Query.Role_decoration
                  (fun node_order slice node_type ->
                    { node_order; slice; node_type })
          in
          let tests =
            match test_kept_opt with
            | None -> []
            | Some kept -> extract_tests tree kept ~node_text
          in
          Ok (Parsed { comments; definitions; decorations; tests })

let parse ?limits ?pattern_steps ?pattern_memory grammar queries text =
  parse_indexed ?limits ?pattern_steps ?pattern_memory grammar queries
    (Text.Indexed.of_text text)
