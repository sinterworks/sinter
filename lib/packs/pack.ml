(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Descriptor = Sinter_pack_descriptor.Descriptor
module Grammar_name = Sinter_pack_descriptor.Grammar_name
module Hash = Sinter_hashes.Hash
module Core = Sinter_grammars.Core
module Grammar = Sinter_grammars.Grammar
module Query = Sinter_grammars.Query
module File_parse = Sinter_grammars.File_parse

type query_file_role = Comment_query | Definition_query | Test_query

type invalid =
  | Missing_descriptor
  | Descriptor_symlink
  | Descriptor_not_regular
  | Invalid_descriptor
  | Unknown_grammar of Grammar_name.t
  | Missing_grammar of Grammar_name.t
  | Grammar_symlink of Grammar_name.t
  | Grammar_not_regular of Grammar_name.t
  | Grammar_hash_mismatch of Grammar_name.t
  | Invalid_grammar of Grammar_name.t * Grammar.invalid
  | Missing_comment_query of Grammar_name.t
  | Query_symlink of Grammar_name.t * query_file_role
  | Query_not_regular of Grammar_name.t * query_file_role
  | Invalid_query of Grammar_name.t * query_file_role * Query.invalid

type stop =
  | File_read of Sinter_file_read.failure
  | Grammar_limit of Grammar.limit_stop

type error =
  | Invalid of invalid
  | Missing_part of string list
  | Stopped of stop
  | Engine_fault of string

type loaded_grammar = { grammar : Grammar.t; queries : File_parse.queries }
type cached = Cached_ok of loaded_grammar | Cached_invalid of invalid

type t = {
  core : Core.t;
  source : Source.t;
  descriptor : Descriptor.t;
  mutex : Mutex.t;
  cache : (string, cached) Hashtbl.t;
}

type parse_outcome = No_grammar | Parse_failure | Parsed of File_parse.nodes

let ( let* ) = Result.bind

let with_lock mutex f =
  Mutex.lock mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock mutex) f

let lookup_file source names =
  match Source.lookup source names with
  | Error failure -> Error (Stopped (File_read failure))
  | Ok (Source.Cannot_read parts) -> Error (Missing_part parts)
  | Ok lookup -> Ok lookup

(* @satisfies packs#validate-packs@r1
   Opening a pack reads only [pack.toml], rejects missing, symlinked, or
   non-regular descriptor entries, and validates the descriptor before exposing
   a pack handle. *)
let open_source core source =
  let* found = lookup_file source [ "pack.toml" ] in
  match found with
  | Source.Absent -> Error (Invalid Missing_descriptor)
  | Source.Symbolic_link -> Error (Invalid Descriptor_symlink)
  | Source.Not_a_regular_file -> Error (Invalid Descriptor_not_regular)
  | Source.Cannot_read parts -> Error (Missing_part parts)
  | Source.Regular_file bytes -> (
      match Descriptor.read bytes with
      | None -> Error (Invalid Invalid_descriptor)
      | Some descriptor ->
          Ok
            {
              core;
              source;
              descriptor;
              mutex = Mutex.create ();
              cache = Hashtbl.create 4;
            })

let open_directory core ~root = open_source core (Source.of_directory ~root)
let descriptor pack = pack.descriptor

let compile_query ?limits ?pattern_depth ?pattern_memory grammar name role kind
    bytes =
  match
    Query.compile ?limits ?pattern_depth ?pattern_memory grammar kind bytes
  with
  | Ok q -> Ok q
  | Error (Query.Invalid inv) ->
      Error (Invalid (Invalid_query (name, role, inv)))
  | Error (Query.Stopped stop) -> Error (Stopped (Grammar_limit stop))
  | Error (Query.Engine_fault msg) -> Error (Engine_fault msg)

let load_optional_query ?limits ?pattern_depth ?pattern_memory source grammar
    name role kind filename =
  let g = (name : Grammar_name.t :> string) in
  let* found = lookup_file source [ "queries"; g; filename ] in
  match found with
  | Source.Absent -> Ok None
  | Source.Symbolic_link -> Error (Invalid (Query_symlink (name, role)))
  | Source.Not_a_regular_file ->
      Error (Invalid (Query_not_regular (name, role)))
  | Source.Cannot_read parts -> Error (Missing_part parts)
  | Source.Regular_file bytes ->
      Result.map Option.some
        (compile_query ?limits ?pattern_depth ?pattern_memory grammar name role
           kind bytes)

let load_grammar_uncached ?limits ?pattern_depth ?pattern_memory pack name =
  match Descriptor.find_grammar pack.descriptor name with
  | None -> Error (Invalid (Unknown_grammar name))
  | Some entry -> (
      let g = (name : Grammar_name.t :> string) in
      let* wasm_found = lookup_file pack.source [ "grammars"; g ^ ".wasm" ] in
      match wasm_found with
      | Source.Absent -> Error (Invalid (Missing_grammar name))
      | Source.Symbolic_link -> Error (Invalid (Grammar_symlink name))
      | Source.Not_a_regular_file -> Error (Invalid (Grammar_not_regular name))
      | Source.Cannot_read parts -> Error (Missing_part parts)
      | Source.Regular_file wasm_bytes -> (
          let actual_hash = Hash.compute wasm_bytes in
          if not (String.equal (actual_hash :> string) (entry.hash :> string))
          then Error (Invalid (Grammar_hash_mismatch name))
          else
            match Grammar.decide ?limits pack.core name wasm_bytes with
            | Error (Grammar.Invalid inv) ->
                Error (Invalid (Invalid_grammar (name, inv)))
            | Error (Grammar.Stopped stop) ->
                Error (Stopped (Grammar_limit stop))
            | Error (Grammar.Engine_fault msg) -> Error (Engine_fault msg)
            | Ok grammar -> (
                let* tags_found =
                  lookup_file pack.source [ "queries"; g; "tags.scm" ]
                in
                match tags_found with
                | Source.Absent -> Error (Invalid (Missing_comment_query name))
                | Source.Symbolic_link ->
                    Error (Invalid (Query_symlink (name, Comment_query)))
                | Source.Not_a_regular_file ->
                    Error (Invalid (Query_not_regular (name, Comment_query)))
                | Source.Cannot_read parts -> Error (Missing_part parts)
                | Source.Regular_file tags_bytes ->
                    let* comment =
                      compile_query ?limits ?pattern_depth ?pattern_memory
                        grammar name Comment_query Query.Comment tags_bytes
                    in
                    let* definition =
                      load_optional_query ?limits ?pattern_depth ?pattern_memory
                        pack.source grammar name Definition_query
                        Query.Definition "definitions.scm"
                    in
                    let* test =
                      load_optional_query ?limits ?pattern_depth ?pattern_memory
                        pack.source grammar name Test_query Query.Test
                        "tests.scm"
                    in
                    let queries =
                      File_parse.make_queries grammar ~comment ?definition ?test
                        ()
                    in
                    Ok { grammar; queries })))

let load_grammar ?limits ?pattern_depth ?pattern_memory pack name =
  let key = (name : Grammar_name.t :> string) in
  let cached =
    with_lock pack.mutex (fun () -> Hashtbl.find_opt pack.cache key)
  in
  match cached with
  | Some (Cached_ok loaded) -> Ok loaded
  | Some (Cached_invalid inv) -> Error (Invalid inv)
  | None -> (
      match
        load_grammar_uncached ?limits ?pattern_depth ?pattern_memory pack name
      with
      | Ok loaded ->
          with_lock pack.mutex (fun () ->
              Hashtbl.replace pack.cache key (Cached_ok loaded));
          Ok loaded
      | Error (Invalid inv) ->
          with_lock pack.mutex (fun () ->
              Hashtbl.replace pack.cache key (Cached_invalid inv));
          Error (Invalid inv)
      | Error _ as err -> err)

(* @satisfies packs#validate-packs@r1
   Grammar validation reads only [grammars/<g>.wasm] and the three query paths
   under [queries/<g>/] for the requested grammar, verifies the SHA-256 hash,
   usable grammar, and query files, and caches deterministic outcomes locally. *)
let validate_grammar ?limits ?pattern_depth ?pattern_memory pack name =
  Result.map ignore
    (load_grammar ?limits ?pattern_depth ?pattern_memory pack name)

let validate ?limits ?pattern_depth ?pattern_memory pack grammars =
  let rec go = function
    | [] -> Ok ()
    | name :: rest ->
        let* () =
          validate_grammar ?limits ?pattern_depth ?pattern_memory pack name
        in
        go rest
  in
  go grammars

let validate_source ?limits ?pattern_depth ?pattern_memory core source grammars
    =
  let* pack = open_source core source in
  let* () = validate ?limits ?pattern_depth ?pattern_memory pack grammars in
  Ok pack

(* @satisfies packs#{parse-files@r1, end-parses@r1}
   File parsing looks up the file grammar from the descriptor, returns
   [No_grammar] without reading any grammar or query files when unmatched,
   lazily validates and caches the matched grammar, and runs bounded parsing
   and query extraction. *)
let parse_file_indexed ?limits ?pattern_depth ?pattern_steps ?pattern_memory
    pack path indexed =
  match Descriptor.file_grammar pack.descriptor path with
  | None -> Ok No_grammar
  | Some entry -> (
      let* loaded =
        load_grammar ?limits ?pattern_depth ?pattern_memory pack
          entry.grammar_name
      in
      match
        File_parse.parse_indexed ?limits ?pattern_steps ?pattern_memory
          loaded.grammar loaded.queries indexed
      with
      | Ok (File_parse.Parsed nodes) -> Ok (Parsed nodes)
      | Ok File_parse.Parse_failure -> Ok Parse_failure
      | Error (File_parse.Stopped stop) -> Error (Stopped (Grammar_limit stop))
      | Error (File_parse.Engine_fault msg) -> Error (Engine_fault msg))

let parse_file ?limits ?pattern_depth ?pattern_steps ?pattern_memory pack path
    text =
  parse_file_indexed ?limits ?pattern_depth ?pattern_steps ?pattern_memory pack
    path
    (Text.Indexed.of_text text)
