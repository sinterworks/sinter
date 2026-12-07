(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Parse trees of texts in parse-tree order, as the terms [parse-tree],
    [parse-tree-order], [node-slice], and [enclosed-node] of the design
    [packs@r1] define them. *)

open Sinter_text

type t
(** A parse tree of a text, paired with that text's byte-to-boundary index. Two
    domains or threads can read one parse tree at the same time. *)

type node = private int
(** A node of a parse tree: its 0-based index in parse-tree order, from [0] for
    the root node. *)

(** Why a binary tree record from [core.wasm] could not be decoded. *)
type error =
  | Wrong_length
      (** the record is shorter than 24 bytes, or its length is not [8 + 16 * n]
          bytes for its node count [n], or [n] is 0 *)
  | Wrong_flags of int  (** the flags word is not 0 or 1 *)
  | Wrong_depth of int
      (** the node at this index has a depth that parse-tree order forbids *)
  | Unknown_symbol of int
      (** the node at this index refers to a symbol outside [node_types] *)

val parse_text : Text.t -> string
(** [parse_text text] is the UTF-8 encoding of the parse text of [text]: [text]
    when [text] ends with a line feed (U+000A), or [text] followed by a line
    feed otherwise. *)

val decode :
  node_types:Text.t option array ->
  Text.Indexed.t ->
  string ->
  (t, error) result
(** [decode ~node_types indexed record] decodes the binary pre-order tree record
    produced by [core.wasm] for [indexed]. Each node's symbol index maps into
    [node_types] (where [None] marks a symbol whose name is not valid UTF-8).
    Each node's start and end byte offsets map through [indexed] (handling an
    appended trailing line feed) and clamp to the body of the text; nodes whose
    byte offsets are inverted, out of range, or inside a multi-byte UTF-8
    character carry [None] for {!slice}. The function never raises, and its time
    is linear in the number of nodes with zero per-parse offset array
    allocation. *)

val indexed : t -> Text.Indexed.t
(** [indexed tree] is the indexed text of [tree]. *)

val text : t -> Text.t
(** [text tree] is the text of [tree]. *)

val node_count : t -> int
(** [node_count tree] is the number of nodes of [tree], at least 1. *)

val root : t -> node
(** [root tree] is the root node of [tree]. *)

val node : t -> int -> node option
(** [node tree k] is [Some n] for the node at 0-based parse-tree-order index
    [k], or [None] when [k] is negative or not below [node_count tree]. *)

val children : t -> node -> node list
(** [children tree n] is the direct children of [n], in child order.

    @raise Invalid_argument
      when the index of [n] is not below [node_count tree]. *)

val node_type : t -> node -> Text.t option
(** [node_type tree n] is [Some text] when the symbol name of [n] is valid
    UTF-8, and [None] otherwise.

    @raise Invalid_argument
      when the index of [n] is not below [node_count tree]. *)

val start_byte : t -> node -> int
(** [start_byte tree n] is the start byte offset of [n] in the parse text.

    @raise Invalid_argument
      when the index of [n] is not below [node_count tree]. *)

val end_byte : t -> node -> int
(** [end_byte tree n] is the end byte offset of [n] in the parse text.

    @raise Invalid_argument
      when the index of [n] is not below [node_count tree]. *)

val slice : t -> node -> Text.slice option
(** [slice tree n] is [Some slice] when [n] has a valid slice in the text of
    [tree], and [None] otherwise.

    @raise Invalid_argument
      when the index of [n] is not below [node_count tree]. *)

val encloses_slice :
  node_order:int ->
  slice:Text.slice ->
  other_order:int ->
  other_slice:Text.slice ->
  bool
(** [encloses_slice ~node_order ~slice ~other_order ~other_slice] is [true] when
    the first node encloses the second under [packs#enclosed-node@r1]. *)

val encloses : t -> node -> node -> bool
(** [encloses tree a b] is [true] when [a] encloses distinct node [b] under
    [packs#enclosed-node@r1]: [a] precedes [b] in parse-tree order, both nodes
    have valid slices, [a]'s slice starts at or before [b]'s start boundary, and
    [a]'s slice ends at or after [b]'s end boundary.

    @raise Invalid_argument
      when either node index is not below [node_count tree]. *)

val root_has_error : t -> bool
(** [root_has_error tree] is [true] when the root node of [tree] has an error:
    when it, or any node inside it including hidden nodes, is an [ERROR] or
    [MISSING] node. *)
