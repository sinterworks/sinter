(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module C = Cmarkit
module B = C.Block
module Inline = C.Inline
module Int_set = Set.Make (Int)

type tag_text = {
  source : Origin.source;
  line_slices : Text.slice array;
  file_line_indices : int array;
  container_first : int;
  container_last : int;
  own_heading_line : int option;
  is_list_item : bool;
  list_item_blocks : C.Block.t list option;
  list_indentation : int;
  task_marker : string option;
  first_content_start : int;
  paragraph_first_line : int;
  base_level : int;
}

type candidate_line = { file_line : int; slice : Text.slice }

type t = {
  md_lines : Markdown_lines.t;
  md_source : Origin.source;
  doc : C.Doc.t;
  md_bytes : string;
  byte_to_file_boundary : int -> int;
  first_text_line : int;
  heading_lines : (int * int) list;
  tag_texts : tag_text list;
  ignored_candidates : candidate_line list;
  example_opener_lines : int list;
  code_span_ranges : (int * int) list;
  links : Sinter_inline_citations.Inline_citation.link list;
}

let prepare_md_bytes indexed =
  let text = Text.Indexed.text indexed in
  let has_bom = Text.has_byte_order_mark text in
  let encoded = Text.encode text in
  let body_byte_offset, md_bytes =
    if has_bom then (3, String.sub encoded 3 (String.length encoded - 3))
    else (0, encoded)
  in
  let byte_to_boundary offset =
    Option.value ~default:offset
      (Text.Indexed.boundary_of_byte indexed (body_byte_offset + offset))
  in
  (md_bytes, byte_to_boundary)

let code_spans_of_doc ~byte_to_boundary ~source doc =
  let acc = ref [] in
  let rec visit_inline (inline : Inline.t) =
    match inline with
    | Inline.Code_span (_, meta) -> (
        let loc = C.Meta.textloc meta in
        let b1 = byte_to_boundary (C.Textloc.first_byte loc) in
        let b2 = byte_to_boundary (C.Textloc.last_byte loc) in
        match Origin.origin_slice source { Text.from = b1; to_ = b2 } with
        | Some s -> acc := (s.from, s.to_) :: !acc
        | None -> ())
    | Inline.Emphasis (e, _) | Inline.Strong_emphasis (e, _) ->
        visit_inline (Inline.Emphasis.inline e)
    | Inline.Link (l, _) | Inline.Image (l, _) ->
        visit_inline (Inline.Link.text l)
    | Inline.Inlines (is, _) -> List.iter visit_inline is
    | _ -> ()
  in
  let rec visit_block (block : B.t) =
    match block with
    | B.Blocks (bs, _) -> List.iter visit_block bs
    | B.Block_quote (q, _) -> visit_block (B.Block_quote.block q)
    | B.List (l, _) ->
        List.iter
          (fun (item, _) -> visit_block (B.List_item.block item))
          (B.List'.items l)
    | B.Paragraph (p, _) -> visit_inline (B.Paragraph.inline p)
    | B.Heading (h, _) -> visit_inline (B.Heading.inline h)
    | _ -> ()
  in
  visit_block (C.Doc.block doc);
  List.rev !acc

let rec flatten_blocks acc (block : B.t) =
  match block with
  | B.Blocks (bs, _) -> List.fold_left flatten_blocks acc bs
  | B.Blank_line _ -> acc
  | b -> b :: acc

let direct_children block = List.rev (flatten_blocks [] block)

let meta_of_block (block : B.t) =
  match block with
  | B.Block_quote (_, m)
  | B.Code_block (_, m)
  | B.Heading (_, m)
  | B.Html_block (_, m)
  | B.Link_reference_definition (_, m)
  | B.Paragraph (_, m)
  | B.Thematic_break (_, m) ->
      Some m
  | _ -> None

let task_marker_prefix indexed (slice : Text.slice) =
  let s =
    Text.encode
      (Option.value ~default:Text.empty (Text.Indexed.sub indexed slice))
  in
  let marker =
    if
      String.starts_with ~prefix:"[ ] " s
      || String.starts_with ~prefix:"[ ]\t" s
    then Some "[ ]"
    else if
      String.starts_with ~prefix:"[x] " s
      || String.starts_with ~prefix:"[x]\t" s
      || String.starts_with ~prefix:"[X] " s
      || String.starts_with ~prefix:"[X]\t" s
    then Some "[x]"
    else None
  in
  Option.map (fun m -> (m, slice.from + 4)) marker

let line_is_example_opener binding indexed (slice : Text.slice) =
  let t = Option.value ~default:Text.empty (Text.Indexed.sub indexed slice) in
  match Sinter_identifiers.Tag_line.read binding t with
  | [ { result = Sinter_identifiers.Tag_line.Valid (Example _); _ } ] -> true
  | _ -> false

let parse ~limits ~binding indexed =
  let md_lines = Markdown_lines.of_indexed indexed in
  let md_source = Origin.of_file_slice indexed md_lines.markdown_slice in
  let md_text = Origin.text md_source in
  match
    Sinter_markdown_limits.Markdown_limits.check limits (Lines.of_text md_text)
  with
  | Error limit -> Error limit
  | Ok checked ->
      let links =
        Sinter_inline_citations.Inline_citation.read_within_limits binding
          checked
      in
      let md_indexed = Origin.indexed md_source in
      let md_bytes, byte_to_md_boundary = prepare_md_bytes md_indexed in
      let doc = C.Doc.of_string ~locs:true ~layout:true md_bytes in
      let md_slice_from = md_lines.markdown_slice.from in
      let byte_to_file_boundary offset =
        md_slice_from + byte_to_md_boundary offset
      in
      let total_lines = Array.length md_lines.lines in
      let first_text_line = md_lines.first_markdown_line in
      let last_text_line = total_lines - 1 in
      let clamp_line line_1based =
        min last_text_line (first_text_line + line_1based - 1)
      in
      let meta_first_line meta =
        clamp_line (fst (C.Textloc.first_line (C.Meta.textloc meta)))
      in
      let meta_last_line meta =
        clamp_line (fst (C.Textloc.last_line (C.Meta.textloc meta)))
      in
      let para_lines ~in_list_item meta =
        let first_ml = meta_first_line meta in
        let last_ml = meta_last_line meta in
        let first_slice = md_lines.lines.(first_ml).slice in
        let content_start =
          max first_slice.from
            (byte_to_file_boundary (C.Textloc.first_byte (C.Meta.textloc meta)))
        in
        let list_indentation = content_start - first_slice.from in
        let task_marker, first_para_start =
          if in_list_item then
            match
              task_marker_prefix indexed
                { Text.from = content_start; to_ = first_slice.to_ }
            with
            | Some (m, after) -> (Some m, after)
            | None -> (None, content_start)
          else (None, content_start)
        in
        let slices =
          { Text.from = first_para_start; to_ = first_slice.to_ }
          :: List.init (last_ml - first_ml) (fun k ->
              md_lines.lines.(first_ml + 1 + k).slice)
        in
        let fl_indices =
          Array.init (last_ml - first_ml + 1) (fun k -> first_ml + k)
        in
        ( first_ml,
          last_ml,
          content_start,
          list_indentation,
          task_marker,
          slices,
          fl_indices )
      in
      let make_tag_text ~container_first ~container_last ~own_heading_line
          ~is_list_item ~list_item_blocks ~base_level meta =
        let ( first_ml,
              _last_ml,
              content_start,
              list_indentation,
              task_marker,
              slices,
              fl_indices ) =
          para_lines ~in_list_item:is_list_item meta
        in
        let source = Origin.join_file_slices indexed slices in
        let line_slices =
          let rec build pos acc = function
            | [] -> Array.of_list (List.rev acc)
            | (s : Text.slice) :: rest ->
                let len = s.to_ - s.from in
                let sub = { Text.from = pos; to_ = pos + len } in
                build (pos + len + 1) (sub :: acc) rest
          in
          build 0 [] slices
        in
        {
          source;
          line_slices;
          file_line_indices = fl_indices;
          container_first;
          container_last;
          own_heading_line;
          is_list_item;
          list_item_blocks;
          list_indentation = (if is_list_item then list_indentation else 0);
          task_marker;
          first_content_start = content_start;
          paragraph_first_line = first_ml;
          base_level;
        }
      in
      let top_blocks = direct_children (C.Doc.block doc) in
      let headings_rev = ref [] in
      let rec collect_headings = function
        | [] -> ()
        | B.Heading (h, meta) :: rest ->
            let h_line = meta_first_line meta in
            let level = B.Heading.level h in
            let first_para_meta =
              match rest with B.Paragraph (_, pm) :: _ -> Some pm | _ -> None
            in
            headings_rev := (h_line, level, first_para_meta) :: !headings_rev;
            collect_headings rest
        | _ :: rest -> collect_headings rest
      in
      collect_headings top_blocks;
      let headings = Array.of_list (List.rev !headings_rev) in
      let n_headings = Array.length headings in
      let heading_ends = Array.make n_headings last_text_line in
      let stack = ref [] in
      for i = 0 to n_headings - 1 do
        let h_line, level, _ = headings.(i) in
        let rec pop () =
          match !stack with
          | j :: rest ->
              let _, prev_level, _ = headings.(j) in
              if prev_level >= level then (
                heading_ends.(j) <- h_line - 1;
                stack := rest;
                pop ())
          | [] -> ()
        in
        pop ();
        stack := i :: !stack
      done;
      let heading_lines =
        Array.to_list (Array.map (fun (hl, lvl, _) -> (hl, lvl)) headings)
      in
      let tag_texts_acc = ref [] in
      let first_para_lines = ref Int_set.empty in
      let level0_last =
        if n_headings = 0 then last_text_line
        else
          let first_hl, _, _ = headings.(0) in
          first_hl - 1
      in
      (match top_blocks with
      | B.Paragraph (_, pm) :: _ when level0_last >= first_text_line ->
          let tt =
            make_tag_text ~container_first:first_text_line
              ~container_last:level0_last ~own_heading_line:None
              ~is_list_item:false ~list_item_blocks:None ~base_level:0 pm
          in
          first_para_lines :=
            Int_set.add tt.paragraph_first_line !first_para_lines;
          tag_texts_acc := tt :: !tag_texts_acc
      | _ -> ());
      for i = 0 to n_headings - 1 do
        let h_line, level, first_para_meta = headings.(i) in
        match first_para_meta with
        | Some pm ->
            let tt =
              make_tag_text ~container_first:h_line
                ~container_last:heading_ends.(i) ~own_heading_line:(Some h_line)
                ~is_list_item:false ~list_item_blocks:None ~base_level:level pm
            in
            first_para_lines :=
              Int_set.add tt.paragraph_first_line !first_para_lines;
            tag_texts_acc := tt :: !tag_texts_acc
        | None -> ()
      done;
      let ignored_acc = ref [] in
      let example_openers = ref Int_set.empty in
      let record_example_openers ~in_list_item meta =
        let first_ml, _last_ml, _, _, _, slices, _ =
          para_lines ~in_list_item meta
        in
        List.iteri
          (fun idx sl ->
            if line_is_example_opener binding indexed sl then
              example_openers := Int_set.add (first_ml + idx) !example_openers)
          slices
      in
      let record_non_first_para ~in_list_item meta =
        let first_ml, _last_ml, _, _, _, slices, _ =
          para_lines ~in_list_item meta
        in
        List.iteri
          (fun idx sl ->
            ignored_acc :=
              { file_line = first_ml + idx; slice = sl } :: !ignored_acc)
          slices
      in
      let record_setext_heading meta =
        let first_ml = meta_first_line meta in
        let last_ml = meta_last_line meta in
        for ml = first_ml to last_ml do
          let ml_slice = md_lines.lines.(ml).slice in
          let raw_start =
            if ml = first_ml then
              max ml_slice.from
                (byte_to_file_boundary
                   (C.Textloc.first_byte (C.Meta.textloc meta)))
            else ml_slice.from
          in
          ignored_acc :=
            {
              file_line = ml;
              slice = { Text.from = raw_start; to_ = ml_slice.to_ };
            }
            :: !ignored_acc
        done
      in
      let cur_section_level = ref 0 in
      let rec walk_block ~direct_of_list_item (block : B.t) =
        match block with
        | B.List (l, _) ->
            List.iter
              (fun (item, item_meta) ->
                let item_blocks = direct_children (B.List_item.block item) in
                let first_ml = meta_first_line item_meta in
                let last_ml =
                  let rec max_last cur = function
                    | [] -> cur
                    | b :: rest ->
                        let b_last =
                          match b with
                          | B.List (sub_l, _) ->
                              List.fold_left
                                (fun acc (sub_item, sub_meta) ->
                                  let sub_blocks =
                                    direct_children (B.List_item.block sub_item)
                                  in
                                  let sub_first = meta_first_line sub_meta in
                                  max acc (max_last sub_first sub_blocks))
                                cur (B.List'.items sub_l)
                          | _ -> (
                              match meta_of_block b with
                              | Some m -> max cur (meta_last_line m)
                              | None -> cur)
                        in
                        max_last b_last rest
                  in
                  max_last first_ml item_blocks
                in
                (match item_blocks with
                | B.Paragraph (_, pm) :: _ ->
                    let tt =
                      make_tag_text ~container_first:first_ml
                        ~container_last:last_ml ~own_heading_line:None
                        ~is_list_item:true ~list_item_blocks:(Some item_blocks)
                        ~base_level:!cur_section_level pm
                    in
                    first_para_lines :=
                      Int_set.add tt.paragraph_first_line !first_para_lines;
                    tag_texts_acc := tt :: !tag_texts_acc
                | _ -> ());
                List.iteri
                  (fun idx child ->
                    walk_block ~direct_of_list_item:(idx = 0) child)
                  item_blocks)
              (B.List'.items l)
        | B.Paragraph (_, pm) ->
            record_example_openers ~in_list_item:direct_of_list_item pm;
            let p_first = meta_first_line pm in
            if not (Int_set.mem p_first !first_para_lines) then
              record_non_first_para ~in_list_item:direct_of_list_item pm
        | B.Heading (h, hm) -> (
            match B.Heading.layout h with
            | `Setext _ -> record_setext_heading hm
            | `Atx _ -> ())
        | _ -> ()
      in
      List.iter
        (fun b ->
          (match b with
          | B.Heading (h, _) -> cur_section_level := B.Heading.level h
          | _ -> ());
          walk_block ~direct_of_list_item:false b)
        top_blocks;
      let tag_texts =
        List.sort
          (fun a b -> Int.compare a.paragraph_first_line b.paragraph_first_line)
          !tag_texts_acc
      in
      let ignored_candidates =
        List.sort (fun a b -> Int.compare a.file_line b.file_line) !ignored_acc
      in
      let code_span_ranges =
        code_spans_of_doc ~byte_to_boundary:byte_to_md_boundary
          ~source:md_source doc
      in
      Ok
        {
          md_lines;
          md_source;
          doc;
          md_bytes;
          byte_to_file_boundary;
          first_text_line;
          heading_lines;
          tag_texts;
          ignored_candidates;
          example_opener_lines = Int_set.elements !example_openers;
          code_span_ranges;
          links;
        }
