(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let () = Unix.putenv "RUST_BACKTRACE" "full"

let () =
  List.iter
    (fun name -> Unix.putenv name "")
    [ "NO_COLOR"; "FORCE_COLOR"; "CLICOLOR" ];
  Unix.putenv "CLICOLOR_FORCE" "0"

let () =
  Alcotest.run "sinter"
    [
      ("version", Test_version.tests);
      ("json", Test_json.tests);
      ("jsonl", Test_jsonl.tests);
      ("utf-8", Test_utf_8.tests);
      ("text file", Test_text_file.tests);
      ("repo file", Test_repo_file.tests);
      ("grammar name", Test_grammar_name.tests);
      ("parse record", Test_parse_record.tests);
      ("grammar", Test_grammar.tests);
      ("query file", Test_query_file.tests);
      ("spec examples", Test_spec_examples.tests);
      ("bridge decode", Test_bridge_decode.tests);
      ("bridge decode v2", Test_bridge_decode_v2.tests);
      ("parse", Test_parse.tests);
      ("bridge", Test_bridge.tests);
      ("adapter", Test_adapter.tests);
      ("sha256", Test_sha256.tests);
      ("markdown pack", Test_markdown_pack.tests);
      ("line index", Test_line_index.tests);
      ("source", Test_source.tests);
      ("display", Test_display.tests);
      ("style", Test_style.tests);
      ("render", Test_render.tests);
      ("porcelain", Test_porcelain.tests);
      ("sarif", Test_sarif.tests);
      ("usage", Test_usage.tests);
      ("tag line", Test_tag_line.tests);
      ("slug", Test_slug.tests);
      ("paths", Test_path.tests);
      ("globs", Test_glob_fit.tests);
      ("path sets", Test_path_set.tests);
      ("file read", Test_file_read.tests);
      ("store fs", Test_store_fs.tests);
      ("wasm engine", Test_wasm_engine.tests);
      ("wasm stores", Test_store.tests);
      ("ecma pattern", Test_ecma_pattern.tests);
      ("pack descriptor", Test_pack_descriptor.tests);
      ("dylink", Test_dylink.tests);
      ("parse tree", Test_parse_tree.tests);
      ("grammars", Test_grammars.tests);
      ("queries", Test_queries.tests);
      ("file parse", Test_file_parse.tests);
      ("packs", Test_packs.tests);
      ("documents", Test_documents.tests);
      ("revisions", Test_revisions.tests);
      ("text", Test_text.tests);
      ("identifier lines", Test_identifier_lines.tests);
      ("inline citations", Test_inline_citations.tests);
      ("canonical entries", Test_canonical_entries.tests);
      ("markdown limits", Test_markdown_limits.tests);
      ("slug form", Test_slug_form.tests);
      ("hashes", Test_hashes.tests);
      ("canonical json", Test_canonical_json.tests);
      ("ontology", Test_ontology.tests);
      ("data forms toml", Test_data_forms_toml.tests);
      ("test vector sets", Test_test_vectors.tests);
      ("finding parts", Test_finding_parts.tests);
      ("object store", Test_object_store.tests);
      ("dataflow", Test_dataflow.tests);
      ("plugin_approval", Test_plugin_approval.tests);
      ("plugin_junit", Test_plugin_junit.tests);
      ("plugin_lifecycle", Test_plugin_lifecycle.tests);
      ("plugin_vectors", Test_plugin_vectors.tests);
      ("changes", Test_changes.tests);
      ("vector reader", Test_vector_reader.tests);
      ("architecture", Test_architecture.tests);
      ("toml reader", Test_toml_reader.tests);
      ("xml", Test_xml.tests);
      ("plan target", Test_plan_target.tests);
      ("delivery line", Test_delivery_line.tests);
      ("section number", Test_section_number.tests);
      ("markdown", Test_markdown.tests);
      ("toml raw", Test_toml_raw.tests);
      ("toml", Test_toml.tests);
      ("toml conformance", Test_toml_conformance.tests);
      ("request", Test_request.tests);
      ("serve", Test_serve.tests);
      ("cli", Test_cli.tests);
      ("git", Test_git.tests);
      ("git objects", Test_git_objects.tests);
      ("commitment set", Test_commitment_set.tests);
      ("ledger", Test_ledger.tests);
      ("ledger commands", Test_ledger_cli.tests);
      ("git diff", Test_git_diff.tests);
      ("git view", Test_git_view.tests);
      ("baseline", Test_baseline.tests);
      ("adjudicator", Test_adjudicator.tests);
      ("repair", Test_repair.tests);
      ("unplanned", Test_unplanned.tests);
      ("mode", Test_mode.tests);
      ("fixture", Test_fixture.tests);
      ("unreadable", Test_unreadable.tests);
      ("counted work", Test_counted_work.tests);
      ("timed work", Test_timed_work.tests);
      ("allocation", Test_allocation.tests);
      ("generated tree", Test_generated_tree.tests);
      ("bench", Test_bench.tests);
      ("edit distance", Test_edit_distance.tests);
      ("glob", Test_glob.tests);
      ("components", Test_components.tests);
      ("id pattern", Test_id_pattern.tests);
      ("branch name", Test_branch_name.tests);
      ("finding class", Test_finding_class.tests);
      ("major minor", Test_major_minor.tests);
      ("manifest", Test_manifest.tests);
      ("facts", Test_facts.tests);
      ("fix", Test_fix.tests);
      ("fixes", Test_fixes.tests);
      ("finding", Test_finding.tests);
      ("fact id", Test_fact_id.tests);
      ("config change", Test_config_change.tests);
      ("findings", Test_findings.tests);
      ("scan", Test_scan.tests);
      ("check", Test_check.tests);
      ("jj", Test_jj.tests);
      ("cases", Test_cases.tests);
    ]
