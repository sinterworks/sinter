(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Int_set = Set.Make (Int)

type tag_text = {
  sequence_index : int;
  source : Origin.source;
  line_slices : Text.slice array;
  file_line_indices : int array;
  attached_target : Text.slice option;
  is_test_comment : bool;
  no_code_before : bool;
  text_lines : int list;
}

type t = {
  file_lines : Text.slice array;
  tag_texts : tag_text list;
  tests : File_test.t list;
}

let compare_slice (a : Text.slice) (b : Text.slice) =
  let c = Int.compare a.from b.from in
  if c <> 0 then c else Int.compare a.to_ b.to_

module Slice_map = Map.Make (struct
  type t = Text.slice

  let compare = compare_slice
end)

let mark_ranges n slices =
  let diff = Array.make (n + 1) 0 in
  List.iter
    (fun (s : Text.slice) ->
      diff.(s.from) <- diff.(s.from) + 1;
      diff.(s.to_) <- diff.(s.to_) - 1)
    slices;
  let depth = ref 0 in
  Array.init n (fun i ->
      depth := !depth + diff.(i);
      !depth > 0)

let only_wsp_and_line_endings indexed (a : int) (b : int) =
  let s = Text.encode (Text.Indexed.text indexed) in
  match
    ( Text.Indexed.byte_of_boundary indexed a,
      Text.Indexed.byte_of_boundary indexed b )
  with
  | Some ba, Some bb ->
      let rec go i =
        if i >= bb then true
        else
          match s.[i] with
          | ' ' | '\t' | '\n' -> go (i + 1)
          | '\r' when s.[i + 1] = '\n' -> go (i + 1)
          | _ -> false
      in
      go ba
  | _ -> invalid_arg "Code_file.only_wsp_and_line_endings: invalid boundary"

type comment_seq = {
  seq_slice : Text.slice;
  first_line : int;
  last_line : int;
  nodes : Code_parse.comment_node list;
}

let comment_first_last lines (c : Code_parse.comment_node) =
  match Lines.span lines c.slice with
  | Ok (s, e) -> (s.line, e.line)
  | Error _ -> invalid_arg "Code_file.extract: invalid comment slice"

let extract path indexed lines sigils (nodes : Code_parse.nodes) =
  let all_lines = Array.of_list (Lines.all lines) in
  let line_count = Array.length all_lines in
  let text_len = Text.Indexed.length indexed in
  let in_comment =
    mark_ranges text_len
      (List.map (fun (c : Code_parse.comment_node) -> c.slice) nodes.comments)
  in
  let in_deco =
    mark_ranges text_len
      (List.map
         (fun (d : Code_parse.decoration_node) -> d.slice)
         nodes.decorations)
  in
  let text_str = Text.encode (Text.Indexed.text indexed) in
  let line_first_code = Array.make line_count max_int in
  let line_has_deco_code = Array.make line_count false in
  let is_non_deco = Array.make text_len false in
  let first_code_char = ref max_int in
  Array.iteri
    (fun idx (l : Text.slice) ->
      match
        ( Text.Indexed.byte_of_boundary indexed l.from,
          Text.Indexed.byte_of_boundary indexed l.to_ )
      with
      | Some b_start, Some b_end ->
          let rec scan byte place =
            if byte < b_end then
              let d = String.get_utf_8_uchar text_str byte in
              let next_byte = byte + Uchar.utf_decode_length d in
              let ch = Uchar.to_int (Uchar.utf_decode_uchar d) in
              let () =
                if ch <> 0x20 && ch <> 0x09 && not in_comment.(place - 1) then (
                  if line_first_code.(idx) = max_int then
                    line_first_code.(idx) <- place;
                  if !first_code_char = max_int then first_code_char := place;
                  if in_deco.(place - 1) then line_has_deco_code.(idx) <- true
                  else is_non_deco.(place - 1) <- true)
              in
              scan next_byte (place + 1)
          in
          scan b_start (l.from + 1)
      | _ -> ())
    all_lines;
  let last_non_deco =
    let last = ref None in
    Array.mapi
      (fun i flag ->
        if flag then last := Some i;
        !last)
      is_non_deco
  in
  let line_has_comment_slice = Array.make line_count false in
  List.iter
    (fun (c : Code_parse.comment_node) ->
      List.iter
        (fun (sl : Text.slice) ->
          match Lines.boundary_position lines sl.from with
          | Some p -> line_has_comment_slice.(p.line - 1) <- true
          | None -> ())
        (Comment_lines.slice_lines all_lines c.slice))
    nodes.comments;
  let comments_by_span =
    List.sort
      (fun (a : Code_parse.comment_node) (b : Code_parse.comment_node) ->
        let c1 = Int.compare a.slice.from b.slice.from in
        if c1 <> 0 then c1
        else
          let c2 = Int.compare b.slice.to_ a.slice.to_ in
          if c2 <> 0 then c2 else Int.compare a.node_order b.node_order)
      nodes.comments
  in
  let outer_comments =
    let rec pop_ended to_ = function
      | ((top : Code_parse.comment_node), _) :: rest when top.slice.to_ < to_ ->
          pop_ended to_ rest
      | stack -> stack
    in
    let rec go stack acc = function
      | [] -> acc
      | (c : Code_parse.comment_node) :: rest -> (
          let stack = pop_ended c.slice.to_ stack in
          match stack with
          | (_, min_order) :: _ when min_order < c.node_order ->
              go stack acc rest
          | (_, min_order) :: _ ->
              go ((c, min c.node_order min_order) :: stack) (c :: acc) rest
          | [] -> go [ (c, c.node_order) ] (c :: acc) rest)
    in
    go [] [] comments_by_span
  in
  let ordered_outer =
    List.sort
      (fun (a : Code_parse.comment_node) (b : Code_parse.comment_node) ->
        let c = Int.compare a.slice.from b.slice.from in
        if c <> 0 then c else Int.compare a.node_order b.node_order)
      outer_comments
  in
  let has_code_on_line line_no = line_first_code.(line_no - 1) < max_int in
  let finalize_seq seq = { seq with nodes = List.rev seq.nodes } in
  let sequences =
    let rec group cur_opt acc = function
      | [] -> (
          match cur_opt with
          | None -> List.rev acc
          | Some (seq, _) -> List.rev (finalize_seq seq :: acc))
      | (c : Code_parse.comment_node) :: rest -> (
          let fl, ll = comment_first_last lines c in
          if has_code_on_line fl then
            let acc =
              match cur_opt with
              | None -> acc
              | Some (seq, _) -> finalize_seq seq :: acc
            in
            let seq =
              {
                seq_slice = c.slice;
                first_line = fl;
                last_line = ll;
                nodes = [ c ];
              }
            in
            group (Some (seq, true)) acc rest
          else
            match cur_opt with
            | Some (prev_seq, started_by_rule1)
              when (not started_by_rule1)
                   && (fl = prev_seq.last_line || fl = prev_seq.last_line + 1)
                   && c.slice.from >= prev_seq.seq_slice.to_
                   && only_wsp_and_line_endings indexed prev_seq.seq_slice.to_
                        c.slice.from ->
                let merged =
                  {
                    seq_slice =
                      { from = prev_seq.seq_slice.from; to_ = c.slice.to_ };
                    first_line = prev_seq.first_line;
                    last_line = ll;
                    nodes = c :: prev_seq.nodes;
                  }
                in
                group (Some (merged, false)) acc rest
            | _ ->
                let acc =
                  match cur_opt with
                  | None -> acc
                  | Some (seq, _) -> finalize_seq seq :: acc
                in
                let seq =
                  {
                    seq_slice = c.slice;
                    first_line = fl;
                    last_line = ll;
                    nodes = [ c ];
                  }
                in
                group (Some (seq, false)) acc rest)
    in
    group None [] ordered_outer
  in
  let targets =
    let defs =
      List.map
        (fun (d : Code_parse.definition_node) -> d.slice)
        nodes.definitions
    in
    let tsts =
      List.map (fun (t : Code_parse.test_node) -> t.slice) nodes.tests
    in
    let cmp (sa : Text.slice) (sb : Text.slice) =
      let c1 = Int.compare sa.from sb.from in
      if c1 <> 0 then c1 else Int.compare sb.to_ sa.to_
    in
    Array.of_list (List.sort cmp (defs @ tsts))
  in
  let find_best_target after_boundary =
    let n = Array.length targets in
    let rec search lo hi =
      if lo >= hi then lo
      else
        let mid = (lo + hi) / 2 in
        if targets.(mid).Text.from < after_boundary then search (mid + 1) hi
        else search lo mid
    in
    let i = search 0 n in
    if i < n then Some targets.(i) else None
  in
  let attach_target seq =
    match find_best_target seq.seq_slice.to_ with
    | None -> None
    | Some t_slice ->
        if line_first_code.(seq.first_line - 1) <= seq.seq_slice.from then None
        else if
          match last_non_deco.(t_slice.from - 1) with
          | Some idx -> idx >= seq.seq_slice.to_
          | None -> false
        then None
        else
          let t_first_line =
            match Lines.boundary_position lines t_slice.from with
            | Some p -> p.line
            | None -> invalid_arg "Code_file.extract: invalid target slice"
          in
          let rec check_middle k =
            if k >= t_first_line then true
            else if line_has_deco_code.(k - 1) || line_has_comment_slice.(k - 1)
            then check_middle (k + 1)
            else false
          in
          if check_middle seq.last_line then Some t_slice else None
  in
  let seq_attachments =
    Array.of_list (List.map (fun s -> (s, attach_target s)) sequences)
  in
  let sorted_tests =
    Array.of_list
      (List.sort
         (fun (a : Code_parse.test_node) (b : Code_parse.test_node) ->
           Int.compare a.node_order b.node_order)
         nodes.tests)
  in
  let test_slice_set =
    Array.fold_left
      (fun acc (t : Code_parse.test_node) -> Slice_map.add t.slice () acc)
      Slice_map.empty sorted_tests
  in
  let seq_raw_lines =
    Array.map
      (fun (seq, _) ->
        let tagged_nodes =
          List.filter (fun (c : Code_parse.comment_node) -> c.tagged) seq.nodes
        in
        match tagged_nodes with
        | [] -> None
        | _ ->
            Some
              (List.concat_map
                 (fun (c : Code_parse.comment_node) ->
                   Comment_lines.comment_lines indexed all_lines sigils c.slice)
                 tagged_nodes))
      seq_attachments
  in
  let all_distinct_slices =
    let set =
      Array.fold_left
        (fun acc opt ->
          match opt with
          | None -> acc
          | Some sls -> List.fold_left (fun m s -> Slice_map.add s () m) acc sls)
        Slice_map.empty seq_raw_lines
    in
    Array.of_list (List.map fst (Slice_map.bindings set))
  in
  let slice_to_idx =
    let m = ref Slice_map.empty in
    Array.iteri (fun i s -> m := Slice_map.add s i !m) all_distinct_slices;
    !m
  in
  let tag_texts_arr =
    Array.init (Array.length seq_attachments) (fun i ->
        match seq_raw_lines.(i) with
        | None -> None
        | Some sls ->
            let seq, target = seq_attachments.(i) in
            let source = Origin.join_file_slices indexed sls in
            let line_slices =
              let rec build pos acc = function
                | [] -> Array.of_list (List.rev acc)
                | (s : Text.slice) :: rest ->
                    let len = s.to_ - s.from in
                    let sub = { Text.from = pos; to_ = pos + len } in
                    build (pos + len + 1) (sub :: acc) rest
              in
              build 0 [] sls
            in
            let file_line_indices =
              Array.of_list
                (List.map (fun s -> Slice_map.find s slice_to_idx) sls)
            in
            let is_test_comment =
              match target with
              | Some ts -> Slice_map.mem ts test_slice_set
              | None -> false
            in
            let text_line_set =
              List.fold_left
                (fun acc (c : Code_parse.comment_node) ->
                  List.fold_left
                    (fun s (sl : Text.slice) ->
                      if sl.from < sl.to_ then
                        match Lines.boundary_position lines sl.from with
                        | Some p -> Int_set.add p.line s
                        | None -> s
                      else s)
                    acc
                    (Comment_lines.slice_lines all_lines c.slice))
                Int_set.empty seq.nodes
            in
            Some
              {
                sequence_index = i;
                source;
                line_slices;
                file_line_indices;
                attached_target = target;
                is_test_comment;
                no_code_before = !first_code_char > seq.seq_slice.from;
                text_lines = Int_set.elements text_line_set;
              })
  in
  let tag_texts = List.filter_map Fun.id (Array.to_list tag_texts_arr) in
  let attachments_by_target =
    let m = ref Slice_map.empty in
    for si = Array.length seq_attachments - 1 downto 0 do
      let seq, target = seq_attachments.(si) in
      match target with
      | Some ts ->
          let prev = Option.value ~default:[] (Slice_map.find_opt ts !m) in
          m := Slice_map.add ts ((si, seq.seq_slice) :: prev) !m
      | None -> ()
    done;
    !m
  in
  (* @satisfies documents#give-tests@r1
     Each test node of a readable code file yields one file-test in
     parse-tree-order with its kind, name path, code slice, enclosing test
     suites in parse-tree-order, and attached comment sequences sorted by start
     boundary. *)
  let tests =
    let n_tests = Array.length sorted_tests in
    let rec pop_closed (tn_slice : Text.slice) = function
      | (_, (s_slice : Text.slice)) :: rest
        when not (s_slice.from <= tn_slice.from && s_slice.to_ >= tn_slice.to_)
        ->
          pop_closed tn_slice rest
      | stack -> stack
    in
    let rec build idx stack acc =
      if idx >= n_tests then List.rev acc
      else
        let tn = sorted_tests.(idx) in
        let stack = pop_closed tn.slice stack in
        let enclosing_suites = List.rev_map fst stack in
        let attached_seqs =
          Option.value ~default:[]
            (Slice_map.find_opt tn.slice attachments_by_target)
        in
        let comments = List.map snd attached_seqs in
        let comment_file_lines =
          List.filter_map
            (fun (si, _) ->
              match tag_texts_arr.(si) with
              | None -> None
              | Some tt ->
                  let s =
                    Array.fold_left
                      (fun set fl -> Int_set.add fl set)
                      Int_set.empty tt.file_line_indices
                  in
                  Some (Int_set.elements s))
            attached_seqs
        in
        let at, after =
          match Origin.span_of_slice lines tn.slice with
          | Some sp -> (sp.at, sp.after)
          | None -> invalid_arg "Code_file.extract: invalid test slice"
        in
        let test_rec =
          {
            File_test.file = path;
            index = idx + 1;
            kind = tn.kind;
            name = tn.name_path;
            code = tn.slice;
            at;
            after;
            enclosing_suites;
            comments;
            comment_file_lines;
          }
        in
        let next_stack =
          match tn.kind with
          | Code_parse.Test_suite -> (idx + 1, tn.slice) :: stack
          | Code_parse.Test_case -> stack
        in
        build (idx + 1) next_stack (test_rec :: acc)
    in
    build 0 [] []
  in
  { file_lines = all_distinct_slices; tag_texts; tests }

let spec_scope file tt =
  let own =
    Array.fold_left
      (fun acc i -> Int_set.add i acc)
      Int_set.empty tt.file_line_indices
  in
  match tt.attached_target with
  | Some target ->
      let acc = ref own in
      Array.iteri
        (fun i (fl : Text.slice) ->
          if fl.from >= target.from && fl.to_ <= target.to_ then
            acc := Int_set.add i !acc)
        file.file_lines;
      Int_set.elements !acc
  | None ->
      if tt.no_code_before then List.init (Array.length file.file_lines) Fun.id
      else Int_set.elements own
