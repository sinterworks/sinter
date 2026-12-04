<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Approve every declared item uniformly with container conjunction and minimal voids
@decision uniform-item-approval
@cites judgments-by-edges
@cites two-tree-checks
@cites store-files
@cites fail-fast-runs
Every declared item is its own subject of approval; a `design` or `spec` counts as approved only when both the container itself and every declared item held inside it are approved; `unapproved-req` checks both the cited item and its enclosing specification; core records forbid `agent` and drop `about`; and `void` copies only `revises` edges.

## Context

An earlier approval model pooled child items under their enclosing
specification (`spec` as one shared subject of approval) while leaving
top-level items as individual subjects. That split created asymmetric
subject rules, left requirements inside a specification ungated when
`approval-kinds` held `req` without `spec`, required an `about` edge
beside `judges` on every `approval` and `decline`, and forced `void`
tombstones to copy domain edges and a `withdrawn-kind` field.
Separately, permitting `agent` on judgment files required a dedicated
`agent-writer` finding class beside the write-time prohibition on
agent-authored judgments.

The terms of this record come from the designs in `docs/designs/`,
chiefly the Ontology (`ontology.md`), Object store
(`object-store.md`), and Approval (`approval.md`).

## Decision

- **Uniform per-item approval with container conjunction.** Every
  declared item of all seven kinds (`design`, `spec`, `schema`, `req`,
  `atom`, `term`, `decision`) is its own subject of approval. When a
  declared item's kind lies in `approval-kinds`, that item's own
  approval state comes directly from its latest counting `approval` and
  `decline` judgments; when its kind lies outside `approval-kinds`, its
  own approval state is `"approved"` in head tree `T`. A `spec` or
  `design` counts as `"approved"` as a container only when both the
  container itself and every declared item held inside it
  (`containment`) are `"approved"`.
- **Container-checked `unapproved-req` and retired-child reporting.**
  `unapproved-req` fires when a `satisfies` or `verifies` edge cites a
  `req` or `schema` such that either the cited item or its enclosing
  `spec` has its own approval state not `"approved"`.
  `awaiting-approval` and `declined` also fire on a retired item held
  inside an in-force `spec` or `design` so retiring a child cannot
  silently hold an in-force container out of `"approved"` with no
  finding.
- **No `about` edge on judgments.** `approval` and `decline` drop the
  redundant `about` edge and carry exactly one `judges` edge to the
  exact content id of the judged declared item (plus an optional
  `subject` string holding the item name).
- **Minimal chain-preserving `void`.** `void` drops `withdrawn-kind`
  and copied domain edges, keeping exactly one `withdraws` edge to the
  withdrawn non-`void` record and zero or more copied `revises` edges
  matching the withdrawn record when readable in base tree `B` or head
  tree `T`.
- **Write-time guard and forbidden `agent` on core records.** Programs
  refuse to write `approval`, `decline`, or `void` records on behalf of
  an agent (`write-no-agent-statements`). The Ontology forbids the
  `agent` member on `approval`, `decline`, and `void` rows so any
  committed core record carrying `agent` makes the object store invalid,
  which ends the run (`store-files`, `fail-fast-runs`), replacing the
  separate `agent-writer` class.

## Alternatives considered

- **Keep specification-pooled approval subjects.** Not chosen: when
  `approval-kinds` held `req` without `spec`, pooled subjects left every
  `@req` inside a `@spec` ungated, forced every edit of one requirement
  to re-approve every sibling item in that specification, and needed a
  separate `about` edge.
- **Check only the cited item in `unapproved-req`, without checking its
  enclosing `spec`.** Not chosen: code could satisfy or verify a
  requirement whose enclosing specification remained unapproved.
- **Minimal `void` with `withdraws` alone and no copied `revises`
  edges.** Not chosen: withdrawing an intermediate judgment would sever
  the `revises` replacement chain and resurrect an older judgment.
- **Keep `withdrawn-kind` and copied `about` edges on `void`.** Not
  chosen: once every judgment uses `judges` alone and work items leave
  v0.1, `void` needs only `withdraws` and copied `revises` edges to
  preserve replacement chains.
- **Drop the write-time guard against agent-authored judgments, or keep
  `agent-writer` as a separate finding class.** Not chosen: keeping the
  write-time guard preserves defense in depth while forbidding `agent`
  in the core record schemas rejects agent-authored core records at
  store validation without a separate finding class.

## Consequences

Editing one requirement inside a specification invalidates approval of
that requirement alone without re-approving unchanged siblings, while
the enclosing `spec` and `design` still reflect any unapproved or
declined child. In `ontology.md`, a `spec`'s `items` edges target
computed `name` identity objects so editing a child's content does not
change the enclosing `spec`'s content hash or force re-approval of the
`spec` itself. `approval`, `decline`, and `void` schemas stay minimal
and uniform.
