<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Keep bare core names, separate schema version `v`, and simplify external IDs
@decision bare-core-names
@cites canonical-objects
@cites identity-objects
Core object kinds and core finding classes keep bare single-segment names while extensions use `<namespace>/<name>` with `sinter` reserved; wire-schema version `v` stays separate from `kind`; prose citations drop raw content IDs; and external IDs drop `id-pattern`.

## Context

Opening Sinter's canonical object graph and `.sinter/objects/` store to
third-party plugins requires a naming rule that separates built-in
names from extension names without colliding with external identifiers
such as `gh/42`. Separately, external identifier checking in
`identifiers.md` carried a regex engine (`id-pattern`) beyond checking
whether a namespace is configured.

The terms of this record come from Identifiers
(`docs/designs/identifiers.md`), the Ontology
(`docs/designs/ontology.md`), and Findings (`docs/designs/findings.md`).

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
- **Simplified external identifiers.** `identifiers#external-ids` checks
  configured `external-namespaces` membership alone and removes the
  `id-pattern` regular-expression engine while keeping `@extern`
  directives untouched.

## Alternatives considered

- **Prefix core kinds and core finding classes with `sinter/`.** Not
  chosen: users write bare core finding class names in `@ack`, CLI
  flags, and gate tables every day, while reserving `sinter` prevents
  any extension from colliding with core names.
- **Bundle schema version into `kind` (for example, `approval/v1`).**
  Not chosen: separating `kind` and integer `v` keeps `<namespace>/<name>`
  unambiguous and keeps kind words stable across schema revisions.
- **Keep `id-pattern` regular expressions on external namespaces.** Not
  chosen: configured namespace membership suffices for v0.1 without a
  custom regex dialect in `identifiers`.

## Consequences

Core tag lines, `@ack` lines, and gate tables stay concise with bare
names while extension kinds and extension finding classes occupy a
disjoint `<namespace>/<name>` space. External identifier parsing drops
regular-expression validation while keeping namespace allowlists.
