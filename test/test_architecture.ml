(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let ( / ) = Filename.concat
let lib = ".." / "lib"
let legacy = [ "bridge"; "embed"; "markdown" ]

type sexp = Atom of string | List of sexp list

let parse_sexps text =
  let n = String.length text in
  let rec skip i =
    if i >= n then i
    else
      match text.[i] with
      | ' ' | '\t' | '\n' | '\r' -> skip (i + 1)
      | ';' -> (
          match String.index_from_opt text i '\n' with
          | Some j -> skip (j + 1)
          | None -> n)
      | '#' when i + 1 < n && text.[i + 1] = '|' -> block (i + 2) 1
      | '#' when i + 1 < n && text.[i + 1] = ';' ->
          let _, j = datum (skip (i + 2)) in
          skip j
      | _ -> i
  and block i depth =
    if i + 1 >= n then failwith "an unterminated block comment"
    else if text.[i] = '|' && text.[i + 1] = '#' then
      if depth = 1 then skip (i + 2) else block (i + 2) (depth - 1)
    else if text.[i] = '#' && text.[i + 1] = '|' then block (i + 2) (depth + 1)
    else block (i + 1) depth
  and datum i =
    if i >= n then failwith "a missing datum"
    else
      match text.[i] with
      | '(' -> items (i + 1) []
      | ')' -> failwith "an unexpected closing parenthesis"
      | '"' -> quoted (i + 1) (Buffer.create 16)
      | _ -> atom i i
  and items i acc =
    let i = skip i in
    if i >= n then failwith "an unclosed parenthesis"
    else if text.[i] = ')' then (List (List.rev acc), i + 1)
    else
      let item, j = datum i in
      items j (item :: acc)
  and quoted i buffer =
    if i >= n then failwith "an unterminated string"
    else
      match text.[i] with
      | '"' -> (Atom (Buffer.contents buffer), i + 1)
      | '\\' when i + 1 < n ->
          Buffer.add_char buffer text.[i + 1];
          quoted (i + 2) buffer
      | c ->
          Buffer.add_char buffer c;
          quoted (i + 1) buffer
  and atom start i =
    if
      i < n
      && not
           (match text.[i] with
           | ' ' | '\t' | '\n' | '\r' | '(' | ')' | '"' | ';' -> true
           | _ -> false)
    then atom start (i + 1)
    else (Atom (String.sub text start (i - start)), i)
  in
  let rec all i acc =
    let i = skip i in
    if i >= n then List.rev acc
    else
      let item, j = datum i in
      all j (item :: acc)
  in
  all 0 []

let field key items =
  List.find_map
    (function
      | List (Atom found :: rest) when String.equal found key -> Some rest
      | _ -> None)
    items

let rec dependency_names = function
  | Atom name -> [ name ]
  | List (Atom "re_export" :: rest) -> List.concat_map dependency_names rest
  | List (Atom "select" :: rest) ->
      let rec clauses = function
        | Atom "from" :: rest -> rest
        | _ :: rest -> clauses rest
        | [] -> []
      in
      List.concat_map
        (function
          | List clause ->
              let rec before_arrow = function
                | Atom "->" :: _ | [] -> []
                | Atom name :: rest ->
                    let name =
                      if String.length name > 0 && name.[0] = '!' then
                        String.sub name 1 (String.length name - 1)
                      else name
                    in
                    name :: before_arrow rest
                | List _ :: rest -> before_arrow rest
              in
              before_arrow clause
          | Atom _ -> [])
        (clauses rest)
  | List items -> List.concat_map dependency_names items

type library = {
  dir : string;
  name : string;
  public_name : string option;
  dependencies : string list;
}

let libraries_of_dune ~dir text =
  let rec stanzas = function
    | List (Atom "library" :: items) ->
        let atom key =
          match field key items with
          | Some [ Atom value ] -> Some value
          | _ -> None
        in
        let public_name = atom "public_name" in
        let name =
          match atom "name" with
          | Some name -> Some name
          | None ->
              Option.map
                (String.map (function '.' -> '_' | c -> c))
                public_name
        in
        Option.to_list
          (Option.map
             (fun name ->
               {
                 dir;
                 name;
                 public_name;
                 dependencies =
                   (match field "libraries" items with
                   | Some deps -> List.concat_map dependency_names deps
                   | None -> []);
               })
             name)
    | List (Atom "subdir" :: _ :: items) -> List.concat_map stanzas items
    | _ -> []
  in
  List.concat_map stanzas (parse_sexps text)

let parked_of_dune text =
  List.concat_map
    (function
      | List (Atom "dirs" :: rest) ->
          let rec after_backslash = function
            | Atom "\\" :: rest ->
                List.filter_map
                  (function Atom name -> Some name | List _ -> None)
                  rest
            | _ :: rest -> after_backslash rest
            | [] -> []
          in
          after_backslash rest
      | _ -> [])
    (parse_sexps text)

let root name =
  match String.index_opt name '.' with
  | Some i -> String.sub name 0 i
  | None -> name

let owner libraries dependency =
  List.find_opt
    (fun library ->
      String.equal library.name dependency
      || library.public_name = Some dependency)
    libraries

let cycles libraries =
  let state = Hashtbl.create 16 in
  let found = ref [] in
  let rec visit path library =
    match Hashtbl.find_opt state library.name with
    | Some `Done -> ()
    | Some `Open ->
        let rec from = function
          | [] -> []
          | name :: rest when String.equal name library.name -> name :: rest
          | _ :: rest -> from rest
        in
        found :=
          String.concat " -> " (from (List.rev path) @ [ library.name ])
          :: !found
    | None ->
        Hashtbl.replace state library.name `Open;
        List.iter
          (fun dependency ->
            match owner libraries dependency with
            | Some next -> visit (library.name :: path) next
            | None -> ())
          library.dependencies;
        Hashtbl.replace state library.name `Done
  in
  List.iter (visit []) libraries;
  List.rev !found

let forbidden_libraries =
  [ "sinter_core"; "sinter.core"; "sinter_bridge"; "sinter.bridge" ]

let forbidden_roots = [ "yojson"; "uucp"; "decompress"; "fmt"; "str" ]

let forbidden_dependencies libraries =
  List.concat_map
    (fun library ->
      List.filter_map
        (fun dependency ->
          if
            List.mem dependency forbidden_libraries
            || List.mem (root dependency) forbidden_roots
          then
            Some (Printf.sprintf "lib/%s depends on %s" library.dir dependency)
          else None)
        library.dependencies)
    libraries

let leaf_rules =
  [
    ((fun d -> root d = "cmarkit"), [ "inline_citations"; "documents_extract" ]);
    ((fun d -> root d = "digestif"), [ "hashes" ]);
    ((fun d -> root d = "unix"), [ "file_read"; "changes" ]);
    ( (fun d -> d = "sinter_wasm_engine" || d = "sinter.wasm_engine"),
      [ "grammars" ] );
    ( (fun d -> d = "sinter_ecma_pattern" || d = "sinter.ecma_pattern"),
      [ "grammars"; "plugin_junit" ] );
  ]

let misplaced_leaf_dependencies libraries =
  List.concat_map
    (fun library ->
      List.filter_map
        (fun dependency ->
          match
            List.find_opt (fun (matches, _) -> matches dependency) leaf_rules
          with
          | Some (_, allowed) when not (List.mem library.dir allowed) ->
              Some
                (Printf.sprintf "lib/%s depends on %s, which only %s may use"
                   library.dir dependency
                   (String.concat ", " allowed))
          | _ -> None)
        library.dependencies)
    libraries

let impure_readers libraries =
  List.filter_map
    (fun library ->
      if List.mem library.dir [ "toml"; "xml" ] && library.dependencies <> []
      then
        Some
          (Printf.sprintf "lib/%s depends on %s" library.dir
             (String.concat ", " library.dependencies))
      else None)
    libraries

let is_plugin dir = String.starts_with ~prefix:"plugin_" dir

let plugin_edges libraries =
  List.concat_map
    (fun library ->
      if is_plugin library.dir then
        List.filter_map
          (fun dependency ->
            match owner libraries dependency with
            | Some other when is_plugin other.dir ->
                Some
                  (Printf.sprintf "lib/%s depends on lib/%s" library.dir
                     other.dir)
            | _ -> None)
          library.dependencies
      else [])
    libraries

let blank text from upto =
  for i = from to upto - 1 do
    if Bytes.get text i <> '\n' then Bytes.set text i ' '
  done

let is_ident_char c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || c = '_'

let quoted_string_end source i =
  let n = String.length source in
  let rec id j =
    if j < n && (source.[j] = '_' || (source.[j] >= 'a' && source.[j] <= 'z'))
    then id (j + 1)
    else j
  in
  let j = id (i + 1) in
  if j < n && source.[j] = '|' then
    let closing = "|" ^ String.sub source (i + 1) (j - i - 1) ^ "}" in
    let length = String.length closing in
    let rec find k =
      if k + length > n then Some n
      else if String.sub source k length = closing then Some (k + length)
      else find (k + 1)
    in
    find (j + 1)
  else None

let string_end source i =
  let n = String.length source in
  let rec go j =
    if j >= n then n
    else
      match source.[j] with '"' -> j + 1 | '\\' -> go (j + 2) | _ -> go (j + 1)
  in
  go (i + 1)

let char_literal_end source i =
  let n = String.length source in
  if i + 2 < n && source.[i + 1] <> '\\' && source.[i + 2] = '\'' then
    Some (i + 3)
  else if i + 1 < n && source.[i + 1] = '\\' then
    let rec find j =
      if j >= n || j > i + 12 then None
      else if source.[j] = '\'' then Some (j + 1)
      else find (j + 1)
    in
    find (i + 3)
  else None

let strip_ocaml source =
  let n = String.length source in
  let out = Bytes.of_string source in
  let rec code i =
    if i < n then
      match source.[i] with
      | '(' when i + 1 < n && source.[i + 1] = '*' ->
          let j = comment (i + 2) 1 in
          blank out i j;
          code j
      | '"' ->
          let j = string_end source i in
          blank out i j;
          code j
      | '{' -> (
          match quoted_string_end source i with
          | Some j ->
              blank out i j;
              code j
          | None -> code (i + 1))
      | '\'' -> (
          match char_literal_end source i with
          | Some j ->
              blank out i j;
              code j
          | None -> code (i + 1))
      | _ -> code (i + 1)
  and comment i depth =
    if i >= n then n
    else
      match source.[i] with
      | '(' when i + 1 < n && source.[i + 1] = '*' -> comment (i + 2) (depth + 1)
      | '*' when i + 1 < n && source.[i + 1] = ')' ->
          if depth = 1 then i + 2 else comment (i + 2) (depth - 1)
      | '"' -> comment (string_end source i) depth
      | '{' -> (
          match quoted_string_end source i with
          | Some j -> comment j depth
          | None -> comment (i + 1) depth)
      | '\'' -> (
          match char_literal_end source i with
          | Some j -> comment j depth
          | None -> comment (i + 1) depth)
      | _ -> comment (i + 1) depth
  in
  code 0;
  Bytes.to_string out

let strip_c source =
  let n = String.length source in
  let out = Bytes.of_string source in
  let rec literal_end quote j =
    if j >= n then n
    else if source.[j] = quote then j + 1
    else if source.[j] = '\\' then literal_end quote (j + 2)
    else literal_end quote (j + 1)
  in
  let rec code i =
    if i < n then
      match source.[i] with
      | '/' when i + 1 < n && source.[i + 1] = '*' ->
          let rec close j =
            if j + 1 >= n then n
            else if source.[j] = '*' && source.[j + 1] = '/' then j + 2
            else close (j + 1)
          in
          let j = close (i + 2) in
          blank out i j;
          code j
      | '/' when i + 1 < n && source.[i + 1] = '/' ->
          let j =
            match String.index_from_opt source i '\n' with
            | Some j -> j
            | None -> n
          in
          blank out i j;
          code j
      | ('"' | '\'') as quote ->
          let j = literal_end quote (i + 1) in
          blank out i j;
          code j
      | _ -> code (i + 1)
  in
  code 0;
  Bytes.to_string out

let line_of text i =
  let line = ref 1 in
  for k = 0 to i - 1 do
    if text.[k] = '\n' then incr line
  done;
  !line

let is_word_char c = is_ident_char c || c = '\''

let word_end text i =
  let n = String.length text in
  let rec stop j = if j < n && is_word_char text.[j] then stop (j + 1) else j in
  stop i

let words text =
  let n = String.length text in
  let rec go i acc =
    if i >= n then List.rev acc
    else if is_word_char text.[i] && (i = 0 || not (is_word_char text.[i - 1]))
    then
      let j = word_end text i in
      go j ((i, String.sub text i (j - i), j) :: acc)
    else go (i + 1) acc
  in
  go 0 []

let is_space c = c = ' ' || c = '\t' || c = '\n' || c = '\r'

let paths text =
  let n = String.length text in
  let rec after_space i =
    if i < n && is_space text.[i] then after_space (i + 1) else i
  in
  let rec chain parts i =
    let dot = after_space i in
    let next =
      if dot < n && text.[dot] = '.' then after_space (dot + 1) else n
    in
    if next < n && is_ident_char text.[next] then
      let j = word_end text next in
      chain (String.sub text next (j - next) :: parts) j
    else (String.concat "." (List.rev parts), i)
  in
  let rec go i acc =
    if i >= n then List.rev acc
    else if is_ident_char text.[i] && (i = 0 || not (is_word_char text.[i - 1]))
    then
      let j = word_end text i in
      let path, stop = chain [ String.sub text i (j - i) ] j in
      go stop ((i, path) :: acc)
    else go (i + 1) acc
  in
  go 0 []

let ocaml_forbidden =
  [
    "Sys.argv";
    "Sys.getenv";
    "Sys.getenv_opt";
    "Unix.getenv";
    "Unix.environment";
    "Unix.putenv";
    "Sys.chdir";
    "Unix.chdir";
    "Stdlib.exit";
    "Unix._exit";
  ]

let ocaml_ambient source =
  let text = strip_ocaml source in
  List.filter_map
    (fun (start, path) ->
      List.find_map
        (fun forbidden ->
          if
            String.equal path forbidden
            || String.ends_with ~suffix:("." ^ forbidden) path
          then Some (line_of text start, forbidden)
          else None)
        ocaml_forbidden)
    (paths text)

let c_forbidden =
  [
    "getenv";
    "setenv";
    "unsetenv";
    "putenv";
    "chdir";
    "fchdir";
    "system";
    "popen";
  ]

let c_ambient source =
  let text = strip_c source in
  let n = String.length text in
  List.filter_map
    (fun (start, word, stop) ->
      let rec next j = if j < n && is_space text.[j] then next (j + 1) else j in
      let j = next stop in
      if List.mem word c_forbidden && j < n && text.[j] = '(' then
        Some (line_of text start, word)
      else None)
    (words text)

let c_blocking_calls =
  [
    "open";
    "openat";
    "read";
    "pread";
    "write";
    "pwrite";
    "close";
    "fsync";
    "fdatasync";
    "stat";
    "lstat";
    "fstat";
    "fstatat";
    "access";
    "faccessat";
    "mkdir";
    "mkdirat";
    "rename";
    "renameat";
    "unlink";
    "unlinkat";
    "rmdir";
    "link";
    "linkat";
    "opendir";
    "fdopendir";
    "readdir";
    "rewinddir";
    "closedir";
    "fcntl";
    "readlink";
    "readlinkat";
    "lre_compile";
    "lre_exec";
    "sinter_wasm_module_new";
    "sinter_wasm_instance_new";
    "sinter_wasm_instance_invoke";
    "sinter_wasm_store_instantiate";
    "sinter_wasm_store_invoke";
  ]

let c_forbidden_in_blocking word =
  String.starts_with ~prefix:"caml_" word
  || String.starts_with ~prefix:"CAML" word
  || String.starts_with ~prefix:"Val_" word
  || String.ends_with ~suffix:"_val" word
  || String.ends_with ~suffix:"_field" word
  || String.equal word "Field" || String.equal word "return"
  || String.equal word "goto"
  || String.equal word "longjmp"

let c_is_ocaml_stub tokens =
  List.exists
    (fun (_, word, _) ->
      String.equal word "caml"
      || String.starts_with ~prefix:"caml_" word
      || String.starts_with ~prefix:"CAML" word)
    tokens

let c_blocking_sections source =
  let text = strip_c source in
  let n = String.length text in
  let tokens = words text in
  if not (c_is_ocaml_stub tokens) then []
  else
    let is_call stop =
      let rec next j = if j < n && is_space text.[j] then next (j + 1) else j in
      let j = next stop in
      j < n && text.[j] = '('
    in
    let is_enter word =
      String.equal word "caml_enter_blocking_section"
      || String.equal word "caml_enter_blocking_section_no_pending"
    in
    let rec go depth enter_line acc = function
      | [] ->
          let acc =
            if depth > 0 then
              (enter_line, "unclosed caml_enter_blocking_section") :: acc
            else acc
          in
          List.rev acc
      | (start, word, stop) :: rest ->
          if is_enter word && is_call stop then
            let line = line_of text start in
            let acc =
              if depth > 0 then
                (line, "nested caml_enter_blocking_section") :: acc
              else acc
            in
            go (depth + 1) (if depth = 0 then line else enter_line) acc rest
          else if
            String.equal word "caml_leave_blocking_section" && is_call stop
          then
            if depth = 0 then
              go 0 enter_line
                ((line_of text start, "unmatched caml_leave_blocking_section")
                :: acc)
                rest
            else go (depth - 1) enter_line acc rest
          else if depth > 0 then
            let acc =
              if c_forbidden_in_blocking word then
                (line_of text start, word ^ " inside blocking section") :: acc
              else acc
            in
            go depth enter_line acc rest
          else
            let acc =
              if is_call stop && List.mem word c_blocking_calls then
                (line_of text start, word ^ " outside blocking section") :: acc
              else acc
            in
            go depth enter_line acc rest
    in
    go 0 0 [] tokens

let read path = In_channel.with_open_bin path In_channel.input_all
let is_dir path = Sys.file_exists path && Sys.is_directory path

let active_dirs () =
  let parked = parked_of_dune (read (lib / "dune")) in
  List.filter
    (fun name ->
      name <> ""
      && name.[0] <> '.'
      && is_dir (lib / name)
      && (not (List.mem name legacy))
      && not (List.mem name parked))
    (List.sort String.compare (Array.to_list (Sys.readdir lib)))

let rec files_under dir =
  List.concat_map
    (fun name ->
      let path = dir / name in
      if name <> "" && name.[0] = '.' then []
      else if is_dir path then
        if String.equal name "third_party" then [] else files_under path
      else [ path ])
    (List.sort String.compare (Array.to_list (Sys.readdir dir)))

let libraries_under ~dir folder =
  List.concat_map
    (fun path ->
      if String.equal (Filename.basename path) "dune" then
        libraries_of_dune ~dir (read path)
      else [])
    (files_under folder)

let active_libraries () =
  List.concat_map (fun dir -> libraries_under ~dir (lib / dir)) (active_dirs ())

let no_violation violations () =
  Alcotest.(check (list string)) "no violation" [] violations

let scan ~suffixes check =
  List.concat_map
    (fun dir ->
      List.concat_map
        (fun path ->
          if
            List.exists
              (fun suffix -> Filename.check_suffix path suffix)
              suffixes
          then
            List.map
              (fun (line, name) -> Printf.sprintf "%s:%d: %s" path line name)
              (check (read path))
          else [])
        (files_under (lib / dir)))
    (active_dirs ())

let each_active_folder_with_code_has_a_library () =
  let missing =
    List.filter
      (fun dir ->
        List.exists
          (fun path -> Filename.check_suffix path ".ml")
          (files_under (lib / dir))
        && not
             (List.exists
                (fun library -> String.equal library.dir dir)
                (active_libraries ())))
      (active_dirs ())
  in
  Alcotest.(check (list string)) "folders with no library" [] missing;
  Alcotest.(check bool)
    "at least one active layered library" true
    (active_libraries () <> [])

let repository_cases =
  [
    Alcotest.test_case "each active layered folder with code has a library"
      `Quick each_active_folder_with_code_has_a_library;
    Alcotest.test_case "the layered libraries form no dependency cycle" `Quick
      (fun () -> no_violation (cycles (active_libraries ())) ());
    Alcotest.test_case "no layered library depends on a forbidden library"
      `Quick (fun () ->
        no_violation (forbidden_dependencies (active_libraries ())) ());
    Alcotest.test_case "only the named libraries use each leaf dependency"
      `Quick (fun () ->
        no_violation (misplaced_leaf_dependencies (active_libraries ())) ());
    Alcotest.test_case "the TOML and XML readers depend on no library" `Quick
      (fun () -> no_violation (impure_readers (active_libraries ())) ());
    Alcotest.test_case "no plugin library depends on another plugin library"
      `Quick (fun () -> no_violation (plugin_edges (active_libraries ())) ());
    Alcotest.test_case "no layered OCaml module reads ambient process state"
      `Quick (fun () ->
        no_violation (scan ~suffixes:[ ".ml" ] ocaml_ambient) ());
    Alcotest.test_case "no layered C file calls an ambient process function"
      `Quick (fun () ->
        no_violation (scan ~suffixes:[ ".c"; ".h" ] c_ambient) ());
    Alcotest.test_case
      "layered C stubs release the runtime lock around blocking calls" `Quick
      (fun () -> no_violation (scan ~suffixes:[ ".c" ] c_blocking_sections) ());
  ]

let library ?public_name dir dependencies =
  { dir; name = "sinter_" ^ dir; public_name; dependencies }

let lines found = List.map fst found

let checker_cases =
  [
    Alcotest.test_case "a dune file gives each library and its dependencies"
      `Quick (fun () ->
        let found =
          libraries_of_dune ~dir:"x"
            "; a comment\n\
             (library (name sinter_x) (public_name sinter.x)\n\
            \ (libraries a (re_export b) #;(c) (select f.ml from (d !e -> \
             f.d.ml) (-> f.ml))))\n\
             #| (library (name hidden)) |#\n\
             (rule (targets y))"
        in
        Alcotest.(check (list (pair string (list string))))
          "the libraries"
          [ ("sinter_x", [ "a"; "b"; "d"; "e" ]) ]
          (List.map (fun l -> (l.name, l.dependencies)) found);
        Alcotest.(check (option string))
          "the public name" (Some "sinter.x")
          (Option.bind (List.nth_opt found 0) (fun l -> l.public_name)));
    Alcotest.test_case
      "a library takes its name from its public name and may sit in a subdir"
      `Quick (fun () ->
        Alcotest.(check (list (pair string (list string))))
          "the libraries"
          [ ("sinter_y_z", [ "a" ]); ("sinter_w", [ "b" ]) ]
          (List.map
             (fun l -> (l.name, l.dependencies))
             (libraries_of_dune ~dir:"x"
                "(library (public_name sinter.y.z) (libraries a))\n\
                 (subdir sub (subdir deeper (library (name sinter_w) \
                 (libraries b))))\n\
                 (library (modes native))")));
    Alcotest.test_case "the nested dune files of a folder give their libraries"
      `Quick (fun () ->
        Fixture.with_temporary_folder (fun folder ->
            let write path text =
              Out_channel.with_open_bin path (fun channel ->
                  Out_channel.output_string channel text)
            in
            List.iter
              (fun name -> Sys.mkdir (folder / name) 0o755)
              [ "sub"; ".hidden"; "third_party" ];
            write (folder / "dune") "(library (name sinter_x))";
            write (folder / "sub" / "dune") "(library (name sinter_x_sub))";
            write (folder / ".hidden" / "dune") "(library (name hidden))";
            write (folder / "third_party" / "dune") "(library (name vendored))";
            Alcotest.(check (list string))
              "the libraries"
              [ "sinter_x"; "sinter_x_sub" ]
              (List.map (fun l -> l.name) (libraries_under ~dir:"x" folder))));
    Alcotest.test_case "a dune block comment nests" `Quick (fun () ->
        Alcotest.(check (list string))
          "the libraries" [ "sinter_x" ]
          (List.map
             (fun l -> l.name)
             (libraries_of_dune ~dir:"x"
                "#| a #| (library (name inner)) |# (library (name outer)) |#\n\
                 (library (name sinter_x))")));
    Alcotest.test_case "a dirs stanza gives each parked folder" `Quick
      (fun () ->
        Alcotest.(check (list string))
          "the parked folders" [ "a"; "b" ]
          (parked_of_dune "(dirs :standard \\ a b)\n(library (name x))"));
    Alcotest.test_case "a dependency cycle is found by public name" `Quick
      (fun () ->
        Alcotest.(check (list string))
          "the cycles"
          [ "sinter_a -> sinter_b -> sinter_a" ]
          (cycles
             [
               library "a" [ "sinter.b" ];
               library ~public_name:"sinter.b" "b" [ "sinter_a" ];
               library "c" [ "sinter_a" ];
             ]);
        Alcotest.(check (list string))
          "no cycle" []
          (cycles [ library "a" [ "sinter_b" ]; library "b" [ "sinter_c" ] ]));
    Alcotest.test_case "the dependency rules find each violation" `Quick
      (fun () ->
        let libraries =
          [
            library "text" [ "fmt.tty"; "sinter.core"; "str" ];
            library "toml" [ "sinter_text" ];
            library "hashes" [ "digestif.c" ];
            library "paths" [ "digestif"; "unix"; "cmarkit" ];
            library "grammars" [ "sinter_wasm_engine"; "sinter.ecma_pattern" ];
            library "packs" [ "sinter_wasm_engine" ];
            library "plugin_a" [ "sinter_plugin_b" ];
            library "plugin_b" [ "sinter_text" ];
          ]
        in
        Alcotest.(check (list string))
          "the forbidden dependencies"
          [
            "lib/text depends on fmt.tty";
            "lib/text depends on sinter.core";
            "lib/text depends on str";
          ]
          (forbidden_dependencies libraries);
        Alcotest.(check int)
          "the misplaced leaf dependencies" 4
          (List.length (misplaced_leaf_dependencies libraries));
        Alcotest.(check (list string))
          "the impure readers"
          [ "lib/toml depends on sinter_text" ]
          (impure_readers libraries);
        Alcotest.(check (list string))
          "the plugin edges"
          [ "lib/plugin_a depends on lib/plugin_b" ]
          (plugin_edges libraries));
    Alcotest.test_case "the OCaml scan skips comments and literals" `Quick
      (fun () ->
        Alcotest.(check (list int))
          "the lines" [ 5; 6; 7; 8 ]
          (lines
             (ocaml_ambient
                "let a = \"Sys.getenv\" (* Sys.argv \"*)\" Unix.putenv *)\n\
                 let b = {id|Sys.chdir|} Unix.chdir|id}\n\
                 let c = '\"' let d = '\\\"' (* (* nested *) Sys.argv *)\n\
                 let e = My_sys.getenv_opt x\n\
                 let f = Sys.getenv_opt \"HOME\"\n\
                 let g = Stdlib.Sys.argv.(0)\n\
                 let h = Stdlib.exit 1\n\
                 let i = Unix._exit 1\n"));
        Alcotest.(check (list string))
          "the names" [ "Sys.getenv_opt" ]
          (List.map snd (ocaml_ambient "Sys.getenv_opt")));
    Alcotest.test_case
      "the OCaml scan joins a path across spaces, line breaks, and comments"
      `Quick (fun () ->
        Alcotest.(check (list (pair int string)))
          "the names"
          [ (1, "Sys.getenv_opt"); (3, "Sys.argv"); (4, "Sys.chdir") ]
          (ocaml_ambient
             "let a = Stdlib.Sys.\n\
             \  getenv_opt \"HOME\"\n\
              let b = Sys.(* comment *)argv\n\
              let c = Sys . chdir \"/\"\n\
              let d = Sys.argv_count + Sys. (argv)\n"));
    Alcotest.test_case "the C scan skips comments and literals" `Quick
      (fun () ->
        Alcotest.(check (list (pair int string)))
          "the calls"
          [ (4, "getenv"); (5, "system") ]
          (c_ambient
             "/* getenv(\"A\") */ const char *s = \"setenv(\";\n\
              // popen(x)\n\
              char c = '\"'; int my_getenv(void); int chdir_count;\n\
              p = getenv (\"HOME\");\n\
              system\r\n\
             \  (\"ls\");\n"));
    Alcotest.test_case "the C blocking scan accepts well-formed stubs" `Quick
      (fun () ->
        Alcotest.(check (list (pair int string)))
          "clean stub" []
          (c_blocking_sections
             "/* openat(x) */\n\
              CAMLprim value f(value d, value p) {\n\
             \  int fd = Int_val(d);\n\
             \  const char *msg = \"openat(\";\n\
             \  caml_enter_blocking_section();\n\
             \  /* caml_alloc_small(1, 0); return Val_unit; */\n\
             \  int r = openat(fd, msg, 0);\n\
             \  caml_leave_blocking_section();\n\
             \  return Val_int(r);\n\
              }\n");
        Alcotest.(check (list (pair int string)))
          "clean stub with no_pending" []
          (c_blocking_sections
             "CAMLprim value f(value d, value p) {\n\
             \  int fd = Int_val(d);\n\
             \  caml_enter_blocking_section_no_pending();\n\
             \  int r = openat(fd, \"a\", 0);\n\
             \  caml_leave_blocking_section();\n\
             \  return Val_int(r);\n\
              }\n");
        Alcotest.(check (list (pair int string)))
          "non-stub C file" []
          (c_blocking_sections
             "int helper(int fd) { return openat(fd, \"a\", 0); }\n"));
    Alcotest.test_case "the C blocking scan catches lock and heap defects"
      `Quick (fun () ->
        Alcotest.(check (list (pair int string)))
          "outside and inside violations"
          [
            (3, "openat outside blocking section");
            (4, "write outside blocking section");
            (6, "Int_val inside blocking section");
            (7, "caml_alloc_small inside blocking section");
            (8, "Field inside blocking section");
            (9, "Store_field inside blocking section");
            (10, "Double_field inside blocking section");
            (11, "Val_int inside blocking section");
            (12, "CAMLreturn inside blocking section");
            (13, "goto inside blocking section");
            (14, "longjmp inside blocking section");
            (15, "return inside blocking section");
          ]
          (c_blocking_sections
             "#include <caml/mlvalues.h>\n\
              value f(value d, value x) {\n\
             \  int a = openat(0, \"x\", 0);\n\
             \  write(a, \"y\", 1);\n\
             \  caml_enter_blocking_section();\n\
             \  int fd = Int_val(d);\n\
             \  caml_alloc_small(1, 0);\n\
             \  Field(d, 0);\n\
             \  Store_field(d, 0, x);\n\
             \  Double_field(d, 0);\n\
             \  Val_int(fd);\n\
             \  CAMLreturn(d);\n\
             \  goto out;\n\
             \  longjmp(env, 1);\n\
             \  return d;\n\
             \  caml_leave_blocking_section();\n\
              }\n");
        Alcotest.(check (list (pair int string)))
          "unbalanced blocking sections"
          [
            (2, "unmatched caml_leave_blocking_section");
            (4, "nested caml_enter_blocking_section");
            (3, "unclosed caml_enter_blocking_section");
          ]
          (c_blocking_sections
             "CAMLprim value g(value d) {\n\
             \  caml_leave_blocking_section();\n\
             \  caml_enter_blocking_section();\n\
             \  caml_enter_blocking_section();\n\
             \  caml_leave_blocking_section();\n\
              }\n");
        Alcotest.(check (list (pair int string)))
          "unbalanced and forbidden with no_pending"
          [
            (3, "Int_val inside blocking section");
            (4, "nested caml_enter_blocking_section");
            (2, "unclosed caml_enter_blocking_section");
          ]
          (c_blocking_sections
             "CAMLprim value h(value d) {\n\
             \  caml_enter_blocking_section_no_pending();\n\
             \  int fd = Int_val(d);\n\
             \  caml_enter_blocking_section_no_pending();\n\
             \  caml_leave_blocking_section();\n\
              }\n"));
  ]

let tests = checker_cases @ repository_cases
