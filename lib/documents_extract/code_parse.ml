(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module G = Sinter_grammars.File_parse
module Descriptor = Sinter_pack_descriptor.Descriptor

type comment_node = { node_order : int; slice : Text.slice; tagged : bool }
type definition_node = { node_order : int; slice : Text.slice }
type decoration_node = { node_order : int; slice : Text.slice }
type test_kind = Test_case | Test_suite
type name_piece = Text_piece of Text.t | Placeholder of Text.t
type own_name = name_piece list
type name_path = own_name list

let equal_name_piece a b =
  match (a, b) with
  | Text_piece x, Text_piece y -> Text.equal x y
  | Placeholder x, Placeholder y -> Text.equal x y
  | Text_piece _, Placeholder _ | Placeholder _, Text_piece _ -> false

let equal_own_name a b = List.equal equal_name_piece a b
let equal_name_path a b = List.equal equal_own_name a b

type test_node = {
  node_order : int;
  slice : Text.slice;
  kind : test_kind;
  name_path : name_path;
}

type nodes = {
  comments : comment_node list;
  definitions : definition_node list;
  decorations : decoration_node list;
  tests : test_node list;
}

type outcome = No_grammar | Parse_failure | Parsed of nodes

type comment_sigils = {
  line : string list;
  block : (string * string) list;
  inner : string list;
}

let comment_sigils_of_descriptor d =
  {
    line = Descriptor.line_sigils d;
    block = Descriptor.block_pairs d;
    inner = Descriptor.inner_sigils d;
  }

let of_grammar_piece = function
  | G.Text_piece t -> Text_piece t
  | G.Placeholder t -> Placeholder t

let of_grammar_kind = function
  | G.Test_case -> Test_case
  | G.Test_suite -> Test_suite

let of_grammar_nodes (n : G.nodes) =
  {
    comments =
      List.map
        (fun (c : G.comment_node) ->
          { node_order = c.node_order; slice = c.slice; tagged = c.tagged })
        n.comments;
    definitions =
      List.map
        (fun (d : G.definition_node) ->
          ({ node_order = d.node_order; slice = d.slice } : definition_node))
        n.definitions;
    decorations =
      List.map
        (fun (d : G.decoration_node) ->
          ({ node_order = d.node_order; slice = d.slice } : decoration_node))
        n.decorations;
    tests =
      List.map
        (fun (t : G.test_node) ->
          {
            node_order = t.node_order;
            slice = t.slice;
            kind = of_grammar_kind t.kind;
            name_path = List.map (List.map of_grammar_piece) t.name_path;
          })
        n.tests;
  }

type code_reader = {
  sigils : comment_sigils;
  foreign_tag_words : string list;
  parse :
    Sinter_paths.Path.t ->
    Text.Indexed.t ->
    (outcome, Sinter_packs.Pack.error) result;
}

let make_reader ~sigils ~foreign_tag_words ~parse =
  { sigils; foreign_tag_words; parse = (fun p i -> Ok (parse p i)) }

let of_pack ?limits ?pattern_depth ?pattern_steps ?pattern_memory pack =
  let desc = Sinter_packs.Pack.descriptor pack in
  let parse path indexed =
    match
      Sinter_packs.Pack.parse_file_indexed ?limits ?pattern_depth ?pattern_steps
        ?pattern_memory pack path indexed
    with
    | Error err -> Error err
    | Ok Sinter_packs.Pack.No_grammar -> Ok No_grammar
    | Ok Sinter_packs.Pack.Parse_failure -> Ok Parse_failure
    | Ok (Sinter_packs.Pack.Parsed n) -> Ok (Parsed (of_grammar_nodes n))
  in
  {
    sigils = comment_sigils_of_descriptor desc;
    foreign_tag_words = Descriptor.foreign_tag_words desc;
    parse;
  }

let sigils r = r.sigils
let foreign_tag_words r = r.foreign_tag_words
let parse r path indexed = r.parse path indexed
