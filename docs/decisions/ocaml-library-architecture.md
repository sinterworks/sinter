<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Build the layered code as small OCaml libraries whose boundaries a test checks
@decision ocaml-library-architecture
@cites layered-designs
@cites builtin-streaming-plugins
@cites file-read-calls
@cites changes-git-plumbing
@cites rust-bridge
The code of Layers 0 to 5 of the layered designs is 29 dune libraries with acyclic dependencies. Each dependency that needs a review at each use has a fixed list of libraries that may use that dependency. The library of a built-in plugin does not depend on the library of another built-in plugin. No layered library reads or changes the state of its process. In every run of the test suite, the test `test/test_architecture.ml` checks most of these rules in the dune files and scans the source text for calls that read or change the state of the process.

## Context

The record `layered-designs` describes Sinter as a stack of designs
in layers. A design cites only designs in lower layers. Code for an
approved lower layer can come before the designs are complete.

The Dataflow engine runs a graph of nodes. A node is a unit of code
that reads records from its input streams and writes records to its
output streams. A stream is a named sequence of records. The record
`builtin-streaming-plugins` makes Approval, JUnit test evidence,
Lifecycle, and Conformance test vectors built-in plugins. These plugins
exchange data only through the streams of the Dataflow engine.

The code of the earlier design is one library, `sinter.core`, with the
bridge library `sinter.bridge` (record `rust-bridge`). In one library,
any module can call any other module. So the compiler does not stop a
call from a lower design into a higher one.

A C stub is a C function that OCaml code calls through an `external`
declaration. A restricted dependency is a dependency that carries a
risk that a review must cover at each use. The restricted dependencies
are these:

- `sinter.wasm_engine`, a WebAssembly engine from a Rust crate, which
  OCaml code calls through C stubs;
- `sinter.ecma_pattern`, which calls QuickJS's `libregexp`, an engine
  for ECMA-262 regular expressions in C, through C stubs;
- `unix`, the POSIX library of the OCaml distribution;
- `cmarkit`, an external package that parses CommonMark text;
- `digestif`, an external package of cryptographic hash functions.

C and Rust code can break the memory safety of the process. A POSIX
call can change files and the state of the process. `cmarkit` and
`digestif` read input from the repository under check, and Sinter does
not maintain their code. Sinter's own C stubs also make POSIX calls
(record `file-read-calls`, record `changes-git-plumbing`).

A rule in prose drifts from the code when nothing checks that rule.

## Decision

- Each design of Layers 0 to 5 maps to one or more dune libraries.
  Each library is in a folder `lib/<name>`, with the public name
  `sinter.<name>`. `docs/ocaml-architecture.md` lists the 29 libraries
  by layer.
- A library depends only on libraries of its own layer or of a lower
  layer.
- The dependencies of the libraries form no cycle.
- No layered library depends on `sinter.core`, `sinter.bridge`, or
  these packages:
  - `yojson`, a JSON library;
  - `uucp`, a database of Unicode character properties;
  - `decompress`, a library that inflates zlib data;
  - `fmt`, a library of formatting functions;
  - `str`, the regular expression library of the OCaml distribution.
- A dependency boundary is the fixed list of one or two Sinter
  libraries that may use a restricted dependency. A library on that
  list is a boundary library of that dependency. The dependency
  boundaries are these:
  - `cmarkit`: `sinter.inline_citations` and `sinter.documents_extract`;
  - `digestif`: `sinter.hashes`;
  - `unix`: `sinter.file_read` and `sinter.changes`;
  - `sinter.wasm_engine`: `sinter.grammars`;
  - `sinter.ecma_pattern`: `sinter.grammars` and `sinter.plugin_junit`.
- `sinter.toml` and `sinter.xml` depend on no library other than the
  OCaml standard library.
- A plugin library is a library in a folder `lib/plugin_<name>`. No
  plugin library depends on another plugin library.
- No plugin library depends on `sinter.documents`. A plugin reads the
  records of other nodes from streams and decodes those records itself.
- No layered OCaml module reads the command line or the environment,
  changes the current directory, or ends the process. No layered C
  file calls a function that does so.
- The executable in `bin/` reads the command line and the environment.
  The executable gives these inputs to the libraries as values.
- Each C stub follows the rules of `CONTRIBUTING.md` for blocking
  sections and for `Data_custom_val`:
  - A blocking section is a part of a C stub that releases the OCaml
    runtime lock around a blocking C call.
  - `Data_custom_val` is the macro that gives a pointer into an OCaml
    custom block in the OCaml heap. The garbage collector can move
    that block during a blocking section or during an OCaml allocation.
- The test `test/test_architecture.ml` runs in the group
  `architecture` of the test suite. The test does these checks:
  - It checks that each folder of layered code has a library.
  - It checks the rules of the dune files against a cycle, against the
    forbidden libraries and packages, against a use of a restricted
    dependency outside its boundary, against a dependency of
    `sinter.toml` or `sinter.xml`, and against a dependency of one
    plugin library on another.
  - It runs a scan of the source text for calls that read or change
    the state of the process.
  - It checks part of the rules for the blocking sections of C stubs.
    `docs/ocaml-architecture.md` lists the checks.
- A review covers the rules that the test does not check:
  - the order of layers;
  - the rule against a dependency of a plugin library on
    `sinter.documents`;
  - the copy of each OCaml input before a blocking section;
  - the rule against a pointer from `Data_custom_val` across a
    blocking section or an OCaml allocation.

## Alternatives considered

- **One library for all code, as `sinter.core` is.** Not chosen: the
  compiler cannot stop a dependency from a lower design on a higher
  one. A restricted dependency can reach every module.
- **A formal design, with `@design` and requirements, for the
  architecture now.** Not chosen: Sinter cannot yet check a boundary
  of code as a finding, so such a design would be prose that nothing
  checks. The records, the prose guide, and the executable test give
  the same rules with a check today. The roadmap holds an extension
  plugin that checks such boundaries.

## Consequences

A new folder under `lib/` with OCaml code needs a library, or the test
fails. A new use of a restricted dependency needs a change of the test
and of this record.

The test reads the dune files and scans the source text. The scan
skips comments and literals. The scan does not resolve these cases,
so a review covers them:

- a module alias;
- an `open` directive, such as `open Sys` or `open Unix`;
- an unqualified call of `exit` from `Stdlib`, which OCaml opens in
  every module.

The legacy code is the code of the earlier design: the library
`sinter.core` at the root of `lib/`, the library `sinter.bridge` in
`lib/bridge/`, and the Markdown grammar and its query in
`lib/markdown/`. The legacy
code stays outside these rules until the executable `sinter` moves to
the layered libraries.

The program `embed` in `lib/embed/` is a build tool, not a library and
not legacy code. `embed` turns a file into OCaml source at build time.
`sinter.grammars` uses `embed` to embed the WebAssembly module of
tree-sitter's core. `sinter.core` uses `embed` to embed the Markdown
grammar and its query.
The library rules of this record do not apply to `embed`, because
`embed` is an executable of the build.
