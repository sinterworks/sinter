<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Give every object of Sinter one canonical form and one hash
@decision canonical-objects v2
@cites two-tree-checks
@cites store-files
@cites sha256
@cites core-tag-and-finding-set
@cites fail-fast-runs
@cites git-versions
Declared items, example blocks, durable records, and computed identity objects each have one canonical byte sequence and one SHA-256 content hash; every semantic result is defined over canonical objects; a program that could not read a needed file ends that run and writes nothing durable; and a program that reaches a limit of its own ends that run.

## Context

An earlier design hashed a declared item by the normalized text of its
extent and treated a JSON line as a view derived from text. Putting
durable records in `.sinter/objects/` (record `store-files`) and passing
scanned items between core components and plugins as canonical JSON
lines needs one deterministic byte form and one content hash for every
object, whether a program reads the object from text, from
`.sinter/objects/`, or from a stream.

In this record, an item is a thing that a design or a text declares,
such as a requirement, a schema, a term, or a decision record; an
example block is an `@example` block; and a record is a durable
statement stored in `.sinter/objects/`. The terms of this record come
from the designs in `docs/designs/`, chiefly Conformance
(`conformance.md`) and the Ontology (`ontology.md`).

## Decision

- **Objects and encodings.** Every declared item (decision records
  included), every example block (`core-tag-and-finding-set`), every
  durable record (`approval`, `decline`, `void`, and namespaced
  `<namespace>/<name>` extension records), and every computed identity
  object (`name`, `ext`, `pin`) has one canonical byte sequence and one
  SHA-256 content hash. Text files encode declared items and example
  blocks, `.sinter/objects/` encodes durable records, and Interchange
  streams wrap each object in the plain envelope `{"id","object"}`. In v0.1,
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
  obligations makes the unread content a missing part. When a run cannot
  read needed content, the program ends the run (`fail-fast-runs`),
  reports the missing part, returns no other result of that run, and
  writes nothing durable.
- **Limits.** When a program reaches a limit of its own, it ends that
  run, reports where it reached the limit as far as it can, gives no
  other result of that run, and writes nothing durable after it reaches
  that limit. Code from an input, such as the grammar of a language
  pack, that a program ends at its own bound on time, steps, or call
  depth counts as code that never ends, which is a fault of the input.
- **Fetches.** A check fetches no ref, fetches no object, and calls no
  host. When a local repository (such as a partial or shallow clone)
  lacks a git object that a result needs, the absent object is a missing
  part under `conformance#report-missing-parts`: the program ends the
  run and reports the missing part so the user can fetch the missing
  repository contents with git and rerun Sinter.
- **Acknowledgments.** In v0.1, only a `retired` finding whose source is
  a text declared item (not an `@example` block, a test, or a site) and
  whose cited item has no successor takes an acknowledgment (`@ack`).
  Only a declared item has a content hash that excludes `@ack` lines and
  that changes when its text changes. An example block has a content hash,
  but an `@ack` line inside the block is prose and changes that hash;
  tests, sites, and vector files have no content hash in v0.1. Each `@ack` line requires a
  non-empty subject and pins a prefix of that declared item's content
  hash. `retired` findings on `@example` blocks, tests, and sites, and
  `retired-form` findings in conformance vector files, are not ackable
  in v0.1.
- **Removed members.** Edges have no member `outcome`, no member
  `every-part`, and no `cone` code span in v0.1.

## Alternatives considered

- **A principle for v0.1 only, with other encodings on the roadmap.**
  Not chosen: canonical objects govern every layer, so the lower designs
  keep one rule from the start.
- **The hash of whatever bytes are stored.** Not chosen in favor of one
  hash of the canonical form, so that serialization order and whitespace
  never change an object's identity.
- **Findings as objects too.** Not chosen: `.sinter/objects/` would then
  hold derived check results alongside durable records.
- **Two hashes, one of normalized text and one of canonical bytes.**
  Not chosen: one canonical form needs one hash.
- **Ids with a prefix such as `o-`.** Not chosen: the dash style does
  not fit the other forms.
- **Emit optional `cone` spans on `sinter scan` claim records in v0.1.**
  Not chosen: `cone` stays deferred as an optional additive member on
  claim records in a later design.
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
- **Permit lazy object fetches during a check in a partial clone.** Not
  chosen: lazy fetches trigger repository-configured transport and
  credential helpers during a read, whereas running offline with lazy
  fetches disabled (`git-versions`) avoids remote code execution and
  lets the user fetch missing objects explicitly with git before
  rerunning Sinter.
- **No acknowledgments in v0.1.** Not chosen: a tag whose only effect is
  a failure is a trap.
- **Acknowledgments in a parent declared item that also cover `@example`
  blocks and bound vector files.** Not chosen: editing an example block
  or vector file does not change the parent declared item's content
  hash, so an acknowledgment would stay valid when the covered text
  changes.
- **A hash of normalized comment text for sites and tests.** Not chosen:
  tests and sites are not canonical objects in v0.1, and adding a second
  hash scheme outside canonical objects would widen the lower layers for
  a narrow case.
- **An empty `@ack` subject that matches every finding or produces
  `stale-ack`.** Not chosen: a missing subject leaves unclear which
  retired citation the author acknowledged, whereas making the subject
  required rejects malformed tags at parse time.
- **`every-part` and `outcome` as members of edges.** Not chosen: no use
  was clear, and the structure of edges gives the same conclusion.

## Consequences

A new revision label, a pin update, or a new `supersedes` edge creates a
new canonical object with a new content id that needs its own approval.
A read error on needed content or an absent git object in a partial or
shallow clone ends the run cleanly without partial results or durable
writes. Downstream plugins and scripts can read declared items, example
blocks, and durable records through one canonical JSON representation
without re-parsing Markdown or code.
