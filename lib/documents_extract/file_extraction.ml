(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_identifiers
module C = Cmarkit
module B = C.Block
module Int_set = Set.Make (Int)
module Int_map = Map.Make (Int)
module String_set = Set.Make (String)

type error =
  | Markdown_limit of Markdown_norm.limit
  | Pack_error of Sinter_packs.Pack.error

type file_kind = Markdown | Code

type span = Origin.span = {
  slice : Text.slice;
  at : Lines.position;
  after : Lines.position;
}

type file_finding_class = Parse_error | Typo_tag | Ignored_tag

type file_finding = {
  class_ : file_finding_class;
  subject : Sinter_findings.Subject.t;
  location : Sinter_findings.Location.t;
  message : Sinter_findings.Message.t;
}

type example_block = { index : int; lines : int list }

type declaration = {
  index : int;
  kind : Kind_word.t;
  slug : string;
  part_name : string option;
  revision : string option;
  span : span;
  file_lines : int list;
  raw_extent : int list;
  scope : int list option;
  example_blocks : example_block list;
}

type citation_entry = { target : Target.t; span : span; file_lines : int list }

type citation = {
  word : Tag_word.t;
  span : span;
  file_lines : int list;
  entries : citation_entry list;
}

type inline_citation = { target : Target.t; span : span; file_lines : int list }
type status_tag = { word : Tag_word.t; span : span; file_lines : int list }

type extern_line = {
  kind_word : Kind_word.t;
  part_name : string;
  span : span;
  file_lines : int list;
}

type ack_line = {
  finding_class : Sinter_findings.Class_slug.t;
  subject : Sinter_findings.Subject.t;
  hash_prefix : Text.t;
  span : span;
  file_lines : int list;
}

type invalid_input = { span : span }

type site_info =
  | No_sites
  | Markdown_sites of {
      first_markdown_line : int;
      heading_lines : int list;
      text_line_of_file_line : int option array;
      seeds : int list list;
    }
  | Code_sites of { sequences : code_site_sequence list }

and code_site_sequence = {
  file_lines : int list;
  text_lines : int list;
  seeds : int list list;
}

type t = {
  path : Sinter_paths.Path.t;
  reader_index : int;
  file_kind : file_kind;
  is_readable : bool;
  file_lines : Text.slice array;
  declarations : declaration list;
  tests : File_test.t list;
  citations : citation list;
  inline_citations : inline_citation list;
  status_tags : status_tag list;
  externs : extern_line list;
  acks : ack_line list;
  invalid_inputs : invalid_input list;
  file_findings : file_finding list;
  site_info : site_info;
  norm_doc : Markdown_norm.file_doc option;
}

let ( let* ) = Result.bind

let text_of_valid_utf8 s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "expected valid UTF-8 text"

let position_subject path (pos : Lines.position) =
  let s =
    Printf.sprintf "%s@L%dC%d"
      (Text.encode (Sinter_paths.Path.to_text path))
      pos.line pos.column
  in
  match Sinter_findings.Subject.of_text (text_of_valid_utf8 s) with
  | Ok subj -> subj
  | Error _ -> invalid_arg "invalid position subject"

let message_of_string s =
  match Sinter_findings.Message.of_text (text_of_valid_utf8 s) with
  | Ok msg -> msg
  | Error _ -> invalid_arg "invalid finding message"

let slice_str indexed (s : Text.slice) =
  Text.encode (Option.value ~default:Text.empty (Text.Indexed.sub indexed s))

let is_blank_str s =
  let n = String.length s in
  let rec go i = i >= n || ((s.[i] = ' ' || s.[i] = '\t') && go (i + 1)) in
  go 0

let trim_trailing_blank_lines indexed (file_lines : Text.slice array) fls =
  let rec drop_rev = function
    | [] -> []
    | idx :: rest ->
        if is_blank_str (slice_str indexed file_lines.(idx)) then drop_rev rest
        else List.rev (idx :: rest)
  in
  drop_rev (List.rev fls)

let kind_word_of_decl_tag = function
  | Tag_word.Atom -> Some Kind_word.Atom
  | Tag_word.Decision -> Some Kind_word.Decision
  | Tag_word.Design -> Some Kind_word.Design
  | Tag_word.Req -> Some Kind_word.Req
  | Tag_word.Schema -> Some Kind_word.Schema
  | Tag_word.Spec -> Some Kind_word.Spec
  | Tag_word.Term -> Some Kind_word.Term
  | _ -> None

let is_citation_word = function
  | Tag_word.Cites | Tag_word.Refines | Tag_word.Satisfies | Tag_word.Supersedes
  | Tag_word.Verifies ->
      true
  | _ -> false

let is_ack_word = function Tag_word.Ack -> true | _ -> false

let make_tag_line_text (src : Origin.source) (line_slices : Text.slice array)
    ~first_line ~last_line =
  let slices =
    List.init
      (last_line - first_line + 1)
      (fun k -> line_slices.(first_line - 1 + k))
  in
  Origin.join_sub_slices src slices

let is_wsp c = c = ' ' || c = '\t'
let rec skip_wsp s i = if is_wsp s.[i] then skip_wsp s (i + 1) else i

let is_tag_word_char c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || c = '-'

let tag_word_end s i =
  let n = String.length s in
  let rec go k = if k < n && is_tag_word_char s.[k] then go (k + 1) else k in
  go (i + 1)

let tag_line_origin_span lines (tlt : Origin.source) =
  let s = Text.encode (Origin.text tlt) in
  let idx = Origin.indexed tlt in
  let start_b = skip_wsp s 0 in
  let end_b = Text.Indexed.length idx in
  match Origin.origin_slice tlt { Text.from = start_b; to_ = end_b } with
  | None -> None
  | Some sl -> Origin.span_of_slice lines sl

let citation_entry_byte_ranges s =
  let n = String.length s in
  let is_list_space c = is_wsp c || c = '\n' in
  let rec skip_list_space i =
    if is_list_space s.[i] then skip_list_space (i + 1) else i
  in
  let rec element_end i =
    if i >= n then i
    else
      match s.[i] with
      | ' ' | '\t' | '\n' | ',' | '}' | '{' -> i
      | _ -> element_end (i + 1)
  in
  let rec read_list i element acc =
    let p = skip_list_space i in
    let items, j = element p in
    let j = skip_list_space j in
    let acc = List.rev_append items acc in
    if s.[j] = ',' then
      let k = skip_list_space (j + 1) in
      if s.[k] = '}' then (List.rev acc, k + 1) else read_list k element acc
    else (List.rev acc, j + 1)
  in
  let read_element i =
    let j = element_end i in
    if j < n && s.[j] = '{' then
      read_list (j + 1)
        (fun p ->
          let q = element_end p in
          ([ (p, q) ], q))
        []
    else ([ (i, j) ], j)
  in
  let after_word = tag_word_end s (String.index s '@') in
  let start = skip_wsp s after_word in
  if s.[start] = '{' then fst (read_list (start + 1) read_element [])
  else fst (read_element start)

let citation_entries_with_spans lines file_lines (tlt : Origin.source)
    (targets : Target.t list) =
  let s = Text.encode (Origin.text tlt) in
  let idx = Origin.indexed tlt in
  let ranges = citation_entry_byte_ranges s in
  let rec pair acc ts rs =
    match (ts, rs) with
    | target :: t_rest, (ba, bb) :: r_rest ->
        let entry_opt =
          match
            ( Text.Indexed.boundary_of_byte idx ba,
              Text.Indexed.boundary_of_byte idx bb )
          with
          | Some from, Some to_ -> (
              let sub = { Text.from; to_ } in
              match Origin.origin_slice tlt sub with
              | None -> None
              | Some sl ->
                  Option.map
                    (fun sp ->
                      let fls = Origin.file_lines_of_slice file_lines tlt sub in
                      ({ target; span = sp; file_lines = fls } : citation_entry))
                    (Origin.span_of_slice lines sl))
          | _ -> None
        in
        let acc = match entry_opt with Some e -> e :: acc | None -> acc in
        pair acc t_rest r_rest
    | _ -> List.rev acc
  in
  pair [] targets ranges

let in_code_span ranges (sl : Text.slice) =
  List.exists (fun (lo, hi) -> lo < sl.to_ && sl.to_ <= hi) ranges

let inline_desc_ignored_finding path lines code_span_ranges
    (tlt : Origin.source) desc =
  if desc = "" then None
  else
    let s = Text.encode (Origin.text tlt) in
    let desc_len = String.length desc in
    let desc_start = String.length s - desc_len in
    let idx = Origin.indexed tlt in
    let rec scan i =
      if i >= desc_len then None
      else if
        desc.[i] = '@' && (i = 0 || desc.[i - 1] = ' ' || desc.[i - 1] = '\t')
      then
        let j = tag_word_end desc i in
        let word = String.sub desc i (j - i) in
        match Tag_word.of_string word with
        | Some _ -> (
            let byte_in_tlt = desc_start + i in
            let end_in_tlt = desc_start + j in
            match
              ( Text.Indexed.boundary_of_byte idx byte_in_tlt,
                Text.Indexed.boundary_of_byte idx end_in_tlt )
            with
            | Some b, Some b_end -> (
                match
                  Origin.origin_slice tlt { Text.from = b; to_ = b_end }
                with
                | Some word_sl when not (in_code_span code_span_ranges word_sl)
                  -> (
                    let sub =
                      { Text.from = b; to_ = Text.Indexed.length idx }
                    in
                    match Origin.origin_slice tlt sub with
                    | Some sl ->
                        Option.map
                          (fun sp ->
                            {
                              class_ = Ignored_tag;
                              subject = position_subject path sp.at;
                              location = Origin.location_of_span path lines sp;
                              message =
                                message_of_string
                                  ("Tag word " ^ word
                                 ^ " appears inside an inline description and \
                                    is ignored.");
                            })
                          (Origin.span_of_slice lines sl)
                    | None -> scan j)
                | _ -> scan j)
            | _ -> scan j)
        | None -> scan j
      else scan (i + 1)
    in
    scan 0

let unreadable_extraction ~path ~reader_index ~file_kind ~message =
  let finding =
    {
      class_ = Parse_error;
      subject = Sinter_findings.Subject.of_path path;
      location = Sinter_findings.Location.whole_file path;
      message = message_of_string message;
    }
  in
  {
    path;
    reader_index;
    file_kind;
    is_readable = false;
    file_lines = [||];
    declarations = [];
    tests = [];
    citations = [];
    inline_citations = [];
    status_tags = [];
    externs = [];
    acks = [];
    invalid_inputs = [];
    file_findings = [ finding ];
    site_info = No_sites;
    norm_doc = None;
  }

type raw_decl_info = {
  decl_idx : int;
  kind : Kind_word.t;
  slug : string;
  part_name : string option;
  revision : string option;
  span : span;
  file_lines : int list;
  decl_file_line : int;
  raw_extent : int list;
  scope : int list option;
  tt_index : int;
}

let compute_example_blocks ~is_opener_for_decl raw_decls =
  let n = Array.length raw_decls in
  let own_lines_arr =
    Array.init n (fun i ->
        let d = raw_decls.(i) in
        let d_set = Int_set.of_list d.raw_extent in
        let excluded = ref Int_set.empty in
        for j = i + 1 to n - 1 do
          let other = raw_decls.(j) in
          if List.for_all (fun x -> Int_set.mem x d_set) other.raw_extent then
            excluded :=
              List.fold_left
                (fun s x -> Int_set.add x s)
                !excluded other.raw_extent
        done;
        Int_set.diff d_set !excluded)
  in
  let all_example_lines = ref Int_set.empty in
  let blocks_arr =
    Array.init n (fun i ->
        let d = raw_decls.(i) in
        let own = own_lines_arr.(i) in
        let _, _, after_decl = Int_set.split d.decl_file_line own in
        let openers =
          List.filter
            (fun fl -> is_opener_for_decl i fl)
            (Int_set.elements after_decl)
        in
        let opener_set = Int_set.of_list openers in
        List.mapi
          (fun idx op ->
            let rec grow cur acc =
              if
                Int_set.mem cur own
                && (cur = op || not (Int_set.mem cur opener_set))
              then grow (cur + 1) (cur :: acc)
              else List.rev acc
            in
            let lines = grow op [] in
            List.iter
              (fun fl -> all_example_lines := Int_set.add fl !all_example_lines)
              lines;
            { index = idx + 1; lines })
          openers)
  in
  (blocks_arr, !all_example_lines)

let process_links lines file_lines (source : Origin.source)
    (links : Sinter_inline_citations.Inline_citation.link list) =
  let valid_acc = ref [] in
  let invalid_acc = ref [] in
  let seed_acc = ref [] in
  List.iter
    (fun (lnk : Sinter_inline_citations.Inline_citation.link) ->
      match lnk.result with
      | Sinter_inline_citations.Inline_citation.Not_an_inline_citation -> ()
      | Sinter_inline_citations.Inline_citation.Invalid -> (
          match Origin.origin_slice source lnk.slice with
          | None -> ()
          | Some sl -> (
              match Origin.span_of_slice lines sl with
              | None -> ()
              | Some sp ->
                  let fls =
                    Origin.file_lines_of_slice file_lines source lnk.slice
                  in
                  invalid_acc := { span = sp } :: !invalid_acc;
                  seed_acc := fls :: !seed_acc))
      | Sinter_inline_citations.Inline_citation.Valid { target; _ } -> (
          match Origin.origin_slice source lnk.slice with
          | None -> ()
          | Some sl -> (
              match Origin.span_of_slice lines sl with
              | None -> ()
              | Some sp ->
                  let fls =
                    Origin.file_lines_of_slice file_lines source lnk.slice
                  in
                  valid_acc :=
                    { target; span = sp; file_lines = fls } :: !valid_acc;
                  seed_acc := fls :: !seed_acc)))
    links;
  (List.rev !valid_acc, List.rev !invalid_acc, List.rev !seed_acc)

let extract_markdown ~limits ~binding ~reader_index ~path ~bytes =
  match Text.decode bytes with
  | Error _ ->
      Ok
        (unreadable_extraction ~path ~reader_index ~file_kind:Markdown
           ~message:"File content is not valid UTF-8.")
  | Ok text -> (
      let indexed = Text.Indexed.of_text text in
      let lines = Lines.of_text text in
      match Markdown_file.parse ~limits ~binding indexed with
      | Error l -> Error (Markdown_limit (Norm_state.of_markdown_limit l))
      | Ok mf ->
          let file_lines = Markdown_lines.slices mf.md_lines in
          let opener_set = Int_set.of_list mf.example_opener_lines in
          let tt_arr = Array.of_list mf.tag_texts in
          let tt_inputs_arr =
            Array.map
              (fun (tt : Markdown_file.tag_text) ->
                Tag_line.read binding (Origin.text tt.source))
              tt_arr
          in
          let raw_decls_rev = ref [] in
          let decl_by_tt_line = ref Int_map.empty in
          let next_decl_idx = ref 0 in
          Array.iteri
            (fun tt_idx (tt : Markdown_file.tag_text) ->
              let inputs = tt_inputs_arr.(tt_idx) in
              let text_decls =
                let rec scan seen_decl seen_ex acc = function
                  | [] -> List.rev acc
                  | (inp : Tag_line.input) :: rest -> (
                      match inp.result with
                      | Tag_line.Valid (Tag_line.Example _) when seen_decl ->
                          scan seen_decl true acc rest
                      | Tag_line.Valid
                          (Tag_line.Declaration
                             { word; slug; part_name; revision; _ })
                        when not seen_ex -> (
                          match kind_word_of_decl_tag word with
                          | Some kind ->
                              let fl =
                                tt.file_line_indices.(inp.first_line - 1)
                              in
                              scan true seen_ex
                                ((inp, kind, slug, part_name, revision, fl)
                                :: acc)
                                rest
                          | None -> scan seen_decl seen_ex acc rest)
                      | _ -> scan seen_decl seen_ex acc rest)
                in
                scan false false [] inputs
              in
              let td_arr = Array.of_list text_decls in
              let n_td = Array.length td_arr in
              for k = 0 to n_td - 1 do
                let inp, kind, slug, part_name, revision, decl_fl =
                  td_arr.(k)
                in
                let start_fl = if k = 0 then tt.container_first else decl_fl in
                let end_fl =
                  if k + 1 < n_td then
                    let _, _, _, _, _, next_fl = td_arr.(k + 1) in
                    next_fl - 1
                  else tt.container_last
                in
                let raw_extent =
                  let init =
                    if end_fl >= start_fl then
                      List.init (end_fl - start_fl + 1) (fun j -> start_fl + j)
                    else []
                  in
                  trim_trailing_blank_lines indexed file_lines init
                in
                let scope =
                  match kind with
                  | Kind_word.Design | Kind_word.Spec ->
                      Some
                        (List.init
                           (tt.container_last - tt.container_first + 1)
                           (fun j -> tt.container_first + j))
                  | _ -> None
                in
                let tlt =
                  make_tag_line_text tt.source tt.line_slices
                    ~first_line:inp.first_line ~last_line:inp.last_line
                in
                match tag_line_origin_span lines tlt with
                | None -> ()
                | Some sp ->
                    let idx = !next_decl_idx in
                    incr next_decl_idx;
                    decl_by_tt_line := Int_map.add decl_fl idx !decl_by_tt_line;
                    raw_decls_rev :=
                      {
                        decl_idx = idx;
                        kind;
                        slug;
                        part_name;
                        revision;
                        span = sp;
                        file_lines = [ decl_fl ];
                        decl_file_line = decl_fl;
                        raw_extent;
                        scope;
                        tt_index = tt_idx;
                      }
                      :: !raw_decls_rev
              done)
            tt_arr;
          let raw_decls = Array.of_list (List.rev !raw_decls_rev) in
          let example_blocks_arr, all_example_lines =
            compute_example_blocks
              ~is_opener_for_decl:(fun _ fl -> Int_set.mem fl opener_set)
              raw_decls
          in
          let any_in_example fls =
            List.exists (fun fl -> Int_set.mem fl all_example_lines) fls
          in
          let declarations =
            Array.to_list
              (Array.mapi
                 (fun i d ->
                   {
                     index = d.decl_idx;
                     kind = d.kind;
                     slug = d.slug;
                     part_name = d.part_name;
                     revision = d.revision;
                     span = d.span;
                     file_lines = d.file_lines;
                     raw_extent = d.raw_extent;
                     scope = d.scope;
                     example_blocks = example_blocks_arr.(i);
                   })
                 raw_decls)
          in
          let citations_rev = ref [] in
          let status_tags_rev = ref [] in
          let externs_rev = ref [] in
          let acks_rev = ref [] in
          let invalid_inputs_rev = ref [] in
          let findings_rev = ref [] in
          let seeds_rev = ref [] in
          Array.iteri
            (fun tt_idx (tt : Markdown_file.tag_text) ->
              List.iter
                (fun (inp : Tag_line.input) ->
                  let fls =
                    List.init
                      (inp.last_line - inp.first_line + 1)
                      (fun j -> tt.file_line_indices.(inp.first_line - 1 + j))
                  in
                  let in_ex = any_in_example fls in
                  let is_seed_input =
                    match inp.result with
                    | Tag_line.Valid (Tag_line.Citation _ | Tag_line.Ack _) ->
                        true
                    | Tag_line.Invalid w -> is_citation_word w || is_ack_word w
                    | _ -> false
                  in
                  if is_seed_input && fls <> [] then
                    seeds_rev := fls :: !seeds_rev;
                  if not in_ex then
                    let tlt =
                      make_tag_line_text tt.source tt.line_slices
                        ~first_line:inp.first_line ~last_line:inp.last_line
                    in
                    match inp.result with
                    | Tag_line.Not_a_tag_line -> ()
                    | Tag_line.Other_tag_word word -> (
                        if Edit_distance.is_near_sinter_tag_word word then
                          match tag_line_origin_span lines tlt with
                          | Some sp ->
                              findings_rev :=
                                {
                                  class_ = Typo_tag;
                                  subject = position_subject path sp.at;
                                  location =
                                    Origin.location_of_span path lines sp;
                                  message =
                                    message_of_string
                                      ("Unknown tag word " ^ word
                                     ^ " resembles a Sinter tag word.");
                                }
                                :: !findings_rev
                          | None -> ())
                    | Tag_line.Invalid _ -> (
                        match tag_line_origin_span lines tlt with
                        | Some sp ->
                            invalid_inputs_rev :=
                              { span = sp } :: !invalid_inputs_rev
                        | None -> ())
                    | Tag_line.Valid tag -> (
                        let check_desc desc =
                          match
                            inline_desc_ignored_finding path lines
                              mf.code_span_ranges tlt desc
                          with
                          | Some f -> findings_rev := f :: !findings_rev
                          | None -> ()
                        in
                        match tag with
                        | Tag_line.Declaration { inline_description; _ } ->
                            check_desc inline_description
                        | Tag_line.Citation
                            { word; entries; inline_description } -> (
                            check_desc inline_description;
                            match tag_line_origin_span lines tlt with
                            | None -> ()
                            | Some sp ->
                                let entries =
                                  citation_entries_with_spans lines file_lines
                                    tlt entries
                                in
                                citations_rev :=
                                  { word; span = sp; file_lines = fls; entries }
                                  :: !citations_rev)
                        | Tag_line.Status_tag { word; inline_description } -> (
                            check_desc inline_description;
                            match tag_line_origin_span lines tlt with
                            | None -> ()
                            | Some sp ->
                                status_tags_rev :=
                                  { word; span = sp; file_lines = fls }
                                  :: !status_tags_rev)
                        | Tag_line.Extern
                            { kind_word; part_name; inline_description } -> (
                            check_desc inline_description;
                            match tag_line_origin_span lines tlt with
                            | None -> ()
                            | Some sp ->
                                externs_rev :=
                                  {
                                    kind_word;
                                    part_name;
                                    span = sp;
                                    file_lines = fls;
                                  }
                                  :: !externs_rev)
                        | Tag_line.Ack { slug; subject; hash_prefix } -> (
                            match
                              ( tag_line_origin_span lines tlt,
                                Sinter_findings.Class_slug.of_text
                                  (text_of_valid_utf8 slug),
                                Sinter_findings.Subject.of_text
                                  (text_of_valid_utf8 subject) )
                            with
                            | Some sp, Some fc, Ok subj ->
                                acks_rev :=
                                  {
                                    finding_class = fc;
                                    subject = subj;
                                    hash_prefix = text_of_valid_utf8 hash_prefix;
                                    span = sp;
                                    file_lines = fls;
                                  }
                                  :: !acks_rev
                            | _ -> ())
                        | Tag_line.Example _ -> ()))
                tt_inputs_arr.(tt_idx))
            tt_arr;
          List.iter
            (fun (cand : Markdown_file.candidate_line) ->
              if not (Int_set.mem cand.file_line all_example_lines) then
                let s = slice_str indexed cand.slice in
                let i = skip_wsp s 0 in
                if s.[i] = '@' then
                  let j = tag_word_end s i in
                  let word = String.sub s i (j - i) in
                  if Edit_distance.is_sinter_or_near_tag_word word then
                    let at_slice =
                      { Text.from = cand.slice.from + i; to_ = cand.slice.to_ }
                    in
                    match Origin.span_of_slice lines at_slice with
                    | Some sp ->
                        findings_rev :=
                          {
                            class_ = Ignored_tag;
                            subject = position_subject path sp.at;
                            location = Origin.location_of_span path lines sp;
                            message =
                              message_of_string
                                ("Tag line starting with " ^ word
                               ^ " stands outside any tag paragraph and is \
                                  ignored.");
                          }
                          :: !findings_rev
                    | None -> ())
            mf.ignored_candidates;
          let inline_citations, invalid_links, link_seeds =
            process_links lines file_lines mf.md_source mf.links
          in
          let all_invalid = List.rev !invalid_inputs_rev @ invalid_links in
          let all_seeds = List.rev !seeds_rev @ link_seeds in
          let site_info =
            if all_seeds = [] then No_sites
            else
              Markdown_sites
                {
                  first_markdown_line = mf.first_text_line;
                  heading_lines = List.map fst mf.heading_lines;
                  text_line_of_file_line = Markdown_lines.text_lines mf.md_lines;
                  seeds = all_seeds;
                }
          in
          let norm_doc =
            if raw_decls = [||] then None
            else
              let raw_file_lines = Array.map (slice_str indexed) file_lines in
              let own_heading_lines =
                Array.fold_left
                  (fun acc d ->
                    let tt = tt_arr.(d.tt_index) in
                    match tt.own_heading_line with
                    | Some hl -> hl :: acc
                    | None -> acc)
                  [] raw_decls
              in
              let md_tag_texts =
                Array.to_list
                  (Array.mapi
                     (fun tt_idx (tt : Markdown_file.tag_text) ->
                       let inputs = tt_inputs_arr.(tt_idx) in
                       let has_tag_line =
                         List.exists
                           (fun (inp : Tag_line.input) ->
                             match inp.result with
                             | Tag_line.Not_a_tag_line -> false
                             | _ -> true)
                           inputs
                       in
                       let line_infos =
                         List.map
                           (fun (inp : Tag_line.input) ->
                             let first_fl =
                               tt.file_line_indices.(inp.first_line - 1)
                             in
                             let content_of k_1based =
                               let fl_idx =
                                 tt.file_line_indices.(k_1based - 1)
                               in
                               if k_1based = 1 then
                                 slice_str indexed
                                   {
                                     Text.from = tt.first_content_start;
                                     to_ = file_lines.(fl_idx).to_;
                                   }
                               else
                                 let s = raw_file_lines.(fl_idx) in
                                 let w = skip_wsp s 0 in
                                 String.sub s w (String.length s - w)
                             in
                             let raw_of k_1based =
                               slice_str (Origin.indexed tt.source)
                                 tt.line_slices.(k_1based - 1)
                             in
                             let tlt_str =
                               Text.encode
                                 (Origin.text
                                    (make_tag_line_text tt.source tt.line_slices
                                       ~first_line:inp.first_line
                                       ~last_line:inp.last_line))
                             in
                             let is_tag_line =
                               match inp.result with
                               | Tag_line.Not_a_tag_line -> false
                               | _ -> true
                             in
                             let is_ack =
                               match inp.result with
                               | Tag_line.Valid (Tag_line.Ack _)
                               | Tag_line.Invalid Tag_word.Ack ->
                                   true
                               | _ -> false
                             in
                             let is_accepted_extern =
                               match inp.result with
                               | Tag_line.Valid (Tag_line.Extern _) -> true
                               | _ -> false
                             in
                             let is_accepted =
                               match inp.result with
                               | Tag_line.Valid _ -> true
                               | _ -> false
                             in
                             let inline_description =
                               match inp.result with
                               | Tag_line.Valid
                                   ( Tag_line.Declaration
                                       { inline_description = d; _ }
                                   | Tag_line.Citation
                                       { inline_description = d; _ }
                                   | Tag_line.Status_tag
                                       { inline_description = d; _ } )
                                 when d <> "" ->
                                   Some d
                               | _ -> None
                             in
                             let decl_idx =
                               Int_map.find_opt first_fl !decl_by_tt_line
                             in
                             let tm =
                               if inp.first_line = 1 then tt.task_marker
                               else None
                             in
                             {
                               Norm_state.file_line = first_fl;
                               is_tag_line;
                               is_ack;
                               is_accepted_extern;
                               is_accepted;
                               declaration_index = decl_idx;
                               inline_description;
                               tag_line_text = tlt_str;
                               content_text = content_of inp.first_line;
                               raw_line_text = raw_of inp.first_line;
                               task_marker = tm;
                             })
                           inputs
                       in
                       {
                         Norm_state.paragraph_first_line =
                           tt.paragraph_first_line;
                         has_tag_line;
                         lines = line_infos;
                       })
                     tt_arr)
              in
              let decl_norms =
                Array.mapi
                  (fun i d ->
                    let tt = tt_arr.(d.tt_index) in
                    let example_raw_lines =
                      List.map
                        (fun (ex : example_block) ->
                          ( ex.index,
                            List.map (fun fl -> raw_file_lines.(fl)) ex.lines ))
                        example_blocks_arr.(i)
                    in
                    {
                      Norm_state.base_level = tt.base_level;
                      list_indentation = tt.list_indentation;
                      raw_extent = d.raw_extent;
                      root_blocks = tt.list_item_blocks;
                      example_raw_lines;
                    })
                  raw_decls
              in
              Some
                (Norm_state.make_markdown_doc ~limits ~binding ~doc:mf.doc
                   ~md_bytes:mf.md_bytes
                   ~byte_to_file_boundary:mf.byte_to_file_boundary
                   ~first_text_line:mf.first_text_line
                   ~total_lines:(Array.length file_lines) ~raw_file_lines
                   ~section_heading_lines:(List.map fst mf.heading_lines)
                   ~own_heading_lines ~tag_texts:md_tag_texts
                   ~declarations:decl_norms)
          in
          let kept_file_lines =
            if declarations = [] && all_seeds = [] then [||] else file_lines
          in
          Ok
            {
              path;
              reader_index;
              file_kind = Markdown;
              is_readable = true;
              file_lines = kept_file_lines;
              declarations;
              tests = [];
              citations = List.rev !citations_rev;
              inline_citations;
              status_tags = List.rev !status_tags_rev;
              externs = List.rev !externs_rev;
              acks = List.rev !acks_rev;
              invalid_inputs = all_invalid;
              file_findings = List.rev !findings_rev;
              site_info;
              norm_doc;
            })

let para_lines_outside_quotes_of_doc doc =
  let acc = ref Int_set.empty in
  let rec walk (b : B.t) =
    match b with
    | B.Blocks (bs, _) -> List.iter walk bs
    | B.List (l, _) ->
        List.iter
          (fun (item, _) -> walk (B.List_item.block item))
          (B.List'.items l)
    | B.Paragraph (_, meta) ->
        let loc = C.Meta.textloc meta in
        let fl = fst (C.Textloc.first_line loc) in
        let ll = fst (C.Textloc.last_line loc) in
        for k = fl to ll do
          acc := Int_set.add k !acc
        done
    | _ -> ()
  in
  walk (C.Doc.block doc);
  !acc

let extract_code ~limits ~binding ~reader_index ~reader ~path ~bytes =
  match Text.decode bytes with
  | Error _ ->
      Ok
        (unreadable_extraction ~path ~reader_index ~file_kind:Code
           ~message:"File content is not valid UTF-8.")
  | Ok text -> (
      let indexed = Text.Indexed.of_text text in
      match Code_parse.parse reader path indexed with
      | Error err -> Error (Pack_error err)
      | Ok Code_parse.No_grammar ->
          Ok
            (unreadable_extraction ~path ~reader_index ~file_kind:Code
               ~message:"No grammar in the language pack matches this file.")
      | Ok Code_parse.Parse_failure ->
          Ok
            (unreadable_extraction ~path ~reader_index ~file_kind:Code
               ~message:"The language pack could not parse this file.")
      | Ok (Code_parse.Parsed nodes) ->
          let lines = Lines.of_text text in
          let cf =
            Code_file.extract path indexed lines (Code_parse.sigils reader)
              nodes
          in
          let file_lines = cf.file_lines in
          let foreign_set =
            String_set.of_list (Code_parse.foreign_tag_words reader)
          in
          let tt_arr = Array.of_list cf.tag_texts in
          let n_tt = Array.length tt_arr in
          let parse_all_tts () =
            let rec go i acc =
              if i >= n_tt then Ok (Array.of_list (List.rev acc))
              else
                let tt = tt_arr.(i) in
                let tt_text = Origin.text tt.source in
                match
                  Sinter_markdown_limits.Markdown_limits.check limits
                    (Lines.of_text tt_text)
                with
                | Error l ->
                    Error (Markdown_limit (Norm_state.of_markdown_limit l))
                | Ok checked ->
                    let links =
                      Sinter_inline_citations.Inline_citation.read_within_limits
                        binding checked
                    in
                    let md_bytes, b2b =
                      Markdown_file.prepare_md_bytes (Origin.indexed tt.source)
                    in
                    let doc = C.Doc.of_string ~locs:true md_bytes in
                    let code_spans =
                      Markdown_file.code_spans_of_doc ~byte_to_boundary:b2b
                        ~source:tt.source doc
                    in
                    let para_lines = para_lines_outside_quotes_of_doc doc in
                    let inputs = Tag_line.read binding tt_text in
                    go (i + 1)
                      ((doc, links, code_spans, para_lines, inputs) :: acc)
            in
            go 0 []
          in
          let* tt_parsed = parse_all_tts () in
          let tt_example_opener_lines =
            Array.init n_tt (fun i ->
                let _, _, _, para_lines, inputs = tt_parsed.(i) in
                List.fold_left
                  (fun s (inp : Tag_line.input) ->
                    match inp.result with
                    | Tag_line.Valid (Tag_line.Example _)
                      when Int_set.mem inp.first_line para_lines ->
                        Int_set.add inp.first_line s
                    | _ -> s)
                  Int_set.empty inputs)
          in
          let raw_decls_rev = ref [] in
          let decl_by_tt_line = Array.make n_tt Int_map.empty in
          let next_decl_idx = ref 0 in
          for tt_idx = 0 to n_tt - 1 do
            let tt = tt_arr.(tt_idx) in
            let _, _, _, _, inputs = tt_parsed.(tt_idx) in
            let ex_openers = tt_example_opener_lines.(tt_idx) in
            let line_count = Array.length tt.line_slices in
            let is_tag_line_arr = Array.make line_count false in
            let is_cont_arr = Array.make line_count false in
            let input_by_line = ref Int_map.empty in
            List.iter
              (fun (inp : Tag_line.input) ->
                input_by_line := Int_map.add inp.first_line inp !input_by_line;
                (match inp.result with
                | Tag_line.Not_a_tag_line -> ()
                | _ -> is_tag_line_arr.(inp.first_line - 1) <- true);
                for k = inp.first_line + 1 to inp.last_line do
                  is_cont_arr.(k - 1) <- true
                done)
              inputs;
            let text_decl_lines = ref Int_set.empty in
            let first_ex_after_decl = ref max_int in
            let seen_decl = ref false in
            List.iter
              (fun (inp : Tag_line.input) ->
                if
                  !seen_decl
                  && !first_ex_after_decl = max_int
                  && Int_set.mem inp.first_line ex_openers
                then first_ex_after_decl := inp.first_line
                else if !first_ex_after_decl = max_int then
                  match inp.result with
                  | Tag_line.Valid (Tag_line.Declaration { word; _ })
                    when Option.is_some (kind_word_of_decl_tag word) ->
                      seen_decl := true;
                      text_decl_lines :=
                        Int_set.add inp.first_line !text_decl_lines
                  | _ -> ())
              inputs;
            let blocks =
              let rec collect idx acc =
                if idx >= line_count then List.rev acc
                else if is_tag_line_arr.(idx) then
                  let rec grow_h cur has_decl =
                    if
                      cur < line_count
                      && (is_tag_line_arr.(cur) || is_cont_arr.(cur))
                      && not (has_decl && Int_set.mem (cur + 1) ex_openers)
                    then
                      grow_h (cur + 1)
                        (has_decl || Int_set.mem (cur + 1) !text_decl_lines)
                    else (cur - 1, has_decl)
                  in
                  let h_end, h_has_decl = grow_h idx false in
                  if h_has_decl then
                    let rec grow_p cur =
                      if cur >= line_count then line_count - 1
                      else if Int_set.mem (cur + 1) ex_openers then
                        line_count - 1
                      else if is_tag_line_arr.(cur) then cur - 1
                      else grow_p (cur + 1)
                    in
                    let b_end = grow_p (h_end + 1) in
                    collect (b_end + 1) ((idx + 1, b_end + 1) :: acc)
                  else collect (h_end + 1) acc
                else collect (idx + 1) acc
              in
              collect 0 []
            in
            List.iter
              (fun (b_start, b_end) ->
                let b_decls =
                  let rec collect l acc =
                    if l > b_end then List.rev acc
                    else
                      let acc =
                        if Int_set.mem l !text_decl_lines then
                          match Int_map.find_opt l !input_by_line with
                          | Some inp -> (l, inp) :: acc
                          | None -> acc
                        else acc
                      in
                      collect (l + 1) acc
                  in
                  collect b_start []
                in
                let bd_arr = Array.of_list b_decls in
                let n_bd = Array.length bd_arr in
                for k = 0 to n_bd - 1 do
                  let l_no, inp = bd_arr.(k) in
                  match inp.result with
                  | Tag_line.Valid
                      (Tag_line.Declaration
                         { word; slug; part_name; revision; _ }) -> (
                      match kind_word_of_decl_tag word with
                      | None -> ()
                      | Some kind -> (
                          let start_l = if k = 0 then b_start else l_no in
                          let end_l =
                            if k + 1 < n_bd then fst bd_arr.(k + 1) - 1
                            else b_end
                          in
                          let raw_fl_set =
                            let rec add_l cur s =
                              if cur > end_l then s
                              else
                                add_l (cur + 1)
                                  (Int_set.add tt.file_line_indices.(cur - 1) s)
                            in
                            add_l start_l Int_set.empty
                          in
                          let raw_extent =
                            trim_trailing_blank_lines indexed file_lines
                              (Int_set.elements raw_fl_set)
                          in
                          let scope =
                            match kind with
                            | Kind_word.Design -> Some raw_extent
                            | Kind_word.Spec ->
                                Some (Code_file.spec_scope cf tt)
                            | _ -> None
                          in
                          let tlt =
                            make_tag_line_text tt.source tt.line_slices
                              ~first_line:inp.first_line
                              ~last_line:inp.last_line
                          in
                          match tag_line_origin_span lines tlt with
                          | None -> ()
                          | Some sp ->
                              let idx = !next_decl_idx in
                              incr next_decl_idx;
                              let decl_fl = tt.file_line_indices.(l_no - 1) in
                              decl_by_tt_line.(tt_idx) <-
                                Int_map.add l_no idx decl_by_tt_line.(tt_idx);
                              raw_decls_rev :=
                                {
                                  decl_idx = idx;
                                  kind;
                                  slug;
                                  part_name;
                                  revision;
                                  span = sp;
                                  file_lines = [ decl_fl ];
                                  decl_file_line = decl_fl;
                                  raw_extent;
                                  scope;
                                  tt_index = tt_idx;
                                }
                                :: !raw_decls_rev))
                  | _ -> ()
                done)
              blocks
          done;
          let raw_decls = Array.of_list (List.rev !raw_decls_rev) in
          let tt_opener_fls =
            Array.init n_tt (fun i ->
                let tt = tt_arr.(i) in
                Int_set.fold
                  (fun l_no acc ->
                    Int_set.add tt.file_line_indices.(l_no - 1) acc)
                  tt_example_opener_lines.(i)
                  Int_set.empty)
          in
          let example_blocks_arr, all_example_lines =
            compute_example_blocks
              ~is_opener_for_decl:(fun i fl ->
                let d = raw_decls.(i) in
                Int_set.mem fl tt_opener_fls.(d.tt_index))
              raw_decls
          in
          let any_in_example fls =
            List.exists (fun fl -> Int_set.mem fl all_example_lines) fls
          in
          let declarations =
            Array.to_list
              (Array.mapi
                 (fun i d ->
                   {
                     index = d.decl_idx;
                     kind = d.kind;
                     slug = d.slug;
                     part_name = d.part_name;
                     revision = d.revision;
                     span = d.span;
                     file_lines = d.file_lines;
                     raw_extent = d.raw_extent;
                     scope = d.scope;
                     example_blocks = example_blocks_arr.(i);
                   })
                 raw_decls)
          in
          let citations_rev = ref [] in
          let inline_citations_rev = ref [] in
          let status_tags_rev = ref [] in
          let externs_rev = ref [] in
          let acks_rev = ref [] in
          let invalid_inputs_rev = ref [] in
          let findings_rev = ref [] in
          let site_seqs_rev = ref [] in
          for tt_idx = 0 to n_tt - 1 do
            let tt = tt_arr.(tt_idx) in
            let _, links, code_spans, _, inputs = tt_parsed.(tt_idx) in
            let seq_seeds_rev = ref [] in
            List.iter
              (fun (inp : Tag_line.input) ->
                let fls =
                  let s =
                    let rec add k acc =
                      if k > inp.last_line then acc
                      else
                        add (k + 1)
                          (Int_set.add tt.file_line_indices.(k - 1) acc)
                    in
                    add inp.first_line Int_set.empty
                  in
                  Int_set.elements s
                in
                let in_ex = any_in_example fls in
                let is_seed_input =
                  match inp.result with
                  | Tag_line.Valid (Tag_line.Citation _ | Tag_line.Ack _) ->
                      true
                  | Tag_line.Invalid w -> is_citation_word w || is_ack_word w
                  | _ -> false
                in
                if is_seed_input && fls <> [] then
                  seq_seeds_rev := fls :: !seq_seeds_rev;
                if not in_ex then
                  let tlt =
                    make_tag_line_text tt.source tt.line_slices
                      ~first_line:inp.first_line ~last_line:inp.last_line
                  in
                  match inp.result with
                  | Tag_line.Not_a_tag_line -> ()
                  | Tag_line.Other_tag_word word -> (
                      if
                        (not (String_set.mem word foreign_set))
                        && Edit_distance.is_near_sinter_tag_word word
                      then
                        match tag_line_origin_span lines tlt with
                        | Some sp ->
                            findings_rev :=
                              {
                                class_ = Typo_tag;
                                subject = position_subject path sp.at;
                                location = Origin.location_of_span path lines sp;
                                message =
                                  message_of_string
                                    ("Unknown tag word " ^ word
                                   ^ " resembles a Sinter tag word.");
                              }
                              :: !findings_rev
                        | None -> ())
                  | Tag_line.Invalid _ -> (
                      match tag_line_origin_span lines tlt with
                      | Some sp ->
                          invalid_inputs_rev :=
                            { span = sp } :: !invalid_inputs_rev
                      | None -> ())
                  | Tag_line.Valid tag -> (
                      let check_desc desc =
                        match
                          inline_desc_ignored_finding path lines code_spans tlt
                            desc
                        with
                        | Some f -> findings_rev := f :: !findings_rev
                        | None -> ()
                      in
                      match tag with
                      | Tag_line.Declaration { inline_description; _ } ->
                          check_desc inline_description
                      | Tag_line.Citation { word; entries; inline_description }
                        -> (
                          check_desc inline_description;
                          match tag_line_origin_span lines tlt with
                          | None -> ()
                          | Some sp ->
                              let entries =
                                citation_entries_with_spans lines file_lines tlt
                                  entries
                              in
                              citations_rev :=
                                { word; span = sp; file_lines = fls; entries }
                                :: !citations_rev)
                      | Tag_line.Status_tag { word; inline_description } -> (
                          check_desc inline_description;
                          match tag_line_origin_span lines tlt with
                          | None -> ()
                          | Some sp ->
                              status_tags_rev :=
                                { word; span = sp; file_lines = fls }
                                :: !status_tags_rev)
                      | Tag_line.Extern
                          { kind_word; part_name; inline_description } -> (
                          check_desc inline_description;
                          match tag_line_origin_span lines tlt with
                          | None -> ()
                          | Some sp ->
                              externs_rev :=
                                {
                                  kind_word;
                                  part_name;
                                  span = sp;
                                  file_lines = fls;
                                }
                                :: !externs_rev)
                      | Tag_line.Ack { slug; subject; hash_prefix } -> (
                          match
                            ( tag_line_origin_span lines tlt,
                              Sinter_findings.Class_slug.of_text
                                (text_of_valid_utf8 slug),
                              Sinter_findings.Subject.of_text
                                (text_of_valid_utf8 subject) )
                          with
                          | Some sp, Some fc, Ok subj ->
                              acks_rev :=
                                {
                                  finding_class = fc;
                                  subject = subj;
                                  hash_prefix = text_of_valid_utf8 hash_prefix;
                                  span = sp;
                                  file_lines = fls;
                                }
                                :: !acks_rev
                          | _ -> ())
                      | Tag_line.Example _ -> ()))
              inputs;
            let tt_valid_links, tt_invalid_links, tt_link_seeds =
              process_links lines file_lines tt.source links
            in
            List.iter
              (fun ic -> inline_citations_rev := ic :: !inline_citations_rev)
              tt_valid_links;
            List.iter
              (fun iv -> invalid_inputs_rev := iv :: !invalid_inputs_rev)
              tt_invalid_links;
            let all_seq_seeds = List.rev !seq_seeds_rev @ tt_link_seeds in
            if (not tt.is_test_comment) && all_seq_seeds <> [] then
              let seq_fls =
                Int_set.elements
                  (Array.fold_left
                     (fun s fl -> Int_set.add fl s)
                     Int_set.empty tt.file_line_indices)
              in
              site_seqs_rev :=
                {
                  file_lines = seq_fls;
                  text_lines = tt.text_lines;
                  seeds = all_seq_seeds;
                }
                :: !site_seqs_rev
          done;
          let site_seqs = List.rev !site_seqs_rev in
          let site_info =
            if site_seqs = [] then No_sites
            else Code_sites { sequences = site_seqs }
          in
          let norm_doc =
            if raw_decls = [||] then None
            else
              let decl_tt_set =
                Array.fold_left
                  (fun s d -> Int_set.add d.tt_index s)
                  Int_set.empty raw_decls
              in
              let code_tts =
                Int_set.fold
                  (fun tt_idx acc ->
                    let tt = tt_arr.(tt_idx) in
                    let doc, _, _, _, inputs = tt_parsed.(tt_idx) in
                    let first_start_boundary =
                      file_lines.(tt.file_line_indices.(0)).from
                    in
                    let raw_of k_1based =
                      slice_str (Origin.indexed tt.source)
                        tt.line_slices.(k_1based - 1)
                    in
                    let line_infos =
                      List.map
                        (fun (inp : Tag_line.input) ->
                          let first_fl =
                            tt.file_line_indices.(inp.first_line - 1)
                          in
                          let tlt_str =
                            Text.encode
                              (Origin.text
                                 (make_tag_line_text tt.source tt.line_slices
                                    ~first_line:inp.first_line
                                    ~last_line:inp.last_line))
                          in
                          let is_tag_line =
                            match inp.result with
                            | Tag_line.Not_a_tag_line -> false
                            | _ -> true
                          in
                          let is_ack =
                            match inp.result with
                            | Tag_line.Valid (Tag_line.Ack _)
                            | Tag_line.Invalid Tag_word.Ack ->
                                true
                            | _ -> false
                          in
                          let is_accepted_extern =
                            match inp.result with
                            | Tag_line.Valid (Tag_line.Extern _) -> true
                            | _ -> false
                          in
                          let is_accepted =
                            match inp.result with
                            | Tag_line.Valid _ -> true
                            | _ -> false
                          in
                          let inline_description =
                            match inp.result with
                            | Tag_line.Valid
                                ( Tag_line.Declaration
                                    { inline_description = d; _ }
                                | Tag_line.Citation
                                    { inline_description = d; _ }
                                | Tag_line.Status_tag
                                    { inline_description = d; _ } )
                              when d <> "" ->
                                Some d
                            | _ -> None
                          in
                          let decl_idx =
                            Int_map.find_opt inp.first_line
                              decl_by_tt_line.(tt_idx)
                          in
                          let raw_first = raw_of inp.first_line in
                          {
                            Norm_state.file_line = first_fl;
                            is_tag_line;
                            is_ack;
                            is_accepted_extern;
                            is_accepted;
                            declaration_index = decl_idx;
                            inline_description;
                            tag_line_text = tlt_str;
                            content_text = raw_first;
                            raw_line_text = raw_first;
                            task_marker = None;
                          })
                        inputs
                    in
                    {
                      Norm_state.first_start_boundary;
                      defs = C.Doc.defs doc;
                      lines = line_infos;
                    }
                    :: acc)
                  decl_tt_set []
              in
              let decl_norms =
                Array.mapi
                  (fun i d ->
                    let tt = tt_arr.(d.tt_index) in
                    let doc, _, _, _, _ = tt_parsed.(d.tt_index) in
                    let defs = C.Doc.defs doc in
                    let fl_to_raw =
                      let m = ref Int_map.empty in
                      Array.iteri
                        (fun k fl ->
                          let s =
                            slice_str (Origin.indexed tt.source)
                              tt.line_slices.(k)
                          in
                          if not (Int_map.mem fl !m) then
                            m := Int_map.add fl s !m)
                        tt.file_line_indices;
                      !m
                    in
                    let example_raw_lines =
                      List.map
                        (fun (ex : example_block) ->
                          let raw_lines =
                            List.map
                              (fun fl ->
                                Option.value ~default:""
                                  (Int_map.find_opt fl fl_to_raw))
                              ex.lines
                          in
                          (ex.index, raw_lines, defs))
                        example_blocks_arr.(i)
                    in
                    { Norm_state.example_raw_lines })
                  raw_decls
              in
              Some
                (Norm_state.make_code_doc ~limits ~binding ~tag_texts:code_tts
                   ~declarations:decl_norms)
          in
          let kept_file_lines =
            if declarations = [] && site_seqs = [] then [||] else file_lines
          in
          Ok
            {
              path;
              reader_index;
              file_kind = Code;
              is_readable = true;
              file_lines = kept_file_lines;
              declarations;
              tests = cf.tests;
              citations = List.rev !citations_rev;
              inline_citations = List.rev !inline_citations_rev;
              status_tags = List.rev !status_tags_rev;
              externs = List.rev !externs_rev;
              acks = List.rev !acks_rev;
              invalid_inputs = List.rev !invalid_inputs_rev;
              file_findings = List.rev !findings_rev;
              site_info;
              norm_doc;
            })

let extract ~limits ~binding ~readers ~path ~bytes =
  match File_readers.read_file_reader readers path with
  | None -> Ok None
  | Some (reader_index, File_readers.Markdown) ->
      Result.map Option.some
        (extract_markdown ~limits ~binding ~reader_index ~path ~bytes)
  | Some (reader_index, File_readers.Pack reader) ->
      Result.map Option.some
        (extract_code ~limits ~binding ~reader_index ~reader ~path ~bytes)

let path (e : t) = e.path
let reader_index (e : t) = e.reader_index
let file_kind (e : t) = e.file_kind
let is_readable (e : t) = e.is_readable
let file_lines (e : t) = e.file_lines
let declarations (e : t) = e.declarations
let tests (e : t) = e.tests
let citations (e : t) = e.citations
let inline_citations (e : t) = e.inline_citations
let status_tags (e : t) = e.status_tags
let externs (e : t) = e.externs
let acks (e : t) = e.acks
let invalid_inputs (e : t) = e.invalid_inputs
let file_findings (e : t) = e.file_findings
let site_info (e : t) = e.site_info
let norm_doc (e : t) = e.norm_doc
