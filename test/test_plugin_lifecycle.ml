(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_dataflow
module Path = Sinter_paths.Path
module Path_set = Sinter_paths.Path_set
module Json = Sinter_json
module Kw = Sinter_identifiers.Kind_word
module Object = Sinter_ontology.Object
module Content_id = Sinter_ontology.Content_id
module Citation = Sinter_ontology.Citation
module Store_fs = Sinter_file_read.Store_fs
module Historical_paths = Sinter_plugin_lifecycle.Historical_paths
module Successors = Sinter_plugin_lifecycle.Successors
module Retired_findings = Sinter_plugin_lifecycle.Retired_findings
module Cycle_findings = Sinter_plugin_lifecycle.Cycle_findings

module Deleted_decision_findings =
  Sinter_plugin_lifecycle.Deleted_decision_findings

module Lifecycle_node = Sinter_plugin_lifecycle.Lifecycle_node
module Gen = QCheck2.Gen
module Posix_run = Run.Make (Store_fs.Posix)

let property ?(count = 200) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> Alcotest.failf "invalid UTF-8 text: %S" s

let unwrap_some msg = function
  | Some x -> x
  | None -> Alcotest.failf "expected Some: %s" msg

let unwrap_ok msg = function
  | Ok x -> x
  | Error _ -> Alcotest.failf "expected Ok: %s" msg

let slot s = unwrap_some ("slot " ^ s) (Slot_name.of_text (text s))
let path s = unwrap_ok ("path " ^ s) (Path.of_text (text s))
let subject_of s = unwrap_ok ("subject " ^ s) (Subject.of_text (text s))
let stream s = unwrap_some ("stream " ^ s) (Stream_name.of_string s)
let node_name s = unwrap_some ("node " ^ s) (Node_name.of_string s)
let head = slot "head"
let base_slot = slot "base"
let position line column = { Lines.line; column }

let location_at file ~line ~column =
  unwrap_ok "location"
    (Location.of_positions (path file) ~start:(position line column)
       ~after:(position line (column + 1)))

let jstr s = Json.string (text s)
let jint n = unwrap_some "json int" (Json.integer n)
let jbool = Json.boolean
let jarr = Json.array

let jobj pairs =
  unwrap_some "json object"
    (Json.object_ (List.map (fun (k, v) -> (text k, v)) pairs))

let historical members =
  unwrap_ok
    ("historical-paths " ^ String.concat ", " members)
    (Historical_paths.of_texts (List.map text members))

let assert_invalid_arg ~expected msg f =
  match f () with
  | exception Invalid_argument actual ->
      Alcotest.(check string) msg expected actual
  | _ -> Alcotest.failf "expected Invalid_argument: %s" msg

let class_str f = Text.encode (Class_slug.to_text (Finding_parts.class_slug f))
let subject_str f = Text.encode (Subject.to_text (Finding_parts.subject f))

let start_of f =
  Option.bind (Finding_parts.location f) (fun l ->
      Option.map
        (fun (p : Lines.position) -> (p.line, p.column))
        (Location.start l))

let path_of f =
  Option.map
    (fun l -> Text.encode (Path.to_text (Location.path l)))
    (Finding_parts.location f)

let check_common ~cls ~tree f =
  Alcotest.(check string) "finding class" cls (class_str f);
  Alcotest.(check (option string))
    "finding tree"
    (Some (Text.encode (Slot_name.to_text tree)))
    (Option.map
       (fun s -> Text.encode (Slot_name.to_text s))
       (Finding_parts.tree f));
  Alcotest.(check bool) "finding has no mark" true (Finding_parts.mark f = None);
  Alcotest.(check bool)
    "finding has no related message" true
    (Finding_parts.related f = []);
  Alcotest.(check bool)
    "finding message is not empty" true
    (Text.length (Message.to_text (Finding_parts.message f)) > 0)

let is_sorted_by compare xs =
  let rec go = function
    | a :: (b :: _ as rest) -> compare a b <= 0 && go rest
    | _ -> true
  in
  go xs

let subject_compare a b = Text.compare (text a) (text b)

let shuffle_with keys xs =
  let n = List.length keys in
  List.mapi (fun i x -> (List.nth keys (i mod max n 1), i, x)) xs
  |> List.sort (fun (k1, i1, _) (k2, i2, _) ->
      match Int.compare k1 k2 with 0 -> Int.compare i1 i2 | c -> c)
  |> List.map (fun (_, _, x) -> x)

let bool_of key = function
  | Json.Boolean b -> b
  | _ -> Alcotest.failf "member %s is not a boolean" key

let bool_member key v = bool_of key (Set_vectors.member key v)

let bool_member_opt key v =
  Option.map (bool_of key) (Set_vectors.member_opt key v)

let string_member key v =
  Text.encode (Set_vectors.to_text (Set_vectors.member key v))

let int_member key v = Set_vectors.to_int (Set_vectors.member key v)
let list_member key v = Set_vectors.elements (Set_vectors.member key v)
let kind_word s = unwrap_some ("kind word " ^ s) (Kw.of_string s)

let citation_kind = function
  | "cites" -> Citation.Cites
  | "satisfies" -> Citation.Satisfies
  | "verifies" -> Citation.Verifies
  | "refines" -> Citation.Refines
  | "supersedes" -> Citation.Supersedes
  | s -> Alcotest.failf "unknown edge kind %S" s

let citation_kind_string = function
  | Citation.Cites -> "cites"
  | Citation.Satisfies -> "satisfies"
  | Citation.Verifies -> "verifies"
  | Citation.Refines -> "refines"
  | Citation.Supersedes -> "supersedes"

let historical_member v =
  let members =
    List.map
      (fun m -> Text.encode (Set_vectors.to_text m))
      (list_member "historical-paths" v)
  in
  historical members

let lifecycle_vectors = Set_vectors.read "lifecycle"

(* @verifies lifecycle#{successors-vector@r1, give-successors@r1}
   Each vector lists the declared items of a tree with their in-force states
   and the fitting supersedes edges with their effective states. The test
   builds Successors.compute over 0-based indexes, asks Successors.of_item for
   the target, checks that Successors.has_successor agrees, and compares the
   1-based successor indexes in increasing order with the vector. *)
let successors_group =
  Set_vectors.group lifecycle_vectors ~name:"successors"
    ~form:"#successors-vector@r1" (fun vector ->
      let items = list_member "items" vector.input in
      List.iter
        (fun item ->
          ignore (kind_word (string_member "kind" item));
          ignore (string_member "name" item))
        items;
      let in_force = Array.of_list (List.map (bool_member "in-force") items) in
      let edges =
        List.map
          (fun e ->
            {
              Successors.source = int_member "source" e - 1;
              cited = int_member "cited" e - 1;
              effective = bool_member "effective" e;
            })
          (list_member "edges" vector.input)
      in
      let graph = Successors.compute ~in_force ~edges in
      let target = int_member "target" vector.input - 1 in
      let found = Successors.of_item graph target in
      Alcotest.(check bool)
        "has_successor agrees with of_item" (found <> [])
        (Successors.has_successor graph target);
      {
        Set_vectors.result = None;
        values =
          Set_vectors.object_
            [
              ( "successors",
                Json.array
                  (List.map (fun i -> Set_vectors.integer (i + 1)) found) );
            ];
      })

let retired_edge_of_json e : Retired_findings.edge =
  let source : Retired_findings.source =
    match string_member "source-kind" e with
    | "declared" -> Declared { in_force = bool_member "source-in-force" e }
    | "example" -> Example { parent_in_force = bool_member "source-in-force" e }
    | "other" ->
        Alcotest.(check (option bool))
          "an other source has no source-in-force" None
          (bool_member_opt "source-in-force" e);
        Other
    | s -> Alcotest.failf "unknown source kind %S" s
  in
  let cited : Retired_findings.cited =
    match string_member "cited-kind" e with
    | "declared" ->
        Cited_declared
          {
            in_force = bool_member "cited-in-force" e;
            has_successor = bool_member "cited-has-successor" e;
          }
    | "external" -> Cited_other
    | s -> Alcotest.failf "unknown cited kind %S" s
  in
  {
    kind = citation_kind (string_member "kind" e);
    fits = bool_member "fits" e;
    source;
    cited;
    path = path (string_member "path" e);
    subject = subject_of (string_member "subject" e);
    location = None;
  }

(* @verifies lifecycle#{retired-vector@r1, give-retired-findings@r1, historical-paths@r1}
   Each vector lists citation edges with their kinds, fit, source kinds, cited
   items, files, and subjects, and a historical-paths binding. The test
   validates the binding with Historical_paths.of_texts, runs
   Retired_findings.compute, checks the class, tree, mark, and related messages
   of each finding, and compares each subject and ackable value in code point
   order with the vector. *)
let retired_group =
  Set_vectors.group lifecycle_vectors ~name:"retired" ~form:"#retired-vector@r1"
    (fun vector ->
      let historical_paths = historical_member vector.input in
      let edges =
        List.map retired_edge_of_json (list_member "edges" vector.input)
      in
      let findings =
        Retired_findings.compute ~tree:head ~historical_paths edges
      in
      List.iter (check_common ~cls:"retired" ~tree:head) findings;
      {
        Set_vectors.result = None;
        values =
          Set_vectors.object_
            [
              ( "findings",
                Json.array
                  (List.map
                     (fun f ->
                       Set_vectors.object_
                         [
                           ("ackable", Json.boolean (Finding_parts.ackable f));
                           ("subject", Set_vectors.string (subject_str f));
                         ])
                     findings) );
            ];
      })

(* @verifies lifecycle#{cycles-vector@r1, give-cycle-findings@r1, historical-paths@r1}
   Each vector lists declared items with their names, content IDs, files, and
   declaration positions, and supersedes and refines edges with their fit. The
   test checks that each content ID carries the kind word of its item, runs
   Cycle_findings.compute with a location at each declaration position, and
   compares the subject, path, line, and column of each cycle finding in code
   point order with the vector. *)
let cycles_group =
  Set_vectors.group lifecycle_vectors ~name:"cycles" ~form:"#cycles-vector@r1"
    (fun vector ->
      let historical_paths = historical_member vector.input in
      let items =
        Array.of_list
          (List.map
             (fun item ->
               let kind = string_member "kind" item in
               ignore (kind_word kind);
               let id =
                 unwrap_some "content ID"
                   (Content_id.of_string (string_member "id" item))
               in
               Alcotest.(check string)
                 "content ID kind word" kind (Content_id.kind_word id);
               let file = string_member "path" item in
               {
                 Cycle_findings.name =
                   Set_vectors.to_text (Set_vectors.member "name" item);
                 path = path file;
                 location =
                   Some
                     (location_at file ~line:(int_member "line" item)
                        ~column:(int_member "column" item));
               })
             (list_member "items" vector.input))
      in
      let edges =
        List.map
          (fun e ->
            {
              Cycle_findings.kind = citation_kind (string_member "kind" e);
              fits = bool_member "fits" e;
              source = int_member "source" e - 1;
              cited = int_member "cited" e - 1;
            })
          (list_member "edges" vector.input)
      in
      let findings =
        Cycle_findings.compute ~tree:head ~historical_paths items edges
      in
      List.iter (check_common ~cls:"cycle" ~tree:head) findings;
      {
        Set_vectors.result = None;
        values =
          Set_vectors.object_
            [
              ( "findings",
                Json.array
                  (List.map
                     (fun f ->
                       let line, column =
                         unwrap_some "cycle finding start" (start_of f)
                       in
                       Set_vectors.object_
                         [
                           ("column", Set_vectors.integer column);
                           ("line", Set_vectors.integer line);
                           ( "path",
                             Set_vectors.string
                               (unwrap_some "cycle finding path" (path_of f)) );
                           ("subject", Set_vectors.string (subject_str f));
                         ])
                     findings) );
            ];
      })

let deleted_item_of_json item =
  let set =
    Option.map
      (fun v -> Text.encode (Set_vectors.to_text v))
      (Set_vectors.member_opt "set" item)
  in
  (match set with
  | None | Some "shared" -> ()
  | Some s ->
      Alcotest.(check bool)
        "a name set is shared, a design set, or a specification set" true
        (String.starts_with ~prefix:"design:" s
        || String.starts_with ~prefix:"spec:" s));
  {
    Deleted_decision_findings.kind = kind_word (string_member "kind" item);
    name = Set_vectors.to_text (Set_vectors.member "name" item);
    in_shared_set = set = Some "shared";
  }

(* @verifies lifecycle#{deleted-decisions-vector@r1, give-deleted-decision-findings@r1, historical-paths@r1}
   Each vector lists the declared items of a base tree and a target tree with
   their kinds, names, and name sets, and a historical-paths binding. The test
   validates the binding, runs Deleted_decision_findings.compute with shared
   set membership from each set member, checks that each finding has no
   location and is not ackable, and compares the subjects in code point order
   with the vector. The vector with the binding ** expects its finding, and
   the node test checks the same rule through the node. *)
let deleted_decisions_group =
  Set_vectors.group lifecycle_vectors ~name:"deleted-decisions"
    ~form:"#deleted-decisions-vector@r1" (fun vector ->
      ignore (historical_member vector.input);
      let base =
        List.map deleted_item_of_json (list_member "base" vector.input)
      in
      let tree_items =
        List.map deleted_item_of_json (list_member "tree" vector.input)
      in
      let findings =
        Deleted_decision_findings.compute ~tree:head ~base ~tree_items
      in
      List.iter
        (fun f ->
          check_common ~cls:"deleted-decision" ~tree:head f;
          Alcotest.(check bool)
            "deleted-decision finding has no location" true
            (Finding_parts.location f = None);
          Alcotest.(check bool)
            "deleted-decision finding is not ackable" false
            (Finding_parts.ackable f))
        findings;
      {
        Set_vectors.result = None;
        values =
          Set_vectors.object_
            [
              ( "findings",
                Json.array
                  (List.map
                     (fun f -> Set_vectors.string (subject_str f))
                     findings) );
            ];
      })

let lifecycle_vector_groups =
  [ successors_group; retired_group; cycles_group; deleted_decisions_group ]

let is_sinter_internal p =
  match Path.segments p with
  | first :: _ :: _ -> String.equal (Text.encode first) ".sinter"
  | _ -> false

(* @verifies lifecycle#historical-paths@r1
   The test checks that the empty binding and an empty member list mark no
   file, that globs, trailing slashes, and negated members decide membership,
   that a file under .sinter/ is never historical, and that invalid globs,
   repeated members, and member lists without a plain member give their
   errors. *)
let test_historical_paths_unit () =
  let check_hist msg binding file expected =
    Alcotest.(check bool)
      msg expected
      (Historical_paths.is_historical binding (path file))
  in
  check_hist "the empty binding holds no file" Historical_paths.empty
    "docs/a.md" false;
  check_hist "the empty binding holds no .sinter file" Historical_paths.empty
    ".sinter/a.toml" false;
  let none = historical [] in
  check_hist "an empty member list holds no file" none "docs/a.md" false;
  let archive = historical [ "docs/archive/**" ] in
  check_hist "a file under the glob is historical" archive "docs/archive/log.md"
    true;
  check_hist "a nested file under the glob is historical" archive
    "docs/archive/2026/log.md" true;
  check_hist "a file outside the glob is not historical" archive "docs/log.md"
    false;
  check_hist "the directory name alone does not match a trailing **" archive
    "docs/archive" false;
  let negated = historical [ "docs/archive/**"; "!docs/archive/live.md" ] in
  check_hist "a negated member keeps a live file" negated "docs/archive/live.md"
    false;
  check_hist "a negated member keeps other archive files historical" negated
    "docs/archive/log.md" true;
  let slash = historical [ "docs/old/"; "notes/*.md" ] in
  check_hist "a trailing slash holds the files below it" slash
    "docs/old/guide.md" true;
  check_hist "a star matches within one segment" slash "notes/v1.md" true;
  check_hist "a star does not cross a slash" slash "notes/sub/v1.md" false;
  let everything = historical [ "**" ] in
  check_hist "** holds an ordinary file" everything "src/a.ml" true;
  check_hist "a file directly under .sinter is not historical" everything
    ".sinter/config.toml" false;
  check_hist "a nested file under .sinter is not historical" everything
    ".sinter/ledger/a.json" false;
  check_hist "a one-segment file named .sinter is historical" everything
    ".sinter" true;
  check_hist "a .sinter segment that is not the first is historical" everything
    "docs/.sinter/a.md" true;
  check_hist "a first segment that only starts with .sinter is historical"
    everything ".sinter-old/a.md" true;
  let explicit = historical [ ".sinter/**"; "docs/**" ] in
  check_hist "an explicit .sinter glob still marks no .sinter file" explicit
    ".sinter/a.md" false;
  check_hist "the other member of the same binding applies" explicit "docs/a.md"
    true;
  (match Historical_paths.of_texts [ text "a/**"; text "b/[x]" ] with
  | Error (Historical_paths.Invalid_glob { member; _ }) ->
      Alcotest.(check int) "the invalid glob names member 2" 2 member
  | _ -> Alcotest.fail "an invalid glob gives Invalid_glob");
  (match Historical_paths.of_texts [ text "a//b" ] with
  | Error (Historical_paths.Invalid_glob _) -> ()
  | _ -> Alcotest.fail "an empty part gives Invalid_glob");
  (match Historical_paths.of_texts [ text "docs/**"; text "docs/**" ] with
  | Error
      (Historical_paths.Invalid_path_set
         (Path_set.Repeated_member { first; second })) ->
      Alcotest.(check (pair int int)) "repeated members" (1, 2) (first, second)
  | _ -> Alcotest.fail "a repeated member gives Repeated_member");
  (match Historical_paths.of_texts [ text "!docs/**" ] with
  | Error (Historical_paths.Invalid_path_set Path_set.No_plain_member) -> ()
  | _ -> Alcotest.fail "only negated members give No_plain_member");
  let valid =
    unwrap_ok "valid path set"
      (Path_set.validate
         (unwrap_ok "path set"
            (Path_set.of_texts
               [ text "docs/archive/**"; text "!docs/archive/live.md" ])))
  in
  let of_set = Historical_paths.of_path_set valid in
  List.iter
    (fun file ->
      Alcotest.(check bool)
        ("of_path_set agrees with of_texts on " ^ file)
        (Historical_paths.is_historical negated (path file))
        (Historical_paths.is_historical of_set (path file)))
    [ "docs/archive/live.md"; "docs/archive/log.md"; "docs/a.md" ];
  let all_set =
    Historical_paths.of_path_set
      (unwrap_ok "valid ** set"
         (Path_set.validate
            (unwrap_ok "** set" (Path_set.of_texts [ text "**" ]))))
  in
  check_hist "of_path_set also excludes .sinter files" all_set ".sinter/a.md"
    false;
  check_hist "of_path_set holds other files" all_set "a.md" true

let glob_pool =
  [|
    "**";
    "docs/**";
    "!docs/**";
    "docs/*.md";
    "!docs/live.md";
    ".sinter/**";
    "*";
    "src/";
    "a/[b]";
    "!**";
    "notes/**/*.md";
    "x**y";
  |]

let path_pool =
  [|
    "docs/a.md";
    "docs/live.md";
    "docs/sub/b.md";
    ".sinter/config.toml";
    ".sinter";
    "src/main.ml";
    "notes/2026/v1.md";
    "README.md";
    "a/b";
    "src/.sinter/x";
  |]

(* @verifies lifecycle#historical-paths@r1
   For generated member lists and paths, the test checks that
   Historical_paths.of_texts accepts exactly the valid path sets and that
   is_historical equals path set membership without the files under .sinter/. *)
let prop_historical_paths =
  property ~count:300 ~name:"historical-paths follows path-set membership"
    ~print:(fun (ms, ps) ->
      Printf.sprintf "members=[%s] paths=[%s]" (String.concat "; " ms)
        (String.concat "; " ps))
    (Gen.pair
       (Gen.list_size (Gen.int_range 0 4) (Gen.oneof_array glob_pool))
       (Gen.list_size (Gen.int_range 1 5) (Gen.oneof_array path_pool)))
    (fun (members, paths) ->
      let texts = List.map text members in
      match (Path_set.of_texts texts, Historical_paths.of_texts texts) with
      | Error _, Error (Historical_paths.Invalid_glob _) -> true
      | Error _, _ -> false
      | Ok set, result -> (
          match (Path_set.validate set, result) with
          | Error _, Error (Historical_paths.Invalid_path_set _) -> true
          | Error _, _ -> false
          | Ok valid, Ok binding ->
              List.for_all
                (fun file ->
                  let p = path file in
                  Historical_paths.is_historical binding p
                  = (Path_set.mem valid p && not (is_sinter_internal p)))
                paths
          | Ok _, Error _ -> false))

let edge ?(effective = true) source cited =
  { Successors.source; cited; effective }

let successors_of ~in_force edges item =
  Successors.of_item (Successors.compute ~in_force ~edges) item

let reference_successors ~in_force ~(edges : Successors.edge list) x =
  if in_force.(x) then []
  else begin
    let n = Array.length in_force in
    let visited = Array.make n false in
    let found = Array.make n false in
    let stack = ref [ x ] in
    visited.(x) <- true;
    while !stack <> [] do
      match !stack with
      | [] -> ()
      | u :: rest ->
          stack := rest;
          List.iter
            (fun (e : Successors.edge) ->
              if e.effective && e.cited = u then
                if in_force.(e.source) then found.(e.source) <- true
                else if not visited.(e.source) then begin
                  visited.(e.source) <- true;
                  stack := e.source :: !stack
                end)
            edges
    done;
    List.filter (fun i -> found.(i)) (List.init n Fun.id)
  end

(* @verifies lifecycle#give-successors@r1
   The test checks chains, forks, diamonds, self-replacement, ineffective
   edges, in-force targets, retired intermediate items, in-force cycles, a long
   chain, and the Invalid_argument preconditions of compute, of_item, and
   has_successor. *)
let test_successors_unit () =
  let check msg expected ~in_force edges item =
    Alcotest.(check (list int))
      msg expected
      (successors_of ~in_force edges item)
  in
  check "one effective edge gives its source" [ 1 ] ~in_force:[| false; true |]
    [ edge 1 0 ]
    0;
  check "an ineffective edge gives nothing" [] ~in_force:[| false; true |]
    [ edge ~effective:false 1 0 ]
    0;
  check "a chain through a retired item reaches the in-force end" [ 2 ]
    ~in_force:[| false; false; true |]
    [ edge 1 0; edge 2 1 ]
    0;
  check "a chain stops at the first in-force item" [ 1 ]
    ~in_force:[| false; true; true |]
    [ edge 1 0; edge 2 1 ]
    0;
  check "a fork gives both sources in increasing order" [ 1; 3 ]
    ~in_force:[| false; true; false; true |]
    [ edge 3 0; edge 1 0 ]
    0;
  check "a diamond gives the final item once" [ 3 ]
    ~in_force:[| false; false; false; true |]
    [ edge 1 0; edge 2 0; edge 3 1; edge 3 2 ]
    0;
  check "a retired item that replaces itself has no successor" []
    ~in_force:[| false |]
    [ edge 0 0 ]
    0;
  check "a retired two-item cycle has no successor" []
    ~in_force:[| false; false |]
    [ edge 0 1; edge 1 0 ]
    0;
  check "a retired cycle with an exit reaches the exit" [ 2 ]
    ~in_force:[| false; false; true |]
    [ edge 0 1; edge 1 0; edge 2 1 ]
    0;
  check "an in-force item has no successor" [] ~in_force:[| true; true |]
    [ edge 1 0 ]
    0;
  check "an edge into an in-force cycle stops at the entry item" [ 1 ]
    ~in_force:[| false; true; true |]
    [ edge 1 0; edge 2 1; edge 1 2 ]
    0;
  check "an edge in the other direction gives nothing" []
    ~in_force:[| false; true |]
    [ edge 0 1 ]
    0;
  check "a duplicate edge gives the successor once" [ 1 ]
    ~in_force:[| false; true |]
    [ edge 1 0; edge 1 0 ]
    0;
  check "an effective edge beside an ineffective duplicate counts" [ 1 ]
    ~in_force:[| false; true |]
    [ edge ~effective:false 1 0; edge 1 0 ]
    0;
  let graph =
    Successors.compute ~in_force:[| false; true; false |] ~edges:[ edge 1 0 ]
  in
  Alcotest.(check bool)
    "has_successor is true for a replaced item" true
    (Successors.has_successor graph 0);
  Alcotest.(check bool)
    "has_successor is false for an in-force item" false
    (Successors.has_successor graph 1);
  Alcotest.(check bool)
    "has_successor is false for a deprecated item" false
    (Successors.has_successor graph 2);
  let n = 100_000 in
  let in_force = Array.init n (fun i -> i = n - 1) in
  let chain = List.init (n - 1) (fun i -> edge (i + 1) i) in
  check "a long chain of retired items reaches its in-force end"
    [ n - 1 ]
    ~in_force chain 0;
  let expected_index_msg =
    "Successors: an item index is outside the declared items"
  in
  assert_invalid_arg ~expected:expected_index_msg
    "compute with a source past the end" (fun () ->
      Successors.compute ~in_force:[| false |] ~edges:[ edge 1 0 ]);
  assert_invalid_arg ~expected:expected_index_msg
    "compute with a negative cited index" (fun () ->
      Successors.compute ~in_force:[| false |] ~edges:[ edge 0 (-1) ]);
  assert_invalid_arg ~expected:expected_index_msg
    "compute with an ineffective edge out of range" (fun () ->
      Successors.compute ~in_force:[| false |]
        ~edges:[ edge ~effective:false 0 5 ]);
  assert_invalid_arg ~expected:expected_index_msg "of_item past the end"
    (fun () -> Successors.of_item graph 3);
  assert_invalid_arg ~expected:expected_index_msg "of_item before the start"
    (fun () -> Successors.of_item graph (-1));
  assert_invalid_arg ~expected:expected_index_msg "has_successor past the end"
    (fun () -> Successors.has_successor graph 3);
  assert_invalid_arg ~expected:expected_index_msg
    "has_successor before the start" (fun () ->
      Successors.has_successor graph (-1));
  let empty = Successors.compute ~in_force:[||] ~edges:[] in
  assert_invalid_arg ~expected:expected_index_msg "of_item on an empty tree"
    (fun () -> Successors.of_item empty 0)

let gen_successor_graph =
  Gen.(
    int_range 1 8 >>= fun n ->
    pair
      (array_size (return n) bool)
      (list_size (int_range 0 16)
         (map3
            (fun source cited effective ->
              { Successors.source; cited; effective })
            (int_range 0 (n - 1))
            (int_range 0 (n - 1))
            bool)))

let print_successor_graph (in_force, edges) =
  Printf.sprintf "in_force=[%s] edges=[%s]"
    (String.concat ";" (Array.to_list (Array.map string_of_bool in_force)))
    (String.concat ";"
       (List.map
          (fun (e : Successors.edge) ->
            Printf.sprintf "%d->%d%s" e.source e.cited
              (if e.effective then "" else "(x)"))
          edges))

(* @verifies lifecycle#give-successors@r1
   For generated trees, the test checks that Successors.of_item equals a
   reference search over effective direct replacements through retired
   intermediate items, gives in-force items in strictly increasing order, and
   agrees with has_successor. *)
let prop_successors_reference =
  property ~count:500 ~name:"successors equal the reference search"
    ~print:print_successor_graph gen_successor_graph (fun (in_force, edges) ->
      let graph = Successors.compute ~in_force ~edges in
      List.for_all
        (fun x ->
          let found = Successors.of_item graph x in
          found = reference_successors ~in_force ~edges x
          && List.for_all (fun s -> in_force.(s)) found
          && is_sorted_by (fun a b -> if a < b then -1 else 1) found
          && Successors.has_successor graph x = (found <> []))
        (List.init (Array.length in_force) Fun.id))

(* @verifies lifecycle#give-successors@r1
   For generated trees, the test checks that reversing, duplicating, and
   adding ineffective copies of the edges does not change any successor
   list. *)
let prop_successors_edge_order =
  property ~count:300 ~name:"successors ignore edge order and duplicates"
    ~print:print_successor_graph gen_successor_graph (fun (in_force, edges) ->
      let g1 = Successors.compute ~in_force ~edges in
      let g2 =
        Successors.compute ~in_force
          ~edges:
            (List.rev edges @ edges
            @ List.map
                (fun (e : Successors.edge) -> { e with effective = false })
                edges)
      in
      List.for_all
        (fun x -> Successors.of_item g1 x = Successors.of_item g2 x)
        (List.init (Array.length in_force) Fun.id))

let retired_edge ?(kind = Citation.Cites) ?(fits = true) ?(file = "docs/a.md")
    ?location ~source ~cited subject : Retired_findings.edge =
  {
    kind;
    fits;
    source;
    cited;
    path = path file;
    subject = subject_of subject;
    location;
  }

let retired_cited ?(has_successor = true) () =
  Retired_findings.Cited_declared { in_force = false; has_successor }

let declared_in_force = Retired_findings.Declared { in_force = true }
let example_in_force = Retired_findings.Example { parent_in_force = true }

let retired_summary findings =
  List.map (fun f -> (subject_str f, Finding_parts.ackable f)) findings

let retired_of ?(historical_paths = Historical_paths.empty) edges =
  Retired_findings.compute ~tree:head ~historical_paths edges

let decl_subject =
  "req:00000000000000000000000000000001 cites \
   pin:00000000000000000000000000000002"

let example_subject =
  "example:00000000000000000000000000000003 cites \
   pin:00000000000000000000000000000002"

let site_subject = "docs/a.md@L3C1"

(* @verifies lifecycle#give-retired-findings@r1
   The test checks each edge kind for declared, example, and site sources, the
   unfitting, in-force, external, retired-source, and historical edges that
   give no finding, the ackable rule, the grouping of duplicate canonical edges
   with its location rule, the order of subjects, and the parts of each
   finding. *)
let test_retired_unit () =
  let one msg expected edges =
    Alcotest.(check (list (pair string bool)))
      msg expected
      (retired_summary (retired_of edges))
  in
  List.iter
    (fun kind ->
      let k = citation_kind_string kind in
      one
        ("a declared source with " ^ k ^ " gives a finding")
        [ (decl_subject, false) ]
        [
          retired_edge ~kind ~source:declared_in_force ~cited:(retired_cited ())
            decl_subject;
        ];
      one
        ("a site source with " ^ k ^ " gives a finding")
        [ (site_subject, false) ]
        [
          retired_edge ~kind ~source:Retired_findings.Other
            ~cited:(retired_cited ()) site_subject;
        ];
      one
        ("an example source with " ^ k ^ " gives "
        ^ if kind = Citation.Cites then "a finding" else "no finding")
        (if kind = Citation.Cites then [ (example_subject, false) ] else [])
        [
          retired_edge ~kind ~source:example_in_force ~cited:(retired_cited ())
            example_subject;
        ])
    [ Citation.Cites; Citation.Satisfies; Citation.Verifies; Citation.Refines ];
  List.iter
    (fun (source, subject) ->
      one "a supersedes edge gives no finding" []
        [
          retired_edge ~kind:Citation.Supersedes ~source
            ~cited:(retired_cited ()) subject;
        ])
    [
      (declared_in_force, decl_subject);
      (example_in_force, example_subject);
      (Retired_findings.Other, site_subject);
    ];
  List.iter
    (fun (source, subject) ->
      one "an unfitting edge gives no finding" []
        [ retired_edge ~fits:false ~source ~cited:(retired_cited ()) subject ];
      one "an edge to an in-force item gives no finding" []
        [
          retired_edge ~source
            ~cited:
              (Retired_findings.Cited_declared
                 { in_force = true; has_successor = false })
            subject;
        ];
      one "an edge to an external item gives no finding" []
        [ retired_edge ~source ~cited:Retired_findings.Cited_other subject ];
      Alcotest.(check (list (pair string bool)))
        "an edge in a historical file gives no finding" []
        (retired_summary
           (retired_of
              ~historical_paths:(historical [ "docs/archive/**" ])
              [
                retired_edge ~file:"docs/archive/a.md" ~source
                  ~cited:(retired_cited ()) subject;
              ])))
    [
      (declared_in_force, decl_subject);
      (example_in_force, example_subject);
      (Retired_findings.Other, site_subject);
    ];
  one "an edge from a retired declared item gives no finding" []
    [
      retired_edge
        ~source:(Retired_findings.Declared { in_force = false })
        ~cited:(retired_cited ()) decl_subject;
    ];
  one "an edge from an example of a retired item gives no finding" []
    [
      retired_edge
        ~source:(Retired_findings.Example { parent_in_force = false })
        ~cited:(retired_cited ()) example_subject;
    ];
  one "a declared source citing an item without a successor is ackable"
    [ (decl_subject, true) ]
    [
      retired_edge ~source:declared_in_force
        ~cited:(retired_cited ~has_successor:false ())
        decl_subject;
    ];
  one "an example source citing an item without a successor is not ackable"
    [ (example_subject, false) ]
    [
      retired_edge ~source:example_in_force
        ~cited:(retired_cited ~has_successor:false ())
        example_subject;
    ];
  one "a site source citing an item without a successor is not ackable"
    [ (site_subject, false) ]
    [
      retired_edge ~source:Retired_findings.Other
        ~cited:(retired_cited ~has_successor:false ())
        site_subject;
    ];
  one "a qualifying duplicate beside a retired-source duplicate gives a finding"
    [ (decl_subject, false) ]
    [
      retired_edge ~file:"docs/old.md"
        ~source:(Retired_findings.Declared { in_force = false })
        ~cited:(retired_cited ()) decl_subject;
      retired_edge ~file:"docs/new.md" ~source:declared_in_force
        ~cited:(retired_cited ()) decl_subject;
    ];
  Alcotest.(check (list (pair string bool)))
    "a duplicate in a non-historical file keeps the finding"
    [ (decl_subject, false) ]
    (retired_summary
       (retired_of
          ~historical_paths:(historical [ "docs/archive/**" ])
          [
            retired_edge ~file:"docs/archive/a.md" ~source:declared_in_force
              ~cited:(retired_cited ()) decl_subject;
            retired_edge ~file:"docs/a.md" ~source:declared_in_force
              ~cited:(retired_cited ()) decl_subject;
          ]));
  Alcotest.(check (list (pair string bool)))
    "duplicates that are all historical give no finding" []
    (retired_summary
       (retired_of
          ~historical_paths:(historical [ "docs/archive/**" ])
          [
            retired_edge ~file:"docs/archive/a.md" ~source:declared_in_force
              ~cited:(retired_cited ()) decl_subject;
            retired_edge ~file:"docs/archive/b.md" ~source:declared_in_force
              ~cited:(retired_cited ()) decl_subject;
          ]));
  let loc1 = location_at "docs/a.md" ~line:3 ~column:1 in
  let loc2 = location_at "docs/b.md" ~line:7 ~column:2 in
  let single =
    retired_of
      [
        retired_edge ~location:loc1 ~source:declared_in_force
          ~cited:(retired_cited ()) decl_subject;
      ]
  in
  Alcotest.(check bool)
    "a single canonical edge keeps its location" true
    (match single with
    | [ f ] ->
        subject_str f = decl_subject
        && (not (Finding_parts.ackable f))
        && Option.equal Location.equal (Finding_parts.location f) (Some loc1)
    | _ -> false);
  let doubled =
    retired_of
      [
        retired_edge ~location:loc1 ~source:declared_in_force
          ~cited:(retired_cited ()) decl_subject;
        retired_edge ~file:"docs/b.md" ~location:loc2 ~source:declared_in_force
          ~cited:(retired_cited ()) decl_subject;
      ]
  in
  Alcotest.(check bool)
    "a duplicated canonical edge gives one finding without a location" true
    (match doubled with
    | [ f ] ->
        subject_str f = decl_subject
        && (not (Finding_parts.ackable f))
        && Finding_parts.location f = None
    | _ -> false);
  let doubled_example =
    retired_of
      [
        retired_edge ~location:loc1 ~source:example_in_force
          ~cited:(retired_cited ()) example_subject;
        retired_edge ~file:"docs/b.md" ~location:loc2 ~source:example_in_force
          ~cited:(retired_cited ()) example_subject;
      ]
  in
  Alcotest.(check bool)
    "a duplicated example edge gives one finding without a location" true
    (match doubled_example with
    | [ f ] ->
        subject_str f = example_subject
        && (not (Finding_parts.ackable f))
        && Finding_parts.location f = None
    | _ -> false);
  let with_unfit_twin =
    retired_of
      [
        retired_edge ~location:loc1 ~source:declared_in_force
          ~cited:(retired_cited ()) decl_subject;
        retired_edge ~fits:false ~location:loc2 ~source:declared_in_force
          ~cited:(retired_cited ~has_successor:false ())
          decl_subject;
      ]
  in
  Alcotest.(check bool)
    "an edge with the same subject that does not qualify still removes the \
     location and stays not ackable"
    true
    (match with_unfit_twin with
    | [ f ] ->
        subject_str f = decl_subject
        && (not (Finding_parts.ackable f))
        && Finding_parts.location f = None
    | _ -> false);
  let mixed_ack_a =
    retired_of
      [
        retired_edge ~location:loc1 ~source:declared_in_force
          ~cited:(retired_cited ~has_successor:true ())
          decl_subject;
        retired_edge ~file:"docs/b.md" ~location:loc2 ~source:declared_in_force
          ~cited:(retired_cited ~has_successor:false ())
          decl_subject;
      ]
  in
  let mixed_ack_b =
    retired_of
      [
        retired_edge ~file:"docs/b.md" ~location:loc2 ~source:declared_in_force
          ~cited:(retired_cited ~has_successor:false ())
          decl_subject;
        retired_edge ~location:loc1 ~source:declared_in_force
          ~cited:(retired_cited ~has_successor:true ())
          decl_subject;
      ]
  in
  List.iter
    (fun findings ->
      Alcotest.(check bool)
        "grouped edges with one ackable edge give an ackable finding without a \
         location"
        true
        (match findings with
        | [ f ] ->
            subject_str f = decl_subject
            && Finding_parts.ackable f
            && Finding_parts.location f = None
        | _ -> false))
    [ mixed_ack_a; mixed_ack_b ];
  let site_loc = location_at "docs/a.md" ~line:3 ~column:1 in
  let other_loc = location_at "docs/a.md" ~line:9 ~column:1 in
  let sites =
    retired_of
      [
        retired_edge ~location:other_loc ~source:Retired_findings.Other
          ~cited:(retired_cited ()) site_subject;
        retired_edge ~location:site_loc ~source:Retired_findings.Other
          ~cited:(retired_cited ()) site_subject;
      ]
  in
  Alcotest.(check (list (option (pair int int))))
    "site edges with one subject give one finding each, ordered by location"
    [ Some (3, 1); Some (9, 1) ]
    (List.map start_of sites);
  let ordered =
    retired_of
      [
        retired_edge ~source:Retired_findings.Other ~cited:(retired_cited ())
          "src/b.ml@L1C1";
        retired_edge ~source:Retired_findings.Other ~cited:(retired_cited ())
          "Src/a.ml@L1C1";
        retired_edge ~source:declared_in_force ~cited:(retired_cited ())
          decl_subject;
        retired_edge ~source:Retired_findings.Other ~cited:(retired_cited ())
          "docs/z.md@L1C1";
      ]
  in
  Alcotest.(check (list string))
    "findings come in code point order of subject"
    [ "Src/a.ml@L1C1"; "docs/z.md@L1C1"; decl_subject; "src/b.ml@L1C1" ]
    (List.map subject_str ordered);
  List.iter
    (fun f ->
      check_common ~cls:"retired" ~tree:head f;
      Alcotest.(check string)
        "finding is for the head tree" "head"
        (Text.encode
           (Slot_name.to_text (unwrap_some "tree" (Finding_parts.tree f)))))
    ordered;
  let other_tree =
    Retired_findings.compute ~tree:base_slot
      ~historical_paths:Historical_paths.empty
      [
        retired_edge ~source:Retired_findings.Other ~cited:(retired_cited ())
          site_subject;
      ]
  in
  List.iter (check_common ~cls:"retired" ~tree:base_slot) other_tree;
  Alcotest.(check (list (pair string bool)))
    "no edge gives no finding" []
    (retired_summary (retired_of []))

type gen_retired = {
  template : int;
  file : string;
  in_force : bool;
  loc_line : int option;
}

let retired_templates =
  [|
    ( "req:000000000000000000000000000000a1 cites \
       pin:000000000000000000000000000000b1",
      `Declared,
      Citation.Cites );
    ( "req:000000000000000000000000000000a1 refines \
       pin:000000000000000000000000000000b2",
      `Declared,
      Citation.Refines );
    ( "req:000000000000000000000000000000a2 satisfies \
       pin:000000000000000000000000000000b1",
      `Declared,
      Citation.Satisfies );
    ( "decision:000000000000000000000000000000a3 supersedes \
       pin:000000000000000000000000000000b3",
      `Declared,
      Citation.Supersedes );
    ( "example:000000000000000000000000000000c1 cites \
       pin:000000000000000000000000000000b1",
      `Example,
      Citation.Cites );
    ( "example:000000000000000000000000000000c2 cites \
       pin:000000000000000000000000000000b2",
      `Example,
      Citation.Cites );
    ("docs/a.md@L1C1", `Other, Citation.Cites);
    ("docs/archive/a.md@L2C1", `Other, Citation.Verifies);
    ("src/a.ml@L3C4", `Other, Citation.Satisfies);
    ("test/a.ml@L4C4", `Other, Citation.Refines);
  |]

let retired_files =
  [|
    "docs/a.md"; "docs/archive/a.md"; "src/a.ml"; "test/a.ml"; ".sinter/a.md";
  |]

type gen_template_facts = { t_fits : bool; t_cited : Retired_findings.cited }

let gen_retired_case =
  Gen.(
    let facts =
      map3
        (fun fits cited_in_force has_successor ->
          {
            t_fits = fits;
            t_cited =
              (match cited_in_force with
              | 0 -> Retired_findings.Cited_other
              | 1 ->
                  Retired_findings.Cited_declared
                    { in_force = true; has_successor = false }
              | _ ->
                  Retired_findings.Cited_declared
                    { in_force = false; has_successor });
          })
        (oneof_list [ true; true; true; false ])
        (int_range 0 3) bool
    in
    triple
      (array_size (return (Array.length retired_templates)) facts)
      (list_size (int_range 0 10)
         (map4
            (fun template file in_force loc_line ->
              { template; file; in_force; loc_line })
            (int_range 0 (Array.length retired_templates - 1))
            (oneof_array retired_files)
            bool
            (option (int_range 1 9))))
      (oneof_list
         [
           [];
           [ "docs/archive/**" ];
           [ "**" ];
           [ "docs/**"; "!docs/archive/**" ];
         ]))

let build_retired_edges facts occurrences =
  List.map
    (fun o ->
      let subject, source_kind, kind = retired_templates.(o.template) in
      let f = facts.(o.template) in
      let source =
        match source_kind with
        | `Declared -> Retired_findings.Declared { in_force = o.in_force }
        | `Example -> Retired_findings.Example { parent_in_force = o.in_force }
        | `Other -> Retired_findings.Other
      in
      let location =
        match (source_kind, o.loc_line) with
        | `Other, None -> Some (location_at o.file ~line:1 ~column:1)
        | _, l -> Option.map (fun line -> location_at o.file ~line ~column:1) l
      in
      retired_edge ~kind ~fits:f.t_fits ~file:o.file ?location ~source
        ~cited:f.t_cited subject)
    occurrences

let reference_retired ~historical_paths (edges : Retired_findings.edge list) =
  let qualifies (e : Retired_findings.edge) =
    e.fits
    && (match e.cited with
      | Retired_findings.Cited_declared { in_force = false; _ } -> true
      | _ -> false)
    && (not (Historical_paths.is_historical historical_paths e.path))
    &&
    match (e.source, e.kind) with
    | ( Retired_findings.Declared { in_force = true },
        (Citation.Cites | Satisfies | Verifies | Refines) ) ->
        true
    | Retired_findings.Example { parent_in_force = true }, Citation.Cites ->
        true
    | Retired_findings.Other, (Citation.Cites | Satisfies | Verifies | Refines)
      ->
        true
    | _ -> false
  in
  let ackable (e : Retired_findings.edge) =
    match (e.source, e.cited) with
    | ( Retired_findings.Declared _,
        Retired_findings.Cited_declared { has_successor = false; _ } ) ->
        true
    | _ -> false
  in
  let grouped, others =
    List.partition
      (fun (e : Retired_findings.edge) ->
        match e.source with Retired_findings.Other -> false | _ -> true)
      edges
  in
  let subjects =
    List.sort_uniq Subject.compare
      (List.map
         (fun (e : Retired_findings.edge) -> e.subject)
         (List.filter qualifies grouped))
  in
  let from_grouped =
    List.map
      (fun s ->
        let same =
          List.filter
            (fun (e : Retired_findings.edge) -> Subject.equal e.subject s)
            edges
        in
        let q = List.find qualifies same in
        let location = match same with [ e ] -> e.location | _ -> None in
        (s, ackable q, location))
      subjects
  in
  let from_others =
    List.map
      (fun (e : Retired_findings.edge) -> (e.subject, ackable e, e.location))
      (List.filter qualifies others)
  in
  List.sort
    (fun (s1, _, l1) (s2, _, l2) ->
      match Subject.compare s1 s2 with
      | 0 -> Option.compare Location.compare l1 l2
      | c -> c)
    (from_grouped @ from_others)

let print_retired_case (_, occurrences, hist) =
  Printf.sprintf "historical=[%s] occurrences=[%s]" (String.concat "; " hist)
    (String.concat "; "
       (List.map
          (fun o ->
            Printf.sprintf "t%d@%s%s%s" o.template o.file
              (if o.in_force then "" else "(retired source)")
              (match o.loc_line with
              | Some l -> Printf.sprintf ":L%d" l
              | None -> ""))
          occurrences))

let same_retired_results expected findings =
  List.length expected = List.length findings
  && List.for_all2
       (fun (s, a, l) f ->
         Subject.equal s (Finding_parts.subject f)
         && a = Finding_parts.ackable f
         && Option.equal Location.equal l (Finding_parts.location f))
       expected findings

(* @verifies lifecycle#{give-retired-findings@r1, historical-paths@r1}
   For generated edges with duplicate canonical subjects, historical files,
   and every source kind, the test checks that Retired_findings.compute equals
   a reference model of the qualifying rules, the ackable rule, the grouping
   by subject, the location rule, and the order of subjects. *)
let prop_retired_reference =
  property ~count:400 ~name:"retired findings equal the reference model"
    ~print:print_retired_case gen_retired_case
    (fun (facts, occurrences, hist) ->
      let historical_paths = historical hist in
      let edges = build_retired_edges facts occurrences in
      let findings =
        Retired_findings.compute ~tree:head ~historical_paths edges
      in
      same_retired_results (reference_retired ~historical_paths edges) findings)

(* @verifies lifecycle#give-retired-findings@r1
   For generated edges, the test checks that every permutation of the edges
   gives the same retired findings in the same order. *)
let prop_retired_order =
  property ~count:300 ~name:"retired findings ignore edge order"
    ~print:(fun (c, _) -> print_retired_case c)
    (Gen.pair gen_retired_case
       (Gen.list_size (Gen.return 12) (Gen.int_range 0 1000)))
    (fun ((facts, occurrences, hist), keys) ->
      let historical_paths = historical hist in
      let edges = build_retired_edges facts occurrences in
      let a = Retired_findings.compute ~tree:head ~historical_paths edges in
      let b =
        Retired_findings.compute ~tree:head ~historical_paths
          (shuffle_with keys edges)
      in
      List.length a = List.length b && List.for_all2 Finding_parts.equal a b)

let cycle_item ?location ?(file = "docs/a.md") name =
  { Cycle_findings.name = text name; path = path file; location }

let cycle_edge ?(kind = Citation.Supersedes) ?(fits = true) source cited =
  { Cycle_findings.kind; fits; source; cited }

let cycles_of ?(historical_paths = Historical_paths.empty) items edges =
  List.map subject_str
    (Cycle_findings.compute ~tree:head ~historical_paths (Array.of_list items)
       edges)

(* @verifies lifecycle#{give-cycle-findings@r1, historical-paths@r1}
   The test checks self-loops, two-item and three-item cycles, merged and
   disjoint cycles, chains into cycles, edges of other kinds and unfitting
   edges, anchor choice by name with ties by path and location, historical
   anchors, the code point order of subjects, a long cycle, the parts of each
   finding, and the Invalid_argument preconditions. *)
let test_cycles_unit () =
  let check msg expected ?historical_paths items edges =
    Alcotest.(check (list string))
      msg expected
      (cycles_of ?historical_paths items edges)
  in
  let abc = [ cycle_item "b"; cycle_item "c"; cycle_item "a" ] in
  check "no item gives no finding" [] [] [];
  check "an item without edges gives no finding" [] [ cycle_item "a" ] [];
  check "a supersedes self-loop is a cycle" [ "a" ]
    [ cycle_item "a" ]
    [ cycle_edge 0 0 ];
  check "a refines self-loop is a cycle" [ "a" ]
    [ cycle_item "a" ]
    [ cycle_edge ~kind:Citation.Refines 0 0 ];
  check "a two-item cycle gives its first name" [ "b" ] abc
    [ cycle_edge 0 1; cycle_edge 1 0 ];
  check "a three-item cycle gives its first name" [ "a" ] abc
    [ cycle_edge 0 1; cycle_edge 1 2; cycle_edge 2 0 ];
  check "a chain into a cycle reports only the cycle" [ "b" ] abc
    [ cycle_edge 2 0; cycle_edge 0 1; cycle_edge 1 0 ];
  check "a mixed supersedes and refines cycle" [ "b" ] abc
    [ cycle_edge 0 1; cycle_edge ~kind:Citation.Refines 1 0 ];
  check "an acyclic chain gives no finding" [] abc
    [ cycle_edge 0 1; cycle_edge 1 2 ];
  List.iter
    (fun kind ->
      check
        ("a " ^ citation_kind_string kind ^ " loop is no cycle")
        [] abc
        [ cycle_edge ~kind 0 1; cycle_edge ~kind 1 0; cycle_edge ~kind 2 2 ])
    [ Citation.Cites; Citation.Satisfies; Citation.Verifies ];
  check "an unfitting edge takes no part in a cycle" [] abc
    [ cycle_edge 0 1; cycle_edge ~fits:false 1 0; cycle_edge ~fits:false 2 2 ];
  check "two cycles that share an item merge" [ "a" ] abc
    [ cycle_edge 0 1; cycle_edge 1 0; cycle_edge 0 2; cycle_edge 2 0 ];
  check "disjoint cycles come in code point order" [ "B"; "a"; "b" ]
    [
      cycle_item "b";
      cycle_item "a";
      cycle_item "B";
      cycle_item "c";
      cycle_item "d";
    ]
    [
      cycle_edge 0 3;
      cycle_edge 3 0;
      cycle_edge 1 1;
      cycle_edge 2 4;
      cycle_edge 4 2;
    ];
  let hist = historical [ "docs/old/**" ] in
  check "a historical anchor removes the finding" [] ~historical_paths:hist
    [ cycle_item ~file:"docs/old/a.md" "a"; cycle_item "b" ]
    [ cycle_edge 0 1; cycle_edge 1 0 ];
  check "a historical member that is not the anchor keeps the finding" [ "a" ]
    ~historical_paths:hist
    [ cycle_item "a"; cycle_item ~file:"docs/old/b.md" "b" ]
    [ cycle_edge 0 1; cycle_edge 1 0 ];
  check "an anchor under .sinter is never historical" [ "a" ]
    ~historical_paths:(historical [ "**" ])
    [ cycle_item ~file:".sinter/a.md" "a"; cycle_item "b" ]
    [ cycle_edge 0 1; cycle_edge 1 0 ];
  let tie =
    Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
      [|
        cycle_item ~file:"docs/z.md"
          ~location:(location_at "docs/z.md" ~line:4 ~column:1)
          "x";
        cycle_item ~file:"docs/m.md"
          ~location:(location_at "docs/m.md" ~line:9 ~column:1)
          "x";
      |]
      [ cycle_edge 0 1; cycle_edge 1 0 ]
  in
  Alcotest.(check (list (option string)))
    "equal names give the anchor with the first path" [ Some "docs/m.md" ]
    (List.map path_of tie);
  check "a historical first path removes the tied anchor" []
    ~historical_paths:(historical [ "docs/m.md" ])
    [ cycle_item ~file:"docs/z.md" "x"; cycle_item ~file:"docs/m.md" "x" ]
    [ cycle_edge 0 1; cycle_edge 1 0 ];
  let tie_line =
    Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
      [|
        cycle_item ~location:(location_at "docs/a.md" ~line:8 ~column:1) "x";
        cycle_item ~location:(location_at "docs/a.md" ~line:2 ~column:1) "x";
      |]
      [ cycle_edge 0 1; cycle_edge 1 0 ]
  in
  Alcotest.(check (list (option (pair int int))))
    "equal names and paths give the anchor with the first location"
    [ Some (2, 1) ]
    (List.map start_of tie_line);
  let located =
    Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
      [|
        cycle_item ~file:"docs/b.md"
          ~location:(location_at "docs/b.md" ~line:5 ~column:3)
          "b";
        cycle_item ~file:"docs/a.md"
          ~location:(location_at "docs/a.md" ~line:7 ~column:2)
          "a";
      |]
      [ cycle_edge 0 1; cycle_edge 1 0 ]
  in
  Alcotest.(check (list (pair (option string) (option (pair int int)))))
    "the finding takes the location of the anchor"
    [ (Some "docs/a.md", Some (7, 2)) ]
    (List.map (fun f -> (path_of f, start_of f)) located);
  List.iter
    (fun f ->
      check_common ~cls:"cycle" ~tree:head f;
      Alcotest.(check bool)
        "cycle finding is not ackable" false (Finding_parts.ackable f))
    located;
  let unlocated =
    Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
      [| cycle_item "a" |]
      [ cycle_edge 0 0 ]
  in
  Alcotest.(check bool)
    "an anchor without a location gives no location" true
    (match unlocated with
    | [ f ] -> subject_str f = "a" && Finding_parts.location f = None
    | _ -> false);
  let shared_anchor_cycles =
    Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
      [|
        cycle_item ~file:"docs/z.md"
          ~location:(location_at "docs/z.md" ~line:5 ~column:1)
          "dup";
        cycle_item ~file:"docs/a.md"
          ~location:(location_at "docs/a.md" ~line:9 ~column:1)
          "dup";
        cycle_item ~file:"docs/a.md"
          ~location:(location_at "docs/a.md" ~line:2 ~column:1)
          "dup";
      |]
      [ cycle_edge 0 0; cycle_edge 1 1; cycle_edge 2 2 ]
  in
  Alcotest.(
    check (list (pair string (pair (option string) (option (pair int int))))))
    "disjoint cycles with equal anchor names order by location"
    [
      ("dup", (Some "docs/a.md", Some (2, 1)));
      ("dup", (Some "docs/a.md", Some (9, 1)));
      ("dup", (Some "docs/z.md", Some (5, 1)));
    ]
    (List.map
       (fun f -> (subject_str f, (path_of f, start_of f)))
       shared_anchor_cycles);
  let n = 100_000 in
  let ring_items =
    List.init n (fun i -> cycle_item (Printf.sprintf "n%06d" (n - 1 - i)))
  in
  let ring_edges = List.init n (fun i -> cycle_edge i ((i + 1) mod n)) in
  check "a long cycle gives one finding at its first name" [ "n000000" ]
    ring_items ring_edges;
  let chain_edges = List.init (n - 1) (fun i -> cycle_edge i (i + 1)) in
  check "a long acyclic chain gives no finding" [] ring_items chain_edges;
  let expected_cycle_idx =
    "Cycle_findings.compute: an item index is outside the items"
  in
  assert_invalid_arg ~expected:expected_cycle_idx "an edge source past the end"
    (fun () ->
      Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
        [| cycle_item "a" |]
        [ cycle_edge 1 0 ]);
  assert_invalid_arg ~expected:expected_cycle_idx
    "an unfitting edge with source equal to item count" (fun () ->
      Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
        [| cycle_item "a" |]
        [ cycle_edge ~kind:Citation.Cites ~fits:false 1 0 ]);
  assert_invalid_arg ~expected:expected_cycle_idx
    "an unfitting edge with cited equal to item count" (fun () ->
      Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
        [| cycle_item "a" |]
        [ cycle_edge ~kind:Citation.Cites ~fits:false 0 1 ]);
  assert_invalid_arg ~expected:expected_cycle_idx
    "a negative cited index on an edge of another kind" (fun () ->
      Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
        [| cycle_item "a" |]
        [ cycle_edge ~kind:Citation.Cites ~fits:false 0 (-1) ]);
  assert_invalid_arg
    ~expected:"Cycle_findings.compute: an anchor name is not a subject"
    "an anchor name that is no finding subject" (fun () ->
      Cycle_findings.compute ~tree:head ~historical_paths:Historical_paths.empty
        [| cycle_item " a"; cycle_item "b" |]
        [ cycle_edge 0 1; cycle_edge 1 0 ]);
  check "an invalid name outside every cycle raises nothing" []
    [ cycle_item " a" ]
    []

let cycle_names = [| "a"; "b"; "c"; "B"; "d-1"; "d1"; "z"; "x-y" |]

let gen_cycle_case =
  Gen.(
    int_range 1 8 >>= fun n ->
    triple
      (array_size (return n) bool)
      (list_size (int_range 0 14)
         (map4
            (fun kind fits source cited ->
              { Cycle_findings.kind; fits; source; cited })
            (oneof_list
               [
                 Citation.Supersedes;
                 Citation.Supersedes;
                 Citation.Refines;
                 Citation.Refines;
                 Citation.Cites;
                 Citation.Satisfies;
                 Citation.Verifies;
               ])
            (oneof_list [ true; true; true; false ])
            (int_range 0 (n - 1))
            (int_range 0 (n - 1))))
      bool)

let cycle_case_items historical_flags =
  Array.mapi
    (fun i old ->
      let name = cycle_names.(i) in
      let file =
        (if old then "docs/old/" else "docs/") ^ string_of_int i ^ ".md"
      in
      cycle_item ~file ~location:(location_at file ~line:(i + 1) ~column:1) name)
    historical_flags

let reference_cycles ~historical_paths (items : Cycle_findings.item array) edges
    =
  let n = Array.length items in
  let reach = Array.make_matrix n n false in
  List.iter
    (fun (e : Cycle_findings.edge) ->
      if e.fits && (e.kind = Citation.Supersedes || e.kind = Citation.Refines)
      then reach.(e.source).(e.cited) <- true)
    edges;
  for k = 0 to n - 1 do
    for i = 0 to n - 1 do
      for j = 0 to n - 1 do
        if reach.(i).(k) && reach.(k).(j) then reach.(i).(j) <- true
      done
    done
  done;
  let anchors =
    List.filter_map
      (fun i ->
        if not reach.(i).(i) then None
        else
          let members =
            List.filter
              (fun j -> reach.(i).(j) && reach.(j).(i))
              (List.init n Fun.id)
          in
          let anchor =
            List.fold_left
              (fun best j ->
                if
                  Text.compare items.(j).Cycle_findings.name
                    items.(best).Cycle_findings.name
                  < 0
                then j
                else best)
              (List.hd members) members
          in
          if anchor = i then Some i else None)
      (List.init n Fun.id)
  in
  List.filter_map
    (fun i ->
      if
        Historical_paths.is_historical historical_paths
          items.(i).Cycle_findings.path
      then None
      else Some (Text.encode items.(i).Cycle_findings.name))
    anchors
  |> List.sort subject_compare

let print_cycle_case (flags, edges, use_hist) =
  Printf.sprintf "items=%d old=[%s] historical=%b edges=[%s]"
    (Array.length flags)
    (String.concat ";" (Array.to_list (Array.map string_of_bool flags)))
    use_hist
    (String.concat ";"
       (List.map
          (fun (e : Cycle_findings.edge) ->
            Printf.sprintf "%d-%s%s->%d" e.source
              (citation_kind_string e.kind)
              (if e.fits then "" else "(unfit)")
              e.cited)
          edges))

(* @verifies lifecycle#{give-cycle-findings@r1, historical-paths@r1}
   For generated trees, the test checks that Cycle_findings.compute equals a
   reference model built from the transitive closure of the cycle steps, with
   one finding for each maximal strongly connected set whose anchor stands
   outside the historical files. *)
let prop_cycles_reference =
  property ~count:400 ~name:"cycle findings equal the reference model"
    ~print:print_cycle_case gen_cycle_case (fun (flags, edges, use_hist) ->
      let historical_paths =
        if use_hist then historical [ "docs/old/**" ]
        else Historical_paths.empty
      in
      let items = cycle_case_items flags in
      let findings =
        Cycle_findings.compute ~tree:head ~historical_paths items edges
      in
      List.map subject_str findings
      = reference_cycles ~historical_paths items edges
      && List.for_all
           (fun f ->
             let i =
               unwrap_some "anchor index"
                 (List.find_opt
                    (fun i -> String.equal cycle_names.(i) (subject_str f))
                    (List.init (Array.length items) Fun.id))
             in
             Option.equal Location.equal (Finding_parts.location f)
               items.(i).Cycle_findings.location)
           findings)

(* @verifies lifecycle#give-cycle-findings@r1
   For generated trees, the test checks that every permutation of the edges
   gives the same cycle findings in the same order. *)
let prop_cycles_order =
  property ~count:300 ~name:"cycle findings ignore edge order"
    ~print:(fun (c, _) -> print_cycle_case c)
    (Gen.pair gen_cycle_case
       (Gen.list_size (Gen.return 14) (Gen.int_range 0 1000)))
    (fun ((flags, edges, use_hist), keys) ->
      let historical_paths =
        if use_hist then historical [ "docs/old/**" ]
        else Historical_paths.empty
      in
      let items = cycle_case_items flags in
      let a = Cycle_findings.compute ~tree:head ~historical_paths items edges in
      let b =
        Cycle_findings.compute ~tree:head ~historical_paths items
          (shuffle_with keys edges)
      in
      List.length a = List.length b && List.for_all2 Finding_parts.equal a b)

let ddi ?(shared = true) kind name =
  { Deleted_decision_findings.kind; name = text name; in_shared_set = shared }

let deleted_of base tree_items =
  List.map subject_str
    (Deleted_decision_findings.compute ~tree:head ~base ~tree_items)

(* @verifies lifecycle#give-deleted-decision-findings@r1
   The test checks deleted, renamed, kept, and duplicated decision records,
   names kept by items of other kinds, names held only outside the shared set,
   deleted items of other kinds, the code point order of subjects, the parts of
   each finding, and the Invalid_argument precondition on a missing name. *)
let test_deleted_unit () =
  let check msg expected base tree_items =
    Alcotest.(check (list string)) msg expected (deleted_of base tree_items)
  in
  check "no base item gives no finding" [] [] [];
  check "a deleted decision gives one finding" [ "rust-bridge" ]
    [ ddi Kw.Decision "rust-bridge" ]
    [];
  check "a renamed decision gives the old name" [ "parser-bridge" ]
    [ ddi Kw.Decision "parser-bridge" ]
    [ ddi Kw.Decision "wasm-bridge" ];
  check "a kept decision gives no finding" []
    [ ddi Kw.Decision "x" ]
    [ ddi Kw.Decision "x" ];
  List.iter
    (fun kind ->
      check
        ("a shared " ^ Kw.to_string kind ^ " keeps the name")
        []
        [ ddi Kw.Decision "x" ]
        [ ddi kind "x" ];
      check
        ("a deleted " ^ Kw.to_string kind
       ^ " that is no decision gives no finding")
        (if kind = Kw.Decision then [ "x" ] else [])
        [ ddi kind "x" ]
        [])
    Kw.all;
  check "a same-named item outside the shared set does not keep the name"
    [ "x" ]
    [ ddi Kw.Decision "x" ]
    [ ddi ~shared:false Kw.Req "x" ];
  check "a base decision outside the shared set still counts" [ "x" ]
    [ ddi ~shared:false Kw.Decision "x" ]
    [];
  check "duplicate base decisions give one finding" [ "dup" ]
    [ ddi Kw.Decision "dup"; ddi Kw.Decision "dup" ]
    [];
  check "one remaining duplicate keeps the name" []
    [ ddi Kw.Decision "dup"; ddi Kw.Decision "dup" ]
    [ ddi Kw.Decision "dup" ];
  check "a design and a decision of one name kept together give no finding" []
    [ ddi Kw.Design "parser"; ddi Kw.Decision "parser" ]
    [ ddi Kw.Design "parser"; ddi Kw.Decision "parser" ];
  check "findings come in code point order"
    [ "Zeta"; "alpha"; "beta" ]
    [
      ddi Kw.Decision "beta";
      ddi Kw.Decision "Zeta";
      ddi Kw.Decision "alpha";
      ddi Kw.Decision "kept";
    ]
    [ ddi Kw.Decision "kept" ];
  let findings =
    Deleted_decision_findings.compute ~tree:base_slot
      ~base:[ ddi Kw.Decision "a"; ddi Kw.Decision "b" ]
      ~tree_items:[]
  in
  List.iter
    (fun f ->
      check_common ~cls:"deleted-decision" ~tree:base_slot f;
      Alcotest.(check bool) "no location" true (Finding_parts.location f = None);
      Alcotest.(check bool) "not ackable" false (Finding_parts.ackable f))
    findings;
  Alcotest.(check int) "two findings" 2 (List.length findings);
  let expected_deleted_subj =
    "Deleted_decision_findings.compute: a decision name is not a subject"
  in
  assert_invalid_arg ~expected:expected_deleted_subj "an empty missing name"
    (fun () ->
      Deleted_decision_findings.compute ~tree:head
        ~base:[ ddi Kw.Decision "" ]
        ~tree_items:[]);
  assert_invalid_arg ~expected:expected_deleted_subj
    "a missing name with a leading space" (fun () ->
      Deleted_decision_findings.compute ~tree:head
        ~base:[ ddi Kw.Decision " x" ]
        ~tree_items:[]);
  check "an invalid name that the tree keeps raises nothing" []
    [ ddi Kw.Decision " x" ]
    [ ddi Kw.Decision " x" ];
  check "an invalid name of another kind raises nothing" []
    [ ddi Kw.Req " x" ]
    []

let deleted_names = [| "a"; "b"; "B"; "rust-bridge"; "parser"; "x-1" |]

let gen_ddi =
  Gen.(
    map3
      (fun kind name shared -> ddi ~shared kind name)
      (oneof_list (Kw.Decision :: Kw.Decision :: Kw.all))
      (oneof_array deleted_names)
      (oneof_list [ true; true; true; false ]))

let gen_deleted_case =
  Gen.(
    pair (list_size (int_range 0 8) gen_ddi) (list_size (int_range 0 8) gen_ddi))

let print_ddis items =
  String.concat ";"
    (List.map
       (fun (i : Deleted_decision_findings.item) ->
         Printf.sprintf "%s:%s%s" (Kw.to_string i.kind) (Text.encode i.name)
           (if i.in_shared_set then "" else "(unshared)"))
       items)

let reference_deleted base tree_items =
  List.filter_map
    (fun (i : Deleted_decision_findings.item) ->
      if
        i.kind = Kw.Decision
        && not
             (List.exists
                (fun (t : Deleted_decision_findings.item) ->
                  t.in_shared_set && Text.equal t.name i.name)
                tree_items)
      then Some (Text.encode i.name)
      else None)
    base
  |> List.sort_uniq subject_compare

(* @verifies lifecycle#give-deleted-decision-findings@r1
   For generated base and target trees, the test checks that
   Deleted_decision_findings.compute equals a reference model of decision
   names that no shared item of the target keeps, each once in code point
   order, and that reversing either list changes nothing. *)
let prop_deleted_reference =
  property ~count:400
    ~name:"deleted-decision findings equal the reference model"
    ~print:(fun (b, t) ->
      Printf.sprintf "base=[%s] tree=[%s]" (print_ddis b) (print_ddis t))
    gen_deleted_case
    (fun (base, tree_items) ->
      let expected = reference_deleted base tree_items in
      deleted_of base tree_items = expected
      && deleted_of (List.rev base) (List.rev tree_items) = expected)

let decl_obj ?(deprecated = false) ?body kind name =
  let text_body =
    match body with Some b -> b | None -> "Body of " ^ name ^ "."
  in
  unwrap_some ("declared item " ^ name)
    (Object.declared_item ~kind ~name:(text name)
       ~label:(Some (text "r1"))
       ~text:(text text_body) ~deprecated ~items:[] ~citations:[])

let obj_kind obj =
  match Object.view obj with
  | Object.Declared_item { kind; _ } -> kind
  | _ -> Alcotest.fail "a declared item is required"

let obj_name obj =
  match Object.view obj with
  | Object.Declared_item { name; _ } -> Text.encode name
  | _ -> Alcotest.fail "a declared item is required"

let obj_deprecated obj =
  match Object.view obj with
  | Object.Declared_item { deprecated; _ } -> deprecated
  | _ -> Alcotest.fail "a declared item is required"

let cid_string obj = Content_id.to_string (Object.content_id obj)
let cid_json obj = Content_id.to_json (Object.content_id obj)

let pin_obj obj =
  unwrap_some "pin" (Object.pin ~name:(text (obj_name obj)) ~label:(text "r1"))

let pos_json line column = jobj [ ("line", jint line); ("column", jint column) ]

let decl_record ?(tree = "head") ?file ?(line = 2) ?(column = 1)
    ?(span = (0, 20)) ?design ?specification ?slug_owner obj =
  let file =
    match file with Some f -> f | None -> "docs/" ^ obj_name obj ^ ".md"
  in
  let kind = obj_kind obj in
  let slug_owner =
    match slug_owner with
    | Some b -> b
    | None -> (
        match (kind, design) with
        | Kw.Design, _ -> true
        | Kw.Spec, None -> Sinter_identifiers.Slug_form.is_slug (obj_name obj)
        | _ -> false)
  in
  let span_from, span_to = span in
  jobj
    ([
       ("tree", jstr tree);
       ("kind", jstr (Kw.to_string kind));
       ("name", jstr (obj_name obj));
       ("file", jstr file);
       ("at", pos_json line column);
       ("after", pos_json line (column + 20));
       ( "declaration-span",
         jobj [ ("from", jint span_from); ("to", jint span_to) ] );
       ("content-id", cid_json obj);
       ("content-hash", jstr (Object.content_hash obj :> string));
       ("object", Object.json obj);
       ("deprecated", jbool (obj_deprecated obj));
       ("slug-owner", jbool slug_owner);
     ]
    @ (match design with
      | Some d -> [ ("design", jstr (obj_name d)); ("design-id", cid_json d) ]
      | None -> [])
    @
    match specification with
    | Some s ->
        [
          ("specification", jstr (obj_name s)); ("specification-id", cid_json s);
        ]
    | None -> [])

let retirement_item ?(tree = "head") ?(state = "approved") ?deprecated ~in_force
    obj =
  let deprecated = Option.value deprecated ~default:(obj_deprecated obj) in
  jobj
    [
      ("record", jstr "item");
      ("tree", jstr tree);
      ("content-id", cid_json obj);
      ("kind", jstr (Kw.to_string (obj_kind obj)));
      ("name", jstr (obj_name obj));
      ("state", jstr state);
      ("deprecated", jbool deprecated);
      ("in-force", jbool in_force);
    ]

let retirement_supersedes ?(tree = "head") ~source ~cited () =
  jobj
    [
      ("record", jstr "effective-supersedes");
      ("tree", jstr tree);
      ("source-id", cid_json source);
      ("cited-id", cid_json cited);
    ]

type edge_source =
  | From_declared of Object.t
  | From_example of Object.t * Object.t
  | From_site
  | From_test of string
  | From_none

type edge_cited =
  | To_declared of Object.t
  | To_external of string
  | To_nothing of string

let edge_subject ~kind ~file ~line ~column source target_cid =
  match source with
  | From_declared o | From_example (o, _) ->
      Printf.sprintf "%s %s %s" (cid_string o) kind
        (Content_id.to_string target_cid)
  | From_site | From_test _ | From_none ->
      Printf.sprintf "%s@L%dC%d" file line column

let edge_record ?(tree = "head") ?(kind = "cites") ?(file = "docs/guide.md")
    ?(line = 3) ?(column = 1) ?(span = (0, 10)) ?(fits = true) ~source ~cited ()
    =
  let target_obj, target_members =
    match cited with
    | To_declared o ->
        let p = pin_obj o in
        (p, [ ("target-name", jstr (obj_name o)); ("target-label", jstr "r1") ])
    | To_external ext_ref ->
        (unwrap_some "ext object" (Object.ext ~external_ref:(text ext_ref)), [])
    | To_nothing name ->
        ( unwrap_some "name object" (Object.name (text name)),
          [ ("target-name", jstr name) ] )
  in
  let target_cid = Object.content_id target_obj in
  let source_members =
    match source with
    | From_declared o ->
        [ ("source-kind", jstr "declared"); ("source-id", cid_json o) ]
    | From_example (ex, parent) ->
        [
          ("source-kind", jstr "example");
          ("source-id", cid_json ex);
          ("source-parent-id", cid_json parent);
        ]
    | From_site -> [ ("source-kind", jstr "site") ]
    | From_test id -> [ ("source-kind", jstr "test"); ("source-id", jstr id) ]
    | From_none -> [ ("source-kind", jstr "none") ]
  in
  let cited_members =
    match cited with
    | To_declared o ->
        [
          ("cited-kind", jstr "declared");
          ("cited-id", cid_json o);
          ("cited-item-kind", jstr (Kw.to_string (obj_kind o)));
        ]
    | To_external ext_ref ->
        [ ("cited-kind", jstr "external"); ("cited-id", jstr ext_ref) ]
    | To_nothing _ -> [ ("cited-kind", jstr "none") ]
  in
  let span_from, span_to = span in
  jobj
    ([
       ("tree", jstr tree);
       ("kind", jstr kind);
       ("file", jstr file);
       ("at", pos_json line column);
       ("after", pos_json line (column + 10));
       ("span", jobj [ ("from", jint span_from); ("to", jint span_to) ]);
       ("to", Content_id.to_json target_cid);
       ("fits", jbool fits);
       ( "subject",
         jstr (edge_subject ~kind ~file ~line ~column source target_cid) );
     ]
    @ target_members @ source_members @ cited_members)

let collector_node ~name ~inputs collected =
  let desc =
    unwrap_some ("collector " ^ name)
      (Node_descriptor.make ~name:(node_name name)
         ~role:Node_descriptor.Transform ~required_inputs:inputs
         ~optional_inputs:[] ~outputs:[])
  in
  Node.transform
    (module struct
      type state = unit

      let descriptor = desc
      let init () = Ok ()

      let on_record () ~stream:_ record ~emit:_ =
        (match record with
        | Record.Finding f -> collected := f :: !collected
        | _ -> ());
        Ok ()

      let finish () ~emit:_ = Ok ()
    end)

let forward_findings_node () =
  let desc =
    unwrap_some "forward descriptor"
      (Node_descriptor.make
         ~name:(node_name "forward-findings")
         ~role:Node_descriptor.Transform
         ~required_inputs:[ stream "raw-findings" ]
         ~optional_inputs:[] ~outputs:[ Stream_name.finding ])
  in
  Node.transform
    (module struct
      type state = unit

      let descriptor = desc
      let init () = Ok ()

      let on_record () ~stream:_ record ~emit =
        emit Stream_name.finding record;
        Ok ()

      let finish () ~emit:_ = Ok ()
    end)

let show_run_fault = function
  | Run_fault.Invalid_input { what; detail } ->
      Printf.sprintf "Invalid_input(%s: %s)" what detail
  | Run_fault.Missing_part { what; _ } -> Printf.sprintf "Missing_part(%s)" what
  | Run_fault.Read_error { detail; _ } -> Printf.sprintf "Read_error(%s)" detail
  | Run_fault.Resource_limit { limit; where } ->
      Printf.sprintf "Resource_limit(%s at %s)" limit where
  | Run_fault.Newer_store_file _ -> "Newer_store_file"
  | Run_fault.Broken_store_file { detail; _ } ->
      Printf.sprintf "Broken_store_file(%s)" detail
  | Run_fault.Store_apply_failed _ -> "Store_apply_failed"

let run_lifecycle ?(historical_paths = Historical_paths.empty)
    ?(base = Some base_slot) ~declared ~edges ~retirement () =
  let emitted = ref [] in
  let graph =
    unwrap_ok "lifecycle graph"
      (Graph.make
         ~streams:
           [
             (stream "declared-items", Stream_kind.Json_value);
             (stream "edges", Stream_kind.Json_value);
             (stream "retirement", Stream_kind.Json_value);
             (stream "raw-findings", Stream_kind.Finding);
           ]
         ~sources:
           [ stream "declared-items"; stream "edges"; stream "retirement" ]
         [
           Lifecycle_node.node ~historical_paths ~head ~base;
           collector_node ~name:"collect-findings"
             ~inputs:[ stream "raw-findings" ]
             emitted;
           forward_findings_node ();
         ])
  in
  Result.map
    (fun (outcome : Run.outcome) -> (List.rev !emitted, outcome.findings))
    (Posix_run.run graph
       ~sources:
         [
           (stream "declared-items", declared);
           (stream "edges", edges);
           (stream "retirement", retirement);
         ]
       ~slots:[] ~store:None)

let run_ok msg ?historical_paths ?base ~declared ~edges ~retirement () =
  match
    run_lifecycle ?historical_paths ?base ~declared ~edges ~retirement ()
  with
  | Ok r -> r
  | Error e ->
      Alcotest.failf "expected a run without fault (%s), got %s" msg
        (show_run_fault e)

let assert_invalid_input msg result =
  match result with
  | Error (Run_fault.Invalid_input _) -> ()
  | Error e ->
      Alcotest.failf "expected Invalid_input (%s), got %s" msg
        (show_run_fault e)
  | Ok _ -> Alcotest.failf "expected Invalid_input (%s), got a result" msg

let finding_key f = (class_str f, subject_str f, Finding_parts.ackable f)

let sorted_keys findings =
  List.sort
    (fun (c1, s1, a1) (c2, s2, a2) ->
      match String.compare c1 c2 with
      | 0 -> (
          match subject_compare s1 s2 with 0 -> Bool.compare a1 a2 | c -> c)
      | c -> c)
    (List.map finding_key findings)

let old_choice = decl_obj Kw.Decision "old-choice"
let new_choice = decl_obj Kw.Decision "new-choice"
let orphan = decl_obj ~deprecated:true Kw.Decision "orphan"
let kept = decl_obj Kw.Decision "kept"
let cyc_a = decl_obj Kw.Decision "cyc-a"
let cyc_b = decl_obj Kw.Decision "cyc-b"
let gone = decl_obj Kw.Decision "gone"
let dropped_design = decl_obj Kw.Design "dropped"

let kept_example =
  unwrap_some "example"
    (Object.example ~parent_name:(text "kept") ~index:1
       ~text:(text "See [the old choice](sinter:old-choice@r1).")
       ~cites:[ Object.content_id (pin_obj old_choice) ])

let orphan_example =
  unwrap_some "orphan example"
    (Object.example ~parent_name:(text "orphan") ~index:1
       ~text:(text "See [the old choice](sinter:old-choice@r1).")
       ~cites:[ Object.content_id (pin_obj old_choice) ])

let scenario_items = [ old_choice; new_choice; orphan; kept; cyc_a; cyc_b ]
let scenario_declared = List.map (fun o -> decl_record o) scenario_items

let scenario_base =
  List.map
    (fun o -> decl_record ~tree:"base" o)
    (scenario_items @ [ gone; dropped_design ])

let scenario_in_force o = not (o == old_choice || o == orphan)

let scenario_retirement =
  List.map
    (fun o -> retirement_item ~in_force:(scenario_in_force o) o)
    scenario_items
  @ [
      retirement_supersedes ~source:new_choice ~cited:old_choice ();
      retirement_supersedes ~source:cyc_a ~cited:cyc_b ();
      retirement_supersedes ~source:cyc_b ~cited:cyc_a ();
    ]

let scenario_edges =
  [
    edge_record ~kind:"supersedes" ~file:"docs/new-choice.md" ~line:4
      ~source:(From_declared new_choice) ~cited:(To_declared old_choice) ();
    edge_record ~kind:"supersedes" ~file:"docs/cyc-a.md" ~line:4
      ~source:(From_declared cyc_a) ~cited:(To_declared cyc_b) ();
    edge_record ~kind:"supersedes" ~file:"docs/cyc-b.md" ~line:4
      ~source:(From_declared cyc_b) ~cited:(To_declared cyc_a) ();
    edge_record ~file:"docs/guide.md" ~line:3 ~source:From_site
      ~cited:(To_declared old_choice) ();
    edge_record ~file:"test/a.ml" ~line:2 ~column:4
      ~source:(From_test "test/a.ml#1") ~cited:(To_declared old_choice) ();
    edge_record ~file:"docs/kept.md" ~line:5 ~source:(From_declared kept)
      ~cited:(To_declared orphan) ();
    edge_record ~file:"docs/kept.md" ~line:9
      ~source:(From_example (kept_example, kept))
      ~cited:(To_declared old_choice) ();
    edge_record ~file:"docs/orphan.md" ~line:5 ~source:(From_declared orphan)
      ~cited:(To_declared old_choice) ();
    edge_record ~file:"docs/orphan.md" ~line:9
      ~source:(From_example (orphan_example, orphan))
      ~cited:(To_declared old_choice) ();
    edge_record ~file:"docs/kept.md" ~line:12 ~source:(From_declared kept)
      ~cited:(To_external "rfc/5234") ();
    edge_record ~file:"docs/kept.md" ~line:14 ~source:(From_declared kept)
      ~cited:(To_nothing "missing") ();
    edge_record ~file:"docs/guide.md" ~line:6 ~source:From_none
      ~cited:(To_declared old_choice) ();
    edge_record ~file:"docs/guide.md" ~line:7 ~source:From_site
      ~cited:(To_declared kept) ();
    edge_record ~file:"docs/guide.md" ~line:8 ~source:From_site
      ~cited:(To_nothing "missing") ();
    edge_record ~fits:false ~kind:"verifies" ~file:"docs/guide.md" ~line:9
      ~source:From_site ~cited:(To_declared old_choice) ();
  ]

let kept_subject =
  Printf.sprintf "%s cites %s" (cid_string kept)
    (Content_id.to_string (Object.content_id (pin_obj orphan)))

let example_subject_e2e =
  Printf.sprintf "%s cites %s" (cid_string kept_example)
    (Content_id.to_string (Object.content_id (pin_obj old_choice)))

let scenario_expected =
  List.sort
    (fun (c1, s1, _) (c2, s2, _) ->
      match String.compare c1 c2 with 0 -> subject_compare s1 s2 | c -> c)
    [
      ("cycle", "cyc-a", false);
      ("deleted-decision", "gone", false);
      ("retired", "docs/guide.md@L3C1", false);
      ("retired", "test/a.ml@L2C4", false);
      ("retired", kept_subject, true);
      ("retired", example_subject_e2e, false);
    ]

(* @verifies lifecycle#{give-successors@r1, give-retired-findings@r1, give-cycle-findings@r1, give-deleted-decision-findings@r1}
   The test checks the descriptor of the node, then runs the node in a
   dataflow graph on head and base declared items, head edges, and head
   retirement records, and checks the cycle, deleted-decision, and retired
   findings, their ackable values and locations, and their order on
   raw-findings by class and then by subject. *)
let test_node_scenario () =
  let d = Lifecycle_node.descriptor in
  Alcotest.(check string)
    "node name" "lifecycle"
    (Node_name.to_string (Node_descriptor.name d));
  Alcotest.(check bool)
    "node role is transform" true
    (Node_descriptor.role d = Node_descriptor.Transform);
  Alcotest.(check (list string))
    "required inputs"
    [ "declared-items"; "edges"; "retirement" ]
    (List.sort String.compare
       (List.map Stream_name.to_string (Node_descriptor.required_inputs d)));
  Alcotest.(check (list string))
    "no optional input" []
    (List.map Stream_name.to_string (Node_descriptor.optional_inputs d));
  Alcotest.(check (list string))
    "outputs" [ "raw-findings" ]
    (List.map Stream_name.to_string (Node_descriptor.outputs d));
  Alcotest.(check bool)
    "node descriptor equals descriptor" true
    (Node_descriptor.to_json
       (Node.descriptor
          (Lifecycle_node.node ~historical_paths:Historical_paths.empty ~head
             ~base:None))
    = Node_descriptor.to_json d);
  let emitted, findings =
    run_ok "scenario"
      ~declared:(scenario_declared @ scenario_base)
      ~edges:scenario_edges ~retirement:scenario_retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "the node emits the expected findings in class and subject order"
    scenario_expected
    (List.map finding_key emitted);
  Alcotest.(check (list (triple string string bool)))
    "the finding sink holds the expected findings" scenario_expected
    (sorted_keys findings);
  List.iter
    (fun f ->
      Alcotest.(check (option string))
        "every finding is for head" (Some "head")
        (Option.map
           (fun s -> Text.encode (Slot_name.to_text s))
           (Finding_parts.tree f));
      Alcotest.(check bool) "no mark" true (Finding_parts.mark f = None);
      Alcotest.(check bool)
        "no related message" true
        (Finding_parts.related f = []))
    emitted;
  let find cls subject =
    unwrap_some
      (cls ^ " " ^ subject)
      (List.find_opt
         (fun f -> class_str f = cls && subject_str f = subject)
         emitted)
  in
  let slice_loc file ~line ~column ~width =
    unwrap_ok "slice location"
      (Location.of_positions (path file) ~start:(position line column)
         ~after:(position line (column + width)))
  in
  let check_loc msg expected finding =
    Alcotest.(check bool)
      msg true
      (Option.equal Location.equal expected (Finding_parts.location finding))
  in
  check_loc "the cycle finding stands at the anchor declaration"
    (Some (slice_loc "docs/cyc-a.md" ~line:2 ~column:1 ~width:20))
    (find "cycle" "cyc-a");
  check_loc "the site finding stands at its citation"
    (Some (slice_loc "docs/guide.md" ~line:3 ~column:1 ~width:10))
    (find "retired" "docs/guide.md@L3C1");
  check_loc "the declared retired finding stands at its single occurrence"
    (Some (slice_loc "docs/kept.md" ~line:5 ~column:1 ~width:10))
    (find "retired" kept_subject);
  check_loc "the example retired finding stands at its single occurrence"
    (Some (slice_loc "docs/kept.md" ~line:9 ~column:1 ~width:10))
    (find "retired" example_subject_e2e);
  Alcotest.(check bool)
    "the deleted-decision finding has no location" true
    (Finding_parts.location (find "deleted-decision" "gone") = None)

(* @verifies lifecycle#{give-deleted-decision-findings@r1, give-retired-findings@r1}
   The test decodes all seven declared-item kinds, design and specification
   containment, top-level and full-name specifications, and standalone items
   with bare slugs and full names, and checks that shared-set membership keeps
   only uncontained bare-slug names and designs and decisions. *)
let test_node_kinds_and_containment () =
  let billing = decl_obj Kw.Design "billing" in
  let billing_x = decl_obj Kw.Req "billing#x" in
  let billing_contained = decl_obj Kw.Req "contained" in
  let billing_spec = decl_obj Kw.Spec "billing#sub" in
  let billing_sub_req = decl_obj Kw.Req "billing#r2" in
  let top_spec = decl_obj Kw.Spec "api" in
  let nested_bare_spec = decl_obj Kw.Spec "nested-bare" in
  let spec_req = decl_obj Kw.Req "api#r1" in
  let spec_schema = decl_obj Kw.Schema "api#sch" in
  let spec_atom = decl_obj Kw.Atom "api#at" in
  let spec_term = decl_obj Kw.Term "api#tm" in
  let solo_req = decl_obj Kw.Req "solo" in
  let full_req = decl_obj Kw.Req "billing#lone" in
  let full_spec = decl_obj Kw.Spec "billing#ext-spec" in
  let base_x = decl_obj Kw.Decision "x" in
  let base_contained = decl_obj Kw.Decision "contained" in
  let base_solo = decl_obj Kw.Decision "solo" in
  let base_api = decl_obj Kw.Decision "api" in
  let base_billing = decl_obj Kw.Decision "billing" in
  let head_declared =
    [
      decl_record billing;
      decl_record ~design:billing billing_x;
      decl_record ~design:billing billing_contained;
      decl_record ~design:billing billing_spec;
      decl_record ~design:billing ~specification:billing_spec billing_sub_req;
      decl_record top_spec;
      decl_record ~slug_owner:false nested_bare_spec;
      decl_record ~specification:top_spec spec_req;
      decl_record ~specification:top_spec spec_schema;
      decl_record ~specification:top_spec spec_atom;
      decl_record ~specification:top_spec spec_term;
      decl_record solo_req;
      decl_record full_req;
      decl_record full_spec;
    ]
  in
  let head_objs =
    [
      billing;
      billing_x;
      billing_contained;
      billing_spec;
      billing_sub_req;
      top_spec;
      nested_bare_spec;
      spec_req;
      spec_schema;
      spec_atom;
      spec_term;
      solo_req;
      full_req;
      full_spec;
    ]
  in
  let head_retirement =
    List.map (fun o -> retirement_item ~in_force:true o) head_objs
  in
  let base_declared =
    List.map
      (fun o -> decl_record ~tree:"base" o)
      [ base_x; base_contained; base_solo; base_api; base_billing ]
  in
  let emitted, _ =
    run_ok "kinds and containment"
      ~declared:(head_declared @ base_declared)
      ~edges:[] ~retirement:head_retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "only x and contained are deleted decisions; solo, api, and billing stay \
     in the shared set"
    [
      ("deleted-decision", "contained", false); ("deleted-decision", "x", false);
    ]
    (List.map finding_key emitted)

(* @verifies lifecycle#{give-retired-findings@r1, give-cycle-findings@r1, give-deleted-decision-findings@r1, historical-paths@r1}
   The test runs the node with historical-paths bindings and without a base
   slot, and checks that historical files remove retired and cycle findings,
   that no binding removes a deleted-decision finding, and that a run without
   a base slot gives no deleted-decision finding. *)
let test_node_parameters () =
  let all = historical [ "**" ] in
  let emitted, _ =
    run_ok "all historical" ~historical_paths:all
      ~declared:(scenario_declared @ scenario_base)
      ~edges:scenario_edges ~retirement:scenario_retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "a ** binding keeps only the deleted-decision finding"
    [ ("deleted-decision", "gone", false) ]
    (List.map finding_key emitted);
  let guide = historical [ "docs/guide.md" ] in
  let emitted, _ =
    run_ok "guide historical" ~historical_paths:guide
      ~declared:(scenario_declared @ scenario_base)
      ~edges:scenario_edges ~retirement:scenario_retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "a historical site file removes only its finding"
    (List.filter (fun (_, s, _) -> s <> "docs/guide.md@L3C1") scenario_expected)
    (List.map finding_key emitted);
  let kept_hist = historical [ "docs/kept.md" ] in
  let emitted, _ =
    run_ok "kept historical" ~historical_paths:kept_hist
      ~declared:(scenario_declared @ scenario_base)
      ~edges:scenario_edges ~retirement:scenario_retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "a historical declaration file removes the findings of its item and its \
     example"
    (List.filter
       (fun (_, s, _) -> s <> kept_subject && s <> example_subject_e2e)
       scenario_expected)
    (List.map finding_key emitted);
  let emitted, findings =
    run_ok "no base" ~base:None
      ~declared:(scenario_declared @ scenario_base)
      ~edges:scenario_edges ~retirement:scenario_retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "without a base slot the node gives no deleted-decision finding"
    (List.filter (fun (c, _, _) -> c <> "deleted-decision") scenario_expected)
    (List.map finding_key emitted);
  Alcotest.(check int)
    "the sink agrees" (List.length emitted) (List.length findings);
  let emitted, _ = run_ok "empty" ~declared:[] ~edges:[] ~retirement:[] () in
  Alcotest.(check int) "empty inputs give no finding" 0 (List.length emitted);
  let emitted, _ =
    run_ok "only base" ~declared:scenario_base ~edges:[] ~retirement:[] ()
  in
  Alcotest.(check (list string))
    "an empty head reports every base decision"
    [ "cyc-a"; "cyc-b"; "gone"; "kept"; "new-choice"; "old-choice"; "orphan" ]
    (List.map subject_str emitted)

(* @verifies lifecycle#{give-retired-findings@r1, give-cycle-findings@r1, historical-paths@r1}
   The test runs the node on duplicate declarations in both path orders, checks
   that two occurrences of a declared or example edge drop the finding
   location, checks that all-historical duplicates remove the finding, checks
   that identical duplicate retirement records are accepted, and checks
   declared-item tie-breaks by line, column, and content ID. *)
let test_node_duplicates () =
  let edges files =
    List.map
      (fun file ->
        edge_record ~file ~line:5 ~source:(From_declared kept)
          ~cited:(To_declared orphan) ())
      files
  in
  let retirement =
    [
      retirement_item ~in_force:false kept;
      retirement_item ~in_force:true kept;
      retirement_item ~in_force:false orphan;
    ]
  in
  let retirement_rev =
    [
      retirement_item ~in_force:true kept;
      retirement_item ~in_force:false kept;
      retirement_item ~in_force:false orphan;
    ]
  in
  let hist = historical [ "docs/archive/**" ] in
  let emitted, _ =
    run_ok "one live duplicate (historical path first)" ~historical_paths:hist
      ~declared:
        [
          decl_record ~file:"docs/archive/kept.md" kept;
          decl_record ~file:"docs/kept.md" kept;
          decl_record orphan;
        ]
      ~edges:(edges [ "docs/archive/kept.md"; "docs/kept.md" ])
      ~retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "a duplicate declaration outside the historical files keeps the finding"
    [ ("retired", kept_subject, true) ]
    (List.map finding_key emitted);
  Alcotest.(check bool)
    "two occurrences of a declared edge give no finding location" true
    (match emitted with [ f ] -> Finding_parts.location f = None | _ -> false);
  let hist_z = historical [ "docs/z/**" ] in
  let emitted, _ =
    run_ok "one live duplicate (live path first)" ~historical_paths:hist_z
      ~declared:
        [
          decl_record ~file:"docs/a.md" kept;
          decl_record ~file:"docs/z/old.md" kept;
          decl_record orphan;
        ]
      ~edges:(edges [ "docs/a.md"; "docs/z/old.md" ])
      ~retirement:retirement_rev ()
  in
  Alcotest.(check (list (triple string string bool)))
    "a live duplicate before a historical path also keeps the finding"
    [ ("retired", kept_subject, true) ]
    (List.map finding_key emitted);
  Alcotest.(check bool)
    "two occurrences in live-first order also give no finding location" true
    (match emitted with [ f ] -> Finding_parts.location f = None | _ -> false);
  let emitted, _ =
    run_ok "all duplicates historical" ~historical_paths:hist
      ~declared:
        [
          decl_record ~file:"docs/archive/kept.md" kept;
          decl_record ~file:"docs/archive/kept-2.md" kept;
          decl_record orphan;
        ]
      ~edges:(edges [ "docs/archive/kept.md"; "docs/archive/kept-2.md" ])
      ~retirement ()
  in
  Alcotest.(check (list (triple string string bool)))
    "historical duplicates remove the finding" []
    (List.map finding_key emitted);
  let emitted_ex, _ =
    run_ok "two occurrences of an example edge"
      ~declared:[ decl_record kept; decl_record old_choice ]
      ~edges:
        [
          edge_record ~file:"docs/kept.md" ~line:9
            ~source:(From_example (kept_example, kept))
            ~cited:(To_declared old_choice) ();
          edge_record ~file:"docs/kept.md" ~line:15
            ~source:(From_example (kept_example, kept))
            ~cited:(To_declared old_choice) ();
        ]
      ~retirement:
        [
          retirement_item ~in_force:true kept;
          retirement_item ~in_force:false old_choice;
        ]
      ()
  in
  Alcotest.(check (list (triple string string bool)))
    "two occurrences of an example edge give one finding"
    [ ("retired", example_subject_e2e, false) ]
    (List.map finding_key emitted_ex);
  Alcotest.(check bool)
    "two occurrences of an example edge give no finding location" true
    (match emitted_ex with
    | [ f ] -> Finding_parts.location f = None
    | _ -> false);
  let dup_alt = decl_obj ~body:"Alternate body of cyc-a." Kw.Decision "cyc-a" in
  let emitted_tie, _ =
    run_ok "declared-item sort tie-breaks"
      ~declared:
        [
          decl_record ~file:"docs/cyc-a.md" ~line:10 ~column:1 cyc_a;
          decl_record ~file:"docs/cyc-a.md" ~line:4 ~column:5 cyc_a;
          decl_record ~file:"docs/cyc-a.md" ~line:4 ~column:2 cyc_a;
          decl_record ~file:"docs/cyc-a.md" ~line:4 ~column:2 dup_alt;
        ]
      ~edges:
        [
          edge_record ~kind:"supersedes" ~file:"docs/cyc-a.md" ~line:6
            ~source:(From_declared cyc_a) ~cited:(To_declared cyc_a) ();
        ]
      ~retirement:
        [
          retirement_item ~in_force:true cyc_a;
          retirement_item ~in_force:true dup_alt;
        ]
      ()
  in
  Alcotest.(check (list (pair string (option (pair int int)))))
    "declared-item tie-breaks by line, column, and content ID select the first \
     anchor"
    [ ("cyc-a", Some (4, 2)) ]
    (List.map (fun f -> (subject_str f, start_of f)) emitted_tie)

(* @verifies lifecycle#{give-retired-findings@r1, give-cycle-findings@r1, give-deleted-decision-findings@r1}
   The test adds records of an unrelated tree slot, and edges and retirement
   records of the base slot, that would fault or give findings for head, and
   checks that the node ignores them. *)
let test_node_ignores_other_slots () =
  let stranger = decl_obj Kw.Decision "stranger" in
  let other_declared =
    [
      decl_record ~tree:"other" stranger;
      decl_record ~tree:"other" ~file:"docs/x.md" cyc_a;
    ]
  in
  let other_edges =
    [
      edge_record ~tree:"other" ~source:(From_declared stranger)
        ~cited:(To_declared gone) ();
      edge_record ~tree:"base" ~kind:"supersedes" ~source:(From_declared gone)
        ~cited:(To_declared gone) ();
    ]
  in
  let other_retirement =
    [
      retirement_item ~tree:"other" ~in_force:false stranger;
      retirement_supersedes ~tree:"other" ~source:stranger ~cited:gone ();
      retirement_item ~tree:"base" ~in_force:false gone;
      retirement_item ~tree:"base" ~in_force:true gone;
    ]
  in
  let emitted, _ =
    run_ok "other slots"
      ~declared:(other_declared @ scenario_declared @ scenario_base)
      ~edges:(other_edges @ scenario_edges)
      ~retirement:(other_retirement @ scenario_retirement)
      ()
  in
  Alcotest.(check (list (triple string string bool)))
    "records of other slots change nothing" scenario_expected
    (List.map finding_key emitted)

let set_member key value json =
  match json with
  | Json.Object members ->
      let k = text key in
      let replaced = ref false in
      let members =
        List.map
          (fun (mk, mv) ->
            if Text.equal mk k then begin
              replaced := true;
              (mk, value)
            end
            else (mk, mv))
          members
      in
      unwrap_some "object"
        (Json.object_ (if !replaced then members else members @ [ (k, value) ]))
  | _ -> Alcotest.fail "set_member needs an object"

let drop_member key json =
  match json with
  | Json.Object members ->
      let k = text key in
      unwrap_some "object"
        (Json.object_
           (List.filter (fun (mk, _) -> not (Text.equal mk k)) members))
  | _ -> Alcotest.fail "drop_member needs an object"

let minimal_declared = [ decl_record kept; decl_record orphan ]

let minimal_edges =
  [
    edge_record ~file:"docs/kept.md" ~source:(From_declared kept)
      ~cited:(To_declared orphan) ();
  ]

let minimal_retirement =
  [
    retirement_item ~in_force:true kept; retirement_item ~in_force:false orphan;
  ]

(* @verifies lifecycle#{give-retired-findings@r1, give-cycle-findings@r1, give-deleted-decision-findings@r1}
   The test checks valid empty slices, then changes one record of a valid run
   at a time and checks that each record that breaks the strict v3 schema, each
   inconsistent declared-items or edge record, each malformed record of another
   slot, each conflicting, missing, or orphan retirement record, each edge that
   names an absent declared item, and each non-JSON record or unexpected stream
   ends the run with Run_fault.Invalid_input. *)
let test_node_rejects_invalid_input () =
  let ok_result =
    run_ok "minimal" ~declared:minimal_declared ~edges:minimal_edges
      ~retirement:minimal_retirement ()
  in
  Alcotest.(check int)
    "the minimal run gives one finding" 1
    (List.length (fst ok_result));
  let empty_slice_result =
    run_ok "valid empty slices"
      ~declared:
        [ decl_record ~span:(0, 0) kept; decl_record ~span:(5, 5) orphan ]
      ~edges:
        [
          edge_record ~file:"docs/kept.md" ~span:(0, 0)
            ~source:(From_declared kept) ~cited:(To_declared orphan) ();
        ]
      ~retirement:minimal_retirement ()
  in
  Alcotest.(check int)
    "valid empty slices succeed and give one finding" 1
    (List.length (fst empty_slice_result));
  let decl = decl_record kept in
  let billing = decl_obj Kw.Design "billing" in
  let top_spec = decl_obj Kw.Spec "api" in
  let nested_spec = decl_obj Kw.Spec "billing#sub" in
  let full_spec = decl_obj Kw.Spec "billing#ext-spec" in
  let billing_req = decl_obj Kw.Req "billing#r1" in
  let name_obj = unwrap_some "name obj" (Object.name (text "kept")) in
  let edge = List.hd minimal_edges in
  let ex_edge =
    edge_record ~file:"docs/kept.md" ~line:9
      ~source:(From_example (kept_example, kept))
      ~cited:(To_declared orphan) ()
  in
  let site_edge =
    edge_record ~file:"docs/guide.md" ~line:3 ~source:From_site
      ~cited:(To_declared orphan) ()
  in
  let test_edge =
    edge_record ~file:"test/a.ml" ~line:2 ~column:4
      ~source:(From_test "test/a.ml#1") ~cited:(To_declared orphan) ()
  in
  let none_edge =
    edge_record ~file:"docs/guide.md" ~line:6 ~source:From_none
      ~cited:(To_declared orphan) ()
  in
  let name_target_edge =
    edge_record ~file:"docs/guide.md" ~line:8 ~source:From_site
      ~cited:(To_nothing "missing") ()
  in
  let ext_edge =
    edge_record ~file:"docs/kept.md" ~line:12 ~source:(From_declared kept)
      ~cited:(To_external "rfc/5234") ()
  in
  let item = retirement_item ~in_force:true kept in
  let with_decl d =
    (d :: [ decl_record orphan ], minimal_edges, minimal_retirement)
  in
  let only_decl d obj = ([ d ], [], [ retirement_item ~in_force:true obj ]) in
  let with_edge e = (minimal_declared, [ e ], minimal_retirement) in
  let with_retirement r = (minimal_declared, minimal_edges, r) in
  let bad_example_source_subject =
    Printf.sprintf "%s cites %s" (cid_string kept_example)
      (Content_id.to_string (Object.content_id (pin_obj orphan)))
  in
  let cases =
    [
      ( "a declared-items record with an extra member",
        with_decl (set_member "extra" (jbool true) decl) );
      ( "a declared-items record without content-hash",
        with_decl (drop_member "content-hash" decl) );
      ("a declared-items record without at", with_decl (drop_member "at" decl));
      ( "a declared-items record that is an array",
        ([ jarr [] ], minimal_edges, minimal_retirement) );
      ( "a declared-items record with a negative declaration-span",
        with_decl
          (set_member "declaration-span"
             (jobj [ ("from", jint (-1)); ("to", jint 5) ])
             decl) );
      ( "a declared-items record with an inverted declaration-span",
        with_decl
          (set_member "declaration-span"
             (jobj [ ("from", jint 10); ("to", jint 5) ])
             decl) );
      ( "a declared-items record with at after after",
        with_decl (set_member "after" (pos_json 1 1) decl) );
      ( "a declared-items record whose object is not a declared item",
        with_decl (set_member "object" (Object.json name_obj) decl) );
      ( "a declared-items record with the content hash of another object",
        with_decl
          (set_member "content-hash"
             (jstr (Object.content_hash orphan :> string))
             decl) );
      ( "a declared-items record with the content ID of another object",
        with_decl (set_member "content-id" (cid_json orphan) decl) );
      ( "a declared-items record with another kind",
        with_decl (set_member "kind" (jstr "req") decl) );
      ( "a declared-items record with an unknown kind",
        with_decl (set_member "kind" (jstr "note") decl) );
      ( "a declared-items record with another name",
        with_decl (set_member "name" (jstr "other") decl) );
      ( "a declared-items record with another deprecated value",
        with_decl (set_member "deprecated" (jbool true) decl) );
      ( "a decision record that owns a slug",
        with_decl (set_member "slug-owner" (jbool true) decl) );
      ( "a design record with slug-owner false",
        only_decl (decl_record ~slug_owner:false billing) billing );
      ( "a spec inside a design with slug-owner true",
        only_decl
          (decl_record ~design:billing ~slug_owner:true nested_spec)
          nested_spec );
      ( "a standalone full-name spec record with slug-owner true",
        only_decl (decl_record ~slug_owner:true full_spec) full_spec );
      ( "a req record with slug-owner true",
        only_decl (decl_record ~slug_owner:true billing_req) billing_req );
      ( "a design member without design-id",
        with_decl (set_member "design" (jstr "billing") decl) );
      ( "a design-id member without design",
        with_decl (set_member "design-id" (cid_json dropped_design) decl) );
      ( "a specification member without specification-id",
        with_decl (set_member "specification" (jstr "api") decl) );
      ( "a specification-id member without specification",
        with_decl (set_member "specification-id" (cid_json top_spec) decl) );
      ( "a design member on a design record",
        only_decl (decl_record ~design:dropped_design billing) billing );
      ( "a design member on a decision record",
        with_decl (decl_record ~design:billing kept) );
      ( "a specification member on a spec record",
        only_decl (decl_record ~specification:top_spec nested_spec) nested_spec
      );
      ( "a specification member on a design record",
        only_decl (decl_record ~specification:top_spec billing) billing );
      ( "a specification member on a decision record",
        with_decl (decl_record ~specification:top_spec kept) );
      ( "a design-id of a non-design kind",
        only_decl
          (decl_record ~design:billing billing_req
          |> set_member "design-id" (cid_json top_spec))
          billing_req );
      ( "a specification-id of a non-spec kind",
        only_decl
          (decl_record ~specification:top_spec billing_req
          |> set_member "specification-id" (cid_json billing))
          billing_req );
      ( "a declared-items record with an invalid path",
        with_decl (set_member "file" (jstr "/abs.md") decl) );
      ( "a declared-items record with a string slug-owner",
        with_decl (set_member "slug-owner" (jstr "false") decl) );
      ( "an edge record with an extra member",
        with_edge (set_member "extra" (jint 1) edge) );
      ( "an edge record with an unknown kind",
        with_edge (set_member "kind" (jstr "mentions") edge) );
      ( "an edge record with a string fits",
        with_edge (set_member "fits" (jstr "true") edge) );
      ( "an edge record with a non-computed-identity to target",
        with_edge (set_member "to" (cid_json kept) edge) );
      ( "an edge record with a negative span",
        with_edge
          (set_member "span"
             (jobj [ ("from", jint (-1)); ("to", jint 5) ])
             edge) );
      ( "an edge record with an inverted span",
        with_edge
          (set_member "span" (jobj [ ("from", jint 8); ("to", jint 3) ]) edge)
      );
      ( "an edge record with at after after",
        with_edge (set_member "after" (pos_json 1 1) edge) );
      ("an edge record without subject", with_edge (drop_member "subject" edge));
      ( "a declared edge with a disagreeing subject",
        with_edge (set_member "subject" (jstr "docs/kept.md@L3C1") edge) );
      ( "an example edge with a disagreeing subject",
        with_edge (set_member "subject" (jstr "docs/kept.md@L9C1") ex_edge) );
      ( "a site edge with a disagreeing subject",
        with_edge (set_member "subject" (jstr "docs/guide.md@L99C1") site_edge)
      );
      ( "a test edge with a disagreeing subject",
        with_edge (set_member "subject" (jstr "test/a.ml@L2C1") test_edge) );
      ( "a none-source edge with a disagreeing subject",
        with_edge (set_member "subject" (jstr "docs/guide.md@L7C1") none_edge)
      );
      ( "a pin target without target-name",
        with_edge (drop_member "target-name" edge) );
      ( "a pin target without target-label",
        with_edge (drop_member "target-label" edge) );
      ( "a name target without target-name",
        with_edge (drop_member "target-name" name_target_edge) );
      ( "a name target with target-label",
        with_edge (set_member "target-label" (jstr "r1") name_target_edge) );
      ( "an ext target with target-name",
        with_edge (set_member "target-name" (jstr "rfc") ext_edge) );
      ( "an ext target with target-label",
        with_edge (set_member "target-label" (jstr "r1") ext_edge) );
      ( "a declared edge without source-id",
        with_edge (drop_member "source-id" edge) );
      ( "a declared edge with a non-declared source-id",
        with_edge
          (edge
          |> set_member "source-id" (cid_json kept_example)
          |> set_member "subject" (jstr bad_example_source_subject)) );
      ( "a declared edge with a source-parent-id",
        with_edge (set_member "source-parent-id" (cid_json kept) edge) );
      ( "an example edge with a non-example source-id",
        with_edge
          (ex_edge
          |> set_member "source-id" (cid_json kept)
          |> set_member "subject" (jstr kept_subject)) );
      ( "an example edge with a non-declared source-parent-id",
        with_edge
          (set_member "source-parent-id" (cid_json kept_example) ex_edge) );
      ( "an example edge without source-parent-id",
        with_edge (drop_member "source-parent-id" ex_edge) );
      ( "a site edge with source-id",
        with_edge (set_member "source-id" (jstr "site-1") site_edge) );
      ( "a test edge without source-id",
        with_edge (drop_member "source-id" test_edge) );
      ( "a none-source edge with source-id",
        with_edge (set_member "source-id" (jstr "none-1") none_edge) );
      ( "a declared cited item without cited-id",
        with_edge (drop_member "cited-id" edge) );
      ( "a declared cited item without cited-item-kind",
        with_edge (drop_member "cited-item-kind" edge) );
      ( "a declared cited item whose cited-id disagrees with cited-item-kind",
        with_edge (set_member "cited-item-kind" (jstr "req") edge) );
      ( "a declared cited item with a non-content-id cited-id",
        with_edge (set_member "cited-id" (jstr "not-a-cid") edge) );
      ( "an external cited item without cited-id",
        with_edge (drop_member "cited-id" ext_edge) );
      ( "an external cited item with cited-item-kind",
        with_edge (set_member "cited-item-kind" (jstr "decision") ext_edge) );
      ( "a none cited item with cited-id",
        with_edge (set_member "cited-id" (jstr "missing") name_target_edge) );
      ( "an edge with an unknown source kind",
        with_edge (set_member "source-kind" (jstr "robot") edge) );
      ( "an edge from a declared item that head does not declare",
        with_edge
          (edge_record ~source:(From_declared gone) ~cited:(To_declared orphan)
             ()) );
      ( "an edge to a declared item that head does not declare",
        with_edge
          (edge_record ~source:(From_declared kept) ~cited:(To_declared gone) ())
      );
      ( "a none-source edge whose cited item head does not declare",
        with_edge (edge_record ~source:From_none ~cited:(To_declared gone) ())
      );
      ( "an edge from an example whose parent head does not declare",
        with_edge
          (edge_record
             ~source:(From_example (kept_example, gone))
             ~cited:(To_declared orphan) ()) );
      ( "a retirement record with an unknown record tag",
        with_retirement
          (set_member "record" (jstr "other") item :: minimal_retirement) );
      ( "a retirement record with an extra member",
        with_retirement
          (set_member "extra" (jint 1) item :: List.tl minimal_retirement) );
      ( "a retirement record without in-force",
        with_retirement
          (drop_member "in-force" item :: List.tl minimal_retirement) );
      ( "a retirement record with an unknown state",
        with_retirement
          (set_member "state" (jstr "maybe") item :: List.tl minimal_retirement)
      );
      ( "conflicting retirement records with different names",
        with_retirement
          (set_member "name" (jstr "other-name") item :: minimal_retirement) );
      ( "conflicting retirement records with different approval states",
        with_retirement
          (set_member "state" (jstr "declined") item :: minimal_retirement) );
      ( "a declared item without a retirement record",
        with_retirement (List.tl minimal_retirement) );
      ( "a head retirement item absent from head declared-items",
        with_retirement
          (retirement_item ~in_force:true gone :: minimal_retirement) );
      ( "a retirement record whose name disagrees",
        with_retirement
          (set_member "name" (jstr "other-name") item
          :: List.tl minimal_retirement) );
      ( "an effective supersedes record that names an unknown content ID",
        with_retirement
          (retirement_supersedes ~source:gone ~cited:orphan ()
          :: minimal_retirement) );
      ( "an effective supersedes record with an extra member",
        with_retirement
          (set_member "extra" (jint 1)
             (retirement_supersedes ~source:kept ~cited:orphan ())
          :: minimal_retirement) );
      ( "a malformed declared-items record on an unrelated slot",
        ( set_member "extra" (jbool true) (decl_record ~tree:"other" gone)
          :: minimal_declared,
          minimal_edges,
          minimal_retirement ) );
      ( "a malformed edge record on an unrelated slot",
        ( minimal_declared,
          drop_member "subject"
            (edge_record ~tree:"head-commit" ~source:From_site
               ~cited:(To_declared orphan) ())
          :: minimal_edges,
          minimal_retirement ) );
      ( "a malformed retirement record on an unrelated slot",
        ( minimal_declared,
          minimal_edges,
          drop_member "in-force"
            (retirement_item ~tree:"other" ~in_force:true gone)
          :: minimal_retirement ) );
    ]
  in
  List.iter
    (fun (msg, (declared, edges, retirement)) ->
      assert_invalid_input msg (run_lifecycle ~declared ~edges ~retirement ()))
    cases;
  match
    Lifecycle_node.node ~historical_paths:Historical_paths.empty ~head
      ~base:(Some base_slot)
  with
  | Node.Transform (module N) ->
      let st = unwrap_ok "node init" (N.init ()) in
      let non_json = Record.read_intent ~source:head (path "docs/a.md") in
      List.iter
        (fun s ->
          assert_invalid_input
            ("a non-JSON record on " ^ s)
            (N.on_record st ~stream:(stream s) non_json ~emit:(fun _ _ -> ())))
        [ "declared-items"; "edges"; "retirement" ];
      assert_invalid_input "a record on an unexpected stream"
        (N.on_record st ~stream:(stream "raw-findings")
           (Record.json (jobj []))
           ~emit:(fun _ _ -> ()))
  | _ -> Alcotest.fail "lifecycle node must be a transform node"

let corrupt_value = function
  | Json.Boolean _ -> jstr "not-a-bool"
  | Json.Integer _ -> jstr "not-an-int"
  | Json.String _ -> jint 42
  | Json.Object _ -> jarr []
  | Json.Array _ -> jbool true

type record_corruption =
  | Drop_field of int
  | Add_extra
  | Retype_field of int
  | Non_object of int

let valid_stream_records =
  let billing = decl_obj Kw.Design "billing" in
  let top_spec = decl_obj Kw.Spec "api" in
  let sub_req = decl_obj Kw.Req "billing#r1" in
  [|
    ("declared-items", decl_record kept);
    ("declared-items", decl_record billing);
    ("declared-items", decl_record top_spec);
    ( "declared-items",
      decl_record ~design:billing ~specification:top_spec sub_req );
    ( "edges",
      edge_record ~file:"docs/kept.md" ~source:(From_declared kept)
        ~cited:(To_declared orphan) () );
    ( "edges",
      edge_record ~file:"docs/kept.md" ~line:9
        ~source:(From_example (kept_example, kept))
        ~cited:(To_declared old_choice) () );
    ( "edges",
      edge_record ~file:"docs/guide.md" ~line:3 ~source:From_site
        ~cited:(To_nothing "missing") () );
    ( "edges",
      edge_record ~file:"test/a.ml" ~line:2 ~column:4
        ~source:(From_test "test/a.ml#1") ~cited:(To_external "rfc/5234") () );
    ( "edges",
      edge_record ~file:"docs/guide.md" ~line:6 ~source:From_none
        ~cited:(To_declared orphan) () );
    ("retirement", retirement_item ~in_force:true kept);
    ("retirement", retirement_supersedes ~source:new_choice ~cited:old_choice ());
  |]

let apply_corruption json = function
  | Drop_field idx -> (
      match json with
      | Json.Object members ->
          let k, _ = List.nth members (idx mod List.length members) in
          drop_member (Text.encode k) json
      | _ -> jarr [])
  | Add_extra -> set_member "unexpected-extra" (jbool true) json
  | Retype_field idx -> (
      match json with
      | Json.Object members ->
          let k, v = List.nth members (idx mod List.length members) in
          set_member (Text.encode k) (corrupt_value v) json
      | _ -> jarr [])
  | Non_object which -> (
      match which mod 4 with
      | 0 -> jbool false
      | 1 -> jint 7
      | 2 -> jstr "scalar"
      | _ -> jarr [])

(* @verifies lifecycle#{give-retired-findings@r1, give-cycle-findings@r1, give-deleted-decision-findings@r1}
   For generated corruptions that drop a member, add an extra member, retype a
   member, or replace the JSON object of a valid declared-items, edges, or
   retirement record, the node rejects every corrupted record with
   Run_fault.Invalid_input without raising. *)
let prop_node_rejects_corrupted_records =
  let node_mod =
    match
      Lifecycle_node.node ~historical_paths:Historical_paths.empty ~head
        ~base:(Some base_slot)
    with
    | Node.Transform m -> m
    | _ -> Alcotest.fail "lifecycle node must be a transform node"
  in
  let (module N) = node_mod in
  let gen_corruption =
    Gen.oneof
      [
        Gen.map (fun i -> Drop_field i) (Gen.int_range 0 30);
        Gen.return Add_extra;
        Gen.map (fun i -> Retype_field i) (Gen.int_range 0 30);
        Gen.map (fun i -> Non_object i) (Gen.int_range 0 3);
      ]
  in
  property ~count:300 ~name:"lifecycle node rejects corrupted stream records"
    ~print:(fun (idx, corr) ->
      let s, _ = valid_stream_records.(idx) in
      let desc =
        match corr with
        | Drop_field i -> Printf.sprintf "drop(%d)" i
        | Add_extra -> "add_extra"
        | Retype_field i -> Printf.sprintf "retype(%d)" i
        | Non_object i -> Printf.sprintf "non_object(%d)" i
      in
      Printf.sprintf "record=%d(%s) corruption=%s" idx s desc)
    (Gen.pair
       (Gen.int_range 0 (Array.length valid_stream_records - 1))
       gen_corruption)
    (fun (idx, corr) ->
      let stream_str, valid_json = valid_stream_records.(idx) in
      let bad_json = apply_corruption valid_json corr in
      match N.init () with
      | Error _ -> false
      | Ok st -> (
          match
            N.on_record st ~stream:(stream stream_str) (Record.json bad_json)
              ~emit:(fun _ _ -> ())
          with
          | Error (Run_fault.Invalid_input _) -> true
          | Error _ | Ok _ -> false))

let node_names =
  [| "alpha"; "beta"; "gamma"; "delta"; "eps-1"; "eps-2"; "zeta"; "mu" |]

type node_case = {
  nc_in_force : bool array;
  nc_supersedes : (int * int * bool * bool) list;
  nc_cites : (int option * int) list;
  nc_base_extra : int list;
}

let gen_node_case =
  Gen.(
    int_range 1 6 >>= fun n ->
    map4
      (fun nc_in_force nc_supersedes nc_cites nc_base_extra ->
        { nc_in_force; nc_supersedes; nc_cites; nc_base_extra })
      (array_size (return n) bool)
      (list_size (int_range 0 8)
         (map4
            (fun s c fits eff -> (s, c, fits, eff))
            (int_range 0 (n - 1))
            (int_range 0 (n - 1))
            (oneof_list [ true; true; false ])
            bool))
      (list_size (int_range 0 6)
         (pair (option (int_range 0 (n - 1))) (int_range 0 (n - 1))))
      (list_size (int_range 0 3) (int_range 0 2)))

let print_node_case c =
  Printf.sprintf "in_force=[%s] supersedes=[%s] cites=[%s] base_extra=[%s]"
    (String.concat ";" (Array.to_list (Array.map string_of_bool c.nc_in_force)))
    (String.concat ";"
       (List.map
          (fun (s, t, fits, eff) ->
            Printf.sprintf "%d->%d%s%s" s t
              (if fits then "" else "(unfit)")
              (if eff then "(effective)" else ""))
          c.nc_supersedes))
    (String.concat ";"
       (List.map
          (fun (s, t) ->
            Printf.sprintf "%s->%d"
              (match s with Some s -> string_of_int s | None -> "site")
              t)
          c.nc_cites))
    (String.concat ";" (List.map string_of_int c.nc_base_extra))

let node_case_records c =
  let n = Array.length c.nc_in_force in
  let objs = Array.init n (fun i -> decl_obj Kw.Decision node_names.(i)) in
  let extras =
    Array.init 3 (fun i -> decl_obj Kw.Decision (Printf.sprintf "removed-%d" i))
  in
  let declared =
    Array.to_list (Array.map (fun o -> decl_record o) objs)
    @ Array.to_list (Array.map (fun o -> decl_record ~tree:"base" o) objs)
    @ List.map
        (fun i -> decl_record ~tree:"base" extras.(i))
        (List.sort_uniq compare c.nc_base_extra)
  in
  let retirement =
    Array.to_list
      (Array.mapi
         (fun i o -> retirement_item ~in_force:c.nc_in_force.(i) o)
         objs)
    @ List.filter_map
        (fun (s, t, _, eff) ->
          if eff then
            Some (retirement_supersedes ~source:objs.(s) ~cited:objs.(t) ())
          else None)
        c.nc_supersedes
  in
  let edges =
    List.mapi
      (fun k (s, t, fits, _) ->
        edge_record ~kind:"supersedes" ~fits
          ~file:("docs/" ^ node_names.(s) ^ ".md")
          ~line:(10 + k)
          ~source:(From_declared objs.(s))
          ~cited:(To_declared objs.(t))
          ())
      c.nc_supersedes
    @ List.mapi
        (fun k (s, t) ->
          match s with
          | None ->
              edge_record ~file:"docs/site.md" ~line:(k + 1) ~source:From_site
                ~cited:(To_declared objs.(t))
                ()
          | Some s ->
              edge_record
                ~file:("docs/" ^ node_names.(s) ^ ".md")
                ~line:(30 + k)
                ~source:(From_declared objs.(s))
                ~cited:(To_declared objs.(t))
                ())
        c.nc_cites
  in
  (objs, declared, edges, retirement)

let reference_node c objs =
  let n = Array.length c.nc_in_force in
  let in_force = c.nc_in_force in
  let succ_edges =
    List.filter_map
      (fun (s, t, _, eff) -> if eff then Some (edge s t) else None)
      c.nc_supersedes
  in
  let has_successor i =
    reference_successors ~in_force ~edges:succ_edges i <> []
  in
  let cycle_items =
    Array.init n (fun i ->
        cycle_item ~file:("docs/" ^ node_names.(i) ^ ".md") node_names.(i))
  in
  let cycle_edges =
    List.map (fun (s, t, fits, _) -> cycle_edge ~fits s t) c.nc_supersedes
  in
  let cycles =
    List.map
      (fun s -> ("cycle", s, false))
      (reference_cycles ~historical_paths:Historical_paths.empty cycle_items
         cycle_edges)
  in
  let deleted =
    List.map
      (fun i -> ("deleted-decision", Printf.sprintf "removed-%d" i, false))
      (List.sort_uniq compare c.nc_base_extra)
  in
  let retired =
    List.concat
      (List.mapi
         (fun k (s, t) ->
           if in_force.(t) then []
           else
             match s with
             | None ->
                 [
                   ( "retired",
                     Printf.sprintf "docs/site.md@L%dC1" (k + 1),
                     false );
                 ]
             | Some s ->
                 if not in_force.(s) then []
                 else
                   [
                     ( "retired",
                       Printf.sprintf "%s cites %s"
                         (cid_string objs.(s))
                         (Content_id.to_string
                            (Object.content_id (pin_obj objs.(t)))),
                       not (has_successor t) );
                   ])
         c.nc_cites)
    |> List.sort_uniq compare
  in
  List.sort
    (fun (c1, s1, a1) (c2, s2, a2) ->
      match String.compare c1 c2 with
      | 0 -> (
          match subject_compare s1 s2 with 0 -> Bool.compare a1 a2 | c -> c)
      | c -> c)
    (cycles @ deleted @ retired)

(* @verifies lifecycle#{give-successors@r1, give-retired-findings@r1, give-cycle-findings@r1, give-deleted-decision-findings@r1}
   For generated head and base trees of decision records with random in-force
   states, supersedes edges, effective supersedes records, and citations from
   sites and declared items, the test checks that the node gives the findings
   of a reference model, emits them in class and subject order, and gives the
   same findings for every order of the input records. *)
let prop_node_reference_and_order =
  property ~count:100
    ~name:"lifecycle node equals the reference and ignores record order"
    ~print:(fun (c, _) -> print_node_case c)
    (Gen.pair gen_node_case
       (Gen.list_size (Gen.return 40) (Gen.int_range 0 1000)))
    (fun (c, keys) ->
      let objs, declared, edges, retirement = node_case_records c in
      let expected = reference_node c objs in
      let emitted, findings =
        run_ok "generated" ~declared ~edges ~retirement ()
      in
      let emitted2, findings2 =
        run_ok "generated and shuffled"
          ~declared:(shuffle_with keys declared)
          ~edges:(shuffle_with (List.rev keys) edges)
          ~retirement:(shuffle_with keys (List.rev retirement))
          ()
      in
      let emitted_order =
        List.map (fun f -> (class_str f, subject_str f)) emitted
      in
      sorted_keys emitted = expected
      && sorted_keys findings = expected
      && List.map finding_key emitted = List.map finding_key emitted2
      && List.length findings = List.length findings2
      && List.for_all2 Finding_parts.equal findings findings2
      && is_sorted_by
           (fun (c1, s1) (c2, s2) ->
             match String.compare c1 c2 with
             | 0 -> subject_compare s1 s2
             | c -> c)
           emitted_order)

let tests =
  Set_vectors.covers "lifecycle" lifecycle_vectors lifecycle_vector_groups
  :: Set_vectors.tests "lifecycle" lifecycle_vector_groups
  @ [
      Alcotest.test_case
        "Historical_paths membership, .sinter exclusion, and errors" `Quick
        test_historical_paths_unit;
      prop_historical_paths;
      Alcotest.test_case "Successors chains, cycles, and preconditions" `Quick
        test_successors_unit;
      prop_successors_reference;
      prop_successors_edge_order;
      Alcotest.test_case "Retired_findings rules, ackable values, and grouping"
        `Quick test_retired_unit;
      prop_retired_reference;
      prop_retired_order;
      Alcotest.test_case "Cycle_findings cycles, anchors, and preconditions"
        `Quick test_cycles_unit;
      prop_cycles_reference;
      prop_cycles_order;
      Alcotest.test_case
        "Deleted_decision_findings names, sets, and preconditions" `Quick
        test_deleted_unit;
      prop_deleted_reference;
      Alcotest.test_case "Lifecycle_node descriptor and scenario findings"
        `Quick test_node_scenario;
      Alcotest.test_case "Lifecycle_node kinds, containment, and shared set"
        `Quick test_node_kinds_and_containment;
      Alcotest.test_case "Lifecycle_node historical paths and base slot" `Quick
        test_node_parameters;
      Alcotest.test_case "Lifecycle_node duplicate declarations" `Quick
        test_node_duplicates;
      Alcotest.test_case "Lifecycle_node ignores other slots" `Quick
        test_node_ignores_other_slots;
      Alcotest.test_case "Lifecycle_node rejects invalid input" `Quick
        test_node_rejects_invalid_input;
      prop_node_rejects_corrupted_records;
      prop_node_reference_and_order;
    ]
