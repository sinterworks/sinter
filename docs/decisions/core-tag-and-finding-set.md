<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Keep the seven declaration tags, canonical examples, unattached `@satisfies`, and trimmed finding classes
@decision core-tag-and-finding-set
@cites canonical-objects
@cites bare-core-names
@cites two-tree-checks
@cites fail-fast-runs
All seven declared-item tag words stay with top-level `@spec` scoping; `@example` blocks stay canonical objects; unattached code `@satisfies` comments stay valid; and core finding classes drop or merge overlapping classes.

## Context

Simplifying the core substrate raised several independent questions
about which tag words, object kinds, edge attachment rules, and finding
classes stay in v0.1. Each choice balances author ergonomics and gate
separation against core specification size.

The terms of this record come from Identifiers
(`docs/designs/identifiers.md`), the Ontology
(`docs/designs/ontology.md`), Documents (`docs/designs/documents.md`),
Object store (`docs/designs/object-store.md`), Approval
(`docs/designs/approval.md`), and Lifecycle (`docs/designs/lifecycle.md`).

## Decision

- **All seven declared-item tag words with top-level `@spec` scoping.**
  `@design`, `@spec`, `@schema`, `@req`, `@atom`, `@term`, and
  `@decision` stay with their existing `@refines` groups, and a
  top-level `@spec <slug>@r1` scopes `#part` children symmetrically with
  `@design`.
- **Canonical `example` objects.** `@example` blocks stay excluded from
  parent revision hashes, stay disallowed as `@satisfies` or `@verifies`
  sources, and keep producing canonical `example` objects so downstream
  plugins can read them from the scan stream.
- **Unattached code `@satisfies` stays valid.** Attached and unattached
  code `@satisfies` comments both produce valid `satisfies` edges so
  language packs without `definitions.scm`, module-top comments, and
  branch-level comments keep working without false errors. `@verifies`
  still requires attachment to a `test-node`.
- **Finding-class set.**
  1. `typo-tag` stays separate from `parse-error` so unreadable files
     and tag-typo hints keep separate gate tiers.
  2. `wrong-source` and `wrong-kind` merge into `invalid-edge`.
  3. `invalid-object-file` and `invalid-store-entry` leave routine
     finding classes: an invalid `.sinter/objects/` file or disallowed
     committed store entry ends the run as an invalid input under
     `fail-fast-runs`, while full-store diagnostics move to
     `sinter doctor`.
  4. `withdrawn-store-file`, `deleted-decision` (in `lifecycle`), and
     `unapproved-req` (in `approval`) stay.
  5. `non-latest-target` is dropped.

## Alternatives considered

- **Drop canonical `example` objects while keeping `@example` tag
  syntax.** Not chosen: downstream plugins such as scenario checkers and
  doctest tools can consume `example` objects directly off the scan
  stream.
- **Require code `@satisfies` comments to attach to a `definition-node`
  or `test-node`.** Not chosen: `definitions.scm` is optional in
  language packs, and requiring attachment rejects valid module-top and
  branch-level comments and causes findings on ordinary formatting
  changes.
- **Merge `typo-tag` into `parse-error`.** Not chosen: unreadable files
  and tag typos belong in different gate tiers (`block` versus `warn`).
- **Keep `wrong-source` and `wrong-kind` separate.** Not chosen: both
  report a citation edge that violates the ontology edge matrix, and the
  finding message states which endpoint failed.
- **Keep `invalid-object-file`, `invalid-store-entry`, or a combined
  `invalid-store-file` finding class in routine runs.** Not chosen: a
  broken store file or disallowed committed store entry invalidates
  every object-store check, so ending the run cleanly (`fail-fast-runs`)
  removes store-withholding cascades across downstream designs while
  full-store diagnostics live in `sinter doctor`.
- **Drop `withdrawn-store-file`.** Not chosen: keeping
  `withdrawn-store-file` catches a branch that re-introduces a record
  that a counting void already withdrew.
- **Keep `non-latest-target`.** Not chosen: it required a reduced-tree
  check across store statements with little practical value once writers
  name every latest counting judgment in `revises`.
- **Defer `deleted-decision` to an external policy plugin.** Not chosen:
  decision permanence is a core Lifecycle guarantee.
- **Drop `unapproved-req`.** Not chosen: `unapproved-req` enforces that
  satisfied or verified requirements and their enclosing specifications
  carry approval.

## Consequences

Top-level specifications work as standalone scoped documents without a
wrapping `@design`, downstream plugins can read `example` objects off
the scan stream, language packs without `definitions.scm` support code
`@satisfies` cleanly, and core finding classes stay focused without
merging unrelated gate tiers.
