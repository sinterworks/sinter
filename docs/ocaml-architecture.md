<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# The OCaml architecture of Sinter

A stack of designs in layers, in `docs/designs/`, describes Sinter's
behavior (record `layered-designs`). A design cites only designs in
lower layers. The OCaml code follows the same order. The code of
Layers 0 to 5 is 29 libraries under `lib/`, the layered libraries.
Each layered library is a dune library in a folder `lib/<name>`, with
the public name `sinter.<name>`. A layered library holds one design,
one part of a design, or one tool that a design uses, such as a reader
of TOML.

A C stub is a C function that OCaml code calls through an `external`
declaration. A restricted dependency is a dependency that carries a
risk that a review must cover at each use, such as C code, Rust code,
POSIX calls, or an external package that reads input from the
repository under check. A dependency boundary is the fixed list of one
or two Sinter libraries that may use a restricted dependency. A
library on that list is a boundary library of that dependency. The
section "Dependency rules" lists the dependency boundaries.

The designs of Layers 6 and higher, such as Checks, Interchange, and
the Manifest, have no layered library yet. The executable `sinter` in `bin/` still runs the legacy code, which is
the code of the earlier design in `lib/`. The legacy code stays in
`lib/` until the executable `sinter` moves onto the layered libraries.

## Libraries by layer

Each table gives the libraries of one layer. The column "uses" gives
the libraries and packages in the field `libraries` of the dune file
of the library. The dune files name Sinter's own libraries with the
prefix `sinter_`. The column leaves out that prefix. So the name
`text` in the column stands for the library `sinter_text`, with the
public name `sinter.text`.

### Layer 0: Text and notation

| library | design or role | uses |
|---|---|---|
| `sinter.text` | Text and notation: texts, slices, lines, positions, code point order | nothing |

### Layer 1: Identifiers, Data forms, and Files

| library | design or role | uses |
|---|---|---|
| `sinter.identifiers` | Identifiers: names, tag lines, citations | `text` |
| `sinter.markdown_limits` | limits that guard each run of the CommonMark reader | `text` |
| `sinter.inline_citations` | Identifiers: citations inside Markdown text | `text`, `identifiers`, `markdown_limits`, `cmarkit` |
| `sinter.json` | Data forms: canonical JSON | `text` |
| `sinter.hashes` | Data forms: SHA-256 hashes | `digestif` |
| `sinter.toml` | a reader of TOML 1.1.0 that can become a separate package | nothing |
| `sinter.data_forms_toml` | Data forms: the TOML form, on top of `sinter.toml` | `toml`, `text` |
| `sinter.test_vectors` | Data forms: sets of test vectors | `text`, `json` |
| `sinter.xml` | a reader of XML 1.0 for the JUnit plugin | nothing |
| `sinter.paths` | Files: paths, globs, and sets of paths | `text` |
| `sinter.file_read` | Files: the file read, and the `.sinter/` store file operations, through C stubs | `paths`, `text`, `unix` |

### Layer 2: Ontology, Findings, Language packs, Changes, and Object store

A language pack is a folder of grammar, query, and descriptor files for
one source language.

| library | design or role | uses |
|---|---|---|
| `sinter.ontology` | Ontology: object kinds, canonical objects, content ids, edges | `text`, `identifiers`, `json`, `hashes` |
| `sinter.findings` | Findings: locations and findings | `text`, `paths`, `identifiers`, `json` |
| `sinter.pack_descriptor` | Language packs: the descriptor of a pack | `data_forms_toml`, `hashes`, `paths`, `text` |
| `sinter.wasm_engine` | Language packs: a WebAssembly engine, from the Rust crate `wasm_engine/` through C stubs | nothing |
| `sinter.ecma_pattern` | Language packs: ECMA-262 patterns, with QuickJS's regular expression engine `libregexp` through C stubs | `text` |
| `sinter.grammars` | Language packs: grammars, parse trees, and queries | `ecma_pattern`, `pack_descriptor`, `text`, `wasm_engine` |
| `sinter.packs` | Language packs: the load of packs from pack folders | `file_read`, `grammars`, `hashes`, `pack_descriptor`, `paths`, `text` |
| `sinter.changes` | Changes: repository reads through git's plumbing commands and C stubs (record `changes-git-plumbing`) | `text`, `paths`, `unix` |
| `sinter.object_store` | Object store: the files of `.sinter/objects/` and their checks | `text`, `paths`, `hashes`, `json`, `ontology`, `findings`, `file_read` |

### Layer 3: Documents and Dataflow

| library | design or role | uses |
|---|---|---|
| `sinter.documents_extract` | Documents: the extraction of tags from Markdown files and code files | `text`, `paths`, `identifiers`, `markdown_limits`, `inline_citations`, `findings`, `pack_descriptor`, `grammars`, `packs`, `cmarkit` |
| `sinter.documents` | Documents: declarations, canonical objects, edges, and the records of the document streams | `text`, `paths`, `identifiers`, `json`, `hashes`, `ontology`, `findings`, `documents_extract` |
| `sinter.dataflow` | Dataflow: records, graphs, nodes, runs, and sinks | `text`, `paths`, `identifiers`, `json`, `ontology`, `findings`, `file_read`, `object_store` |

### Layer 4: Revisions, Approval, and JUnit test evidence

Retirement is the state of a revision or an item that is no longer in
force.

| library | design or role | uses |
|---|---|---|
| `sinter.revisions` | Revisions, and the node that computes retirement | `text`, `paths`, `identifiers`, `json`, `hashes`, `ontology`, `findings`, `documents`, `dataflow` |
| `sinter.plugin_approval` | the built-in plugin Approval | `text`, `paths`, `identifiers`, `json`, `ontology`, `findings`, `object_store`, `dataflow` |
| `sinter.plugin_junit` | the built-in plugin JUnit test evidence | `text`, `paths`, `identifiers`, `json`, `hashes`, `xml`, `ecma_pattern`, `ontology`, `findings`, `dataflow` |

### Layer 5: Lifecycle and Conformance test vectors

| library | design or role | uses |
|---|---|---|
| `sinter.plugin_lifecycle` | the built-in plugin Lifecycle | `text`, `paths`, `identifiers`, `json`, `ontology`, `findings`, `dataflow` |
| `sinter.plugin_vectors` | the built-in plugin Conformance test vectors | `text`, `paths`, `identifiers`, `json`, `test_vectors`, `ontology`, `findings`, `dataflow` |

## Legacy code

The legacy code is the code of the earlier design. The legacy code
stays in `lib/` until the executable `sinter` moves onto the layered
libraries:

- The library `sinter.core` is the OCaml code at the root of `lib/`,
  with the C stub `lib/repo_file_stubs.c`. `sinter.core` uses
  `sinter.bridge`, `unix`, `yojson`, `fmt`, and `uucp`. The executable
  in `bin/` and the benchmark programs in `bench/` use `sinter.core`.
- The library `sinter.bridge` in `lib/bridge/` loads tree-sitter
  grammars through the Rust crate `bridge/` (record `rust-bridge`). For
  `sinter.core`, `sinter.bridge` also runs runner adapters, computes
  SHA-256 digests, and reads TOML documents.
- The folder `lib/markdown/` holds the Markdown grammar and its query,
  which `sinter.core` embeds.

The program `embed` in `lib/embed/` is a build tool, not a library and
not legacy code. `embed` turns a file into OCaml source at build time.
Two libraries use `embed`:

- `sinter.grammars` embeds the WebAssembly module of tree-sitter's
  core, `lib/grammars/core/core.wasm`.
- `sinter.core` embeds the Markdown grammar
  `lib/markdown/tree-sitter-markdown.wasm` and its query
  `lib/markdown/blocks.scm`.

The rules below apply to libraries. These rules do not apply to the
legacy code. These rules also do not apply to `embed`, which is an
executable of the build. The architecture test skips the files at the
root of `lib/` and the folders `lib/bridge/`, `lib/embed/`, and
`lib/markdown/`.

## Dependency rules

The test `test/test_architecture.ml` reads the dune file of each
folder under `lib/` other than `lib/bridge/`, `lib/embed/`, and
`lib/markdown/`. The test also skips a folder that a `dirs` stanza of
`lib/dune` leaves out of the build. On those libraries, the test
checks these rules:

- Each folder that holds an OCaml source file has at least one
  library.
- The dependencies of the libraries form no cycle.
- No library depends on `sinter.core` or `sinter.bridge`, or on a
  library of these packages:
  - `yojson`, a JSON library;
  - `uucp`, a database of Unicode character properties;
  - `decompress`, a library that inflates zlib data;
  - `fmt`, a library of formatting functions;
  - `str`, the regular expression library of the OCaml distribution.
- Only the boundary libraries of a restricted dependency use that
  dependency. This table gives each dependency boundary:

  | restricted dependency | boundary libraries |
  |---|---|
  | `cmarkit`, a parser of CommonMark text | `sinter.inline_citations`, `sinter.documents_extract` |
  | `digestif`, a package of cryptographic hash functions | `sinter.hashes` |
  | `unix`, the POSIX library of the OCaml distribution | `sinter.file_read`, `sinter.changes` |
  | `sinter.wasm_engine` | `sinter.grammars` |
  | `sinter.ecma_pattern` | `sinter.grammars`, `sinter.plugin_junit` |

- `sinter.toml` and `sinter.xml` depend on no library.
- No plugin library depends on another plugin library. A plugin
  library is a library in a folder `lib/plugin_<name>`.

Two more rules hold in the dune files. A review covers these two
rules, because the test does not check them:

- A library depends only on libraries of its own layer or of a lower
  layer.
- No plugin library depends on `sinter.documents`. A plugin reads the
  records of the document streams through the Dataflow engine and
  decodes those records itself. `sinter.revisions` is a core library,
  not a plugin. `sinter.revisions` depends on `sinter.documents`.

## The Dataflow graph

The Dataflow engine (`sinter.dataflow`) runs an acyclic graph of
nodes. A node is a unit of code that reads records from its input
streams and writes records to its output streams. A stream is a named
sequence of records. Each stream has a kind. A sink is an output that
the engine itself owns: `finding`, `report`, and `store-write`. The
engine gives the metadata stream `active-streams` to each node that
reads that stream. The engine checks that a graph has no cycle before
any node runs.

The layered libraries declare these nodes. Each node declares its
inputs, its optional inputs, and its outputs in a node descriptor.

| node | library | inputs | optional inputs | outputs |
|---|---|---|---|---|
| `revisions` | `sinter.revisions` | `declared-items`, `edges` | none | `raw-findings` |
| `compute-retirement` | `sinter.revisions` | `active-streams`, `declared-items`, `edges` | `approval-states` | `retirement` |
| `approval-states` | `sinter.plugin_approval` | `declared-items`, `store-objects` | none | `approval-states`, `raw-findings` |
| `write-judgments` | `sinter.plugin_approval` | `declared-items`, `store-objects` | none | the sink `store-write` |
| `approval-findings` | `sinter.plugin_approval` | `declared-items`, `edges`, `approval-states`, `retirement` | none | `raw-findings` |
| `lifecycle` | `sinter.plugin_lifecycle` | `declared-items`, `edges`, `retirement` | none | `raw-findings` |
| `report-reads` | `sinter.plugin_junit` | `report-imports` | none | `read-intents` |
| `junit` | `sinter.plugin_junit` | `tests`, `edges`, `report-imports`, `file-contents` | none | `test-outcomes`, `raw-findings` |
| `vector-reads` | `sinter.plugin_vectors` | `declared-items`, `tree-paths` | none | `read-intents` |
| `vectors` | `sinter.plugin_vectors` | `declared-items`, `edges`, `file-contents`, `retirement`, `tests`, `tree-paths` | `test-outcomes` | `raw-findings` |

Other parts of the graph come from the graph assembly. The graph
assembly is the code that builds the graph of a run. The design Checks
in Layer 6 specifies the graph assembly. No layered library holds the
graph assembly yet. The graph assembly gives these parts of the graph:

- The node `documents` gives the streams `declared-items`, `examples`,
  `sites`, `edges`, `tests`, and `acks`. The node `documents` also
  gives the findings of the documents in `raw-findings`.
  `sinter.documents` gives the codecs of the records of these streams.
- A byte reader is a node whose code is the engine's own. The byte
  reader reads the files that `read-intents` names. The byte reader
  gives the bytes of those files in `file-contents`.
- `store-objects` gives the canonical objects of the object store in
  `.sinter/objects/`. The graph assembly reads those objects with
  `sinter.object_store`.
- `working-tree-status` tells whether the working tree has
  uncommitted work. The graph assembly gives this stream from a read
  of `sinter.changes`.
- `tree-paths` gives the paths of a tree, from `sinter.changes`.
- `report-imports` gives the imports of JUnit reports.
- A filter node reads `raw-findings`. The filter node applies the
  acknowledgments of `acks`, the suppression of historical paths, and
  the tiers of the gate. The filter node writes each finding that
  remains to the sink `finding`. Only a filter node writes to the sink
  `finding`.
- Other nodes of the graph assembly write notices to the sink
  `report`, such as the notice of uncommitted statements in the object
  store.

A plugin that must read files has two nodes. This split keeps the
graph acyclic. The first node writes `read-intents`, upstream of the
byte reader. The second node reads `file-contents`, downstream of the
byte reader. One node that wrote `read-intents` and read
`file-contents` would form a cycle with the byte reader. For example,
`report-reads` turns `report-imports` into `read-intents`. The byte
reader turns `read-intents` into `file-contents`. Then `junit` reads
`file-contents`. `vector-reads` and `vectors` use the same pattern.

The plugins exchange data only through streams:

- Approval, Lifecycle, and Conformance test vectors read `retirement`.
- `vectors` reads `test-outcomes` from JUnit when that plugin runs.

The node `compute-retirement` of the core library `sinter.revisions`
gives `retirement`. `compute-retirement` is not a plugin.
`compute-retirement` reads `approval-states` from Approval when that
plugin runs.

## Runtime rules

Each layered library is a library that other OCaml projects can use.
So each layered library takes its inputs only as values from its
caller:

- No layered OCaml module uses `Sys.argv`, `Sys.getenv`,
  `Sys.getenv_opt`, `Unix.getenv`, `Unix.environment`, `Unix.putenv`,
  `Sys.chdir`, `Unix.chdir`, `Stdlib.exit`, or `Unix._exit`. The test
  finds such a name also when spaces, line breaks, or comments
  separate its parts.
- No layered C file calls `getenv`, `setenv`, `unsetenv`, `putenv`,
  `chdir`, `fchdir`, `system`, or `popen`.
- `sinter.changes` gets the environment of its caller as a list of
  values, and it gives each `git` process only a fixed set of
  variables (record `changes-git-plumbing`).

The test scans the source text. The scan skips comments and
literals. The scan does not resolve these cases, so a review covers
them:

- a module alias;
- an `open` directive, such as `open Sys` or `open Unix`;
- an unqualified call of `exit` from `Stdlib`, which OCaml opens in
  every module.

The C stubs follow the rules of the section "Code" of
`CONTRIBUTING.md`. Two terms of those rules need a definition:

- A blocking section is a part of a C stub that releases the OCaml
  runtime lock around a blocking C call. Other OCaml threads can run
  during a blocking section.
- `Data_custom_val` is the macro that gives a pointer into an OCaml
  custom block in the OCaml heap. The garbage collector can move that
  block during a blocking section or during an OCaml allocation.

The test checks part of these rules in each C file of the layered
folders that uses the OCaml runtime:

- Each call of `caml_enter_blocking_section` or
  `caml_enter_blocking_section_no_pending` has one matching call of
  `caml_leave_blocking_section`, with no nested section.
- Each blocking call that the test knows stands inside a blocking
  section. These calls are system calls such as `openat`, `read`,
  `write`, and `readdir`, the compilation and the match of a pattern
  (`lre_compile`, `lre_exec`), and the calls that compile, instantiate,
  or invoke a module in the WebAssembly engine.
- Inside a blocking section, the code uses no name that starts with
  `caml_`, `CAML`, or `Val_`, no name that ends with `_val` or
  `_field`, and none of `Field`, `return`, `goto`, and `longjmp`. So
  the code calls no function of the OCaml runtime, reads no OCaml
  value, and does not leave the section early. The name
  `Data_custom_val` ends with `_val`, so the test finds a use of
  `Data_custom_val` inside a blocking section.

A review covers the rules of `CONTRIBUTING.md` that the test does not
check. For example:

- A stub copies each OCaml input into memory that the stub owns before
  the stub enters a blocking section.
- A stub keeps no pointer from `Data_custom_val` across a blocking
  section or an OCaml allocation.

The layered code also keeps memory and the call stack bounded:

- A run of a Dataflow graph holds the records of a stream only until
  each node that reads the stream receives them. So a byte reader
  holds the bytes of one file at a time.
- The engine puts each record that a node writes into a queue. The
  engine gives the records to the next nodes from that queue. So the
  depth of the call stack does not grow with the length of a chain of
  nodes.
- The JSON reader and writer, the reader of pack descriptors, and the
  walk of a directory tree in `sinter.file_read` use a call stack whose
  depth does not grow with the depth of their input. Each interface
  states this property.

## Sources of the rules

- The decision records in `docs/decisions/` give the reasons for the
  choices: `ocaml-library-architecture` for the layout and the rules
  above, `changes-git-plumbing` for the reads of git repositories,
  `file-read-calls` for the C stubs of the file read, `grammar-engine`
  for the WebAssembly engine and the patterns, and `toml-library` for
  the TOML reader.
- `CONTRIBUTING.md` gives the rules for each module, each C stub, and
  each test.
- `test/test_architecture.ml` checks the rules that the test can read
  from the dune files and the source text. The test runs in the group
  `architecture` of the test suite. So every run of `dune test` checks
  these rules.
