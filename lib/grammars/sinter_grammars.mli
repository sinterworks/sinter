(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Sandboxed tree-sitter WebAssembly grammars, query validation, text
    predicates, and file-parse extraction for [packs#parsing@r1].

    This interface hides the underlying WebAssembly and RegExp runtime modules
    so higher layers interact only with [Sinter_grammars] types. *)

(** Resource limits for a WebAssembly grammar store. *)
module Limits : sig
  type t
  (** Resource limits for one WebAssembly grammar store: fuel units, memory
      bytes, and table elements. *)

  (** The kind of a store resource limit. *)
  type kind = Fuel | Memory | Table

  (** Why limit values are rejected. *)
  type error = Negative of kind

  val make : fuel:int -> memory:int -> table:int -> (t, error) result
  (** [make ~fuel ~memory ~table] is [Ok limits] when every bound is
      non-negative, and [Error (Negative k)] for the first negative bound in the
      order [fuel], [memory], [table]. *)

  val fuel : t -> int
  (** [fuel limits] is the fuel limit in units. *)

  val memory : t -> int
  (** [memory limits] is the memory limit in bytes. *)

  val table : t -> int
  (** [table limits] is the table limit in elements. *)

  val load_default : t
  (** Default limits for grammar validation: 10,000,000,000 fuel, 268,435,456
      bytes (256 MiB) memory, and 1,048,576 table elements. *)

  val query_default : byte_length:int -> t
  (** Default limits for query validation over [byte_length] bytes, clamped to
      [max_int].

      @raise Invalid_argument when [byte_length] is negative. *)

  val parse_default : byte_length:int -> t
  (** Default limits for parsing and query execution over [byte_length] total
      bytes, clamped to [max_int].

      @raise Invalid_argument when [byte_length] is negative. *)
end

(** Compiled tree-sitter 0.27.2 WebAssembly core runtime. *)
module Core : sig
  type t
  (** Compiled tree-sitter core module paired with its WebAssembly engine. Its
      guest shadow stack has a fixed size of 1 MiB (1,048,576 bytes); an
      overflow of that shadow stack surfaces as a WebAssembly trap. Safe for
      concurrent use across domains and threads. *)

  val default_stack : int
  (** [default_stack] is the default WebAssembly native stack size, 1,048,576
      bytes. *)

  val create : ?stack:int -> unit -> (t, string) result
  (** [create ?stack ()] creates a WebAssembly engine with native stack size
      [stack] (default {!default_stack}) and compiles the embedded [core.wasm]
      module.

      @raise Invalid_argument when [stack] is not positive. *)
end

(** WebAssembly [dylink.0] memory-information decoder. *)
module Dylink : sig
  type t = private {
    memory_size : int;  (** bytes of memory the module needs *)
    memory_alignment : int;  (** power-of-two memory alignment *)
    table_size : int;  (** table elements the module needs *)
    table_alignment : int;  (** power-of-two table alignment *)
  }
  (** Memory information from a [dylink.0] custom section. *)

  (** Why a byte sequence gave no memory information. *)
  type error =
    | Not_a_module  (** invalid WebAssembly binary header or section framing *)
    | No_section  (** no [dylink.0] custom section *)
    | Several_sections  (** more than one [dylink.0] custom section *)
    | Malformed_section  (** malformed subsection framing inside [dylink.0] *)
    | Other_subsection of int  (** unsupported subsection type *)
    | No_memory_subsection  (** missing subsection type 1 *)
    | Several_memory_subsections  (** multiple subsection type 1 entries *)
    | Malformed_memory_subsection  (** malformed memory-info subsection *)

  val read : string -> (t, error) result
  (** [read bytes] decodes the [dylink.0] memory information of [bytes]. *)
end

(** Parse trees of texts in parse-tree order. *)
module Parse_tree : sig
  type t
  (** A parse tree of a text paired with its byte-to-boundary index. *)

  type node = private int
  (** A 0-based parse-tree-order node handle. *)

  (** Why a binary tree record could not be decoded. *)
  type error =
    | Wrong_length  (** record byte length does not match its node count *)
    | Wrong_flags of int  (** flags word is neither 0 nor 1 *)
    | Wrong_depth of int  (** node depth violates pre-order tree structure *)
    | Unknown_symbol of int  (** symbol index is outside [node_types] *)

  val parse_text : Sinter_text.Text.t -> string
  (** [parse_text text] is the UTF-8 encoding of [text] with a trailing line
      feed appended if absent. *)

  val decode :
    node_types:Sinter_text.Text.t option array ->
    Sinter_text.Text.Indexed.t ->
    string ->
    (t, error) result
  (** [decode ~node_types indexed record] decodes a binary tree record in linear
      time using [indexed]. *)

  val indexed : t -> Sinter_text.Text.Indexed.t
  (** [indexed tree] is the indexed text of [tree]. *)

  val text : t -> Sinter_text.Text.t
  (** [text tree] is the text of [tree]. *)

  val node_count : t -> int
  (** [node_count tree] is the number of nodes in [tree], at least 1. *)

  val root : t -> node
  (** [root tree] is the root node of [tree]. *)

  val node : t -> int -> node option
  (** [node tree k] is the node at 0-based parse-tree-order index [k]. *)

  val children : t -> node -> node list
  (** [children tree n] is the direct children of [n] in child order. *)

  val node_type : t -> node -> Sinter_text.Text.t option
  (** [node_type tree n] is [Some text] when the symbol name is valid UTF-8. *)

  val start_byte : t -> node -> int
  (** [start_byte tree n] is the start byte offset of [n] in the parse text. *)

  val end_byte : t -> node -> int
  (** [end_byte tree n] is the end byte offset of [n] in the parse text. *)

  val slice : t -> node -> Sinter_text.Text.slice option
  (** [slice tree n] is [Some slice] when [n] has a valid clamped slice. *)

  val encloses : t -> node -> node -> bool
  (** [encloses tree a b] holds when [a] encloses [b] under
      [packs#enclosed-node@r1]. *)

  val root_has_error : t -> bool
  (** [root_has_error tree] holds when the root node has an error. *)
end

(** Validated usable grammars and parse-tree execution. *)
module Grammar : sig
  type t
  (** A validated usable tree-sitter grammar. Safe for concurrent use across
      domains and threads. *)

  (** Resource limits that can stop grammar validation, query validation, or
      file parsing. *)
  type limit_stop =
    | Wasm_fuel  (** WebAssembly fuel limit reached *)
    | Wasm_memory  (** WebAssembly memory limit reached *)
    | Wasm_table  (** WebAssembly table limit reached *)
    | Wasm_stack  (** WebAssembly call-stack limit reached *)
    | Text_too_long  (** parse text reaches 4,294,967,296 bytes *)
    | Query_too_long  (** query source reaches 4,294,967,296 bytes *)
    | Too_many_patterns  (** query pattern count exceeds 65,535 *)
    | Match_limit  (** tree-sitter query cursor exceeded its match limit *)
    | Pattern_depth  (** RegExp group nesting depth limit reached *)
    | Pattern_steps  (** RegExp execution step limit reached *)
    | Pattern_memory  (** RegExp memory limit reached *)

  (** Why a byte sequence is not a usable grammar. *)
  type invalid =
    | Not_a_module of string  (** invalid WebAssembly Core 2.0 module *)
    | No_memory_information of Dylink.error  (** unusable [dylink.0] section *)
    | Unsatisfiable_memory_information of string
        (** [dylink.0] alignment or size exceeds [wasm32] bounds *)
    | Import_not_given of { module_name : string; name : string }
        (** unsupported module import *)
    | No_language_export  (** missing [tree_sitter_<g>] function export *)
    | Wrong_start_export of string  (** start export has wrong signature *)
    | Trap of string  (** WebAssembly trap during loading *)
    | Abi_version of int  (** ABI version outside 13 to 15 *)
    | Not_parseable  (** language has no lexing function *)
    | Wrong_symbols of string  (** unreadable symbol-name table *)

  (** Outcome of {!decide} on failure. *)
  type decide_error =
    | Invalid of invalid  (** byte sequence is not a usable grammar *)
    | Stopped of limit_stop  (** validation stopped at a resource limit *)
    | Engine_fault of string  (** WebAssembly runtime error *)

  val decide :
    ?limits:Limits.t ->
    Core.t ->
    Sinter_pack_descriptor.Grammar_name.t ->
    string ->
    (t, decide_error) result
  (** [decide ?limits core name bytes] validates [bytes] as a usable grammar for
      [name] inside a fresh isolated store. *)

  val grammar_name : t -> Sinter_pack_descriptor.Grammar_name.t
  (** [grammar_name grammar] is the grammar name of [grammar]. *)

  val abi_version : t -> int
  (** [abi_version grammar] is the ABI version of [grammar] (13 to 15). *)

  val node_types : t -> Sinter_text.Text.t option array
  (** [node_types grammar] is a fresh copy of the symbol-name array. *)

  (** Why a parse gave no parse tree. *)
  type parse_failure =
    | Trap of string  (** WebAssembly trap during parsing *)
    | No_tree  (** tree-sitter produced no parse tree *)
    | Wrong_record of string  (** unreadable tree record *)

  (** Error outcome of {!parse} and {!parse_indexed}. *)
  type parse_error =
    | Parse_failed of parse_failure  (** text has no parse tree *)
    | Stopped of limit_stop  (** parsing stopped at a resource limit *)
    | Engine_fault of string  (** WebAssembly runtime error *)

  val too_long : int -> bool
  (** [too_long bytes] is [true] when [bytes >= 4,294,967,296]. *)

  val parse :
    ?limits:Limits.t ->
    t ->
    Sinter_text.Text.t ->
    (Parse_tree.t, parse_error) result
  (** [parse ?limits grammar text] parses [text] in a fresh isolated store. *)

  val parse_indexed :
    ?limits:Limits.t ->
    t ->
    Sinter_text.Text.Indexed.t ->
    (Parse_tree.t, parse_error) result
  (** [parse_indexed ?limits grammar indexed] parses [indexed] in a fresh
      isolated store. *)
end

(** Validated tree-sitter query files and text predicates. *)
module Query : sig
  (** The kind of a query file. *)
  type kind = Comment | Definition | Test

  (** Tree-sitter query compilation error categories. *)
  type ts_error_kind =
    | Syntax
    | Node_type
    | Field
    | Capture
    | Structure
    | Language

  (** Why a byte sequence is not a valid query file. *)
  type invalid =
    | Not_utf_8 of Sinter_text.Text.decode_error
    | Tree_sitter of { kind : ts_error_kind; byte_offset : int }
    | Trap of string
    | Unknown_predicate of string
    | Invalid_predicate_arguments of string
    | Invalid_pattern of { pattern : string; detail : string }
    | Disallowed_capture of string
    | Invalid_role_quantifier of { pattern_index : int }

  (** Decoded binary query-inspection record from [core.wasm]. *)
  type inspected =
    | Inspect_error of ts_error_kind * int
    | Inspect_too_many_patterns
    | Inspect_ok of {
        pattern_count : int;
        capture_names : string array;
        string_values : Sinter_text.Text.t array;
        quantifiers : string;
        raw_steps : (int * int) list array;
      }

  val decode_inspect : string -> inspected option
  (** [decode_inspect record] decodes a binary query-inspection record. *)

  (** Error outcome of {!compile}. *)
  type compile_error =
    | Invalid of invalid
    | Stopped of Grammar.limit_stop
    | Engine_fault of string

  type t
  (** A validated query file holding pre-compiled ECMA RegExp predicates. *)

  val compile :
    ?limits:Limits.t ->
    ?pattern_depth:int ->
    ?pattern_memory:int ->
    Grammar.t ->
    kind ->
    string ->
    (t, compile_error) result
  (** [compile ?limits ?pattern_depth ?pattern_memory grammar kind bytes]
      validates all five conditions of [packs#query-file@r1]. *)

  val kind : t -> kind
  (** [kind query] is the query file kind of [query]. *)

  val grammar_name : t -> Sinter_pack_descriptor.Grammar_name.t
  (** [grammar_name query] is the grammar name of [query]. *)

  val pattern_count : t -> int
  (** [pattern_count query] is the number of patterns in [query]. *)
end

(** File parsing and extraction of comment, definition, decoration, and test
    nodes. *)
module File_parse : sig
  type comment_node = {
    node_order : int;
    slice : Sinter_text.Text.slice;
    node_type : Sinter_text.Text.t;
    tagged : bool;
  }
  (** An extracted [packs#comment-node@r1]. *)

  type definition_node = {
    node_order : int;
    slice : Sinter_text.Text.slice;
    node_type : Sinter_text.Text.t;
  }
  (** An extracted [packs#definition-node@r1]. *)

  type decoration_node = {
    node_order : int;
    slice : Sinter_text.Text.slice;
    node_type : Sinter_text.Text.t;
  }
  (** An extracted [packs#decoration-node@r1]. *)

  (** Whether a test node is a single test case or a test suite. *)
  type test_kind = Test_case | Test_suite

  (** A piece of a test node's own name. *)
  type name_piece =
    | Text_piece of Sinter_text.Text.t
    | Placeholder of Sinter_text.Text.t

  type own_name = name_piece list
  (** The own name pieces of one test node in parse-tree order. *)

  type name_path = own_name list
  (** The full name path of a test node. *)

  val equal_name_piece : name_piece -> name_piece -> bool
  (** [equal_name_piece a b] checks equality of two name pieces. *)

  val equal_name_path : name_path -> name_path -> bool
  (** [equal_name_path a b] checks equality of two name paths. *)

  type test_node = {
    node_order : int;
    slice : Sinter_text.Text.slice;
    node_type : Sinter_text.Text.t;
    kind : test_kind;
    own_name : own_name;
    name_path : name_path;
    enclosing_suites : int list;
  }
  (** An extracted [packs#test-node@r1]. *)

  type nodes = {
    comments : comment_node list;
    definitions : definition_node list;
    decorations : decoration_node list;
    tests : test_node list;
  }
  (** Extracted nodes of a parsed file, each list strictly ordered by
      [node_order]. *)

  val encloses :
    node_order:int ->
    slice:Sinter_text.Text.slice ->
    other_order:int ->
    other_slice:Sinter_text.Text.slice ->
    bool
  (** [encloses ~node_order ~slice ~other_order ~other_slice] checks
      [packs#enclosed-node@r1]. *)

  (** Parse outcome for a selected grammar. *)
  type outcome = Parsed of nodes | Parse_failure

  (** Resource-limit stop or runtime fault during file parsing. *)
  type run_error = Stopped of Grammar.limit_stop | Engine_fault of string

  type queries
  (** Validated query bundle for one grammar. *)

  val make_queries :
    Grammar.t ->
    comment:Query.t ->
    ?definition:Query.t ->
    ?test:Query.t ->
    unit ->
    queries
  (** [make_queries grammar ~comment ?definition ?test ()] bundles validated
      queries for [grammar].

      @raise Invalid_argument on kind or grammar mismatch. *)

  val parse_indexed :
    ?limits:Limits.t ->
    ?pattern_steps:int ->
    ?pattern_memory:int ->
    Grammar.t ->
    queries ->
    Sinter_text.Text.Indexed.t ->
    (outcome, run_error) result
  (** [parse_indexed ?limits ?pattern_steps ?pattern_memory grammar queries
       indexed] parses [indexed] and runs all queries in one isolated store. *)

  type raw_match = { pattern_index : int; captures : (int * int) list }
  (** One raw match decoded from a [core.wasm] query-execution record. *)

  (** Decoded binary query-execution record from [core.wasm]. *)
  type exec_decoded =
    | Exec_error
    | Exec_match_limit
    | Exec_ok of raw_match list

  val decode_matches :
    string ->
    pattern_count:int ->
    capture_count:int ->
    node_count:int ->
    exec_decoded option
  (** [decode_matches record ~pattern_count ~capture_count ~node_count] decodes
      a binary query-execution record. *)

  val parse :
    ?limits:Limits.t ->
    ?pattern_steps:int ->
    ?pattern_memory:int ->
    Grammar.t ->
    queries ->
    Sinter_text.Text.t ->
    (outcome, run_error) result
  (** [parse ?limits ?pattern_steps ?pattern_memory grammar queries text]
      indexes [text] and runs {!parse_indexed}. *)
end
