(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text

type node = int

type entry = {
  depth : int;
  symbol : int;
  start : int;
  finish : int;
  slice : Text.slice option;
}

type t = {
  indexed : Text.Indexed.t;
  node_types : Text.t option array;
  nodes : entry array;
  after : int array;
  root_has_error : bool;
}

type error =
  | Wrong_length
  | Wrong_flags of int
  | Wrong_depth of int
  | Unknown_symbol of int

let line_feed = Result.to_option (Text.decode "\n")

let ends_with_line_feed bytes =
  let length = String.length bytes in
  length > 0 && bytes.[length - 1] = '\n'

let parse_text text =
  let bytes = Text.encode text in
  if ends_with_line_feed bytes then bytes else bytes ^ "\n"

let word record index =
  Int32.to_int (String.get_int32_le record (4 * index)) land 0xFFFF_FFFF

exception Wrong of error

(* @satisfies packs#parse-files@r1
   Decoding computes each node's clamped slice in constant time via
   [Text.Indexed.boundary_of_byte] while recording [None] for invalid byte
   spans and non-UTF-8 symbol names without rejecting the whole tree. *)
let decode ~node_types indexed record =
  let length = String.length record in
  if length < 24 || length <> 8 + (16 * word record 0) then Error Wrong_length
  else
    let count = word record 0 and flags = word record 1 in
    if flags > 1 then Error (Wrong_flags flags)
    else
      let text_bytes = Text.Indexed.byte_length indexed in
      let text_chars = Text.Indexed.length indexed in
      let body_from = (Text.Indexed.body indexed).from in
      let has_lf =
        Option.equal Text.equal
          (Text.Indexed.sub indexed
             { Text.from = text_chars - 1; to_ = text_chars })
          line_feed
      in
      let boundary_of_byte byte =
        if byte <= text_bytes then Text.Indexed.boundary_of_byte indexed byte
        else if (not has_lf) && byte = text_bytes + 1 then Some text_chars
        else None
      in
      let clamp b = max body_from (min b text_chars) in
      let entry index ~low ~high =
        let field k = word record (2 + (4 * index) + k) in
        let depth = field 0 in
        if depth < low || depth > high then raise (Wrong (Wrong_depth index));
        let symbol = field 1 in
        if symbol >= Array.length node_types then
          raise (Wrong (Unknown_symbol index));
        let start = field 2 and finish = field 3 in
        let slice =
          if start > finish then None
          else
            match (boundary_of_byte start, boundary_of_byte finish) with
            | Some s, Some e -> Some { Text.from = clamp s; to_ = clamp e }
            | _ -> None
        in
        { depth; symbol; start; finish; slice }
      in
      try
        let nodes = Array.make count (entry 0 ~low:0 ~high:0) in
        let after = Array.make count count in
        let open_nodes = Stack.create () in
        Stack.push 0 open_nodes;
        for index = 1 to count - 1 do
          nodes.(index) <- entry index ~low:1 ~high:(nodes.(index - 1).depth + 1);
          while nodes.(Stack.top open_nodes).depth >= nodes.(index).depth do
            let closed = Stack.pop open_nodes in
            after.(closed) <- index
          done;
          Stack.push index open_nodes
        done;
        Ok { indexed; node_types; nodes; after; root_has_error = flags = 1 }
      with Wrong error -> Error error

let indexed tree = tree.indexed
let text tree = Text.Indexed.text tree.indexed
let node_count tree = Array.length tree.nodes
let root _ = 0

let node tree index =
  if index >= 0 && index < node_count tree then Some index else None

let children tree n =
  let rec go child found =
    if child >= tree.after.(n) then List.rev found
    else go tree.after.(child) (child :: found)
  in
  go (n + 1) []

let node_type tree n = tree.node_types.(tree.nodes.(n).symbol)
let start_byte tree n = tree.nodes.(n).start
let end_byte tree n = tree.nodes.(n).finish
let slice tree n = tree.nodes.(n).slice

let encloses_slice ~node_order ~slice ~other_order ~other_slice =
  node_order < other_order
  && slice.Text.from <= other_slice.Text.from
  && slice.Text.to_ >= other_slice.Text.to_

let encloses tree a b =
  match (tree.nodes.(a).slice, tree.nodes.(b).slice) with
  | Some sa, Some sb ->
      encloses_slice ~node_order:a ~slice:sa ~other_order:b ~other_slice:sb
  | _ -> false

let root_has_error tree = tree.root_has_error
