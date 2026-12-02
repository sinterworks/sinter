<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Build v0.1 features as streaming built-in plugins and remove pack runner adapters
@decision builtin-streaming-plugins
@supersedes runner-adapters v1
@cites layered-designs
Sinter v0.1 ships Approval, Lifecycle, JUnit test evidence, and Conformance test vectors as built-in core plugins over an acyclic all-streams dataflow engine, removes WebAssembly runner adapters from language packs, and starts no external binary.

## Context

Record `runner-adapters` added a second WebAssembly linear-memory ABI
inside language packs (`packs#adapters` and `[runner]` tables) solely to
bind test-runner reports. Separately, the layered designs embedded
approval, standing, test evidence, and `.test-vectors.jsonl` graph
tracking across the always-on core designs. Every repository paid the
specification and runtime cost of those features even when it used only
basic traceability checks, and a narrow runner-adapter ABI could not
serve general plugins such as mutation-testing checkers or custom
vocabulary validators.

Sinter needs an architecture where core stays lean, optional built-in
capabilities ship inside the `sinter` binary without running untrusted
external binaries, and the same streaming plugin contract scales to
sandboxed WebAssembly and declarative plugins after v0.1.

The terms of this record come from the designs in `docs/designs/`,
chiefly Language packs (`packs.md`), Approval (`approval.md`),
Lifecycle (`lifecycle.md`), JUnit test evidence (`junit.md`), and
Conformance test vectors (`vectors.md`).

## Decision

- **Core substrate and built-in core plugins.** v0.1 keeps the 7-kind
  traceability tag grammar, tree-sitter parsing, `.sinter/objects/` object store
  validation, canonical JSONL graph emission, and structural and
  revision checks in the always-on core substrate. Four optional
  built-in core plugins ship compiled inside the `sinter` binary and
  toggle in `sinter.toml`:
  1. `approval` (uniform per-item approval and container conjunction);
  2. `lifecycle` (renamed from `standing`: retirement, successors,
     cycles, and decision permanence);
  3. `junit` (renamed from `evidence`: JUnit XML test-report reading,
     test-evidence ownership, and test-outcome matching); and
  4. `vectors` (`.test-vectors.jsonl` bindings, `form` pin checks,
     orphan vector files, and JUnit verification coverage on vector
     schemas).
- **Acyclic all-streams dataflow engine.** Every registered node in v0.1
  is a compiled OCaml module implementing one shared,
  transport-independent streaming `PLUGIN` contract shaped for
  incremental execution so resident memory stays bounded over large
  repositories. Configuration objects, file-read intents, host-read file
  contents, scanned items, derived states, findings, and
  `.sinter/objects/` store-write intents all flow as uniform named
  canonical streams on top of convenient core vocabulary helpers. A
  clean selector, host-reader, and checker split keeps the stream graph
  strictly acyclic, and Sinter rejects any cycle at startup. Only the
  host executes `finding` and `.sinter/objects/` `store-write` sinks.
- **No external binary execution in v0.1.** In v0.1, `sinter` executes
  zero external binaries from `PATH` or `sinter.toml`. Standalone
  external tools (such as mutation checkers or visualizers) read
  `sinter scan` JSONL output and `.sinter/objects/` directly. Post-v0.1 roadmap
  adapters over the same streaming `PLUGIN` interface add sandboxed
  WebAssembly plugins (`wasmtime` in `bridge/`), declarative
  `SinterScript` plugins, and—only if later designed with the Security
  design—an external subprocess adapter, alongside reifying `designs` as
  a core plugin with custom namespaced `@ns/tag` vocabularies.
- **Remove narrow WebAssembly runner adapters (`packs#adapters`).**
  `packs.md` removes `@spec adapters`, `[runner]` tables, and the
  `packs#test-name` citation of `packs#test-runner`, while keeping
  `packs#parsing` (`tests.scm`, `test-node`, `test-name`, `test-label`).
  `documents.md` emits full test metadata (name pieces with placeholder
  flags, suite-or-case kind, labels, and spans) on the test stream so
  `junit` matches parameterized tests using configured `runner-profiles`
  without runner adapters. Non-JUnit runner plugins wait for the general
  streaming WebAssembly plugin adapter on the roadmap.
- **Move vector graph tracking to `vectors` and keep the file format.**
  `identifiers`, `ontology`, `documents`, `revisions`, and `lifecycle`
  remove `vector-selection` (`owner[group]` syntax), `vector-set`,
  `vector-group`, `vector-group-def`, and `vector-files`. `data-forms`
  keeps the `.test-vectors.jsonl` file-format specification. `vectors`
  maps designs and specifications to vector files through its optional
  `vector-files` parameter, checks `form` pins under its own disjoint
  finding classes (`dangling-form`, `invalid-form`, `suspect-form`,
  `retired-form`), flags invalid and orphan vector files, and checks
  `unverified-vector` coverage against `junit#tree-outcome` when JUnit
  test evidence exists.

## Alternatives considered

- **Keep narrow WebAssembly runner adapters in `packs.md` alongside
  JUnit.** Not chosen: maintaining a second runner-only linear-memory
  ABI duplicates work that the general streaming WebAssembly plugin
  adapter replaces after v0.1, and default JUnit XML reading already
  runs natively.
- **Add sandboxed WebAssembly plugins in v0.1.** Not chosen: v0.1 ships
  only the four built-in plugins, so validating the streaming `PLUGIN`
  contract in OCaml first avoids freezing a WebAssembly host ABI before
  real external plugins exercise it.
- **Run external subprocess plugins from `PATH` or committed
  `sinter.toml` in v0.1.** Not chosen: running arbitrary binaries
  introduces code-execution risk before the Security design exists.
- **Pass whole in-memory snapshots to every plugin instead of
  incremental streams.** Not chosen: materializing full file contents
  and graphs in memory at once raises resident memory on large
  repositories.
- **Reify `designs` and custom `@ns/tag` vocabularies in v0.1.** Not
  chosen: keeping the 7-kind tag grammar fixed in v0.1 ships a focused
  release while keeping JSONL and `.sinter/objects/` forms forward-compatible
  with custom vocabularies on the roadmap.
- **Keep `.test-vectors.jsonl` graph tracking and `owner[group]` syntax
  in core.** Not chosen: `.test-vectors.jsonl` is Sinter's own
  specification-testing convention, zero real `owner[group]` citations
  exist in the repository, and tests can cite vector `@schema` items
  directly.
- **Keep the names `standing` and `evidence`.** Not chosen: `lifecycle`
  and `junit` state each plugin's domain plainly.

## Consequences

Language packs hold pure tree-sitter grammars and queries, and the v0.1
Rust bridge holds no runner-adapter wasmtime engine. Every repository
can enable or disable `approval`, `lifecycle`, `junit`, and `vectors` in
`sinter.toml` without paying core-substrate complexity. Tests that
formerly used `owner[group]` syntax cite the vector `@schema` directly,
losing per-group granularity only where one schema serves multiple
vector groups. Non-JUnit test runners wait for the general WebAssembly
plugin adapter or standalone tools consuming `sinter scan` JSONL.
