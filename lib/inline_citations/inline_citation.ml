(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_markdown_limits
module C = Cmarkit
module Inline = C.Inline

type link_result =
  | Not_an_inline_citation
  | Invalid
  | Valid of { target : Target.t; link_text : string }

type link = { slice : Text.slice; result : link_result }

let textloc meta = C.Meta.textloc meta
let first_byte meta = C.Textloc.first_byte (textloc meta)
let last_byte meta = C.Textloc.last_byte (textloc meta)

let slice_bytes md meta =
  String.sub md (first_byte meta) (last_byte meta - first_byte meta + 1)

(* @satisfies identifiers#give-link-results@r1
   The blank characters are the Unicode whitespace characters of CommonMark
   0.31.2 and U+200B, U+200C, U+200D, U+2060, and U+FEFF. *)
let is_blank = function
  | 0x09 | 0x0A | 0x0C | 0x0D | 0x20 | 0xA0 | 0x1680 | 0x2000 | 0x2001 | 0x2002
  | 0x2003 | 0x2004 | 0x2005 | 0x2006 | 0x2007 | 0x2008 | 0x2009 | 0x200A
  | 0x200B | 0x200C | 0x200D | 0x202F | 0x205F | 0x2060 | 0x3000 | 0xFEFF ->
      true
  | _ -> false

let all_blank s =
  let rec go i =
    i >= String.length s
    ||
    let d = String.get_utf_8_uchar s i in
    is_blank (Uchar.to_int (Uchar.utf_decode_uchar d))
    && go (i + Uchar.utf_decode_length d)
  in
  go 0

(* @satisfies identifiers#give-link-results@r1
   An inline citation is invalid when the plain string content of its link
   text holds no character other than blank characters; raw HTML gives no
   characters to that content, and an autolink gives its text. *)
let rec blank (inline : Inline.t) =
  match inline with
  | Inline.Text (text, _) -> all_blank text
  | Inline.Code_span (span, _) -> all_blank (Inline.Code_span.code span)
  | Inline.Emphasis (e, _) | Inline.Strong_emphasis (e, _) ->
      blank (Inline.Emphasis.inline e)
  | Inline.Link (l, _) | Inline.Image (l, _) -> blank (Inline.Link.text l)
  | Inline.Autolink _ -> false
  | Inline.Inlines (inlines, _) -> List.for_all blank inlines
  | _ -> true

let tight_starts acc lines =
  List.fold_left (fun acc (_, (_, meta)) -> first_byte meta :: acc) acc lines

(* @satisfies identifiers#give-link-results@r1
   The raw content that gives the link text starts a line at each line start
   of the paragraph or the heading that holds the link. *)
let rec starts acc (inline : Inline.t) =
  match inline with
  | Inline.Break (_, meta) -> (last_byte meta + 1) :: acc
  | Inline.Code_span (span, _) ->
      tight_starts acc (Inline.Code_span.code_layout span)
  | Inline.Raw_html (lines, _) -> tight_starts acc lines
  | Inline.Emphasis (e, _) | Inline.Strong_emphasis (e, _) ->
      starts acc (Inline.Emphasis.inline e)
  | Inline.Link (l, _) | Inline.Image (l, _) ->
      let acc =
        match Inline.Link.reference l with
        | `Inline (definition, _) ->
            let acc =
              match C.Link_definition.dest definition with
              | Some (_, dest) -> first_byte dest :: acc
              | None -> acc
            in
            tight_starts acc
              (Option.value ~default:[] (C.Link_definition.title definition))
        | `Ref _ -> acc
      in
      starts acc (Inline.Link.text l)
  | Inline.Inlines (inlines, _) -> List.fold_left starts acc inlines
  | _ -> acc

(* @satisfies identifiers#give-link-results@r1
   The link text is the text of the raw content, with each line without the
   markers of block quotes and list items and without the spaces and tabs at
   its start, and with a line feed between two lines. *)
let raw_content md line_starts first stop =
  let next_start q =
    let rec search low high =
      if low >= high then low
      else
        let middle = (low + high) / 2 in
        if
          (line_starts.(middle) >= q)
          [@mutaml.skip
            "no line of a paragraph or a heading starts right after a line \
             ending with a space, a tab, or a >, so a line start at that byte \
             is also the end of the prefix"]
        then search low middle
        else search (middle + 1) high
    in
    let k = search 0 (Array.length line_starts) in
    if k < Array.length line_starts then Some line_starts.(k) else None
  in
  let rec prefix j =
    if j < stop then
      match md.[j] with ' ' | '\t' | '>' -> prefix (j + 1) | _ -> j
    else j
  in
  let rec segments a i acc =
    if i >= stop then List.rev (String.sub md a (i - a) :: acc)
    else
      match md.[i] with
      | '\r' | '\n' ->
          let q =
            if md.[i] = '\r' && i + 1 < stop && md.[i + 1] = '\n' then i + 2
            else i + 1
          in
          let p = prefix q in
          let next = match next_start q with Some c -> min p c | None -> p in
          segments next next (String.sub md a (i - a) :: acc)
      | _ -> segments a (i + 1) acc
  in
  String.concat "\n" (segments first first [])

(* @satisfies identifiers#give-link-results@r1
   A link whose destination does not start with `sinter:` is not an inline
   citation; an inline citation is valid only when its destination matches
   `inline-destination` under the binding and its link text is not blank. *)
let citation binding destination link_text ~blank =
  let prefix = "sinter:" in
  if not (String.starts_with ~prefix destination) then Not_an_inline_citation
  else
    let target =
      String.sub destination (String.length prefix)
        (String.length destination - String.length prefix)
    in
    match Inline_target.read binding target with
    | Some target when not blank -> Valid { target; link_text }
    | _ -> Invalid

let boundary_of_byte indexed offset =
  match Text.Indexed.boundary_of_byte indexed offset with
  | Some b -> b
  | None -> invalid_arg "Inline_citation: byte offset is not a UTF-8 boundary"

(* @satisfies identifiers#give-link-results@r1
   The links and the images are those of the markdown document of the text:
   the text of its body, with no U+FEFF at its start and each U+0000 replaced
   by U+FFFD. *)
let read_within_limits binding checked =
  let text = Lines.text (Markdown_limits.lines checked) in
  let indexed = Text.Indexed.of_text text in
  let has_bom = Text.has_byte_order_mark text in
  let body_from = if has_bom then 1 else 0 in
  let body_byte_offset = if has_bom then 3 else 0 in
  let encoded = Text.encode text in
  let body_bytes =
    if has_bom then String.sub encoded 3 (String.length encoded - 3)
    else encoded
  in
  let md, slice_of_meta =
    if not (Text.Indexed.has_nul indexed) then
      let slice_of_meta meta =
        {
          Text.from =
            boundary_of_byte indexed (body_byte_offset + first_byte meta);
          to_ = boundary_of_byte indexed (body_byte_offset + last_byte meta + 1);
        }
      in
      (body_bytes, slice_of_meta)
    else
      let md =
        String.concat "\xEF\xBF\xBD" (String.split_on_char '\000' body_bytes)
      in
      let md_indexed =
        match Text.decode md with
        | Ok md_text -> Text.Indexed.of_text md_text
        | Error _ ->
            invalid_arg
              "Inline_citation: invalid UTF-8 after U+0000 replacement"
      in
      let slice_of_meta meta =
        {
          Text.from = body_from + boundary_of_byte md_indexed (first_byte meta);
          to_ = body_from + boundary_of_byte md_indexed (last_byte meta + 1);
        }
      in
      (md, slice_of_meta)
  in
  let doc = C.Doc.of_string ~strict:true ~locs:true md in
  let link_text line_starts l meta =
    let closer =
      match Inline.Link.text l with
      | Inline.Inlines (_, text) -> last_byte text
      | text -> last_byte (Inline.meta text) + 1
    in
    raw_content md line_starts (first_byte meta + 1) closer
  in
  let destination l =
    match Inline.Link.reference_definition (C.Doc.defs doc) l with
    | Some (C.Link_definition.Def (definition, _)) -> (
        match C.Link_definition.dest definition with
        | Some (d, _) -> d
        | None -> "")
    | _ -> ""
  in
  let rec visit line_starts acc (inline : Inline.t) =
    match inline with
    | Inline.Link (l, meta) ->
        let result =
          citation binding (destination l)
            (link_text line_starts l meta)
            ~blank:(blank (Inline.Link.text l))
        in
        visit line_starts
          ({ slice = slice_of_meta meta; result } :: acc)
          (Inline.Link.text l)
    | Inline.Image (l, meta) ->
        visit line_starts
          ({ slice = slice_of_meta meta; result = Not_an_inline_citation }
          :: acc)
          (Inline.Link.text l)
    | Inline.Autolink (a, meta) ->
        let raw = slice_bytes md (snd (Inline.Autolink.link a)) in
        {
          slice = slice_of_meta meta;
          result = citation binding raw raw ~blank:false;
        }
        :: acc
    | Inline.Emphasis (e, _) | Inline.Strong_emphasis (e, _) ->
        visit line_starts acc (Inline.Emphasis.inline e)
    | Inline.Inlines (inlines, _) ->
        List.fold_left (visit line_starts) acc inlines
    | _ -> acc
  in
  let root acc inline =
    let line_starts = Array.of_list (starts [] inline) in
    Array.sort compare line_starts;
    visit line_starts acc inline
  in
  let rec blocks acc (block : C.Block.t) =
    match block with
    | C.Block.Blocks (bs, _) -> List.fold_left blocks acc bs
    | C.Block.Block_quote (q, _) -> blocks acc (C.Block.Block_quote.block q)
    | C.Block.List (l, _) ->
        List.fold_left
          (fun acc (item, _) -> blocks acc (C.Block.List_item.block item))
          acc (C.Block.List'.items l)
    | C.Block.Paragraph (p, _) -> root acc (C.Block.Paragraph.inline p)
    | C.Block.Heading (h, _) -> root acc (C.Block.Heading.inline h)
    | _ -> acc
  in
  List.rev (blocks [] (C.Doc.block doc))

(* @satisfies conformance#end-runs-at-limits@r1
   Enforce Markdown_limits.check before invoking cmarkit so hostile inputs
   stop with the exceeded limit without entering the Markdown parser. *)
let read ~limits binding text =
  match Markdown_limits.check limits (Lines.of_text text) with
  | Error limit -> Error limit
  | Ok checked -> Ok (read_within_limits binding checked)
