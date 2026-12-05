<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Limit routine checks to two trees, keep declared items in text, and defer work tracking
@decision two-tree-checks v2
@supersedes ledger-event-log v1
@supersedes delivery-lines v1
@cites layered-designs
@cites fail-fast-runs
Each routine check of `sinter check` reads only the tree of the checked commit and, for a change or a default-branch commit, the tree of its base commit; declared items live only in human text files, `.sinter/objects/` holds durable records, missing base trees fail fast in two-tree mode with guidance toward explicit single-tree mode, and work tracking leaves v0.1 for a future external extension.

## Context

Records `ledger-event-log` and `delivery-lines` added a post-merge job on
the default branch, a dedicated log branch (`sinter-log`) with kept
copies of past items and observations, git reflog checks, first-parent
merge walks, and work-tracking objects (`task`, `plan`, `scope`,
`task-def`, `plan-def`, `done`, `abandoned`, `delivered`, `progress`)
with commit delivery lines. That model coupled routine local and CI
checks to a separate branch, a host pull-request adapter, and a walk
over git history.

Routine checks of requirements, specifications, citations, revisions,
approvals, and test evidence need only the checked commit's tree and,
for a change or a default-branch commit, the base commit's tree. Holding
work items, plans, and delivery tracking inside the core substrate
forced every repository to carry work-management rules, log-branch
protection, and sidecar identity files in `.sinter/`.

The terms of this record come from the designs in `docs/designs/`,
chiefly Conformance (`conformance.md`), Changes (`changes.md`), the
Ontology (`ontology.md`), Object store (`object-store.md`), Approval
(`approval.md`), and Lifecycle (`lifecycle.md`).

## Decision

- **Two-tree routine checks.** Each routine check of `sinter check`
  reads only the tree of the checked commit `T` and, for a change or a
  default-branch commit, the tree of its base commit `B` under
  `changes#base-comparison` (plus any supplied test reports and
  configuration). Any check that needs a walk over git history or needs
  another branch leaves the routine check.
- **No log branch and no post-merge job.** v0.1 drops the `sinter-log`
  branch, kept object copies, `kept-object-set`, `pin-cycle`,
  `ambiguous-pin`, and the post-merge job. Pinned text citations encode
  locally as deterministic `pin:` computed identity objects holding only
  the cited name and the cited label, with no whole-tree lookup.
- **No default-branch merge history or log-branch refs in routine
  checks.** Approval drops `merged-content`,
  `incomplete-first-parent-line`, and merge-history lattices: a declared
  item whose kind falls outside `approval-kinds` counts as approved
  directly in `T`. Changes drops `first-parent-line`, `landing-commit`,
  `parents-first-order`, `reflog-commit`, `give-reflog-commits`,
  `mapped-ref`, and `give-mapped-refs`.
- **Full-history audits move to the roadmap.** Checking whether a change
  reuses an earlier revision label (`reused-label`) leaves routine
  `sinter check` and moves to the roadmap as a future history audit.
- **Work tracking moves to a future extension.** The design Work, its
  nine work object kinds, commit delivery lines (`Delivers:` and
  `Task:`), and host pull-request adapters leave v0.1 and move to the
  roadmap as a future external extension (`sinter-work`).
- **Text-only declared items.** Declared items live only in human text
  files and compile transiently into canonical objects during scanning.
  `.sinter/objects/` holds durable records (`approval`, `decline`,
  `void`, and namespaced extension records) only, with no declared-item
  object files and no sidecar identity files (`needed-identity-file` and
  `missing-identity-file` leave v0.1).
- **No program-owned store abstraction.** Conformance removes
  `own-store` and its locationless branches. Every semantic result stays
  defined over canonical objects read from repository files and
  Interchange streams.
- **Folded store checks.** Surviving `.sinter/objects/` store checks
  (`altered-store-file`, `withdrawn-store-file`, `unaccepted-statement`,
  `statement-conflict`, and the notice of uncommitted store changes)
  live in Object store (`object-store.md`), invalid store files and
  disallowed committed store entries end runs under `fail-fast-runs`,
  and the separate Ledger design retires.
- **Unified base comparison and fail-fast missing base.** All four
  surviving base-comparison checks (`needs-revision`,
  `altered-store-file`, `withdrawn-store-file`, and `deleted-decision`)
  share `changes#base-comparison`. In two-tree mode (when the caller
  passes no explicit single-tree mode CLI flag), when `base-comparison`
  leaves the base tree missing (for example, on a shallow clone, a
  commitless working tree, or an explicit base commit absent from the
  repository), Sinter fails fast (`fail-fast-runs`): it reports the
  missing base with a help message naming the explicit single-tree mode
  CLI flag, ends the run, returns no other result, and writes nothing
  durable. When the caller passes the explicit single-tree mode CLI
  flag, Sinter runs single-tree checks without a base tree. (A
  non-shallow root commit on the default branch already has the empty
  tree as its base tree and runs normally in two-tree mode.)

## Alternatives considered

- **Keep `work.md` and `sinter-log` in v0.1.** Not chosen: every
  repository would configure a second branch, a post-merge job, and a
  host adapter before using core traceability checks.
- **Keep `sinter-log` without `work.md` to resolve pinned revisions and
  `reused-label` across history.** Not chosen: `needs-revision` on the
  cited item reports an unbumped edit or kind change across two trees
  without a separate branch, while `reused-label` fits an explicit
  history audit better than a routine check.
- **Include the cited item's resolved kind (`target-kind`) on `pin:`
  objects.** Not chosen: whole-tree lookup changes an unedited citing
  item's content hash whenever a forward pin resolves or a duplicate
  target appears elsewhere in the repository.
- **Keep `.sinter/` declared-item storage and sidecar identity files.**
  Not chosen: text files already hold every declared item in v0.1, and
  sidecar identity files add store-closure rules and failure modes for
  no v0.1 user.
- **Keep `conformance#own-store` for custom external stores.** Not
  chosen: `own-store` added locationless branches across lower designs
  without a concrete v0.1 store outside repository files and JSONL
  streams.
- **Keep `ledger.md` as a separate design for `.sinter/` store checks.**
  Not chosen: after removing the log branch and observations, all
  surviving store checks belong directly beside `.sinter/` file rules in
  Object store.
- **Report a missing base tree and continue running single-tree checks
  in two-tree mode.** Not chosen: partial execution requires per-fault
  withholding rules across components and risks users acting on
  incomplete check output when a shallow clone lacks history.

## Consequences

Every routine check of `sinter check` runs locally and in CI with no
second branch, no post-merge job, and no host API token. A shallow clone
or commitless working tree fails fast in two-tree mode with a help
message pointing to the explicit single-tree mode flag, rather than
skipping base-comparison checks and returning partial results. The
two-tree rule accepts three
trade-offs: an unbumped edit of a cited item triggers `needs-revision`
on the cited item without invalidating a citing item's hash or approval;
routine checks do not detect reuse of older revision labels across
history; and declared items whose kinds lie outside `approval-kinds`
count as approved directly in `T` rather than waiting for a merge to the
default branch. Because local `pin:` keys depend only on `(name, label)`,
an unedited citing item keeps a stable canonical hash when a forward pin
resolves, a duplicate target appears, or a cited item changes kind: a
resolved forward pin clears its `dangling` finding, a duplicate target
triggers `duplicate` and `suspect`, and a kind change triggers
`needs-revision` on the cited item. Repositories that want task and plan
tracking wait for the future `sinter-work` extension, which can store
its own namespaced
records in `.sinter/objects/`. The commit-trailer rules of `commit-messages`,
`plans-span-branches`, `manifest-questions`, and `CONTRIBUTING.md` stay
in force for this repository until the post-design migration updates the
tool.
