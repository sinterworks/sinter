(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_wasm_engine
module Grammar_name = Sinter_pack_descriptor.Grammar_name

type layout = {
  memory_spare : int;
  memory_bytes : int;
  table_spare : int;
  table_elements : int;
}

type t = {
  core : Core.t;
  name : Grammar_name.t;
  compiled : Wasm_module.t;
  layout : layout;
  abi_version : int;
  node_types : Text.t option array;
}

type limit_stop =
  | Wasm_fuel
  | Wasm_memory
  | Wasm_table
  | Wasm_stack
  | Text_too_long
  | Query_too_long
  | Too_many_patterns
  | Match_limit
  | Pattern_depth
  | Pattern_steps
  | Pattern_memory

type invalid =
  | Not_a_module of string
  | No_memory_information of Dylink.error
  | Unsatisfiable_memory_information of string
  | Import_not_given of { module_name : string; name : string }
  | No_language_export
  | Wrong_start_export of string
  | Trap of string
  | Abi_version of int
  | Not_parseable
  | Wrong_symbols of string

type decide_error =
  | Invalid of invalid
  | Stopped of limit_stop
  | Engine_fault of string

type parse_failure = Trap of string | No_tree | Wrong_record of string

type parse_error =
  | Parse_failed of parse_failure
  | Stopped of limit_stop
  | Engine_fault of string

type linked = {
  store : Store.t;
  core_instance : Store.instance;
  language : int;
}

let core_functions =
  [
    "calloc";
    "free";
    "iswalnum";
    "iswalpha";
    "iswblank";
    "iswdigit";
    "iswlower";
    "iswpunct";
    "iswspace";
    "iswupper";
    "iswxdigit";
    "malloc";
    "memchr";
    "memcmp";
    "memcpy";
    "memmove";
    "memset";
    "realloc";
    "strcmp";
    "strlen";
    "strncat";
    "strncmp";
    "strncpy";
    "towlower";
    "towupper";
  ]

let start_exports =
  [ "__wasm_apply_data_relocs"; "_initialize"; "__wasm_call_ctors" ]

let language_export name = "tree_sitter_" ^ (name : Grammar_name.t :> string)
let core_memory = "memory"
let core_table = "__indirect_function_table"

let i32_global ~mutable_ =
  Wasm_module.Global_import { value_type = I32; mutable_ }

(* @satisfies packs#isolate-grammars@r1
   The loader supplies a grammar module only with the unbounded memory, table,
   stack pointer, and C helper exports of its own core instance, new constant
   base globals, and a trapping assert function; every other import is
   rejected. *)
let given core_exports (import : Wasm_module.import) =
  match (import.name, import.type_) with
  | "memory", Memory_import { maximum = None; _ } -> true
  | ( "__indirect_function_table",
      Table_import { element = Funcref; maximum = None; _ } ) ->
      true
  | ("__memory_base" | "__table_base"), type_ ->
      type_ = i32_global ~mutable_:false
  | "__stack_pointer", type_ -> type_ = i32_global ~mutable_:true
  | ( "__assert_fail",
      Function_import { params = [ I32; I32; I32; I32 ]; results = [] } ) ->
      true
  | name, Function_import { params; results } ->
      List.mem name core_functions
      && List.assoc_opt name core_exports
         = Some (Wasm_module.Function { params; results })
  | _ -> false

let nothing_to_nothing = Wasm_module.Function { params = []; results = [] }
let page = 65_536
let largest = 0xFFFF_FFFF

let layout_span ~size ~alignment =
  if alignment >= 62 then None
  else
    let spare = (1 lsl alignment) - 1 in
    let total = size + spare in
    if total > largest then None else Some (spare, total)

let check_layout (information : Dylink.t) =
  match
    ( layout_span ~size:information.memory_size
        ~alignment:information.memory_alignment,
      layout_span ~size:information.table_size
        ~alignment:information.table_alignment )
  with
  | Some (memory_spare, memory_bytes), Some (table_spare, table_elements) ->
      Ok { memory_spare; memory_bytes; table_spare; table_elements }
  | None, _ ->
      Error
        (Invalid
           (Unsatisfiable_memory_information
              "dylink memory requirements exceed wasm32 bounds"))
  | _, None ->
      Error
        (Invalid
           (Unsatisfiable_memory_information
              "dylink table requirements exceed wasm32 bounds"))

let check_exports name compiled =
  let exports = Wasm_module.exports compiled in
  match List.assoc_opt (language_export name) exports with
  | Some (Function { params = []; results = [ I32 ] }) -> (
      match
        List.find_opt
          (fun start ->
            match List.assoc_opt start exports with
            | Some export -> export <> nothing_to_nothing
            | None -> false)
          start_exports
      with
      | Some start -> Error (Invalid (Wrong_start_export start))
      | None -> Ok exports)
  | _ -> Error (Invalid No_language_export)

let check_module core name bytes =
  match Wasm_module.compile (Core.engine core) bytes with
  | Error (Not_compiled message) -> Error (Invalid (Not_a_module message))
  | Ok compiled -> (
      match Dylink.read bytes with
      | Error error -> Error (Invalid (No_memory_information error))
      | Ok information -> (
          match check_layout information with
          | Error _ as err -> err
          | Ok layout -> (
              let core_exports = Wasm_module.exports (Core.compiled core) in
              match
                List.find_opt
                  (fun import -> not (given core_exports import))
                  (Wasm_module.imports compiled)
              with
              | Some { module_name; name = import_name; _ } ->
                  Error
                    (Invalid
                       (Import_not_given { module_name; name = import_name }))
              | None ->
                  Result.map
                    (fun exports -> (compiled, layout, exports))
                    (check_exports name compiled))))

let unsigned number = Int32.to_int number land 0xFFFF_FFFF
let ( let* ) = Result.bind

let call store instance name arguments =
  Result.map unsigned
    (Store.invoke store instance name
       (List.map
          (fun number -> Instance.Value.I32 (Int32.of_int number))
          arguments)
       Instance.Result_type.I32)

let call_void store instance name arguments =
  Store.invoke store instance name
    (List.map
       (fun number -> Instance.Value.I32 (Int32.of_int number))
       arguments)
    Instance.Result_type.Nothing

let own_bytes store core layout =
  Result.map
    (fun address ->
      (address + layout.memory_spare) land lnot layout.memory_spare)
    (call store core "calloc" [ 1; layout.memory_bytes ])

let own_elements store core layout =
  Result.map
    (fun start -> (start + layout.table_spare) land lnot layout.table_spare)
    (Store.grow_table store core core_table layout.table_elements)

let grow_to_minimums store core imports =
  List.fold_left
    (fun result (import : Wasm_module.import) ->
      let* () = result in
      match import.type_ with
      | Memory_import { minimum; _ } ->
          let* bytes = Store.memory_size store core core_memory in
          let pages = bytes / page in
          Result.map ignore
            (Store.grow_memory store core core_memory
               (max pages minimum - pages))
      | Table_import { minimum; _ } ->
          let* size = Store.grow_table store core core_table 0 in
          Result.map ignore
            (Store.grow_table store core core_table (max size minimum - size))
      | _ -> Ok ())
    (Ok ()) imports

let source core ~memory_base ~table_base (import : Wasm_module.import) =
  match import.name with
  | "__memory_base" ->
      Store.Global { mutable_ = false; value = Int32.of_int memory_base }
  | "__table_base" ->
      Store.Global { mutable_ = false; value = Int32.of_int table_base }
  | "__assert_fail" -> Store.Trap
  | name -> Store.Export (core, name)

let run_starts store grammar exports =
  let invoke name =
    if List.mem_assoc name exports then
      Store.invoke store grammar name [] Instance.Result_type.Nothing
    else Ok ()
  in
  let* () = invoke "__wasm_apply_data_relocs" in
  if List.mem_assoc "_initialize" exports then invoke "_initialize"
  else invoke "__wasm_call_ctors"

(* @satisfies packs#{isolate-grammars@r1, end-parses@r1}
   Every grammar execution runs inside a fresh store with finite fuel, memory,
   and table limits, sharing no state with any other execution, and releases
   the store on every exit path. *)
let with_linked ~limits core compiled layout exports name use =
  let store = Store.create (Core.engine core) (Limits.to_wasm limits) in
  Fun.protect
    ~finally:(fun () -> Store.release store)
    (fun () ->
      let linked =
        let* core_instance = Store.instantiate store (Core.compiled core) [] in
        let* memory_base = own_bytes store core_instance layout in
        let* table_base = own_elements store core_instance layout in
        let imports = Wasm_module.imports compiled in
        let* () = grow_to_minimums store core_instance imports in
        let* grammar =
          Store.instantiate store compiled
            (List.map (source core_instance ~memory_base ~table_base) imports)
        in
        let* () = run_starts store grammar exports in
        let* language = call store grammar (language_export name) [] in
        Ok { store; core_instance; language }
      in
      use linked)

let with_instance ~limits grammar use =
  let exports = Wasm_module.exports grammar.compiled in
  with_linked ~limits grammar.core grammar.compiled grammar.layout exports
    grammar.name use

let write_guest store core bytes =
  let length = String.length bytes in
  let* address = call store core "malloc" [ length ] in
  let* () = Store.write store core ~memory:core_memory ~address bytes in
  Ok (address, length)

let read_inside store core ~address ~length =
  let* size = Store.memory_size store core core_memory in
  if length > size - address then Ok None
  else
    Result.map Option.some
      (Store.read store core ~memory:core_memory ~address ~length)

let read_record store core address ~length_of =
  let* first = call store core "sinter_word" [ address ] in
  read_inside store core ~address ~length:(length_of first)

let symbol_names record =
  let length = String.length record in
  let take at size =
    if size > length - at then None else Some (String.sub record at size)
  in
  let word at =
    Option.map (fun bytes -> unsigned (String.get_int32_le bytes 0)) (take at 4)
  in
  let rec lengths at count found =
    if count = 0 then Some (at, List.rev found)
    else
      Option.bind (word at) (fun name_length ->
          lengths (at + 4) (count - 1) (name_length :: found))
  in
  let rec names at found = function
    | [] -> if at = length then Some (List.rev found) else None
    | name_length :: rest ->
        Option.bind (take at name_length) (fun name ->
            names (at + name_length) (name :: found) rest)
  in
  Option.bind (word 4) (fun count ->
      Option.bind (lengths 8 count []) (fun (at, lengths) ->
          names at [] lengths))

let error_type = Result.to_option (Text.decode "ERROR")

let node_types_of names =
  Array.of_list
    (List.map (fun name -> Result.to_option (Text.decode name)) names
    @ [ error_type ])

let classify_failure = function
  | Instance.Trap message -> `Trap message
  | Instance.Stack_exhausted -> `Stopped Wasm_stack
  | Instance.Stopped Instance.Fuel -> `Stopped Wasm_fuel
  | Instance.Stopped Instance.Memory -> `Stopped Wasm_memory
  | Instance.Stopped Instance.Table -> `Stopped Wasm_table
  | Instance.Busy -> `Fault "WebAssembly store is busy"
  | Instance.Fault message -> `Fault message

let describe linked =
  let { store; core_instance = core; language } = linked in
  let* abi = call store core "sinter_language_abi" [ language ] in
  if abi < 13 || abi > 15 then Ok (Error (Abi_version abi))
  else
    let* parser = call store core "sinter_parser" [ language ] in
    if parser = 0 then Ok (Error Not_parseable)
    else
      let* address = call store core "sinter_symbols" [ language ] in
      let* record = read_record store core address ~length_of:Fun.id in
      Ok
        (match record with
        | None ->
            Error
              (Wrong_symbols "the record of the names lies outside the memory")
        | Some record -> (
            match symbol_names record with
            | None ->
                Error
                  (Wrong_symbols "the record of the names is not well formed")
            | Some names -> Ok (abi, node_types_of names)))

(* @satisfies packs#validate-packs@r1
   Grammar validation verifies that the bytes form a WebAssembly module
   exporting a tree-sitter ABI 13 to 15 language for the grammar name, while
   permitting non-UTF-8 symbol names to defer UTF-8 checking until capture. *)
let decide ?(limits = Limits.load_default) core name bytes =
  let* compiled, layout, exports = check_module core name bytes in
  with_linked ~limits core compiled layout exports name (fun linked ->
      match Result.bind linked describe with
      | Error failure -> (
          match classify_failure failure with
          | `Trap message -> Error (Invalid (Trap message))
          | `Stopped stop -> Error (Stopped stop)
          | `Fault message -> Error (Engine_fault message))
      | Ok (Error invalid) -> Error (Invalid invalid)
      | Ok (Ok (abi_version, node_types)) ->
          Ok { core; name; compiled; layout; abi_version; node_types })

let grammar_name grammar = grammar.name
let abi_version grammar = grammar.abi_version
let node_types grammar = Array.copy grammar.node_types
let raw_node_types grammar = grammar.node_types
let too_long bytes = bytes > 0xFFFF_FFFF

let parse_tree_in_instance grammar indexed bytes linked =
  let { store; core_instance = core; language } = linked in
  let* address, length = write_guest store core bytes in
  let* tree_ptr =
    call store core "sinter_parse_tree" [ language; address; length ]
  in
  if tree_ptr = 0 then Ok (Error No_tree)
  else
    let* idx_ptr = call store core "sinter_tree_index" [ language; tree_ptr ] in
    let* record_ptr = call store core "sinter_tree_index_record" [ idx_ptr ] in
    let* found =
      read_record store core record_ptr ~length_of:(fun count ->
          8 + (16 * count))
    in
    Ok
      (match found with
      | None ->
          Error (Wrong_record "the record of the tree lies outside the memory")
      | Some found -> (
          match
            Parse_tree.decode ~node_types:grammar.node_types indexed found
          with
          | Ok tree -> Ok tree
          | Error _ ->
              Error
                (Wrong_record
                   "the record is not a record of a parse tree of the text")))

let parse_indexed ?limits grammar indexed =
  let bytes = Parse_tree.parse_text (Text.Indexed.text indexed) in
  let length = String.length bytes in
  if too_long length then Error (Stopped Text_too_long)
  else
    let limits =
      match limits with
      | Some limits -> limits
      | None -> Limits.parse_default ~byte_length:length
    in
    with_instance ~limits grammar (fun linked ->
        match
          Result.bind linked (parse_tree_in_instance grammar indexed bytes)
        with
        | Error failure -> (
            match classify_failure failure with
            | `Trap message -> Error (Parse_failed (Trap message))
            | `Stopped stop -> Error (Stopped stop)
            | `Fault message -> Error (Engine_fault message))
        | Ok (Ok tree) -> Ok tree
        | Ok (Error failure) -> Error (Parse_failed failure))

let parse ?limits grammar text =
  parse_indexed ?limits grammar (Text.Indexed.of_text text)
