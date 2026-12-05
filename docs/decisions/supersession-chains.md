<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Keep a supersession in force when its record is superseded
@decision supersession-chains v2
@cites identity-objects
A `@supersedes` edge stays effective when the declaration that holds it is itself superseded; only deprecation of that declaration or of an item that holds it, or a missing approval, stops the edge.

## Context

`spec/vocabulary.md` section 8.1 made a `@supersedes` edge effective
only when its source was in force. In a chain where `b` supersedes `a`
and `c` supersedes `b`, the record `b` is retired, so its edge to `a`
stops, and `a` comes back in force. On such a chain, `sinter check`
reported a citation of `b` and nothing for a citation of `a`. In
Sinter's own records, a record that superseded `rust-bridge` would
bring `parser-bridge` back in force. The rule is right for a source
that deprecation retires: a `@deprecated` record never took effect, so
the record that it names still holds.

## Decision

- A `@supersedes` edge is effective
  (`ontology#effective-supersedes-edge`) when neither its source nor a
  declared item holding that source is deprecated and, when its kind
  needs approval, the source is approved at its current revision.
  Whether a later edge supersedes the source does not matter.
- In a chain, every declaration before the end is retired. The end of
  the chain, which is in force, is the successor of each of them.
- A cycle of `@supersedes` edges is handled as before: each member
  counts as in force, and the `cycle` finding reports the cycle.

## Alternatives considered

- **Keep the rule of section 8.1, and have the author of `c` also
  write `@supersedes a`.** Not chosen: an author who forgets the second
  line brings `a` back in force, and no finding says so.

## Consequences

Whether a `@supersedes` edge is effective no longer depends on whether
its source is in force, so the tool needs no fixpoint to compute it.
Canonical edges hold only `kind` and `to` (`identity-objects`), so
Interchange carries no per-edge `live` field. A `@deprecated` source
still brings back the item that it superseded, although `@deprecated`
says that nothing replaces it; that case stays as it is until a project
needs it changed.
