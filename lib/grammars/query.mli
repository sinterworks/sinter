(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Validated tree-sitter query files and text-predicate evaluation, as the
    terms [query-language], [text-predicate], and [query-file] of the design
    [packs@r1] define them. *)

open Sinter_text

(** The kind of a query file. *)
type kind =
  | Comment  (** [queries/<g>/tags.scm] with roles [comment] and [untagged] *)
  | Definition
      (** [queries/<g>/definitions.scm] with roles [definition] and [decoration]
      *)
  | Test  (** [queries/<g>/tests.scm] with roles [case] and [suite] *)

(** The tree-sitter query compilation error categories. *)
type ts_error_kind =
  | Syntax  (** syntax error in query S-expression *)
  | Node_type  (** unknown node type for the grammar *)
  | Field  (** unknown field name for the grammar *)
  | Capture  (** undefined capture name in a predicate *)
  | Structure  (** structurally impossible pattern for the grammar *)
  | Language  (** incompatible language ABI *)

(** Why a byte sequence is not a valid query file. *)
type invalid =
  | Not_utf_8 of Text.decode_error  (** the byte sequence is not valid UTF-8 *)
  | Tree_sitter of { kind : ts_error_kind; byte_offset : int }
      (** tree-sitter rejected the query for the grammar's language *)
  | Trap of string
      (** WebAssembly execution trapped while inspecting the query *)
  | Unknown_predicate of string
      (** a pattern contains a predicate or directive outside the ten text
          predicates *)
  | Invalid_predicate_arguments of string
      (** a text predicate has invalid argument count or argument kinds *)
  | Invalid_pattern of { pattern : string; detail : string }
      (** a regex argument is not a valid ECMA-262 2025 [u]-flag pattern *)
  | Disallowed_capture of string
      (** a non-private capture name is not permitted for this query kind *)
  | Invalid_role_quantifier of { pattern_index : int }
      (** a pattern does not capture exactly one role with quantifier [one] and
          the other role with quantifier [zero] *)

(** Error outcome of {!compile}. *)
type compile_error =
  | Invalid of invalid  (** the byte sequence is not a valid query file *)
  | Stopped of Grammar.limit_stop
      (** compilation stopped at a resource limit *)
  | Engine_fault of string  (** the WebAssembly runtime reported an error *)

type t
(** A validated query file of a specific {!kind} for a specific {!Grammar.t},
    holding the source bytes, capture roles, and compiled ECMA RegExp
    predicates. Two domains or threads can use one value at the same time. *)

val compile :
  ?limits:Limits.t ->
  ?pattern_depth:int ->
  ?pattern_memory:int ->
  Grammar.t ->
  kind ->
  string ->
  (t, compile_error) result
(** [compile ?limits ?pattern_depth ?pattern_memory grammar kind bytes] checks
    all five conditions of [packs#query-file@r1] in a fresh isolated WebAssembly
    store of [grammar] and compiles all regex predicates once.

    @raise Invalid_argument
      when [pattern_depth] or [pattern_memory] breaks the bounds of
      {!Sinter_ecma_pattern.Pattern.compile}. *)

val kind : t -> kind
(** [kind query] is the query file kind of [query]. *)

val grammar_name : t -> Sinter_pack_descriptor.Grammar_name.t
(** [grammar_name query] is the grammar name for which [query] was compiled. *)

val pattern_count : t -> int
(** [pattern_count query] is the number of patterns in [query]. *)

(** Role names of the three query kinds. *)
type role =
  | Role_comment  (** [comment] *)
  | Role_untagged  (** [untagged] *)
  | Role_definition  (** [definition] *)
  | Role_decoration  (** [decoration] *)
  | Role_case  (** [case] *)
  | Role_suite  (** [suite] *)

(** Classification of a capture ID within a validated query. *)
type capture_kind =
  | Private  (** capture starting with [_] *)
  | Role of role  (** one of the two role captures of the query kind *)
  | Test_name  (** [@name] in a [Test] query *)
  | Test_placeholder  (** [@placeholder] in a [Test] query *)
  | Ignored  (** permitted capture ignored during extraction *)

val source : t -> string
(** [source query] is the validated UTF-8 query source bytes. *)

val capture_count : t -> int
(** [capture_count query] is the number of distinct captures in [query]. *)

val capture_kind : t -> int -> capture_kind
(** [capture_kind query id] is the classification of capture [id]. *)

val pattern_role : t -> int -> role * int
(** [pattern_role query pattern_index] is [(role, role_capture_id)] for
    [pattern_index]. *)

(** Decoded binary query-inspection record produced by [core.wasm]. *)
type inspected =
  | Inspect_error of ts_error_kind * int
      (** tree-sitter query error kind and byte offset *)
  | Inspect_too_many_patterns
      (** query pattern count exceeded 65,535 patterns *)
  | Inspect_ok of {
      pattern_count : int;  (** number of patterns, at most 65,535 *)
      capture_names : string array;  (** capture names indexed by capture ID *)
      string_values : Text.t array;
          (** UTF-8 predicate string values indexed by string ID *)
      quantifiers : string;
          (** flat [pattern_count * capture_count] quantifier byte table *)
      raw_steps : (int * int) list array;
          (** validated predicate step pairs per pattern *)
    }

val decode_inspect : string -> inspected option
(** [decode_inspect record] decodes a binary query-inspection record from
    [core.wasm], returning [None] when the record is malformed or holds an
    out-of-bounds index or non-UTF-8 predicate string. *)

val eval_predicates :
  ?pattern_steps:int ->
  ?pattern_memory:int ->
  t ->
  pattern_index:int ->
  captures:(int * int * Text.t) list ->
  (bool, Grammar.limit_stop) result
(** [eval_predicates ?pattern_steps ?pattern_memory query ~pattern_index
     ~captures] evaluates all text predicates of [pattern_index] against
    [captures] (triples of [(capture_id, node_order, node_text)]). *)
