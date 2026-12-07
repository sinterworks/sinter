(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Lazy language-pack validation, caching, and file parsing for
    [packs#parsing@r1].

    A pack reads only [pack.toml] when opened. Each grammar and its query files
    ([grammars/<g>.wasm], [queries/<g>/tags.scm], and optional
    [queries/<g>/definitions.scm] and [queries/<g>/tests.scm]) load and validate
    lazily on first use and are cached locally on the pack value with no global
    mutable state. The cache stores [Ok] and [Invalid] outcomes only (never
    [Stopped], [Missing_part], or [Engine_fault]), and cache lookup keys on the
    grammar name alone (ignoring [?limits], [?pattern_depth], and
    [?pattern_memory]). *)

(** Which query file of a grammar caused a validation failure. *)
type query_file_role =
  | Comment_query  (** [queries/<g>/tags.scm] *)
  | Definition_query  (** [queries/<g>/definitions.scm] *)
  | Test_query  (** [queries/<g>/tests.scm] *)

(** Why a pack or one of its grammars is invalid under [packs#valid-pack@r1]. *)
type invalid =
  | Missing_descriptor  (** [pack.toml] is absent *)
  | Descriptor_symlink  (** [pack.toml] is a symbolic link *)
  | Descriptor_not_regular
      (** [pack.toml] is a directory or non-regular file *)
  | Invalid_descriptor  (** [pack.toml] fails [packs#descriptor@r1] *)
  | Unknown_grammar of Sinter_pack_descriptor.Grammar_name.t
      (** the descriptor does not declare this grammar name *)
  | Missing_grammar of Sinter_pack_descriptor.Grammar_name.t
      (** [grammars/<g>.wasm] is absent *)
  | Grammar_symlink of Sinter_pack_descriptor.Grammar_name.t
      (** [grammars/<g>.wasm] or an ancestor is a symbolic link *)
  | Grammar_not_regular of Sinter_pack_descriptor.Grammar_name.t
      (** [grammars/<g>.wasm] is a directory or non-regular file *)
  | Grammar_hash_mismatch of Sinter_pack_descriptor.Grammar_name.t
      (** SHA-256 of [grammars/<g>.wasm] disagrees with the descriptor *)
  | Invalid_grammar of
      Sinter_pack_descriptor.Grammar_name.t * Sinter_grammars.Grammar.invalid
      (** [grammars/<g>.wasm] is not a usable grammar *)
  | Missing_comment_query of Sinter_pack_descriptor.Grammar_name.t
      (** required [queries/<g>/tags.scm] is absent *)
  | Query_symlink of Sinter_pack_descriptor.Grammar_name.t * query_file_role
      (** a query file or an ancestor directory is a symbolic link *)
  | Query_not_regular of Sinter_pack_descriptor.Grammar_name.t * query_file_role
      (** a query file path is a directory or non-regular file *)
  | Invalid_query of
      Sinter_pack_descriptor.Grammar_name.t
      * query_file_role
      * Sinter_grammars.Query.invalid
      (** a query file fails [packs#query-file@r1] *)

(** Resource-limit or system-read stop during pack operations. *)
type stop =
  | File_read of Sinter_file_read.failure
      (** file read stopped at an OS resource limit or failure *)
  | Grammar_limit of Sinter_grammars.Grammar.limit_stop
      (** WebAssembly or RegExp execution stopped at a resource limit *)

(** Error outcome for pack opening, validation, and parsing. *)
type error =
  | Invalid of invalid  (** the pack or grammar is invalid *)
  | Missing_part of string list
      (** a needed file or directory could not be read due to permission, I/O,
          or unsupported OS call *)
  | Stopped of stop  (** the operation stopped at a resource limit *)
  | Engine_fault of string  (** the WebAssembly runtime reported an error *)

type t
(** A pack with a validated descriptor and a local thread-safe per-grammar
    cache. Two domains or threads can use one pack at the same time. *)

val open_source : Sinter_grammars.Core.t -> Source.t -> (t, error) result
(** [open_source core source] reads only [pack.toml] from [source] and validates
    it as a descriptor. It reads no grammar or query file. *)

val open_directory : Sinter_grammars.Core.t -> root:string -> (t, error) result
(** [open_directory core ~root] opens the directory tree at [root] using
    {!Source.of_directory}. *)

val descriptor : t -> Sinter_pack_descriptor.Descriptor.t
(** [descriptor pack] is the validated descriptor of [pack]. *)

val validate_grammar :
  ?limits:Sinter_grammars.Limits.t ->
  ?pattern_depth:int ->
  ?pattern_memory:int ->
  t ->
  Sinter_pack_descriptor.Grammar_name.t ->
  (unit, error) result
(** [validate_grammar ?limits ?pattern_depth ?pattern_memory pack name] lazily
    reads, hashes, validates, and caches [grammars/<name>.wasm],
    [queries/<name>/tags.scm], and optional [queries/<name>/definitions.scm] and
    [queries/<name>/tests.scm]. The cache stores [Ok] and [Invalid] outcomes
    only, keyed by [name] alone (ignoring [?limits], [?pattern_depth], and
    [?pattern_memory]). *)

val validate :
  ?limits:Sinter_grammars.Limits.t ->
  ?pattern_depth:int ->
  ?pattern_memory:int ->
  t ->
  Sinter_pack_descriptor.Grammar_name.t list ->
  (unit, error) result
(** [validate ?limits ?pattern_depth ?pattern_memory pack grammars] validates
    every grammar in [grammars] in order, reading no file other than the four
    files of each grammar in [grammars]. *)

val validate_source :
  ?limits:Sinter_grammars.Limits.t ->
  ?pattern_depth:int ->
  ?pattern_memory:int ->
  Sinter_grammars.Core.t ->
  Source.t ->
  Sinter_pack_descriptor.Grammar_name.t list ->
  (t, error) result
(** [validate_source ?limits ?pattern_depth ?pattern_memory core source
     grammars] opens [source] and validates [grammars], implementing
    [packs#validate-packs@r1]. *)

(** Result of parsing one file text with a pack ([packs#parse-result@r1]). *)
type parse_outcome =
  | No_grammar  (** ["no grammar"] with no nodes *)
  | Parse_failure  (** ["parse failure"] with no nodes *)
  | Parsed of Sinter_grammars.File_parse.nodes
      (** ["parsed"] with extracted nodes *)

val parse_file_indexed :
  ?limits:Sinter_grammars.Limits.t ->
  ?pattern_depth:int ->
  ?pattern_steps:int ->
  ?pattern_memory:int ->
  t ->
  Sinter_paths.Path.t ->
  Sinter_text.Text.Indexed.t ->
  (parse_outcome, error) result
(** [parse_file_indexed ?limits ?pattern_depth ?pattern_steps ?pattern_memory
     pack path indexed] selects the file grammar of [path], lazily loads and
    caches that grammar if matched, and parses [indexed] under
    [packs#parse-files@r1]. When given, [?limits] governs both grammar loading
    (on a cache miss) and file parsing; cache lookup keys on grammar name alone
    and ignores [?limits], [?pattern_depth], and [?pattern_memory]. *)

val parse_file :
  ?limits:Sinter_grammars.Limits.t ->
  ?pattern_depth:int ->
  ?pattern_steps:int ->
  ?pattern_memory:int ->
  t ->
  Sinter_paths.Path.t ->
  Sinter_text.Text.t ->
  (parse_outcome, error) result
(** [parse_file ?limits ?pattern_depth ?pattern_steps ?pattern_memory pack path
     text] indexes [text] and runs {!parse_file_indexed}. *)
