(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module C = Cmarkit
module B = C.Block
module Inline = C.Inline
module Int_set = Set.Make (Int)
module Int_map = Map.Make (Int)

type limit = Size | Brackets | Containers

let of_markdown_limit = function
  | Sinter_markdown_limits.Markdown_limits.Size -> Size
  | Sinter_markdown_limits.Markdown_limits.Brackets -> Brackets
  | Sinter_markdown_limits.Markdown_limits.Containers -> Containers

type tag_line_info = {
  file_line : int;
  is_tag_line : bool;
  is_ack : bool;
  is_accepted_extern : bool;
  is_accepted : bool;
  declaration_index : int option;
  inline_description : string option;
  tag_line_text : string;
  content_text : string;
  raw_line_text : string;
  task_marker : string option;
}

type md_tag_text_norm = {
  paragraph_first_line : int;
  has_tag_line : bool;
  lines : tag_line_info list;
}

type md_decl_input = {
  base_level : int;
  list_indentation : int;
  raw_extent : int list;
  root_blocks : C.Block.t list option;
  example_raw_lines : (int * string list) list;
}

type code_tag_text_norm = {
  first_start_boundary : int;
  defs : C.Label.defs;
  lines : tag_line_info list;
}

type code_decl_norm = {
  example_raw_lines : (int * string list * C.Label.defs) list;
}

type compact_inline =
  | C_inlines of compact_inline list
  | C_text of string
  | C_soft_break
  | C_hard_break
  | C_code_span of string
  | C_emphasis of compact_inline
  | C_strong of compact_inline
  | C_raw_html of string
  | C_autolink of {
      raw_between : string;
      is_email : bool;
      target : Sinter_identifiers.Target.t option;
      origin : Text.slice option;
    }
  | C_link of {
      inner : compact_inline;
      dest : string;
      title : string option;
      target : Sinter_identifiers.Target.t option;
      origin : Text.slice option;
      leading_space : bool;
    }
  | C_image of {
      inner : compact_inline;
      dest : string;
      title : string option;
      leading_space : bool;
    }

type compact_block =
  | C_heading of {
      first_ml : int option;
      level : int;
      stripped_raw : string option;
      inlines : compact_inline;
    }
  | C_tag_paragraph of tag_line_info list
  | C_paragraph of {
      first_ml : int option;
      inlines : compact_inline;
      partial : (int * (int * string) list) option;
    }
  | C_code_block of {
      first_ml : int option;
      info : string option;
      lines : (int option * string) list;
    }
  | C_html_block of {
      first_ml : int option;
      lines : (int option * string) list;
    }
  | C_thematic_break of int option
  | C_block_quote of compact_block list
  | C_list of { ordered_start : int option; items : compact_block list list }

type md_decl_norm = {
  base_level : int;
  list_indentation : int;
  blocks : compact_block list;
  example_raw_lines : (int * string list) list;
}

type file_doc =
  | Markdown_doc of {
      limits : Sinter_markdown_limits.Markdown_limits.t;
      binding : Sinter_identifiers.Binding.t;
      defs : C.Label.defs;
      declarations : md_decl_norm array;
    }
  | Code_doc of {
      limits : Sinter_markdown_limits.Markdown_limits.t;
      binding : Sinter_identifiers.Binding.t;
      tag_texts : code_tag_text_norm list;
      declarations : code_decl_norm array;
    }

type citation_resolver =
  origin:Text.slice option -> Sinter_identifiers.Target.t -> string

let text_of_valid_utf8 s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "expected valid UTF-8 text"

let ( let* ) = Result.bind
let is_wsp c = c = ' ' || c = '\t'

let trim_pred pred s =
  let n = String.length s in
  let rec left i = if i < n && pred s.[i] then left (i + 1) else i in
  let l = left 0 in
  let rec right j = if j > l && pred s.[j - 1] then right (j - 1) else j in
  let r = right n in
  String.sub s l (r - l)

let trim_wsp = trim_pred is_wsp

let trim_leading_wsp s =
  let n = String.length s in
  let rec left i = if i < n && is_wsp s.[i] then left (i + 1) else i in
  let l = left 0 in
  String.sub s l (n - l)

let trim_wsp_and_lf = trim_pred (fun c -> c = ' ' || c = '\t' || c = '\n')

let escaped s =
  let n = String.length s in
  let buf = Buffer.create n in
  for i = 0 to n - 1 do
    match s.[i] with
    | '\n' -> Buffer.add_string buf "\\n"
    | ('\\' | '{' | '}') as c ->
        Buffer.add_char buf '\\';
        Buffer.add_char buf c
    | c -> Buffer.add_char buf c
  done;
  Buffer.contents buf

let single_spaced s =
  let n = String.length s in
  let buf = Buffer.create n in
  let last_space = ref false in
  for i = 0 to n - 1 do
    match s.[i] with
    | ' ' | '\t' ->
        if not !last_space then (
          Buffer.add_char buf ' ';
          last_space := true)
    | c ->
        Buffer.add_char buf c;
        last_space := false
  done;
  Buffer.contents buf

let is_blank_uchar = function
  | 0x09 | 0x0A | 0x0C | 0x0D | 0x20 | 0xA0 | 0x1680 | 0x2000 | 0x2001 | 0x2002
  | 0x2003 | 0x2004 | 0x2005 | 0x2006 | 0x2007 | 0x2008 | 0x2009 | 0x200A
  | 0x200B | 0x200C | 0x200D | 0x202F | 0x205F | 0x2060 | 0x3000 | 0xFEFF ->
      true
  | _ -> false

let all_blank_str s =
  let n = String.length s in
  let rec go i =
    i >= n
    ||
    let d = String.get_utf_8_uchar s i in
    is_blank_uchar (Uchar.to_int (Uchar.utf_decode_uchar d))
    && go (i + Uchar.utf_decode_length d)
  in
  go 0

let rec inline_is_blank (inline : Inline.t) =
  match inline with
  | Inline.Text (text, _) -> all_blank_str text
  | Inline.Code_span (span, _) -> all_blank_str (Inline.Code_span.code span)
  | Inline.Emphasis (e, _) | Inline.Strong_emphasis (e, _) ->
      inline_is_blank (Inline.Emphasis.inline e)
  | Inline.Link (l, _) | Inline.Image (l, _) ->
      inline_is_blank (Inline.Link.text l)
  | Inline.Autolink _ -> false
  | Inline.Inlines (inlines, _) -> List.for_all inline_is_blank inlines
  | _ -> true

let normalize_tight_lines lines =
  String.concat "\n" (List.map (fun (blanks, (text, _)) -> blanks ^ text) lines)

let normalize_md_line_endings s =
  let n = String.length s in
  let buf = Buffer.create n in
  let rec go i =
    if i >= n then Buffer.contents buf
    else if s.[i] = '\r' then (
      Buffer.add_char buf '\n';
      if i + 1 < n && s.[i + 1] = '\n' then go (i + 2) else go (i + 1))
    else (
      Buffer.add_char buf s.[i];
      go (i + 1))
  in
  go 0

let accepted_inline_target binding dest ~is_blank =
  let prefix = "sinter:" in
  if is_blank || not (String.starts_with ~prefix dest) then None
  else
    let rest =
      String.sub dest (String.length prefix)
        (String.length dest - String.length prefix)
    in
    Sinter_identifiers.Inline_target.read binding rest

let link_has_stripped_leading_wsp ~md_bytes ~bracket_offset meta
    (inner : Inline.t) =
  let loc = C.Meta.textloc meta in
  let text_start = C.Textloc.first_byte loc + bracket_offset in
  (md_bytes.[text_start] = ' ' || md_bytes.[text_start] = '\t')
  && match inner with Inline.Text _ -> true | _ -> false

let link_def_dest_title defs l =
  match Inline.Link.reference_definition defs l with
  | Some (C.Link_definition.Def (ld, _)) ->
      let d = Option.fold ~none:"" ~some:fst (C.Link_definition.dest ld) in
      let t =
        Option.map
          (fun lines -> normalize_md_line_endings (normalize_tight_lines lines))
          (C.Link_definition.title ld)
      in
      (d, t)
  | _ -> ("", None)

let rec compact_inline ~binding ~defs ~md_bytes ~origin_of_meta
    (inline : Inline.t) =
  match inline with
  | Inline.Inlines (xs, _) ->
      C_inlines
        (List.map (compact_inline ~binding ~defs ~md_bytes ~origin_of_meta) xs)
  | Inline.Text (s, _) -> C_text s
  | Inline.Break (br, _) -> (
      match Inline.Break.type' br with
      | `Soft -> C_soft_break
      | `Hard -> C_hard_break)
  | Inline.Code_span (cs, _) -> C_code_span (Inline.Code_span.code cs)
  | Inline.Emphasis (e, _) ->
      C_emphasis
        (compact_inline ~binding ~defs ~md_bytes ~origin_of_meta
           (Inline.Emphasis.inline e))
  | Inline.Strong_emphasis (e, _) ->
      C_strong
        (compact_inline ~binding ~defs ~md_bytes ~origin_of_meta
           (Inline.Emphasis.inline e))
  | Inline.Raw_html (lines, _) ->
      C_raw_html (normalize_md_line_endings (normalize_tight_lines lines))
  | Inline.Autolink (a, meta) ->
      let raw_between = fst (Inline.Autolink.link a) in
      let is_email = Inline.Autolink.is_email a in
      let target =
        if is_email then None
        else accepted_inline_target binding raw_between ~is_blank:false
      in
      let origin = origin_of_meta meta in
      C_autolink { raw_between; is_email; target; origin }
  | Inline.Link (l, meta) ->
      let dest, title = link_def_dest_title defs l in
      let inner_raw = Inline.Link.text l in
      let is_blank = inline_is_blank inner_raw in
      let target = accepted_inline_target binding dest ~is_blank in
      let origin = origin_of_meta meta in
      let leading_space =
        link_has_stripped_leading_wsp ~md_bytes ~bracket_offset:1 meta inner_raw
      in
      let inner =
        compact_inline ~binding ~defs ~md_bytes ~origin_of_meta inner_raw
      in
      C_link { inner; dest; title; target; origin; leading_space }
  | Inline.Image (l, meta) ->
      let dest, title = link_def_dest_title defs l in
      let inner_raw = Inline.Link.text l in
      let leading_space =
        link_has_stripped_leading_wsp ~md_bytes ~bracket_offset:2 meta inner_raw
      in
      let inner =
        compact_inline ~binding ~defs ~md_bytes ~origin_of_meta inner_raw
      in
      C_image { inner; dest; title; leading_space }
  | _ -> C_inlines []

let rec normalize_compact_inline ~resolve ?(leading_space = false)
    (root : compact_inline) =
  let parts = ref [] in
  let pending = ref (if leading_space then [ " " ] else []) in
  let emit s = parts := s :: !parts in
  let flush () =
    match !pending with
    | [] -> ()
    | ps ->
        let s = String.concat "" (List.rev ps) in
        emit (escaped (single_spaced s));
        pending := []
  in
  let rec visit = function
    | C_inlines xs -> List.iter visit xs
    | C_text s -> pending := s :: !pending
    | C_soft_break -> pending := " " :: !pending
    | C_hard_break ->
        flush ();
        emit "{br}"
    | C_code_span code ->
        flush ();
        emit "{code:";
        emit (escaped code);
        emit "}"
    | C_emphasis inner ->
        flush ();
        emit "{em:";
        emit (normalize_compact_inline ~resolve inner);
        emit "}"
    | C_strong inner ->
        flush ();
        emit "{strong:";
        emit (normalize_compact_inline ~resolve inner);
        emit "}"
    | C_raw_html html ->
        flush ();
        emit "{html:";
        emit (escaped html);
        emit "}"
    | C_autolink { raw_between; is_email; target; origin } ->
        flush ();
        let to_, shown =
          if is_email then ("mailto:" ^ raw_between, raw_between)
          else
            match target with
            | Some t ->
                let cid = resolve ~origin t in
                let full = "sinter:" ^ cid in
                (full, full)
            | None -> (raw_between, raw_between)
        in
        emit "{link{";
        emit (escaped shown);
        emit "}{";
        emit (escaped to_);
        emit "}}"
    | C_link { inner; dest; title; target; origin; leading_space } ->
        flush ();
        let to_ =
          match target with
          | Some t -> "sinter:" ^ resolve ~origin t
          | None -> dest
        in
        emit "{link{";
        emit (normalize_compact_inline ~resolve ~leading_space inner);
        emit "}{";
        emit (escaped to_);
        (match title with
        | None -> ()
        | Some t ->
            emit "}{";
            emit (escaped t));
        emit "}}"
    | C_image { inner; dest; title; leading_space } ->
        flush ();
        emit "{image{";
        emit (normalize_compact_inline ~resolve ~leading_space inner);
        emit "}{";
        emit (escaped dest);
        (match title with
        | None -> ()
        | Some t ->
            emit "}{";
            emit (escaped t));
        emit "}}"
  in
  visit root;
  flush ();
  String.concat "" (List.rev !parts)

let replace_nul_str s =
  if not (String.contains s '\000') then s
  else String.concat "\xEF\xBF\xBD" (String.split_on_char '\000' s)

let check_string ~limits s =
  let text = text_of_valid_utf8 s in
  match
    Sinter_markdown_limits.Markdown_limits.check limits (Lines.of_text text)
  with
  | Error l -> Error (of_markdown_limit l)
  | Ok _ -> Ok ()

let check_and_parse_doc ~limits ~defs raw =
  let md = replace_nul_str raw in
  let* () = check_string ~limits md in
  Ok (md, C.Doc.of_string ~defs ~locs:true md)

let rec flatten_blocks acc (block : B.t) =
  match block with
  | B.Blocks (bs, _) -> List.fold_left flatten_blocks acc bs
  | b -> b :: acc

let direct_children block = List.rev (flatten_blocks [] block)

let rec strip_prefix_from_inline prefix (x : Inline.t) =
  match x with
  | Inline.Text (s, m) when String.starts_with ~prefix s ->
      let plen = String.length prefix in
      Inline.Text (String.sub s plen (String.length s - plen), m)
  | Inline.Inlines (hd :: tl, m) ->
      Inline.Inlines (strip_prefix_from_inline prefix hd :: tl, m)
  | other -> other

let parse_as_inlines ~limits ~defs raw =
  let trimmed = trim_leading_wsp raw in
  if trimmed = "" then Ok ("", Inline.empty)
  else
    let clean = replace_nul_str trimmed in
    let prefixed = "a " ^ clean in
    let* () = check_string ~limits prefixed in
    let doc = C.Doc.of_string ~defs ~locs:true prefixed in
    match direct_children (C.Doc.block doc) with
    | [ B.Paragraph (p, _) ] ->
        Ok (prefixed, strip_prefix_from_inline "a " (B.Paragraph.inline p))
    | _ -> (
        let lines = String.split_on_char '\n' clean in
        let safe =
          "x\n" ^ String.concat "\n" (List.map (fun l -> "    " ^ l) lines)
        in
        let* () = check_string ~limits safe in
        let doc2 = C.Doc.of_string ~defs ~locs:true safe in
        match direct_children (C.Doc.block doc2) with
        | [ B.Paragraph (p, _) ] ->
            let drop_x_soft (x : Inline.t) =
              match x with
              | Inline.Inlines
                  (Inline.Text ("x", _) :: Inline.Break _ :: rest, m) ->
                  Inline.Inlines (rest, m)
              | other -> other
            in
            Ok (safe, drop_x_soft (B.Paragraph.inline p))
        | _ -> Ok ("", Inline.empty))

let strip_section_number content =
  let n = String.length content in
  let is_digit c = c >= '0' && c <= '9' in
  let is_space_or_lf c = c = ' ' || c = '\t' || c = '\n' in
  let rec digits i =
    if i < n && is_digit content.[i] then digits (i + 1) else i
  in
  let i1 = digits 0 in
  if i1 = 0 || i1 >= n || content.[i1] <> '.' then content
  else
    let i2 = i1 + 1 in
    let rec segments i =
      let j = digits i in
      if j = i then i
      else if j < n && content.[j] = '.' then segments (j + 1)
      else j
    in
    let i3 = segments i2 in
    let rec ws i =
      if i < n && is_space_or_lf content.[i] then ws (i + 1) else i
    in
    let i4 = ws i3 in
    if i4 > i3 then String.sub content i4 (n - i4) else content

let indent k = String.make (2 * k) ' '

let strip_one_quote_prefix line =
  let n = String.length line in
  let rec lead_spaces s_cnt j =
    if s_cnt < 3 && line.[j] = ' ' then lead_spaces (s_cnt + 1) (j + 1) else j
  in
  let j = lead_spaces 0 0 in
  if line.[j] = '>' then
    let k =
      if line.[j + 1] = ' ' || line.[j + 1] = '\t' then j + 2 else j + 1
    in
    String.sub line k (n - k)
  else line

let raw_heading_content_from_file ~raw_file_lines ~first_ml ~last_ml
    (h : B.Heading.t) =
  match B.Heading.layout h with
  | `Atx lay ->
      let line = raw_file_lines.(first_ml) in
      let n = String.length line in
      let start = min n (String.index line '#' + B.Heading.level h) in
      let stop = max start (n - String.length lay.closing) in
      trim_wsp (String.sub line start (stop - start))
  | `Setext _ ->
      let parts =
        List.init (last_ml - first_ml) (fun k ->
            trim_wsp raw_file_lines.(first_ml + k))
      in
      String.concat "\n" parts

let raw_block_text_from_doc_str doc_str ~is_setext meta =
  let lines = Array.of_list (String.split_on_char '\n' doc_str) in
  let loc = C.Meta.textloc meta in
  let ll = fst (C.Textloc.last_line loc) - 1 in
  let last_content = if is_setext then ll - 1 else ll in
  let parts =
    List.init (last_content + 1) (fun k -> trim_leading_wsp lines.(k))
  in
  String.concat "\n" parts

let split_clusters (lines : tag_line_info list) (e : Int_set.t) =
  let kept =
    List.filter
      (fun l ->
        Int_set.mem l.file_line e && (not l.is_ack) && not l.is_accepted_extern)
      lines
  in
  let rec go cur has_decl prev_was_tag acc = function
    | [] -> List.rev (List.rev cur :: acc)
    | l :: rest ->
        let is_decl = Option.is_some l.declaration_index in
        let cut_after_prose = l.is_tag_line && not prev_was_tag in
        let cut_second_decl = is_decl && has_decl in
        if cut_after_prose || cut_second_decl then
          go [ l ] is_decl l.is_tag_line (List.rev cur :: acc) rest
        else go (l :: cur) (has_decl || is_decl) l.is_tag_line acc rest
  in
  match kept with
  | [] -> []
  | first :: rest ->
      go [ first ]
        (Option.is_some first.declaration_index)
        first.is_tag_line [] rest

let flatten_unaccepted_tag_line s =
  let n = String.length s in
  let b = Bytes.create n in
  for i = 0 to n - 1 do
    Bytes.set b i (if s.[i] = '\n' then ' ' else s.[i])
  done;
  trim_wsp (single_spaced (Bytes.to_string b))

let code_block_info cb =
  match B.Code_block.layout cb with
  | `Fenced _ -> (
      match B.Code_block.info_string cb with
      | Some (info, _) when info <> "" -> Some info
      | _ -> None)
  | `Indented -> None

let rec compact_synth_block ~binding ~defs ~md_bytes (b : B.t) =
  let ci inline =
    compact_inline ~binding ~defs ~md_bytes
      ~origin_of_meta:(fun _ -> None)
      inline
  in
  match b with
  | B.Heading (h, _) ->
      Some
        (C_heading
           {
             first_ml = None;
             level = B.Heading.level h;
             stripped_raw = None;
             inlines = ci (B.Heading.inline h);
           })
  | B.Paragraph (p, _) ->
      Some
        (C_paragraph
           {
             first_ml = None;
             inlines = ci (B.Paragraph.inline p);
             partial = None;
           })
  | B.Code_block (cb, _) ->
      Some
        (C_code_block
           {
             first_ml = None;
             info = code_block_info cb;
             lines = List.map (fun (s, _) -> (None, s)) (B.Code_block.code cb);
           })
  | B.Html_block (hb, _) ->
      Some
        (C_html_block
           { first_ml = None; lines = List.map (fun (s, _) -> (None, s)) hb })
  | B.Thematic_break _ -> Some (C_thematic_break None)
  | B.Block_quote (q, _) ->
      let children =
        compact_synth_blocks ~binding ~defs ~md_bytes
          (direct_children (B.Block_quote.block q))
      in
      if children = [] then None else Some (C_block_quote children)
  | B.List (l, _) ->
      let items =
        List.filter_map
          (fun (item, _) ->
            let ch =
              compact_synth_blocks ~binding ~defs ~md_bytes
                (direct_children (B.List_item.block item))
            in
            if ch = [] then None else Some ch)
          (B.List'.items l)
      in
      if items = [] then None
      else
        let ordered_start =
          match B.List'.type' l with
          | `Unordered _ -> None
          | `Ordered (start_n, _) -> Some start_n
        in
        Some (C_list { ordered_start; items })
  | _ -> None

and compact_synth_blocks ~binding ~defs ~md_bytes blocks =
  List.filter_map (compact_synth_block ~binding ~defs ~md_bytes) blocks

let make_markdown_doc ~limits ~binding ~doc ~md_bytes ~byte_to_file_boundary
    ~first_text_line ~total_lines:_ ~raw_file_lines ~section_heading_lines
    ~own_heading_lines ~tag_texts ~declarations =
  let defs = C.Doc.defs doc in
  let section_heading_set = Int_set.of_list section_heading_lines in
  let own_heading_set = Int_set.of_list own_heading_lines in
  let tag_texts_by_first_line =
    List.fold_left
      (fun acc tt -> Int_map.add tt.paragraph_first_line tt acc)
      Int_map.empty tag_texts
  in
  let clamp_md_line line_1based = first_text_line + line_1based - 1 in
  let meta_first_line meta =
    clamp_md_line (fst (C.Textloc.first_line (C.Meta.textloc meta)))
  in
  let meta_last_line meta =
    clamp_md_line (fst (C.Textloc.last_line (C.Meta.textloc meta)))
  in
  let origin_of_meta meta =
    let loc = C.Meta.textloc meta in
    let b1 = byte_to_file_boundary (C.Textloc.first_byte loc) in
    let b2 = byte_to_file_boundary (C.Textloc.last_byte loc + 1) in
    Some { Text.from = b1; to_ = b2 }
  in
  let rec compact_file_block ~relevant ~strip_quote (b : B.t) =
    match b with
    | B.Heading (h, meta) ->
        let first_ml = meta_first_line meta in
        if
          (not (Int_set.mem first_ml relevant))
          || Int_set.mem first_ml own_heading_set
        then None
        else
          let stripped_raw =
            if Int_set.mem first_ml section_heading_set then
              let last_ml = meta_last_line meta in
              let raw =
                raw_heading_content_from_file ~raw_file_lines ~first_ml ~last_ml
                  h
              in
              let stripped = strip_section_number raw in
              if String.equal stripped raw then None else Some stripped
            else None
          in
          let inlines =
            match stripped_raw with
            | Some _ -> C_inlines []
            | None ->
                compact_inline ~binding ~defs ~md_bytes ~origin_of_meta
                  (B.Heading.inline h)
          in
          Some
            ( C_heading
                {
                  first_ml = Some first_ml;
                  level = B.Heading.level h;
                  stripped_raw;
                  inlines;
                },
              Int_set.singleton first_ml )
    | B.Paragraph (p, meta) -> (
        let first_ml = meta_first_line meta in
        match Int_map.find_opt first_ml tag_texts_by_first_line with
        | Some tt when tt.has_tag_line ->
            let kept =
              List.filter (fun l -> Int_set.mem l.file_line relevant) tt.lines
            in
            if kept = [] then None
            else
              let line_set =
                List.fold_left
                  (fun s l -> Int_set.add l.file_line s)
                  Int_set.empty kept
              in
              Some (C_tag_paragraph kept, line_set)
        | _ ->
            if not (Int_set.mem first_ml relevant) then None
            else
              let last_ml = meta_last_line meta in
              let inlines =
                compact_inline ~binding ~defs ~md_bytes ~origin_of_meta
                  (B.Paragraph.inline p)
              in
              let partial =
                if last_ml = first_ml then None
                else
                  let rec collect k acc =
                    if k > last_ml then List.rev acc
                    else
                      let acc =
                        if Int_set.mem k relevant then
                          let line_s =
                            if k = first_ml then
                              let loc = C.Meta.textloc meta in
                              let start = C.Textloc.first_byte loc in
                              let rec line_end i =
                                if md_bytes.[i] = '\n' || md_bytes.[i] = '\r'
                                then i
                                else line_end (i + 1)
                              in
                              let stop = line_end start in
                              trim_leading_wsp
                                (String.sub md_bytes start (stop - start))
                            else
                              trim_leading_wsp (strip_quote raw_file_lines.(k))
                          in
                          (k, line_s) :: acc
                        else acc
                      in
                      collect (k + 1) acc
                  in
                  Some (last_ml, collect first_ml [])
              in
              Some
                ( C_paragraph { first_ml = Some first_ml; inlines; partial },
                  Int_set.singleton first_ml ))
    | B.Code_block (cb, meta) ->
        let first_ml = meta_first_line meta in
        if not (Int_set.mem first_ml relevant) then None
        else
          let lines =
            List.filter_map
              (fun (line_str, line_meta) ->
                let ml = meta_first_line line_meta in
                if Int_set.mem ml relevant then Some (Some ml, line_str)
                else None)
              (B.Code_block.code cb)
          in
          Some
            ( C_code_block
                { first_ml = Some first_ml; info = code_block_info cb; lines },
              Int_set.singleton first_ml )
    | B.Html_block (hb, meta) ->
        let first_ml = meta_first_line meta in
        if not (Int_set.mem first_ml relevant) then None
        else
          let lines =
            List.filter_map
              (fun (line_str, line_meta) ->
                let ml = meta_first_line line_meta in
                if Int_set.mem ml relevant then Some (Some ml, line_str)
                else None)
              hb
          in
          Some
            ( C_html_block { first_ml = Some first_ml; lines },
              Int_set.singleton first_ml )
    | B.Thematic_break (_, meta) ->
        let first_ml = meta_first_line meta in
        if not (Int_set.mem first_ml relevant) then None
        else Some (C_thematic_break (Some first_ml), Int_set.singleton first_ml)
    | B.Block_quote (q, _) ->
        let pairs =
          compact_file_blocks ~relevant
            ~strip_quote:(fun s -> strip_one_quote_prefix (strip_quote s))
            (direct_children (B.Block_quote.block q))
        in
        if pairs = [] then None
        else
          let children, line_set =
            List.fold_right
              (fun (blk, ls) (bs, acc) -> (blk :: bs, Int_set.union ls acc))
              pairs ([], Int_set.empty)
          in
          Some (C_block_quote children, line_set)
    | B.List (l, _) ->
        let kept_items =
          List.filter_map
            (fun (item, _) ->
              let pairs =
                compact_file_blocks ~relevant ~strip_quote
                  (direct_children (B.List_item.block item))
              in
              if pairs = [] then None
              else
                let ch, ls =
                  List.fold_right
                    (fun (blk, s) (bs, acc) -> (blk :: bs, Int_set.union s acc))
                    pairs ([], Int_set.empty)
                in
                Some (ch, ls))
            (B.List'.items l)
        in
        if kept_items = [] then None
        else
          let items, line_set =
            List.fold_right
              (fun (ch, ls) (its, acc) -> (ch :: its, Int_set.union ls acc))
              kept_items ([], Int_set.empty)
          in
          let ordered_start =
            match B.List'.type' l with
            | `Unordered _ -> None
            | `Ordered (start_n, _) -> Some start_n
          in
          Some (C_list { ordered_start; items }, line_set)
    | _ -> None
  and compact_file_blocks ~relevant ~strip_quote blocks =
    List.filter_map (compact_file_block ~relevant ~strip_quote) blocks
  in
  let top_relevant =
    Array.fold_left
      (fun acc (d : md_decl_input) ->
        match d.root_blocks with
        | Some _ -> acc
        | None -> List.fold_left (fun s fl -> Int_set.add fl s) acc d.raw_extent)
      Int_set.empty declarations
  in
  let top_blocks_with_lines =
    if Int_set.is_empty top_relevant then []
    else
      compact_file_blocks ~relevant:top_relevant ~strip_quote:Fun.id
        (direct_children (C.Doc.block doc))
  in
  let decl_norms =
    Array.map
      (fun (d : md_decl_input) ->
        let d_extent = Int_set.of_list d.raw_extent in
        let blocks =
          match d.root_blocks with
          | Some item_blocks ->
              List.map fst
                (compact_file_blocks ~relevant:d_extent ~strip_quote:Fun.id
                   item_blocks)
          | None ->
              List.filter_map
                (fun (blk, ls) ->
                  if Int_set.disjoint ls d_extent then None else Some blk)
                top_blocks_with_lines
        in
        {
          base_level = d.base_level;
          list_indentation = d.list_indentation;
          blocks;
          example_raw_lines = d.example_raw_lines;
        })
      declarations
  in
  Markdown_doc { limits; binding; defs; declarations = decl_norms }

let make_code_doc ~limits ~binding ~tag_texts ~declarations =
  let sorted =
    List.sort
      (fun a b -> Int.compare a.first_start_boundary b.first_start_boundary)
      tag_texts
  in
  Code_doc { limits; binding; tag_texts = sorted; declarations }

type norm_ctx = {
  limits : Sinter_markdown_limits.Markdown_limits.t;
  binding : Sinter_identifiers.Binding.t;
  defs : C.Label.defs;
  decl_index : int;
  base_level : int;
  hashed : Int_set.t option;
  resolve : citation_resolver;
}

let in_hashed ctx ml_opt =
  match (ctx.hashed, ml_opt) with
  | Some set, Some ml -> Int_set.mem ml set
  | _ -> true

let rec normalize_compact_block ctx ~depth (b : compact_block) =
  let pad = indent depth in
  match b with
  | C_heading { first_ml; level; stripped_raw; inlines } ->
      if not (in_hashed ctx first_ml) then Ok []
      else
        let* resolved_inlines =
          match stripped_raw with
          | None -> Ok inlines
          | Some stripped ->
              let* md_in, parsed =
                parse_as_inlines ~limits:ctx.limits ~defs:ctx.defs stripped
              in
              Ok
                (compact_inline ~binding:ctx.binding ~defs:ctx.defs
                   ~md_bytes:md_in
                   ~origin_of_meta:(fun _ -> None)
                   parsed)
        in
        let rel =
          if level > ctx.base_level then
            "+" ^ string_of_int (level - ctx.base_level)
          else if level = ctx.base_level then "0"
          else "-" ^ string_of_int (ctx.base_level - level)
        in
        let norm =
          normalize_compact_inline ~resolve:ctx.resolve resolved_inlines
        in
        Ok [ pad ^ "heading " ^ rel ^ ": " ^ norm ]
  | C_tag_paragraph lines ->
      let hashed_set =
        match ctx.hashed with Some s -> s | None -> Int_set.empty
      in
      normalize_md_tag_lines ctx ~depth ~hashed_set lines
  | C_paragraph { first_ml; inlines; partial } ->
      if not (in_hashed ctx first_ml) then Ok []
      else
        let* resolved_inlines =
          match (ctx.hashed, first_ml, partial) with
          | Some set, Some fml, Some (last_ml, partial_lines) ->
              let rec check k =
                if k > last_ml then true else Int_set.mem k set && check (k + 1)
              in
              if check fml then Ok inlines
              else
                let raw_parts =
                  List.filter_map
                    (fun (k, line_s) ->
                      if Int_set.mem k set then Some line_s else None)
                    partial_lines
                in
                let raw = trim_wsp (String.concat "\n" raw_parts) in
                let* md_in, parsed =
                  parse_as_inlines ~limits:ctx.limits ~defs:ctx.defs raw
                in
                Ok
                  (compact_inline ~binding:ctx.binding ~defs:ctx.defs
                     ~md_bytes:md_in
                     ~origin_of_meta:(fun _ -> None)
                     parsed)
          | _ -> Ok inlines
        in
        let norm =
          normalize_compact_inline ~resolve:ctx.resolve resolved_inlines
        in
        if norm = "" then Ok [] else Ok [ pad ^ "paragraph: " ^ norm ]
  | C_code_block { first_ml; info; lines } ->
      if not (in_hashed ctx first_ml) then Ok []
      else
        let header =
          match info with
          | Some inf -> pad ^ "code " ^ inf ^ ":"
          | None -> pad ^ "code:"
        in
        let content_lines =
          List.filter_map
            (fun (ml, line_str) ->
              if in_hashed ctx ml then Some (pad ^ "| " ^ line_str) else None)
            lines
        in
        Ok (header :: content_lines)
  | C_html_block { first_ml; lines } ->
      if not (in_hashed ctx first_ml) then Ok []
      else
        let header = pad ^ "html:" in
        let content_lines =
          List.filter_map
            (fun (ml, line_str) ->
              if in_hashed ctx ml then Some (pad ^ "| " ^ line_str) else None)
            lines
        in
        Ok (header :: content_lines)
  | C_thematic_break first_ml ->
      if not (in_hashed ctx first_ml) then Ok [] else Ok [ pad ^ "break" ]
  | C_block_quote children ->
      let* inner = normalize_compact_blocks ctx ~depth:(depth + 1) children in
      if inner = [] then Ok [] else Ok ((pad ^ "quote:") :: inner)
  | C_list { ordered_start; items } ->
      let rec go acc = function
        | [] -> Ok (List.concat (List.rev acc))
        | item_children :: rest ->
            let* inner =
              normalize_compact_blocks ctx ~depth:(depth + 2) item_children
            in
            let acc =
              if inner = [] then acc
              else ((indent (depth + 1) ^ "item:") :: inner) :: acc
            in
            go acc rest
      in
      let* inner = go [] items in
      if inner = [] then Ok []
      else
        let header =
          match ordered_start with
          | None -> pad ^ "bullet list:"
          | Some start_n ->
              pad ^ "ordered list from " ^ string_of_int start_n ^ ":"
        in
        Ok (header :: inner)

and normalize_compact_blocks ctx ~depth blocks =
  let rec go acc = function
    | [] -> Ok (List.concat (List.rev acc))
    | b :: rest ->
        let* ls = normalize_compact_block ctx ~depth b in
        go (ls :: acc) rest
  in
  go [] blocks

and normalize_md_tag_lines ctx ~depth ~hashed_set lines =
  let pad = indent depth in
  let clusters = split_clusters lines hashed_set in
  let rec go acc = function
    | [] -> Ok (List.concat (List.rev acc))
    | cluster :: rest ->
        let tags = List.filter (fun l -> l.is_tag_line) cluster in
        let notes =
          List.filter_map
            (fun l ->
              if l.is_tag_line then l.inline_description
              else Some l.content_text)
            cluster
        in
        let task_lines =
          List.filter_map
            (fun l ->
              match (l.task_marker, l.declaration_index) with
              | Some _, Some d_idx when d_idx = ctx.decl_index -> None
              | Some m, _ -> Some (pad ^ "task: " ^ m)
              | None, _ -> None)
            tags
        in
        let unaccepted_lines =
          List.filter_map
            (fun l ->
              if l.is_accepted then None
              else
                Some
                  (pad ^ "tag: " ^ flatten_unaccepted_tag_line l.tag_line_text))
            tags
        in
        let raw = trim_wsp (String.concat "\n" notes) in
        let* prose_lines =
          if raw = "" then Ok []
          else
            let* md_in, inlines =
              parse_as_inlines ~limits:ctx.limits ~defs:ctx.defs raw
            in
            let norm =
              normalize_compact_inline ~resolve:ctx.resolve
                (compact_inline ~binding:ctx.binding ~defs:ctx.defs
                   ~md_bytes:md_in
                   ~origin_of_meta:(fun _ -> None)
                   inlines)
            in
            Ok [ pad ^ "paragraph: " ^ norm ]
        in
        go ((task_lines @ unaccepted_lines @ prose_lines) :: acc) rest
  in
  go [] clusters

let normalize_code_tag_lines ~limits ~binding ~defs ~decl_index ~hashed ~resolve
    (lines : tag_line_info list) =
  let clusters = split_clusters lines hashed in
  let rec go acc = function
    | [] -> Ok (List.concat (List.rev acc))
    | cluster :: rest ->
        let shared =
          Comment_lines.margin (List.map (fun l -> l.raw_line_text) cluster)
        in
        let shared_len = String.length shared in
        let tags = List.filter (fun l -> l.is_tag_line) cluster in
        let notes =
          List.filter_map
            (fun l ->
              if l.is_tag_line then l.inline_description
              else
                let y = l.content_text in
                if String.starts_with ~prefix:shared y then
                  Some (String.sub y shared_len (String.length y - shared_len))
                else Some "")
            cluster
        in
        let unaccepted_lines =
          List.filter_map
            (fun l ->
              if l.is_accepted then None
              else Some ("tag: " ^ flatten_unaccepted_tag_line l.tag_line_text))
            tags
        in
        let raw = String.concat "\n" notes in
        let doc_str = if tags <> [] then "x\n" ^ raw else raw in
        let* doc_md, doc = check_and_parse_doc ~limits ~defs doc_str in
        let merged_defs = C.Doc.defs doc in
        let synth_ctx =
          {
            limits;
            binding;
            defs = merged_defs;
            decl_index;
            base_level = 0;
            hashed = None;
            resolve;
          }
        in
        let top_blocks = direct_children (C.Doc.block doc) in
        let line_1_kind (b : B.t) =
          match b with
          | B.Paragraph (_, m)
            when fst (C.Textloc.first_line (C.Meta.textloc m)) = 1 ->
              Some (`Para m)
          | B.Heading (h, m)
            when fst (C.Textloc.first_line (C.Meta.textloc m)) = 1 -> (
              match B.Heading.layout h with
              | `Setext _ -> Some (`Setext (B.Heading.level h, m))
              | `Atx _ -> None)
          | _ -> None
        in
        let rec norm_top b_acc = function
          | [] -> Ok (List.concat (List.rev b_acc))
          | b :: b_rest -> (
              match if tags <> [] then line_1_kind b else None with
              | Some ((`Para m | `Setext (_, m)) as kind) ->
                  let is_setext =
                    match kind with `Setext _ -> true | `Para _ -> false
                  in
                  let rest_str =
                    let r = raw_block_text_from_doc_str doc_str ~is_setext m in
                    trim_wsp_and_lf (String.sub r 1 (String.length r - 1))
                  in
                  let* md_in, inlines =
                    parse_as_inlines ~limits ~defs:merged_defs rest_str
                  in
                  let norm =
                    normalize_compact_inline ~resolve
                      (compact_inline ~binding ~defs:merged_defs ~md_bytes:md_in
                         ~origin_of_meta:(fun _ -> None)
                         inlines)
                  in
                  let emitted =
                    match kind with
                    | `Setext (lvl, _) ->
                        [ "heading +" ^ string_of_int lvl ^ ": " ^ norm ]
                    | `Para _ ->
                        if rest_str <> "" then [ "paragraph: " ^ norm ] else []
                  in
                  norm_top (emitted :: b_acc) b_rest
              | None -> (
                  match
                    compact_synth_block ~binding ~defs:merged_defs
                      ~md_bytes:doc_md b
                  with
                  | None -> norm_top b_acc b_rest
                  | Some cb ->
                      let* ls = normalize_compact_block synth_ctx ~depth:0 cb in
                      norm_top (ls :: b_acc) b_rest))
        in
        let* prose_lines = norm_top [] top_blocks in
        go ((unaccepted_lines @ prose_lines) :: acc) rest
  in
  go [] clusters

let join_output_lines lines =
  text_of_valid_utf8 (String.concat "" (List.map (fun l -> l ^ "\n") lines))

let normalize_item file_doc ~declaration_index ~hashed_file_lines ~resolve =
  let hashed = Int_set.of_list hashed_file_lines in
  match file_doc with
  | Markdown_doc m ->
      if
        declaration_index < 0
        || declaration_index >= Array.length m.declarations
      then
        invalid_arg
          "Markdown_norm.normalize_item: declaration_index out of range"
      else
        let decl = m.declarations.(declaration_index) in
        let ctx =
          {
            limits = m.limits;
            binding = m.binding;
            defs = m.defs;
            decl_index = declaration_index;
            base_level = decl.base_level;
            hashed = Some hashed;
            resolve;
          }
        in
        let* lines = normalize_compact_blocks ctx ~depth:0 decl.blocks in
        Ok (join_output_lines lines)
  | Code_doc c ->
      if
        declaration_index < 0
        || declaration_index >= Array.length c.declarations
      then
        invalid_arg
          "Markdown_norm.normalize_item: declaration_index out of range"
      else
        let rec go acc = function
          | [] -> Ok (join_output_lines (List.concat (List.rev acc)))
          | (tt : code_tag_text_norm) :: rest ->
              let* ls =
                normalize_code_tag_lines ~limits:c.limits ~binding:c.binding
                  ~defs:tt.defs ~decl_index:declaration_index ~hashed ~resolve
                  tt.lines
              in
              go (ls :: acc) rest
        in
        go [] c.tag_texts

let strip_example_opener_line s =
  let s = trim_leading_wsp s in
  let prefix = "@example" in
  let s =
    if String.starts_with ~prefix s then
      String.sub s (String.length prefix)
        (String.length s - String.length prefix)
    else s
  in
  trim_leading_wsp s

let strip_up_to_indent n s =
  let len = String.length s in
  let rec go count i =
    if count < n && i < len && is_wsp s.[i] then go (count + 1) (i + 1) else i
  in
  let start = go 0 0 in
  String.sub s start (len - start)

let normalize_example file_doc ~declaration_index ~example_index ~resolve =
  let normalize_example_doc ~limits ~binding ~defs raw_lines =
    let doc_str = String.concat "\n" raw_lines in
    let* doc_md, doc = check_and_parse_doc ~limits ~defs doc_str in
    let merged_defs = C.Doc.defs doc in
    let synth_ctx =
      {
        limits;
        binding;
        defs = merged_defs;
        decl_index = declaration_index;
        base_level = 0;
        hashed = None;
        resolve;
      }
    in
    let top_blocks =
      compact_synth_blocks ~binding ~defs:merged_defs ~md_bytes:doc_md
        (direct_children (C.Doc.block doc))
    in
    let* lines = normalize_compact_blocks synth_ctx ~depth:0 top_blocks in
    Ok (join_output_lines lines)
  in
  match file_doc with
  | Markdown_doc m -> (
      if
        declaration_index < 0
        || declaration_index >= Array.length m.declarations
      then
        invalid_arg
          "Markdown_norm.normalize_example: declaration_index out of range"
      else
        let decl = m.declarations.(declaration_index) in
        match List.assoc_opt example_index decl.example_raw_lines with
        | None ->
            invalid_arg
              "Markdown_norm.normalize_example: example_index out of range"
        | Some raw_fls ->
            let raw_lines =
              match raw_fls with
              | [] -> []
              | first :: rest ->
                  let first_stripped =
                    strip_example_opener_line
                      (strip_up_to_indent decl.list_indentation first)
                  in
                  let rest_stripped =
                    List.map (strip_up_to_indent decl.list_indentation) rest
                  in
                  if first_stripped = "" then rest_stripped
                  else first_stripped :: rest_stripped
            in
            normalize_example_doc ~limits:m.limits ~binding:m.binding
              ~defs:m.defs raw_lines)
  | Code_doc c -> (
      if
        declaration_index < 0
        || declaration_index >= Array.length c.declarations
      then
        invalid_arg
          "Markdown_norm.normalize_example: declaration_index out of range"
      else
        let decl = c.declarations.(declaration_index) in
        match
          List.find_opt
            (fun (idx, _, _) -> idx = example_index)
            decl.example_raw_lines
        with
        | None ->
            invalid_arg
              "Markdown_norm.normalize_example: example_index out of range"
        | Some (_, raw_tt_lines, defs) ->
            let kept =
              match raw_tt_lines with
              | [] -> []
              | first :: rest ->
                  let first_stripped = strip_example_opener_line first in
                  if first_stripped = "" then rest else first_stripped :: rest
            in
            let shared = Comment_lines.margin kept in
            let shared_len = String.length shared in
            let raw_lines =
              List.map
                (fun line ->
                  if String.starts_with ~prefix:shared line then
                    String.sub line shared_len (String.length line - shared_len)
                  else "")
                kept
            in
            normalize_example_doc ~limits:c.limits ~binding:c.binding ~defs
              raw_lines)
