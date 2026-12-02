<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Keep bare core names, fail fast on invalid configuration, and trim core grammar and classes
@decision bare-core-names
@cites canonical-objects
@cites identity-objects
Core object kinds and core finding classes keep bare single-segment names while extensions use `<namespace>/<name>` with `sinter` reserved; wire-schema version `v` stays separate from `kind`; invalid configuration bindings fail fast at startup; all seven declared-item tag words and canonical `example` objects stay with top-level `@spec` scoping; external IDs drop `id-pattern`; unattached code `@satisfies` stays valid; and core finding classes drop or merge redundant classes.

## Context

Opening Sinter's canonical object graph and `.sinter/` store to
third-party plugins requires a naming rule that separates built-in
names from extension names without colliding with external identifiers
such as `gh/42`. At the same time, consolidating the v0.1 core
substrate showed several sources of specification complexity:
intersection-over-valid-bindings error semantics for invalid
configuration parameters, a regex engine (`id-pattern`) for external
identifiers, and overlapping finding classes.

The terms of this record come from the designs in `docs/designs/`,
chiefly Conformance (`conformance.md`), Identifiers
(`identifiers.md`), the Ontology (`ontology.md`), Findings
(`findings.md`), Documents (`documents.md`), Object store
(`object-store.md`), Approval (`approval.md`), and Lifecycle
(`lifecycle.md`).

## Decision

- **Bare core names with `sinter` reserved.** Core object kinds
  (`design`, `spec`, `schema`, `req`, `atom`, `term`, `decision`,
  `example`, `name`, `ext`, `pin`, `approval`, `decline`, `void`) and
  core finding classes keep bare single-segment names. Extension object
  kinds and extension finding classes must use `<namespace>/<name>`,
  and the namespace `sinter` is reserved against extension use.
- **Separate wire-schema version `v` and no raw content IDs in prose
  citations.** Wire-schema version `v` stays a separate integer member
  beside `kind` in every canonical object. Human prose citations drop
  raw `<kind>:<32 hex>` content-id targets so namespaced extension IDs
  never collide with external identifiers.
- **Fail fast on invalid configuration bindings.** When any required
  configuration parameter binding (or any bound optional parameter)
  fails schema validation, Sinter rejects the run immediately and
  returns no output that depends on that configuration rather than
  taking intersections across valid bindings.
- **All seven declared-item tag words with top-level `@spec` scoping,
  plus canonical `example` objects.** `@design`, `@spec`, `@schema`,
  `@req`, `@atom`, `@term`, and `@decision` stay with their existing
  `@refines` groups, and a top-level `@spec <slug>@v1` scopes `#part`
  children symmetrically with `@design`. `@example` blocks stay
  excluded from parent revision hashes, stay disallowed as `@satisfies`
  or `@verifies` sources, and keep producing canonical `example`
  objects so downstream plugins can read them from the scan stream.
- **Simplified external identifiers.** `identifiers#external-ids` checks
  configured `external-namespaces` membership alone and removes the
  `id-pattern` regular-expression engine while keeping `@extern`
  directives untouched.
- **Unattached code `@satisfies` stays valid.** Attached and unattached
  code `@satisfies` comments both produce valid `satisfies` edges so
  language packs without `definitions.scm`, module-top comments, and
  branch-level comments keep working without false errors. `@verifies`
  still requires attachment to a `test-node`.
- **Finding-class consolidation.**
  1. `typo-tag` stays separate from `parse-error` so unreadable files
     and tag-typo hints keep separate gate tiers.
  2. `wrong-source` and `wrong-kind` merge into `invalid-edge`.
  3. `invalid-object-file` and `invalid-store-entry` merge into
     `invalid-store-file`.
  4. `withdrawn-store-file`, `deleted-decision` (in `lifecycle`), and
     `unapproved-req` (in `approval`) stay.
  5. `non-latest-target` is dropped.

## Alternatives considered

- **Prefix core kinds and core finding classes with `sinter/`.** Not
  chosen: users write bare core finding class names in `@ack`, CLI
  flags, and gate tables every day, while reserving `sinter` prevents
  any extension from colliding with core names.
- **Bundle schema version into `kind` (for example, `approval/v1`).**
  Not chosen: separating `kind` and integer `v` keeps `<namespace>/<name>`
  unambiguous and keeps kind words stable across schema revisions.
- **Evaluate intersections across all valid parameter bindings when a
  binding is invalid.** Not chosen: intersection semantics added heavy
  specification prose and complex vector rules for malformed
  configuration that a user should fix at startup.
- **Require code `@satisfies` comments to attach to a `definition-node`
  or `test-node`.** Not chosen: `definitions.scm` is optional in
  language packs, and requiring attachment rejects valid module-top and
  branch-level comments and causes findings on ordinary formatting
  changes.
- **Drop canonical `example` objects.** Not chosen: plugins such as
  scenario checkers and doctest tools benefit from reading `example`
  objects directly off the scan stream.
- **Keep `id-pattern` regular expressions on external namespaces.** Not
  chosen: configured namespace membership suffices for v0.1 without a
  custom regex dialect in `identifiers`.
- **Merge `typo-tag` into `parse-error`, keep `wrong-source`/`wrong-kind`
  or `invalid-object-file`/`invalid-store-entry` split, drop
  `withdrawn-store-file`/`deleted-decision`/`unapproved-req`, or keep
  `non-latest-target`.** Put forward and weighed individually; each
  choice above balances gate separation against class count.

## Consequences

Core tag lines, `@ack` lines, and gate tables stay concise with bare
names while extension kinds and extension finding classes occupy a
disjoint `<namespace>/<name>` space. Invalid configuration fails fast
with uniform semantics across every design. Top-level specifications
work as standalone scoped documents without a wrapping `@design`.
