<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Name every thing by content id in objects and edges, with identity objects and one form of edge
@decision identity-objects
@cites canonical-objects
@cites two-tree-checks
@cites builtin-streaming-plugins
@cites uniform-item-approval
Every link of every object is an edge `{"kind","to"}` in one member `edges`, every `to` is a content id, and a name, an external item, or a pinned citation is a small computed identity object; core defines 14 object kinds alongside `<namespace>/<name>` extension records; and uniform rules of regularity hold across all kinds.

## Context

Record `canonical-objects` gives every object of Sinter one content id.
The terms of this record come from the Ontology
(`docs/designs/ontology.md`). An earlier form let an edge name a target
by text alone, gave edges scalar members such as `every-part` and
`outcome`, and used different member names for different relations.
Code that walks the graph and checks hashes then had to know each kind.
Under record `two-tree-checks`, declared items live only in text files,
the log branch and work-tracking kinds leave v0.1, and vector graph
tracking moves to the `vectors` plugin (`builtin-streaming-plugins`).

## Decision

- **One form of edge.** Every link of every object lives in the member
  `edges`, which is absent when empty. Each element is exactly
  `{"kind","to"}`, with no other member, and every `to` is a content
  id.
- **Three computed identity objects.** A declared-item name (`name`),
  an external item (`ext`), and a pinned citation (`pin`) are each a
  computed identity object whose content follows deterministically from
  its key. Every pinned text citation encodes locally as a fixed `pin`
  object holding only the cited `name` and the cited `label` (with no
  `target-kind` and no whole-tree lookup). No `void` withdraws an
  identity object, and `.sinter/objects/` stores no sidecar identity
  files.
- **Specifications hold `items` by `name`.** As a consequence of
  per-item approval (`uniform-item-approval`), a `spec`'s `items` edges
  target the `name` computed identity objects of its held declared
  items. Holding `name` identity objects preserves containment in the
  canonical object graph without changing the `spec`'s own content hash
  when a child item changes revision.
- **Replacement words.** `revises` names every replacement within one
  thing (declared items and judgments). `supersedes` names only a
  different declared item that an item replaces.
- **Same item.** Two declared items of two trees are the same item when
  they have the same name, whatever their kinds.
- **Rules of regularity across 14 core kinds and extensions:**
  1. one word for each kind (bare single-segment for the 14 core kinds
     `design`, `spec`, `schema`, `req`, `atom`, `term`, `decision`,
     `example`, `name`, `ext`, `pin`, `approval`, `decline`, `void`,
     and `<namespace>/<name>` with `sinter` reserved for extension
     records), used as the kind word of its content ids;
  2. every list is a set, sorted by the code point order of the
     canonical form of its elements, unless it is declared a sequence;
  3. one schema table in the Ontology holds all 14 core kinds beside the
     extension-record rule, specifying which kinds live in
     `.sinter/objects/`;
  4. a fixed rule says which objects carry `by`: every durable record
     (`approval`, `decline`, `void`, and v1 extension records where
     present), and no declared item, `example`, or computed identity
     object;
  5. core durable record schemas obey the `agent` and `about` rules of
     `uniform-item-approval`.

## Alternatives considered

- **Separate links, or one named member for each relation.** Put
  forward and not chosen in favor of one member `edges`; no further
  reason was recorded.
- **A kind may add scalar members to its edges, or an edge holds `to`
  or `ref`.** Not chosen: per-kind edge members break uniform graph
  traversal.
- **A member for the stated kind on `ext`.** Not chosen: it splits one
  external item into several identity objects.
- **Nonce objects for declared items too.** Not chosen: it ends plain
  authoring in Markdown, lets a copied nonce take over an item, and
  breaks forward citations.
- **Exact content-id pins resolved via a log branch instead of local
  `pin` objects.** Not chosen under record `two-tree-checks`: local
  `pin` objects work across two trees with no log branch, no
  `pin-cycle`, and no `ambiguous-pin`.
- **Include optional `target-kind` on `pin` objects from a whole-tree
  lookup.** Not chosen: looking up the cited item's kind in `T` couples
  an unedited citing item's canonical hash to edits, forward-pin
  resolutions, and duplicate targets elsewhere in the repository.
- **Keep `vector-set`, `vector-group`, `vector-group-def`, and work
  item kinds in the Ontology.** Not chosen under records
  `two-tree-checks` and `builtin-streaming-plugins`.
- **Same item only for the same kind and name.** Not chosen: changing a
  term into an atom would require a new name or a void and would break
  `name` identity objects.
- **The word `holds` for a specification's edge.** Put forward and not
  chosen, in favor of `items`; no further reason was recorded.

## Consequences

Generic graph code walks every core and extension object and checks its
hashes through one uniform `edges` representation. The Ontology stays at
14 core kinds plus `<namespace>/<name>` extensions with zero sidecar
identity files in `.sinter/objects/`. Tests, sites, persons, agents,
findings, and commits get no identity objects in v0.1.
