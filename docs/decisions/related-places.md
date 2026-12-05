<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Mark the part of a tag at fault and the places that relate to a finding
@decision related-places v2
@cites json-handling
@cites layered-designs
A finding marks the part of its tag line that is at fault and carries the other places that explain it, each with a message, represented in JSON as nested `location`, `mark`, and `related` objects (`dataflow#finding-record`) and in SARIF as `location.annotations` and `relatedLocations`.

## Context

A finding points at a tag line, citation span, or file. When a pinned
revision is suspect or a target is invalid, the fault sits in one part
of the line and the explanation often sits elsewhere (such as the cited
declaration or the first occurrence of a duplicate). Under
`layered-designs`, `findings.md`, `dataflow.md`, and `interchange.md`
represent finding parts uniformly with nested canonical JSON objects
(`json-handling`).

## Decision

- A finding can mark one single-line sub-span on the start line of its
  location, paired with a mark message (`findings#mark`).
- A finding carries a finite set of zero or more related messages
  (`findings#related-message`). Each related message holds a message
  text, alone or paired with a tree and a location (including a
  location in another tree, such as `"base"`).
- The finding ID excludes the mark and related messages. A related
  message under a historical path stays in the finding.
- In JSON (`dataflow#finding-record` and `docs/designs/interchange.md`),
  each finding carries nested `location`, `mark`, and `related`
  structures (omitting `tree` in tree export, and keeping `tree` in
  check streams).
- In SARIF 2.1.0 (`docs/designs/interchange.md`), primary spans stay in
  `physicalLocation.region`, marks map to `location.annotations`, and
  related messages map to `relatedLocations` (writing
  `physicalLocation` for checked-tree locations and `properties` for
  other-tree locations).

## Alternatives considered

- **Parallel flat arrays (`related_path`, `related_line`,
  `related_label`).** Not chosen: readers must zip arrays, absent
  locations need placeholders, and mismatched lengths cause defects.
- **Separate records of kind `related` joined by finding ID.** Not
  chosen: readers must join separate lines.
- **Flat mark fields and flat related objects.** Not chosen:
  `dataflow#finding-record` gives all finding parts one nested form
  across core analyses, plugins, and Interchange.

## Consequences

Core analyses, built-in plugins, Interchange JSON Lines, and SARIF
2.1.0 share one form of finding locations, single-line marks, and
related messages, and the form keeps the coordinates of the base tree.
