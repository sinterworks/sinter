(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(* @cites w3c/rec-xml-20081126 *)

type element = {
  name : string;
  attributes : (string * string) list;
  children : node list;
}

and node = Element of element | Text of string

type error =
  | Not_decodable
  | Not_a_character
  | Encoding_declaration
  | Document_type_declaration
  | Undeclared_entity
  | End_tag_mismatch
  | Duplicate_attribute
  | Syntax

type limit = Depth

type failure =
  | Invalid of { error : error; offset : int }
  | Limit_reached of { limit : limit; offset : int }

exception Stop of failure

module Names = Set.Make (String)

type frame = {
  frame_name : string;
  frame_attributes : (string * string) list;
  mutable rev_children : node list;
}

type state = {
  src : Source.t;
  length : int;
  mutable pos : int;
  mutable c : int;
  mutable next : int;
}

let eof =
  (-1
  [@mutaml.skip
    "Any int that is not a character marks the end of the text, and the reader \
     compares the end only with this value."])

let invalid error offset = Stop (Invalid { error; offset })
let syntax st = invalid Syntax st.pos

let after_line_feed st i =
  if i < st.length then
    let d = Source.decode st.src i in
    if d lsr 3 = 0xA then i + (d land 7) else i
  else i

let load st =
  if st.pos >= st.length then st.c <- eof
  else
    let d = Source.decode st.src st.pos in
    let cp = d lsr 3 in
    let next = st.pos + (d land 7) in
    if cp = 0xD then begin
      st.c <- 0xA;
      st.next <- after_line_feed st next
    end
    else begin
      st.c <- cp;
      st.next <- next
    end

let advance st =
  st.pos <- st.next;
  load st

let expect st cp = if st.c = cp then advance st else raise (syntax st)
let expect_ascii st s = String.iter (fun ch -> expect st (Char.code ch)) s

let skip_space st =
  let start = st.pos in
  while Chars.is_space st.c do
    advance st
  done;
  st.pos > start

let add_char buf c = Buffer.add_utf_8_uchar buf (Uchar.unsafe_of_int c)

let new_buffer () =
  Buffer.create
    (64
    [@mutaml.skip
      "The first size of a buffer changes nothing that the buffer holds: a \
       buffer grows as its contents need."])

let read_name st buf =
  if not (Chars.is_name_start st.c) then raise (syntax st);
  Buffer.clear buf;
  while Chars.is_name_char st.c do
    add_char buf st.c;
    advance st
  done;
  Buffer.contents buf

let is_digit c = c >= 0x30 && c <= 0x39

let is_hex_digit c =
  is_digit c || (c >= 0x61 && c <= 0x66) || (c >= 0x41 && c <= 0x46)

let digit_value c =
  if c >= 0x61 then c - 0x57 else if c >= 0x41 then c - 0x37 else c - 0x30

let accumulate value base digit =
  if
    value
    > (0x10FFFF
      [@mutaml.skip
        "A value above U+10FFFF stays above it whatever digits follow, so \
         every bound from U+10FFFF to max_int / 16 - 16 gives the same result."])
  then value
  else (value * base) + digit

let read_char_reference st start =
  let hex = st.c = 0x78 in
  if hex then advance st;
  let is_valid_digit = if hex then is_hex_digit else is_digit in
  let base = if hex then 16 else 10 in
  if not (is_valid_digit st.c) then raise (syntax st);
  let value = ref 0 in
  while is_valid_digit st.c do
    value := accumulate !value base (digit_value st.c);
    advance st
  done;
  expect st 0x3B;
  if not (Chars.is_char !value) then raise (invalid Not_a_character start);
  !value

let read_reference st name_buf out =
  let start = st.pos in
  advance st;
  if st.c = 0x23 then begin
    advance st;
    add_char out (read_char_reference st start)
  end
  else
    let name = read_name st name_buf in
    expect st 0x3B;
    add_char out
      (match name with
      | "lt" -> 0x3C
      | "gt" -> 0x3E
      | "amp" -> 0x26
      | "apos" -> 0x27
      | "quot" -> 0x22
      | _ -> raise (invalid Undeclared_entity start))

let read_quote st =
  let quote = st.c in
  if quote <> 0x22 && quote <> 0x27 then raise (syntax st);
  advance st;
  quote

let read_attribute_value st name_buf value_buf =
  let quote = read_quote st in
  Buffer.clear value_buf;
  while st.c <> quote do
    if st.c = eof || st.c = 0x3C then raise (syntax st)
    else if st.c = 0x26 then read_reference st name_buf value_buf
    else begin
      add_char value_buf (if st.c = 0x9 || st.c = 0xA then 0x20 else st.c);
      advance st
    end
  done;
  advance st;
  Buffer.contents value_buf

let read_eq st =
  ignore (skip_space st);
  expect st 0x3D;
  ignore (skip_space st)

let is_letter c = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)

let is_encoding_char c =
  is_letter c || is_digit c || c = 0x2E || c = 0x5F || c = 0x2D

let read_encoding st buf =
  let quote = read_quote st in
  let start = st.pos in
  if not (is_letter st.c) then raise (syntax st);
  Buffer.clear buf;
  while is_encoding_char st.c do
    add_char buf st.c;
    advance st
  done;
  expect st quote;
  let declared = String.lowercase_ascii (Buffer.contents buf) in
  let agrees =
    match st.src.Source.encoding with
    | Source.Utf_8 -> String.equal declared "utf-8"
    | Source.Utf_16_be | Source.Utf_16_le -> String.equal declared "utf-16"
  in
  if not agrees then raise (invalid Encoding_declaration start)

let read_xml_declaration st buf =
  if not (skip_space st) then raise (syntax st);
  expect_ascii st "version";
  read_eq st;
  let quote = read_quote st in
  expect_ascii st "1.";
  if not (is_digit st.c) then raise (syntax st);
  while is_digit st.c do
    advance st
  done;
  expect st quote;
  let spaced = ref (skip_space st) in
  if !spaced && st.c = 0x65 then begin
    expect_ascii st "encoding";
    read_eq st;
    read_encoding st buf;
    spaced := skip_space st
  end;
  if !spaced && st.c = 0x73 then begin
    expect_ascii st "standalone";
    read_eq st;
    let quote = read_quote st in
    expect_ascii st (if st.c = 0x79 then "yes" else "no");
    expect st quote;
    ignore (skip_space st)
  end;
  expect_ascii st "?>"

let read_processing_instruction st lt buf =
  let target = read_name st buf in
  if String.equal target "xml" && lt = st.src.Source.start then
    read_xml_declaration st buf
  else if String.equal (String.lowercase_ascii target) "xml" then
    raise (syntax st)
  else if st.c = 0x3F then begin
    advance st;
    expect st 0x3E
  end
  else begin
    if not (skip_space st) then raise (syntax st);
    let finished = ref false in
    while not !finished do
      if st.c = eof then raise (syntax st)
      else if st.c = 0x3F then begin
        advance st;
        if st.c = 0x3E then begin
          advance st;
          finished := true
        end
      end
      else advance st
    done
  end

let read_comment st =
  expect st 0x2D;
  let finished = ref false in
  while not !finished do
    if st.c = eof then raise (syntax st)
    else if st.c = 0x2D then begin
      advance st;
      if st.c = 0x2D then begin
        advance st;
        expect st 0x3E;
        finished := true
      end
    end
    else advance st
  done

let read_cdata st text =
  expect_ascii st "CDATA[";
  let brackets = ref 0 in
  let finished = ref false in
  while not !finished do
    if st.c = eof then raise (syntax st)
    else if st.c = 0x3E && !brackets >= 2 then begin
      Buffer.truncate text (Buffer.length text - 2);
      advance st;
      finished := true
    end
    else begin
      if st.c = 0x5D then incr brackets else brackets := 0;
      add_char text st.c;
      advance st
    end
  done

let parse ~max_depth src =
  let st =
    {
      src;
      length = String.length src.Source.bytes;
      pos = src.Source.start;
      c = eof;
      next = src.Source.start;
    }
  in
  load st;
  let name_buf = new_buffer () in
  let value_buf = new_buffer () in
  let text = new_buffer () in
  let stack = ref [] in
  let depth = ref 0 in
  let root = ref None in
  let brackets = ref 0 in
  let flush_text () =
    match !stack with
    | frame :: _ when Buffer.length text > 0 ->
        frame.rev_children <- Text (Buffer.contents text) :: frame.rev_children;
        Buffer.clear text
    | _ -> ()
  in
  let attach element =
    match !stack with
    | frame :: _ -> frame.rev_children <- Element element :: frame.rev_children
    | [] -> root := Some element
  in
  let read_start_tag lt =
    let name = read_name st name_buf in
    (match max_depth with
    | Some limit when !depth >= limit ->
        raise (Stop (Limit_reached { limit = Depth; offset = lt }))
    | Some _ | None -> ());
    let seen = ref Names.empty in
    let rev_attributes = ref [] in
    let finished = ref false in
    while not !finished do
      let spaced = skip_space st in
      if st.c = 0x3E then begin
        advance st;
        flush_text ();
        stack :=
          {
            frame_name = name;
            frame_attributes = List.rev !rev_attributes;
            rev_children = [];
          }
          :: !stack;
        incr depth;
        finished := true
      end
      else if st.c = 0x2F then begin
        advance st;
        expect st 0x3E;
        flush_text ();
        attach { name; attributes = List.rev !rev_attributes; children = [] };
        finished := true
      end
      else if spaced then begin
        let start = st.pos in
        let attribute_name = read_name st name_buf in
        if Names.mem attribute_name !seen then
          raise (invalid Duplicate_attribute start);
        seen := Names.add attribute_name !seen;
        read_eq st;
        let value = read_attribute_value st name_buf value_buf in
        rev_attributes := (attribute_name, value) :: !rev_attributes
      end
      else raise (syntax st)
    done
  in
  let read_end_tag lt frame rest =
    let name = read_name st name_buf in
    if not (String.equal name frame.frame_name) then
      raise (invalid End_tag_mismatch lt);
    ignore (skip_space st);
    expect st 0x3E;
    flush_text ();
    stack := rest;
    decr depth;
    attach
      {
        name = frame.frame_name;
        attributes = frame.frame_attributes;
        children = List.rev frame.rev_children;
      }
  in
  let read_markup_in_content lt frame rest =
    if st.c = 0x2F then begin
      advance st;
      read_end_tag lt frame rest
    end
    else if st.c = 0x21 then begin
      advance st;
      if st.c = 0x2D then begin
        advance st;
        read_comment st
      end
      else if st.c = 0x5B then begin
        advance st;
        read_cdata st text
      end
      else raise (syntax st)
    end
    else if st.c = 0x3F then begin
      advance st;
      read_processing_instruction st lt name_buf
    end
    else read_start_tag lt
  in
  let read_markup_outside lt =
    let in_prolog = Option.is_none !root in
    if st.c = 0x21 then begin
      advance st;
      if st.c = 0x2D then begin
        advance st;
        read_comment st
      end
      else if in_prolog then begin
        expect_ascii st "DOCTYPE";
        raise (invalid Document_type_declaration lt)
      end
      else raise (syntax st)
    end
    else if st.c = 0x3F then begin
      advance st;
      read_processing_instruction st lt name_buf
    end
    else if in_prolog then read_start_tag lt
    else raise (syntax st)
  in
  let rec run () =
    match !stack with
    | [] ->
        if st.c = eof then
          match !root with Some element -> element | None -> raise (syntax st)
        else if Chars.is_space st.c then begin
          advance st;
          run ()
        end
        else if st.c = 0x3C then begin
          let lt = st.pos in
          advance st;
          read_markup_outside lt;
          run ()
        end
        else raise (syntax st)
    | frame :: rest ->
        if st.c = eof then raise (syntax st)
        else if st.c = 0x3C then begin
          brackets := 0;
          let lt = st.pos in
          advance st;
          read_markup_in_content lt frame rest;
          run ()
        end
        else if st.c = 0x26 then begin
          brackets := 0;
          read_reference st name_buf text;
          run ()
        end
        else begin
          if st.c = 0x3E && !brackets >= 2 then raise (syntax st);
          if st.c = 0x5D then incr brackets else brackets := 0;
          add_char text st.c;
          advance st;
          run ()
        end
  in
  run ()

let read ?max_depth bytes =
  let src = Source.detect bytes in
  match Source.check src with
  | Some (Source.Not_decodable offset) ->
      Error (Invalid { error = Not_decodable; offset })
  | Some (Source.Not_a_character offset) ->
      Error (Invalid { error = Not_a_character; offset })
  | None -> (
      try Ok (parse ~max_depth src) with Stop failure -> Error failure)

let attribute name element = List.assoc_opt name element.attributes

let child_elements element =
  List.filter_map
    (function Element child -> Some child | Text _ -> None)
    element.children
