<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Let `revises` edges decide which judgments count, and let a conflict decide nothing
@decision judgments-by-edges
@supersedes last-judgment-wins v1
@cites two-tree-checks
@cites reject-invalid-config
A new judgment names with `revises` the earlier judgments of the same object that it replaces; the latest counting judgments decide a state only when they agree; latest judgments that disagree decide neither state until a person settles them; and invalid `persons` bindings return no judgment-dependent result.

## Context

Record `last-judgment-wins` let the approval or decline with the greatest
`seq` decide whether a subject was approved. Under record
`two-tree-checks`, durable judgments live in `.sinter/objects/` on
ordinary branches and carry no `seq`, and no state depends on the order
of records. Two persons on two branches can judge the same declared
item, and neither saw the other's judgment. A judgment can also come
from a writer whom the project does not trust to judge. The question
stays which judgments of one object count, while the earlier choice, an
order of judgments, has nothing left to read.

## Decision

- **Edges replace an order.** A new judgment (`approval` or `decline`)
  names with `revises` each earlier judgment of the same object that it
  replaces. The latest judgments of an object are the counting judgments
  that no other counting judgment of that object replaces, directly or
  through the copied `revises` edges of a counting `void`. An approval
  may replace an approval. When a program writes a new judgment, it
  names every latest counting judgment of that object in `revises` so
  that writes stay deterministic and conflicts arise only across
  parallel branches. After a void withdraws the only latest judgment, a
  new judgment names no judgment with `revises`.
- **A conflict of judgments decides nothing.** When latest counting
  judgments of one object disagree (at least one `approval` and at least
  one `decline`), the object gets neither state (`"neither"`), and a
  `statement-conflict` finding reports the conflict. An approval and a
  decline in conflict leave a subject awaiting approval.
- **Non-counting judgments leave the graph.** A judgment or a void that
  does not count (for example, written by a person not in `persons`)
  replaces nothing and is never a latest judgment. Record
  `uniform-item-approval` governs the core judgment schemas, minimal
  `void` edges, and the ban on `agent` in core records.
- **The list of persons.** The design Approval declares an optional list
  of `persons`. When the list is bound, a judgment or a void counts only
  when its `by` is exactly the text of an entry of the list. An empty
  list counts no person. Under record `reject-invalid-config`, when the
  binding of `persons` is invalid, the program reports the invalid
  binding and returns no output or action that depends on it.
- **Judgments name exact objects.** Each `approval` and `decline` names
  one declared item by its exact content id (`judges`), so a judgment of
  another revision counts for nothing on the current revision.

## Alternatives considered

- **`supersedes` for judgments, a third word such as `replaces`, or
  `revises` only for declared items.** Not chosen: `supersedes` keeps
  two meanings, a third word adds a near-synonym, and each leaves two
  kinds of replacement by the kind of the source.
- **A negative judgment wins a conflict.** Not chosen: a stale decline
  on a parallel branch would silently override an approval instead of
  surfacing the disagreement.
- **A statement that does not count stays in the graph but is silent, or
  its effect depends on its cause.** Not chosen: anyone could erase a
  listed person's judgment by writing a statement that does not count.
- **After a void, a new judgment names the withdrawn judgment or the
  void.** Not chosen: replacement checks would need special cases and
  could not tell whether the writer saw the void.
- **An approval never replaces an approval.** Not chosen: a second
  person's approval names the earlier latest approvals so the chain
  stays deterministic.
- **Signing keys for judgments.** Left for later; the roadmap holds
  signed judgments.

## Consequences

In a conflict of an approval and a decline, no `declined` finding shows
the reason of the decline; the `statement-conflict` finding reports the
conflict instead. Statements written by unlisted persons stay in
`.sinter/objects/` and do not count. The list of persons does not stop
forgery of `by`, which v0.1 does not defend against; signed judgments
stay on the roadmap.
