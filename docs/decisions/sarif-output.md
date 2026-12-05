<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Write the findings as SARIF at a gate, for code scanning
@decision sarif-output v3
@cites output-forms
@cites exit-codes-by-gate
@cites related-places
@cites defer-auto-fixers
@cites json-handling
@cites layered-designs
@cites builtin-streaming-plugins
`sinter check -o sarif` writes the findings of one non-preview gated check as one SARIF 2.1.0 log specified in `docs/designs/interchange.md`, with no SARIF `fixes` array in v0.1.

## Context

SARIF 2.1.0 (OASIS Standard incorporating Approved Errata 01) is the
standard JSON interchange format that code-scanning systems read,
alongside the text and JSON Lines forms (`output-forms`). A SARIF
result needs a severity level (`warning` or `error`), and a finding
carries an effective tier only on a gated check (`review` or `merged`;
`exit-codes-by-gate`). Under `layered-designs`, Interchange
(`docs/designs/interchange.md`) specifies the SARIF 2.1.0 mapping
normatively, including marks and related places (`related-places`).
Checks (`docs/designs/checks.md`) introduces independent built-in
plugin toggles (`builtin-streaming-plugins`), hand-back previews,
acknowledged findings, and historical-suppressed findings.

## Decision

- SARIF 2.1.0 output accepts only non-preview gated checks (`review`
  or `merged`, with `preview` equal to `false`). Calling SARIF on a
  plain check (no gate) or on a preview is an invalid input.
- Each emitted finding and each non-`off` suppressed finding
  (acknowledged or historical-suppressed) becomes one SARIF result in
  location-first order, carrying uniform SARIF `suppressions` arrays.
  Findings whose effective tier is `off` are omitted uniformly whether
  post-historical or suppressed.
- The `level` of a result matches its effective tier at the gate
  (`warn` to `warning`, `block` to `error`). `strict` changes the check
  outcome and exit code (`exit-codes-by-gate`), never the SARIF level.
- `run.tool.driver.rules` lists every rule class (every built-in
  finding class that no disabled built-in plugin owns under
  `builtin-streaming-plugins`), sorted in code-point order of `id`,
  with non-empty plain-text rule descriptions.
- `partialFingerprints` identifies each finding by its finding ID.
  Sinter writes no `primaryLocationLineHash`, no `originalUriBaseIds`,
  no `message.markdown`, and no SARIF `fixes` array in v0.1
  (`defer-auto-fixers`).
- Primary spans stay in `physicalLocation.region`, marks map to
  `location.annotations`, `result.message.text` holds plain text
  without added embedded links, and `relatedLocations` writes
  `physicalLocation` only for checked-tree (`head`) locations while
  placing other-tree coordinates in `properties` (`related-places`).
- `docs/designs/interchange.md` owns the exact SARIF 2.1.0 schema,
  escaping, URI encoding, properties, and conformance test vectors.
  The log is written in canonical JSON (`json-handling`).

## Alternatives considered

- **Allow plain checks or previews in SARIF.** Not chosen: plain checks
  lack `warn`/`block` tiers, and previews check the head commit against
  a dirty working tree with five non-blocking classes.
- **Under `--strict`, map every result to `error`.** Not chosen: the
  level then stops showing the class's effective tier while the exit
  code already fails the run.
- **Omit suppressed findings from SARIF, or write suppressed findings
  of `"off"` classes.** Not chosen: suppressions keep the audit trail
  visible across tools, and omitting `"off"` findings uniformly means
  that an acknowledgment never makes a class visible when the gate
  turned that class off.
- **Put the mark in `physicalLocation.region` with `contextRegion`, and
  append embedded `[label](id)` links to `result.message.text`.** Not
  chosen: `location.annotations` keeps the same primary span in JSON
  Lines and SARIF, and omitting added embedded links removes
  link-escaping rules and avoids broken links to `"base"`-tree files.
- **Keep the SARIF mapping outside the specifications.** Not chosen:
  SARIF output is a machine-readable contract, and clean-room
  conformance vectors in `docs/designs/interchange.md` test it
  (`layered-designs`).

## Consequences

CI uploads one deterministic canonical SARIF 2.1.0 file per non-preview
gated check, carrying emitted and suppressed findings, marks, related
locations, and rule classes for enabled plugins only. Under
`defer-auto-fixers`, optional SARIF `fixes` return additively when
`sinter patch` is designed. When `sinter explain --short` is designed
from the roadmap, `sinter` can share each built-in class's summary
sentence with SARIF rules.
