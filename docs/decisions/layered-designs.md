<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Design Sinter as a stack of layered designs before other work
@decision layered-designs v5
@cites branch-workflow
@cites canonical-objects
@cites local-pack-folders
@cites two-tree-checks
@cites builtin-streaming-plugins
@cites fail-fast-runs
Sinter is described by a stack of designs in layers, from "Conformance" at the bottom to the design "Sinter" at the top; v0.1 designs the core substrate (including the plugin-agnostic Layer 3 `dataflow` engine), four built-in streaming core plugins (`approval`, `lifecycle`, `junit`, `vectors`), Checks, Interchange, Manifest, and v0.1 Security; other work waits until the designs are complete, apart from the early implementation of approved lower layers, and then the old texts move into the designs.

## Context

A design is a document that declares requirements under one name.
Today the description of Sinter is spread over the seven
specifications in `spec/`, the design notes, the decision records, the
plan files, and requirements outside any design. These texts often
define a thing and the way Sinter computes it in the same section.

The draft design "The work model of Sinter" changed many of these
texts at once, and it grew to about 3,300 lines. A cold read is a
review by a reader with no earlier context. Five cold reads of the
draft found between 32 and 41 problems each, and the count did not
fall.

Other people can build tools on Sinter, such as an editor extension or
a language server. Such a tool needs a text that defines only the part
that it implements.

## Decision

- Sinter is described by a stack of designs in layers. As far as is
  reasonable, a design cites only designs in lower layers.
- The design "Conformance" is at the bottom, below Layer 0. It states
  what a conforming program is, what inputs and results are, that every
  result is defined over canonical objects, and that invalid inputs,
  read errors on content that a result needs, missing required inputs,
  and resource limits end the run (`fail-fast-runs`, except where an
  owner design states a report that returns while the run continues). It
  cites no other design.
- The design "Text and notation" is Layer 0. It defines the terms that
  the other designs share, such as texts, bytes, UTF-8, lines,
  positions, and spans, and the notation of grammars and algorithms.
- The design "Identifiers" defines the forms of names, declarations,
  and citations, and what a parser must accept and reject. Among the
  designs of Sinter, it cites only "Conformance" and "Text and
  notation", so a project can publish those three designs without the
  other designs.
- The design "Ontology" defines the 14 core object kinds, namespaced
  extension records, and how objects relate, with nothing about how
  Sinter builds or computes them. The design "Object store" in Layer 2
  defines `.sinter/objects/` durable record files and the two-tree store
  checks (replacing the retired Ledger design); it cites Findings and
  Changes for commit/working-tree entry and two-tree store checks, while
  Documents in Layer 3 reads repository text files without citing Object
  store.
- Higher layers define how Sinter reads documents, runs the dataflow
  engine, computes revision state, runs the four built-in core plugins
  (`approval`, `lifecycle`, `junit`, `vectors`), and exposes Checks,
  Interchange, Manifest, and Security. At the top, the design "Sinter"
  defines the tool in terms of the layers below it. A tool that uses
  only some lower layers is another top.
- The designs are written bottom up, one layer at a time. The designs of
  one layer are written at the same time. When a design shows a gap in a
  lower layer, the work goes back down and fills the gap first. The map
  of the layers is a sketch, and it changes as the work shows more.
  Today it is:
  - Below Layer 0: Conformance (`conformance.md`);
  - Layer 0: Text and notation (`text.md`);
  - Layer 1: Identifiers (`identifiers.md`), Data forms (`data-forms.md`),
    and Files (`files.md`);
  - Layer 2: Ontology (`ontology.md`), Findings (`findings.md`),
    Language packs (`packs.md`), Changes (`changes.md`), and Object
    store (`object-store.md`);
  - Layer 3: Documents (`documents.md`) and Dataflow (`dataflow.md`,
    the plugin-agnostic acyclic streaming engine citing only Conformance
    and Layers 0 to 2, and neither Changes nor Language packs);
  - Layer 4: Revisions (`revisions.md`), plus built-in core plugins
    Approval (`approval.md`) and JUnit test evidence (`junit.md`,
    renamed from `evidence.md`);
  - Layer 5: built-in core plugins Lifecycle (`lifecycle.md`, renamed
    from `standing.md`) and Conformance test vectors (`vectors.md`);
  - Layer 6: Checks (`checks.md`, wiring the v0.1 core checks and
    built-in plugins onto `dataflow`, plus `@ack` evaluation);
  - Layer 7 and above: Interchange (JSONL exports and SARIF 2.1.0),
    Manifest, a narrowed Security design for the surfaces of v0.1, and
    Sinter.
  The Ledger (`ledger.md`) and Work (`work.md`) designs retire from
  v0.1 (`two-tree-checks`); the Query algebra stays deferred to the
  roadmap.
- Each design goes through a critique by readers who did not write it:
  a critique of its requirements and a cold read, or, where a model of
  the design (a small program written from its text) runs its vectors,
  a model beside the critique. A finding counts when a real input gives
  a wrong result or the text cannot be implemented; everything else is
  a note for a later revision. One critique round, one fix round, and a
  re-check of the serious fixes end the review; a further round is a
  decision of its own. A later change to a finished design gets a
  critique of the changed parts.
- v0.1 designs what the command line and continuous integration use.
  Work tracking (`sinter-work`), the Command line specification, Views,
  Reports' forms for persons, normative auto-fixers (`sinter patch`),
  the Query algebra, and external or WebAssembly plugin adapters go to
  the roadmap. Interchange with its SARIF form, Checks, and the
  Manifest with the keys of the kept designs and built-in plugins stay.
  A narrowed Security design for the surfaces of v0.1 is written last.
  Language packs other than markdown come from local pack folders
  (record `local-pack-folders`). A design narrowed for v0.1 names
  nothing that v0.1 defers.
- The migration removes the serve loop, the porcelain form with its
  specification, and `sinter parse`, and their roadmap entry names the
  last commit that holds the code of each.
- The checked work on the designs collects on one feature branch,
  which starts from `main`. That branch has one draft pull request,
  which runs the checks of continuous integration (CI). The work on
  each design stays in commits of its own. Work is committed and pushed
  often. A merge into a feature branch keeps the commits of the merged
  branch. A merge into `main` stays a squash merge.
- When the designs are complete, each design reaches `main` in its own
  pull request, bottom up. No design reaches `main` before then, so a
  design can change without a new revision.
- Other work on Sinter waits until the designs are complete. The pull
  requests that were open when the design work started wait too.
- Then the text of `spec/`, the design notes, the plan files, the
  decision records, and the requirements outside a design moves into
  the designs, and the code changes to follow the designs. The
  migration does not need to keep the old forms working on the way.
- The one exception to the wait is early implementation. When the
  designs of a lower layer are approved for early implementation, the
  code for those designs can be written before the designs are
  complete. That code collects on a feature branch of its own, which
  starts from the feature branch of the designs. The feature branch of
  the code takes in the later changes of the feature branch of the
  designs, and it has one draft pull request for CI. The code reaches
  `main` in pull requests of its own, only after every design reaches
  `main`.

## Alternatives considered

- **One design for the work model** — the draft "The work model of
  Sinter". Rejected: it held many topics in one text, and five cold
  reads did not reach a clean result.
- **A split of that design by topic** — nine designs, such as "Names
  and citations", "Approval", and "Tasks and delivery", and one short
  design that ties them together. Rejected: two of the designs cited
  each other, the split covered only the work model, and no design was
  a lower layer that another tool could use alone.
- **Layers only where the work model changes them** — write now only
  "Identifiers", the "Ontology", and the designs that the work model
  adds to, and the rest of the layers later, when `spec/` is
  rewritten. Rejected: gaps show in order only when the layers are
  written bottom up, and the old texts and the designs would describe
  the same things for a long time.
- **A migration that keeps the old forms working** — a transition
  document with the end conditions of the migration, and the steps as a
  plan. Rejected: other work waits, so nothing needs the old forms
  during the migration.
- **One stacked draft pull request for each design** — the branch of
  each design starts from the branch of the design below it. Revision 1
  of this record chose stacked draft pull requests. Replaced: a change
  in a lower design needed a rebase of every pull request above that
  design.
- **No code until the designs are complete** — revision 1 of this
  record chose that rule as well. Replaced: code for an approved lower
  layer finds the gaps of its designs while the layers above can still
  change. That code stays off `main` until every design reaches `main`.
- **Critique rounds until a round finds no contradiction** — revision 2
  of this record chose that rule. Replaced: the rounds went on for many
  cycles, and the designs serve a working tool that the project revises
  over time.
- **Keep Ledger, Work, runner adapters, and vector graph tracking in
  core.** Revision 3 of this record kept those designs and features in
  v0.1. Replaced under records `two-tree-checks` and
  `builtin-streaming-plugins` to keep the core substrate lean and move
  optional capabilities into built-in streaming core plugins or the
  roadmap.
- **Conformance with the rules for whole numbers and sequences too.**
  Put forward and not chosen; no reason was recorded.
- **The Ontology defines the reading of `.sinter/`, or Documents reads
  it and the Ledger cites Documents.** Not chosen: the Ontology would
  gain a file format, against its rule of nothing about how Sinter
  builds things.
- **The Object store cites Changes and checks git entries itself.**
  Revision 3 of this record rejected that layout. Replaced under record
  `two-tree-checks`: once the Ledger design retired and Documents
  dropped Object store, Object store took the two-tree store checks and
  git-entry checks directly.
- **Keep the Query algebra in v0.1.** Not chosen: no check of v0.1
  needs it.
- **Write the Security design after v0.1.** Not chosen: v0.1 would ship
  with the open cases of its security rules.
- **Remove only the serve loop and the porcelain specification, or keep
  all three old features.** Not chosen: the migration would have to
  carry the other features through the new model, and an undesigned
  protocol would ship.

## Consequences

No feature or fix of Sinter reaches `main`, and no release happens,
until the designs are complete. The pull requests that were open when
the design work started wait. Those pull requests can need rework when
other work starts again. Until the migration, `spec/` stays the text
that the code on `main` follows, and the designs, with the decision
records written for them, describe Sinter as it will be. The two
feature branches stay open until the designs are complete. Each pull
request to `main` then takes its commits from those feature branches. A
gap in a lower layer can send the work back down. Code written early
follows the designs, and a later change that fills a gap in a lower
design can need a change in that code. The lower designs can serve
tools other than Sinter. Because `work` and `packs#adapters` leave
v0.1, early implementation stops work on those removed parts and aligns
with the consolidated Layers 0 to 5 designs.
