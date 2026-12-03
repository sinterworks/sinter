<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Dataflow
@design dataflow@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, data-forms@r1, files@r1,
    ontology@r1, findings@r1, object-store@r1, rfc/3339,
}
A dataflow graph connects pure transform nodes, host-reader nodes, caller sources, and write-only sinks over named multisets of `json-value` records and ends any run on a run fault.

In a dataflow graph, the conforming program runs an acyclic graph of
pure computation nodes and host-reader nodes. Caller source ports supply
configuration, identity, and initial stream records. Host-reader nodes
read caller-registered source slots using logical `(source, path)` keys.
Pure transform nodes consume unordered multisets of `json-value` stream
records and emit stream records onto named streams. The `finding` sink
and the `report` sink deduplicate their records. The `store-write` sink
applies validated writes and deletions inside `.sinter/` using logical
keys.

## Stream names and records

@spec records@r1

Node names and stream names follow a shared identifier grammar that
reserves the `sinter` namespace. Typed stream records encode byte
sequences, graph metadata, read intents, file contents, object
envelopes, findings, report sink notices, and store-write intents as
JSON values at the program boundary.

### Definitions

#### Node name

@term node-name@r1
@cites {
    text#text@r1,
    identifiers#{content-id@r1, namespace-name@r1},
}

A **node name** is a `text` that is an `object-kind-word` of
`identifiers#content-id`:

- a **core node name** matches `bare-kind-word` (a bare name with no
  `/`, such as `parser` or `file-reader`);
- an **extension node name** matches `namespace-name "/" bare-kind-word`
  (such as `acme/lint`), where `object-kind-word` excludes the reserved
  namespace `sinter`.

The **namespace** of an extension node name is the `text` that
`namespace-name` matches before `/`. A core node name has no namespace.

#### Stream name

@term stream-name@r1
@cites {
    text#text@r1,
    identifiers#{content-id@r1, namespace-name@r1},
}

A **stream name** is a `text` that is an `object-kind-word` of
`identifiers#content-id`:

- a **core stream name** matches `bare-kind-word`;
- an **extension stream name** matches
  `namespace-name "/" bare-kind-word`, where `object-kind-word` excludes
  the reserved namespace `sinter`.

The **namespace** of an extension stream name is the `text` that
`namespace-name` matches before `/`. A core stream name has no
namespace.

#### Slot name

@term slot-name@r1
@cites identifiers#segment@r1

A **slot name** is a `segment` (`identifiers#segment`) that names a
caller-registered source slot (such as `head`, `base`, `work`, or
`reports`) or scopes a local storage area inside `.sinter/local/`.

#### Reserved sink name

@term reserved-sink-name@r1
@cites #stream-name@r1

The three **reserved sink names** are the core `stream-name` values
`finding`, `report`, and `store-write`. Each reserved sink name names
one write-only terminal sink of a dataflow graph.

#### Metadata stream name

@term metadata-stream-name@r1
@cites #stream-name@r1

The **metadata stream name** is the core `stream-name` `active-streams`.
That name identifies the built-in metadata source stream of a dataflow
graph.

#### Byte payload

@schema byte-payload@r1
@cites {
    text#byte-sequence@r1,
    data-forms#{json-value@r1, hex-text@r1},
}

A **byte payload** is a `json-value` object holding only one member,
`hex`, whose value is a string that is the `hex-text` of a
`byte-sequence` (`""` for the empty byte sequence). The **bytes** of a
byte payload are the unique `byte-sequence` whose `hex-text` equals the
value of `hex`.

@example `{"hex":""}` represents the empty
[byte sequence](sinter:text#byte-sequence@r1) and `{"hex":"fffe"}`
represents the two bytes `0xFF 0xFE`
([hex-text](sinter:data-forms#hex-text@r1)). `{"hex":"FF"}` (uppercase
hex), `{"hex":"abc"}` (odd length), `{"hex":"00","extra":1}` (extra
member), and `"fffe"` (bare string) fail `byte-payload`.

#### Active-streams record

@schema active-streams-record@r1
@cites {
    text#code-point-order@r1,
    data-forms#json-value@r1,
    #{stream-name@r1, metadata-stream-name@r1},
}

An **active-streams record** is a `json-value` object holding only one
member:

| member | type | constraint |
|---|---|---|
| `streams` | array of strings | each element is a `stream-name` other than `metadata-stream-name` (`active-streams`), with no duplicate elements, sorted in `code-point-order` (`[]` when empty) |

#### Read-intent record

@schema read-intent-record@r1
@cites {
    files#path@r1,
    data-forms#json-value@r1,
    #slot-name@r1,
}

A **read-intent record** is a `json-value` object holding only these two
required members:

| member | type | constraint |
|---|---|---|
| `source` | string | valid `slot-name` |
| `path` | string | valid `path` (`files#path`) |

#### File-content record

@schema file-content-record@r1
@cites {
    files#{path@r1, file-read-result@r1},
    data-forms#json-value@r1,
    #{slot-name@r1, byte-payload@r1},
}

A **file-content record** is a `json-value` object holding only these
members:

| member | presence | type | constraint |
|---|---|---|---|
| `source` | required | string | valid `slot-name` |
| `path` | required | string | valid `path` (`files#path`) |
| `status` | required | string | one of `"found"`, `"no-file"`, `"symbolic-link"`, or `"not-a-regular-file"`, corresponding to `file-read-result` (`"found"` covers both `"found"` and `"not UTF-8"` regular files; the other three statuses correspond to `"no file"`, `"symbolic link"`, and `"not a regular file"`) |
| `content` | conditional | `byte-payload` | present when and only when `status` is `"found"` |

#### Object envelope

@schema object-envelope@r1
@cites {
    data-forms#json-value@r1,
    identifiers#content-id@r1,
    ontology#{object-kind@r1, object@r1, content-id@r1},
    #slot-name@r1,
}

An **object envelope** is a `json-value` object holding only these
members:

| member | presence | type | constraint |
|---|---|---|---|
| `id` | required | string | `identifiers#content-id` equal to `ontology#content-id` of `object` |
| `object` | required | `json-value` object | canonical `ontology#object` meeting `ontology#object-kind` |
| `tree` | optional | string | valid `slot-name` identifying the tree when tree-scoped |

@example The `"name"` [object](sinter:ontology#object@r1)
`{"kind":"name","name":"billing#cap","v":1}` has
[content ID](sinter:ontology#content-id@r1)
`name:0f17c8dd86ac60f052972d0be8ace0c2`, so
`{"id":"name:0f17c8dd86ac60f052972d0be8ace0c2","object":{"kind":"name","name":"billing#cap","v":1}}`
meets `object-envelope`. Changing any member of `object` without
updating `id` fails `object-envelope`.

#### Finding record

@schema finding-record@r1
@cites {
    text#{span@r1, position@r1, code-point-order@r1},
    files#path@r1,
    data-forms#{json-value@r1, canonical-form@r1},
    ontology#finding-class@r1,
    findings#{
        location@r1, message@r1, finding-subject@r1, finding-id@r1,
        related-message@r1, mark@r1, ackable-finding@r1, finding-part@r1,
        give-location-positions@r1,
    },
    #slot-name@r1,
}

A **finding record** encodes all `finding-part` values of one finding
(whose `finding-id` comes from `class` and `subject`) as a `json-value`
object holding only these members:

| member | presence | type | constraint |
|---|---|---|---|
| `tree` | optional | string | valid `slot-name`; absent for a finding of no tree |
| `class` | required | string | valid `finding-class` name |
| `subject` | required | string | valid `finding-subject` |
| `message` | required | string | valid `findings#message` |
| `ackable` | required | boolean | whether the finding is `ackable` (`ackable-finding`) |
| `location` | optional | finding-location object | present only when `tree` is present |
| `mark` | optional | finding-mark object | present only when `location` is present with `span` |
| `related` | required | array of related-message objects | duplicate-free array sorted in `code-point-order` of the `canonical-form` of each element (`[]` when empty) |

The nested objects of a finding record hold only the members and
constraints in this list:

- **Position object (`start` and `after`):** holds required integers
  `line` (`>= 1`) and `column` (`>= 1`), representing a 1-based
  `position` (`give-location-positions`).
- **Finding-span object (`span`):** holds required position objects
  `start` (the start position of the `location`) and `after` (the
  position after the `location`), which uniquely identify the `span` in
  that UTF-8 file (`findings#location`). Either
  `start.line < after.line`, or `start.line == after.line` and
  `start.column <= after.column`.
- **Finding-location object (`location`):** holds required `path` (a
  valid `files#path`) and optional `span` (a finding-span object; absent
  for a `location` without a span).
- **Finding-mark object (`mark`):** encodes a `mark` of the finding's
  `location` and holds required `span` (a finding-span object) and
  required `message` (`findings#message`), lying on the start line of
  `location.span` within its boundaries:
  `mark.span.start.line == location.span.start.line`,
  `mark.span.after.line == location.span.start.line`,
  `mark.span.start.column >= location.span.start.column`, and when
  `location.span.after.line == location.span.start.line`,
  `mark.span.after.column <= location.span.after.column`.
- **Related-message object (elements of `related`):** encodes a
  `related-message` and holds required `message` (`findings#message`)
  together with either both `tree` (a valid `slot-name`) and `location`
  (a finding-location object) or neither.

#### Report record

@schema report-record@r1
@cites {
    identifiers#content-id@r1,
    data-forms#json-value@r1,
    findings#message@r1,
    #slot-name@r1,
}

A **report record** carries one non-fatal report sink notice onto the
terminal `report` sink as a `json-value` object holding only these
members:

| member | presence | type | constraint |
|---|---|---|---|
| `kind` | required | string | `object-kind-word` of `identifiers#content-id` |
| `message` | required | string | valid `findings#message` |
| `tree` | optional | string | valid `slot-name` when the notice concerns a tree |
| `details` | optional | `json-value` object | structured notice data |

#### Store-write intent

@schema store-write-intent@r1
@cites {
    files#path@r1,
    identifiers#content-id@r1,
    data-forms#json-value@r1,
    findings#message@r1,
    ontology#{object-kind@r1, object@r1},
    object-store#store-file@r1,
    #{slot-name@r1, byte-payload@r1},
}

A **store-write intent** is a `json-value` object whose required string
member `op` selects one of four logical operations, holding only the
members listed for that `op`:

| `op` | members (beyond `op`) | constraints |
|---|---|---|
| `"object-write"` | `object` (required `json-value` object), `confirm` (optional array of strings) | `object` is a canonical `ontology#object` meeting `ontology#object-kind` whose `kind` is allowed in `.sinter/objects/` (`"approval"`, `"decline"`, `"void"`, or an extension record kind); when present, `confirm` is a non-empty array of `findings#message` strings supplied by the producer for display to a person before confirmation |
| `"object-delete"` | `id` (required string), `void` (required string) | `id` is an `identifiers#content-id` whose kind word is a withdrawable record kind (`"approval"`, `"decline"`, or an extension record kind); `void` is an `identifiers#content-id` whose kind word is `"void"` |
| `"local-write"` | `slot` (required string), `path` (required string), `content` (required `byte-payload`) | `slot` is a valid `slot-name` and `path` is a valid `files#path`, together naming the local path (`store-file`) `.sinter/local/<slot>/<path>` |
| `"local-delete"` | `slot` (required string), `path` (required string) | `slot` is a valid `slot-name` and `path` is a valid `files#path`, together naming the local path (`store-file`) `.sinter/local/<slot>/<path>` |

#### Stream kind

@term stream-kind@r1
@cites {
    text#text@r1,
    data-forms#json-value@r1,
    #{
        reserved-sink-name@r1, metadata-stream-name@r1,
        active-streams-record@r1, read-intent-record@r1,
        file-content-record@r1, object-envelope@r1, finding-record@r1,
        report-record@r1, store-write-intent@r1,
    },
}

A **stream kind** is one of eight `text` values that pair each stream
with its record schema:

| `stream-kind` | schema | where used |
|---|---|---|
| `"json-value"` | any `json-value` | declarable stream kind |
| `"read-intent"` | `read-intent-record` | declarable stream kind |
| `"file-content"` | `file-content-record` | declarable stream kind |
| `"canonical-object"` | `object-envelope` | declarable stream kind |
| `"finding"` | `finding-record` | declarable stream kind and built-in `finding` sink |
| `"report"` | `report-record` | built-in `report` sink (`reserved-sink-name`) |
| `"store-write"` | `store-write-intent` | built-in `store-write` sink (`reserved-sink-name`) |
| `"active-streams"` | `active-streams-record` | built-in `active-streams` stream (`metadata-stream-name`) |

The five **declarable stream kinds** for non-sink streams are
`"json-value"`, `"read-intent"`, `"file-content"`, `"canonical-object"`,
and `"finding"`.

### Validating stream records

@req validate-stream-record@r1
@cites {
    conformance#conforming-program@r1,
    data-forms#json-value@r1,
    #stream-kind@r1,
}

When a conforming program validates a `json-value` against a
`stream-kind`, the program must return `"valid"` when the `json-value`
meets the schema paired with that `stream-kind`, and must return
`"invalid"` otherwise.

### Test vectors

@schema record-vector@r1
@cites {
    data-forms#{
        json-value@r1, vector-line@r1, test-vector-set@r1,
        group-schema@r1, vector-meaning@r1,
    },
    #{stream-kind@r1, validate-stream-record@r1},
}

`record-vector` is a `group-schema` for group `records` in
[`dataflow.test-vectors.jsonl`](dataflow.test-vectors.jsonl) (a
`test-vector-set`) and tests `validate-stream-record`. Each line is a
`vector-line` whose meaning follows `vector-meaning`, omitting `needs`
and `values`.

| field | type | meaning |
|---|---|---|
| `input.kind` | string | `stream-kind` to validate against |
| `input.record` | `json-value` | candidate stream record |
| `result` | string | `"valid"` when `input.record` meets the schema of `input.kind`, `"invalid"` otherwise |

@example Sample lines testing
[validate-stream-record](sinter:#validate-stream-record@r1) on
[file-content-record](sinter:#file-content-record@r1) and
[object-envelope](sinter:#object-envelope@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#record-vector@r1","group":"records","input":{"kind":"file-content","record":{"content":{"hex":"fffe6100"},"path":"report.xml","source":"ext-reports","status":"found"}},"note":"found file with raw UTF-16LE byte-payload","result":"valid"}
{"form":"#record-vector@r1","group":"records","input":{"kind":"file-content","record":{"path":"secret.md","source":"head","status":"cannot-read"}},"note":"cannot-read is not a valid file-content status","result":"invalid"}
{"form":"#record-vector@r1","group":"records","input":{"kind":"canonical-object","record":{"id":"name:0f17c8dd86ac60f052972d0be8ace0c2","object":{"kind":"name","name":"billing#cap","v":1}}},"note":"valid computed identity name object-envelope without tree slot","result":"valid"}
```

## Graph validation and execution

@spec graph@r1

A graph descriptor declares streams, caller source ports, and active
nodes with their roles and connections. Validation checks graph
structure and extension output permissions before execution, and
execution runs the acyclic graph deterministically over unordered stream
multisets.

### Definitions

#### Read error

@term read-error@r1
@cites conformance#input@r1

A **read error** is a condition in which a valid `input` lacks a part
that a result needs because the program cannot read that part (for
example, the operating system refuses permission, reports an I/O error,
or offers no safe read operation).

#### Node descriptor

@schema node-descriptor@r1
@cites {
    data-forms#json-value@r1,
    #{node-name@r1, stream-name@r1},
}

A **node descriptor** is a `json-value` object holding only these five
required members:

| member | type | constraint |
|---|---|---|
| `name` | string | valid `node-name` |
| `role` | string | `"transform"` or `"host-reader"` |
| `required-inputs` | array of strings | duplicate-free array of `stream-name` values (`[]` when empty) |
| `optional-inputs` | array of strings | duplicate-free array of `stream-name` values disjoint from `required-inputs` (`[]` when empty) |
| `outputs` | array of strings | duplicate-free array of `stream-name` values (`[]` when empty) |

#### Graph descriptor

@schema graph-descriptor@r1
@cites {
    data-forms#json-value@r1,
    #{
        stream-name@r1, reserved-sink-name@r1, metadata-stream-name@r1,
        stream-kind@r1, node-descriptor@r1,
    },
}

A **graph descriptor** is a `json-value` object holding only these three
required members:

| member | type | constraint |
|---|---|---|
| `streams` | `json-value` object | maps each declared `stream-name` (other than any `reserved-sink-name` and `metadata-stream-name`) to one declarable `stream-kind` |
| `sources` | array of strings | duplicate-free array of `stream-name` values, each present as a key of `streams`, naming the caller source ports of the graph |
| `nodes` | array of `node-descriptor` | active nodes of the graph (`[]` when empty) |

#### Active-stream list

@term active-stream-list@r1
@cites {
    text#code-point-order@r1,
    #{stream-name@r1, graph-descriptor@r1},
}

For a `graph-descriptor` `G`, the **active streams** of `G` are the set
of every `stream-name` that belongs to `G.sources` or to `n.outputs` of
at least one node `n` in `G.nodes`. The **active-stream list** of `G` is
the array of all stream names in the active streams of `G`, sorted in
`code-point-order` with no duplicates.

#### Valid graph

@term valid-graph@r1
@cites {
    #{
        node-name@r1, stream-name@r1, reserved-sink-name@r1,
        metadata-stream-name@r1, stream-kind@r1, node-descriptor@r1,
        graph-descriptor@r1, active-stream-list@r1,
    },
}

A `graph-descriptor` `G` is a **valid graph** when all six of these
conditions hold, and is invalid otherwise:

1. **Unique node names:** no two `node-descriptor` elements in `G.nodes`
   have the same `name`.
2. **Valid output ports:** every stream `s` in `outputs` of any node `n`
   in `G.nodes` is not an element of `G.sources`, and is either a
   `reserved-sink-name` or a key of `G.streams`. When `n.role` is
   `"host-reader"`, `n.outputs` holds no `reserved-sink-name`.
3. **Write-only terminal sinks:** no stream in `required-inputs` or
   `optional-inputs` of any node in `G.nodes` is a `reserved-sink-name`.
4. **Required inputs covered:** every stream in `required-inputs` of
   every node in `G.nodes` is either `metadata-stream-name`
   (`active-streams`) or a member of the active streams of `G`
   (`active-stream-list`).
5. **Extension output confinement:** for every node `n` in `G.nodes`
   whose `name` is an extension `node-name` with namespace `ns`, every
   stream `s` in `n.outputs` satisfies at least one of these three
   conditions:
   - `s` is an extension `stream-name` with namespace `ns`;
   - `s` is a core `stream-name` whose `stream-kind` is `"read-intent"`,
     `"finding"`, or `"canonical-object"`; or
   - `s` is a `reserved-sink-name`.
6. **Bipartite acyclicity:** the directed bipartite graph whose node
   vertices are the nodes in `G.nodes` and whose stream vertices are all
   stream names referenced in `G` (a node vertex and a stream vertex are
   distinct even when their names are equal), with a directed edge
   `n -> s` for each `s` in `n.outputs` and a directed edge `s -> n` for
   each `s` in `n.required-inputs` or `n.optional-inputs`, contains no
   directed cycle.

#### Graph execution

@term graph-execution@r1
@cites {
    files#{directory-tree@r1, file-read-result@r1},
    data-forms#json-value@r1,
    ontology#{tree@r1, person@r1},
    object-store#agent-marker@r1,
    #{
        node-name@r1, slot-name@r1, metadata-stream-name@r1,
        stream-kind@r1, byte-payload@r1, active-streams-record@r1,
        read-intent-record@r1, file-content-record@r1,
        object-envelope@r1, finding-record@r1, report-record@r1,
        graph-descriptor@r1, active-stream-list@r1, valid-graph@r1,
        read-error@r1, evaluate-finding-sink@r1,
        evaluate-store-write-sink@r1,
    },
}

A **graph execution** runs a `graph-descriptor` `G` on these run inputs:

| run input | meaning |
|---|---|
| caller source map | maps every caller source port in `G.sources` (with no missing or extra keys) to one finite multiset of `json-value` stream records |
| caller source slots | maps each registered `slot-name` to one `directory-tree` or `tree` |
| store-write sink inputs (optional) | a target working tree (`directory-tree`), an optional base `tree`, an optional bound list of `person` names whose voids count, whether the run is an agent execution (`agent-marker`), and whether a person supplied confirmation (requested after computing the batch's confirmation display items and before applying any change) |

The execution follows these rules:

- **Stream multisets:** every stream holds an unordered finite multiset
  of `json-value` stream records. A stream with two or more producing
  nodes holds the multiset sum of its producers' emissions, preserving
  multiplicity.
- **Built-in metadata stream:** `metadata-stream-name`
  (`active-streams`) holds the singleton multiset containing the
  `active-streams-record` whose `streams` member is the
  `active-stream-list` of `G`.
- **Optional zero-producer inputs:** a stream listed in a node's
  `optional-inputs` that is not `active-streams` and is not in the
  active streams of `G` holds the empty multiset (zero stream records).
- **Pure `transform` nodes:** each node with `role` `"transform"` maps
  its input multisets deterministically to its output multisets
  independently of record arrival order and performs no filesystem,
  network, or external-process input or output. A **node fault** is a
  failure that a `"transform"` node reports for its inputs (for example,
  rejecting an invalid caller configuration binding).
- **`host-reader` nodes:** each node with `role` `"host-reader"` runs as
  part of the program and reads only from caller-registered source slots
  (never exposing raw operating-system pathnames to nodes). When a
  `host-reader` node takes one or more `"read-intent"` input streams and
  emits onto a `"file-content"` output stream, the node first checks
  that each `read-intent-record`'s `source` names a registered caller
  source slot before any file lookup. Next, the node deduplicates
  intents across its `"read-intent"` inputs by `(source, path)`. For
  each unique `(source, path)` targeting a `directory-tree` slot, the
  node emits one `file-content-record` according to `file-read-result`
  (`"found"` with the regular file's raw `byte-payload` bytes whether or
  not the bytes are valid UTF-8, or `"no-file"`, `"symbolic-link"`, or
  `"not-a-regular-file"`; `"cannot read"` is a `read-error`). For each
  unique `(source, path)` targeting a `tree` slot, the node emits
  `"found"` with the file's `byte-payload` bytes when the tree holds a
  file at `path`, and `"no-file"` otherwise. A `host-reader` node with
  no `"read-intent"` input stream reads only metadata (such as path
  listings) from caller-registered source slots according to its node
  contract and reads no file bytes.
- **Runtime extension confinement:** for an extension node `<ns>/<name>`
  (`node-name`), every `finding-record` emitted onto an intermediate
  `"finding"` stream has a `class` with namespace `ns`, every
  `object-envelope` emitted onto a `"canonical-object"` stream has
  `object.kind` with namespace `ns`, every `report-record` emitted onto
  `report` has a `kind` with namespace `ns`, and every emission onto the
  terminal `finding` or `store-write` sink meets the confinement rule of
  `evaluate-finding-sink` or `evaluate-store-write-sink`.
- **Run faults:** any of the following conditions is a **run fault**:
  1. `G` fails `valid-graph`;
  2. the caller source map has a missing port, an extra port, a value
     that is not an array, or a stream record failing its `stream-kind`
     schema;
  3. caller source slots hold an invalid `slot-name` key;
  4. a node emits a stream record failing the schema of its output
     `stream-kind`;
  5. a `read-intent-record` names an unregistered source slot;
  6. a `read-error` occurs on any read that a `host-reader` performs;
  7. a `"transform"` node reports a node fault;
  8. an extension node breaks runtime extension confinement;
  9. a condition of `evaluate-finding-sink` fails;
  10. `store-write` receives emissions when no target working tree is
      supplied, a condition of `evaluate-store-write-sink` fails, or the
      operating system refuses or fails a write or deletion during
      application.

@example An acyclic multi-hop topology places an earlier discovery
`host-reader` node ([node-descriptor](sinter:#node-descriptor@r1)) that
lists paths from registered source slots ahead of a `"transform"` node
that selects paths onto a `"read-intent"` stream
([stream-kind](sinter:#stream-kind@r1)) and a later byte-reading
`host-reader` node that fetches bytes only for those deduplicated
`(source, path)` intents.

### Validating graphs

@req validate-graph@r1
@cites {
    conformance#conforming-program@r1,
    data-forms#json-value@r1,
    #valid-graph@r1,
}

When a conforming program validates a `json-value` as a graph
descriptor, the program must return `"valid"` when that value is a
`valid-graph`, and must return `"invalid"` otherwise.

### Running dataflow graphs

@req run-graph@r1
@cites {
    conformance#{
        conforming-program@r1, report@r1, safety-obligation@r1,
        reject-invalid-inputs@r1, report-missing-parts@r1,
    },
    files#{
        directory-tree@r1, follow-no-symbolic-links@r1,
        avoid-blocking-on-special-files@r1,
        keep-directory-trees-unchanged@r1, gain-no-privileges@r1,
    },
    #{
        active-streams-record@r1, read-intent-record@r1,
        report-record@r1, graph-execution@r1, validate-stream-record@r1,
        evaluate-finding-sink@r1, evaluate-store-write-sink@r1,
    },
}

When a conforming program runs a dataflow graph under `graph-execution`
and no run fault occurs, the program must satisfy all of these
obligations:

- deliver the built-in `active-streams-record` on `active-streams` and
  empty multisets for zero-producer optional inputs;
- sum multisets across multiple producers of a stream and deduplicate
  `(source, path)` intents at `host-reader` nodes;
- validate every caller source stream record and every emitted stream
  record against `validate-stream-record` and enforce runtime extension
  confinement per producing node;
- return the terminal `finding` sink results (`evaluate-finding-sink`),
  the deduplicated terminal `report` sink notices (each equal
  `report-record` once), and the durable effects and confirmation
  display items of `store-write` (`evaluate-store-write-sink`); and
- produce the same terminal results and durable effects for every valid
  topological evaluation order of nodes and every arrival order of
  stream records in input multisets.

When any run fault under `graph-execution` occurs, the program must end
the run, return a conformance `report` identifying the fault (under
`reject-invalid-inputs` or `report-missing-parts`) or, for an
operating-system refusal or failure during application, an output
identifying that refusal or failure, return no `finding` sink results
and no `report` sink notices, and write and delete nothing durable,
other than writes or deletions that `evaluate-store-write-sink` already
applied before an operating-system refusal or failure during
application.

When a `host-reader` node reads a registered `directory-tree` source
slot, the program must obey `follow-no-symbolic-links`,
`avoid-blocking-on-special-files`, `keep-directory-trees-unchanged`, and
`gain-no-privileges`, and must read file bytes only for valid
`read-intent-record` targets inside registered source slots
(`safety-obligation`).

When another process modifies an input directory tree or source slot
while a conforming program runs a dataflow graph, what the program
returns is a matter of quality of implementation; every
`safety-obligation` still holds.

### Test vectors

Test vectors for `graph` live in
[`dataflow.test-vectors.jsonl`](dataflow.test-vectors.jsonl) as a
[test-vector set](sinter:data-forms#test-vector-set@r1). Neither group
uses `needs`.

#### Graph validation vectors

@schema graph-vector@r1
@cites {
    data-forms#{
        json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    #{graph-descriptor@r1, valid-graph@r1, validate-graph@r1},
}

`graph-vector` is a `group-schema` for group `graphs` and tests
`validate-graph`. Each line is a `vector-line` whose meaning follows
`vector-meaning`, omitting `values`.

| field | type | meaning |
|---|---|---|
| `input` | `json-value` | candidate `graph-descriptor` |
| `result` | string | `"valid"` when `input` is a `valid-graph`, `"invalid"` otherwise |

@example Sample lines testing [validate-graph](sinter:#validate-graph@r1)
on a valid multi-hop [node descriptor](sinter:#node-descriptor@r1) graph
and a disallowed extension output
([valid-graph](sinter:#valid-graph@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#graph-vector@r1","group":"graphs","input":{"nodes":[{"name":"discover","optional-inputs":[],"outputs":["paths"],"required-inputs":[],"role":"host-reader"},{"name":"select","optional-inputs":[],"outputs":["intents"],"required-inputs":["paths"],"role":"transform"},{"name":"fetch","optional-inputs":[],"outputs":["files"],"required-inputs":["intents"],"role":"host-reader"},{"name":"check","optional-inputs":[],"outputs":["finding"],"required-inputs":["files"],"role":"transform"}],"sources":[],"streams":{"files":"file-content","intents":"read-intent","paths":"json-value"}},"note":"acyclic multi-hop host-reader topology separating discovery from byte reads","result":"valid"}
{"form":"#graph-vector@r1","group":"graphs","input":{"nodes":[{"name":"acme/lint","optional-inputs":[],"outputs":["core-state"],"required-inputs":[],"role":"transform"}],"sources":[],"streams":{"core-state":"json-value"}},"note":"extension node cannot declare output to bare json-value stream","result":"invalid"}
```

#### Execution vectors

@schema execution-vector@r1
@cites {
    text#code-point-order@r1,
    files#path@r1,
    data-forms#{
        json-value@r1, canonical-form@r1, vector-line@r1,
        group-schema@r1, vector-meaning@r1,
    },
    #{
        slot-name@r1, byte-payload@r1, finding-record@r1,
        report-record@r1, graph-descriptor@r1, graph-execution@r1,
        run-graph@r1, evaluate-finding-sink@r1,
    },
}

`execution-vector` is a `group-schema` for group `execution` and tests
`run-graph` and `evaluate-finding-sink` for runs with no target working
tree supplied for `store-write`. Each line is a `vector-line` whose
meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.graph` | `json-value` | candidate `graph-descriptor` |
| `input.sources` | object | candidate caller source map (`json-value` object; a missing port, extra port, non-array value, or malformed stream record is a run fault under `graph-execution`) |
| `input.source-slots` | object (optional) | `{}` when omitted; maps each registered `slot-name` to `{"error":"read-error"}` or to an object mapping valid `files#path` keys to `{"status":"found","content":<byte-payload>}`, `{"status":"no-file"}`, `{"status":"symbolic-link"}`, `{"status":"not-a-regular-file"}`, or `{"status":"read-error"}` (an absent path key represents `"no-file"`) |
| `input.transforms` | object (optional) | `{}` when omitted; maps each `"transform"` node name to `{"cases":[...]}` where each case holds a distinct `when` (mapping every declared input stream of that node to an array matched as an unordered multiset) and either `fault: true` or `emit` (mapping a subset of that node's output stream names to emitted arrays, defaulting omitted outputs to `[]`) |
| `result` | string | `"ok"` when the run completes with no run fault, `"failed"` when the run ends on a run fault |
| `values.findings` | array of `finding-record` (optional) | deduplicated terminal `finding` sink records sorted in `code-point-order` of `canonical-form` when `result` is `"ok"`; absent (`values` is `{}`) when `result` is `"failed"` |
| `values.reports` | array of `report-record` (optional) | deduplicated terminal `report` sink notices sorted in `code-point-order` of `canonical-form` when `result` is `"ok"`; absent (`values` is `{}`) when `result` is `"failed"` |

In `execution` vectors, every `host-reader` node has one of two shapes:

- a byte-reading `host-reader` takes one or more `"read-intent"` input
  streams and declares one `"file-content"` output stream (and no other
  outputs), reading `input.source-slots` by exact path key for each
  deduplicated `(source, path)` intent and ending the run when the slot
  of an intent holds `{"error":"read-error"}`;
- a discovery `host-reader` takes no `"read-intent"` input stream and
  declares one `"json-value"` output stream (and no other outputs),
  emitting one `{"paths":[<sorted path keys>],"source":<slot>}`
  record per registered slot in `input.source-slots` (listing every
  path key present in `input.source-slots[slot]` regardless of its
  status, sorted in `code-point-order`) without reading file bytes
  (ending the run only when a slot holds `{"error":"read-error"}`).

Every valid `execution` vector input uses only those two `host-reader`
shapes, supplies no target working tree (so any emission onto
`store-write` is a run fault under `graph-execution`), and provides
either a matching case or explicit `fault: true` for every `"transform"`
node reached (a reached `"transform"` node with no matching case is an
invalid vector input).

@example Sample lines testing [run-graph](sinter:#run-graph@r1) for
[active-streams-record](sinter:#active-streams-record@r1) delivery and
for runtime extension confinement on an intermediate
[finding-record](sinter:#finding-record@r1) stream
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#execution-vector@r1","group":"execution","input":{"graph":{"nodes":[{"name":"c","optional-inputs":["opt"],"outputs":["report"],"required-inputs":["active-streams"],"role":"transform"}],"sources":[],"streams":{}},"sources":{},"transforms":{"c":{"cases":[{"emit":{"report":[{"kind":"meta","message":"opt producer absent"}]},"when":{"active-streams":[{"streams":["report"]}],"opt":[]}}]}}},"note":"active-streams lists no opt stream when optional producer is absent","result":"ok","values":{"findings":[],"reports":[{"kind":"meta","message":"opt producer absent"}]}}
{"form":"#execution-vector@r1","group":"execution","input":{"graph":{"nodes":[{"name":"acme/lint","optional-inputs":[],"outputs":["raw"],"required-inputs":[],"role":"transform"},{"name":"forward","optional-inputs":[],"outputs":["finding"],"required-inputs":["raw"],"role":"transform"}],"sources":[],"streams":{"raw":"finding"}},"sources":{},"transforms":{"acme/lint":{"cases":[{"emit":{"raw":[{"ackable":true,"class":"no-test","message":"missing test","related":[],"subject":"billing#cap","tree":"head"}]},"when":{}}]},"forward":{"cases":[]}}},"note":"extension node emitting bare core finding class onto intermediate finding stream fails the run","result":"failed","values":{}}
```

## Terminal sinks and execution safety

@spec host@r1

Terminal sinks validate producer permissions, enforce finding
consistency, and guard targeted writes and deletions inside `.sinter/`.

### Evaluating the finding sink

@req evaluate-finding-sink@r1
@cites {
    conformance#{
        conforming-program@r1, report@r1, reject-invalid-inputs@r1,
    },
    ontology#finding-class@r1,
    findings#{
        finding-id@r1, finding-part@r1, give-finding-parts@r1,
        give-finding-ids@r1, give-consistent-findings@r1,
    },
    #{node-name@r1, finding-record@r1},
}

When a conforming program evaluates a finite multiset of
`(producer, record)` emissions sent to the terminal `finding` sink:

- An emission is **valid** when `producer` is a valid `node-name`,
  `record` meets `finding-record`, and, whenever `producer` is an
  extension `node-name` with namespace `ns`, `record.class` is an
  extension `finding-class` with namespace `ns` (checked per emission
  before deduplication).
- Equal `finding-record` objects collapse to one finding regardless of
  arrival order.
- When two distinct `finding-record` objects share the same `finding-id`
  and are either both of the same `tree` slot or both of no tree, or
  when any emission is not valid, the program must end the run, return a
  conformance `report` identifying the fault (`reject-invalid-inputs`),
  return no finding results, and write nothing durable
  (`give-consistent-findings`).
- Otherwise, the program must return each distinct `finding-record`
  once, with all of its `finding-part` values (`give-finding-parts`) and
  `finding-id` (`give-finding-ids`).

### Evaluating the store-write sink

@req evaluate-store-write-sink@r1
@cites {
    rfc/3339,
    conformance#{
        conforming-program@r1, report@r1, resource-limit@r1,
        safety-obligation@r1, reject-invalid-inputs@r1,
        report-missing-parts@r1,
    },
    text#code-point-order@r1,
    files#{directory-tree@r1, file-kind@r1},
    data-forms#canonical-byte-sequence@r1,
    ontology#{
        tree@r1, person@r1, object@r1, content-id@r1,
        object-withdrawal@r1, statement@r1, void-statement@r1,
        write-judgments-only-for-persons@r1,
    },
    object-store#{
        object-path@r1, store-file@r1, valid-object-file@r1,
        accepted-record@r1, agent-marker@r1, write-object-files@r1,
        write-only-accepted-records@r1, write-no-agent-statements@r1,
        limit-store-writes@r1, keep-store-files-unchanged@r1,
        limit-store-deletions@r1, write-no-file-after-stop@r1,
        write-no-file-after-read-error@r1,
    },
    #{
        node-name@r1, byte-payload@r1, store-write-intent@r1,
        read-error@r1,
    },
}

This requirement binds a conforming program when the program evaluates a
finite multiset of `(producer, intent)` emissions sent to the terminal
`store-write` sink against a target working tree (`directory-tree`),
with an optional base `tree`, an optional bound list of `person` names
whose voids count, whether the run is an agent execution
(`agent-marker`), and whether a person supplied confirmation.

Before applying any write or deletion, the program must evaluate
conditions 1 through 5 on the pre-write state. Before asking a person
for confirmation, the program must show that person every `confirm`
display item across all `"object-write"` intents of the batch. When any
`read-error` occurs in the run (including during inspection of these
conditions) or any pre-write check of conditions 1 through 5 fails, the
program must end the run, return a conformance `report` identifying the
fault (under `reject-invalid-inputs` or `report-missing-parts`), return
no other result, and write and delete nothing durable
(`write-no-file-after-read-error`):

1. **Structural validity and slot confinement:** every `producer` is a
   valid `node-name` and every `intent` meets `store-write-intent`. When
   `producer` is a core `node-name`, a `"local-write"` or
   `"local-delete"` intent holds a `slot` equal to `"sinter"`. When
   `producer` is an extension `node-name` with namespace `ns`, an
   `"object-write"` intent holds an `object` whose `kind` has namespace
   `ns`, an `"object-delete"` intent holds an `id` whose kind word has
   namespace `ns`, and a `"local-write"` or `"local-delete"` intent
   holds a `slot` equal to `ns`.
2. **Deduplication and batch conflicts:** equal intents collapse to one
   regardless of arrival order. For each `"object-write"`, its target
   path is the `object-path` of `object`; for each `"object-delete"`,
   its target path is the `object-path` formed from the 32 hex digits of
   `id`; for each `"local-write"` and `"local-delete"`, its target local
   path (`store-file`) is `.sinter/local/<slot>/<path>`. None of these
   conflicts occurs in the batch:
   - the same `object-path` appears in both an `"object-write"` and an
     `"object-delete"`;
   - the same local path appears in both a `"local-write"` and a
     `"local-delete"`, or in two `"local-write"` intents with differing
     `byte-payload` bytes;
   - one local path in the batch is a proper path-segment prefix of
     another local path in the batch.
3. **Agent execution, confirmation, and core statement timestamps:**
   when the batch holds any `"object-write"` whose `object` is a core
   `statement` (`"approval"`, `"decline"`, or `"void"`), the run is not
   an agent execution (`write-no-agent-statements`), and the `ts` member
   of that statement, when present, matches, as a narrowing of
   `rfc/3339`, the `date-time` rule and calendar restrictions
   (`rfc/3339#section-5.6` and `rfc/3339#section-5.7`) with uppercase
   `T`, time offset `Z`, no fraction of a second, and seconds from `00`
   to `59` (no leap second `60`). When the batch holds an
   `"object-write"` of a core `statement` or any `"object-write"` intent
   carries optional producer-supplied `confirm` display items, a
   `person` supplied confirmation outside standard input, arguments, and
   environment after seeing every `confirm` display item of the batch
   (`write-judgments-only-for-persons`).
4. **Targeted `"void"` validation and withdrawal deletion:**
   - For each `"void"` `"object-write"` (`void-statement`) whose
     `withdraws` edge names content ID `w`, let `p_w` be the
     `object-path` formed from the 32 hex digits of `w`. Without
     following any symbolic link, no ancestor of `p_w` in the pre-write
     target working tree blocks traversal; when `p_w` exists in the
     pre-write target working tree, that entry is a `valid-object-file`
     whose canonical object has `content-id` equal to `w`; when `p_w` is
     absent in the pre-write target working tree, the optional base tree
     holds such a `valid-object-file` at `p_w`
     (`write-only-accepted-records`). Let `X` be that canonical object.
     When `X` is an `"approval"`, a `"decline"`, or an extension record
     with `v` equal to `1`, the `"void"` object's set of `revises` edges
     equals `X`'s set of `revises` edges (`accepted-record`).
   - For each `"object-delete"` (`id`, `void`), let `p_id` and `p_void`
     be the `object-path` values formed from the 32 hex digits of `id`
     and `void`. Without following any symbolic link, the pre-write
     target working tree holds an existing regular file at `p_id` that
     is a `valid-object-file` whose canonical object `X` has
     `content-id` equal to `id`. Either the batch itself holds an
     `"object-write"` whose canonical object `V` has `content-id` equal
     to `void`, or the pre-write target working tree holds an existing
     regular file at `p_void` that is a `valid-object-file` whose
     canonical object `V` has `content-id` equal to `void`. `V`'s
     `withdraws` edge names `id`, `V`'s set of `revises` edges equals
     `X`'s set of `revises` edges when `X` is an `"approval"`, a
     `"decline"`, or an extension record with `v` equal to `1`
     (`accepted-record`), and `V`'s `by` value belongs to the bound
     `person` list when that list is bound (`object-withdrawal`,
     `limit-store-deletions`).
5. **Targeted filesystem confinement and pre-write path checks:**
   without following any symbolic link (`file-kind`):
   - each `"object-write"` leaves an existing equal regular file at its
     `object-path` unchanged, creates any missing directory of
     `.sinter`, `.sinter/objects`, and `<xx>` and writes
     `canonical-byte-sequence` when absent, and fails on any
     non-directory ancestor, blocking non-regular entry, or differing
     regular file (`write-object-files`, `keep-store-files-unchanged`);
   - each `"local-write"` creates any missing directory of `.sinter`,
     `.sinter/local`, `.sinter/local/<slot>`, and subdirectories on its
     target local path and creates or replaces a regular file at its
     target local path, failing on any non-directory ancestor or
     non-regular target;
   - each `"local-delete"` removes an existing regular file at its
     target local path, leaves an absent target local path unchanged,
     and fails on any non-directory ancestor or non-regular target; and
   - each `"object-delete"` removes the existing regular file at `p_id`,
     failing on any non-directory ancestor or non-regular target.

Among the entries of the target working tree, the result of the sink
depends only on each intent's target path, on `p_w` and `p_void`, and on
their proper ancestors; unrelated entries in `.sinter/objects/` or
`.sinter/local/` do not affect the result.

When all pre-write checks of conditions 1 through 5 hold and no
`read-error` occurs in the run (including during inspection of these
conditions), the program must apply all `"object-write"` and
`"local-write"` operations before any `"object-delete"` or
`"local-delete"` operation, and must return the sorted, duplicate-free
array in `code-point-order` of all `confirm` display items across every
`"object-write"` intent of the batch (`[]` when none). When the
operating system refuses or fails a write or deletion during
application, the program must end the run at once, apply no further
write or deletion, return an output identifying the refusal or failure,
and return no other result.

These black-box safety obligations bind every conforming program
(`safety-obligation`):

- A conforming program must never write, alter, or delete any entry
  outside `.sinter/` by a `store-write` operation (other than creating
  `.sinter` when absent) and must follow no symbolic link in a
  `store-write` operation (`limit-store-writes`,
  `limit-store-deletions`).
- A conforming program must never alter the content of an existing store
  file in `.sinter/objects/` (`keep-store-files-unchanged`).
- A conforming program must write and delete nothing durable in a run
  with a `read-error`, and must write and delete nothing durable after
  reaching a `resource-limit` in that run
  (`write-no-file-after-read-error`, `write-no-file-after-stop`).

### Starting no external node processes

@req start-no-node-processes@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    #graph-descriptor@r1,
}

When a conforming program runs a dataflow graph (`graph-descriptor`),
the program must start no external process to run a node and must start
no external program named by configuration or by a file
(`safety-obligation`). Code or declarative rules that the program runs
inside its own process, isolated from the operating system and file
system, do not count as starting an external process or program.

### Test vectors

Test vectors for `host` live in
[`dataflow.test-vectors.jsonl`](dataflow.test-vectors.jsonl) as a
[test-vector set](sinter:data-forms#test-vector-set@r1). Neither group
uses `needs`.

#### Finding-sink vectors

@schema finding-sink-vector@r1
@cites {
    text#code-point-order@r1,
    data-forms#{
        json-value@r1, canonical-form@r1, vector-line@r1,
        group-schema@r1, vector-meaning@r1,
    },
    #{node-name@r1, finding-record@r1, evaluate-finding-sink@r1},
}

`finding-sink-vector` is a `group-schema` for group `finding-sink` and
tests `evaluate-finding-sink`. Each line is a `vector-line` whose
meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.emissions[].producer` | string | candidate `node-name` of the emitting node |
| `input.emissions[].record` | `json-value` | candidate `finding-record` emitted onto `finding` |
| `result` | string | `"ok"` when all emissions succeed without conflict, `"failed"` when the sink ends the run |
| `values.findings` | array of `finding-record` (optional) | deduplicated findings sorted in `code-point-order` of `canonical-form` when `result` is `"ok"`; absent (`values` is `{}`) when `result` is `"failed"` |

@example Sample lines testing
[evaluate-finding-sink](sinter:#evaluate-finding-sink@r1) on identical
deduplication and on a conflicting
[finding-part](sinter:findings#finding-part@r1)
([finding-record](sinter:#finding-record@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#finding-sink-vector@r1","group":"finding-sink","input":{"emissions":[{"producer":"c1","record":{"ackable":true,"class":"no-test","message":"missing test","related":[],"subject":"billing#cap","tree":"head"}},{"producer":"c2","record":{"ackable":true,"class":"no-test","message":"missing test","related":[],"subject":"billing#cap","tree":"head"}}]},"note":"identical findings from two core producers deduplicate to one","result":"ok","values":{"findings":[{"ackable":true,"class":"no-test","message":"missing test","related":[],"subject":"billing#cap","tree":"head"}]}}
{"form":"#finding-sink-vector@r1","group":"finding-sink","input":{"emissions":[{"producer":"c1","record":{"ackable":true,"class":"no-test","message":"missing test","related":[],"subject":"billing#cap","tree":"head"}},{"producer":"c2","record":{"ackable":true,"class":"no-test","message":"different message for same finding","related":[],"subject":"billing#cap","tree":"head"}}]},"note":"differing message for equal (tree, finding-id) fails the run","result":"failed","values":{}}
```

#### Store-write-sink vectors

@schema store-write-sink-vector@r1
@cites {
    text#{utf-8-encoding@r1, code-point-order@r1},
    files#path@r1,
    data-forms#{
        json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    #{
        node-name@r1, byte-payload@r1, store-write-intent@r1,
        evaluate-store-write-sink@r1,
    },
}

`store-write-sink-vector` is a `group-schema` for group
`store-write-sink` and tests `evaluate-store-write-sink`. Each line is a
`vector-line` whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.files` | object (optional) | logical pre-write entries of the target working tree mapping valid `files#path` keys to `{"status":"found","content":<string or byte-payload>}`, `{"status":"directory"}`, `{"status":"symbolic-link"}`, `{"status":"not-a-regular-file"}`, `{"status":"read-error"}`, or `{"status":"write-refused"}` (`{}` when omitted; a string `content` represents its `utf-8-encoding`, and any absent path represents no entry) |
| `input.base` | object (optional) | optional base tree mapping valid `files#path` keys to a string whose `utf-8-encoding` is the content or to a `byte-payload` |
| `input.persons` | array of strings (optional) | bound list of person names whose voids count; unbound when absent |
| `input.agent-execution` | boolean (optional) | whether an agent marker is active (`false` when absent) |
| `input.person-confirmed` | boolean (optional) | whether a person supplied confirmation (`false` when absent) |
| `input.read-error` | boolean (optional) | whether a prior read error occurred in the run (`false` when absent) |
| `input.emissions[].producer` | string | candidate `node-name` of the emitting node |
| `input.emissions[].intent` | `json-value` | candidate `store-write-intent` emitted onto `store-write` |
| `result` | string | `"ok"` when the sink succeeds, `"failed"` when the sink ends the run |
| `values.confirm` | array of strings (optional) | sorted duplicate-free (`code-point-order`) confirmation display items when `result` is `"ok"`; absent (`values` is `{}`) when `result` is `"failed"` |
| `values.written-store-files` | object (optional) | newly written files in `.sinter/objects/`, mapping each valid `files#path` to its `byte-payload` when `result` is `"ok"` (`{}` when none; existing equal files left unchanged are omitted); absent when `result` is `"failed"` |
| `values.deleted-store-files` | array of strings (optional) | deleted existing `.sinter/objects/` paths sorted in `code-point-order` when `result` is `"ok"` (`[]` when none); absent when `result` is `"failed"` |
| `values.written-local-files` | object (optional) | created or replaced files in `.sinter/local/` (including replacing an existing regular file with equal bytes), mapping each valid `files#path` to its `byte-payload` when `result` is `"ok"` (`{}` when none); absent when `result` is `"failed"` |
| `values.deleted-local-files` | array of strings (optional) | deleted existing `.sinter/local/` paths sorted in `code-point-order` when `result` is `"ok"` (`[]` when none; absent `local-delete` targets are omitted); absent when `result` is `"failed"` |

In `store-write-sink` vectors, `input.files` represents a consistent
tree: no key in `input.files` whose status is `"found"`,
`"symbolic-link"`, or `"not-a-regular-file"` is a proper path-segment
prefix of another key in `input.files`. An **inspected path** of a batch
is any intent's target path, any `p_w` of a `"void"` `"object-write"`,
or any `p_void` of an `"object-delete"` whose void is not written in the
batch. An entry in `input.files` at a proper path-segment prefix `a` of
an inspected path `t` applies when the sink traverses `a`. An ancestor
directory `d` exists when `d` is a key of `input.files` with status
`"directory"` or `"write-refused"` or is a proper path-segment prefix of
at least one key in `input.files`; otherwise `d` is absent, and any
write beneath `d` creates each missing directory on the path, starting
directly under the nearest existing ancestor. Similarly, an inspected
path `t` that is a proper path-segment prefix of another key in
`input.files` is an existing directory (blocking any file write or
deletion at `t`):

- `"found"` (a regular file), `"symbolic-link"`, or
  `"not-a-regular-file"` at ancestor `a` is a blocking non-directory
  ancestor and ends the run;
- `"read-error"` at ancestor `a` or at an inspected path `t` is a read
  error and ends the run;
- `"write-refused"` at an existing ancestor `a` ends the run whenever
  the batch creates a missing subdirectory directly under `a`, creates
  or replaces a regular file directly under `a`, or deletes an existing
  regular file directly under `a` (an existing equal `"object-write"`
  file or an absent `"local-delete"` path requires no write under `a`);
  `"write-refused"` at an inspected path `t` itself ends any write or
  deletion at `t`;
- `"directory"` at an ancestor `a` (or omitting `a`) permits normal
  traversal, while `"directory"` at an inspected path `t` itself blocks
  a file write or deletion; and
- the status of any entry in `input.files` whose path is neither an
  inspected path nor a proper prefix of an inspected path does not
  affect the result.

@example Sample lines testing
[evaluate-store-write-sink](sinter:#evaluate-store-write-sink@r1) on a
confirmed `"approval"` [store-write-intent](sinter:#store-write-intent@r1)
and on a same-path write/delete conflict
([byte-payload](sinter:#byte-payload@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#store-write-sink-vector@r1","group":"store-write-sink","input":{"emissions":[{"intent":{"confirm":["approves billing#cap"],"object":{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:442f852e381c18d89738bdf874e3c83b"}],"kind":"approval","subject":"billing#cap","ts":"2026-10-31T14:05:09Z","v":1},"op":"object-write"},"producer":"writer"}],"files":{},"person-confirmed":true},"note":"valid approval object-write with person confirmation and confirm item","result":"ok","values":{"confirm":["approves billing#cap"],"deleted-local-files":[],"deleted-store-files":[],"written-local-files":{},"written-store-files":{".sinter/objects/65/651d038d4cd5e24dd049d99af39f87fd.json":{"hex":"7b226279223a22416461204c6f76656c616365203c616461406578616d706c652e636f6d3e222c226564676573223a5b7b226b696e64223a226a7564676573222c22746f223a227265713a3434326638353265333831633138643839373338626466383734653363383362227d5d2c226b696e64223a22617070726f76616c222c227375626a656374223a2262696c6c696e6723636170222c227473223a22323032362d31302d33315431343a30353a30395a222c2276223a317d"}}}}
{"form":"#store-write-sink-vector@r1","group":"store-write-sink","input":{"emissions":[{"intent":{"content":{"hex":"00"},"op":"local-write","path":"ev.json","slot":"sinter"},"producer":"w1"},{"intent":{"op":"local-delete","path":"ev.json","slot":"sinter"},"producer":"w2"}],"files":{".sinter/local/sinter/ev.json":{"content":"old","status":"found"}}},"note":"same-path local-write and local-delete fails the run","result":"failed","values":{}}
```
