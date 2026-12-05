<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Print findings in a full form, a brief form, and JSON
@decision output-forms v3
@cites related-places
@cites defer-auto-fixers
@cites json-handling
@cites layered-designs
`check` prints its findings in the full form by default, in the brief form with `-o brief`, as canonical Interchange JSON Lines with `-o json`, and as SARIF with `-o sarif`, with no structured fix edits in v0.1.

## Context

Two kinds of reader use the output of `check`: people at a terminal,
and scripts or CI jobs that read structured output. Under
`layered-designs`, Interchange (`docs/designs/interchange.md`)
specifies the machine-readable JSON Lines output (`-o json`) and SARIF
output (`-o sarif`), while text views remain CLI presentation outside
the v0.1 layered specifications. A prefix of a JSON Lines stream that
ends at a line feed is itself valid JSON Lines. A preview check can
block on uncommitted work and give zero findings. Therefore a saved
JSON Lines file needs an explicit closing outcome line.

## Decision

- `check` supports the text forms `full` (default) and `brief`, and the
  machine forms `json` (JSON Lines) and `sarif`. The option
  `-o`/`--output` selects one. The output form never depends on whether
  standard output is a terminal.
- The full form follows the layout of rustc: headline
  `tier[class]: detail` at a gate (or `class: detail` without a gate),
  location, source lines, mark under the faulty part with its label,
  and related places with their labels (`related-places`). Under
  `defer-auto-fixers`, v0.1 omits structured fix diffs.
- The brief form prints one human-facing line per finding
  (`path:line:col: tier[class] detail`), with no related places; its
  layout can change between versions.
- The text forms omit the subject ID (the detail names the item). A
  summary goes to standard error, for example
  `8 findings in 2 files: 7 block, 1 warn`. Without a gate it gives no
  counts by tier. A run with no findings prints `no findings in N
  files`. `-q` removes the summary. The base shows only with `-v`, with
  a short hash.
- In the full and brief forms, findings of `untraced` and
  `awaiting-approval` fold into one line per class and file, with a
  count. A class does not fold when it blocks at the gate, or under
  `--strict`. A note on standard error says how many findings fold and
  ends `"use -v to list each one"`. `-v` lists each finding.
- The JSON Lines form (`-o json`) follows `docs/designs/interchange.md`:
  every line is canonical JSON (`json-handling`), writing emitted
  findings, non-`off` suppressed findings, non-fatal report notices,
  and one closing outcome line when the run completes. The JSON Lines
  form folds no findings and sends no human summary to standard error.

## Alternatives considered

- **One text form, one line per finding.** Not chosen: a person never
  sees the source line or the faulty part of the tag.
- **Switch output form automatically when stdout is a terminal.** Not
  chosen: one command would print different output in a terminal and in
  a script.
- **Findings grouped under each file name.** Not chosen: a line no
  longer starts with its path, so an editor cannot jump to it, and the
  form shows no source.
- **A status code first in the brief form**, as git's short status
  does. Not chosen: keeping the location first lets editors read brief
  lines with no setup.
- **Omit the closing `check-outcome` line from JSON Lines.** Not
  chosen: without a closing line, a truncated JSON Lines stream looks
  the same as a complete stream, and a saved check file cannot tell a
  blocking preview with zero findings from a passing check.
- **Print the text summary on standard output.** Not chosen: tools that
  read standard output would mix human summary text with findings.
- **Print the base line on every run.** Not chosen: the base is nearly
  always the one a person expects, so the line is noise without `-v`.
- **Omit the base line even with `-v`.** Not chosen: verbose output
  needs the base commit to explain comparison findings.
- **Fold any class above a threshold.** Not chosen: the output changes
  shape at the threshold, and it can fold findings that block.
- **Group findings by class without folding.** Not chosen: the lines
  get shorter, but there are as many.

## Consequences

A finding that blocks never folds, so a fold never hides the reason for
exit code 1. Programs read `-o json` or `-o sarif` (specified
normatively in `docs/designs/interchange.md`) and never parse the
`full` or `brief` text forms. Every completed check JSON Lines stream
ends with one `check-outcome` line so readers detect truncation and
read the outcome directly from saved output.
