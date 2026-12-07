(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Code-file parse nodes, comment sigils, and pluggable code readers for the
    specification [code-files] of the design [documents@r1]. Supports both
    production {!Sinter_packs.Pack.t} readers and pure parse-injection readers
    for tests. *)

type comment_node = {
  node_order : int;
  slice : Sinter_text.Text.slice;
  tagged : bool;
}
(** A [packs#comment-node@r1] in [packs#parse-tree-order@r1]. *)

type definition_node = { node_order : int; slice : Sinter_text.Text.slice }
(** A [packs#definition-node@r1] in [packs#parse-tree-order@r1]. *)

type decoration_node = { node_order : int; slice : Sinter_text.Text.slice }
(** A [packs#decoration-node@r1] in [packs#parse-tree-order@r1]. *)

(** Whether a test node is a test case or a test suite ([packs#test-node@r1]).
*)
type test_kind = Test_case | Test_suite

(** One piece of a test node's own name ([packs#test-name@r1]). *)
type name_piece =
  | Text_piece of Sinter_text.Text.t  (** literal text from the source file *)
  | Placeholder of Sinter_text.Text.t  (** runner-interpolated placeholder *)

type own_name = name_piece list
(** The own-name pieces of one test node in parse-tree order. *)

type name_path = own_name list
(** The full name path of a test node: enclosing suite own names in parse-tree
    order followed by the test node's own name. *)

val equal_name_piece : name_piece -> name_piece -> bool
(** [equal_name_piece a b] is [true] when [a] and [b] have the same piece kind
    and equal texts, and [false] otherwise. *)

val equal_name_path : name_path -> name_path -> bool
(** [equal_name_path a b] is [true] when [a] and [b] are equal under
    [packs#test-name@r1], and [false] otherwise. *)

type test_node = {
  node_order : int;
  slice : Sinter_text.Text.slice;
  kind : test_kind;
  name_path : name_path;
}
(** A [packs#test-node@r1] in [packs#parse-tree-order@r1]. *)

type nodes = {
  comments : comment_node list;
  definitions : definition_node list;
  decorations : decoration_node list;
  tests : test_node list;
}
(** All extracted parse nodes of one code file. {!of_grammar_nodes} returns each
    list in strictly increasing [node_order]; callers of {!make_reader} supply
    distinct [node_order] values reflecting parse-tree order and valid body
    slices, and extraction sorts each list by [node_order]. *)

(** Parse outcome of one code file ([packs#parse-result@r1]). *)
type outcome = No_grammar | Parse_failure | Parsed of nodes

type comment_sigils = {
  line : string list;
  block : (string * string) list;
  inner : string list;
}
(** Comment sigils of a pack descriptor ([packs#comment-sigil@r1]). *)

val comment_sigils_of_descriptor :
  Sinter_pack_descriptor.Descriptor.t -> comment_sigils
(** [comment_sigils_of_descriptor d] extracts the line sigils, block pairs, and
    inner sigils of [d] in descriptor order. *)

val of_grammar_nodes : Sinter_grammars.File_parse.nodes -> nodes
(** [of_grammar_nodes n] converts {!Sinter_grammars.File_parse.nodes} to
    {!nodes} in linear time. *)

type code_reader
(** A code-file reader pairing comment sigils, foreign tag words (each starting
    with [@]), and a per-file parser. *)

val make_reader :
  sigils:comment_sigils ->
  foreign_tag_words:string list ->
  parse:(Sinter_paths.Path.t -> Sinter_text.Text.Indexed.t -> outcome) ->
  code_reader
(** [make_reader ~sigils ~foreign_tag_words ~parse] creates a pure code reader
    for tests and vector runners. *)

val of_pack :
  ?limits:Sinter_grammars.Limits.t ->
  ?pattern_depth:int ->
  ?pattern_steps:int ->
  ?pattern_memory:int ->
  Sinter_packs.Pack.t ->
  code_reader
(** [of_pack ?limits ?pattern_depth ?pattern_steps ?pattern_memory pack] wraps a
    validated {!Sinter_packs.Pack.t} as a code reader. Fatal pack errors surface
    through {!File_extraction.error}. *)

val sigils : code_reader -> comment_sigils
(** [sigils reader] is the comment sigils of [reader]. *)

val foreign_tag_words : code_reader -> string list
(** [foreign_tag_words reader] is the foreign tag words of [reader], each
    starting with [@]. *)

val parse :
  code_reader ->
  Sinter_paths.Path.t ->
  Sinter_text.Text.Indexed.t ->
  (outcome, Sinter_packs.Pack.error) result
(** [parse reader path indexed] parses [indexed] at [path] with [reader]. *)
