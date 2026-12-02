<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Use `@` as the revision delimiter in declarations, citations, and form pins
@decision revision-delimiter-at
@cites bare-core-names
Sinter uses `@` (`@r1`, `@*`) as the revision delimiter across declarations, tag citations, inline `sinter:` citations, and test-vector `form` pins, keeps `=` excluded from revision labels and external identifier text, and adopts `r1`, `r2` (`rN`) as the convention for Sinter's own internal designs while accepting any valid revision label.

## Context

Earlier layered designs wrote revisions with `=` (`@req foo=v1`,
`@cites foo=v1`, `sinter:foo=v1`, `"form":"#q=v1"`). Separating names
from revision labels with `@` reads more naturally beside package and
version conventions and keeps `=` free for future key-value syntax such
as parameter bindings (`with {param="val"}`). Using `r1`, `r2` (`rN`)
for item revisions inside Sinter's own designs distinguishes item
revisions from wire-schema versions (`"v": 1`) as a project convention
without restricting Sinter's label grammar.

The terms of this record come from Identifiers (`docs/designs/identifiers.md`)
and Data forms (`docs/designs/data-forms.md`).

## Decision

- **Revision delimiter `@`.** Declarations (`@req foo@r1`), tag
  citations (`@cites foo@r1`, `foo@*`, `foo#{a@r1, b@r2}`), inline
  Markdown citations (`sinter:foo@r1`), and test-vector `form` pins
  (`"#schema@r1"`) separate the target name from the revision label or
  wildcard `*` with `@` (`%x40`).
- **Revision label convention `rN`.** Sinter's own designs name item
  revisions `r1`, `r2`, and so on by convention. That naming is a
  convention only: the `label` grammar accepts any valid revision label
  (such as `v1`, `2026-01`, or `draft-2`) with no required prefix or
  ordering.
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

Every layered design (`docs/designs/*.md`) and every conformance vector
file (`docs/designs/*.test-vectors.jsonl`) uses `@` as the revision
delimiter. Legacy `docs/decisions/` files keep the existing
`spec/vocabulary.md` syntax until the migration updates the `sinter`
binary and repository documents together.
