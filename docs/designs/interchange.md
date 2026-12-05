<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Interchange
@design interchange@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, data-forms@r1, files@r1,
    ontology@r1, findings@r1, changes@r1, object-store@r1, documents@r1,
    dataflow@r1, checks@r1, oasis/sarif-2.1.0-errata01, rfc/3986,
}
Interchange formats write canonical objects, object locations, citation edges, findings, report notices, and check outcomes as canonical JSON Lines, and write check results as one OASIS SARIF Version 2.1.0 Plus Errata 01 log.

Scripts, continuous integration pipelines, and code-scanning consumers
read Sinter's machine-readable output.

What a conforming program returns while another process modifies an
input repository or working tree is a matter of quality of
implementation; every safety obligation still holds.

## Definitions

### JSON Lines stream

@term jsonl-stream@r1
@cites {
    data-forms#{canonical-byte-sequence@r1, json-value@r1},
    dataflow#object-envelope@r1,
    text#byte-sequence@r1,
}

A **JSON Lines stream** is a `byte-sequence` consisting of one or more
lines. Each line is the `canonical-byte-sequence` of one `json-value`
object followed by a single line feed byte (`0x0A`, U+000A).

Every line of a JSON Lines stream is a canonical object line or an
Interchange record line:

- **Canonical object line:** a `json-value` object that holds only the
  members `id` and `object` of `object-envelope`.
- **Interchange record line:** a `json-value` object that holds a
  required string member `record` (selecting one Interchange record
  kind) and a required integer member `v` equal to `1`.

Every completed JSON Lines stream ends with one **closing line**
(`"record": "end"` or `"record": "check-outcome"`).

### Location-first finding order

@term finding-order@r1
@cites {
    findings#{finding-part@r1, location@r1},
    ontology#finding-class@r1,
    text#{code-point-order@r1, position@r1, span@r1},
}

In **location-first finding order**, findings (`finding-part`) stand in
strict total order by these rules:

1. Every finding with a `location` comes before every finding with no
   `location`.
2. Two findings that each have a `location` compare in order by:
   - `location.path` in `code-point-order`;
   - `location.span` absence before `location.span` presence;
   - when both hold a `span`: `span.start.line`, `span.start.column`,
     `span.after.line`, and `span.after.column`, each as an ascending
     integer (`position`);
   - `finding-class` name in `code-point-order`; and
   - `subject` in `code-point-order`.
3. Two findings with no `location` compare by `finding-class` name in
   `code-point-order`, and then by `subject` in `code-point-order`.

### Report notice order

@term report-order@r1
@cites {
    data-forms#canonical-form@r1,
    dataflow#report-record@r1,
    text#code-point-order@r1,
}

In **report notice order**, equal `report-record` objects (equal
`canonical-form`) count as one, and distinct `report-record` objects
compare in order by:

1. `kind` in `code-point-order`;
2. the `tree` member absent before present, and when both hold `tree`,
   `tree` in `code-point-order`;
3. `message` in `code-point-order`; and
4. `details` absent before present, and when both hold `details`, the
   `canonical-form` of `details` in `code-point-order`.

### Interchange finding record

@schema interchange-finding-record@r1
@cites {
    checks#effective-tier@r1,
    data-forms#{canonical-form@r1, json-value@r1},
    dataflow#{finding-record@r1, slot-name@r1},
    files#path@r1,
    findings#{
        ackable-finding@r1, finding-id@r1, finding-part@r1,
        finding-subject@r1, location@r1, mark@r1, message@r1,
        related-message@r1,
    },
    ontology#finding-class@r1,
    text#code-point-order@r1,
    #jsonl-stream@r1,
}

An **Interchange finding record** encodes one finding (`finding-part`)
as an Interchange record line (`jsonl-stream`, `json-value` object) in
one of two modes: tree export mode (`"record": "finding"`) or check mode
(`"record": "finding"` or `"record": "suppressed-finding"`). An
Interchange finding record holds only the members for its mode:

| member | presence | type | constraint |
|---|---|---|---|
| `record` | required | string | `"finding"` in tree export mode or for emitted check findings; `"suppressed-finding"` for suppressed check findings |
| `v` | required | integer | `1` |
| `id` | required | string | the `finding-id` of the finding |
| `class` | required | string | valid `finding-class` name |
| `subject` | required | string | valid `finding-subject` |
| `message` | required | string | valid `findings#message` |
| `ackable` | required | boolean | whether the finding is `ackable` (`ackable-finding`) |
| `related` | required | array of objects | duplicate-free array sorted in `code-point-order` of each element's `canonical-form` (`[]` when empty), with element form given by mode in this schema |
| `tree` | mode-dependent | string | absent in tree export mode; optional valid `slot-name` in check mode (`finding-record`) |
| `location` | optional | finding-location object | `{path, optional span}` as defined by `finding-record` (`files#path`, `location`); in tree export mode, holds no `tree` member beside it, and in check mode is present only when the `tree` member is present |
| `mark` | optional | finding-mark object | `{span, message}` as defined by `finding-record` (`mark`), present only when `location` is present with `span` |
| `tier` | mode-dependent | string | absent in tree export mode and on plain checks; `"warn"` or `"block"` (equal to `effective-tier`) on gated checks |
| `suppression` | mode-dependent | string | absent when `record` is `"finding"`; required `"acknowledged"` or `"historical"` when `record` is `"suppressed-finding"` |

Each element of `related` encodes one `related-message`:

- **Tree export mode:** each element holds required `message`
  (`findings#message`) alone, or required `message` paired with required
  `location` (a finding-location object of `finding-record` in the
  exported tree), and never holds the `tree` member.
- **Check mode:** each element matches `finding-record`, holding
  required `message` alone, or required `message` paired with both
  `tree` (a valid `slot-name`) and `location` (a finding-location
  object).

## Tree export JSON Lines

@spec tree-export@r1

A conforming program writes the canonical objects, object locations,
non-object citation edges, and document findings of one repository tree
as a single canonical JSON Lines stream ending with an `end` closing
line.

### Definitions

#### Object-location record

@schema object-location-record@r1
@cites {
    data-forms#json-value@r1,
    documents#{
        example-block@r1, give-declared-items@r1, origin-position@r1,
    },
    files#path@r1,
    identifiers#{example-tag@r1, tag-line-text@r1},
    ontology#content-id@r1,
    text#position@r1,
}

An **object-location record** locates one declared item
(`give-declared-items`) or one `example-block` of a tree as a
`json-value` object holding only these required members:

| member | type | constraint |
|---|---|---|
| `record` | string | `"object-location"` |
| `v` | integer | `1` |
| `id` | string | `content-id` of that declared item or `example` canonical object |
| `path` | string | valid `files#path` of the file holding that item or example block |
| `line` | integer (`>= 1`) | 1-based line number of the `position` |
| `column` | integer (`>= 1`) | 1-based column of the `position` |

The `position` of an object-location record is:

- for a declared item, the `origin-position` of the `tag-line-text` of
  its declaration (`give-declared-items`); and
- for an `example-block`, the `origin-position` of the `tag-line-text`
  of its opening `example-tag` (`example-block`).

#### Non-object edge record

@schema edge-record@r1
@cites {
    data-forms#json-value@r1,
    documents#{origin-position@r1, tree-edge@r1},
    files#path@r1,
    identifiers#{citation-entry@r1, inline-citation@r1},
    ontology#content-id@r1,
}

A **non-object edge record** encodes one `tree-edge` whose source is a
test, a site, or no item as a `json-value` object holding only these
required members:

| member | type | constraint |
|---|---|---|
| `record` | string | `"edge"` |
| `v` | integer | `1` |
| `kind` | string | `"cites"`, `"satisfies"`, `"verifies"`, `"refines"`, or `"supersedes"` |
| `to` | string | `ontology#content-id` of the edge's canonical target |
| `source-kind` | string | `"test"`, `"site"`, or `"none"` |
| `path` | string | valid `files#path` of the file holding the edge |
| `line` | integer (`>= 1`) | 1-based line number from the `origin-position` of its `citation-entry` or `inline-citation` |
| `column` | integer (`>= 1`) | 1-based column from the `origin-position` of its `citation-entry` or `inline-citation` |

#### Tree-export stream

@schema tree-export-stream@r1
@cites {
    dataflow#object-envelope@r1,
    documents#{
        canonical-object@r1, example-block@r1, file-readers@r1,
        give-canonical-objects@r1, give-declared-items@r1,
        give-edges@r1, give-file-findings@r1, give-tree-findings@r1,
        tree-edge@r1,
    },
    identifiers#external-namespaces@r1,
    object-store#{give-store-objects@r1, tree-object-store@r1},
    ontology#{content-id@r1, tree@r1},
    text#code-point-order@r1,
    #{
        edge-record@r1, finding-order@r1,
        interchange-finding-record@r1, jsonl-stream@r1,
        object-location-record@r1,
    },
}

For a `tree` `T` whose `tree-object-store` is valid, a binding of
`file-readers` valid for `T`, and a valid binding of
`external-namespaces`, the **tree-export stream** of `T` is the
`jsonl-stream` formed by these groups in fixed order:

1. **Canonical object envelopes:** the union of every `canonical-object`
   of `T` (`give-canonical-objects`) and every durable store object of
   `T` (`give-store-objects`). Each distinct canonical object appears
   once as a canonical object line (`object-envelope`), deduplicated by
   `content-id` (`id`) and sorted in `code-point-order` of `id`.
2. **Object locations:** one `object-location-record` for each declared
   item (`give-declared-items`) and each `example-block` of `T`,
   deduplicated by `(id, path, line, column)` and sorted by `id`
   (`code-point-order`), then `path` (`code-point-order`), then `line`
   (ascending integer), then `column` (ascending integer).
3. **Non-object citation edges:** one `edge-record` for each `tree-edge`
   of `T` (`give-edges`) whose source is a test, a site, or no item,
   deduplicated by `(path, line, column, kind, to, source-kind)` and
   sorted by `path` (`code-point-order`), then `line` (ascending
   integer), then `column` (ascending integer), then `kind`
   (`code-point-order`), then `to` (`code-point-order`), then
   `source-kind` (`code-point-order`).
4. **Document findings:** one `interchange-finding-record` in tree
   export mode for each file finding (`give-file-findings`) and each
   tree finding (`give-tree-findings`) of `T`, sorted in
   `finding-order`.
5. **Closing line:** the single line `{"record":"end","v":1}`.

### Writing a tree as JSON Lines

@req export-tree-jsonl@r1
@cites {
    conformance#{
        conforming-program@r1, end-runs-at-limits@r1,
        give-results-over-canonical-objects@r1, read-defined-encodings@r1,
        reject-invalid-inputs@r1, report-missing-parts@r1,
    },
    documents#file-readers@r1,
    identifiers#external-namespaces@r1,
    object-store#tree-object-store@r1,
    ontology#tree@r1,
    #{jsonl-stream@r1, tree-export-stream@r1},
}

Given a `tree` `T` whose `tree-object-store` is valid, a binding of
`file-readers` valid for `T`, and a valid binding of
`external-namespaces`, a conforming program (`conforming-program`,
`read-defined-encodings`, `give-results-over-canonical-objects`) that
writes `T` as JSON Lines must return the `tree-export-stream` of `T` on
a completed run.

When a tree export stops under `reject-invalid-inputs`,
`report-missing-parts`, or `end-runs-at-limits`, a conforming program
must write no closing line (`jsonl-stream`).

### Test vectors

@schema tree-export-vector@r1
@cites {
    data-forms#{
        canonical-form@r1, group-schema@r1, json-value@r1,
        test-vector-set@r1, vector-line@r1, vector-meaning@r1,
    },
    files#path@r1,
    findings#{finding-id@r1, finding-part@r1},
    ontology#{content-id@r1, object@r1},
    #{
        edge-record@r1, export-tree-jsonl@r1, finding-order@r1,
        interchange-finding-record@r1, object-location-record@r1,
        tree-export-stream@r1,
    },
}

`tree-export-vector` is a `group-schema` for group `tree-export` in
[`interchange.test-vectors.jsonl`](interchange.test-vectors.jsonl) (a
`test-vector-set`) and tests `export-tree-jsonl`. Each line is a
`vector-line` whose meaning follows `vector-meaning`, omitting `needs`
and `result`. Each `json-value` object in `input` and `values` holds
only the members listed in this table.

| field | type | meaning |
|---|---|---|
| `input.document-objects[]` | array of `ontology#object` | canonical objects of `T` from the text encoding (declared items, `example` objects, and referenced computed identity objects, without `id`), in arbitrary order, with possible duplicates |
| `input.store-objects[]` | array of `ontology#object` | canonical durable store objects of `T` (without `id`), in arbitrary order, with possible duplicates |
| `input.locations[]` | array of objects | declared-item and `example-block` locations, each holding `id` (`ontology#content-id`), `path` (`files#path`), `line` (`>= 1`), and `column` (`>= 1`), in arbitrary order, with possible duplicates |
| `input.edges[]` | array of objects | non-object citation edges, each holding `kind`, `to` (`ontology#content-id`), `source-kind` (`"test"`, `"site"`, or `"none"`), `path` (`files#path`), `line` (`>= 1`), and `column` (`>= 1`), in arbitrary order, with possible duplicates |
| `input.findings[]` | array of objects | document findings (`finding-part`) of `T` with distinct `(class, subject)` pairs, each holding `class`, `subject`, `message`, `ackable`, `related` (each element holding `message` alone or `location` and `message`, without the `tree` member), optional `location`, and optional `mark`; `finding-id` is derived |
| `values.lines[]` | array of strings | exact `canonical-form` of each line of `tree-export-stream`, in order |

@example Sample vector lines testing
[export-tree-jsonl](sinter:#export-tree-jsonl@r1) for an empty tree and
for a computed identity object referenced by a dangling non-object test
edge ([tree-export-stream](sinter:#tree-export-stream@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```jsonl
{"form":"#tree-export-vector@r1","group":"tree-export","input":{"document-objects":[],"edges":[],"findings":[],"locations":[],"store-objects":[]},"note":"empty tree emits only the end closing line","values":{"lines":["{\"record\":\"end\",\"v\":1}"]}}
{"form":"#tree-export-vector@r1","group":"tree-export","input":{"document-objects":[{"kind":"pin","label":"r1","name":"billing#cap","v":1}],"edges":[{"column":3,"kind":"verifies","line":12,"path":"test/solo.py","source-kind":"test","to":"pin:070e20e640a82a4d69970d4d0fb0ee5d"}],"findings":[{"ackable":false,"class":"dangling","location":{"path":"test/solo.py","span":{"after":{"column":17,"line":12},"start":{"column":3,"line":12}}},"message":"citation target billing#cap@r1 has no declared item","related":[],"subject":"test/solo.py@L12C3"}],"locations":[],"store-objects":[]},"note":"computed identity object referenced only by a dangling non-object test edge appears in group 1 alongside the edge and dangling finding","values":{"lines":["{\"id\":\"pin:070e20e640a82a4d69970d4d0fb0ee5d\",\"object\":{\"kind\":\"pin\",\"label\":\"r1\",\"name\":\"billing#cap\",\"v\":1}}","{\"column\":3,\"kind\":\"verifies\",\"line\":12,\"path\":\"test/solo.py\",\"record\":\"edge\",\"source-kind\":\"test\",\"to\":\"pin:070e20e640a82a4d69970d4d0fb0ee5d\",\"v\":1}","{\"ackable\":false,\"class\":\"dangling\",\"id\":\"finding:dangling:test/solo.py@L12C3\",\"location\":{\"path\":\"test/solo.py\",\"span\":{\"after\":{\"column\":17,\"line\":12},\"start\":{\"column\":3,\"line\":12}}},\"message\":\"citation target billing#cap@r1 has no declared item\",\"record\":\"finding\",\"related\":[],\"subject\":\"test/solo.py@L12C3\",\"v\":1}","{\"record\":\"end\",\"v\":1}"]}}
```

## Check JSON Lines

@spec check-jsonl@r1

A conforming program writes the emitted findings, non-`"off"` suppressed
findings, non-fatal report notices, and check outcome of a completed
check run as a canonical JSON Lines stream without canonical object
envelopes.

### Definitions

#### Report-notice record

@schema report-notice-record@r1
@cites {
    data-forms#json-value@r1,
    dataflow#{report-record@r1, slot-name@r1},
    findings#message@r1,
    identifiers#content-id@r1,
    #jsonl-stream@r1,
}

A **report-notice record** encodes one non-fatal `report-record` as an
Interchange record line (`jsonl-stream`, `json-value` object) holding
only these members:

| member | presence | type | constraint |
|---|---|---|---|
| `record` | required | string | `"report"` |
| `v` | required | integer | `1` |
| `kind` | required | string | `object-kind-word` of `identifiers#content-id` |
| `message` | required | string | valid `findings#message` |
| `tree` | optional | string | valid `slot-name` when present on the `report-record` |
| `details` | optional | `json-value` object | structured notice data when present on the `report-record` |

#### Check-outcome record

@schema check-outcome-record@r1
@cites {
    checks#check-outcome@r1,
    data-forms#json-value@r1,
    #jsonl-stream@r1,
}

A **check-outcome record** is the closing Interchange record line
(`jsonl-stream`) of a completed check JSON Lines stream, holding only
these required members as a `json-value` object:

| member | type | constraint |
|---|---|---|
| `record` | string | `"check-outcome"` |
| `v` | integer | `1` |
| `outcome` | string | `"blocks"` or `"does-not-block"` (`check-outcome`) |

#### Check JSON Lines stream

@schema check-jsonl-stream@r1
@cites {
    checks#{
        acknowledged-finding@r1, check-configuration@r1,
        check-outcome@r1, check-parameter-binding@r1, effective-tier@r1,
        filter-check-findings@r1, historical-suppressed-finding@r1,
        report-missing-base@r1,
    },
    dataflow#report-record@r1,
    #{
        check-outcome-record@r1, finding-order@r1,
        interchange-finding-record@r1, jsonl-stream@r1,
        report-notice-record@r1, report-order@r1,
    },
}

A completed check run under `check-configuration`,
`check-parameter-binding`, `check-outcome`, and `filter-check-findings`
(including a single-tree `"preview-uncommitted-only"` run under
`report-missing-base`) is valid. The **check JSON Lines stream** of a
valid check run is the `jsonl-stream` that holds no canonical object
line and holds these groups in fixed order:

1. **Emitted findings:** one `interchange-finding-record` in check mode
   (`"record": "finding"`) for each emitted finding
   (`filter-check-findings`, `check-outcome`), sorted in
   `finding-order`.
2. **Suppressed findings:** one `interchange-finding-record` in check
   mode (`"record": "suppressed-finding"`) for each
   `acknowledged-finding` (`"suppression": "acknowledged"`) and each
   `historical-suppressed-finding` (`"suppression": "historical"`) of
   the check run, except any finding whose `effective-tier` is `"off"`
   when `gate` is present, sorted in `finding-order`.
3. **Non-fatal report notices:** one `report-notice-record` for each
   distinct non-fatal `report-record` that the check run returns under
   `filter-check-findings` or `report-missing-base`, in `report-order`.
4. **Closing line:** one `check-outcome-record` whose `outcome` equals
   `check-outcome` (or `"blocks"` in a single-tree
   `"preview-uncommitted-only"` run, which has no head commit, under
   `report-missing-base`).

### Writing check results as JSON Lines

@req write-check-jsonl@r1
@cites {
    checks#{
        check-configuration@r1, check-outcome@r1,
        check-parameter-binding@r1, filter-check-findings@r1,
        never-pass-stopped-check@r1, report-missing-base@r1,
    },
    conformance#{
        conforming-program@r1, end-runs-at-limits@r1,
        reject-invalid-inputs@r1, report-missing-parts@r1,
    },
    #{check-jsonl-stream@r1, jsonl-stream@r1},
}

For a valid completed check run (`check-configuration`,
`check-parameter-binding`, `check-outcome`, `filter-check-findings`,
`report-missing-base`), a conforming program (`conforming-program`)
that writes the check results as JSON Lines must return the
`check-jsonl-stream` of that run.

When a check run stops under `reject-invalid-inputs`,
`report-missing-parts`, or `end-runs-at-limits`, a conforming program
must write no closing line (`jsonl-stream`) and must never write a
`"does-not-block"` `check-outcome` line (`never-pass-stopped-check`).

### Test vectors

@schema check-jsonl-vector@r1
@cites {
    checks#{
        built-in-finding-class@r1, check-configuration@r1,
        check-outcome@r1, effective-tier@r1, tier-overrides@r1,
        warn-only@r1,
    },
    data-forms#{
        canonical-form@r1, group-schema@r1, json-value@r1,
        test-vector-set@r1, vector-line@r1, vector-meaning@r1,
    },
    dataflow#{finding-record@r1, report-record@r1},
    findings#finding-id@r1,
    #{
        check-jsonl-stream@r1, check-outcome-record@r1,
        finding-order@r1, interchange-finding-record@r1,
        report-notice-record@r1, report-order@r1,
        write-check-jsonl@r1,
    },
}

`check-jsonl-vector` is a `group-schema` for group `check-jsonl` in
[`interchange.test-vectors.jsonl`](interchange.test-vectors.jsonl) (a
`test-vector-set`) and tests `write-check-jsonl`. Each line is a
`vector-line` whose meaning follows `vector-meaning`, omitting `needs`
and `result`. Each `json-value` object in `input` and `values` holds
only the members listed in this table.

| field | type | meaning |
|---|---|---|
| `input.gate` | string (optional) | `"review"` or `"merged"`; absent for a plain check |
| `input.preview` | boolean (optional) | `preview` flag (`check-configuration`; `false` when absent; `true` is valid only when `gate` is `"review"`) |
| `input.warn-only` | boolean (optional) | valid `warn-only` binding (`false` when absent) |
| `input.tier-overrides` | array of objects (optional) | valid `tier-overrides` binding (`[]` when absent); each object holds `gate`, `class`, and `tier` |
| `input.outcome` | string | `"blocks"` or `"does-not-block"` (`check-outcome`) |
| `input.post-historical-findings[]` | array of `finding-record` | post-historical findings (`check-outcome`) with `class` in `built-in-finding-class` and distinct `(class, subject)` across `post-historical-findings` and `suppressed-findings`, in arbitrary order; `finding-id` and `effective-tier` are derived |
| `input.suppressed-findings[]` | array of objects | each element is a `finding-record` plus `"suppression": "acknowledged" \| "historical"`, with `class` in `built-in-finding-class`, in arbitrary order |
| `input.reports[]` | array of `report-record` | non-fatal report notices in arbitrary order, with possible duplicates |
| `values.lines[]` | array of strings | exact `canonical-form` of each line of `check-jsonl-stream`, in order |

@example Sample vector lines testing
[write-check-jsonl](sinter:#write-check-jsonl@r1) on a clean gated run
and on a single-tree preview without a head commit and with uncommitted
work ([check-jsonl-stream](sinter:#check-jsonl-stream@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```jsonl
{"form":"#check-jsonl-vector@r1","group":"check-jsonl","input":{"gate":"review","outcome":"does-not-block","post-historical-findings":[],"reports":[],"suppressed-findings":[]},"note":"clean gated check with zero findings emits only the check-outcome closing line","values":{"lines":["{\"outcome\":\"does-not-block\",\"record\":\"check-outcome\",\"v\":1}"]}}
{"form":"#check-jsonl-vector@r1","group":"check-jsonl","input":{"gate":"review","outcome":"blocks","post-historical-findings":[],"preview":true,"reports":[{"kind":"uncommitted-work","message":"working tree has uncommitted changes","tree":"head"}],"suppressed-findings":[]},"note":"single-tree preview-uncommitted-only without a head commit with preview true emits one uncommitted-work report and one blocks check-outcome line","values":{"lines":["{\"kind\":\"uncommitted-work\",\"message\":\"working tree has uncommitted changes\",\"record\":\"report\",\"tree\":\"head\",\"v\":1}","{\"outcome\":\"blocks\",\"record\":\"check-outcome\",\"v\":1}"]}}
```

## SARIF 2.1.0 output

@spec sarif@r1

A conforming program writes one non-preview gated check run as a single
OASIS SARIF Version 2.1.0 Plus Errata 01 log in canonical JSON.

### Definitions

#### SARIF message text

@term sarif-message-text@r1
@cites {
    oasis/sarif-2.1.0-errata01,
    findings#message@r1,
    text#{algorithm@r1, text@r1},
}

**SARIF message text** follows SARIF clause `3.11.5`.

The SARIF message text of a `message` *t* is the `text` that these
steps return.

1. Let *out* be the empty text.
2. For each *c* of *t*, in order:
   1. If *c* is `{` (U+007B), append `{{` to *out*.
   2. Otherwise:
      1. If *c* is `}` (U+007D), append `}}` to *out*.
      2. Otherwise, append *c* to *out*.
3. Return *out*.

#### SARIF artifact URI

@term sarif-artifact-uri@r1
@cites {
    rfc/3986,
    files#path@r1,
    text#{algorithm@r1, byte-sequence@r1, text@r1, utf-8-encoding@r1},
}

A **SARIF artifact URI** is a relative-path reference (`path-noscheme`
per RFC 3986, sections 2.1, 2.3, 2.5, and 4.2) that percent-encodes a
valid `files#path` over its UTF-8 `byte-sequence` using uppercase ASCII
hexadecimal digits (`0` to `9` for 0 to 9, `A` to `F` for 10 to 15).

The SARIF artifact URI of a valid `path` *p* is the `text` that these
steps return.

1. Let *bytes* be the `utf-8-encoding` of *p*.
2. Let *out* be the empty text.
3. For each *b* of *bytes*, in order:
   1. If *b* is in `0x41` to `0x5A`, in `0x61` to `0x7A`, in `0x30` to
      `0x39`, or one of `0x2D`, `0x2E`, `0x5F`, `0x7E`, or `0x2F`,
      append the ASCII character with code point *b* to *out*.
   2. Otherwise:
      1. Let *hi* be the integer quotient of *b* divided by 16.
      2. Let *lo* be the remainder of *b* divided by 16.
      3. Append `%` to *out*.
      4. Append the uppercase ASCII hexadecimal digit of *hi* to *out*.
      5. Append the uppercase ASCII hexadecimal digit of *lo* to *out*.
4. Return *out*.

#### SARIF run input

@schema sarif-input@r1
@cites {
    changes#{base-comparison@r1, change-base@r1},
    checks#{
        base-resolution@r1, built-in-finding-class@r1,
        check-configuration@r1, check-outcome@r1,
        check-parameter-binding@r1, enabled-plugins@r1,
        filter-check-findings@r1,
    },
    dataflow#{finding-record@r1, report-record@r1},
    findings#message@r1,
    text#{hex-digit@r1, text@r1},
}

For a valid binding of `enabled-plugins`, the **rule classes** are all
finding classes in `built-in-finding-class` that do not belong to a
disabled built-in plugin under that binding.

A **SARIF run input** pairs a valid completed check run under
`check-configuration`, `check-parameter-binding`, `check-outcome`, and
`filter-check-findings` (whose findings meet `finding-record` with the
`tree` member equal to `"head"` whenever `location` is present, and
whose non-fatal notices meet `report-record`) with these SARIF-specific
members:

| member | presence | type | meaning |
|---|---|---|---|
| `tool-name` | required | string | name that the program gives for itself |
| `tool-version` | optional | string | version that the program gives for itself |
| `base-commit` | conditional | string | full object name of the commit from which `base-comparison` takes `B` (the provided base commit, the `change-base` of `h`, or the first parent of `h`), or `"empty-tree"` when `base-resolution` gives `base-tree` equal to `"empty-tree"` |
| `rule-descriptions` | required | map | maps each rule class to three `findings#message` strings (`short`, `full`, and `help`) |

A SARIF run input is **valid** when all of these conditions hold, and
invalid otherwise:

1. **Non-preview gated check:** the check configuration has `gate`
   equal to `"review"` or `"merged"` and `preview` equal to `false`.
2. **Base commit:** `base-commit` is present when and only when
   `topology` is `"two-tree"`. When present, `base-commit` is a
   40-character or 64-character lowercase `hex-digit` string or
   `"empty-tree"`.
3. **Tool name:** `tool-name` is a valid `findings#message` (a
   non-empty `text` with no U+000A and no U+000D).
4. **Optional tool version:** when `tool-version` is present, it is a
   valid `findings#message`.
5. **Rule descriptions:** `rule-descriptions` holds an entry for every
   rule class, and each entry's `short`, `full`, and `help` are valid
   `findings#message` strings. Entries for other classes are valid and
   unused.

#### SARIF log

@schema sarif-log@r1
@cites {
    oasis/sarif-2.1.0-errata01,
    checks#{
        acknowledged-finding@r1, check-configuration@r1,
        check-outcome@r1, effective-tier@r1,
        historical-suppressed-finding@r1,
    },
    data-forms#{json-value@r1, key-order@r1},
    dataflow#{finding-record@r1, report-record@r1},
    findings#finding-id@r1,
    text#{body@r1, code-point-order@r1, position@r1},
    #{
        finding-order@r1, report-order@r1, sarif-artifact-uri@r1,
        sarif-input@r1, sarif-message-text@r1,
    },
}

For a valid `sarif-input`, the **SARIF log** is one OASIS SARIF Version
2.1.0 Plus Errata 01 `sarifLog` `json-value` object. Every object in the
SARIF log holds only the members listed for it in this schema. In this
schema, `sarif-message-text(m)` is the SARIF message text of `m`, and
`sarif-artifact-uri(p)` is the SARIF artifact URI of `p`.

**Top-level `sarifLog` object:**

| member | type | value |
|---|---|---|
| `$schema` | string | `"https://docs.oasis-open.org/sarif/sarif/v2.1.0/errata01/os/schemas/sarif-schema-2.1.0.json"` |
| `version` | string | `"2.1.0"` |
| `runs` | array | 1-element array `[run]` |

The top-level keys follow `key-order`, which departs from the SHOULD of
SARIF clause `3.13.2` that `version` appear first.

**`run` object:**

The `run` object holds only these required members:

| member | type | value |
|---|---|---|
| `columnKind` | string | `"unicodeCodePoints"` (`text#position`, `text#body`, SARIF clause `3.30.2`) |
| `tool` | object | `{"driver": driver}` |
| `properties` | object | run metadata object |
| `results` | array | one `result` object per included finding, sorted in `finding-order` (`[]` when zero findings are included) |

**`driver` object (`run.tool.driver`):**

| member | presence | type | value |
|---|---|---|---|
| `name` | required | string | `tool-name` (plain string, without `sarif-message-text` escaping) |
| `version` | optional | string | `tool-version` (plain string, without `sarif-message-text` escaping; absent when omitted) |
| `rules` | required | array | one `reportingDescriptor` object per rule class (`sarif-input`), even when zero findings of that class occur or its `effective-tier` is `"off"`, sorted in `code-point-order` of `id` |

Each `reportingDescriptor` in `driver.rules` holds only `id` (the
finding class name; a departure from SARIF clause `3.49.3`'s SHOULD on
opaque rule identifiers), `shortDescription` (`{"text":
sarif-message-text(short)}`), `fullDescription` (`{"text":
sarif-message-text(full)}`), and `help` (`{"text":
sarif-message-text(help)}`), each a `multiformatMessageString` (SARIF
clauses `3.12` and `3.11.5`).

**`run.properties` object:**

| member | presence | type | value |
|---|---|---|---|
| `gate` | required | string | `"review"` or `"merged"` (`check-configuration`) |
| `outcome` | required | string | `"blocks"` or `"does-not-block"` (`check-outcome`) |
| `strict` | required | boolean | `strict` flag of `check-configuration` |
| `target` | required | string | `"commit"` or `"working-tree"` (`check-configuration`) |
| `topology` | required | string | `"two-tree"` or `"single-tree"` (`check-configuration`) |
| `base-commit` | conditional | string | present when and only when `topology` is `"two-tree"`, holding `base-commit` from `sarif-input` |
| `reports` | optional | array | absent when zero non-fatal report notices exist; otherwise the `report-record` objects in `report-order` |

**Included findings and `result` objects (`run.results[]`):**

The included findings are every emitted finding (`check-outcome`), every
`acknowledged-finding`, and every `historical-suppressed-finding` of
`sarif-input` whose `effective-tier` for `gate` is not `"off"`. Each
included finding maps to one `result` object holding only these members
(no `kind`; SARIF clause `3.27.9`):

| member | presence | type | value |
|---|---|---|---|
| `ruleId` | required | string | finding `class` |
| `ruleIndex` | required | integer | 0-based index of `ruleId` in `run.tool.driver.rules` |
| `level` | required | string | `"warning"` when `effective-tier` is `"warn"`, `"error"` when `effective-tier` is `"block"` (`strict` never alters `level`) |
| `message` | required | object | `{"text": sarif-message-text(finding.message)}` |
| `partialFingerprints` | required | object | `{"sinterFindingId/v1": finding-id}` (a departure from SARIF Normative Appendix B's SHOULD against repeating rule identifiers in partial fingerprints) |
| `suppressions` | required | array | SARIF clause `3.27.23`: `[]` for emitted findings, `[{"kind":"inSource","status":"accepted"}]` for `acknowledged-finding`, `[{"kind":"external","status":"accepted"}]` for `historical-suppressed-finding` |
| `properties` | required | object | `{"ackable": boolean, "subject": string, "tier": "warn" \| "block"}`, plus `"suppression": "acknowledged" \| "historical"` when and only when the finding is suppressed |
| `locations` | optional | array | absent when the finding has no finding location; otherwise a 1-element array `[loc]` of one SARIF `location` object |
| `relatedLocations` | optional | array | absent when `finding.related` is empty; otherwise one SARIF `location` object per element of `finding.related`, in the order of `finding.related` |

**Primary SARIF location (`locations[0]`):**

- `physicalLocation` (required): holds these members:
  - `artifactLocation` (required): `{"uri":
    sarif-artifact-uri(location.path), "uriBaseId": "%SRCROOT%"}`.
  - `region` (optional): absent when `location.span` is absent (SARIF
    clause `3.29.4`); when `location.span` is present, holds `startLine`
    equal to `span.start.line`, `startColumn` equal to
    `span.start.column`, `endLine` equal to `span.after.line`, and
    `endColumn` equal to `span.after.column`.
- `annotations` (optional, SARIF clause `3.28.6`): absent when the
  finding has no `mark`; when `mark` is present, a 1-element array
  holding `{"endColumn": mark.span.after.column, "endLine":
  mark.span.after.line, "message": {"text":
  sarif-message-text(mark.message)}, "startColumn":
  mark.span.start.column, "startLine": mark.span.start.line}`.

**Related SARIF locations (`relatedLocations[]`):**

`relatedLocations` holds one SARIF `location` object for each element
*rel* of `finding.related`, in the order of `finding.related`. The `id`
of that SARIF `location` object is the 1-based position of *rel* (`1, 2,
...`), and its `message` is `{"text": sarif-message-text(rel.message)}`.
The SARIF `location` object also holds:

- when `rel.location` is present and `rel.tree` equals `"head"`:
  `physicalLocation` using the same `artifactLocation` and optional
  4-field `region` mapping as primary `locations`, and no `properties`;
- when `rel.location` is present and `rel.tree` does not equal `"head"`
  (for example `"base"`): no `physicalLocation`, and `properties` equal
  to `{"location": rel.location, "tree": rel.tree}`;
- when `rel.location` is absent: neither `physicalLocation` nor
  `properties`.

### Encoding SARIF strings

@req encode-sarif-strings@r1
@cites {
    conformance#conforming-program@r1,
    files#path@r1,
    findings#message@r1,
    #{sarif-artifact-uri@r1, sarif-message-text@r1},
}

When a conforming program (`conforming-program`) encodes a
`findings#message` as a SARIF plain-text message string, the program
must return the `sarif-message-text` of that message.

When a conforming program encodes a valid `files#path` as a SARIF
artifact URI, the program must return the `sarif-artifact-uri` of that
path.

### Writing check results as SARIF

@req write-sarif@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
    },
    data-forms#canonical-byte-sequence@r1,
    #{sarif-input@r1, sarif-log@r1},
}

When a conforming program (`conforming-program`) writes a check run as
SARIF output:

- When the input does not meet `sarif-input`, the program must return no
  SARIF log (`reject-invalid-inputs`).
- When the input meets `sarif-input` and the run completes, the program
  must return the `canonical-byte-sequence` of the `sarif-log` with no
  trailing line feed (`0x0A`).

### Test vectors

The test vectors for `sarif` are in
[`interchange.test-vectors.jsonl`](interchange.test-vectors.jsonl), a
[test-vector set](sinter:data-forms#test-vector-set@r1). The groups
`sarif-strings` and `sarif` use no `needs`.

#### SARIF string encoding vectors

@schema sarif-string-vector@r1
@cites {
    data-forms#{
        group-schema@r1, json-value@r1, test-vector-set@r1,
        vector-line@r1, vector-meaning@r1,
    },
    files#path@r1,
    findings#message@r1,
    #{
        encode-sarif-strings@r1, sarif-artifact-uri@r1,
        sarif-message-text@r1,
    },
}

`sarif-string-vector` is a `group-schema` for group `sarif-strings` and
tests `encode-sarif-strings`. Each line is a `vector-line` whose meaning
follows `vector-meaning`, omitting `result`. Each `json-value` object in
`input` and `values` holds only the members listed in this table.

| field | type | meaning |
|---|---|---|
| `input.kind` | string | `"message"` for `sarif-message-text`, or `"artifact-uri"` for `sarif-artifact-uri` |
| `input.text` | string | valid `findings#message` when `kind` is `"message"`, or valid `files#path` when `kind` is `"artifact-uri"` |
| `values.text` | string | expected encoded `sarif-message-text` or `sarif-artifact-uri` string |

@example Sample vector lines testing
[encode-sarif-strings](sinter:#encode-sarif-strings@r1) for
[SARIF message text](sinter:#sarif-message-text@r1) and
[SARIF artifact URI](sinter:#sarif-artifact-uri@r1) percent-encoding
([vector-line](sinter:data-forms#vector-line@r1)):

```jsonl
{"form":"#sarif-string-vector@r1","group":"sarif-strings","input":{"kind":"message","text":"expected {a} or {0}, got {{b}}"},"note":"opening and closing braces double per SARIF 3.11.5","values":{"text":"expected {{a}} or {{0}}, got {{{{b}}}}"}}
{"form":"#sarif-string-vector@r1","group":"sarif-strings","input":{"kind":"artifact-uri","text":"this:that/a.md"},"note":"colon in first path segment encodes as %3A for RFC 3986 path-noscheme","values":{"text":"this%3Athat/a.md"}}
```

#### SARIF log vectors

@schema sarif-vector@r1
@cites {
    checks#{
        check-configuration@r1, check-outcome@r1,
        check-parameter-binding@r1, enabled-plugins@r1,
        tier-overrides@r1, warn-only@r1,
    },
    data-forms#{
        canonical-form@r1, group-schema@r1, json-value@r1,
        test-vector-set@r1, vector-line@r1, vector-meaning@r1,
    },
    dataflow#{finding-record@r1, report-record@r1},
    #{sarif-input@r1, sarif-log@r1, write-sarif@r1},
}

`sarif-vector` is a `group-schema` for group `sarif` and tests
`write-sarif`. Each line is a `vector-line` whose meaning follows
`vector-meaning`. Each `json-value` object in `input` and `values` holds
only the members listed in this table. The members `gate`, `preview`,
`base-commit`, `tool-name`, `tool-version`, and `rule-descriptions` are
candidate SARIF inputs, and `result` is `"invalid"` when a candidate
input fails `sarif-input`.

| field | type | meaning |
|---|---|---|
| `input.topology` | string | valid `topology` (`"two-tree"` or `"single-tree"`) |
| `input.target` | string | valid `target` (`"commit"` or `"working-tree"`) |
| `input.preview` | boolean | candidate `preview` flag (`true` occurs only when `gate` is `"review"` and `target` is `"working-tree"`) |
| `input.gate` | string (optional) | candidate `gate` (`"review"` or `"merged"`; absent for a plain check; `"merged"` does not appear with `"working-tree"`) |
| `input.strict` | boolean (optional) | valid `strict` flag (`false` when absent) |
| `input.base-commit` | string (optional) | candidate `base-commit`; absent when none |
| `input.outcome` | string | valid `"blocks"` or `"does-not-block"` (`check-outcome`) |
| `input.enabled-plugins` | array of strings | valid binding of `enabled-plugins` |
| `input.warn-only` | boolean (optional) | valid binding of `warn-only` (`false` when absent) |
| `input.tier-overrides` | array of objects (optional) | valid binding of `tier-overrides` (`[]` when absent); each object holds `gate`, `class`, and `tier` |
| `input.tool-name` | string | candidate `tool-name` |
| `input.tool-version` | string (optional) | candidate `tool-version`; absent when omitted |
| `input.rule-descriptions` | object | candidate map of finding class names to `{"short": string, "full": string, "help": string}` |
| `input.post-historical-findings[]` | array of `finding-record` | valid post-historical findings of the check run (with `class` in the rule classes, the `tree` member equal to `"head"` whenever `location` is present, and distinct `(class, subject)` across `post-historical-findings` and `suppressed-findings`), in arbitrary order |
| `input.suppressed-findings[]` | array of objects | valid suppressed findings of the check run, each a `finding-record` (with `class` in the rule classes and the `tree` member equal to `"head"` whenever `location` is present) plus `"suppression": "acknowledged" \| "historical"`, in arbitrary order |
| `input.reports[]` | array of `report-record` (optional) | valid non-fatal report notices (`[]` when absent), in arbitrary order, with possible duplicates |
| `result` | string | `"valid"` when `input` meets `sarif-input`, `"invalid"` otherwise |
| `values.json` | string (optional) | exact `canonical-form` of `sarif-log` when `result` is `"valid"`; absent (`values` is `{}`) when `result` is `"invalid"` |
