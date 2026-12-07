(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_dataflow
module Path = Sinter_paths.Path
module Hash = Sinter_hashes.Hash
module Json = Sinter_json
module Store_fs = Sinter_file_read.Store_fs
module Limit = Sinter_plugin_junit.Limit
module Status = Sinter_plugin_junit.Status
module Runner_data = Sinter_plugin_junit.Runner_data
module Runner_profiles = Sinter_plugin_junit.Runner_profiles
module Report_path = Sinter_plugin_junit.Report_path
module Test_entry = Sinter_plugin_junit.Test_entry
module Test_result = Sinter_plugin_junit.Test_result
module Name_pattern = Sinter_plugin_junit.Name_pattern
module Report_reader = Sinter_plugin_junit.Report_reader
module Outcomes = Sinter_plugin_junit.Outcomes
module Evidence_findings = Sinter_plugin_junit.Evidence_findings
module Junit_node = Sinter_plugin_junit.Junit_node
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
let hash_of s = unwrap_some ("hash " ^ s) (Hash.validate s)
let stream s = unwrap_some ("stream " ^ s) (Stream_name.of_string s)
let node_name s = unwrap_some ("node " ^ s) (Node_name.of_string s)

let loc_span file_path ~line ~col ~end_line ~end_col =
  unwrap_ok "location"
    (Location.of_positions (path file_path)
       ~start:{ Lines.line; column = col }
       ~after:{ Lines.line = end_line; column = end_col })

let jstr s = Json.string (text s)
let jint n = unwrap_some "json int" (Json.integer n)
let jbool = Json.boolean
let jarr = Json.array

let jobj pairs =
  unwrap_some "json object"
    (Json.object_ (List.map (fun (k, v) -> (text k, v)) pairs))

let assert_invalid_arg msg f =
  match f () with
  | exception Invalid_argument m when not (String.equal m "index out of bounds")
    ->
      ()
  | exception Invalid_argument _ ->
      Alcotest.failf
        "expected a checked Invalid_argument, not an array bound: %s" msg
  | _ -> Alcotest.failf "expected Invalid_argument: %s" msg

let finding_class_str f =
  Text.encode (Class_slug.to_text (Finding_parts.class_slug f))

let finding_subject_str f =
  Text.encode (Subject.to_text (Finding_parts.subject f))

let check_finding_invariants ~tree f =
  Alcotest.(check (option string))
    "finding tree matches slot"
    (Some (Text.encode (Slot_name.to_text tree)))
    (Option.map
       (fun s -> Text.encode (Slot_name.to_text s))
       (Finding_parts.tree f));
  Alcotest.(check bool) "finding has no mark" true (Finding_parts.mark f = None);
  Alcotest.(check bool)
    "finding has no related messages" true
    (Finding_parts.related f = []);
  Alcotest.(check bool) "finding is not ackable" false (Finding_parts.ackable f);
  Alcotest.(check bool)
    "finding message is non-empty" true
    (Text.length (Message.to_text (Finding_parts.message f)) > 0)

let decode_report_bytes value =
  match value with
  | Json.String t -> Text.encode t
  | Json.Object _ ->
      unwrap_some "hex report bytes" (Json.Hex_bytes.of_json value)
  | _ -> Alcotest.fail "report value is neither string nor hex object"

let parse_test_entry_piece piece =
  match Set_vectors.member_opt "text" piece with
  | Some v -> Test_entry.Text_piece (Set_vectors.to_text v)
  | None -> (
      match Set_vectors.member_opt "placeholder" piece with
      | Some v -> Test_entry.Placeholder_piece (Set_vectors.to_text v)
      | None -> Alcotest.fail "piece has neither text nor placeholder")

let parse_test_entry v =
  let id = Set_vectors.to_text (Set_vectors.member "id" v) in
  let p =
    unwrap_ok "test entry path"
      (Path.of_text (Set_vectors.to_text (Set_vectors.member "path" v)))
  in
  let suite =
    match Set_vectors.member "suite" v with
    | Json.Boolean b -> b
    | _ -> Alcotest.fail "suite is not a boolean"
  in
  let names =
    List.map
      (fun name_arr ->
        List.map parse_test_entry_piece (Set_vectors.elements name_arr))
      (Set_vectors.elements (Set_vectors.member "names" v))
  in
  { Test_entry.id; path = p; suite; names }

let encode_test_result (r : Test_result.t) =
  let joined =
    match r.parts with
    | [] -> Text.empty
    | first :: rest ->
        Text.concat
          (first :: List.concat_map (fun part -> [ text " "; part ]) rest)
  in
  Alcotest.(check bool)
    "test result name equals parts joined by spaces" true
    (Text.equal joined r.name);
  let fields =
    [
      ("name", Set_vectors.text r.name);
      ("status", Set_vectors.string (Status.to_string r.status));
    ]
    @ (match r.file with
      | Some f -> [ ("file", Set_vectors.text f) ]
      | None -> [])
    @ (match r.line with
      | Some l -> [ ("line", Set_vectors.integer l) ]
      | None -> [])
    @
    match r.duration with
    | Some ms -> [ ("ms", Set_vectors.integer ms) ]
    | None -> []
  in
  Set_vectors.object_ fields

let encode_outcome_source (s : Outcomes.source) =
  let files =
    List.map
      (fun ((h : Hash.t), bound) ->
        Set_vectors.object_
          [
            ("hash", Set_vectors.string (h :> string));
            ( "reading",
              Set_vectors.string (if bound then "bound" else "unreadable") );
          ])
      s.files
  in
  let narrowing =
    List.map
      (fun (t : Outcomes.triple) ->
        Json.array
          [
            Set_vectors.integer t.report;
            Set_vectors.integer t.result;
            Set_vectors.integer t.test;
          ])
      s.narrowing
  in
  let results =
    List.map
      (fun (c : Outcomes.contributing) ->
        Set_vectors.object_
          [
            ("n", Set_vectors.integer c.n);
            ("name", Set_vectors.text c.name);
            ("report", Set_vectors.string (c.report :> string));
            ("report-number", Set_vectors.integer c.report_number);
            ("status", Set_vectors.string (Status.to_string c.status));
          ])
      s.results
  in
  Set_vectors.object_
    [
      ("files", Json.array files);
      ("narrowing", Json.array narrowing);
      ("outcome", Set_vectors.string (Outcomes.outcome_to_string s.outcome));
      ("results", Json.array results);
    ]

let junit_vectors = Set_vectors.read "junit"

(* @verifies junit#{recognition-vector@r1, recognize-junit-reports@r1, runner-data@r1}
   Each vector supplies a candidate runner-data map and a report byte sequence;
   the test validates the runner data with Runner_data.of_json and runs
   Report_reader.recognize, asserting every expected recognition result and
   every invalid runner-data rejection. *)
let recognitions_group =
  Set_vectors.group junit_vectors ~name:"recognitions"
    ~form:"#recognition-vector@r1" (fun vector ->
      let runner_json = Set_vectors.member "runner" vector.input in
      let report_bytes =
        decode_report_bytes (Set_vectors.member "report" vector.input)
      in
      match Runner_data.of_json runner_json with
      | Error (Runner_data.Invalid { detail; _ }) ->
          Alcotest.(check bool) "invalid detail is non-empty" true (detail <> "");
          { Set_vectors.result = None; values = Set_vectors.object_ [] }
      | Error (Runner_data.Limit lim) ->
          Alcotest.failf "unexpected compile limit on vector: %s"
            (Limit.to_string lim)
      | Ok runner ->
          let res =
            match Report_reader.recognize runner report_bytes with
            | Report_reader.Recognized -> "recognized"
            | Report_reader.Not_recognized -> "not recognized"
          in
          { Set_vectors.result = Some res; values = Set_vectors.object_ [] })

(* @verifies junit#{reading-vector@r1, read-report-file@r1, runner-data@r1}
   Each vector supplies a candidate runner-data map, a report byte sequence,
   and test entries; the test validates runner data, compiles entries with
   Report_reader.entries, reads the report with Report_reader.read, and asserts
   every expected reading result, test result list, and sorted link list. *)
let readings_group =
  Set_vectors.group junit_vectors ~name:"readings" ~form:"#reading-vector@r1"
    (fun vector ->
      let runner_json = Set_vectors.member "runner" vector.input in
      let report_bytes =
        decode_report_bytes (Set_vectors.member "report" vector.input)
      in
      let tests =
        List.map parse_test_entry
          (Set_vectors.elements (Set_vectors.member "tests" vector.input))
      in
      match Runner_data.of_json runner_json with
      | Error (Runner_data.Invalid { detail; _ }) ->
          Alcotest.(check bool) "invalid detail is non-empty" true (detail <> "");
          { Set_vectors.result = None; values = Set_vectors.object_ [] }
      | Error (Runner_data.Limit lim) ->
          Alcotest.failf "unexpected compile limit on reading vector: %s"
            (Limit.to_string lim)
      | Ok runner -> (
          let entries =
            unwrap_ok "Report_reader.entries"
              (Report_reader.entries runner tests)
          in
          match
            unwrap_ok "Report_reader.read"
              (Report_reader.read entries report_bytes)
          with
          | Report_reader.Unreadable ->
              {
                Set_vectors.result = Some "unreadable";
                values = Set_vectors.object_ [];
              }
          | Report_reader.Bound { results; links } ->
              let links_json =
                List.map
                  (fun (n, id) ->
                    Json.array [ Set_vectors.integer n; Set_vectors.text id ])
                  links
              in
              {
                Set_vectors.result = Some "bound";
                values =
                  Set_vectors.object_
                    [
                      ("links", Json.array links_json);
                      ( "results",
                        Json.array (List.map encode_test_result results) );
                    ];
              }))

(* @verifies junit#{outcome-vector@r1, give-test-outcomes@r1}
   Each vector supplies a tree's tests, imports with report readings and
   optional narrowings, and a target test index; the test evaluates
   Outcomes.evaluate and asserts every expected tree outcome, ambiguous-result
   flag, outcome source list, and invalid-narrowing rejection. *)
let outcomes_group =
  Set_vectors.group junit_vectors ~name:"outcomes" ~form:"#outcome-vector@r1"
    (fun vector ->
      let tests =
        Array.of_list
          (List.map
             (fun t ->
               let p =
                 unwrap_ok "outcome test path"
                   (Path.of_text
                      (Set_vectors.to_text (Set_vectors.member "path" t)))
               in
               let name = Set_vectors.member "name" t in
               let suite =
                 match Set_vectors.member "suite" t with
                 | Json.Boolean b -> b
                 | _ -> Alcotest.fail "suite is not a boolean"
               in
               let enclosing =
                 List.map Set_vectors.to_int
                   (Set_vectors.elements (Set_vectors.member "suites" t))
               in
               { Outcomes.path = p; name; suite; enclosing })
             (Set_vectors.elements (Set_vectors.member "tests" vector.input)))
      in
      let parse_report_result r =
        let name = Set_vectors.to_text (Set_vectors.member "name" r) in
        let status_s =
          Text.encode (Set_vectors.to_text (Set_vectors.member "status" r))
        in
        let status =
          unwrap_some ("status " ^ status_s) (Status.of_string status_s)
        in
        let file =
          Option.map Set_vectors.to_text (Set_vectors.member_opt "file" r)
        in
        let links =
          List.map Set_vectors.to_int
            (Set_vectors.elements (Set_vectors.member "links" r))
        in
        { Outcomes.name; status; file; links }
      in
      let parse_report f =
        let hash_s =
          Text.encode (Set_vectors.to_text (Set_vectors.member "hash" f))
        in
        let hash = hash_of hash_s in
        let reading_s =
          Text.encode (Set_vectors.to_text (Set_vectors.member "reading" f))
        in
        let reading =
          match reading_s with
          | "unreadable" -> Outcomes.Unreadable
          | "bound" ->
              let results =
                List.map parse_report_result
                  (Set_vectors.elements (Set_vectors.member "results" f))
              in
              Outcomes.Bound results
          | other -> Alcotest.failf "unexpected reading: %s" other
        in
        { Outcomes.hash; reading }
      in
      let parse_triple t =
        match List.map Set_vectors.to_int (Set_vectors.elements t) with
        | [ report; result; test ] -> { Outcomes.report; result; test }
        | _ -> Alcotest.fail "narrowing triple does not have 3 elements"
      in
      let imports =
        List.map
          (fun imp ->
            let reports =
              List.map parse_report
                (Set_vectors.elements (Set_vectors.member "files" imp))
            in
            let narrowing =
              match Set_vectors.member_opt "narrowing" imp with
              | None -> []
              | Some arr -> List.map parse_triple (Set_vectors.elements arr)
            in
            { Outcomes.reports; narrowing })
          (Set_vectors.elements (Set_vectors.member "imports" vector.input))
      in
      let target =
        Set_vectors.to_int (Set_vectors.member "test" vector.input)
      in
      match Outcomes.evaluate tests imports with
      | Error (Outcomes.Invalid_narrowing _) ->
          { Set_vectors.result = None; values = Set_vectors.object_ [] }
      | Ok eval ->
          Alcotest.(check bool)
            "has_evidence matches non-empty imports" (imports <> [])
            (Outcomes.has_evidence eval);
          let out = Outcomes.outcome eval target in
          let amb = Outcomes.ambiguous eval target in
          let srcs = Outcomes.sources eval target in
          {
            Set_vectors.result = Some (Outcomes.outcome_to_string out);
            values =
              Set_vectors.object_
                [
                  ("ambiguous", Json.boolean amb);
                  ("sources", Json.array (List.map encode_outcome_source srcs));
                ];
          })

(* @verifies junit#{finding-vector@r1, give-evidence-findings@r1}
   Each vector supplies an evidence flag, test outcomes, and verifies edges;
   the test calls Evidence_findings.compute and asserts every emitted never-ran
   and failed finding class, subject, ordering, and finding-part invariant. *)
let findings_group =
  Set_vectors.group junit_vectors ~name:"findings" ~form:"#finding-vector@r1"
    (fun vector ->
      let has_evidence =
        match Set_vectors.member "evidence" vector.input with
        | Json.Boolean b -> b
        | _ -> Alcotest.fail "evidence is not a boolean"
      in
      let outcomes =
        Array.of_list
          (List.map
             (fun t ->
               match Set_vectors.member_opt "outcome" t with
               | None -> None
               | Some v -> (
                   match Text.encode (Set_vectors.to_text v) with
                   | "passed" -> Some Outcomes.Passed
                   | "failed" -> Some Outcomes.Failed
                   | "not run" -> Some Outcomes.Not_run
                   | other -> Alcotest.failf "unexpected outcome: %s" other))
             (Set_vectors.elements (Set_vectors.member "tests" vector.input)))
      in
      let edges =
        List.map
          (fun e ->
            let source = Set_vectors.to_int (Set_vectors.member "source" e) in
            let subject =
              unwrap_ok "edge subject"
                (Subject.of_text
                   (Set_vectors.to_text (Set_vectors.member "subject" e)))
            in
            let cited_obj = Set_vectors.member "cited" e in
            let cited =
              match
                Text.encode
                  (Set_vectors.to_text (Set_vectors.member "kind" cited_obj))
              with
              | "requirement" -> Evidence_findings.Requirement
              | "schema" -> Evidence_findings.Schema
              | "other" -> Evidence_findings.Other_kind
              | "none" -> Evidence_findings.No_item
              | other -> Alcotest.failf "unexpected cited kind: %s" other
            in
            { Evidence_findings.source; subject; cited; location = None })
          (Set_vectors.elements (Set_vectors.member "edges" vector.input))
      in
      let head = slot "head" in
      let findings =
        Evidence_findings.compute ~tree:head ~has_evidence ~outcomes ~edges
          ~ambiguous:[]
      in
      let encoded =
        List.map
          (fun f ->
            check_finding_invariants ~tree:head f;
            Alcotest.(check bool)
              "finding has no location when edge has none" true
              (Finding_parts.location f = None);
            Json.array
              [
                Set_vectors.string (finding_class_str f);
                Set_vectors.string (finding_subject_str f);
              ])
          findings
      in
      {
        Set_vectors.result = None;
        values = Set_vectors.object_ [ ("findings", Json.array encoded) ];
      })

let junit_vector_groups =
  [ recognitions_group; readings_group; outcomes_group; findings_group ]

let test_limit_and_status_unit () =
  let limits =
    [ Limit.Pattern_compile; Limit.Pattern_test; Limit.Number_size ]
  in
  let limit_names = List.map Limit.to_string limits in
  List.iter
    (fun s -> Alcotest.(check bool) "limit name is non-empty" true (s <> ""))
    limit_names;
  Alcotest.(check int)
    "all three limit names are distinct" 3
    (List.length (List.sort_uniq String.compare limit_names));
  Alcotest.(check string)
    "number size name" "number size"
    (Limit.to_string Limit.Number_size);
  let statuses =
    [
      (Status.Pass, "pass");
      (Status.Fail, "fail");
      (Status.Error, "error");
      (Status.Skip, "skip");
    ]
  in
  List.iter
    (fun (st, word) ->
      Alcotest.(check string) ("to_string " ^ word) word (Status.to_string st);
      Alcotest.(check bool)
        ("of_string " ^ word) true
        (Status.of_string word = Some st))
    statuses;
  List.iter
    (fun bad ->
      Alcotest.(check bool)
        ("of_string rejects " ^ bad)
        true
        (Status.of_string bad = None))
    [ ""; "PASS"; "passed"; "failed"; "skipped"; "pass "; " pass"; "ok" ]

(* @verifies junit#{runner-data@r1, end-report-readings@r1}
   The test checks every default value, every one of the sixteen keys, every
   invalid key/type/constraint rejection, and the nesting-depth compilation
   limit in Runner_data.of_json. *)
let test_runner_data_unit () =
  let minimal =
    unwrap_ok "minimal runner data"
      (Runner_data.of_json (jobj [ ("path", jarr [ jstr "name" ]) ]))
  in
  Alcotest.(check bool)
    "default path" true
    (minimal.path = [ Runner_data.Case_attribute "name" ]);
  Alcotest.(check bool)
    "default anchor" true
    (minimal.anchor = Runner_data.Whole);
  Alcotest.(check bool)
    "default prefix" true
    (minimal.prefix = Runner_data.No_prefix);
  Alcotest.(check bool)
    "default prefix_separator" true
    (minimal.prefix_separator = None);
  Alcotest.(check bool)
    "default suite_separator" true
    (minimal.suite_separator = None);
  Alcotest.(check bool)
    "default test_separator" true
    (minimal.test_separator = None);
  Alcotest.(check bool) "default lead" true (minimal.lead = []);
  Alcotest.(check bool)
    "default suite_suffixes" true
    (minimal.suite_suffixes = []);
  Alcotest.(check bool) "default name_suffixes" true (minimal.name_suffixes = []);
  Alcotest.(check bool) "default placeholders" true (minimal.placeholders = []);
  Alcotest.(check bool) "default rewrite" true (minimal.rewrite = []);
  Alcotest.(check bool) "default file" true (minimal.file = []);
  Alcotest.(check bool) "default line" true (minimal.line = None);
  Alcotest.(check int) "default line_base" 1 minimal.line_base;
  Alcotest.(check bool) "default not_run" true (minimal.not_run = []);
  Alcotest.(check bool) "default recognize" true (minimal.recognize = []);
  let full_json =
    jobj
      [
        ("path", jarr [ jstr "suites"; jstr "classname"; jstr "name" ]);
        ("anchor", jstr "tail");
        ("prefix", jstr "directories");
        ("prefix-separator", jstr ".");
        ("suite-separator", jstr " > ");
        ("test-separator", jstr "::");
        ("lead", jarr [ jstr "test: " ]);
        ("suite-suffixes", jarr [ jstr "[*]" ]);
        ("name-suffixes", jarr [ jstr " (*)" ]);
        ("placeholders", jarr [ jstr "%[sd]" ]);
        ("rewrite", jarr [ jarr [ jstr "'"; jstr "&apos;" ] ]);
        ( "file",
          jarr [ jstr "file"; jstr "suite:filepath"; jstr "document:file" ] );
        ("line", jstr "lineno");
        ("line-base", jint 0);
        ("not-run", jarr [ jstr "status=disabled"; jstr "k=a=b" ]);
        ("recognize", jarr [ jstr "testsuite"; jstr "testsuites@name=vitest=1" ]);
      ]
  in
  let full = unwrap_ok "full runner data" (Runner_data.of_json full_json) in
  Alcotest.(check bool)
    "full path" true
    (full.path
    = [
        Runner_data.Suites;
        Runner_data.Case_attribute "classname";
        Runner_data.Case_attribute "name";
      ]);
  Alcotest.(check bool) "full anchor" true (full.anchor = Runner_data.Tail);
  Alcotest.(check bool)
    "full prefix" true
    (full.prefix = Runner_data.Directory_prefix);
  Alcotest.(check (option string))
    "full prefix_separator" (Some ".")
    (Option.map Text.encode full.prefix_separator);
  Alcotest.(check (option string))
    "full suite_separator" (Some " > ")
    (Option.map Text.encode full.suite_separator);
  Alcotest.(check (option string))
    "full test_separator" (Some "::")
    (Option.map Text.encode full.test_separator);
  Alcotest.(check (list string))
    "full lead" [ "test: " ]
    (List.map Text.encode full.lead);
  Alcotest.(check (list string))
    "full suite_suffixes" [ "[*]" ]
    (List.map Text.encode full.suite_suffixes);
  Alcotest.(check (list string))
    "full name_suffixes" [ " (*)" ]
    (List.map Text.encode full.name_suffixes);
  Alcotest.(check int)
    "full placeholders count" 1
    (List.length full.placeholders);
  Alcotest.(check (list (pair string string)))
    "full rewrite"
    [ ("'", "&apos;") ]
    (List.map (fun (a, b) -> (Text.encode a, Text.encode b)) full.rewrite);
  Alcotest.(check bool)
    "full file" true
    (full.file
    = [
        Runner_data.Case_file "file";
        Runner_data.Suite_file "filepath";
        Runner_data.Document_file "file";
      ]);
  Alcotest.(check (option string)) "full line" (Some "lineno") full.line;
  Alcotest.(check int) "full line_base" 0 full.line_base;
  Alcotest.(check (list (pair string string)))
    "full not_run"
    [ ("status", "disabled"); ("k", "a=b") ]
    full.not_run;
  Alcotest.(check bool)
    "full recognize" true
    (full.recognize
    = [
        Runner_data.Root_name "testsuite";
        Runner_data.Root_attribute
          { element = "testsuites"; attribute = "name"; value = "vitest=1" };
      ]);
  let path_prefix =
    unwrap_ok "path prefix"
      (Runner_data.of_json
         (jobj [ ("path", jarr [ jstr "name" ]); ("prefix", jstr "path") ]))
  in
  Alcotest.(check bool)
    "prefix path" true
    (path_prefix.prefix = Runner_data.Path_prefix);
  let assert_invalid msg expected_key json =
    match Runner_data.of_json json with
    | Error (Runner_data.Invalid { key; detail }) ->
        Alcotest.(check (option string)) (msg ^ " key") expected_key key;
        Alcotest.(check bool) (msg ^ " detail non-empty") true (detail <> "")
    | Error (Runner_data.Limit _) ->
        Alcotest.failf "expected Invalid, got Limit: %s" msg
    | Ok _ -> Alcotest.failf "expected Invalid, got Ok: %s" msg
  in
  assert_invalid "string root" None (jstr "not an object");
  assert_invalid "int root" None (jint 42);
  assert_invalid "bool root" None (jbool true);
  assert_invalid "array root" None (jarr []);
  assert_invalid "empty object missing path" (Some "path") (jobj []);
  assert_invalid "unknown key" (Some "unknown")
    (jobj [ ("path", jarr [ jstr "name" ]); ("unknown", jint 1) ]);
  assert_invalid "path non-array" (Some "path") (jobj [ ("path", jstr "name") ]);
  assert_invalid "path empty" (Some "path") (jobj [ ("path", jarr []) ]);
  assert_invalid "path non-string elem" (Some "path")
    (jobj [ ("path", jarr [ jstr "name"; jint 2 ]) ]);
  assert_invalid "anchor non-string" (Some "anchor")
    (jobj [ ("path", jarr [ jstr "name" ]); ("anchor", jint 0) ]);
  assert_invalid "anchor bad value" (Some "anchor")
    (jobj [ ("path", jarr [ jstr "name" ]); ("anchor", jstr "WHOLE") ]);
  assert_invalid "prefix non-string" (Some "prefix")
    (jobj [ ("path", jarr [ jstr "name" ]); ("prefix", jbool false) ]);
  assert_invalid "prefix bad value" (Some "prefix")
    (jobj [ ("path", jarr [ jstr "name" ]); ("prefix", jstr "file") ]);
  List.iter
    (fun k ->
      assert_invalid (k ^ " non-string") (Some k)
        (jobj [ ("path", jarr [ jstr "name" ]); (k, jint 1) ]))
    [ "prefix-separator"; "suite-separator"; "test-separator"; "line" ];
  List.iter
    (fun k ->
      assert_invalid (k ^ " non-array") (Some k)
        (jobj [ ("path", jarr [ jstr "name" ]); (k, jstr "x") ]);
      assert_invalid (k ^ " non-string elem") (Some k)
        (jobj [ ("path", jarr [ jstr "name" ]); (k, jarr [ jbool true ]) ]))
    [
      "lead";
      "suite-suffixes";
      "name-suffixes";
      "file";
      "placeholders";
      "not-run";
      "recognize";
    ];
  assert_invalid "line-base non-int" (Some "line-base")
    (jobj [ ("path", jarr [ jstr "name" ]); ("line-base", jstr "1") ]);
  assert_invalid "line-base negative" (Some "line-base")
    (jobj [ ("path", jarr [ jstr "name" ]); ("line-base", jint (-1)) ]);
  assert_invalid "line-base 2" (Some "line-base")
    (jobj [ ("path", jarr [ jstr "name" ]); ("line-base", jint 2) ]);
  assert_invalid "rewrite non-array" (Some "rewrite")
    (jobj [ ("path", jarr [ jstr "name" ]); ("rewrite", jobj []) ]);
  assert_invalid "rewrite elem non-array" (Some "rewrite")
    (jobj [ ("path", jarr [ jstr "name" ]); ("rewrite", jarr [ jstr "ab" ]) ]);
  assert_invalid "rewrite empty pair" (Some "rewrite")
    (jobj [ ("path", jarr [ jstr "name" ]); ("rewrite", jarr [ jarr [] ]) ]);
  assert_invalid "rewrite 1-elem" (Some "rewrite")
    (jobj
       [
         ("path", jarr [ jstr "name" ]); ("rewrite", jarr [ jarr [ jstr "a" ] ]);
       ]);
  assert_invalid "rewrite 3-elem" (Some "rewrite")
    (jobj
       [
         ("path", jarr [ jstr "name" ]);
         ("rewrite", jarr [ jarr [ jstr "a"; jstr "b"; jstr "c" ] ]);
       ]);
  assert_invalid "rewrite non-string fst" (Some "rewrite")
    (jobj
       [
         ("path", jarr [ jstr "name" ]);
         ("rewrite", jarr [ jarr [ jint 1; jstr "b" ] ]);
       ]);
  assert_invalid "rewrite non-string snd" (Some "rewrite")
    (jobj
       [
         ("path", jarr [ jstr "name" ]);
         ("rewrite", jarr [ jarr [ jstr "a"; jbool true ] ]);
       ]);
  assert_invalid "not-run missing =" (Some "not-run")
    (jobj
       [ ("path", jarr [ jstr "name" ]); ("not-run", jarr [ jstr "status" ]) ]);
  assert_invalid "recognize @ without =" (Some "recognize")
    (jobj
       [ ("path", jarr [ jstr "name" ]); ("recognize", jarr [ jstr "a=@b" ]) ]);
  assert_invalid "placeholders invalid regex" (Some "placeholders")
    (jobj
       [
         ("path", jarr [ jstr "name" ]);
         ("placeholders", jarr [ jstr "(unclosed" ]);
       ]);
  let nested n = String.make n '(' ^ "a" ^ String.make n ')' in
  ignore
    (unwrap_ok "101 nested groups (depth 100) in placeholder compiles"
       (Runner_data.of_json
          (jobj
             [
               ("path", jarr [ jstr "name" ]);
               ("placeholders", jarr [ jstr (nested 101) ]);
             ])));
  match
    Runner_data.of_json
      (jobj
         [
           ("path", jarr [ jstr "name" ]);
           ("placeholders", jarr [ jstr (nested 102) ]);
         ])
  with
  | Error (Runner_data.Limit Limit.Pattern_compile) -> ()
  | Error (Runner_data.Limit lim) ->
      Alcotest.failf "expected Pattern_compile, got %s" (Limit.to_string lim)
  | Error (Runner_data.Invalid { detail; _ }) ->
      Alcotest.failf "expected Limit Pattern_compile, got Invalid: %s" detail
  | Ok _ -> Alcotest.fail "expected Limit Pattern_compile for 102 nested groups"

let gen_json_shallow =
  Gen.oneof
    [
      Gen.map jstr
        (Gen.oneof_list
           [ ""; "name"; "whole"; "tail"; "none"; "path"; "a=b"; "a@b"; "(" ]);
      Gen.map jint (Gen.int_range (-3) 5);
      Gen.map jbool Gen.bool;
      Gen.map jarr
        (Gen.list_size (Gen.int_range 0 3)
           (Gen.oneof
              [
                Gen.map jstr
                  (Gen.oneof_list
                     [ "name"; "suites"; "a=b"; "a@b=c"; "a@b"; "[" ]);
                Gen.map jint (Gen.int_range 0 2);
              ]));
    ]

let gen_candidate_runner_json =
  let keys =
    [
      "path";
      "anchor";
      "prefix";
      "prefix-separator";
      "suite-separator";
      "test-separator";
      "lead";
      "suite-suffixes";
      "name-suffixes";
      "placeholders";
      "rewrite";
      "file";
      "line";
      "line-base";
      "not-run";
      "recognize";
      "extra";
    ]
  in
  Gen.oneof
    [
      gen_json_shallow;
      Gen.map
        (fun pairs ->
          let dedup =
            List.sort_uniq (fun (a, _) (b, _) -> String.compare a b) pairs
          in
          jobj dedup)
        (Gen.list_size (Gen.int_range 0 5)
           (Gen.pair (Gen.oneof_list keys) gen_json_shallow));
    ]

let prop_runner_data_never_raises =
  property ~count:200 ~name:"Runner_data.of_json is total on arbitrary JSON"
    ~print:Json.canonical_byte_sequence gen_candidate_runner_json (fun v ->
      match Runner_data.of_json v with
      | Ok _ | Error (Runner_data.Invalid _ | Runner_data.Limit _) -> true)

(* @verifies junit#runner-profiles@r1
   The test checks Runner_profiles.of_json, Runner_profiles.find, and
   Runner_profiles.names for empty and multi-profile tables, segment
   validation, invalid runner data, compile limits, and first-fault key order. *)
let test_runner_profiles_unit () =
  let empty = unwrap_ok "empty profiles" (Runner_profiles.of_json (jobj [])) in
  Alcotest.(check (list string)) "empty names" [] (Runner_profiles.names empty);
  Alcotest.(check bool)
    "find absent" true
    (Runner_profiles.find empty "vitest" = None);
  let valid_json =
    jobj
      [
        ("vitest", jobj [ ("path", jarr [ jstr "name" ]) ]);
        ( "Py_Test.1",
          jobj
            [
              ("path", jarr [ jstr "classname"; jstr "name" ]);
              ("line-base", jint 0);
            ] );
        ("go-test", jobj [ ("path", jarr [ jstr "suites"; jstr "name" ]) ]);
      ]
  in
  let profiles =
    unwrap_ok "valid profiles" (Runner_profiles.of_json valid_json)
  in
  Alcotest.(check (list string))
    "names in code point order"
    [ "Py_Test.1"; "go-test"; "vitest" ]
    (Runner_profiles.names profiles);
  Alcotest.(check bool)
    "find vitest" true
    (Option.is_some (Runner_profiles.find profiles "vitest"));
  Alcotest.(check int)
    "find Py_Test.1 line_base" 0
    (unwrap_some "Py_Test.1" (Runner_profiles.find profiles "Py_Test.1"))
      .line_base;
  Alcotest.(check bool)
    "find missing" true
    (Runner_profiles.find profiles "pytest" = None);
  Alcotest.(check bool)
    "non-object gives Not_a_table" true
    (Runner_profiles.of_json (jarr []) = Error Runner_profiles.Not_a_table);
  List.iter
    (fun bad_name ->
      match
        Runner_profiles.of_json
          (jobj [ (bad_name, jobj [ ("path", jarr [ jstr "name" ]) ]) ])
      with
      | Error (Runner_profiles.Bad_name got) ->
          Alcotest.(check string) ("bad segment " ^ bad_name) bad_name got
      | _ -> Alcotest.failf "expected Bad_name for %S" bad_name)
    [ ""; "-a"; "a-"; "a--b"; "a/b"; "a b"; "a_.b"; ".a"; "a."; "caf\xc3\xa9" ];
  (match
     Runner_profiles.of_json
       (jobj
          [
            ("a-good", jobj [ ("path", jarr [ jstr "name" ]) ]);
            ("b-bad", jobj [ ("anchor", jstr "tail") ]);
            ("c-also-bad", jobj [ ("path", jarr []) ]);
          ])
   with
  | Error
      (Runner_profiles.Bad_profile { profile; error = Runner_data.Invalid _ })
    ->
      Alcotest.(check string) "first fault in key order" "b-bad" profile
  | _ -> Alcotest.fail "expected Bad_profile for b-bad");
  match
    Runner_profiles.of_json
      (jobj
         [
           ( "a-deep",
             jobj
               [
                 ("path", jarr [ jstr "name" ]);
                 ( "placeholders",
                   jarr
                     [ jstr (String.make 102 '(' ^ "x" ^ String.make 102 ')') ]
                 );
               ] );
         ])
  with
  | Error
      (Runner_profiles.Bad_profile
         { profile; error = Runner_data.Limit Limit.Pattern_compile }) ->
      Alcotest.(check string) "compile limit profile" "a-deep" profile
  | _ -> Alcotest.fail "expected Bad_profile with Pattern_compile"

let prop_runner_profiles_round_trip =
  let seg_gen =
    Gen.oneof_list [ "vitest"; "pytest"; "Go-Test"; "r1"; "a.b"; "x_y"; "Z9" ]
  in
  let gen = Gen.list_size (Gen.int_range 0 6) seg_gen in
  property ~count:150
    ~name:"Runner_profiles preserves names in code point order"
    ~print:(fun xs -> String.concat "," xs)
    gen
    (fun raw_names ->
      let uniq = List.sort_uniq String.compare raw_names in
      let json =
        jobj
          (List.map
             (fun n -> (n, jobj [ ("path", jarr [ jstr "name" ]) ]))
             uniq)
      in
      match Runner_profiles.of_json json with
      | Error _ -> false
      | Ok p ->
          Runner_profiles.names p = uniq
          && List.for_all
               (fun n -> Option.is_some (Runner_profiles.find p n))
               uniq)

let test_report_path_unit () =
  let check_parts raw expected =
    Alcotest.(check (list string))
      ("parts " ^ raw) expected
      (List.map Text.encode (Report_path.parts (text raw)))
  in
  check_parts "" [];
  check_parts "/" [];
  check_parts "///" [];
  check_parts "\\" [];
  check_parts "." [];
  check_parts "././." [];
  check_parts ".." [];
  check_parts "../..\\.." [];
  check_parts "a/b/c" [ "a"; "b"; "c" ];
  check_parts "a\\b\\c" [ "a"; "b"; "c" ];
  check_parts "/home/ci/work/src/a.ts" [ "home"; "ci"; "work"; "src"; "a.ts" ];
  check_parts "../../src/./a/../b.ts" [ "src"; "a"; ".."; "b.ts" ];
  check_parts "a/./b//c/" [ "a"; "b"; "c" ];
  let check_match raw p expected =
    Alcotest.(check (option int))
      (raw ^ " vs " ^ p)
      expected
      (Report_path.match_length (text raw) (path p))
  in
  check_match "" "src/a.ts" None;
  check_match "/" "src/a.ts" None;
  check_match "../.." "src/a.ts" None;
  check_match "src/a.ts" "src/a.ts" (Some 2);
  check_match "a.ts" "src/a.ts" (Some 1);
  check_match "/ci/work/src/a.ts" "src/a.ts" (Some 2);
  check_match "..\\src\\.\\a.ts" "src/a.ts" (Some 2);
  check_match "lib/a.ts" "src/a.ts" None;
  check_match "src/../a.ts" "src/a.ts" None;
  check_match "../a.ts" "src/a.ts" (Some 1)

let prop_report_path =
  let seg_gen =
    Gen.oneof_list [ "src"; "lib"; "tests"; "a.ts"; "b.py"; "."; ".."; "" ]
  in
  let sep_gen = Gen.oneof_list [ "/"; "\\" ] in
  let raw_gen =
    Gen.map2
      (fun segs seps ->
        let buf = Buffer.create 32 in
        List.iteri
          (fun i s ->
            if i > 0 then
              Buffer.add_string buf
                (List.nth seps ((i - 1) mod List.length seps));
            Buffer.add_string buf s)
          segs;
        Buffer.contents buf)
      (Gen.list_size (Gen.int_range 1 6) seg_gen)
      (Gen.list_size (Gen.int_range 1 6) sep_gen)
  in
  let valid_path_gen =
    Gen.map
      (fun segs -> path (String.concat "/" segs))
      (Gen.list_size (Gen.int_range 1 4)
         (Gen.oneof_list [ "src"; "lib"; "tests"; "a.ts"; "b.py" ]))
  in
  property ~count:250 ~name:"Report_path parts and match_length invariants"
    ~print:(fun (r, p) -> r ^ " | " ^ Text.encode (Path.to_text p))
    (Gen.pair raw_gen valid_path_gen)
    (fun (raw, p) ->
      let t = text raw in
      let ps = List.map Text.encode (Report_path.parts t) in
      let no_empty_or_dot = List.for_all (fun s -> s <> "" && s <> ".") ps in
      let no_leading_dotdot = match ps with ".." :: _ -> false | _ -> true in
      let slash_raw = String.map (function '\\' -> '/' | c -> c) raw in
      let slash_same =
        List.map Text.encode (Report_path.parts (text slash_raw)) = ps
        && Report_path.match_length (text slash_raw) p
           = Report_path.match_length t p
      in
      let self_match =
        Report_path.match_length (Path.to_text p) p
        = Some (List.length (Path.segments p))
      in
      let p_segs = List.map Text.encode (Path.segments p) in
      let suffix_ok =
        match Report_path.match_length t p with
        | None ->
            ps = []
            ||
            let k = min (List.length ps) (List.length p_segs) in
            let tail xs n =
              let len = List.length xs in
              List.filteri (fun i _ -> i >= len - n) xs
            in
            tail ps k <> tail p_segs k
        | Some k ->
            k >= 1
            && k = min (List.length ps) (List.length p_segs)
            &&
            let tail xs n =
              let len = List.length xs in
              List.filteri (fun i _ -> i >= len - n) xs
            in
            tail ps k = tail p_segs k
      in
      no_empty_or_dot && no_leading_dotdot && slash_same && self_match
      && suffix_ok)

(* @verifies junit#{read-report-file@r1, end-report-readings@r1}
   The test exercises Name_pattern.make and Name_pattern.matches across
   rewrites, placeholders, Unicode boundaries, prefix modes, whole and tail
   anchoring, separators and part breaks, affix slots with wildcards, empty
   name-path preconditions, and Pattern_test step limits. *)
let test_name_pattern_unit () =
  let runner pairs =
    unwrap_ok "runner"
      (Runner_data.of_json (jobj (("path", jarr [ jstr "name" ]) :: pairs)))
  in
  let entry ?(suite = false) p names =
    {
      Test_entry.id = text (p ^ "#1");
      path = path p;
      suite;
      names =
        List.map
          (List.map (function
            | `T s -> Test_entry.Text_piece (text s)
            | `P s -> Test_entry.Placeholder_piece (text s)))
          names;
    }
  in
  assert_invalid_arg "empty name path" (fun () ->
      ignore (Name_pattern.make (runner []) (entry "a.ts" [])));
  let r_rewrite =
    runner
      [
        ( "rewrite",
          jarr
            [
              jarr [ jstr ""; jstr "ignored" ];
              jarr [ jstr "aa"; jstr "X" ];
              jarr [ jstr "Xa"; jstr "Y" ];
            ] );
      ]
  in
  let pat_rw =
    unwrap_ok "rewrite pattern"
      (Name_pattern.make r_rewrite (entry "a.ts" [ [ `T "aaa"; `P "aa" ] ]))
  in
  Alcotest.(check bool)
    "chained non-overlapping rewrite skips placeholder piece" true
    (Name_pattern.matches pat_rw [ text "Yanything" ]);
  Alcotest.(check bool)
    "rewrite replaced aaa with Y" false
    (Name_pattern.matches pat_rw [ text "aaanything" ]);
  let r_prefix_to_own =
    runner
      [
        ("prefix", jstr "path");
        ("prefix-separator", jstr ".");
        ("suite-separator", jstr "/");
        ("test-separator", jstr "::");
      ]
  in
  let pat_own =
    unwrap_ok "prefix to own uses test-separator"
      (Name_pattern.make r_prefix_to_own (entry "a/b.py" [ [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "prefix -> own uses test-separator" true
    (Name_pattern.matches pat_own [ text "a.b::t" ]);
  Alcotest.(check bool)
    "prefix -> own does not use prefix-separator" false
    (Name_pattern.matches pat_own [ text "a.b.t" ]);
  let pat_suite =
    unwrap_ok "prefix -> suite -> suite -> own"
      (Name_pattern.make r_prefix_to_own
         (entry "a/b.py" [ [ `T "s1" ]; [ `T "s2" ]; [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "prefix-sep, suite-sep, test-sep" true
    (Name_pattern.matches pat_suite [ text "a.b.s1/s2::t" ]);
  let r_dir =
    runner
      [
        ("prefix", jstr "directories");
        ("prefix-separator", jstr ".");
        ("test-separator", jstr ":");
      ]
  in
  let pat_root_file =
    unwrap_ok "directories prefix on single-segment path"
      (Name_pattern.make r_dir (entry "only.py" [ [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "single-segment directories prefix is empty" true
    (Name_pattern.matches pat_root_file [ text "t" ]);
  let pat_dir_tail =
    unwrap_ok "directories prefix with tail"
      (Name_pattern.make
         (runner
            [
              ("prefix", jstr "directories");
              ("anchor", jstr "tail");
              ("prefix-separator", jstr ".");
              ("test-separator", jstr "::");
            ])
         (entry "a/b/file.ts" [ [ `T "t" ] ]))
  in
  List.iter
    (fun s ->
      Alcotest.(check bool)
        ("dir tail matches " ^ s) true
        (Name_pattern.matches pat_dir_tail [ text s ]))
    [ "a.b::t"; "b::t"; "t" ];
  let r_path_dot =
    runner [ ("prefix", jstr "path"); ("test-separator", jstr "::") ]
  in
  let pat_nodot =
    unwrap_ok "no-dot filename"
      (Name_pattern.make r_path_dot (entry "Makefile" [ [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "no-dot filename kept whole" true
    (Name_pattern.matches pat_nodot [ text "Makefile::t" ]);
  let pat_dot_multi =
    unwrap_ok ".config.ts"
      (Name_pattern.make r_path_dot (entry ".config.ts" [ [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "leading dot with later dot strips only last dot" true
    (Name_pattern.matches pat_dot_multi [ text ".config::t" ]);
  let pat_dot_only =
    unwrap_ok ".env"
      (Name_pattern.make r_path_dot (entry ".env" [ [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "dot at index 1 kept whole" true
    (Name_pattern.matches pat_dot_only [ text ".env::t" ]);
  let r_expand =
    runner [ ("rewrite", jarr [ jarr [ jstr "a"; jstr "aa" ] ]) ]
  in
  let pat_expand =
    unwrap_ok "expanding rewrite does not re-scan replacement"
      (Name_pattern.make r_expand (entry "a.ts" [ [ `T "ab" ] ]))
  in
  Alcotest.(check bool)
    "rewrite a->aa on ab gives aab" true
    (Name_pattern.matches pat_expand [ text "aab" ]);
  let r_multi_ph = runner [ ("placeholders", jarr [ jstr "a"; jstr "ab" ]) ] in
  let pat_multi_ph =
    unwrap_ok "second placeholder wins when longer"
      (Name_pattern.make r_multi_ph (entry "a.ts" [ [ `T "xabY" ] ]))
  in
  Alcotest.(check bool)
    "longer second placeholder consumes ab" true
    (Name_pattern.matches pat_multi_ph [ text "xQY" ]);
  let pat_emoji_ph =
    unwrap_ok "non-BMP character boundary placeholder"
      (Name_pattern.make
         (runner [ ("placeholders", jarr [ jstr "." ]) ])
         (entry "a.ts" [ [ `T "\xf0\x9f\x98\x80" ] ]))
  in
  Alcotest.(check bool)
    "emoji becomes single placeholder" true
    (Name_pattern.matches pat_emoji_ph [ text "anything" ]);
  let r_multi_affix =
    runner
      [
        ("lead", jarr [ jstr "A:"; jstr "B:" ]);
        ("suite-suffixes", jarr [ jstr "!"; jstr "?" ]);
        ("name-suffixes", jarr [ jstr ""; jstr "[*]" ]);
        ("suite-separator", jstr "/");
        ("test-separator", jstr "/");
      ]
  in
  let pat_multi_affix =
    unwrap_ok "multiple nested suite-suffixes and lead choices"
      (Name_pattern.make r_multi_affix
         (entry "a.ts" [ [ `T "s1" ]; [ `T "s2" ]; [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "second lead and both suite suffixes match" true
    (Name_pattern.matches pat_multi_affix [ text "B:s1!/s2?/t[9]" ]);
  Alcotest.(check bool)
    "empty affix choices match" true
    (Name_pattern.matches pat_multi_affix [ text "s1/s2/t" ]);
  let r_breaks =
    runner
      [
        ("prefix", jstr "path");
        ("lead", jarr [ jstr "L-" ]);
        ("suite-suffixes", jarr [ jstr "(*)" ]);
        ("name-suffixes", jarr [ jstr "[*]" ]);
      ]
  in
  let pat_breaks =
    unwrap_ok "part breaks with affixes"
      (Name_pattern.make r_breaks (entry "pkg/f.py" [ [ `T "S" ]; [ `T "T" ] ]))
  in
  Alcotest.(check bool)
    "part breaks with lead, suite-suffix, name-suffix" true
    (Name_pattern.matches pat_breaks
       [ text "L-pkg"; text "f"; text "S(1)"; text "T[2]" ]);
  Alcotest.(check bool)
    "empty affix choices also match" true
    (Name_pattern.matches pat_breaks
       [ text "pkg"; text "f"; text "S"; text "T" ]);
  Alcotest.(check bool)
    "wrong number of parts fails" false
    (Name_pattern.matches pat_breaks [ text "pkg"; text "f"; text "S" ]);
  let r_tail =
    runner
      [
        ("prefix", jstr "path");
        ("anchor", jstr "tail");
        ("prefix-separator", jstr ".");
        ("test-separator", jstr "::");
      ]
  in
  let pat_tail =
    unwrap_ok "tail anchor"
      (Name_pattern.make r_tail (entry "a/b/c.py" [ [ `T "t" ] ]))
  in
  List.iter
    (fun s ->
      Alcotest.(check bool)
        ("tail matches " ^ s) true
        (Name_pattern.matches pat_tail [ text s ]))
    [ "a.b.c::t"; "b.c::t"; "c::t"; "t" ];
  Alcotest.(check bool)
    "tail rejects wrong prefix" false
    (Name_pattern.matches pat_tail [ text "x.c::t" ]);
  let r_multi_star = runner [ ("name-suffixes", jarr [ jstr "[*-*:*]" ]) ] in
  let pat_multi_star =
    unwrap_ok "multi-star affix"
      (Name_pattern.make r_multi_star (entry "a.ts" [ [ `T "t" ] ]))
  in
  Alcotest.(check bool)
    "multi-star matches" true
    (Name_pattern.matches pat_multi_star [ text "t[1-2:3]" ]);
  Alcotest.(check bool)
    "multi-star rejects missing colon" false
    (Name_pattern.matches pat_multi_star [ text "t[1-2]" ]);
  let r_evil = runner [ ("placeholders", jarr [ jstr "(a+)+b" ]) ] in
  let evil_entry = entry "a.ts" [ [ `T (String.make 40 'a' ^ "c") ] ] in
  (match Name_pattern.make r_evil evil_entry with
  | Error Limit.Pattern_test -> ()
  | Error lim ->
      Alcotest.failf "expected Pattern_test, got %s" (Limit.to_string lim)
  | Ok _ ->
      Alcotest.fail "expected Pattern_test limit on catastrophic backtracking");
  let r_linear =
    runner
      [
        ("lead", jarr [ jstr "a*a*a*a*a*a*b" ]);
        ("name-suffixes", jarr [ jstr "*a*a*a*a*a*z" ]);
      ]
  in
  let pat_linear =
    unwrap_ok "linear wildcard pattern"
      (Name_pattern.make r_linear
         (entry "a.ts"
            [
              [
                `T "a";
                `P "1";
                `T "a";
                `P "2";
                `T "a";
                `P "3";
                `T "a";
                `P "4";
                `T "a";
                `P "5";
                `T "x";
              ];
            ]))
  in
  Alcotest.(check bool)
    "adversarial non-matching string finishes quickly" false
    (Name_pattern.matches pat_linear [ text (String.make 200 'a' ^ "y") ])

let prop_name_pattern_literal =
  let name_gen =
    Gen.list_size (Gen.int_range 1 3)
      (Gen.oneof_list [ "alpha"; "beta"; "test_1"; "caf\xc3\xa9"; "" ])
  in
  let runner =
    unwrap_ok "plain runner"
      (Runner_data.of_json (jobj [ ("path", jarr [ jstr "name" ]) ]))
  in
  property ~count:150 ~name:"literal Name_pattern matches exactly its own parts"
    ~print:(fun ns -> String.concat "/" ns)
    name_gen
    (fun ns ->
      let entry =
        {
          Test_entry.id = text "a.ts#1";
          path = path "a.ts";
          suite = false;
          names = List.map (fun s -> [ Test_entry.Text_piece (text s) ]) ns;
        }
      in
      let pat = unwrap_ok "make" (Name_pattern.make runner entry) in
      let parts = List.map text ns in
      Name_pattern.matches pat parts
      && (not (Name_pattern.matches pat (parts @ [ text "extra" ])))
      && not (Name_pattern.matches pat (List.tl parts)))

(* @verifies junit#{recognize-junit-reports@r1, read-report-file@r1, read-only-report-content@r1, end-report-readings@r1}
   The test checks Report_reader.recognize, Report_reader.entries, and
   Report_reader.read for read-only safety against external entities and local
   file paths, numeric boundaries at Sinter_json.max_integer, duration exact
   scaling, suite/document file fallback, path-filtering ties, non-ASCII link
   ordering, and entry preconditions. *)
let test_report_reader_unit () =
  let make_runner pairs =
    unwrap_ok "runner"
      (Runner_data.of_json (jobj (("path", jarr [ jstr "name" ]) :: pairs)))
  in
  let plain = make_runner [] in
  Fixture.with_temporary_folder (fun dir ->
      let secret_path = Filename.concat dir "secret.txt" in
      Out_channel.with_open_bin secret_path (fun oc ->
          Out_channel.output_string oc "SECRET_CONTENT");
      let xxe_report =
        Printf.sprintf
          "<?xml version=\"1.0\"?><!DOCTYPE testsuite [ <!ENTITY xxe SYSTEM \
           \"file://%s\"> ]><testsuite><testcase name=\"&xxe;\"/></testsuite>"
          secret_path
      in
      Alcotest.(check bool)
        "external entity DOCTYPE is not recognized" true
        (Report_reader.recognize plain xxe_report = Report_reader.Not_recognized);
      let entries =
        unwrap_ok "empty entries" (Report_reader.entries plain [])
      in
      Alcotest.(check bool)
        "external entity DOCTYPE is unreadable" true
        (unwrap_ok "read xxe" (Report_reader.read entries xxe_report)
        = Report_reader.Unreadable);
      let net_dtd =
        "<!DOCTYPE testsuite SYSTEM \
         \"http://127.0.0.1:1/evil.dtd\"><testsuite><testcase \
         name=\"a\"/></testsuite>"
      in
      Alcotest.(check bool)
        "network DTD is not recognized" true
        (Report_reader.recognize plain net_dtd = Report_reader.Not_recognized);
      Alcotest.(check bool)
        "network DTD is unreadable" true
        (unwrap_ok "read net dtd" (Report_reader.read entries net_dtd)
        = Report_reader.Unreadable);
      let file_attr_xml =
        Printf.sprintf
          "<testsuite><testcase file=\"%s\" name=\"t\"/></testsuite>"
          secret_path
      in
      let r_file = make_runner [ ("file", jarr [ jstr "file" ]) ] in
      let e_file = unwrap_ok "entries" (Report_reader.entries r_file []) in
      match
        unwrap_ok "read file attr" (Report_reader.read e_file file_attr_xml)
      with
      | Report_reader.Bound { results = [ res ]; _ } ->
          Alcotest.(check (option string))
            "file attribute stays raw text without opening file"
            (Some secret_path)
            (Option.map Text.encode res.file)
      | _ -> Alcotest.fail "expected one bound result");
  let dup_entries =
    [
      {
        Test_entry.id = text "dup#1";
        path = path "a.ts";
        suite = false;
        names = [ [ Test_entry.Text_piece (text "a") ] ];
      };
      {
        Test_entry.id = text "dup#1";
        path = path "b.ts";
        suite = false;
        names = [ [ Test_entry.Text_piece (text "b") ] ];
      };
    ]
  in
  assert_invalid_arg "duplicate entry ids" (fun () ->
      ignore (Report_reader.entries plain dup_entries));
  assert_invalid_arg "entry with empty names" (fun () ->
      ignore
        (Report_reader.entries plain
           [
             {
               Test_entry.id = text "a.ts#1";
               path = path "a.ts";
               suite = false;
               names = [];
             };
           ]));
  let r_line = make_runner [ ("line", jstr "line"); ("line-base", jint 1) ] in
  let e_line = unwrap_ok "line entries" (Report_reader.entries r_line []) in
  let max_str = string_of_int Json.max_integer in
  let over_max_str = string_of_int (Json.max_integer + 1) in
  (match
     unwrap_ok "max line ok"
       (Report_reader.read e_line
          (Printf.sprintf
             "<testsuite><testcase name=\"a\" line=\"%s\" \
              time=\"9007199254740.991\"/></testsuite>"
             max_str))
   with
  | Report_reader.Bound { results = [ res ]; _ } ->
      Alcotest.(check (option int)) "max line" (Some Json.max_integer) res.line;
      Alcotest.(check (option int))
        "max ms" (Some Json.max_integer) res.duration
  | _ -> Alcotest.fail "expected bound result at max_integer");
  Alcotest.(check bool)
    "line exceeding max_integer gives Number_size" true
    (Report_reader.read e_line
       (Printf.sprintf
          "<testsuite><testcase name=\"a\" line=\"%s\"/></testsuite>"
          over_max_str)
    = Error Limit.Number_size);
  let r_line0 = make_runner [ ("line", jstr "line"); ("line-base", jint 0) ] in
  let e_line0 = unwrap_ok "line0 entries" (Report_reader.entries r_line0 []) in
  Alcotest.(check bool)
    "line max_integer with line-base 0 overflows max_integer" true
    (Report_reader.read e_line0
       (Printf.sprintf
          "<testsuite><testcase name=\"a\" line=\"%s\"/></testsuite>" max_str)
    = Error Limit.Number_size);
  Alcotest.(check bool)
    "duration exceeding max_integer gives Number_size" true
    (Report_reader.read e_line
       "<testsuite><testcase name=\"a\" \
        time=\"9007199254740.992\"/></testsuite>"
    = Error Limit.Number_size);
  Alcotest.(check bool)
    "huge integer duration gives Number_size" true
    (Report_reader.read e_line
       "<testsuite><testcase name=\"a\" \
        time=\"99999999999999999999\"/></testsuite>"
    = Error Limit.Number_size);
  (match
     unwrap_ok "duration edge cases"
       (Report_reader.read e_line
          "<testsuite><testcase name=\"a\" time=\"0\"/><testcase name=\"b\" \
           time=\"0.0009\"/><testcase name=\"c\" time=\"1.2\"/><testcase \
           name=\"d\" time=\"1.23\"/><testcase name=\"e\" \
           time=\"1.2349\"/><testcase name=\"f\" time=\"1.\"/><testcase \
           name=\"g\" time=\".5\"/><testcase name=\"h\" \
           time=\"-1\"/></testsuite>")
   with
  | Report_reader.Bound { results; _ } ->
      Alcotest.(check (list (option int)))
        "exact duration conversions"
        [ Some 0; Some 0; Some 1200; Some 1230; Some 1234; None; None; None ]
        (List.map (fun (r : Test_result.t) -> r.duration) results)
  | _ -> Alcotest.fail "expected bound results");
  let r_file_lookup =
    make_runner
      [
        ("file", jarr [ jstr "file"; jstr "suite:file"; jstr "document:file" ]);
      ]
  in
  let e_file_lookup =
    unwrap_ok "file lookup entries" (Report_reader.entries r_file_lookup [])
  in
  (match
     unwrap_ok "suite and document file fallback"
       (Report_reader.read e_file_lookup
          "<testsuites><testsuite name=\"s0\"><testsuite name=\"s0b\" \
           file=\"doc.ts\"/></testsuite><testsuite name=\"s1\" \
           file=\"outer.ts\"><testsuite name=\"s2\" file=\"/\"><testcase \
           name=\"a\" file=\"..\"/></testsuite></testsuite><testsuite \
           name=\"s3\"><testcase name=\"b\"/></testsuite></testsuites>")
   with
  | Report_reader.Bound { results; _ } ->
      Alcotest.(check (list (option string)))
        "innermost suite attribute with empty parts falls back to document:file"
        [ Some "doc.ts"; Some "doc.ts" ]
        (List.map
           (fun (r : Test_result.t) -> Option.map Text.encode r.file)
           results)
  | _ -> Alcotest.fail "expected bound results");
  let r_non_ascii_id = make_runner [] in
  let id_e000 = "\xee\x80\x80" in
  let id_1f600 = "\xf0\x9f\x98\x80" in
  let entries_cp =
    unwrap_ok "code point entries"
      (Report_reader.entries r_non_ascii_id
         [
           {
             Test_entry.id = text id_1f600;
             path = path "b.ts";
             suite = false;
             names = [ [ Test_entry.Text_piece (text "t") ] ];
           };
           {
             Test_entry.id = text id_e000;
             path = path "a.ts";
             suite = false;
             names = [ [ Test_entry.Text_piece (text "t") ] ];
           };
         ])
  in
  (match
     unwrap_ok "code point link ordering"
       (Report_reader.read entries_cp
          "<testsuite><testcase name=\"t\"/></testsuite>")
   with
  | Report_reader.Bound { links; _ } ->
      Alcotest.(check (list (pair int string)))
        "links sorted in code point order (U+E000 before U+1F600)"
        [ (1, id_e000); (1, id_1f600) ]
        (List.map (fun (n, id) -> (n, Text.encode id)) links)
  | _ -> Alcotest.fail "expected bound results");
  let r_multi_rec =
    make_runner
      [ ("recognize", jarr [ jstr "testsuite"; jstr "testsuites@name=a&b" ]) ]
  in
  Alcotest.(check bool)
    "recognize matches second member with XML entity" true
    (Report_reader.recognize r_multi_rec "<testsuites name=\"a&amp;b\"/>"
    = Report_reader.Recognized);
  Alcotest.(check bool)
    "recognize matches first member" true
    (Report_reader.recognize r_multi_rec "<testsuite/>"
    = Report_reader.Recognized);
  Alcotest.(check bool)
    "recognize fails when neither matches" true
    (Report_reader.recognize r_multi_rec "<testsuites name=\"other\"/>"
    = Report_reader.Not_recognized);
  let r_tie = make_runner [ ("file", jarr [ jstr "file" ]) ] in
  let e_tie =
    unwrap_ok "tie entries"
      (Report_reader.entries r_tie
         [
           {
             Test_entry.id = text "d.ts#1";
             path = path "d.ts";
             suite = false;
             names = [ [ Test_entry.Text_piece (text "t") ] ];
           };
           {
             Test_entry.id = text "c/d.ts#1";
             path = path "c/d.ts";
             suite = false;
             names = [ [ Test_entry.Text_piece (text "t") ] ];
           };
         ])
  in
  (match
     unwrap_ok "partial path match keeps all matching candidates"
       (Report_reader.read e_tie
          "<testsuite><testcase file=\"/a/b/c/d.ts\" name=\"t\"/></testsuite>")
   with
  | Report_reader.Bound { links; _ } ->
      Alcotest.(check (list (pair int string)))
        "no full-length match keeps both match length 1 and 2"
        [ (1, "c/d.ts#1"); (1, "d.ts#1") ]
        (List.map (fun (n, id) -> (n, Text.encode id)) links)
  | _ -> Alcotest.fail "expected bound results");
  let utf16be_emoji =
    "\xfe\xff\x00<\x00t\x00e\x00s\x00t\x00s\x00u\x00i\x00t\x00e\x00>\x00<\x00t\x00e\x00s\x00t\x00c\x00a\x00s\x00e\x00 \
     \x00n\x00a\x00m\x00e\x00=\x00\"\xd8\x3d\xde\x00\x00\"\x00/\x00>\x00<\x00/\x00t\x00e\x00s\x00t\x00s\x00u\x00i\x00t\x00e\x00>"
  in
  let entries_emoji =
    unwrap_ok "emoji entries"
      (Report_reader.entries plain
         [
           {
             Test_entry.id = text "e.ts#1";
             path = path "e.ts";
             suite = false;
             names = [ [ Test_entry.Text_piece (text "\xf0\x9f\x98\x80") ] ];
           };
         ])
  in
  (match
     unwrap_ok "read utf16be emoji"
       (Report_reader.read entries_emoji utf16be_emoji)
   with
  | Report_reader.Bound { results = [ r ]; links = [ (1, id) ] } ->
      Alcotest.(check string)
        "utf16be surrogate pair decoded" "\xf0\x9f\x98\x80" (Text.encode r.name);
      Alcotest.(check string) "utf16be emoji linked" "e.ts#1" (Text.encode id)
  | _ -> Alcotest.fail "expected utf16be emoji result and link");
  let r_notrun_empty = make_runner [ ("not-run", jarr [ jstr "flag=" ]) ] in
  let e_notrun_empty =
    unwrap_ok "not-run empty" (Report_reader.entries r_notrun_empty [])
  in
  (match
     unwrap_ok "not-run empty value and child status priority"
       (Report_reader.read e_notrun_empty
          "<testsuite><testcase name=\"a\" flag=\"\"/><testcase name=\"b\" \
           flag=\"x\"/><testcase \
           name=\"c\"><skipped/><failure/><error/></testcase></testsuite>")
   with
  | Report_reader.Bound { results; _ } ->
      Alcotest.(check (list string))
        "not-run empty value and reversed child priority"
        [ "skip"; "pass"; "error" ]
        (List.map
           (fun (r : Test_result.t) -> Status.to_string r.status)
           results)
  | _ -> Alcotest.fail "expected 3 bound results");
  let r_doc_later =
    make_runner [ ("file", jarr [ jstr "suite:f"; jstr "document:f" ]) ]
  in
  let e_doc_later =
    unwrap_ok "doc later" (Report_reader.entries r_doc_later [])
  in
  (match
     unwrap_ok "document:file from later sibling suite and outer suite:file"
       (Report_reader.read e_doc_later
          "<testsuites><testsuite name=\"first\"><testcase \
           name=\"a\"/></testsuite><testsuite name=\"second\" \
           f=\"later.ts\"><testsuite name=\"inner\"><testcase \
           name=\"b\"/></testsuite></testsuite></testsuites>")
   with
  | Report_reader.Bound { results; _ } ->
      Alcotest.(check (list (option string)))
        "document:f finds later sibling and suite:f walks up to outer suite"
        [ Some "later.ts"; Some "later.ts" ]
        (List.map
           (fun (r : Test_result.t) -> Option.map Text.encode r.file)
           results)
  | _ -> Alcotest.fail "expected 2 bound results");
  let r_lead_zero = make_runner [ ("line", jstr "l"); ("line-base", jint 0) ] in
  let e_lead_zero =
    unwrap_ok "lead zero" (Report_reader.entries r_lead_zero [])
  in
  match
    unwrap_ok "leading zero line with line-base 0"
      (Report_reader.read e_lead_zero
         "<testsuite><testcase name=\"a\" l=\"007\"/><testcase name=\"b\" \
          l=\"0\"/><testcase name=\"c\" l=\" 1\"/></testsuite>")
  with
  | Report_reader.Bound { results; _ } ->
      Alcotest.(check (list (option int)))
        "line-base 0 handles 007, 0, and rejects leading space"
        [ Some 8; Some 1; None ]
        (List.map (fun (r : Test_result.t) -> r.line) results)
  | _ -> Alcotest.fail "expected 3 bound results"

let prop_report_reader_total_and_ordered =
  let runner =
    unwrap_ok "prop runner"
      (Runner_data.of_json
         (jobj
            [
              ("path", jarr [ jstr "name" ]);
              ("file", jarr [ jstr "file" ]);
              ("line", jstr "line");
            ]))
  in
  let entries =
    unwrap_ok "prop entries"
      (Report_reader.entries runner
         [
           {
             Test_entry.id = text "src/b.ts#1";
             path = path "src/b.ts";
             suite = false;
             names = [ [ Test_entry.Text_piece (text "t") ] ];
           };
           {
             Test_entry.id = text "lib/a.ts#1";
             path = path "lib/a.ts";
             suite = false;
             names = [ [ Test_entry.Text_piece (text "t") ] ];
           };
         ])
  in
  let bytes_gen =
    Gen.oneof
      [
        Gen.string_size (Gen.int_range 0 80);
        Gen.oneof_list
          [
            "<testsuite><testcase name=\"t\"/><testcase name=\"t\" \
             file=\"a.ts\"/></testsuite>";
            "<testsuites><testsuite><testcase name=\"t\" \
             time=\"0.123\"/></testsuite></testsuites>";
            "<!DOCTYPE testsuite><testsuite/>";
            "\xff\xfe<\x00t\x00e\x00s\x00t\x00s\x00u\x00i\x00t\x00e\x00/\x00>\x00";
          ];
      ]
  in
  property ~count:200
    ~name:"Report_reader is total and links are strictly sorted"
    ~print:(Printf.sprintf "%S") bytes_gen (fun bytes ->
      ignore (Report_reader.recognize runner bytes);
      match Report_reader.read entries bytes with
      | Error _ -> true
      | Ok Report_reader.Unreadable -> true
      | Ok (Report_reader.Bound { results; links }) ->
          let n_res = List.length results in
          let bounds_ok =
            List.for_all (fun (n, _) -> n >= 1 && n <= n_res) links
          in
          let rec strictly_sorted = function
            | [] | [ _ ] -> true
            | (n1, id1) :: ((n2, id2) :: _ as rest) ->
                (n1 < n2 || (n1 = n2 && Text.compare id1 id2 < 0))
                && strictly_sorted rest
          in
          bounds_ok && strictly_sorted links)

(* @verifies junit#give-test-outcomes@r1
   The test checks Outcomes.evaluate, Outcomes.outcome, Outcomes.ambiguous,
   Outcomes.sources, Outcomes.has_evidence, and Outcomes.outcome_to_string for
   all preconditions, invalid narrowings across multiple imports, duplicate
   triples, empty nested suites, skip ambiguity, and contributing result
   deduplication. *)
let test_outcomes_unit () =
  Alcotest.(check string)
    "Passed" "passed"
    (Outcomes.outcome_to_string Outcomes.Passed);
  Alcotest.(check string)
    "Failed" "failed"
    (Outcomes.outcome_to_string Outcomes.Failed);
  Alcotest.(check string)
    "Not_run" "not run"
    (Outcomes.outcome_to_string Outcomes.Not_run);
  let h1 =
    hash_of "0000000000000000000000000000000000000000000000000000000000000001"
  in
  let h2 =
    hash_of "0000000000000000000000000000000000000000000000000000000000000002"
  in
  let mk_test ?(suite = false) ?(enclosing = []) p name =
    { Outcomes.path = path p; name = jarr [ jstr name ]; suite; enclosing }
  in
  assert_invalid_arg "enclosing out of bounds negative" (fun () ->
      ignore (Outcomes.evaluate [| mk_test ~enclosing:[ -1 ] "a.ts" "t" |] []));
  assert_invalid_arg "enclosing out of bounds high" (fun () ->
      ignore (Outcomes.evaluate [| mk_test ~enclosing:[ 1 ] "a.ts" "t" |] []));
  assert_invalid_arg "links out of bounds" (fun () ->
      ignore
        (Outcomes.evaluate
           [| mk_test "a.ts" "t" |]
           [
             {
               Outcomes.reports =
                 [
                   {
                     Outcomes.hash = h1;
                     reading =
                       Outcomes.Bound
                         [
                           {
                             Outcomes.name = text "t";
                             status = Status.Pass;
                             file = None;
                             links = [ 2 ];
                           };
                         ];
                   };
                 ];
               narrowing = [];
             };
           ]));
  assert_invalid_arg "triple test out of bounds" (fun () ->
      ignore
        (Outcomes.evaluate
           [| mk_test "a.ts" "t" |]
           [
             {
               Outcomes.reports =
                 [ { Outcomes.hash = h1; reading = Outcomes.Bound [] } ];
               narrowing = [ { Outcomes.report = 1; result = 1; test = 1 } ];
             };
           ]));
  let eval_empty =
    unwrap_ok "empty eval" (Outcomes.evaluate [| mk_test "a.ts" "t" |] [])
  in
  Alcotest.(check bool)
    "no imports -> has_evidence false" false
    (Outcomes.has_evidence eval_empty);
  assert_invalid_arg "outcome out of bounds" (fun () ->
      ignore (Outcomes.outcome eval_empty 1));
  assert_invalid_arg "ambiguous out of bounds" (fun () ->
      ignore (Outcomes.ambiguous eval_empty (-1)));
  assert_invalid_arg "sources out of bounds" (fun () ->
      ignore (Outcomes.sources eval_empty 1));
  let tests_two = [| mk_test "a.ts" "t"; mk_test "b.ts" "t" |] in
  let invalid_narrowing_cases =
    [
      ( "report 0",
        [ { Outcomes.report = 0; result = 1; test = 0 } ],
        [
          {
            Outcomes.hash = h1;
            reading =
              Outcomes.Bound
                [
                  {
                    Outcomes.name = text "t";
                    status = Status.Pass;
                    file = None;
                    links = [ 0; 1 ];
                  };
                ];
          };
        ] );
      ( "report > len",
        [ { Outcomes.report = 2; result = 1; test = 0 } ],
        [
          {
            Outcomes.hash = h1;
            reading =
              Outcomes.Bound
                [
                  {
                    Outcomes.name = text "t";
                    status = Status.Pass;
                    file = None;
                    links = [ 0; 1 ];
                  };
                ];
          };
        ] );
      ( "report unreadable",
        [ { Outcomes.report = 1; result = 1; test = 0 } ],
        [ { Outcomes.hash = h1; reading = Outcomes.Unreadable } ] );
      ( "result 0",
        [ { Outcomes.report = 1; result = 0; test = 0 } ],
        [
          {
            Outcomes.hash = h1;
            reading =
              Outcomes.Bound
                [
                  {
                    Outcomes.name = text "t";
                    status = Status.Pass;
                    file = None;
                    links = [ 0; 1 ];
                  };
                ];
          };
        ] );
    ]
  in
  List.iter
    (fun (label, narrowing, reports) ->
      Alcotest.(check bool)
        ("invalid narrowing: " ^ label)
        true
        (Outcomes.evaluate tests_two [ { Outcomes.reports; narrowing } ]
        = Error (Outcomes.Invalid_narrowing { import = 1 })))
    invalid_narrowing_cases;
  let alike_tests = [| mk_test "a.ts" "t"; mk_test "a.ts" "t" |] in
  Alcotest.(check bool)
    "narrowing removing one of two alike tests leaves no non-alike linked test"
    true
    (Outcomes.evaluate alike_tests
       [
         {
           Outcomes.reports =
             [
               {
                 Outcomes.hash = h1;
                 reading =
                   Outcomes.Bound
                     [
                       {
                         Outcomes.name = text "t";
                         status = Status.Pass;
                         file = None;
                         links = [ 0; 1 ];
                       };
                     ];
               };
             ];
           narrowing = [ { Outcomes.report = 1; result = 1; test = 0 } ];
         };
       ]
    = Error (Outcomes.Invalid_narrowing { import = 1 }));
  let valid_imp =
    {
      Outcomes.reports =
        [
          {
            Outcomes.hash = h1;
            reading =
              Outcomes.Bound
                [
                  {
                    Outcomes.name = text "t";
                    status = Status.Pass;
                    file = None;
                    links = [ 0 ];
                  };
                ];
          };
        ];
      narrowing = [];
    }
  in
  let bad_imp =
    {
      Outcomes.reports =
        [ { Outcomes.hash = h2; reading = Outcomes.Unreadable } ];
      narrowing = [ { Outcomes.report = 1; result = 1; test = 0 } ];
    }
  in
  Alcotest.(check bool)
    "reports first invalid import index (2)" true
    (Outcomes.evaluate tests_two [ valid_imp; bad_imp; bad_imp ]
    = Error (Outcomes.Invalid_narrowing { import = 2 }));
  let dup_narrow =
    unwrap_ok "distinct narrowing triple resolves ambiguity"
      (Outcomes.evaluate tests_two
         [
           {
             Outcomes.reports =
               [
                 {
                   Outcomes.hash = h1;
                   reading =
                     Outcomes.Bound
                       [
                         {
                           Outcomes.name = text "t";
                           status = Status.Pass;
                           file = None;
                           links = [ 0; 1 ];
                         };
                       ];
                 };
               ];
             narrowing = [ { Outcomes.report = 1; result = 1; test = 1 } ];
           };
         ])
  in
  Alcotest.(check bool)
    "test 0 passes" true
    (Outcomes.outcome dup_narrow 0 = Outcomes.Passed);
  Alcotest.(check bool)
    "test 0 not ambiguous" false
    (Outcomes.ambiguous dup_narrow 0);
  Alcotest.(check int)
    "narrowing triple appears once in removed test source" 1
    (List.length (List.hd (Outcomes.sources dup_narrow 1)).narrowing);
  let multi_rep =
    unwrap_ok
      "contributing results across two reports ordered by (report_number, n)"
      (Outcomes.evaluate
         [| mk_test "a.ts" "t" |]
         [
           {
             Outcomes.reports =
               [
                 {
                   Outcomes.hash = h1;
                   reading =
                     Outcomes.Bound
                       [
                         {
                           Outcomes.name = text "r1_1";
                           status = Status.Fail;
                           file = None;
                           links = [ 0 ];
                         };
                         {
                           Outcomes.name = text "r1_2";
                           status = Status.Skip;
                           file = None;
                           links = [ 0 ];
                         };
                       ];
                 };
                 {
                   Outcomes.hash = h2;
                   reading =
                     Outcomes.Bound
                       [
                         {
                           Outcomes.name = text "r2_1";
                           status = Status.Pass;
                           file = None;
                           links = [ 0 ];
                         };
                         {
                           Outcomes.name = text "r2_2";
                           status = Status.Error;
                           file = None;
                           links = [ 0 ];
                         };
                       ];
                 };
               ];
             narrowing = [];
           };
         ])
  in
  Alcotest.(check bool)
    "fail + error -> Failed" true
    (Outcomes.outcome multi_rep 0 = Outcomes.Failed);
  let multi_src = List.hd (Outcomes.sources multi_rep 0) in
  Alcotest.(check (list (pair int (pair int string))))
    "only Fail and Error contribute, ordered by (report_number, n)"
    [ (1, (1, "fail")); (2, (2, "error")) ]
    (List.map
       (fun (c : Outcomes.contributing) ->
         (c.report_number, (c.n, Status.to_string c.status)))
       multi_src.results);
  let skip_amb =
    unwrap_ok "skip naming two non-alike tests is still ambiguous"
      (Outcomes.evaluate tests_two
         [
           {
             Outcomes.reports =
               [
                 {
                   Outcomes.hash = h1;
                   reading =
                     Outcomes.Bound
                       [
                         {
                           Outcomes.name = text "t";
                           status = Status.Skip;
                           file = None;
                           links = [ 0; 1 ];
                         };
                       ];
                 };
               ];
             narrowing = [];
           };
         ])
  in
  Alcotest.(check bool)
    "skip ambiguity on test 0" true
    (Outcomes.ambiguous skip_amb 0);
  Alcotest.(check bool)
    "skip ambiguity on test 1" true
    (Outcomes.ambiguous skip_amb 1);
  Alcotest.(check bool)
    "skip outcome is Not_run" true
    (Outcomes.outcome skip_amb 0 = Outcomes.Not_run);
  let suite_enclosing_empty_suite =
    [|
      mk_test ~suite:true "p.ts" "outer";
      mk_test ~suite:true ~enclosing:[ 0 ] "p.ts" "inner";
    |]
  in
  let eval_empty_nested =
    unwrap_ok
      "outer suite enclosing only empty inner suite fails when named with Fail"
      (Outcomes.evaluate suite_enclosing_empty_suite
         [
           {
             Outcomes.reports =
               [
                 {
                   Outcomes.hash = h1;
                   reading =
                     Outcomes.Bound
                       [
                         {
                           Outcomes.name = text "outer";
                           status = Status.Fail;
                           file = None;
                           links = [ 0 ];
                         };
                       ];
                 };
               ];
             narrowing = [];
           };
         ])
  in
  Alcotest.(check bool)
    "outer suite enclosing empty suite is linked and can fail" true
    (Outcomes.outcome eval_empty_nested 0 = Outcomes.Failed);
  let suite_with_two_cases =
    [|
      mk_test ~suite:true "p.ts" "s";
      mk_test ~enclosing:[ 0 ] "p.ts" "c1";
      mk_test ~enclosing:[ 0 ] "p.ts" "c2";
    |]
  in
  let eval_shared_res =
    unwrap_ok
      "single result naming two enclosed cases appears once in suite source"
      (Outcomes.evaluate suite_with_two_cases
         [
           {
             Outcomes.reports =
               [
                 {
                   Outcomes.hash = h1;
                   reading =
                     Outcomes.Bound
                       [
                         {
                           Outcomes.name = text "both";
                           status = Status.Pass;
                           file = None;
                           links = [ 1; 2 ];
                         };
                       ];
                 };
               ];
             narrowing = [];
           };
         ])
  in
  Alcotest.(check bool)
    "suite passes when one result names both cases" true
    (Outcomes.outcome eval_shared_res 0 = Outcomes.Passed);
  Alcotest.(check int)
    "contributing result is not duplicated" 1
    (List.length (List.hd (Outcomes.sources eval_shared_res 0)).results)

let prop_outcomes_tree_aggregation =
  let h =
    hash_of "0000000000000000000000000000000000000000000000000000000000000001"
  in
  let status_gen =
    Gen.oneof_list [ Status.Pass; Status.Fail; Status.Error; Status.Skip ]
  in
  let imp_gen =
    Gen.list_size (Gen.int_range 0 3)
      (Gen.pair status_gen (Gen.oneof_list [ [ 0 ]; [ 0; 1 ]; [] ]))
  in
  let tests =
    [|
      {
        Outcomes.path = path "a.ts";
        name = jarr [ jstr "t" ];
        suite = false;
        enclosing = [];
      };
      {
        Outcomes.path = path "b.ts";
        name = jarr [ jstr "t" ];
        suite = false;
        enclosing = [];
      };
    |]
  in
  property ~count:200
    ~name:"Outcomes tree aggregation and source ordering invariants"
    ~print:(fun imps -> string_of_int (List.length imps) ^ " imports")
    (Gen.list_size (Gen.int_range 0 4) imp_gen)
    (fun raw_imps ->
      let imports =
        List.map
          (fun res_list ->
            {
              Outcomes.reports =
                [
                  {
                    Outcomes.hash = h;
                    reading =
                      Outcomes.Bound
                        (List.mapi
                           (fun i (status, links) ->
                             {
                               Outcomes.name = text ("r" ^ string_of_int i);
                               status;
                               file = None;
                               links;
                             })
                           res_list);
                  };
                ];
              narrowing = [];
            })
          raw_imps
      in
      let eval = unwrap_ok "eval" (Outcomes.evaluate tests imports) in
      let srcs = Outcomes.sources eval 0 in
      let expected_tree_outcome =
        if
          List.exists
            (fun (s : Outcomes.source) -> s.outcome = Outcomes.Passed)
            srcs
        then Outcomes.Passed
        else if
          List.exists
            (fun (s : Outcomes.source) -> s.outcome = Outcomes.Failed)
            srcs
        then Outcomes.Failed
        else Outcomes.Not_run
      in
      let expected_amb =
        List.exists (List.exists (fun (_, links) -> links = [ 0; 1 ])) raw_imps
      in
      let results_sorted =
        List.for_all
          (fun (s : Outcomes.source) ->
            let rec go = function
              | [] | [ _ ] -> true
              | (a : Outcomes.contributing) :: (b :: _ as rest) ->
                  (a.report_number < b.report_number
                  || (a.report_number = b.report_number && a.n < b.n))
                  && go rest
            in
            go s.results)
          srcs
      in
      Outcomes.has_evidence eval = (imports <> [])
      && List.length srcs = List.length imports
      && Outcomes.outcome eval 0 = expected_tree_outcome
      && Outcomes.ambiguous eval 0 = expected_amb
      && results_sorted)

(* @verifies junit#give-evidence-findings@r1
   The test checks Evidence_findings.compute for all three finding classes —
   especially ambiguous-result with locations, deduplication, and ordering —
   as well as no-evidence suppression and out-of-bounds edge source
   preconditions. *)
let test_evidence_findings_unit () =
  let head = slot "head" in
  let outcomes =
    [|
      Some Outcomes.Not_run; Some Outcomes.Failed; Some Outcomes.Passed; None;
    |]
  in
  let loc1 = loc_span "a.ts" ~line:3 ~col:1 ~end_line:3 ~end_col:15 in
  let loc2 = loc_span "b.ts" ~line:7 ~col:2 ~end_line:9 ~end_col:4 in
  let loc3 = loc_span "c.ts" ~line:1 ~col:1 ~end_line:1 ~end_col:10 in
  let edges =
    [
      {
        Evidence_findings.source = 0;
        subject = subject_of "a.ts@L3C1";
        cited = Evidence_findings.Requirement;
        location = Some loc1;
      };
      {
        Evidence_findings.source = 0;
        subject = subject_of "a.ts@L3C1";
        cited = Evidence_findings.Schema;
        location = Some loc1;
      };
      {
        Evidence_findings.source = 1;
        subject = subject_of "b.ts@L7C2";
        cited = Evidence_findings.Schema;
        location = Some loc2;
      };
      {
        Evidence_findings.source = 2;
        subject = subject_of "p.ts@L1C1";
        cited = Evidence_findings.Requirement;
        location = None;
      };
      {
        Evidence_findings.source = 3;
        subject = subject_of "n.ts@L1C1";
        cited = Evidence_findings.Requirement;
        location = None;
      };
      {
        Evidence_findings.source = 1;
        subject = subject_of "o.ts@L1C1";
        cited = Evidence_findings.Other_kind;
        location = None;
      };
      {
        Evidence_findings.source = 0;
        subject = subject_of "x.ts@L1C1";
        cited = Evidence_findings.No_item;
        location = None;
      };
    ]
  in
  let ambiguous =
    [
      { Evidence_findings.subject = subject_of "z.ts@L5C1"; location = None };
      {
        Evidence_findings.subject = subject_of "c.ts@L1C1";
        location = Some loc3;
      };
      {
        Evidence_findings.subject = subject_of "c.ts@L1C1";
        location = Some loc3;
      };
    ]
  in
  let none_when_no_evidence =
    Evidence_findings.compute ~tree:head ~has_evidence:false ~outcomes ~edges
      ~ambiguous
  in
  Alcotest.(check int)
    "no evidence emits no findings" 0
    (List.length none_when_no_evidence);
  let findings =
    Evidence_findings.compute ~tree:head ~has_evidence:true ~outcomes ~edges
      ~ambiguous
  in
  List.iter (check_finding_invariants ~tree:head) findings;
  Alcotest.(check (list (pair string string)))
    "classes and subjects sorted and deduplicated"
    [
      ("ambiguous-result", "c.ts@L1C1");
      ("ambiguous-result", "z.ts@L5C1");
      ("failed", "b.ts@L7C2");
      ("never-ran", "a.ts@L3C1");
    ]
    (List.map (fun f -> (finding_class_str f, finding_subject_str f)) findings);
  let amb_c = List.nth findings 0 in
  let amb_z = List.nth findings 1 in
  let fail_b = List.nth findings 2 in
  let nr_a = List.nth findings 3 in
  Alcotest.(check bool)
    "ambiguous c location preserved" true
    (Option.equal Location.equal (Some loc3) (Finding_parts.location amb_c));
  Alcotest.(check bool)
    "ambiguous z has no location" true
    (Finding_parts.location amb_z = None);
  Alcotest.(check bool)
    "failed b location preserved" true
    (Option.equal Location.equal (Some loc2) (Finding_parts.location fail_b));
  Alcotest.(check bool)
    "never-ran a location preserved" true
    (Option.equal Location.equal (Some loc1) (Finding_parts.location nr_a));
  let same_subj_findings =
    Evidence_findings.compute ~tree:head ~has_evidence:true
      ~outcomes:[| Some Outcomes.Failed |]
      ~edges:
        [
          {
            Evidence_findings.source = 0;
            subject = subject_of "a.ts@L1C1";
            cited = Evidence_findings.Requirement;
            location = None;
          };
        ]
      ~ambiguous:
        [
          {
            Evidence_findings.subject = subject_of "a.ts@L1C1";
            location = None;
          };
          {
            Evidence_findings.subject = subject_of "\xf0\x9f\x98\x80.ts@L1C1";
            location = None;
          };
          {
            Evidence_findings.subject = subject_of "\xee\x80\x80.ts@L1C1";
            location = None;
          };
        ]
  in
  Alcotest.(check (list (pair string string)))
    "same subject under different classes kept and non-ASCII subjects sorted \
     by code point"
    [
      ("ambiguous-result", "a.ts@L1C1");
      ("ambiguous-result", "\xee\x80\x80.ts@L1C1");
      ("ambiguous-result", "\xf0\x9f\x98\x80.ts@L1C1");
      ("failed", "a.ts@L1C1");
    ]
    (List.map
       (fun f -> (finding_class_str f, finding_subject_str f))
       same_subj_findings);
  assert_invalid_arg "negative edge source" (fun () ->
      ignore
        (Evidence_findings.compute ~tree:head ~has_evidence:true ~outcomes
           ~edges:
             [
               {
                 Evidence_findings.source = -1;
                 subject = subject_of "a.ts@L1C1";
                 cited = Evidence_findings.Requirement;
                 location = None;
               };
             ]
           ~ambiguous:[]));
  assert_invalid_arg "out-of-bounds edge source" (fun () ->
      ignore
        (Evidence_findings.compute ~tree:head ~has_evidence:true ~outcomes
           ~edges:
             [
               {
                 Evidence_findings.source = 4;
                 subject = subject_of "a.ts@L1C1";
                 cited = Evidence_findings.Requirement;
                 location = None;
               };
             ]
           ~ambiguous:[]));
  assert_invalid_arg "out-of-bounds edge source even without evidence"
    (fun () ->
      ignore
        (Evidence_findings.compute ~tree:head ~has_evidence:false ~outcomes
           ~edges:
             [
               {
                 Evidence_findings.source = 4;
                 subject = subject_of "a.ts@L1C1";
                 cited = Evidence_findings.Requirement;
                 location = None;
               };
             ]
           ~ambiguous:[]))

let prop_evidence_findings_permutation =
  let head = slot "head" in
  let outcome_gen =
    Gen.oneof_list
      [
        None; Some Outcomes.Passed; Some Outcomes.Failed; Some Outcomes.Not_run;
      ]
  in
  let cited_gen =
    Gen.oneof_list
      [
        Evidence_findings.Requirement;
        Evidence_findings.Schema;
        Evidence_findings.Other_kind;
        Evidence_findings.No_item;
      ]
  in
  let subj_gen =
    Gen.oneof_list [ "a.ts@L1C1"; "a.ts@L2C1"; "b.ts@L3C4"; "c.ts@L9C2" ]
  in
  let gen =
    Gen.map4
      (fun has_evidence outs raw_edges raw_amb ->
        (has_evidence, Array.of_list outs, raw_edges, raw_amb))
      Gen.bool
      (Gen.list_size (Gen.int_range 1 4) outcome_gen)
      (Gen.list_size (Gen.int_range 0 6)
         (Gen.triple (Gen.int_range 0 3) subj_gen cited_gen))
      (Gen.list_size (Gen.int_range 0 5) subj_gen)
  in
  property ~count:200
    ~name:"Evidence_findings.compute is order-independent and sorted"
    ~print:(fun (e, o, es, am) ->
      Printf.sprintf "ev=%b tests=%d edges=%d amb=%d" e (Array.length o)
        (List.length es) (List.length am))
    gen
    (fun (has_evidence, outcomes, raw_edges, raw_amb) ->
      let n = Array.length outcomes in
      let edges =
        List.map
          (fun (src, s, cited) ->
            {
              Evidence_findings.source = src mod n;
              subject = subject_of s;
              cited;
              location = None;
            })
          raw_edges
      in
      let ambiguous =
        List.map
          (fun s ->
            { Evidence_findings.subject = subject_of s; location = None })
          raw_amb
      in
      let f1 =
        Evidence_findings.compute ~tree:head ~has_evidence ~outcomes ~edges
          ~ambiguous
      in
      let f2 =
        Evidence_findings.compute ~tree:head ~has_evidence ~outcomes
          ~edges:(List.rev edges) ~ambiguous:(List.rev ambiguous)
      in
      let pairs xs =
        List.map (fun f -> (finding_class_str f, finding_subject_str f)) xs
      in
      let p1 = pairs f1 in
      let p2 = pairs f2 in
      let rec strictly_sorted = function
        | [] | [ _ ] -> true
        | (c1, s1) :: ((c2, s2) :: _ as rest) ->
            let cmp =
              match String.compare c1 c2 with
              | 0 -> String.compare s1 s2
              | c -> c
            in
            cmp < 0 && strictly_sorted rest
      in
      let amb_count =
        List.length (List.filter (fun (c, _) -> c = "ambiguous-result") p1)
      in
      let distinct_amb = List.length (List.sort_uniq String.compare raw_amb) in
      p1 = p2 && strictly_sorted p1
      && if has_evidence then amb_count = distinct_amb else p1 = [])

let pass_through_findings_node () =
  let raw_stream = stream "raw-findings" in
  let desc =
    unwrap_some "pass-through descriptor"
      (Node_descriptor.make
         ~name:(node_name "forward-findings")
         ~role:Node_descriptor.Transform ~required_inputs:[ raw_stream ]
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

      let on_record () ~stream record ~emit:_ =
        collected := (Stream_name.to_string stream, record) :: !collected;
        Ok ()

      let finish () ~emit:_ = Ok ()
    end)

let test_record_json ~tree ~test_id ~file ?(kind = "test case") ?(line = 1)
    ?(col = 1) ?end_line ?(end_col = 20) ?(code = (0, 10))
    ?(enclosing_suites = []) name =
  let end_line = Option.value ~default:line end_line in
  jobj
    [
      ("tree", jstr tree);
      ("test-id", jstr test_id);
      ("path", jstr file);
      ("kind", jstr kind);
      ("at", jobj [ ("line", jint line); ("column", jint col) ]);
      ("after", jobj [ ("line", jint end_line); ("column", jint end_col) ]);
      ("code", jobj [ ("from", jint (fst code)); ("to", jint (snd code)) ]);
      ( "name",
        jarr
          (List.map
             (fun own ->
               jarr
                 (List.map
                    (function
                      | `T s -> jobj [ ("text", jstr s) ]
                      | `P s -> jobj [ ("placeholder", jstr s) ]
                      | `J j -> j)
                    own))
             name) );
      ("enclosing-suites", jarr (List.map jstr enclosing_suites));
    ]

let edge_record_json ~tree ?(kind = "verifies") ~file ?(line = 1) ?(col = 1)
    ?end_line ?(end_col = 15) ?(fits = true)
    ?(target = "name:00000000000000000000000000000001") ~source_kind ?source_id
    ?source_parent_id ~cited_kind ?cited_id ?cited_item_kind ~subject () =
  let end_line = Option.value ~default:line end_line in
  let target_cid = target in
  let fields =
    [
      ("tree", jstr tree);
      ("kind", jstr kind);
      ("file", jstr file);
      ("at", jobj [ ("line", jint line); ("column", jint col) ]);
      ("after", jobj [ ("line", jint end_line); ("column", jint end_col) ]);
      ("span", jobj [ ("from", jint 0); ("to", jint 10) ]);
      ("to", jstr target_cid);
      ("fits", jbool fits);
      ("source-kind", jstr source_kind);
      ("cited-kind", jstr cited_kind);
      ("subject", jstr subject);
    ]
    @ (match source_id with Some s -> [ ("source-id", jstr s) ] | None -> [])
    @ (match source_parent_id with
      | Some s -> [ ("source-parent-id", jstr s) ]
      | None -> [])
    @ (match cited_id with Some s -> [ ("cited-id", jstr s) ] | None -> [])
    @
    match cited_item_kind with
    | Some s -> [ ("cited-item-kind", jstr s) ]
    | None -> []
  in
  jobj fields

let import_record_json ~tree ~index ~reports ?narrowing () =
  let reports_json =
    jarr
      (List.map
         (fun (source, p, profile) ->
           jobj
             [
               ("source", jstr source);
               ("path", jstr p);
               ("profile", jstr profile);
             ])
         reports)
  in
  let fields =
    [
      ("tree", jstr tree);
      ("import-index", jint index);
      ("reports", reports_json);
    ]
    @
    match narrowing with
    | None -> []
    | Some triples ->
        [
          ( "narrowing",
            jarr
              (List.map
                 (fun (report, result, test_id) ->
                   jobj
                     [
                       ("report", jint report);
                       ("result", jint result);
                       ("test-id", jstr test_id);
                     ])
                 triples) );
        ]
  in
  jobj fields

let file_content_json ~source ~file status =
  Record.to_json (Record.file_content ~source:(slot source) (path file) status)

let run_read_intents_node ~trees ~imports =
  let collected = ref [] in
  let g =
    unwrap_ok "report-reads graph"
      (Graph.make
         ~streams:
           [
             (stream "report-imports", Stream_kind.Json_value);
             (stream "read-intents", Stream_kind.Read_intent);
           ]
         ~sources:[ stream "report-imports" ]
         [
           Junit_node.read_intents_node ~trees;
           collector_node ~name:"collect-intents"
             ~inputs:[ stream "read-intents" ]
             collected;
         ])
  in
  Result.map
    (fun (_ : Run.outcome) -> List.rev_map snd !collected)
    (Posix_run.run g
       ~sources:[ (stream "report-imports", imports) ]
       ~slots:[] ~store:None)

let run_junit_node_sources ~report_sources ~profiles ~trees ~tests ~edges
    ~imports ~file_contents =
  let collected = ref [] in
  let g =
    unwrap_ok "junit graph"
      (Graph.make
         ~streams:
           [
             (stream "tests", Stream_kind.Json_value);
             (stream "edges", Stream_kind.Json_value);
             (stream "report-imports", Stream_kind.Json_value);
             (stream "file-contents", Stream_kind.File_content);
             (stream "test-outcomes", Stream_kind.Json_value);
             (stream "raw-findings", Stream_kind.Finding);
           ]
         ~sources:
           [
             stream "tests";
             stream "edges";
             stream "report-imports";
             stream "file-contents";
           ]
         [
           Junit_node.node ?report_sources profiles ~trees;
           collector_node ~name:"collect-outcomes"
             ~inputs:[ stream "test-outcomes" ]
             collected;
           pass_through_findings_node ();
         ])
  in
  Result.map
    (fun (outcome : Run.outcome) ->
      let outcomes =
        List.rev_map
          (fun (_, r) ->
            match r with
            | Record.Json j -> j
            | _ -> Alcotest.fail "expected JSON record on test-outcomes")
          !collected
      in
      (outcomes, outcome.findings))
    (Posix_run.run g
       ~sources:
         [
           (stream "tests", tests);
           (stream "edges", edges);
           (stream "report-imports", imports);
           (stream "file-contents", file_contents);
         ]
       ~slots:[] ~store:None)

let run_junit_node = run_junit_node_sources ~report_sources:None

let sample_profiles () =
  unwrap_ok "sample profiles"
    (Runner_profiles.of_json
       (jobj
          [
            ( "plain",
              jobj
                [
                  ("path", jarr [ jstr "name" ]);
                  ("suite-separator", jstr " > ");
                  ("test-separator", jstr " > ");
                  ("file", jarr [ jstr "file" ]);
                  ("line", jstr "line");
                ] );
            ( "evil",
              jobj
                [
                  ("path", jarr [ jstr "name" ]);
                  ("placeholders", jarr [ jstr "(a+)+b" ]);
                ] );
          ]))

let show_run_fault = function
  | Run_fault.Invalid_input { what; detail } ->
      Printf.sprintf "Invalid_input(%s: %s)" what detail
  | Run_fault.Newer_store_file p ->
      Printf.sprintf "Newer_store_file(%s)" (Text.encode (Path.to_text p))
  | Run_fault.Broken_store_file { path = p; detail } ->
      Printf.sprintf "Broken_store_file(%s: %s)"
        (Text.encode (Path.to_text p))
        detail
  | Run_fault.Missing_part { what; recovery_hint } ->
      Printf.sprintf "Missing_part(%s: %s)" what recovery_hint
  | Run_fault.Read_error { detail; _ } -> Printf.sprintf "Read_error(%s)" detail
  | Run_fault.Resource_limit { limit; where } ->
      Printf.sprintf "Resource_limit(%s at %s)" limit where
  | Run_fault.Store_apply_failed _ -> "Store_apply_failed"

let unwrap_run_ok msg = function
  | Ok x -> x
  | Error e -> Alcotest.failf "expected Ok (%s), got %s" msg (show_run_fault e)

let assert_invalid_input msg = function
  | Error (Run_fault.Invalid_input _) -> ()
  | Error _ -> Alcotest.failf "expected Run_fault.Invalid_input: %s" msg
  | Ok _ -> Alcotest.failf "expected Run_fault.Invalid_input, got Ok: %s" msg

let assert_missing_part msg = function
  | Error (Run_fault.Missing_part _) -> ()
  | Error _ -> Alcotest.failf "expected Run_fault.Missing_part: %s" msg
  | Ok _ -> Alcotest.failf "expected Run_fault.Missing_part, got Ok: %s" msg

let assert_resource_limit msg = function
  | Error (Run_fault.Resource_limit _) -> ()
  | Error _ -> Alcotest.failf "expected Run_fault.Resource_limit: %s" msg
  | Ok _ -> Alcotest.failf "expected Run_fault.Resource_limit, got Ok: %s" msg

(* @verifies junit#{read-report-file@r1, isolate-tree-evidence@r1, give-test-outcomes@r1, write-no-import-after-read-error@r1, give-evidence-findings@r1, end-report-readings@r1, read-only-report-content@r1}
   The test wires report-reads, a host byte-reader, and junit end-to-end in
   Sinter_dataflow.Run: checking node descriptors, read-intent deduplication
   and slot filtering, UTF-16 and UTF-8 report reading, read-error durability
   safety, per-tree evidence isolation, evidence markers for 0-test trees,
   ambiguous-result findings with exact locations, narrowing resolution, and
   verifies-edge never-ran and failed findings. *)
let test_junit_node_e2e () =
  let profiles = sample_profiles () in
  let head = slot "head" in
  let base = slot "base" in
  let rd_desc =
    Node.descriptor (Junit_node.read_intents_node ~trees:[ head ])
  in
  Alcotest.(check string)
    "report-reads name" "report-reads"
    (Node_name.to_string (Node_descriptor.name rd_desc));
  Alcotest.(check bool)
    "report-reads role" true
    (Node_descriptor.role rd_desc = Node_descriptor.Transform);
  Alcotest.(check (list string))
    "report-reads required inputs" [ "report-imports" ]
    (List.map Stream_name.to_string (Node_descriptor.required_inputs rd_desc));
  Alcotest.(check (list string))
    "report-reads outputs" [ "read-intents" ]
    (List.map Stream_name.to_string (Node_descriptor.outputs rd_desc));
  let jn_desc = Node.descriptor (Junit_node.node profiles ~trees:[ head ]) in
  Alcotest.(check string)
    "junit name" "junit"
    (Node_name.to_string (Node_descriptor.name jn_desc));
  Alcotest.(check bool)
    "junit role" true
    (Node_descriptor.role jn_desc = Node_descriptor.Transform);
  Alcotest.(check (list string))
    "junit required inputs"
    [ "tests"; "edges"; "report-imports"; "file-contents" ]
    (List.map Stream_name.to_string (Node_descriptor.required_inputs jn_desc));
  Alcotest.(check (list string))
    "junit outputs include no store-write"
    [ "test-outcomes"; "raw-findings" ]
    (List.map Stream_name.to_string (Node_descriptor.outputs jn_desc));
  let intents =
    unwrap_ok "report-reads dedup and sort"
      (run_read_intents_node ~trees:[ head ]
         ~imports:
           [
             import_record_json ~tree:"other" ~index:1
               ~reports:[ ("rep", "ignored.xml", "plain") ]
               ();
             import_record_json ~tree:"head" ~index:2
               ~reports:
                 [ ("rep-b", "z.xml", "plain"); ("rep-a", "b.xml", "plain") ]
               ();
             import_record_json ~tree:"head" ~index:1
               ~reports:
                 [ ("rep-a", "b.xml", "plain"); ("rep-a", "a.xml", "plain") ]
               ();
           ])
  in
  Alcotest.(check (list (pair string string)))
    "deduplicated intents sorted by (source, path)"
    [ ("rep-a", "a.xml"); ("rep-a", "b.xml"); ("rep-b", "z.xml") ]
    (List.map
       (function
         | Record.Read_intent { source; path = p } ->
             ( Text.encode (Slot_name.to_text source),
               Text.encode (Path.to_text p) )
         | _ -> Alcotest.fail "expected Read_intent")
       intents);
  let byte_reader_desc =
    unwrap_some "byte-reader desc"
      (Node_descriptor.make ~name:(node_name "byte-reader")
         ~role:Node_descriptor.Host_reader
         ~required_inputs:[ stream "read-intents" ]
         ~optional_inputs:[]
         ~outputs:[ stream "file-contents" ])
  in
  let run_full_pipeline ~trees ~tests ~edges ~imports ~slots =
    let collected = ref [] in
    let g =
      unwrap_ok "full junit pipeline"
        (Graph.make
           ~streams:
             [
               (stream "tests", Stream_kind.Json_value);
               (stream "edges", Stream_kind.Json_value);
               (stream "report-imports", Stream_kind.Json_value);
               (stream "read-intents", Stream_kind.Read_intent);
               (stream "file-contents", Stream_kind.File_content);
               (stream "test-outcomes", Stream_kind.Json_value);
               (stream "raw-findings", Stream_kind.Finding);
             ]
           ~sources:[ stream "tests"; stream "edges"; stream "report-imports" ]
           [
             Junit_node.read_intents_node ~trees;
             Node.byte_reader byte_reader_desc;
             Junit_node.node profiles ~trees;
             collector_node ~name:"collect-outcomes"
               ~inputs:[ stream "test-outcomes" ]
               collected;
             pass_through_findings_node ();
           ])
    in
    Result.map
      (fun (outcome : Run.outcome) ->
        let out_json =
          List.rev_map
            (fun (_, r) ->
              match r with
              | Record.Json j -> j
              | _ -> Alcotest.fail "expected JSON on test-outcomes")
            !collected
        in
        (out_json, outcome.findings))
      (Posix_run.run g
         ~sources:
           [
             (stream "tests", tests);
             (stream "edges", edges);
             (stream "report-imports", imports);
           ]
         ~slots ~store:None)
  in
  Fixture.with_temporary_folder (fun dir ->
      let report_xml =
        "<testsuite><testcase name=\"math &gt; add\" \
         file=\"src/math.test.ts\"/><testcase name=\"math &gt; sub\" \
         file=\"src/math.test.ts\"><failure/></testcase><testcase \
         name=\"shared\"/></testsuite>"
      in
      let report_file = Filename.concat dir "junit.xml" in
      Out_channel.with_open_bin report_file (fun oc ->
          Out_channel.output_string oc report_xml);
      let rep_slot =
        Source_slot.directory_tree ~root:dir ~paths:(fun () ->
            Ok [ path "junit.xml" ])
      in
      let tests_head =
        [
          test_record_json ~tree:"head" ~test_id:"src/math.test.ts#1"
            ~file:"src/math.test.ts" ~kind:"test suite" ~line:1 ~col:1
            ~end_line:20 ~end_col:2
            [ [ `T "math" ] ];
          test_record_json ~tree:"head" ~test_id:"src/math.test.ts#2"
            ~file:"src/math.test.ts" ~line:2 ~col:3 ~end_line:4 ~end_col:4
            ~enclosing_suites:[ "src/math.test.ts#1" ]
            [ [ `T "math" ]; [ `T "add" ] ];
          test_record_json ~tree:"head" ~test_id:"src/math.test.ts#3"
            ~file:"src/math.test.ts" ~line:5 ~col:3 ~end_line:7 ~end_col:4
            ~enclosing_suites:[ "src/math.test.ts#1" ]
            [ [ `T "math" ]; [ `T "sub" ] ];
          test_record_json ~tree:"head" ~test_id:"src/math.test.ts#4"
            ~file:"src/math.test.ts" ~line:9 ~col:3 ~end_line:11 ~end_col:4
            [ [ `T "shared" ] ];
          test_record_json ~tree:"head" ~test_id:"lib/math.test.ts#1"
            ~file:"lib/math.test.ts" ~line:12 ~col:5 ~end_line:14 ~end_col:6
            [ [ `T "shared" ] ];
          test_record_json ~tree:"head" ~test_id:"src/math.test.ts#5"
            ~file:"src/math.test.ts" ~line:15 ~col:3 ~end_line:17 ~end_col:4
            [ [ `T "unrun" ] ];
        ]
      in
      let tests_base =
        [
          test_record_json ~tree:"base" ~test_id:"src/math.test.ts#5"
            ~file:"src/math.test.ts" ~line:15 ~col:3 ~end_line:17 ~end_col:4
            [ [ `T "unrun" ] ];
        ]
      in
      let edges =
        [
          edge_record_json ~tree:"head" ~file:"src/math.test.ts" ~line:1 ~col:1
            ~end_line:1 ~end_col:25 ~source_kind:"test"
            ~source_id:"src/math.test.ts#1" ~cited_kind:"declared"
            ~cited_id:"req:00000000000000000000000000000001"
            ~cited_item_kind:"req" ~subject:"src/math.test.ts@L1C1" ();
          edge_record_json ~tree:"head" ~file:"src/math.test.ts" ~line:15 ~col:3
            ~end_line:15 ~end_col:28 ~source_kind:"test"
            ~source_id:"src/math.test.ts#5" ~cited_kind:"declared"
            ~cited_id:"schema:00000000000000000000000000000001"
            ~cited_item_kind:"schema" ~subject:"src/math.test.ts@L15C3" ();
          edge_record_json ~tree:"head" ~file:"src/math.test.ts" ~line:2 ~col:3
            ~end_line:2 ~end_col:20 ~source_kind:"test"
            ~source_id:"src/math.test.ts#2" ~cited_kind:"declared"
            ~cited_id:"req:00000000000000000000000000000002"
            ~cited_item_kind:"req" ~subject:"src/math.test.ts@L2C3" ();
          edge_record_json ~tree:"head" ~kind:"cites" ~file:"src/math.test.ts"
            ~line:15 ~col:3 ~source_kind:"test" ~source_id:"src/math.test.ts#5"
            ~cited_kind:"declared"
            ~cited_id:"req:00000000000000000000000000000003"
            ~cited_item_kind:"req" ~subject:"src/math.test.ts@L15C3" ();
          edge_record_json ~tree:"head" ~file:"src/math.test.ts" ~line:15 ~col:3
            ~source_kind:"test" ~source_id:"src/math.test.ts#5"
            ~cited_kind:"declared"
            ~cited_id:"term:00000000000000000000000000000001"
            ~cited_item_kind:"term" ~subject:"src/math.test.ts@L15C4" ();
          edge_record_json ~tree:"head" ~file:"src/math.test.ts" ~line:15 ~col:3
            ~source_kind:"site" ~cited_kind:"declared"
            ~cited_id:"req:00000000000000000000000000000004"
            ~cited_item_kind:"req" ~subject:"src/math.test.ts@L15C5" ();
          edge_record_json ~tree:"base" ~file:"src/math.test.ts" ~line:15 ~col:3
            ~source_kind:"test" ~source_id:"src/math.test.ts#5"
            ~cited_kind:"declared"
            ~cited_id:"req:00000000000000000000000000000005"
            ~cited_item_kind:"req" ~subject:"src/math.test.ts@L15C3" ();
        ]
      in
      let imports =
        [
          import_record_json ~tree:"head" ~index:1
            ~reports:[ ("reports", "junit.xml", "plain") ]
            ();
          import_record_json ~tree:"other" ~index:1
            ~reports:[ ("reports", "missing.xml", "plain") ]
            ();
        ]
      in
      let out_json, findings =
        unwrap_run_ok "full e2e run"
          (run_full_pipeline ~trees:[ head; base; head ]
             ~tests:(tests_head @ tests_base) ~edges ~imports
             ~slots:[ (slot "reports", rep_slot) ])
      in
      let expected_hash = (Hash.compute report_xml :> string) in
      let find_rec pred =
        unwrap_some "matching test-outcomes record"
          (List.find_opt pred out_json)
      in
      let base_ev =
        find_rec (fun j ->
            Json.equal j
              (jobj
                 [
                   ("record", jstr "evidence");
                   ("tree", jstr "base");
                   ("has-evidence", jbool false);
                   ("import-count", jint 0);
                 ]))
      in
      ignore base_ev;
      let head_ev =
        find_rec (fun j ->
            Json.equal j
              (jobj
                 [
                   ("record", jstr "evidence");
                   ("tree", jstr "head");
                   ("has-evidence", jbool true);
                   ("import-count", jint 1);
                 ]))
      in
      ignore head_ev;
      let shared_rec =
        find_rec (fun j ->
            Json.equal j
              (jobj
                 [
                   ("record", jstr "test");
                   ("tree", jstr "head");
                   ("test-id", jstr "lib/math.test.ts#1");
                   ("path", jstr "lib/math.test.ts");
                   ("outcome", jstr "passed");
                   ("ambiguous", jbool true);
                   ( "sources",
                     jarr
                       [
                         jobj
                           [
                             ( "files",
                               jarr
                                 [
                                   jobj
                                     [
                                       ("hash", jstr expected_hash);
                                       ("reading", jstr "bound");
                                     ];
                                 ] );
                             ("narrowing", jarr []);
                             ("outcome", jstr "passed");
                             ( "results",
                               jarr
                                 [
                                   jobj
                                     [
                                       ("report-number", jint 1);
                                       ("report", jstr expected_hash);
                                       ("n", jint 3);
                                       ("name", jstr "shared");
                                       ("status", jstr "pass");
                                     ];
                                 ] );
                           ];
                       ] );
                 ]))
      in
      ignore shared_rec;
      Alcotest.(check (list (pair string (pair string string))))
        "findings isolate base (no evidence) from head (ambiguous-result, \
         failed, never-ran)"
        [
          ("head", ("ambiguous-result", "lib/math.test.ts@L12C5"));
          ("head", ("ambiguous-result", "src/math.test.ts@L9C3"));
          ("head", ("failed", "src/math.test.ts@L1C1"));
          ("head", ("never-ran", "src/math.test.ts@L15C3"));
        ]
        (List.map
           (fun f ->
             let tr =
               Text.encode
                 (Slot_name.to_text (unwrap_some "tree" (Finding_parts.tree f)))
             in
             (tr, (finding_class_str f, finding_subject_str f)))
           findings);
      let amb_lib = List.nth findings 0 in
      let amb_src = List.nth findings 1 in
      Alcotest.(check bool)
        "ambiguous-result lib location matches test code span" true
        (Option.equal Location.equal
           (Some
              (loc_span "lib/math.test.ts" ~line:12 ~col:5 ~end_line:14
                 ~end_col:6))
           (Finding_parts.location amb_lib));
      Alcotest.(check bool)
        "ambiguous-result src location matches test code span" true
        (Option.equal Location.equal
           (Some
              (loc_span "src/math.test.ts" ~line:9 ~col:3 ~end_line:11
                 ~end_col:4))
           (Finding_parts.location amb_src));
      let imports_narrowed =
        [
          import_record_json ~tree:"head" ~index:1
            ~reports:[ ("reports", "junit.xml", "plain") ]
            ~narrowing:[ (1, 3, "lib/math.test.ts#1") ]
            ();
        ]
      in
      let _, findings_narrowed =
        unwrap_ok "narrowed e2e run"
          (run_full_pipeline ~trees:[ head ] ~tests:tests_head ~edges
             ~imports:imports_narrowed
             ~slots:[ (slot "reports", rep_slot) ])
      in
      Alcotest.(check (list (pair string string)))
        "narrowing clears ambiguous-result findings"
        [
          ("failed", "src/math.test.ts@L1C1");
          ("never-ran", "src/math.test.ts@L15C3");
        ]
        (List.map
           (fun f -> (finding_class_str f, finding_subject_str f))
           findings_narrowed);
      let read_error_slot =
        Source_slot.make
          ~read:(fun p ->
            Error
              (Run_fault.Read_error
                 { path = Some p; detail = "permission denied" }))
          ~paths:(fun () -> Ok [ path "junit.xml" ])
      in
      (match
         run_full_pipeline ~trees:[ head ] ~tests:tests_head ~edges ~imports
           ~slots:[ (slot "reports", read_error_slot) ]
       with
      | Error (Run_fault.Read_error _) -> ()
      | _ -> Alcotest.fail "expected Run_fault.Read_error");
      Alcotest.(check bool)
        "no .sinter/local created on read error" false
        (Sys.file_exists (Filename.concat dir ".sinter")));
  let zero_test_with_ev, zero_findings =
    unwrap_ok "0-test tree with evidence"
      (run_junit_node ~profiles ~trees:[ head; base ] ~tests:[] ~edges:[]
         ~imports:
           [
             import_record_json ~tree:"head" ~index:2
               ~reports:[ ("rep", "r2.xml", "plain") ]
               ~narrowing:[] ();
             import_record_json ~tree:"head" ~index:1
               ~reports:[ ("rep", "r1.xml", "plain") ]
               ();
           ]
         ~file_contents:
           [
             file_content_json ~source:"rep" ~file:"r1.xml"
               (Record.Found "<testsuite/>");
             file_content_json ~source:"rep" ~file:"r2.xml"
               (Record.Found
                  "\xff\xfe<\x00t\x00e\x00s\x00t\x00s\x00u\x00i\x00t\x00e\x00/\x00>\x00");
           ])
  in
  Alcotest.(check int)
    "no findings for 0-test trees" 0
    (List.length zero_findings);
  Alcotest.(check (list string))
    "0-test trees emit evidence markers in slot code point order"
    [
      Json.canonical_byte_sequence
        (jobj
           [
             ("record", jstr "evidence");
             ("tree", jstr "base");
             ("has-evidence", jbool false);
             ("import-count", jint 0);
           ]);
      Json.canonical_byte_sequence
        (jobj
           [
             ("record", jstr "evidence");
             ("tree", jstr "head");
             ("has-evidence", jbool true);
             ("import-count", jint 2);
           ]);
    ]
    (List.map Json.canonical_byte_sequence zero_test_with_ev);
  let duplicate_fc_ok =
    run_junit_node ~profiles ~trees:[ head ] ~tests:[] ~edges:[]
      ~imports:
        [
          import_record_json ~tree:"head" ~index:1
            ~reports:[ ("rep", "r.xml", "plain") ]
            ();
        ]
      ~file_contents:
        [
          file_content_json ~source:"rep" ~file:"r.xml"
            (Record.Found "<testsuite/>");
          file_content_json ~source:"rep" ~file:"r.xml"
            (Record.Found "<testsuite/>");
        ]
  in
  ignore
    (unwrap_run_ok "identical duplicate file-contents records are accepted"
       duplicate_fc_ok);
  let ph_out, ph_findings =
    unwrap_run_ok "placeholder piece and external/none edges in Junit_node"
      (run_junit_node ~profiles ~trees:[ head ]
         ~tests:
           [
             test_record_json ~tree:"head" ~test_id:"p.ts#1" ~file:"p.ts"
               [ [ `T "case "; `P "${n}" ] ];
           ]
         ~edges:
           [
             edge_record_json ~tree:"head" ~file:"p.ts" ~line:1 ~col:1
               ~source_kind:"test" ~source_id:"p.ts#1" ~cited_kind:"external"
               ~cited_id:"gh/42" ~subject:"p.ts@L1C1" ();
             edge_record_json ~tree:"head" ~file:"p.ts" ~line:2 ~col:1
               ~source_kind:"test" ~source_id:"p.ts#1" ~cited_kind:"none"
               ~subject:"p.ts@L2C1" ();
             edge_record_json ~tree:"head" ~file:"p.ts" ~line:3 ~col:1
               ~source_kind:"none" ~cited_kind:"none" ~subject:"p.ts@L3C1" ();
           ]
         ~imports:
           [
             import_record_json ~tree:"head" ~index:1
               ~reports:[ ("rep", "r.xml", "plain") ]
               ();
           ]
         ~file_contents:
           [
             file_content_json ~source:"rep" ~file:"r.xml"
               (Record.Found
                  "<testsuite><testcase name=\"case 99\"/></testsuite>");
             file_content_json ~source:"unused" ~file:"extra.xml"
               (Record.Found "<testsuite/>");
           ])
  in
  Alcotest.(check int)
    "no findings for passing placeholder test" 0 (List.length ph_findings);
  Alcotest.(check int)
    "evidence + 1 test outcome emitted" 2 (List.length ph_out)

(* @verifies junit#{read-report-file@r1, give-test-outcomes@r1, give-evidence-findings@r1, end-report-readings@r1}
   The test checks strict v3 schema decoding and fault handling on
   Junit_node.read_intents_node and Junit_node.node: invalid JSON records,
   extra members, invalid enclosing-suites relations and cycles, duplicate test
   IDs and import indices, unknown profiles and test IDs, conflicting
   file-contents, missing or non-regular report files, and resource limits. *)
let test_junit_node_faults () =
  let profiles = sample_profiles () in
  let head = slot "head" in
  let valid_test =
    test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts" [ [ `T "t" ] ]
  in
  let valid_import =
    import_record_json ~tree:"head" ~index:1
      ~reports:[ ("rep", "r.xml", "plain") ]
      ()
  in
  let valid_fc =
    file_content_json ~source:"rep" ~file:"r.xml"
      (Record.Found "<testsuite><testcase name=\"t\"/></testsuite>")
  in
  List.iter
    (fun (label, bad_imp) ->
      assert_invalid_input
        ("report-reads rejects " ^ label)
        (run_read_intents_node ~trees:[ head ] ~imports:[ bad_imp ]);
      assert_invalid_input ("junit rejects " ^ label)
        (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ]
           ~edges:[] ~imports:[ bad_imp ] ~file_contents:[ valid_fc ]))
    [
      ("non-object import", jstr "bad");
      ( "missing reports",
        jobj [ ("tree", jstr "head"); ("import-index", jint 1) ] );
      ( "extra member on import",
        jobj
          [
            ("tree", jstr "head");
            ("import-index", jint 1);
            ( "reports",
              jarr
                [
                  jobj
                    [
                      ("source", jstr "rep");
                      ("path", jstr "r.xml");
                      ("profile", jstr "plain");
                    ];
                ] );
            ("extra", jint 1);
          ] );
      ("empty reports", import_record_json ~tree:"head" ~index:1 ~reports:[] ());
      ( "import-index 0",
        import_record_json ~tree:"head" ~index:0
          ~reports:[ ("rep", "r.xml", "plain") ]
          () );
      ( "bad source slot",
        import_record_json ~tree:"head" ~index:1
          ~reports:[ ("bad/slot", "r.xml", "plain") ]
          () );
      ( "bad report path",
        import_record_json ~tree:"head" ~index:1
          ~reports:[ ("rep", "../r.xml", "plain") ]
          () );
      ( "extra member on report entry",
        jobj
          [
            ("tree", jstr "head");
            ("import-index", jint 1);
            ( "reports",
              jarr
                [
                  jobj
                    [
                      ("source", jstr "rep");
                      ("path", jstr "r.xml");
                      ("profile", jstr "plain");
                      ("x", jint 0);
                    ];
                ] );
          ] );
      ( "narrowing report 0",
        import_record_json ~tree:"head" ~index:1
          ~reports:[ ("rep", "r.xml", "plain") ]
          ~narrowing:[ (0, 1, "a.ts#1") ]
          () );
      ( "narrowing result 0",
        import_record_json ~tree:"head" ~index:1
          ~reports:[ ("rep", "r.xml", "plain") ]
          ~narrowing:[ (1, 0, "a.ts#1") ]
          () );
      ( "duplicate narrowing triples",
        import_record_json ~tree:"head" ~index:1
          ~reports:[ ("rep", "r.xml", "plain") ]
          ~narrowing:[ (1, 1, "a.ts#1"); (1, 1, "a.ts#1") ]
          () );
    ];
  List.iter
    (fun (label, bad_tests) ->
      assert_invalid_input
        ("junit rejects test: " ^ label)
        (run_junit_node ~profiles ~trees:[ head ] ~tests:bad_tests ~edges:[]
           ~imports:[] ~file_contents:[]))
    [
      ("non-object test", [ jint 1 ]);
      ( "bad test kind",
        [
          test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
            ~kind:"case"
            [ [ `T "t" ] ];
        ] );
      ( "empty test name",
        [ test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts" [] ] );
      ( "inverted positions",
        [
          test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts" ~line:5
            ~col:3 ~end_line:2 ~end_col:1
            [ [ `T "t" ] ];
        ] );
      ("duplicate test-id", [ valid_test; valid_test ]);
      ( "enclosing unknown test",
        [
          test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
            ~enclosing_suites:[ "a.ts#99" ]
            [ [ `T "t" ] ];
        ] );
      ( "enclosing self",
        [
          test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
            ~kind:"test suite" ~enclosing_suites:[ "a.ts#1" ]
            [ [ `T "s" ] ];
        ] );
      ( "enclosing non-suite",
        [
          valid_test;
          test_record_json ~tree:"head" ~test_id:"a.ts#2" ~file:"a.ts"
            ~enclosing_suites:[ "a.ts#1" ]
            [ [ `T "u" ] ];
        ] );
      ( "enclosing suite in other file",
        [
          test_record_json ~tree:"head" ~test_id:"b.ts#1" ~file:"b.ts"
            ~kind:"test suite"
            [ [ `T "s" ] ];
          test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
            ~enclosing_suites:[ "b.ts#1" ]
            [ [ `T "t" ] ];
        ] );
      ( "duplicate in enclosing-suites",
        [
          test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
            ~kind:"test suite"
            [ [ `T "s" ] ];
          test_record_json ~tree:"head" ~test_id:"a.ts#2" ~file:"a.ts"
            ~enclosing_suites:[ "a.ts#1"; "a.ts#1" ]
            [ [ `T "t" ] ];
        ] );
      ( "enclosing cycle",
        [
          test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
            ~kind:"test suite" ~enclosing_suites:[ "a.ts#2" ]
            [ [ `T "s1" ] ];
          test_record_json ~tree:"head" ~test_id:"a.ts#2" ~file:"a.ts"
            ~kind:"test suite" ~enclosing_suites:[ "a.ts#1" ]
            [ [ `T "s2" ] ];
        ] );
    ];
  assert_invalid_input "duplicate import-index in same tree"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ] ~edges:[]
       ~imports:[ valid_import; valid_import ]
       ~file_contents:[ valid_fc ]);
  assert_invalid_input "unknown profile name"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ] ~edges:[]
       ~imports:
         [
           import_record_json ~tree:"head" ~index:1
             ~reports:[ ("rep", "r.xml", "no-such") ]
             ();
         ]
       ~file_contents:[ valid_fc ]);
  assert_invalid_input "narrowing names unknown test-id"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ] ~edges:[]
       ~imports:
         [
           import_record_json ~tree:"head" ~index:1
             ~reports:[ ("rep", "r.xml", "plain") ]
             ~narrowing:[ (1, 1, "ghost#1") ]
             ();
         ]
       ~file_contents:[ valid_fc ]);
  assert_invalid_input "invalid narrowing removes only linked test"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ] ~edges:[]
       ~imports:
         [
           import_record_json ~tree:"head" ~index:1
             ~reports:[ ("rep", "r.xml", "plain") ]
             ~narrowing:[ (1, 1, "a.ts#1") ]
             ();
         ]
       ~file_contents:[ valid_fc ]);
  assert_invalid_input "edge of source-kind test names unknown source-id"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ]
       ~edges:
         [
           edge_record_json ~tree:"head" ~file:"a.ts" ~source_kind:"test"
             ~source_id:"unknown#1" ~cited_kind:"declared"
             ~cited_id:"req:00000000000000000000000000000001"
             ~cited_item_kind:"req" ~subject:"a.ts@L1C1" ();
         ]
       ~imports:[] ~file_contents:[]);
  assert_invalid_input "edge of source-kind test lacks source-id"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ]
       ~edges:
         [
           edge_record_json ~tree:"head" ~file:"a.ts" ~source_kind:"test"
             ~cited_kind:"declared"
             ~cited_id:"req:00000000000000000000000000000001"
             ~cited_item_kind:"req" ~subject:"a.ts@L1C1" ();
         ]
       ~imports:[] ~file_contents:[]);
  assert_invalid_input "edge cited-kind declared without cited-id"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ]
       ~edges:
         [
           edge_record_json ~tree:"head" ~file:"a.ts" ~source_kind:"test"
             ~source_id:"a.ts#1" ~cited_kind:"declared" ~cited_item_kind:"req"
             ~subject:"a.ts@L1C1" ();
         ]
       ~imports:[] ~file_contents:[]);
  assert_invalid_input "edge cited-kind none with cited-id"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ]
       ~edges:
         [
           edge_record_json ~tree:"head" ~file:"a.ts" ~source_kind:"test"
             ~source_id:"a.ts#1" ~cited_kind:"none" ~cited_id:"gh/1"
             ~subject:"a.ts@L1C1" ();
         ]
       ~imports:[] ~file_contents:[]);
  assert_invalid_input "edge cited-kind external with cited-item-kind"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ]
       ~edges:
         [
           edge_record_json ~tree:"head" ~file:"a.ts" ~source_kind:"test"
             ~source_id:"a.ts#1" ~cited_kind:"external" ~cited_id:"gh/1"
             ~cited_item_kind:"req" ~subject:"a.ts@L1C1" ();
         ]
       ~imports:[] ~file_contents:[]);
  assert_invalid_input "conflicting file-contents for same (source, path)"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ] ~edges:[]
       ~imports:[ valid_import ]
       ~file_contents:
         [
           file_content_json ~source:"rep" ~file:"r.xml"
             (Record.Found "<testsuite/>");
           file_content_json ~source:"rep" ~file:"r.xml"
             (Record.Found "<testsuites/>");
         ]);
  assert_missing_part "missing file-contents for report"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ] ~edges:[]
       ~imports:[ valid_import ] ~file_contents:[]);
  List.iter
    (fun (label, st) ->
      assert_missing_part
        ("non-regular file-contents: " ^ label)
        (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ]
           ~edges:[] ~imports:[ valid_import ]
           ~file_contents:[ file_content_json ~source:"rep" ~file:"r.xml" st ]))
    [
      ("No_file", Record.No_file);
      ("Symbolic_link", Record.Symbolic_link);
      ("Not_a_regular_file", Record.Not_a_regular_file);
    ];
  assert_resource_limit "Number_size limit becomes Run_fault.Resource_limit"
    (run_junit_node ~profiles ~trees:[ head ] ~tests:[ valid_test ] ~edges:[]
       ~imports:[ valid_import ]
       ~file_contents:
         [
           file_content_json ~source:"rep" ~file:"r.xml"
             (Record.Found
                "<testsuite><testcase name=\"t\" \
                 time=\"99999999999999999\"/></testsuite>");
         ]);
  assert_resource_limit "Pattern_test limit becomes Run_fault.Resource_limit"
    (run_junit_node ~profiles ~trees:[ head ]
       ~tests:
         [
           test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
             [ [ `T (String.make 40 'a' ^ "c") ] ];
         ]
       ~edges:[]
       ~imports:
         [
           import_record_json ~tree:"head" ~index:1
             ~reports:[ ("rep", "r.xml", "evil") ]
             ();
         ]
       ~file_contents:[ valid_fc ])

let shuffle_with_perm perm xs =
  let arr = Array.of_list xs in
  let keyed =
    Array.mapi (fun i x -> (List.nth perm (i mod List.length perm), i, x)) arr
  in
  Array.sort
    (fun (k1, i1, _) (k2, i2, _) ->
      match Int.compare k1 k2 with 0 -> Int.compare i1 i2 | c -> c)
    keyed;
  Array.to_list (Array.map (fun (_, _, x) -> x) keyed)

let prop_junit_node_permutation =
  let profiles = sample_profiles () in
  let head = slot "head" in
  let base = slot "base" in
  let tests =
    [
      test_record_json ~tree:"head" ~test_id:"src/a.ts#1" ~file:"src/a.ts"
        ~kind:"test suite" ~line:1 ~col:1 ~end_line:10 ~end_col:2
        [ [ `T "suite" ] ];
      test_record_json ~tree:"head" ~test_id:"src/a.ts#2" ~file:"src/a.ts"
        ~line:2 ~col:3 ~end_line:4 ~end_col:4 ~enclosing_suites:[ "src/a.ts#1" ]
        [ [ `T "suite" ]; [ `T "t1" ] ];
      test_record_json ~tree:"head" ~test_id:"src/a.ts#3" ~file:"src/a.ts"
        ~line:5 ~col:3 ~end_line:7 ~end_col:4 ~enclosing_suites:[ "src/a.ts#1" ]
        [ [ `T "suite" ]; [ `T "t2" ] ];
      test_record_json ~tree:"head" ~test_id:"lib/a.ts#1" ~file:"lib/a.ts"
        ~line:3 ~col:1 ~end_line:4 ~end_col:5
        [ [ `T "dup" ] ];
      test_record_json ~tree:"head" ~test_id:"src/a.ts#4" ~file:"src/a.ts"
        ~line:8 ~col:1 ~end_line:9 ~end_col:5
        [ [ `T "dup" ] ];
      test_record_json ~tree:"base" ~test_id:"src/a.ts#1" ~file:"src/a.ts"
        ~line:1 ~col:1 ~end_line:2 ~end_col:5
        [ [ `T "only_base" ] ];
    ]
  in
  let edges =
    [
      edge_record_json ~tree:"head" ~file:"src/a.ts" ~line:1 ~col:1
        ~source_kind:"test" ~source_id:"src/a.ts#1" ~cited_kind:"declared"
        ~cited_id:"req:00000000000000000000000000000001" ~cited_item_kind:"req"
        ~subject:"src/a.ts@L1C1" ();
      edge_record_json ~tree:"head" ~file:"src/a.ts" ~line:5 ~col:3
        ~source_kind:"test" ~source_id:"src/a.ts#3" ~cited_kind:"declared"
        ~cited_id:"schema:00000000000000000000000000000001"
        ~cited_item_kind:"schema" ~subject:"src/a.ts@L5C3" ();
      edge_record_json ~tree:"base" ~file:"src/a.ts" ~line:1 ~col:1
        ~source_kind:"test" ~source_id:"src/a.ts#1" ~cited_kind:"declared"
        ~cited_id:"req:00000000000000000000000000000002" ~cited_item_kind:"req"
        ~subject:"src/a.ts@L1C1" ();
    ]
  in
  let imports =
    [
      import_record_json ~tree:"head" ~index:1
        ~reports:[ ("rep", "r1.xml", "plain") ]
        ();
      import_record_json ~tree:"head" ~index:2
        ~reports:[ ("rep", "r2.xml", "plain") ]
        ();
      import_record_json ~tree:"base" ~index:1
        ~reports:[ ("rep", "r3.xml", "plain") ]
        ();
    ]
  in
  let file_contents =
    [
      file_content_json ~source:"rep" ~file:"r1.xml"
        (Record.Found
           "<testsuite><testcase name=\"suite &gt; t1\"/><testcase \
            name=\"dup\"/></testsuite>");
      file_content_json ~source:"rep" ~file:"r2.xml"
        (Record.Found
           "<testsuite><testcase name=\"suite &gt; \
            t2\"><failure/></testcase></testsuite>");
      file_content_json ~source:"rep" ~file:"r3.xml"
        (Record.Found "<testsuite><testcase name=\"only_base\"/></testsuite>");
    ]
  in
  let baseline =
    lazy
      (let o, f =
         unwrap_run_ok "baseline run"
           (run_junit_node ~profiles ~trees:[ head; base ] ~tests ~edges
              ~imports ~file_contents)
       in
       let i =
         unwrap_run_ok "baseline intents"
           (run_read_intents_node ~trees:[ head; base ] ~imports)
       in
       (o, f, i))
  in
  let key_list_gen = Gen.list_size (Gen.return 8) (Gen.int_range 0 1000) in
  property ~count:100
    ~name:"Junit_node outputs are invariant under input record permutations"
    ~print:(fun _ -> "permutation")
    (Gen.quad key_list_gen key_list_gen key_list_gen key_list_gen)
    (fun (p1, p2, p3, p4) ->
      let baseline_outcomes, baseline_findings, baseline_intents =
        Lazy.force baseline
      in
      let outs, finds =
        unwrap_run_ok "permuted run"
          (run_junit_node ~profiles ~trees:[ base; head ]
             ~tests:(shuffle_with_perm p1 tests)
             ~edges:(shuffle_with_perm p2 edges)
             ~imports:(shuffle_with_perm p3 imports)
             ~file_contents:(shuffle_with_perm p4 file_contents))
      in
      let intents =
        unwrap_ok "permuted intents"
          (run_read_intents_node ~trees:[ base; head ]
             ~imports:(shuffle_with_perm p3 imports))
      in
      List.map Json.canonical_byte_sequence outs
      = List.map Json.canonical_byte_sequence baseline_outcomes
      && List.length finds = List.length baseline_findings
      && List.for_all2 Finding_parts.equal finds baseline_findings
      && List.map
           (fun r -> Json.canonical_byte_sequence (Record.to_json r))
           intents
         = List.map
             (fun r -> Json.canonical_byte_sequence (Record.to_json r))
             baseline_intents)

let req_id = "req:00000000000000000000000000000001"

let run_direct node inputs =
  match node with
  | Node.Transform (module M) ->
      let emitted = ref [] in
      let emit stream record =
        emitted := (Stream_name.to_string stream, record) :: !emitted
      in
      let result =
        Result.bind (M.init ()) (fun state ->
            Result.bind
              (List.fold_left
                 (fun acc (name, record) ->
                   Result.bind acc (fun state ->
                       M.on_record state ~stream:(stream name) record ~emit))
                 (Ok state) inputs)
              (fun state -> M.finish state ~emit))
      in
      (result, List.rev !emitted)
  | Node.Discovery _ | Node.Byte_reader _ ->
      Alcotest.fail "expected a transform node"

let run_junit_graph ~profiles ~trees ~tests ~edges ~imports ~file_contents =
  let outcomes = ref [] and findings = ref [] in
  let g =
    unwrap_ok "junit graph with collectors"
      (Graph.make
         ~streams:
           [
             (stream "tests", Stream_kind.Json_value);
             (stream "edges", Stream_kind.Json_value);
             (stream "report-imports", Stream_kind.Json_value);
             (stream "file-contents", Stream_kind.File_content);
             (stream "test-outcomes", Stream_kind.Json_value);
             (stream "raw-findings", Stream_kind.Finding);
           ]
         ~sources:
           [
             stream "tests";
             stream "edges";
             stream "report-imports";
             stream "file-contents";
           ]
         [
           Junit_node.node profiles ~trees;
           collector_node ~name:"collect-outcomes"
             ~inputs:[ stream "test-outcomes" ]
             outcomes;
           collector_node ~name:"collect-findings"
             ~inputs:[ stream "raw-findings" ]
             findings;
         ])
  in
  let result =
    Posix_run.run g
      ~sources:
        [
          (stream "tests", tests);
          (stream "edges", edges);
          (stream "report-imports", imports);
          (stream "file-contents", file_contents);
        ]
      ~slots:[] ~store:None
  in
  (Result.map ignore result, List.length !outcomes, List.length !findings)

let json_text j =
  match Json.Decode.run Json.Decode.string j with
  | Ok t -> Text.encode t
  | Error _ -> Json.canonical_byte_sequence j

let member key j = unwrap_some key (Set_vectors.member_opt key j)

let record_tree = function
  | Record.Json j -> json_text (member "tree" j)
  | Record.Finding f ->
      Text.encode
        (Slot_name.to_text (unwrap_some "tree" (Finding_parts.tree f)))
  | _ -> Alcotest.fail "unexpected record kind"

let test_outcome_record outcomes id =
  unwrap_some
    ("outcome record of " ^ id)
    (List.find_opt
       (fun j ->
         String.equal (json_text (member "record" j)) "test"
         && String.equal (json_text (member "test-id" j)) id)
       outcomes)

let outcome_word outcomes id =
  json_text (member "outcome" (test_outcome_record outcomes id))

let first_source outcomes id =
  match member "sources" (test_outcome_record outcomes id) with
  | Json.Array (s :: _) -> s
  | _ -> Alcotest.failf "the test %s has no source" id

let invalid_detail msg = function
  | Error (Run_fault.Invalid_input { detail; _ }) -> detail
  | Error e ->
      Alcotest.failf "%s: expected Invalid_input, got %s" msg (show_run_fault e)
  | Ok _ -> Alcotest.failf "%s: expected Invalid_input, got Ok" msg

let one_test ?(tree = "head") ?(id = "a.ts#1") ?(file = "a.ts") name =
  test_record_json ~tree ~test_id:id ~file [ [ `T name ] ]

let one_import ?(tree = "head") ?(index = 1) ?narrowing reports =
  import_record_json ~tree ~index ~reports ?narrowing ()

let found_report cases =
  Record.Found ("<testsuite>" ^ String.concat "" cases ^ "</testsuite>")

let passing_case name = Printf.sprintf "<testcase name=\"%s\"/>" name

let failing_case name =
  Printf.sprintf "<testcase name=\"%s\"><failure/></testcase>" name

(* @verifies junit#{give-test-outcomes@r1, give-evidence-findings@r1, isolate-tree-evidence@r1, write-no-import-after-read-error@r1}
   The test runs the node junit over two tree slots and checks that it emits
   the records of both slots, in slot order, only when both slots succeed. A
   missing report file or an invalid narrowing in one slot gives a run fault,
   and neither the emit function nor the collectors of the graph receive any
   record of the other slot. *)
let test_junit_node_all_or_nothing () =
  let profiles = sample_profiles () in
  let tree_inputs tree source ?narrowing () =
    [
      ("tests", Record.json (one_test ~tree "t"));
      ( "edges",
        Record.json
          (edge_record_json ~tree ~file:"a.ts" ~source_kind:"test"
             ~source_id:"a.ts#1" ~cited_kind:"declared" ~cited_id:req_id
             ~cited_item_kind:"req" ~subject:"a.ts@L1C1" ()) );
      ( "report-imports",
        Record.json (one_import ~tree ?narrowing [ (source, "r.xml", "plain") ])
      );
    ]
  in
  let failing = found_report [ failing_case "t" ] in
  let content source =
    ( "file-contents",
      Record.file_content ~source:(slot source) (path "r.xml") failing )
  in
  let node () = Junit_node.node profiles ~trees:[ slot "head"; slot "base" ] in
  let result, emitted =
    run_direct (node ())
      (tree_inputs "base" "rep-base" ()
      @ tree_inputs "head" "rep-head" ()
      @ [ content "rep-base"; content "rep-head" ])
  in
  unwrap_run_ok "two trees succeed" result;
  Alcotest.(check (list (pair string string)))
    "both trees emit in slot order"
    [
      ("test-outcomes", "base");
      ("test-outcomes", "base");
      ("raw-findings", "base");
      ("test-outcomes", "head");
      ("test-outcomes", "head");
      ("raw-findings", "head");
    ]
    (List.map (fun (stream, record) -> (stream, record_tree record)) emitted);
  let result, emitted =
    run_direct (node ())
      (tree_inputs "base" "rep-base" ()
      @ tree_inputs "head" "rep-head" ()
      @ [ content "rep-base" ])
  in
  assert_missing_part "head has no report file" result;
  Alcotest.(check int)
    "a missing part in head emits nothing of base" 0 (List.length emitted);
  let result, emitted =
    run_direct (node ())
      (tree_inputs "base" "rep-base" ()
      @ tree_inputs "head" "rep-head" ~narrowing:[ (1, 1, "a.ts#1") ] ()
      @ [ content "rep-base"; content "rep-head" ])
  in
  assert_invalid_input "head has an invalid narrowing" result;
  Alcotest.(check int)
    "an invalid narrowing in head emits nothing of base" 0 (List.length emitted);
  let json_of inputs name =
    List.filter_map
      (fun (n, r) ->
        if String.equal n name then
          match r with Record.Json j -> Some j | _ -> None
        else None)
      inputs
  in
  let inputs =
    tree_inputs "base" "rep-base" () @ tree_inputs "head" "rep-head" ()
  in
  let result, outcome_count, finding_count =
    run_junit_graph ~profiles
      ~trees:[ slot "base"; slot "head" ]
      ~tests:(json_of inputs "tests") ~edges:(json_of inputs "edges")
      ~imports:(json_of inputs "report-imports")
      ~file_contents:
        [ file_content_json ~source:"rep-base" ~file:"r.xml" failing ]
  in
  assert_missing_part "graph run with a missing head report" result;
  Alcotest.(check (pair int int))
    "the collectors of test-outcomes and raw-findings receive nothing" (0, 0)
    (outcome_count, finding_count);
  let result, outcome_count, finding_count =
    run_junit_graph ~profiles
      ~trees:[ slot "base"; slot "head" ]
      ~tests:(json_of inputs "tests") ~edges:(json_of inputs "edges")
      ~imports:(json_of inputs "report-imports")
      ~file_contents:
        [
          file_content_json ~source:"rep-base" ~file:"r.xml" failing;
          file_content_json ~source:"rep-head" ~file:"r.xml" failing;
        ]
  in
  unwrap_run_ok "graph run with both reports" result;
  Alcotest.(check (pair int int))
    "the collectors receive the records of both trees" (4, 2)
    (outcome_count, finding_count)

(* @verifies junit#{read-report-file@r1, isolate-tree-evidence@r1}
   The test checks that the nodes report-reads and junit refuse a report
   entry whose profile is not a segment, also in a record of a tree slot that
   the node does not evaluate, that both nodes refuse a record of another
   stream, and that the node junit refuses a record of the wrong kind. *)
let test_junit_node_input_checks () =
  let profiles = sample_profiles () in
  let head = slot "head" in
  List.iter
    (fun profile ->
      let bad tree = one_import ~tree [ ("rep", "r.xml", profile) ] in
      assert_invalid_input
        ("report-reads refuses the profile " ^ profile)
        (run_read_intents_node ~trees:[ head ] ~imports:[ bad "head" ]);
      assert_invalid_input
        ("report-reads refuses the profile " ^ profile ^ " in another tree")
        (run_read_intents_node ~trees:[ head ] ~imports:[ bad "other" ]);
      assert_invalid_input
        ("junit refuses the profile " ^ profile)
        (run_junit_node ~profiles ~trees:[ head ] ~tests:[] ~edges:[]
           ~imports:[ bad "head" ]
           ~file_contents:[]);
      assert_invalid_input
        ("junit refuses the profile " ^ profile ^ " in another tree")
        (run_junit_node ~profiles ~trees:[ head ] ~tests:[] ~edges:[]
           ~imports:[ bad "other" ]
           ~file_contents:[]))
    [ ""; "bad/prof"; "a b" ];
  ignore
    (unwrap_run_ok "a valid profile in another tree is ignored"
       (run_junit_node ~profiles ~trees:[ head ] ~tests:[] ~edges:[]
          ~imports:[ one_import ~tree:"other" [ ("rep", "r.xml", "nothing") ] ]
          ~file_contents:[]));
  let json = Record.json (one_test "t") in
  let content =
    Record.file_content ~source:head (path "r.xml") Record.No_file
  in
  List.iter
    (fun (label, node, inputs) ->
      assert_invalid_input label (fst (run_direct node inputs)))
    [
      ( "report-reads refuses a record of another stream",
        Junit_node.read_intents_node ~trees:[ head ],
        [ ("tests", json) ] );
      ( "junit refuses a record of another stream",
        Junit_node.node profiles ~trees:[ head ],
        [ ("read-intents", json) ] );
      ( "junit refuses a file content on tests",
        Junit_node.node profiles ~trees:[ head ],
        [ ("tests", content) ] );
      ( "junit refuses a JSON value on file-contents",
        Junit_node.node profiles ~trees:[ head ],
        [ ("file-contents", json) ] );
    ]

(* @verifies junit#{read-report-file@r1, give-test-outcomes@r1}
   The test checks the optional report sources of the node junit. With report
   sources, the node keeps only the file contents of those sources: it ignores
   two different records of one path of another source, and an import that
   names another source has no report file. Without report sources, the node
   keeps every file content. *)
let test_junit_node_report_sources () =
  let profiles = sample_profiles () in
  let head = slot "head" in
  let passing = found_report [ passing_case "t" ] in
  let conflicting =
    [
      file_content_json ~source:"head" ~file:"a.ts" (Record.Found "x");
      file_content_json ~source:"head" ~file:"a.ts" (Record.Found "y");
    ]
  in
  let run ?report_sources source file_contents =
    run_junit_node_sources ~report_sources ~profiles ~trees:[ head ]
      ~tests:[ one_test "t" ]
      ~edges:[]
      ~imports:[ one_import [ (source, "r.xml", "plain") ] ]
      ~file_contents
  in
  let outcomes, _ =
    unwrap_run_ok "report sources ignore other sources"
      (run
         ~report_sources:[ slot "base"; slot "rep" ]
         "rep"
         (file_content_json ~source:"rep" ~file:"r.xml" passing :: conflicting))
  in
  Alcotest.(check string)
    "the report of a report source counts" "passed"
    (outcome_word outcomes "a.ts#1");
  assert_invalid_input "report sources keep conflicts of a report source"
    (run
       ~report_sources:[ slot "rep" ]
       "rep"
       [
         file_content_json ~source:"rep" ~file:"r.xml" passing;
         file_content_json ~source:"rep" ~file:"r.xml" Record.No_file;
       ]);
  assert_missing_part "an import of another source has no report file"
    (run
       ~report_sources:[ slot "rep" ]
       "other"
       [ file_content_json ~source:"other" ~file:"r.xml" passing ]);
  assert_invalid_input "without report sources every conflict counts"
    (run "rep"
       (file_content_json ~source:"rep" ~file:"r.xml" passing :: conflicting));
  let outcomes, _ =
    unwrap_run_ok "without report sources every source counts"
      (run "other" [ file_content_json ~source:"other" ~file:"r.xml" passing ])
  in
  Alcotest.(check string)
    "the report of any source counts" "passed"
    (outcome_word outcomes "a.ts#1")

(* @verifies junit#{read-report-file@r1, give-test-outcomes@r1, give-evidence-findings@r1}
   The test checks file-content duplicates, tests of other slots, suites
   nested two deep, an unreadable report, an edge of another kind than
   verifies, the import index in the message of an invalid narrowing, and
   the order of narrowing triples that differ in report, result, and test. *)
let test_junit_node_records () =
  let profiles = sample_profiles () in
  let head = slot "head" in
  let passing = found_report [ passing_case "t" ] in
  let run ?(tests = [ one_test "t" ]) ?(edges = [])
      ?(imports = [ one_import [ ("rep", "r.xml", "plain") ] ]) file_contents =
    run_junit_node ~profiles ~trees:[ head ] ~tests ~edges ~imports
      ~file_contents
  in
  let outcomes, _ =
    unwrap_run_ok "two equal found records"
      (run
         [
           file_content_json ~source:"rep" ~file:"r.xml" passing;
           file_content_json ~source:"rep" ~file:"r.xml" passing;
         ])
  in
  Alcotest.(check string)
    "two equal found records count once" "passed"
    (outcome_word outcomes "a.ts#1");
  assert_missing_part "two equal no-file records do not conflict"
    (run
       [
         file_content_json ~source:"rep" ~file:"r.xml" Record.No_file;
         file_content_json ~source:"rep" ~file:"r.xml" Record.No_file;
       ]);
  assert_invalid_input "a found record and a no-file record conflict"
    (run
       [
         file_content_json ~source:"rep" ~file:"r.xml" passing;
         file_content_json ~source:"rep" ~file:"r.xml" Record.No_file;
       ]);
  assert_invalid_input "a symbolic link and a non-regular file conflict"
    (run
       [
         file_content_json ~source:"rep" ~file:"r.xml" Record.Symbolic_link;
         file_content_json ~source:"rep" ~file:"r.xml" Record.Not_a_regular_file;
       ]);
  let outcomes, _ =
    unwrap_run_ok "tests of another slot"
      (run
         ~tests:
           [
             one_test "t"; one_test ~tree:"base" "t"; one_test ~tree:"base" "t";
           ]
         [ file_content_json ~source:"rep" ~file:"r.xml" passing ])
  in
  Alcotest.(check (list string))
    "only the records of head" [ "head"; "head" ]
    (List.map (fun j -> json_text (member "tree" j)) outcomes);
  let nested =
    [
      test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts"
        ~kind:"test suite"
        [ [ `T "outer" ] ];
      test_record_json ~tree:"head" ~test_id:"a.ts#2" ~file:"a.ts"
        ~kind:"test suite" ~enclosing_suites:[ "a.ts#1" ]
        [ [ `T "outer" ]; [ `T "inner" ] ];
      test_record_json ~tree:"head" ~test_id:"a.ts#3" ~file:"a.ts"
        ~enclosing_suites:[ "a.ts#2"; "a.ts#1" ]
        [ [ `T "outer" ]; [ `T "inner" ]; [ `T "t" ] ];
    ]
  in
  let outcomes, _ =
    unwrap_run_ok "suites nested two deep"
      (run ~tests:nested
         [
           file_content_json ~source:"rep" ~file:"r.xml"
             (found_report [ passing_case "outer &gt; inner &gt; t" ]);
         ])
  in
  Alcotest.(check (list string))
    "each level passes"
    [ "passed"; "passed"; "passed" ]
    (List.map (outcome_word outcomes) [ "a.ts#1"; "a.ts#2"; "a.ts#3" ]);
  let outcomes, _ =
    unwrap_run_ok "an unreadable report"
      (run
         [ file_content_json ~source:"rep" ~file:"r.xml" (Record.Found "<a") ])
  in
  Alcotest.(check string)
    "an unreadable report runs no test" "not run"
    (outcome_word outcomes "a.ts#1");
  Alcotest.(check string)
    "the file of an unreadable report" "unreadable"
    (match member "files" (first_source outcomes "a.ts#1") with
    | Json.Array [ file ] -> json_text (member "reading" file)
    | _ -> Alcotest.fail "expected one file");
  let _, findings =
    unwrap_run_ok "an edge that cites"
      (run
         ~edges:
           [
             edge_record_json ~tree:"head" ~kind:"cites" ~file:"a.ts"
               ~source_kind:"test" ~source_id:"a.ts#1" ~cited_kind:"declared"
               ~cited_id:req_id ~cited_item_kind:"req" ~subject:"a.ts@L1C1" ();
           ]
         [
           file_content_json ~source:"rep" ~file:"r.xml"
             (found_report [ failing_case "t" ]);
         ])
  in
  Alcotest.(check int)
    "an edge that cites gives no finding" 0 (List.length findings);
  Alcotest.(check string)
    "the message names the import index of the invalid narrowing"
    "the narrowing of import 8 of the tree head is not valid"
    (invalid_detail "invalid second import"
       (run
          ~imports:
            [
              one_import ~index:3 [ ("rep", "r.xml", "plain") ];
              one_import ~index:8
                ~narrowing:[ (1, 1, "a.ts#1") ]
                [ ("rep", "r.xml", "plain") ];
            ]
          [ file_content_json ~source:"rep" ~file:"r.xml" passing ]));
  let three =
    [
      one_test ~id:"a.ts#1" "x";
      one_test ~id:"b.ts#1" ~file:"b.ts" "x";
      one_test ~id:"c.ts#1" ~file:"c.ts" "x";
    ]
  in
  let outcomes, _ =
    unwrap_run_ok "narrowing triples in three orders"
      (run ~tests:three
         ~imports:
           [
             one_import
               ~narrowing:
                 [
                   (2, 1, "a.ts#1");
                   (1, 2, "b.ts#1");
                   (1, 1, "b.ts#1");
                   (1, 1, "a.ts#1");
                 ]
               [ ("rep", "r1.xml", "plain"); ("rep", "r2.xml", "plain") ];
           ]
         [
           file_content_json ~source:"rep" ~file:"r1.xml"
             (found_report [ passing_case "x"; passing_case "x" ]);
           file_content_json ~source:"rep" ~file:"r2.xml"
             (found_report [ passing_case "x" ]);
         ])
  in
  let triple report result id =
    jobj
      [ ("report", jint report); ("result", jint result); ("test-id", jstr id) ]
  in
  List.iter
    (fun (id, expected) ->
      Alcotest.(check string)
        ("the sorted narrowing of " ^ id)
        (Json.canonical_byte_sequence (jarr expected))
        (Json.canonical_byte_sequence
           (member "narrowing" (first_source outcomes id))))
    [
      ("a.ts#1", [ triple 1 1 "a.ts#1"; triple 2 1 "a.ts#1" ]);
      ("b.ts#1", [ triple 1 1 "b.ts#1"; triple 1 2 "b.ts#1" ]);
      ("c.ts#1", []);
    ]

(* @verifies junit#{read-report-file@r1, give-evidence-findings@r1}
   The test checks that the node junit refuses an edges record whose target is
   not a name, pin, or ext content ID, whose source members do not agree with
   its source kind, or whose cited content ID is not a declared item of its
   cited item kind, and that it refuses a code slice that is not a slice and a
   name piece that holds neither or both of its members. It also checks that
   every valid source kind and cited item kind decodes, and that only a cited
   requirement or schema gives a finding. *)
let test_junit_node_edge_checks () =
  let profiles = sample_profiles () in
  let head = slot "head" in
  let failing =
    file_content_json ~source:"rep" ~file:"r.xml"
      (found_report [ failing_case "t" ])
  in
  let run ?(tests = [ one_test "t" ]) edges =
    run_junit_node ~profiles ~trees:[ head ] ~tests ~edges
      ~imports:[ one_import [ ("rep", "r.xml", "plain") ] ]
      ~file_contents:[ failing ]
  in
  let edge ?target ?(source_kind = "test") ?source_id ?source_parent_id
      ?(cited_kind = "declared") ?(cited_id = req_id) ?(cited_item_kind = "req")
      ?(subject = "a.ts@L1C1") () =
    let cited_id, cited_item_kind =
      match cited_kind with
      | "declared" -> (Some cited_id, Some cited_item_kind)
      | "external" -> (Some cited_id, None)
      | _ -> (None, None)
    in
    edge_record_json ~tree:"head" ~file:"a.ts" ?target ~source_kind ?source_id
      ?source_parent_id ~cited_kind ?cited_id ?cited_item_kind ~subject ()
  in
  let id kind = kind ^ ":00000000000000000000000000000002" in
  List.iter
    (fun (label, e) -> assert_invalid_input label (run [ e ]))
    [
      ( "a target of a declared item",
        edge ~target:(id "req") ~source_id:"a.ts#1" () );
      ( "a target of no object kind",
        edge ~target:(id "task") ~source_id:"a.ts#1" () );
      ( "a target that is no content ID",
        edge ~target:"name:1" ~source_id:"a.ts#1" () );
      ("declared without source-id", edge ~source_kind:"declared" ());
      ( "declared with source-parent-id",
        edge ~source_kind:"declared" ~source_id:(id "req")
          ~source_parent_id:(id "req") () );
      ( "declared with a source-id that is no content ID",
        edge ~source_kind:"declared" ~source_id:"a.ts#1" () );
      ( "example without source-parent-id",
        edge ~source_kind:"example" ~source_id:(id "example") () );
      ( "example without source-id",
        edge ~source_kind:"example" ~source_parent_id:(id "req") () );
      ( "example with a source-id that is no content ID",
        edge ~source_kind:"example" ~source_id:"x" ~source_parent_id:(id "req")
          () );
      ("site with source-id", edge ~source_kind:"site" ~source_id:(id "req") ());
      ( "site with source-parent-id",
        edge ~source_kind:"site" ~source_parent_id:(id "req") () );
      ( "test with source-parent-id",
        edge ~source_id:"a.ts#1" ~source_parent_id:(id "req") () );
      ("none with source-id", edge ~source_kind:"none" ~source_id:"a.ts#1" ());
      ( "none with source-parent-id",
        edge ~source_kind:"none" ~source_parent_id:(id "req") () );
      ( "a cited-id that is no content ID",
        edge ~source_id:"a.ts#1" ~cited_id:"req-1" () );
      ( "a cited-id of another kind",
        edge ~source_id:"a.ts#1" ~cited_id:(id "schema") () );
      ( "a cited-id of no object kind",
        edge ~source_id:"a.ts#1" ~cited_id:(id "task") () );
    ];
  let edges =
    [
      edge ~target:(id "pin") ~source_kind:"declared" ~source_id:(id "req") ();
      edge ~target:(id "ext") ~source_kind:"example" ~source_id:(id "example")
        ~source_parent_id:(id "req") ~cited_kind:"external" ~cited_id:"gh/1" ();
      edge ~source_kind:"site" ~cited_kind:"none" ();
      edge ~source_kind:"none" ();
      edge ~source_id:"a.ts#1" ~subject:"a.ts@L1C1" ();
      edge ~source_id:"a.ts#1" ~cited_id:(id "schema") ~cited_item_kind:"schema"
        ~subject:"a.ts@L2C1" ();
    ]
    @ List.map
        (fun kind ->
          edge ~source_id:"a.ts#1" ~cited_id:(id kind) ~cited_item_kind:kind
            ~subject:("a.ts@L9C1 " ^ kind) ())
        [ "atom"; "decision"; "design"; "spec"; "term" ]
  in
  let _, findings = unwrap_run_ok "every valid edge" (run edges) in
  Alcotest.(check (list (pair string string)))
    "only a cited requirement or schema gives a finding"
    [ ("failed", "a.ts@L1C1"); ("failed", "a.ts@L2C1") ]
    (List.map (fun f -> (finding_class_str f, finding_subject_str f)) findings);
  Alcotest.(check bool)
    "the finding of an edge has the location of the edge" true
    (Option.equal Location.equal
       (Some (loc_span "a.ts" ~line:1 ~col:1 ~end_line:1 ~end_col:15))
       (Finding_parts.location (List.hd findings)));
  let tests_with ?code name =
    [
      test_record_json ~tree:"head" ~test_id:"a.ts#1" ~file:"a.ts" ?code
        [ name ];
    ]
  in
  List.iter
    (fun (label, tests) -> assert_invalid_input label (run ~tests []))
    [
      ("a slice that starts before 0", tests_with ~code:(-1, 5) [ `T "t" ]);
      ("a slice that ends before it starts", tests_with ~code:(5, 2) [ `T "t" ]);
      ("a piece with neither member", tests_with [ `J (jobj []) ]);
      ( "a piece with both members",
        tests_with
          [ `J (jobj [ ("text", jstr "t"); ("placeholder", jstr "p") ]) ] );
    ];
  ignore
    (unwrap_run_ok "an empty slice"
       (run ~tests:(tests_with ~code:(3, 3) [ `T "t" ]) []))

(* @verifies junit#{read-report-file@r1, end-report-readings@r1}
   The test checks the exact limits of the members line and time of a test
   case: the largest JSON integer is a valid line and a valid duration in
   milliseconds, one more is the limit Number_size, and the check of the
   seconds of a time stops a product that is too large for an integer. *)
let test_report_reader_numbers () =
  let runner pairs =
    unwrap_ok "runner"
      (Runner_data.of_json (jobj (("path", jarr [ jstr "name" ]) :: pairs)))
  in
  let read runner attributes =
    let entries = unwrap_ok "entries" (Report_reader.entries runner []) in
    match
      Report_reader.read entries
        (Printf.sprintf "<testsuite><testcase name=\"t\" %s/></testsuite>"
           attributes)
    with
    | Ok (Report_reader.Bound { results = [ r ]; _ }) -> Ok r
    | Ok _ -> Alcotest.fail "expected one result"
    | Error limit -> Error limit
  in
  let show = function
    | Ok (Some n) -> string_of_int n
    | Ok None -> "none"
    | Error limit -> Limit.to_string limit
  in
  let plain = runner [] in
  List.iter
    (fun (time, expected) ->
      Alcotest.(check string)
        ("the time " ^ time) expected
        (show
           (Result.map
              (fun (r : Test_result.t) -> r.duration)
              (read plain (Printf.sprintf "time=\"%s\"" time)))))
    [
      ("9999999999999999", "number size");
      ("9007199254740991", "number size");
      ("9007199254741", "number size");
      ("9007199254740.991", "9007199254740991");
      ("9007199254740.992", "number size");
      ("9007199254740", "9007199254740000");
      ("1000", "1000000");
      ("1.5", "1500");
      ("1.2345", "1234");
      ("0.09", "90");
      ("007.010", "7010");
      ("1.", "none");
      (".5", "none");
      ("", "none");
      ("1a", "none");
      ("1.x", "none");
      ("-1", "none");
    ];
  List.iter
    (fun (base, value, expected) ->
      Alcotest.(check string)
        (Printf.sprintf "the line %s with line-base %d" value base)
        expected
        (show
           (Result.map
              (fun (r : Test_result.t) -> r.line)
              (read
                 (runner [ ("line", jstr "line"); ("line-base", jint base) ])
                 (Printf.sprintf "line=\"%s\"" value)))))
    [
      (1, "9007199254740991", "9007199254740991");
      (0, "9007199254740991", "number size");
      (1, "9007199254740992", "number size");
      (1, "1000000000000000", "1000000000000000");
      (1, "09", "9");
      (1, "1", "1");
      (1, "0", "none");
      (0, "0", "1");
      (0, "", "none");
      (0, "x", "none");
    ]

(* @verifies junit#{read-report-file@r1, give-test-outcomes@r1}
   The test checks that a narrowing is a set of triples: equal triples count
   once, and the narrowing of each source holds each triple once, sorted by
   report, then result, then test. It also checks that a triple of a report
   or a result that does not exist is not valid. *)
let test_outcomes_narrowing_set () =
  let h1 =
    hash_of "0000000000000000000000000000000000000000000000000000000000000001"
  in
  let h2 =
    hash_of "0000000000000000000000000000000000000000000000000000000000000002"
  in
  let mk_test p =
    {
      Outcomes.path = path p;
      name = jarr [ jstr "x" ];
      suite = false;
      enclosing = [];
    }
  in
  let tests = [| mk_test "a.ts"; mk_test "b.ts"; mk_test "c.ts" |] in
  let result links =
    { Outcomes.name = text "x"; status = Status.Pass; file = None; links }
  in
  let import narrowing =
    {
      Outcomes.reports =
        [
          {
            Outcomes.hash = h1;
            reading = Outcomes.Bound [ result [ 0; 1; 2 ]; result [ 0; 1; 2 ] ];
          };
          { Outcomes.hash = h2; reading = Outcomes.Bound [ result [ 0; 2 ] ] };
        ];
      narrowing =
        List.map
          (fun (report, result, test) -> { Outcomes.report; result; test })
          narrowing;
    }
  in
  let narrowing_of e i =
    List.concat_map
      (fun (s : Outcomes.source) ->
        List.map
          (fun (t : Outcomes.triple) -> (t.report, t.result, t.test))
          s.narrowing)
      (Outcomes.sources e i)
  in
  let scrambled = [ (2, 1, 0); (1, 2, 1); (1, 1, 1); (1, 1, 0) ] in
  let check label narrowing =
    let e = unwrap_ok label (Outcomes.evaluate tests [ import narrowing ]) in
    Alcotest.(check (list (list (triple int int int))))
      label
      [ [ (1, 1, 0); (2, 1, 0) ]; [ (1, 1, 1); (1, 2, 1) ]; [] ]
      (List.map (narrowing_of e) [ 0; 1; 2 ])
  in
  check "distinct triples" scrambled;
  check "equal triples count once" ((1, 1, 0) :: (2, 1, 0) :: scrambled);
  List.iter
    (fun (label, narrowing) ->
      Alcotest.(check bool)
        label true
        (Outcomes.evaluate tests [ import narrowing ]
        = Error (Outcomes.Invalid_narrowing { import = 1 })))
    [
      ("a report that does not exist", [ (3, 1, 0) ]);
      ("a result that does not exist", [ (1, 3, 0) ]);
      ("a triple whose test is not linked", [ (2, 1, 1) ]);
      ("report 0", [ (0, 1, 0) ]);
      ("result 0", [ (2, 0, 0) ]);
    ]

(* @verifies junit#{read-report-file@r1, recognize-junit-reports@r1}
   The test checks that other children of a test suite give no test result,
   that runner profiles must be a table, that a placeholder takes the longest
   slice that any member of placeholders matches, and that the prefix of a
   path and the rewrites follow their exact boundaries. *)
let test_report_parts () =
  let runner pairs =
    unwrap_ok "runner"
      (Runner_data.of_json (jobj (("path", jarr [ jstr "name" ]) :: pairs)))
  in
  let entries = unwrap_ok "entries" (Report_reader.entries (runner []) []) in
  (match
     Report_reader.read entries
       "<testsuite name=\"s\"><properties><property name=\"p\" \
        value=\"v\"/></properties><system-out>out</system-out><testcase \
        name=\"t\"/><system-err>err</system-err><testsuite \
        name=\"inner\"><testcase name=\"u\"/></testsuite></testsuite>"
   with
  | Ok (Report_reader.Bound { results; _ }) ->
      Alcotest.(check (list string))
        "only test cases give results" [ "t"; "u" ]
        (List.map (fun (r : Test_result.t) -> Text.encode r.name) results)
  | _ -> Alcotest.fail "expected a bound reading");
  List.iter
    (fun (label, value) ->
      Alcotest.(check bool)
        label true
        (Runner_profiles.of_json value = Error Runner_profiles.Not_a_table))
    [
      ("a string is not a table", jstr "plain");
      ("an integer is not a table", jint 1);
      ("a boolean is not a table", jbool true);
    ];
  let entry p names =
    {
      Test_entry.id = text (p ^ "#1");
      path = path p;
      suite = false;
      names =
        List.map (List.map (fun s -> Test_entry.Text_piece (text s))) names;
    }
  in
  let matches label runner_pairs p names name expected =
    Alcotest.(check bool)
      label expected
      (Name_pattern.matches
         (unwrap_ok label
            (Name_pattern.make (runner runner_pairs) (entry p names)))
         [ text name ])
  in
  let longest = [ ("placeholders", jarr [ jstr "a"; jstr "a+b" ]) ] in
  matches "a later member gives a longer placeholder" longest "a.ts"
    [ [ "aaab" ] ] "xyz" true;
  matches "the longest placeholder takes the whole text" longest "a.ts"
    [ [ "aaab!" ] ] "xyz!" true;
  matches "a one-character placeholder"
    [ ("placeholders", jarr [ jstr "[0-9]" ]) ]
    "a.ts" [ [ "v1" ] ] "v42" true;
  matches "no placeholder keeps the text"
    [ ("placeholders", jarr [ jstr "[0-9]" ]) ]
    "a.ts" [ [ "vx" ] ] "v42" false;
  let prefix kind =
    [
      ("prefix", jstr kind);
      ("prefix-separator", jstr ".");
      ("suite-separator", jstr "/");
      ("test-separator", jstr "::");
    ]
  in
  matches "the stem of a one-character file" (prefix "path") "a.ts" [ [ "t" ] ]
    "a::t" true;
  matches "a leading dot is no extension" (prefix "path") ".hidden" [ [ "t" ] ]
    ".hidden::t" true;
  matches "the stem keeps inner dots" (prefix "path") "d/x.test.ts" [ [ "t" ] ]
    "d.x.test::t" true;
  matches "two directories" (prefix "directories") "x/y/a.ts" [ [ "t" ] ]
    "x.y::t" true;
  matches "directories leave out the file" (prefix "directories") "x/y/a.ts"
    [ [ "t" ] ] "x.y.a::t" false;
  matches "no prefix" (prefix "none") "x/y/a.ts" [ [ "t" ] ] "t" true;
  matches "no prefix leaves out the directories" (prefix "none") "x/y/a.ts"
    [ [ "t" ] ] "x.y::t" false;
  matches "a suite after the prefix" (prefix "directories") "x/a.ts"
    [ [ "s" ]; [ "t" ] ] "x.s::t" true;
  let rewrite = [ ("rewrite", jarr [ jarr [ jstr "a"; jstr "b" ] ]) ] in
  matches "a one-character rewrite at both ends" rewrite "a.ts" [ [ "aXa" ] ]
    "bXb" true;
  matches "a one-character rewrite leaves no a" rewrite "a.ts" [ [ "aXa" ] ]
    "aXa" false;
  matches "a rewrite keeps the text after the last match" rewrite "a.ts"
    [ [ "aXaY" ] ] "bXbY" true;
  matches "a placeholder does not reach back before a character"
    [ ("placeholders", jarr [ jstr "[0-9]" ]) ]
    "a.ts" [ [ "v1" ] ] "x42" false;
  let tail = ("anchor", jstr "tail") :: prefix "directories" in
  List.iter
    (fun (name, expected) ->
      matches
        ("the tail anchor and " ^ name)
        tail "x/y/a.ts" [ [ "t" ] ] name expected)
    [ ("x.y::t", true); ("y::t", true); ("t", true); ("x::t", false) ]

let tests =
  Set_vectors.covers "junit" junit_vectors junit_vector_groups
  :: Set_vectors.tests "junit" junit_vector_groups
  @ [
      Alcotest.test_case "Limit and Status constructors and string codecs"
        `Quick test_limit_and_status_unit;
      Alcotest.test_case "Runner_data defaults, keys, validation, and limits"
        `Quick test_runner_data_unit;
      prop_runner_data_never_raises;
      Alcotest.test_case "Runner_profiles validation, lookup, and ordering"
        `Quick test_runner_profiles_unit;
      prop_runner_profiles_round_trip;
      Alcotest.test_case "Report_path parts and suffix match_length" `Quick
        test_report_path_unit;
      prop_report_path;
      Alcotest.test_case
        "Name_pattern rewrite, placeholders, affixes, and limits" `Quick
        test_name_pattern_unit;
      prop_name_pattern_literal;
      Alcotest.test_case "Report_reader read-only safety, boundaries, and links"
        `Quick test_report_reader_unit;
      prop_report_reader_total_and_ordered;
      Alcotest.test_case "Outcomes narrowings, empty suites, and ambiguity"
        `Quick test_outcomes_unit;
      prop_outcomes_tree_aggregation;
      Alcotest.test_case
        "Evidence_findings ambiguous-result, failed, never-ran, and bounds"
        `Quick test_evidence_findings_unit;
      prop_evidence_findings_permutation;
      Alcotest.test_case
        "Junit_node end-to-end pipeline, isolation, and read-error safety"
        `Quick test_junit_node_e2e;
      Alcotest.test_case "Junit_node strict decoding, missing parts, and limits"
        `Quick test_junit_node_faults;
      prop_junit_node_permutation;
      Alcotest.test_case "Junit_node emits every tree or nothing" `Quick
        test_junit_node_all_or_nothing;
      Alcotest.test_case "Junit_node profiles, streams, and record kinds" `Quick
        test_junit_node_input_checks;
      Alcotest.test_case "Junit_node report sources" `Quick
        test_junit_node_report_sources;
      Alcotest.test_case
        "Junit_node file contents, nesting, and narrowing order" `Quick
        test_junit_node_records;
      Alcotest.test_case "Junit_node edge members and slices" `Quick
        test_junit_node_edge_checks;
      Alcotest.test_case "Report_reader line and time limits" `Quick
        test_report_reader_numbers;
      Alcotest.test_case "Outcomes narrowing is a set" `Quick
        test_outcomes_narrowing_set;
      Alcotest.test_case "Report parts, profiles, placeholders, and prefixes"
        `Quick test_report_parts;
    ]
