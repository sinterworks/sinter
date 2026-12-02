<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Use `@` as the revision delimiter in declarations, citations, and form pins
@decision revision-delimiter-at
@cites bare-core-names
Sinter uses `@` (`@v1`, `@*`) as the revision delimiter across declarations, tag citations, inline `sinter:` citations, and test-vector `form` pins, while keeping `=` excluded from revision labels and external identifier text.

## Context

Earlier layered designs wrote revisions with `=` (`@req foo=v1`,
`@cites foo=v1`, `sinter:foo=v1`, `"form":"#q=v1"`). Separating names
from revision labels with `@` reads more naturally beside package and
version conventions and keeps `=` free for future key-value syntax such
as parameter bindings (`with {param="val"}`).

The terms of this record come from Identifiers (`docs/designs/identifiers.md`)
and Data forms (`docs/designs/data-forms.md`).

## Decision

- **Revision delimiter `@`.** Declarations (`@req foo@v1`), tag
  citations (`@cites foo@v1`, `foo@*`, `foo#{a@v1, b@v2}`), inline
  Markdown citations (`sinter:foo@v1`), and test-vector `form` pins
  (`"#schema@v1"`) separate the target name from the revision label or
  wildcard `*` with `@` (`%x40`).
- **Disjoint grammar.** `@` is excluded from `label`, `id-text`,
  `segment`, `slug`, and `part-name`. Tag continuation lines stop only
  when `@` appears as the first non-whitespace character of a line, so
  inline `@label` never starts a new tag. CommonMark 0.31.2 inline
  links and `sinter:` URI autolinks allow `@` directly, and position
  subjects (`<path>@L<line>C<column>`) appear only in finding subjects
  and `@ack` lines.
- **Keep `=` excluded from labels and external IDs.** `=` remains
  excluded from `label` and `id-text` so future parameter-binding
  syntax (`with {param="val"}`) can use `=` without ambiguity.

## Alternatives considered

- **Keep `=` as the revision delimiter (`@req foo=v1`).** Not chosen:
  `@` separates an item name from its revision more clearly and leaves
  `=` available for key-value parameter bindings.

## Consequences

Every layered design (`docs/designs/*.md`), every conformance vector
file (`docs/designs/*.test-vectors.jsonl`), and the `-s3` checkers use
`@` as the revision delimiter. Legacy `docs/decisions/` files keep the
existing `spec/vocabulary.md` syntax until the migration updates the
`sinter` binary and repository documents together.
