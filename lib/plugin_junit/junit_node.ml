(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_dataflow
module String_map = Map.Make (String)
module Int_set = Set.Make (Int)

let ( let* ) = Result.bind
let tests_stream = Stream_input.stream "tests"
let edges_stream = Stream_input.stream "edges"
let imports_stream = Stream_input.stream "report-imports"
let contents_stream = Stream_input.stream "file-contents"
let outcomes_stream = Stream_input.stream "test-outcomes"
let findings_stream = Stream_input.stream "raw-findings"
let intents_stream = Stream_input.stream "read-intents"
let invalid = Stream_input.invalid

let unknown_stream =
  invalid ~what:"junit input" "the record comes from an unknown stream"

let in_trees trees tree = List.exists (Slot_name.equal tree) trees
let slot_key slot = Text.encode (Slot_name.to_text slot)
let path_key path = Text.encode (Sinter_paths.Path.to_text path)
let content_key source path = slot_key source ^ "\000" ^ path_key path

let read_intents_descriptor =
  Stream_input.descriptor ~name:"report-reads" ~inputs:[ imports_stream ]
    ~outputs:[ intents_stream ]

let read_intents_node ~trees =
  let module M = struct
    type state = (Slot_name.t * Sinter_paths.Path.t) String_map.t

    let descriptor = read_intents_descriptor
    let init () = Ok String_map.empty

    let on_record state ~stream record ~emit:_ =
      if Stream_name.equal stream imports_stream then
        Result.map
          (fun (import : Stream_input.import) ->
            if in_trees trees import.tree then
              List.fold_left
                (fun state (entry : Stream_input.report_entry) ->
                  String_map.add
                    (content_key entry.source entry.path)
                    (entry.source, entry.path) state)
                state import.reports
            else state)
          (Stream_input.import record)
      else Error unknown_stream

    let finish state ~emit =
      String_map.iter
        (fun _ (source, path) ->
          emit intents_stream (Record.read_intent ~source path))
        state;
      Ok ()
  end in
  Node.transform (module M)

type state = {
  tests : Stream_input.test list;
  edges : Stream_input.edge list;
  imports : Stream_input.import list;
  contents : Record.file_status String_map.t;
}

let add_content report_sources state record =
  let* source, path, status = Stream_input.file_content record in
  let key = content_key source path in
  let kept =
    Option.fold ~none:true
      ~some:(fun sources -> in_trees sources source)
      report_sources
  in
  match String_map.find_opt key state.contents with
  | _ when not kept -> Ok state
  | Some other when other <> status ->
      Error
        (invalid ~what:"file-contents record"
           "two records of one source and path differ")
  | Some _ | None ->
      Ok { state with contents = String_map.add key status state.contents }

let on_record trees report_sources state ~stream record =
  if Stream_name.equal stream tests_stream then
    Result.map
      (fun (t : Stream_input.test) ->
        if in_trees trees t.tree then { state with tests = t :: state.tests }
        else state)
      (Stream_input.test record)
  else if Stream_name.equal stream edges_stream then
    Result.map
      (fun (e : Stream_input.edge) ->
        if in_trees trees e.tree then { state with edges = e :: state.edges }
        else state)
      (Stream_input.edge record)
  else if Stream_name.equal stream imports_stream then
    Result.map
      (fun (i : Stream_input.import) ->
        if in_trees trees i.tree then
          { state with imports = i :: state.imports }
        else state)
      (Stream_input.import record)
  else if Stream_name.equal stream contents_stream then
    add_content report_sources state record
  else Error unknown_stream

let all f list =
  List.fold_left
    (fun acc x ->
      let* acc = acc in
      let* y = f x in
      Ok (y :: acc))
    (Ok []) list
  |> Result.map List.rev

let tests_by_id tests =
  List.fold_left
    (fun acc (t : Stream_input.test) ->
      let* map = acc in
      let id = Text.encode t.id in
      if String_map.mem id map then
        Error
          (invalid ~what:"tests record" ("two tests have the test ID " ^ id))
      else Ok (String_map.add id t map))
    (Ok String_map.empty) tests

let bad_suite id =
  Error
    (invalid ~what:"tests record"
       ("the member \"enclosing-suites\" of the test " ^ id
      ^ " names no enclosing test suite of its file"))

let enclosing positions (tests : Stream_input.test array) i =
  let t = tests.(i) in
  let id = Text.encode t.id in
  let* list =
    all
      (fun suite ->
        match String_map.find_opt (Text.encode suite) positions with
        | Some p
          when p <> i && tests.(p).suite
               && Sinter_paths.Path.equal tests.(p).path t.path ->
            Ok p
        | Some _ | None -> bad_suite id)
      t.enclosing
  in
  if List.compare_lengths (List.sort_uniq Int.compare list) list = 0 then
    Ok list
  else bad_suite id

let acyclic enclosing =
  let n = Array.length enclosing in
  let inner = Array.make n [] in
  Array.iteri
    (fun u suites -> List.iter (fun s -> inner.(s) <- u :: inner.(s)) suites)
    enclosing;
  let degree = Array.map List.length enclosing in
  let rec go ready count =
    match ready with
    | [] -> count
    | s :: rest ->
        let ready =
          List.fold_left
            (fun ready u ->
              degree.(u) <- degree.(u) - 1;
              if degree.(u) = 0 then u :: ready else ready)
            rest inner.(s)
        in
        go ready (count + 1)
  in
  let roots = List.filter (fun u -> degree.(u) = 0) (List.init n Fun.id) in
  if go roots 0 = n then Ok ()
  else
    Error
      (invalid ~what:"tests record"
         "the members \"enclosing-suites\" form a cycle")

let sorted_imports imports =
  let sorted =
    List.sort
      (fun (a : Stream_input.import) (b : Stream_input.import) ->
        Int.compare a.index b.index)
      imports
  in
  let indices = List.map (fun (i : Stream_input.import) -> i.index) sorted in
  if List.compare_lengths (List.sort_uniq Int.compare indices) indices = 0 then
    Ok sorted
  else
    Error
      (invalid ~what:"report-imports record"
         "two imports of one tree have the same import index")

let class_key (t : Stream_input.test) =
  String.concat "\000"
    [
      Bool.to_string t.suite;
      path_key t.path;
      Sinter_json.canonical_byte_sequence t.name;
    ]

type tree_input = {
  tests : Stream_input.test array;
  positions : int String_map.t;
  alike : int list String_map.t;
  entries : Test_entry.t list;
}

let limit_fault where limit =
  Run_fault.Resource_limit { limit = Limit.to_string limit; where }

let missing (entry : Stream_input.report_entry) =
  Run_fault.Missing_part
    {
      what =
        "the report file " ^ path_key entry.path ^ " of the source "
        ^ slot_key entry.source;
      recovery_hint =
        "Supply the report file as a readable regular file, and run the check \
         again.";
    }

let entries_of profiles input cache (entry : Stream_input.report_entry) =
  match String_map.find_opt entry.profile cache with
  | Some entries -> Ok (entries, cache)
  | None -> (
      match Runner_profiles.find profiles entry.profile with
      | None ->
          Error
            (invalid ~what:"report-imports record"
               ("the profile " ^ entry.profile ^ " is not a runner profile"))
      | Some data ->
          Result.map_error
            (limit_fault ("the profile " ^ entry.profile))
            (Result.map
               (fun entries ->
                 (entries, String_map.add entry.profile entries cache))
               (Report_reader.entries data input.entries)))

let linked input ids =
  List.sort_uniq Int.compare
    (List.concat_map
       (fun id ->
         String_map.find
           (class_key
              input.tests.(String_map.find (Text.encode id) input.positions))
           input.alike)
       ids)

let report_results input results links =
  let grouped = Array.make (List.length results) [] in
  List.iter (fun (n, id) -> grouped.(n - 1) <- id :: grouped.(n - 1)) links;
  List.mapi
    (fun i (r : Test_result.t) : Outcomes.report_result ->
      {
        name = r.name;
        status = r.status;
        file = r.file;
        links = linked input grouped.(i);
      })
    results

let read_report profiles contents input cache
    (entry : Stream_input.report_entry) =
  let* entries, cache = entries_of profiles input cache entry in
  match String_map.find_opt (content_key entry.source entry.path) contents with
  | Some (Record.Found bytes) ->
      let* reading =
        Result.map_error
          (limit_fault (path_key entry.path))
          (Report_reader.read entries bytes)
      in
      let reading =
        match reading with
        | Report_reader.Unreadable -> Outcomes.Unreadable
        | Report_reader.Bound { results; links } ->
            Outcomes.Bound (report_results input results links)
      in
      Ok ({ Outcomes.hash = Sinter_hashes.Hash.compute bytes; reading }, cache)
  | Some (Record.No_file | Record.Symbolic_link | Record.Not_a_regular_file)
  | None ->
      Error (missing entry)

let triple input (t : Stream_input.narrowing) =
  match String_map.find_opt (Text.encode t.test_id) input.positions with
  | Some test -> Ok { Outcomes.report = t.report; result = t.result; test }
  | None ->
      Error
        (invalid ~what:"report-imports record"
           ("a narrowing triple names the unknown test ID "
          ^ Text.encode t.test_id))

let outcome_import profiles contents input (cache, acc)
    (import : Stream_input.import) =
  let* cache, reports =
    List.fold_left
      (fun state entry ->
        let* cache, reports = state in
        let* report, cache = read_report profiles contents input cache entry in
        Ok (cache, report :: reports))
      (Ok (cache, []))
      import.reports
  in
  let* narrowing = all (triple input) import.narrowing in
  Ok (cache, { Outcomes.reports = List.rev reports; narrowing } :: acc)

let edge_of input (e : Stream_input.edge) =
  match e.test with
  | None -> Ok None
  | Some id -> (
      match String_map.find_opt (Text.encode id) input.positions with
      | Some source when e.verifies ->
          Ok
            (Some
               {
                 Evidence_findings.source;
                 subject = e.subject;
                 cited = e.cited;
                 location = Some e.location;
               })
      | Some _ -> Ok None
      | None ->
          Error
            (invalid ~what:"edges record"
               ("an edge names the unknown test ID " ^ Text.encode id)))

let ambiguous_test (t : Stream_input.test) =
  let text =
    Printf.sprintf "%s@L%dC%d" (path_key t.path) t.at.line t.at.column
  in
  Result.map
    (fun subject -> { Evidence_findings.subject; location = Some t.location })
    (Result.map_error
       (fun _ ->
         invalid ~what:"tests record" "the test gives no finding subject")
       (Subject.of_text (Code_points.text text)))

let tree_input (state : state) tree =
  let* by_id =
    tests_by_id
      (List.filter
         (fun (t : Stream_input.test) -> Slot_name.equal t.tree tree)
         state.tests)
  in
  let tests = Array.of_list (List.map snd (String_map.bindings by_id)) in
  let positions =
    String_map.of_list
      (List.mapi
         (fun i (t : Stream_input.test) -> (Text.encode t.id, i))
         (Array.to_list tests))
  in
  let alike =
    Array.fold_right
      (fun (i, t) map ->
        String_map.update (class_key t)
          (fun list -> Some (i :: Option.value ~default:[] list))
          map)
      (Array.mapi (fun i t -> (i, t)) tests)
      String_map.empty
  in
  let entries =
    Array.to_list
      (Array.map
         (fun (t : Stream_input.test) ->
           {
             Test_entry.id = t.id;
             path = t.path;
             suite = t.suite;
             names = t.pieces;
           })
         tests)
  in
  Ok { tests; positions; alike; entries }

(* @satisfies junit#read-report-file@r1
   @satisfies junit#isolate-tree-evidence@r1
   @satisfies junit#give-test-outcomes@r1
   @satisfies junit#write-no-import-after-read-error@r1
   @satisfies junit#give-evidence-findings@r1
   The function reads the report files of the imports of one tree slot, in the
   order of their import index, with the runner data of their profiles, and it
   uses only the records of that slot. It returns the outcome records and the
   findings of the slot and emits nothing, so a run fault in any slot leaves
   no outcome, no finding, and no import. *)
let evaluate_tree profiles (state : state) tree =
  let* input = tree_input state tree in
  let* enclosing =
    all
      (enclosing input.positions input.tests)
      (List.init (Array.length input.tests) Fun.id)
  in
  let enclosing = Array.of_list enclosing in
  let* () = acyclic enclosing in
  let* imports =
    sorted_imports
      (List.filter
         (fun (i : Stream_input.import) -> Slot_name.equal i.tree tree)
         state.imports)
  in
  let* _, reversed =
    List.fold_left
      (fun acc import ->
        let* acc = acc in
        outcome_import profiles state.contents input acc import)
      (Ok (String_map.empty, []))
      imports
  in
  let outcome_tests =
    Array.mapi
      (fun i (t : Stream_input.test) ->
        {
          Outcomes.path = t.path;
          name = t.name;
          suite = t.suite;
          enclosing = enclosing.(i);
        })
      input.tests
  in
  let* evaluation =
    Result.map_error
      (fun (Outcomes.Invalid_narrowing { import }) ->
        invalid ~what:"report-imports record"
          (Printf.sprintf
             "the narrowing of import %d of the tree %s is not valid"
             (List.nth imports (import - 1) : Stream_input.import).index
             (slot_key tree)))
      (Outcomes.evaluate outcome_tests (List.rev reversed))
  in
  let* edges =
    all (edge_of input)
      (List.filter
         (fun (e : Stream_input.edge) -> Slot_name.equal e.tree tree)
         state.edges)
  in
  let positions = List.init (Array.length input.tests) Fun.id in
  let* ambiguous =
    all
      (fun i -> ambiguous_test input.tests.(i))
      (List.filter (Outcomes.ambiguous evaluation) positions)
  in
  let findings =
    Evidence_findings.compute ~tree
      ~has_evidence:(Outcomes.has_evidence evaluation)
      ~outcomes:
        (Array.map
           (fun i -> Some (Outcomes.outcome evaluation i))
           (Array.of_list positions))
      ~edges:(List.filter_map Fun.id edges)
      ~ambiguous
  in
  let ids = Array.map (fun (t : Stream_input.test) -> t.id) input.tests in
  let evidence =
    Outcome_records.evidence ~tree ~imports:(List.length imports)
  in
  let tests =
    List.map
      (fun i ->
        let t = input.tests.(i) in
        Outcome_records.test ~tree ~id:t.id ~path:t.path ~ids evaluation i)
      positions
  in
  Ok
    (List.map
       (fun json -> (outcomes_stream, Record.json json))
       (evidence :: tests)
    @ List.map (fun f -> (findings_stream, Record.finding f)) findings)

let descriptor =
  Stream_input.descriptor ~name:"junit"
    ~inputs:[ tests_stream; edges_stream; imports_stream; contents_stream ]
    ~outputs:[ outcomes_stream; findings_stream ]

let node ?report_sources profiles ~trees =
  let module M = struct
    type nonrec state = state

    let descriptor = descriptor

    let init () =
      Ok { tests = []; edges = []; imports = []; contents = String_map.empty }

    let on_record state ~stream record ~emit:_ =
      on_record trees report_sources state ~stream record

    let finish state ~emit =
      Result.map
        (List.iter (List.iter (fun (stream, record) -> emit stream record)))
        (all
           (evaluate_tree profiles state)
           (List.sort_uniq Slot_name.compare trees))
  end in
  Node.transform (module M)
