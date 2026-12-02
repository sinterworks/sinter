<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Defer normative auto-fixers and structured edits from v0.1
@decision defer-auto-fixers
@supersedes structured-fixes v1
@cites layered-designs
Sinter v0.1 defines no normative edit sets, no offered fixes on findings, and no structured `edits` or SARIF `fixes` output fields; automated mechanical fixes wait for `sinter patch` on the roadmap and return additively at schema version 1.

## Context

Record `structured-fixes` specified structured edit alternatives on
findings to serve `sinter patch`, text output diffs, and SARIF fixes.
The layered designs carried that contract into `findings#edits` (`fix`,
`limit-fix-edit-sets`, `apply-no-fixes-on-unreadable-files`) and
`lifecycle#limit-retired-fix-edit-sets` (with its own vector group).
Because `sinter patch` is deferred past v0.1, no v0.1 command applies
structured edit sets, while keeping normative edit-set requirements
binds every conforming program to edit-span rules that have no v0.1
consumer.

The terms of this record come from the designs in `docs/designs/`,
chiefly Findings (`findings.md`) and Lifecycle (`lifecycle.md`).

## Decision

- **No normative auto-fixers in v0.1.** Findings (`findings.md`) drops
  `@spec edits`, `@term fix`, `limit-fix-edit-sets`, and
  `apply-no-fixes-on-unreadable-files`. Lifecycle (`lifecycle.md`) drops
  `limit-retired-fix-edit-sets` and its `retired-fix` vector group.
- **No structured `edits` or SARIF `fixes` in v0.1 outputs.** v0.1 JSON
  and SARIF outputs report each finding's class, subject, message,
  location, mark, related messages, and `ackable` flag without
  structured edit arrays or SARIF `fixes`.
- **Additive restoration on the roadmap.** Structured edit alternatives,
  fix safety rules, and `sinter patch` move to the roadmap. When a later
  design adds them back, optional `edits` and SARIF `fixes` fields
  extend v0.1 finding outputs additively at schema version 1.

## Alternatives considered

- **Keep `findings#edits` and `lifecycle#limit-retired-fix-edit-sets` in
  v0.1.** Not chosen: no v0.1 command applies edits, so carrying
  normative fix-edit rules adds specification and test-vector surface
  with no active consumer, and delaying them breaks no v0.1 format when
  restored additively.

## Consequences

`findings.md` and `lifecycle.md` stay smaller and carry no edit-span
constraints in v0.1. Users and coding agents repair findings from each
finding's message, location, and related places until `sinter patch`
and structured edit sets arrive after v0.1.
