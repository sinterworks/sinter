<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Findings
@design findings@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, files@r1, data-forms@r1,
    ontology@r1,
}
Locations identify files and text spans in a tree, and finding reports pair each reported condition with a finding ID and structured parts.

A finding reports a condition in a repository, such as a requirement
that no test cites. A location identifies a whole file or a span of
UTF-8 text in a tree, and line-and-column positions describe that span.
A finding report pairs a finding ID with a message and optional details
such as a location, a mark, and related messages.

## Locations and positions

@spec locations@r1

A location identifies a file in a tree, either as a whole file or as a
span of text within a UTF-8 file. Line-and-column positions describe
where a location's span starts and the position after the location,
including boundaries next to line endings and byte order marks.

### Definitions

#### Location

@term location@r1
@cites {
    files#path@r1,
    ontology#tree@r1,
    text#{
        text@r1, slice@r1, line@r1, position@r1, span@r1,
        valid-utf-8@r1, utf-8-text@r1,
    },
}

A boundary `b` of a `text` is **inside a line ending** when a line
ending of that text starts before `b` and ends after `b` (the boundary
between the carriage return and the line feed of a CRLF line ending).

A **location** in a `tree` is either:

- the valid `path` of a file of that tree alone (a location without a
  span); or
- the valid `path` of a file of that tree whose content is
  `valid-utf-8`, together with a `span` of the `utf-8-text` of that
  content whose start boundary and end boundary are not inside a line
  ending (a location with a span).

For a location with a span:

- The **start position** of the location is the start of its `span`
  (the `position` of the start boundary of that span).
- The **position after** the location is the `position` of the end
  boundary of its `span`.

A location without a span has no start position and no position after
it.

For a `text` `p` and two `position` values `s` and `a`, the **location
from `s` to `a` at `p`** in a `tree` is the unique location with a span
in that tree whose valid `path` is `p`, whose start position is `s`,
and for which the position after the location is `a`, when that tree
has such a location.

@example Start [positions](sinter:text#position@r1) and positions after
locations for [spans](sinter:text#span@r1) (written as
[slices](sinter:text#slice@r1) `(from, to)` of the
[text](sinter:text#text@r1)) across [lines](sinter:text#line@r1), CRLF
line endings, trailing line feeds, and a leading
[byte order mark](sinter:text#body@r1):

| text | span slice | start position | position after the location |
|---|---|---|---|
| `abc` | `(1, 2)` | line 1, column 2 | line 1, column 3 |
| `ab`, U+000A, `cd` | `(1, 4)` | line 1, column 2 | line 2, column 2 |
| `ab`, U+000A, `cd` | `(0, 3)` | line 1, column 1 | line 2, column 1 |
| `ab`, U+000D, U+000A, `cd` | `(2, 4)` | line 1, column 3 | line 2, column 1 |
| `a`, U+000A | `(0, 2)` | line 1, column 1 | line 2, column 1 |
| U+FEFF, `x` | `(1, 2)` | line 1, column 1 | line 1, column 2 |

In `ab`, U+000A, `cd`, the span `(0, 3)` ends after the line ending, so
the position after the location is line 2, column 1 (whereas the end of
that [span](sinter:text#span@r1) is line 1, column 3). In `ab`, U+000D,
U+000A, `cd`, boundary 3 lies inside the CRLF line ending, so no
location's span starts or ends at boundary 3; although boundaries 2 and
3 share line 1, column 3, that position uniquely identifies boundary 2.
In `a`, U+000A, the position after `(0, 2)` is line 2, column 1 even
though the text has only one line.

### Returning location positions

@req give-location-positions@r1
@cites {
    conformance#conforming-program@r1,
    text#{position@r1, span@r1},
    #location@r1,
}

For a `location` with a `span`:

- When returning the line number of the start position of the location,
  a conforming program must return the 1-based line number of that
  start position.
- When returning the column of the start position of the location, a
  conforming program must return the 1-based column of that start
  position.
- When returning the line number of the position after the location, a
  conforming program must return the 1-based line number of that
  position.
- When returning the column of the position after the location, a
  conforming program must return the 1-based column of that position.

For a `location` without a `span`, a conforming program must return no
line number and no column as the start position of that location or as
the position after that location.

### Test vectors

@schema location-position-vector@r1
@cites {
    data-forms#{
        json-value@r1, vector-line@r1, test-vector-set@r1,
        group-schema@r1, vector-meaning@r1,
    },
    text#{utf-8-text@r1, slice@r1, span@r1, position@r1},
    #{location@r1, give-location-positions@r1},
}

`location-position-vector` is a `group-schema` for group
`location-positions` in
[findings.test-vectors.jsonl](findings.test-vectors.jsonl) and tests
`give-location-positions`. That file is a `test-vector-set` of
`vector-line` entries whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.text` | string | `utf-8-text` of the content of the file of a `location` |
| `input.span` | object (optional) | `span` of a `location` with a span; absent for a location without a span |
| `input.span.from` | integer (`>= 0`) | start boundary (`from`) of the `span`, as a boundary (`slice`) of `input.text` |
| `input.span.to` | integer (`>= 0`) | end boundary (`to`) of the `span`, as a boundary (`slice`) of `input.text` |
| `values.start.line` | integer (`>= 1`, optional) | 1-based line number of the location's start `position` |
| `values.start.column` | integer (`>= 1`, optional) | 1-based column of the location's start `position` |
| `values.after.line` | integer (`>= 1`, optional) | 1-based line number of the `position` after the location |
| `values.after.column` | integer (`>= 1`, optional) | 1-based column of the `position` after the location |

In `values`, `start` and `after` either both appear (each with both
`line` and `column`, representing the expected start position and
position after the location) or both are absent (`values` is `{}`,
representing no line number and no column for either position). Each
`json-value` object in `input` and `values` holds only the members
listed in this table.

@example Sample lines testing
[give-location-positions](sinter:#give-location-positions@r1) for
[positions](sinter:text#position@r1) of a
[location](sinter:#location@r1) with a [span](sinter:text#span@r1)
and a location without a span
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#location-position-vector@r1","group":"location-positions","input":{"span":{"from":0,"to":3},"text":"ab\ncd"},"note":"the span ends right after a line ending, so the position after the location is in column 1 of line 2","values":{"after":{"column":1,"line":2},"start":{"column":1,"line":1}}}
{"form":"#location-position-vector@r1","group":"location-positions","input":{"text":"abc"},"note":"a location without a span has no start position and no position after it","values":{}}
```

## Finding reports

@spec finding-reports@r1

A finding reports one condition in a repository. Each finding has a
finding class, a subject, and a message. A finding can also have a
location, a mark, and related messages. A finding ID names a finding.

### Definitions

#### Message

@term message@r1
@cites text#{character@r1, text@r1}

A **message** is a non-empty `text` for people that holds no line feed
(U+000A) and no carriage return (U+000D). The program that returns a
message chooses the words of that message.

#### Finding subject

@term finding-subject@r1
@cites {
    identifiers#ack-line@r1,
    text#{character@r1, text@r1, production@r1},
    ontology#finding-class@r1,
}

Each finding has one **subject**: a `text` that names what the finding
is about, matches the `production` `subject` of `ack-line` in
Identifiers, and holds no line feed (U+000A).

#### Finding ID

@term finding-id@r1
@cites {
    text#text@r1,
    ontology#{finding-class@r1, tree@r1},
    #finding-subject@r1,
}

The **finding ID** of a finding is the `text` formed by `finding:`, the
name of the finding's `finding-class`, `:`, and the finding's subject,
in that order.

Two findings are the **same finding** when the names of their finding
classes are equal texts and their subjects are equal texts. Two
findings of different trees or from different runs of a program are
still the same finding when their finding-class names and subjects are
equal texts.

#### Related message

@term related-message@r1
@cites {
    ontology#{finding-class@r1, tree@r1},
    #{location@r1, message@r1},
}

A **related message** of a finding is a `message`, alone or paired with
a `location` in a `tree`, that helps explain the finding. When a related
message has a location, that location can belong to any tree, including
a tree other than the finding's tree.

The related messages of a finding form an unordered finite set, which
can be empty. Two related messages are equal when they have equal
messages and either neither has a location or both have the same
location in the same tree.

#### Mark

@term mark@r1
@cites {
    files#path@r1,
    text#{slice@r1, line@r1, span@r1},
    ontology#tree@r1,
    #{location@r1, message@r1},
}

Let `S` be a `location` with a `span` in a `tree` `T`, and let `b` be
the start boundary of `S`'s span. When `b` is a boundary of no `line`,
`S` has no mark.

Otherwise, let `L` be the line of which `b` is a boundary. A **mark** of
`S` pairs a `location` `M` in `T` with a `message`, where:

- `M` has the same valid `path` as `S`;
- `M` has a `span`; and
- both the start boundary and the end boundary of `M`'s span are
  boundaries of `S`'s span and boundaries of `L`.

#### Ackable finding

@term ackable-finding@r1
@cites ontology#{finding-class@r1, person@r1}

A `person` **acknowledges** a finding when that person states that they
know of the finding and accept that the finding remains. What that
person states is an **acknowledgment** of the finding by that person.

A finding is **ackable** when an acknowledgment of the finding by a
person can have effect.

#### Finding part

@term finding-part@r1
@cites {
    files#path@r1,
    text#{slice@r1, span@r1},
    ontology#{finding-class@r1, tree@r1},
    #{
        location@r1, message@r1, finding-subject@r1,
        related-message@r1, mark@r1, ackable-finding@r1,
    },
}

The **parts of a finding** are these:

- **tree**: the `tree` in which the finding reports its condition, or no
  tree when the finding reports a condition outside every tree;
- **finding class**: the name of the finding's `finding-class`;
- **subject**: the finding's `finding-subject`;
- **message**: a `message` that states what is wrong;
- **location**: one `location` in the finding's tree, or no location;
  when present, that location shows where the finding is, and a finding
  of no tree has no location;
- **mark**: one `mark` of the finding's location, or no mark; when
  present, the mark's `span` is the `slice` of the finding location's
  span that is at fault, and the mark's message states what is wrong
  there; a finding has no mark when the finding has no location, when
  that location has no span, or when that location has no mark;
- **related messages**: the set of the finding's `related-message`s, and
  each related message in that set;
- **ackable**: whether the finding is `ackable` (`ackable-finding`).

When a finding has no tree, no location, or no mark, that part is
absent. Each part of a part of a finding is also a part of that
finding:

| part | sub-parts |
|---|---|
| `location` | its valid `path` and, when present, its `span` |
| `mark` | its `location` and its `message` |
| `related-message` | its `message` and, when present, its `location` and that location's `tree` |

@example Suppose a [finding class](sinter:ontology#finding-class@r1)
`no-test` reports a requirement that no test cites. In a
[tree](sinter:ontology#tree@r1), line 41 of `docs/designs/billing.md`
holds `@req due-date@r2`, declaring `billing#due-date`, and no test
cites that requirement. Using the start
[position](sinter:text#position@r1) and the position after the location
for each [location](sinter:#location@r1), the finding has these parts:

| part | value |
|---|---|
| [tree](sinter:ontology#tree@r1) | that tree |
| [finding class](sinter:ontology#finding-class@r1) | `no-test` |
| [subject](sinter:#finding-subject@r1) | `billing#due-date` |
| [message](sinter:#message@r1) | `no test cites this requirement` |
| [location](sinter:#location@r1) | `docs/designs/billing.md`, from line 41, column 1 to line 41, column 17 |
| [mark](sinter:#mark@r1) | `docs/designs/billing.md`, from line 41, column 6 to line 41, column 14 (`due-date`), with message `cited by no test` |
| [related messages](sinter:#related-message@r1) | empty set |
| [ackable](sinter:#ackable-finding@r1) | ackable |

#### Path finding subject

@term path-finding-subject@r1
@cites {
    files#path@r1,
    text#{character@r1, text@r1, algorithm@r1},
    #finding-subject@r1,
}

A valid `path` **needs path encoding** when the valid path holds a line
feed (U+000A), starts with a space (U+0020) or a tab (U+0009), or ends
with a space (U+0020) or a tab (U+0009). The path-finding subject of a
valid path is a `finding-subject` for that valid path.

The path-finding subject of a valid path *f* is the text that these
steps return.

1. If *f* does not need path encoding, return *f*.
2. Let *s* be `/`.
3. For each *ch* of *f*, in order:
   1. Let *out* be *ch*.
   2. If *ch* is `%`, set *out* to `%25`.
   3. If *ch* is a line feed (U+000A), set *out* to `%0A`.
   4. If *ch* is a space (U+0020), set *out* to `%20`.
   5. If *ch* is a tab (U+0009), set *out* to `%09`.
   6. Append *out* to *s*.
4. Return *s*.

@example Path-finding subjects of [valid paths](sinter:files#path@r1) as
[finding subjects](sinter:#finding-subject@r1):

| valid path | path-finding subject |
|---|---|
| `docs/a.md` | `docs/a.md` |
| `100%.md` | `100%.md` |
| ` 100%.md` (leading space) | `/%20100%25.md` |
| `tmp.txt ` (trailing space) | `/tmp.txt%20` |
| `a`, U+000A, `b` | `/a%0Ab` |

### Returning finding parts

@req give-finding-parts@r1
@cites {
    conformance#conforming-program@r1,
    ontology#finding-class@r1,
    #finding-part@r1,
}

When a conforming program returns something as a part (`finding-part`)
of a finding that has that part, the program must return that part of
that finding. When a finding does not have a part, a conforming program
must return nothing as that part of that finding.

### Returning finding IDs

@req give-finding-ids@r1
@cites {
    conformance#conforming-program@r1,
    text#text@r1,
    ontology#finding-class@r1,
    #finding-id@r1,
}

When a conforming program returns a `text` as the finding ID of a
finding, the program must return the `finding-id` of that finding.

### Returning consistent findings

@req give-consistent-findings@r1
@cites {
    conformance#{conforming-program@r1, input@r1},
    ontology#{finding-class@r1, tree@r1},
    #{finding-id@r1, finding-part@r1},
}

In one run in which the `input` of a conforming program does not change,
the program must not return two different values as the same
`finding-part` of two findings that are the same finding (`finding-id`)
and that are either both of the same `tree` or both of no tree.

### Test vectors

@schema finding-id-vector@r1
@cites {
    conformance#conforming-program@r1,
    text#text@r1,
    ontology#finding-class@r1,
    data-forms#{
        json-value@r1, vector-line@r1, test-vector-set@r1,
        group-schema@r1, vector-meaning@r1,
    },
    #{finding-subject@r1, finding-id@r1, give-finding-ids@r1},
}

`finding-id-vector` is a `group-schema` for group `finding-ids` in
[findings.test-vectors.jsonl](findings.test-vectors.jsonl) and tests
`give-finding-ids`. That file is a `test-vector-set` of `vector-line`
entries whose meaning follows `vector-meaning`. Both `input` and
`values` are `json-value` objects holding only the members listed in
this table.

| field | type | meaning |
|---|---|---|
| `input.class` | string | name of the finding's `finding-class` |
| `input.subject` | string | the finding's `finding-subject` |
| `values.finding-id` | string | expected `finding-id` text when a conforming program returns a text as the finding ID of that finding |

@example Sample lines testing
[give-finding-ids](sinter:#give-finding-ids@r1) with
[finding-class](sinter:ontology#finding-class@r1),
[finding-subject](sinter:#finding-subject@r1), and
[finding-id](sinter:#finding-id@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#finding-id-vector@r1","group":"finding-ids","input":{"class":"no-test","subject":"billing#due-date"},"values":{"finding-id":"finding:no-test:billing#due-date"}}
{"form":"#finding-id-vector@r1","group":"finding-ids","input":{"class":"assay/out-of-cone-kill","subject":"billing#limit-amount"},"note":"namespaced extension finding class","values":{"finding-id":"finding:assay/out-of-cone-kill:billing#limit-amount"}}
{"form":"#finding-id-vector@r1","group":"finding-ids","input":{"class":"a","subject":"b:c"},"note":"a finding class name holds no :, so the first : after finding: ends the finding class name","values":{"finding-id":"finding:a:b:c"}}
```
