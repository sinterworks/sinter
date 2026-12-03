<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# End a run on invalid inputs, read errors, and missing required inputs
@decision fail-fast-runs
@supersedes reject-invalid-config v1
@cites layered-designs
When a run receives an invalid configuration binding or invalid run input, hits a read error on content that a result needs, lacks a needed part of a valid input, or reaches a resource limit, a conforming program ends the run, reports the fault, returns no other result of that run, and writes nothing durable, except where an owner design states a report that returns while the run continues.

## Context

When a run keeps partial results under an invalid configuration binding,
an invalid caller input, an unreadable file, or a missing base tree,
every component of the program must carry separate withholding rules for
each kind of fault, and users can act on incomplete check results.
One uniform fail-fast rule across invalid inputs, missing parts, and
resource limits simplifies every layer while preventing silent partial
runs.

The terms of this record come from Conformance
(`docs/designs/conformance.md`), Files (`docs/designs/files.md`),
Changes (`docs/designs/changes.md`), Object store
(`docs/designs/object-store.md`), and JUnit test evidence
(`docs/designs/junit.md`).

## Decision

- **End the run on faults.** Under `conformance#reject-invalid-inputs`,
  `conformance#report-missing-parts`, and
  `conformance#end-runs-at-limits`, whenever a run takes an invalid
  configuration binding (for any required parameter or any bound
  optional parameter), an invalid caller input (such as an invalid
  provided base commit, an invalid JUnit import narrowing, or an unknown
  runner profile name), a read error on content that a result needs, a
  missing required part (such as a missing base tree under
  `changes#base-comparison` or a missing git object in a
  `changes#repository-read`), or a resource limit, a conforming program
  ends the run, reports the fault, returns no other result of that run,
  and writes nothing durable.
- **Single-operation components end their own call.** Low-level
  single-operation components (such as `files#read-file` returning
  `"invalid"` or `"cannot read"`) keep their stated single-call report
  words and end that call with no other result.
- **Continuing reports stay explicit.** When an owner design explicitly
  states a report that returns while the run continues—as Object store
  does for `invalid-store-file` findings on a broken `.sinter/objects/`
  store—the program returns that report, withholds every result that
  depends on the invalid store (except what Object store states), and
  continues independent checks.

## Alternatives considered

- **Return the intersection of results over all valid parameter
  bindings.** Not chosen: computing intersections over malformed
  configuration adds specification and implementation complexity without
  helping users fix invalid settings.
- **Keep partial results from checks that do not read an invalid
  binding, an invalid import, or a missing part.** Not chosen: partial
  runs force every component to model per-fault withholding and risk
  users acting on incomplete check output.

## Consequences

Whole runs of Sinter share one fail-fast contract across invalid
configuration, invalid caller inputs, read errors on needed content,
missing required parts, and resource limits. Single-tree checks on a
shallow clone or commitless working tree require an explicit CLI flag
(`two-tree-checks`) rather than partial execution in two-tree mode.
A broken file inside `.sinter/objects/` gives `invalid-store-file`
findings, and the run continues with every check that does not need a
valid object store.
