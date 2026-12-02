<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Give every object of Sinter one canonical form and one hash
@decision canonical-objects
@cites two-tree-checks
@cites store-files
@cites sha256
Declared items, durable records, and computed identity objects each have one canonical byte sequence and one SHA-256 content hash; every semantic result is defined over canonical objects; a program that could not read a file gives no result that needs it and writes nothing durable; and a program that reaches a limit of its own ends that run.

## Context

An earlier design hashed a declared item by the normalized text of its
extent and treated a JSON line as a view derived from text. Putting
durable records in `.sinter/` (record `store-files`) and passing scanned
items between core components and plugins as canonical JSON lines needs
one deterministic byte form and one content hash for every object,
whether a program reads the object from text, from `.sinter/`, or from a
stream.

In this record, an item is a thing that a design or a text declares,
such as a requirement, a schema, a term, or a decision record; a record
is a durable statement stored in `.sinter/`. The terms of this record
come from the designs in `docs/designs/`, chiefly Conformance
(`conformance.md`) and the Ontology (`ontology.md`).

## Decision

- **Objects and encodings.** Every declared item (decision records and
  `@example` blocks included), durable record (`approval`, `decline`,
  `void`, and namespaced `<namespace>/<name>` extension records), and
  computed identity object (`name`, `ext`, `pin`) has one canonical byte
  sequence and one SHA-256 content hash. Text files encode declared
  items, `.sinter/` encodes durable records, and Interchange streams
  wrap each object in the plain envelope `{"id","object"}`. In v0.1,
  findings are not objects: Sinter computes them from the objects and
  stores none of them. Tests, sites, persons, agents, and commits get no
  object in v0.1. A claim from code keeps its file and line beside the
  edge, not inside it.
- **Results over canonical objects.** Every semantic result is defined
  over the canonical objects. Every conforming program reads the
  encodings that the designs define. Places in inputs, such as locations
  and rules that inspect written syntax (for example, a written kind
  word before an external target), follow the text encoding.
- **Ids.** A content id is the object's own `kind` word (a bare core
  name or `<namespace>/<name>` for an extension kind), a colon, and the
  first 32 hexadecimal digits of its content hash. The prefix `<kind>:`
  is not part of the hashed bytes, while the object's member `kind` is.
  No kind is called `object`.
- **Read errors.** A refused permission, an input or output error, or a
  system that offers no operation that keeps the program's safety
  obligations makes the unread content a missing part. In a run that
  could not read a file, a program writes nothing durable.
- **Limits.** When a program reaches a limit of its own, it ends that
  run, reports where it reached the limit as far as it can, gives no
  other result of that run, and writes nothing durable after it reaches
  that limit. Code from an input, such as the grammar of a language
  pack, that a program ends at its own bound on time, steps, or call
  depth counts as code that never ends, which is a fault of the input.
- **Fetches.** A check fetches no ref and calls no host, but git may
  fetch the objects that a partial clone left out.
- **Acknowledgments.** In v0.1, only the findings `retired` and
  `retired-form` take an acknowledgment, and only when the cited item
  has no successor.
- **Removed members.** Edges have no member `outcome`, no member
  `every-part`, and no `cone` code span in v0.1.

## Alternatives considered

- **A principle for v0.1 only, with other encodings on the roadmap.**
  Not chosen: canonical objects govern every layer, so the lower designs
  keep one rule from the start.
- **The hash of whatever bytes are stored.** Not chosen in favor of one
  hash of the canonical form, so that serialization order and whitespace
  never change an object's identity.
- **Findings as objects too.** Not chosen: `.sinter/` would then hold
  derived check results alongside durable records.
- **Two hashes, one of normalized text and one of canonical bytes.** Not
  chosen: one canonical form needs one hash.
- **Ids with a prefix such as `o-`.** Not chosen: the dash style does
  not fit the other forms.
- **Drop canonical `"example"` objects while keeping `@example` tag
  syntax.** Not chosen: downstream plugins such as scenario checkers and
  doctest tools can consume `"example"` objects directly from the scan
  stream.
- **Add a `cone` code span to canonical `edges` in v0.1.** Not chosen:
  `cone` belongs as an optional additive member on claim records in a
  later design, not on canonical graph edges.
- **A read error as a limit, as a class of its own, or split by cause.**
  Not chosen: two runs with the same permissions could give different
  findings, and the other two add rules for one observable result.
- **For a missing safe system operation: widen the term of limits, bind
  only where the operations exist, or add a rule for safety obligations
  alone.** Not chosen: under the first and the third, a run could still
  write durable state that does not rest on the skipped file, which the
  rule on read errors declines to trust; under the second, a program
  would not conform when one mounted file system rejects a call.
- **Best-effort results at a limit.** Not chosen: partial-result rules
  grow complex, and ending the run gives the same safety.
- **No fetch at all during a check.** Not chosen: it bans ordinary
  behavior of git.
- **No acknowledgments in v0.1.** Not chosen: a tag whose only effect is
  a failure is a trap.
- **`every-part` and `outcome` as members of edges.** Not chosen: no use
  was clear, and the structure of edges gives the same conclusion.

## Consequences

A new revision label, a pin update, or a new `supersedes` edge creates a
new canonical object with a new content id that needs its own approval.
Each design states which results need which files, so that a missing
part holds back only those results. Downstream plugins and scripts can
read declared items, examples, and durable records through one canonical
JSON representation without re-parsing Markdown or code.
