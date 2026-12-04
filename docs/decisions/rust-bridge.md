<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Hold grammars, parse trees, and compiled queries as handles of the Rust bridge
@decision rust-bridge v3
@supersedes parser-bridge v2
@cites implementation-language
@cites builtin-streaming-plugins
The Rust bridge gives OCaml a handle to each tree-sitter grammar, parse tree, and compiled query, runs no runner-adapter wasmtime engine in v0.1, and keeps the other choices of `parser-bridge`.

## Context

Version 1 of the bridge, in the record `parser-bridge`, parsed a text
and ran a query over it in one call, and its engine owned every
grammar. The scanner must compile a query once and run it over many
files, and must find the parse errors of a tree. tree-sitter counts the
references to a grammar, so a tree or a query stays valid without the
parser that made it.

Revisions 1 and 2 of this record also held runner-adapter handles in a
second wasmtime engine with fuel. Record `builtin-streaming-plugins`
removes narrow WebAssembly runner adapters from v0.1 language packs and
defers sandboxed WebAssembly plugin execution to the post-v0.1 streaming
plugin adapter.

## Decision

- A handle is an OCaml value that owns one Rust object. In v0.1, the
  bridge gives a handle for each tree-sitter grammar, parse tree, and
  compiled query. A tree handle holds a copy of its text.
- Each handle has `close`, which frees the object at once, and a
  finalizer, which frees it when the garbage collector finds that
  nothing uses the handle. A use after `close` raises
  `Invalid_argument`.
- The bridge numbers the matches of a query itself, and refuses a
  query over a tree of another grammar.
- A query may use only the allowed predicates of Language packs
  (`docs/designs/packs.md`). Any other predicate or directive stops the
  compilation.
- The bridge parses the bytes that it gets. The code that reads files
  for packs appends the trailing line feed that `packs#parse-tree`
  ("parse text") specifies when the input text does not end with a line
  feed (`U+000A`).
- Each failure that a caller can act on has an error value of its own.
  One exception stays, for faults inside the bridge.
- In v0.1, the bridge holds no second wasmtime engine for runner
  adapters. Sandboxed WebAssembly execution for general streaming
  plugins returns to `bridge/` as a post-v0.1 roadmap item.
- The other choices of `parser-bridge` stay: the crate in `bridge/`,
  linked statically; C stubs written by hand that copy each result
  into OCaml; a build folder outside `_build`; wasmtime's cache of
  compiled modules; the pinned Rust toolchain; and no Sinter vocabulary
  in the bridge. That record gives their alternatives and their
  measurements. The record `bridge-build-folders` says how checkouts
  share the build folders and when a build removes them.

## Alternatives considered

- **A finalizer alone.** Not chosen: memory outside the OCaml heap
  would be freed at a time that no caller knows, inside the collector.
- **`close` alone.** Not chosen: a lost handle would leak.
- **Keep the runner-adapter engine and ABI in `bridge/` for v0.1.** Not
  chosen: record `builtin-streaming-plugins` removes pack runner
  adapters from v0.1, so keeping the runner-adapter ABI adds code and
  tests with no v0.1 caller.
- **tree-sitter's match id.** Not chosen: it has gaps where a
  predicate rejects a match.
- **The final line feed in the bridge.** Not chosen in revision 1: the
  output of `sinter parse` and `sinter serve` would have changed (those
  commands later leave at the migration under `layered-designs`, and the
  bridge keeps raw-byte parsing).

## Consequences

The v0.1 Rust bridge carries one wasmtime engine for tree-sitter
grammars alone, with no runner-adapter ABI or hand-assembled adapter
test modules. Grammars still run without limits because tree-sitter
creates the wasmtime store of a grammar without fuel or memory bounds;
grammar table checking and sandboxing stay on the roadmap. A caller
must close each handle or leave it to the collector.
