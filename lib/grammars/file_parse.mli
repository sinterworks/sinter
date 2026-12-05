(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** File parsing and extraction of comment, definition, decoration, and test
    nodes, as the terms [joined-match], [comment-node], [definition-node],
    [decoration-node], [enclosed-node], [test-node], [test-name],
    [parse-result], and [file-parse] of the design [packs@r1] define them. *)

open Sinter_text

type comment_node = {
  node_order : int;
      (** 0-based index of the node in [packs#parse-tree-order@r1] *)
  slice : Text.slice;  (** validated [packs#node-slice@r1] in the file text *)
  node_type : Text.t;  (** valid UTF-8 symbol name of the node *)
  tagged : bool;
      (** [true] when the node has a kept [comment] match and no kept [untagged]
          match *)
}
(** An extracted [packs#comment-node@r1]. *)

type definition_node = {
  node_order : int;
      (** 0-based index of the node in [packs#parse-tree-order@r1] *)
  slice : Text.slice;  (** validated [packs#node-slice@r1] in the file text *)
  node_type : Text.t;  (** valid UTF-8 symbol name of the node *)
}
(** An extracted [packs#definition-node@r1]. *)

type decoration_node = {
  node_order : int;
      (** 0-based index of the node in [packs#parse-tree-order@r1] *)
  slice : Text.slice;  (** validated [packs#node-slice@r1] in the file text *)
  node_type : Text.t;  (** valid UTF-8 symbol name of the node *)
}
(** An extracted [packs#decoration-node@r1]. *)

(** Whether a test node is a single test case or a test suite. *)
type test_kind =
  | Test_case  (** ["test case"] *)
  | Test_suite  (** ["test suite"] *)

(** A piece of a test node's own name ([packs#test-name@r1]). *)
type name_piece =
  | Text_piece of Text.t  (** literal text from the file *)
  | Placeholder of Text.t  (** runner-interpolated placeholder text *)

type own_name = name_piece list
(** The own name of one test node, in parse-tree order. *)

type name_path = own_name list
(** The name path of a test node: enclosing suite own names in parse-tree order,
    followed by the test node's own name. *)

val equal_name_piece : name_piece -> name_piece -> bool
(** [equal_name_piece a b] is [true] when [a] and [b] have the same piece kind
    and equal text, and [false] otherwise. *)

val equal_name_path : name_path -> name_path -> bool
(** [equal_name_path a b] is [true] when [a] and [b] are equal under
    [packs#test-name@r1], and [false] otherwise. *)

type test_node = {
  node_order : int;
      (** 0-based index of the node in [packs#parse-tree-order@r1] *)
  slice : Text.slice;  (** validated [packs#node-slice@r1] in the file text *)
  node_type : Text.t;  (** valid UTF-8 symbol name of the node *)
  kind : test_kind;  (** test case or test suite *)
  own_name : own_name;  (** own name pieces of this test node *)
  name_path : name_path;  (** full name path including enclosing test suites *)
  enclosing_suites : int list;
      (** 0-based indices into [nodes.tests] of the test suites that enclose
          this test node, in [packs#parse-tree-order@r1] *)
}
(** An extracted [packs#test-node@r1]. *)

type nodes = {
  comments : comment_node list;  (** comment nodes in parse-tree order *)
  definitions : definition_node list;
      (** definition nodes in parse-tree order *)
  decorations : decoration_node list;
      (** decoration nodes in parse-tree order *)
  tests : test_node list;  (** test nodes in parse-tree order *)
}
(** All extracted nodes of a parsed file. Each list holds each node once in
    strictly increasing [node_order]. *)

val encloses :
  node_order:int ->
  slice:Text.slice ->
  other_order:int ->
  other_slice:Text.slice ->
  bool
(** [encloses ~node_order ~slice ~other_order ~other_slice] is [true] when the
    first node encloses the second under [packs#enclosed-node@r1]:
    [node_order < other_order && slice.from <= other_slice.from && slice.to_ >=
     other_slice.to_]. *)

(** Result of parsing a file text with a selected grammar and query bundle. *)
type outcome =
  | Parsed of nodes  (** ["parsed"] with extracted nodes *)
  | Parse_failure  (** ["parse failure"] with no nodes *)

(** Fatal stop or runtime fault during file parsing. *)
type run_error =
  | Stopped of Grammar.limit_stop  (** stopped at a resource limit *)
  | Engine_fault of string  (** the WebAssembly runtime reported an error *)

type queries
(** Validated query bundle for one grammar: a required [Comment] query, an
    optional [Definition] query, and an optional [Test] query. *)

val make_queries :
  Grammar.t ->
  comment:Query.t ->
  ?definition:Query.t ->
  ?test:Query.t ->
  unit ->
  queries
(** [make_queries grammar ~comment ?definition ?test ()] bundles validated
    queries for [grammar].

    @raise Invalid_argument
      when any query does not match its required {!Query.kind} or was compiled
      for a different grammar than [grammar]. *)

val parse_indexed :
  ?limits:Limits.t ->
  ?pattern_steps:int ->
  ?pattern_memory:int ->
  Grammar.t ->
  queries ->
  Text.Indexed.t ->
  (outcome, run_error) result
(** [parse_indexed ?limits ?pattern_steps ?pattern_memory grammar queries
     indexed] parses [indexed] and executes all queries of [queries] in one
    isolated WebAssembly store of [grammar], returning [Ok Parse_failure] on
    parse failure, [Ok (Parsed nodes)] on success, and [Error (Stopped _)] on
    any WebAssembly or RegExp resource limit. *)

type raw_match = {
  pattern_index : int;  (** 0-based index of the matching query pattern *)
  captures : (int * int) list;
      (** pairs of [(capture_id, node_order)] captured by this match *)
}
(** One raw match decoded from a [core.wasm] query-execution record. *)

(** Decoded binary query-execution record produced by [core.wasm]. *)
type exec_decoded =
  | Exec_error  (** tree-sitter failed to compile the query in the instance *)
  | Exec_match_limit  (** tree-sitter query cursor exceeded its match limit *)
  | Exec_ok of raw_match list  (** decoded raw matches *)

val decode_matches :
  string ->
  pattern_count:int ->
  capture_count:int ->
  node_count:int ->
  exec_decoded option
(** [decode_matches record ~pattern_count ~capture_count ~node_count] decodes a
    binary query-execution record from [core.wasm], returning [None] when the
    record is malformed or holds an out-of-bounds pattern, capture, or node
    index. *)

val parse :
  ?limits:Limits.t ->
  ?pattern_steps:int ->
  ?pattern_memory:int ->
  Grammar.t ->
  queries ->
  Text.t ->
  (outcome, run_error) result
(** [parse ?limits ?pattern_steps ?pattern_memory grammar queries text] is
    [parse_indexed ?limits ?pattern_steps ?pattern_memory grammar queries
     (Text.Indexed.of_text text)]. *)
