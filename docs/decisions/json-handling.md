<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Write all JSON with one printer of our own and read JSON with yojson
@decision json-handling v5
@cites related-places
@cites canonical-objects
@cites layered-designs
@cites text-as-written
Sinter writes all JSON through one canonical printer of its own over nested JSON values (strings, integers in the safe range, booleans, arrays, and objects, with no floats and no nulls), and reads JSON with the `yojson` library.

## Context

Under `layered-designs` (`docs/designs/data-forms.md`, `ontology.md`,
`dataflow.md`, and `interchange.md`), canonical objects
(`canonical-objects`), `.sinter/objects/` records, nested finding
locations, marks, and related places (`related-places`), Interchange
JSON Lines streams, and SARIF 2.1.0 logs all use nested canonical JSON
objects in the canonical form of RFC 8785. Conformance vectors compare
canonical output byte for byte, and no off-the-shelf OCaml JSON library
guarantees this canonical form.

## Decision

- One printer in `sinter.core` writes all of Sinter's JSON: canonical
  objects (`canonical-objects`), `.sinter/objects/` files, dataflow
  records, Interchange JSON Lines streams, and SARIF 2.1.0 logs
  (`docs/designs/interchange.md`). The printer accepts nested
  `data-forms#json-value` values (defined in
  `docs/designs/data-forms.md`, with no float and no `null`), sorts
  keys by UTF-16 code units, escapes strings as RFC 8785 requires, and
  refuses any repeated key, out-of-range integer, or non-UTF-8 string.
- `yojson` (BSD-3-Clause) reads JSON. It never writes Sinter's output.
- Sinter writes every string as the source file holds it, with no
  Unicode normalization (`text-as-written`).

## Alternatives considered

- **`yojson` for writing as well** — rejected. It does not sort keys
  or escape as RFC 8785 requires, nothing in its types stops a float or
  a `null` from reaching the output, and it writes non-UTF-8 strings as
  they arrive.
- **Limit Interchange JSON Lines records to flat values** — rejected.
  Canonical object envelopes, `.sinter/objects/` extension records, and
  nested `dataflow` finding locations require general nested
  `json-value` objects while keeping RFC 8785 canonical byte equality.
- **Separate printers for JSON Lines and SARIF** — rejected. One
  canonical printer serves every JSON output with one copy of the
  canonical form.

## Consequences

One printer owns canonical JSON formatting across canonical objects,
`.sinter/objects/`, dataflow streams, Interchange JSON Lines, and SARIF
2.1.0. Tests cover UTF-16 key ordering where UTF-16 order and UTF-8
byte order disagree. Adding floats or `null` later requires updating
the printer and this record. Every JSON reader in Sinter depends on
`yojson`, which `dune-project`, the lock file, and `THIRD_PARTY.md`
declare.
