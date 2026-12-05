(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Usable tree-sitter WebAssembly grammars and isolated parse-tree execution,
    as the terms [usable-grammar] and [parse-tree] of the design [packs@r1]
    define them.

    Each grammar runs against the core module's fixed 1 MiB guest shadow stack;
    an overflow of that shadow stack surfaces as a WebAssembly trap. *)

open Sinter_text
open Sinter_wasm_engine

type t
(** A validated usable grammar with its grammar name, compiled WebAssembly
    module, dylink metadata, ABI version (13 to 15), and symbol-name table. Two
    domains or threads can use one grammar value at the same time; every parse
    runs in its own isolated WebAssembly store. *)

(** Resource limits that can stop grammar validation, query compilation, or file
    parsing under [conformance#end-runs-at-limits@r1]. *)
type limit_stop =
  | Wasm_fuel  (** WebAssembly fuel limit reached *)
  | Wasm_memory  (** WebAssembly memory limit reached *)
  | Wasm_table  (** WebAssembly table element limit reached *)
  | Wasm_stack  (** WebAssembly call-stack limit reached *)
  | Text_too_long  (** parse text length reaches 4,294,967,296 bytes *)
  | Query_too_long  (** query source length reaches 4,294,967,296 bytes *)
  | Too_many_patterns  (** query pattern count exceeds 65,535 *)
  | Match_limit  (** tree-sitter query cursor exceeded its match limit *)
  | Pattern_depth  (** RegExp group nesting depth limit reached *)
  | Pattern_steps  (** RegExp execution step limit reached *)
  | Pattern_memory  (** RegExp compilation or execution memory limit reached *)

(** Why a byte sequence is not a usable grammar. *)
type invalid =
  | Not_a_module of string
      (** the byte sequence is not a valid WebAssembly Core 2.0 module *)
  | No_memory_information of Dylink.error
      (** the module lacks usable [dylink.0] memory information *)
  | Unsatisfiable_memory_information of string
      (** the [dylink.0] alignment or size requirements exceed [wasm32] bounds
      *)
  | Import_not_given of { module_name : string; name : string }
      (** the module declares an import not supplied by the core runtime *)
  | No_language_export
      (** the module does not export [tree_sitter_<name>] with type
          [[] -> [i32]] *)
  | Wrong_start_export of string
      (** a start export ([__wasm_apply_data_relocs], [_initialize], or
          [__wasm_call_ctors]) does not have type [[] -> []] *)
  | Trap of string
      (** module linking, initialization, or language lookup trapped *)
  | Abi_version of int
      (** the language reports an ABI version outside 13 to 15 *)
  | Not_parseable  (** the language has no lexing function *)
  | Wrong_symbols of string
      (** the core produced an unreadable symbol-name table *)

(** Outcome of {!decide} when no usable grammar is produced. *)
type decide_error =
  | Invalid of invalid  (** the byte sequence is not a usable grammar *)
  | Stopped of limit_stop  (** validation stopped at a resource limit *)
  | Engine_fault of string  (** the WebAssembly runtime reported an error *)

val decide :
  ?limits:Limits.t ->
  Core.t ->
  Sinter_pack_descriptor.Grammar_name.t ->
  string ->
  (t, decide_error) result
(** [decide ?limits core name bytes] checks whether [bytes] is a usable grammar
    with grammar name [name] in a fresh isolated WebAssembly store bounded by
    [limits] (default {!Limits.load_default}). *)

val grammar_name : t -> Sinter_pack_descriptor.Grammar_name.t
(** [grammar_name grammar] is the grammar name of [grammar]. *)

val abi_version : t -> int
(** [abi_version grammar] is the ABI version of [grammar], from 13 to 15. *)

val node_types : t -> Text.t option array
(** [node_types grammar] is a fresh copy of the symbol-name array of [grammar]
    (with [Some "ERROR"] at the end), where [None] marks a symbol whose name is
    not valid UTF-8. *)

(** Why a parse gave no parse tree. *)
type parse_failure =
  | Trap of string  (** a WebAssembly trap occurred during parsing *)
  | No_tree  (** tree-sitter produced no parse tree *)
  | Wrong_record of string  (** the tree record could not be decoded *)

(** Error outcome of {!parse} and {!parse_indexed}. *)
type parse_error =
  | Parse_failed of parse_failure  (** the text has no parse tree *)
  | Stopped of limit_stop  (** parsing stopped at a resource limit *)
  | Engine_fault of string  (** the WebAssembly runtime reported an error *)

val too_long : int -> bool
(** [too_long bytes] is [true] when [bytes >= 4,294,967,296]. *)

val parse :
  ?limits:Limits.t -> t -> Text.t -> (Parse_tree.t, parse_error) result
(** [parse ?limits grammar text] parses [text] with [grammar] in a fresh
    isolated WebAssembly store. *)

val parse_indexed :
  ?limits:Limits.t -> t -> Text.Indexed.t -> (Parse_tree.t, parse_error) result
(** [parse_indexed ?limits grammar indexed] parses [indexed] with [grammar]
    reusing [indexed] for byte-to-boundary mapping. *)

type linked = {
  store : Store.t;  (** the isolated WebAssembly store *)
  core_instance : Store.instance;  (** the instantiated core module *)
  language : int;  (** the guest pointer to [TSLanguage] *)
}
(** A live isolated grammar instance inside {!with_instance}. *)

val core_memory : string
(** [core_memory] is the exported memory name ["memory"]. *)

val call :
  Store.t ->
  Store.instance ->
  string ->
  int list ->
  (int, Instance.failure) result
(** [call store instance name args] invokes [name] with 32-bit integer arguments
    and returns the unsigned 32-bit result. *)

val call_void :
  Store.t ->
  Store.instance ->
  string ->
  int list ->
  (unit, Instance.failure) result
(** [call_void store instance name args] invokes [name] with 32-bit integer
    arguments and no result. *)

val write_guest :
  Store.t -> Store.instance -> string -> (int * int, Instance.failure) result
(** [write_guest store core bytes] allocates guest memory, writes [bytes], and
    returns [(address, length)]. *)

val read_record :
  Store.t ->
  Store.instance ->
  int ->
  length_of:(int -> int) ->
  (string option, Instance.failure) result
(** [read_record store core address ~length_of] reads the first 32-bit word at
    [address] and reads [length_of first] bytes when within guest memory. *)

val with_instance :
  limits:Limits.t -> t -> ((linked, Instance.failure) result -> 'a) -> 'a
(** [with_instance ~limits grammar f] creates a fresh isolated store for
    [grammar], runs [f], and releases the store on every path. *)

val raw_node_types : t -> Text.t option array
(** [raw_node_types grammar] is the internal symbol-name array of [grammar]. *)

val classify_failure :
  Instance.failure ->
  [ `Trap of string | `Stopped of limit_stop | `Fault of string ]
(** [classify_failure failure] classifies a WebAssembly runtime failure into a
    trap, a resource-limit stop, or an engine fault. *)
