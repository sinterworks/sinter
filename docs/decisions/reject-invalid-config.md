<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Reject invalid configuration bindings without intersecting valid bindings
@decision reject-invalid-config
@cites layered-designs
When any configuration parameter binding fails schema validation, a conforming program reports the invalid binding and returns no output or action that depends on it, instead of taking intersections across all valid bindings.

## Context

Earlier drafts specified that when a configuration parameter binding
failed validation (for example, an invalid `persons` or `file-readers`
binding), a conforming program would withhold only findings that varied
across valid bindings—returning the intersection of outputs over all
valid bindings. That rule added heavy specification prose and complex
conformance vectors for malformed configuration that users must fix
before relying on check results.

The terms of this record come from Conformance
(`docs/designs/conformance.md`).

## Decision

- **No intersection across valid bindings.** Under
  `conformance#reject-invalid-inputs`, whenever a required parameter
  binding (or a bound optional parameter) fails its parameter schema, a
  conforming program reports the invalid input and returns no output and
  takes no action that depends on that input.
- **Uniform rule across every design.** Every design that takes a
  configuration parameter states directly that an invalid binding yields
  no result for requirements depending on that parameter, and removes
  valid-binding intersection clauses.

## Alternatives considered

- **Return the intersection of results over all valid parameter
  bindings.** Not chosen: computing intersections over malformed
  configuration adds specification and implementation complexity without
  helping users fix invalid settings.

## Consequences

Invalid configuration bindings produce one consistent rejection rule
across every layer. A binding that every check reads stops all check
output, while an invalid binding of one optional built-in plugin
withholds only the outputs that depend on that plugin's configuration.
