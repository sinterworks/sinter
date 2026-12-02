<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Lifecycle
@design lifecycle@r1
@cites {
    conformance@r1, text@r1, files@r1, data-forms@r1, identifiers@r1,
    ontology@r1, object-store@r1, changes@r1, findings@r1, documents@r1,
    approval@r1,
}
Lifecycle checks trace in-force successors of retired declared items and return findings for retired references, edge cycles, and deleted decision records.

Declared items change over time as authors deprecate them, replace them
through `supersedes` edges, or remove decision records. Lifecycle checks
evaluate declared items, trailing example blocks, tests, and sites
against approval state, configured historical paths, and base trees.

## Parameters

### Historical paths

@schema historical-paths@r1
@cites {files#path-set@r1, ontology#parameter@r1}

The `parameter` `historical-paths` is optional. A binding of
`historical-paths` is a `path-set`. A binding meets the schema
`historical-paths` when that path set is valid (including the empty path
set). Otherwise, the binding is invalid. When `historical-paths` is
unbound, every rule of this design uses the empty path set as its
binding.

## Definitions

### Historical files

@term historical-file@r1
@cites {
    files#{path@r1, path-set@r1, path-set-membership@r1},
    object-store#store-file@r1,
    ontology#{parameter@r1, tree@r1},
    #historical-paths@r1,
}

Under a valid binding `H` of the `parameter` `historical-paths` (a valid
`path-set`), a file of a `tree` is a **historical file** of that tree
under `H` when both of these conditions hold:

1. The valid `path` of that file is in the set of `H`
   (`path-set-membership`).
2. That file is neither a store file nor a local file of that tree
   (`store-file`).

## Retirement and successors

@spec retirement@r1

Declared items retire over time when authors deprecate them or replace
them with newer items. In-force declared items can replace a retired
item through effective `supersedes` edges, while existing citations in
documents, trailing example blocks, code, and tests can still refer to
the retired item.

Lifecycle checks compute the in-force successors of retired items and
return `retired` findings for references outside historical files.

### Definitions

#### Successor

@term successor@r1
@cites {
    identifiers#external-namespaces@r1,
    ontology#{
        declared-item@r1, item@r1, edge@r1, supersedes-edge@r1,
        effective-supersedes-edge@r1, retired-item@r1,
        deprecated-item@r1, containment@r1, tree@r1, parameter@r1,
        encoding@r1,
    },
    object-store#tree-object-store@r1,
    documents#{
        file-readers@r1, item-file@r1, tree-edge@r1,
        tree-containment@r1,
    },
    approval#{approval-kinds@r1, persons@r1, in-force-item@r1},
}

This term applies for a `tree` `T` whose `tree-object-store` is valid,
valid bindings of the `parameter`s `approval-kinds` (`A`),
`file-readers` (`F`), and `external-namespaces` (`N`), and `persons`
unbound or bound to a valid binding `L`.

In this term, `declared-item`s (`item-file`), status tags
(`deprecated-item`), `containment` (`tree-containment`), and citation
edges (`tree-edge`, `edge`) come from the text `encoding` of `T` under
`F` and `N`. Whether a declared item of `T` is in force or retired under
these inputs follows `in-force-item` (`retired-item`). A
`supersedes-edge` of `T` is effective under these inputs when it meets
`effective-supersedes-edge` as `in-force-item` evaluates it.

A declared item `y` of `T` **directly replaces** a declared item `x` of
`T` when an effective `supersedes` edge of `T` has `y` as its source and
`x` as its cited item.

For a declared item `x` of `T` that is retired under these inputs, a
declared item `s` of `T` is a **successor** of `x` in `T` when both of
these conditions hold:

1. `s` is in force in `T` under these inputs.
2. A finite sequence of one or more pairs `(u, v)` of declared items of
   `T` meets all three of these conditions:
   - the first item of the first pair is `x`, and the second item of the
     last pair is `s`;
   - for each pair `(u, v)` in the sequence, `v` directly replaces `u`
     in `T`;
   - for each pair before the last, its second item equals the first
     item of the next pair and is retired in `T`.

A declared item of `T` that is in force under these inputs has no
successor. An `item` of `T` that is not a declared item has no
successor.

@example Assume every item is approved and no item is
[deprecated](sinter:ontology#deprecated-item@r1), so every
[supersedes edge](sinter:ontology#supersedes-edge@r1) is
[effective](sinter:ontology#effective-supersedes-edge@r1):

- **Diamond:** `d2` and `d3` each supersede `d1`, and `d4` supersedes
  both `d2` and `d3`. Both `d2` and `d3` are
  [retired](sinter:ontology#retired-item@r1) and `d4` is in force, so
  `d1` has the single successor `d4`.
- **Cycle inside a retired design:** design `new` supersedes design
  `old`, so `old#p` and `old#q` are retired by
  [containment](sinter:ontology#containment@r1). Inside `old`, `old#p`
  and `old#q` supersede each other; neither reaches an in-force item, so
  neither has a successor. If an in-force `new#q` supersedes `old#q`,
  both `old#p` and `old#q` have the single successor `new#q`.
- **Edge into an in-force cycle:** `y` and `z` supersede each other and
  stay in force ([retired-item](sinter:ontology#retired-item@r1)), while
  `y` also supersedes `x`. Because `y` is in force, direct replacement
  from `x` stops at `y`: `y` is the only successor of `x`, and `z` is
  not a successor of `x`.

#### Findings of the class `retired`

@atom retired-finding@r1
@cites {
    identifiers#{
        external-namespaces@r1, citation-entry@r1, inline-citation@r1,
    },
    ontology#{
        declared-item@r1, edge@r1, cites-edge@r1, satisfies-edge@r1,
        verifies-edge@r1, refines-edge@r1, retired-item@r1, test@r1,
        site@r1, object-kind@r1, content-id@r1, tree@r1, parameter@r1,
        encoding@r1,
    },
    object-store#tree-object-store@r1,
    findings#{ackable-finding@r1, finding-part@r1, location@r1},
    documents#{
        file-readers@r1, item-file@r1, example-block@r1,
        canonical-object@r1, tree-edge@r1, origin@r1,
        origin-position@r1, position-subject@r1,
        edge-finding-subject@r1, slice-location@r1,
    },
    approval#{approval-kinds@r1, persons@r1, in-force-item@r1},
    #{historical-paths@r1, historical-file@r1, successor@r1},
}

This atom applies to a `tree` `T` whose `tree-object-store` is valid,
valid bindings of the `parameter`s `approval-kinds`, `file-readers`
(`F`), and `external-namespaces` (`N`), `historical-paths` unbound or
bound to a valid binding `H` (with unbound using the empty path set),
and `persons` unbound or bound to a valid binding.

In this atom, the edges of `T` are the citation edges (`tree-edge`,
`edge`) in the text `encoding` of `T` under `F` and `N`.

A cited item of an edge of `T` **counts as retired** in `T` under these
inputs when the cited item is a `declared-item` of `T` that is not in
force in `T` (`in-force-item`, `retired-item`).

Under these inputs, `T` has one finding of the class `retired`
(`finding-part`, with tree `T` and finding class `retired`):

- for each distinct canonical edge `e` (`edge-finding-subject`,
  `<source-content-id> <edge-kind> <target-content-id>`, `content-id`)
  whose source is a `declared-item` of `T` (`canonical-object`) and that
  meets all three of these conditions:
  1. `e` has kind `cites`, `satisfies`, `verifies`, or `refines`, and
     fits its kind in `T` (`cites-edge`, `satisfies-edge`,
     `verifies-edge`, `refines-edge`);
  2. the cited item of `e` counts as retired in `T`;
  3. at least one declared item of `T` whose canonical object equals the
     canonical object of the source of `e` is in force in `T` and has a
     file (`item-file`) that is not a `historical-file` of `T` under `H`;
- for each distinct canonical `cites` edge `e` (`edge-finding-subject`,
  `example:<32 hex> cites <target-content-id>`, `content-id`) whose
  source is an `example` object (`object-kind`, `example-block`,
  `canonical-object`) of `T` and that meets all three of these
  conditions:
  1. `e` has kind `cites` and fits its kind in `T` (`cites-edge`);
  2. the cited item of `e` counts as retired in `T`;
  3. at least one declared item of `T` whose `example-block` produces
     that `example` object is in force in `T` and has a file
     (`item-file`) that is not a `historical-file` of `T` under `H`;
- for each edge `e` whose source is a `test` or a `site` and that meets
  all three of these conditions:
  1. `e` has kind `cites`, `satisfies`, `verifies`, or `refines`, and
     fits its kind in `T`;
  2. the cited item of `e` counts as retired in `T`;
  3. the file of `e` in `T` is not a `historical-file` of `T` under `H`.

The subject and `location` of that finding follow the source of `e`:

- **Declared item or `example` object source:** the subject is the
  `edge-finding-subject` of `e` (such as
  `example:<32 hex> cites <target-content-id>` for an `example` object),
  and the `location` is the object edge location of `e` in `T`
  (`edge-finding-subject`).
- **Test or site source** (from a `citation-entry` or
  `inline-citation`): the subject is the `position-subject` of the
  `origin-position` of that citation entry or inline citation, and the
  `location` is the `slice-location` of its `origin` slice in the text
  of the file of `e`.

The message, mark, and related messages of that finding are chosen by
the program that returns the finding (`finding-part`). That finding is
`ackable` (`ackable-finding`) when, and only when, the cited
`declared-item` of `e` has no `successor` in `T` under these inputs.
Otherwise, that finding is not ackable.

@example Suppose in-force `billing-2` supersedes `billing`, in-force
`billing-2#limit` supersedes `billing#limit`, and `old-spec#row` is
[deprecated](sinter:ontology#deprecated-item@r1) with no
[successor](sinter:#successor@r1):

- A trailing [example block](sinter:documents#example-block@r1) on an
  in-force item containing `[limit](sinter:billing#limit@r1)` produces
  one non-ackable `retired` finding with
  [edge finding subject](sinter:documents#edge-finding-subject@r1)
  `example:<32 hex> cites pin:<32 hex>` and the
  [slice location](sinter:documents#slice-location@r1) of that inline
  citation. The same inline citation inside an example block of a
  retired item, or in a [historical file](sinter:#historical-file@r1),
  produces no `retired` finding.
- A [site](sinter:ontology#site@r1) with `@cites billing#limit@r1`
  produces a non-ackable `retired` finding (because `billing#limit` has
  successor `billing-2#limit`), whereas `@cites old-spec#row@r1`
  produces an ackable `retired` finding (because `old-spec#row` has no
  successor).

### Returning successors

@req give-successors@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{declared-item@r1, tree@r1, parameter@r1},
    object-store#tree-object-store@r1,
    documents#file-readers@r1,
    approval#{approval-kinds@r1, persons@r1},
    #{historical-paths@r1, successor@r1},
}

For a `tree` `T` whose `tree-object-store` is valid, valid bindings of
the `parameter`s `approval-kinds`, `file-readers`, and
`external-namespaces`, and `historical-paths` and `persons` each unbound
or bound to a valid binding, when a conforming program returns the
`successor`s of a `declared-item` `x` of `T`
(`give-results-over-canonical-objects`, `read-defined-encodings`), the
program must return each `successor` of `x` in `T` once and must return
no other item.

When the `tree-object-store` of `T` or any binding of `approval-kinds`,
`file-readers`, `external-namespaces`, `historical-paths`, or `persons`
is invalid, a conforming program must return no successor for `x`
(`reject-invalid-inputs`).

### Returning `retired` findings

@req give-retired-findings@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, tree@r1, parameter@r1},
    object-store#tree-object-store@r1,
    findings#finding-part@r1,
    documents#file-readers@r1,
    approval#{approval-kinds@r1, persons@r1},
    #{historical-paths@r1, retired-finding@r1},
}

For a `tree` `T` whose `tree-object-store` is valid, valid bindings of
the `parameter`s `approval-kinds`, `file-readers`, and
`external-namespaces`, and `historical-paths` and `persons` each unbound
or bound to a valid binding, when a conforming program returns the
findings of the `finding-class` `retired` of `T`
(`give-results-over-canonical-objects`, `read-defined-encodings`), the
program must return each `retired-finding` (`finding-part`) of `T` once
and must return no other finding of the class `retired` for `T`.

When the `tree-object-store` of `T` or any binding of `approval-kinds`,
`file-readers`, `external-namespaces`, `historical-paths`, or `persons`
is invalid, a conforming program must return no finding of the class
`retired` for `T` (`reject-invalid-inputs`).

### Test vectors

The groups `successors` and `retired` are in the design-level
test-vector file
[lifecycle.test-vectors.jsonl](lifecycle.test-vectors.jsonl), a
test-vector set under [test-vectors](sinter:data-forms#test-vectors@r1).
Neither group uses `needs` or `result`.

#### Successors vectors

@schema successors-vector@r1
@cites {
    conformance#conforming-program@r1,
    text#{text@r1, decimal-numeral@r1},
    data-forms#{
        index@r1, json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{
        declared-item@r1, containment@r1, item-name@r1, edge@r1,
        supersedes-edge@r1, effective-supersedes-edge@r1,
        retired-item@r1, tree@r1,
    },
    object-store#tree-object-store@r1,
    documents#file-readers@r1,
    approval#{approval-kinds@r1, persons@r1, in-force-item@r1},
    #{successor@r1, give-successors@r1},
}

`successors-vector` is a `group-schema` for group `successors` and tests
`give-successors`. Each line is a `vector-line` (with `json-value`
strings as `text`s and integers as `decimal-numeral`s) whose meaning
follows `vector-meaning`. Each vector stands for a `tree` with a valid
`tree-object-store`, `persons` unbound, and valid bindings of
`approval-kinds`, `file-readers`, and `external-namespaces`, where no
other process changes the inputs during the run.

| field | type | meaning |
|---|---|---|
| `input.items` | array of objects | `declared-item`s of the tree in sequence |
| `input.items[].name` | string | `item-name` of the declared item |
| `input.items[].kind` | string | declared-item kind: `"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`, `"term"`, or `"decision"` |
| `input.items[].in-force` | boolean | `true` when in force (`in-force-item`), `false` when retired (`retired-item`) |
| `input.items[].design` | string (optional) | `item-name` of the `design` that holds the item (`containment`); absent when no design holds the item |
| `input.edges` | array of objects | `supersedes-edge`s of the tree that fit their kind (`edge`) |
| `input.edges[].source` | integer (`>= 1`) | 1-based `index` of the source in `input.items` |
| `input.edges[].cited` | integer (`>= 1`) | 1-based `index` of the cited item in `input.items` |
| `input.edges[].effective` | boolean | `true` when effective (`effective-supersedes-edge`), `false` otherwise |
| `input.target` | integer (`>= 1`) | 1-based `index` in `input.items` of the declared item whose successors are queried |
| `values.successors` | array of integers | 1-based `index` values in `input.items` of the `successor`s of `input.target`, each once, in increasing numerical order |

Each object in `input` and `values` holds only the members listed in
this table. When a `conforming-program` returns the successors of
`input.target` under `give-successors`, the program returns the declared
item at each index in `values.successors` once and returns no other
item.

@example Sample lines testing
[give-successors](sinter:#give-successors@r1) and
[successor](sinter:#successor@r1) on a diamond and on a cycle inside a
retired design with an in-force exit
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#successors-vector@r1","group":"successors","input":{"edges":[{"cited":1,"effective":true,"source":2},{"cited":1,"effective":true,"source":3},{"cited":2,"effective":true,"source":4},{"cited":3,"effective":true,"source":4}],"items":[{"in-force":false,"kind":"decision","name":"d1"},{"in-force":false,"kind":"decision","name":"d2"},{"in-force":false,"kind":"decision","name":"d3"},{"in-force":true,"kind":"decision","name":"d4"}],"target":1},"note":"diamond reports the single final successor once","values":{"successors":[4]}}
{"form":"#successors-vector@r1","group":"successors","input":{"edges":[{"cited":1,"effective":true,"source":4},{"cited":3,"effective":true,"source":2},{"cited":2,"effective":true,"source":3},{"cited":3,"effective":true,"source":5}],"items":[{"in-force":false,"kind":"design","name":"old"},{"design":"old","in-force":false,"kind":"req","name":"old#p"},{"design":"old","in-force":false,"kind":"req","name":"old#q"},{"in-force":true,"kind":"design","name":"new"},{"design":"new","in-force":true,"kind":"req","name":"new#q"}],"target":2},"note":"cycle inside a retired design with an exit reaches the in-force exit","values":{"successors":[5]}}
```

#### Retired finding vectors

@schema retired-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#{text@r1, code-point-order@r1},
    files#{path@r1, path-set@r1},
    data-forms#{
        json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{
        declared-item@r1, edge@r1, test@r1, site@r1, external-item@r1,
        object-kind@r1, computed-identity@r1, tree@r1, finding-class@r1,
    },
    object-store#tree-object-store@r1,
    findings#{ackable-finding@r1, finding-part@r1},
    documents#{
        file-readers@r1, read-file@r1, example-block@r1, tree-edge@r1,
        position-subject@r1, edge-finding-subject@r1,
    },
    approval#{approval-kinds@r1, persons@r1, in-force-item@r1},
    #{
        historical-paths@r1, successor@r1, retired-finding@r1,
        give-retired-findings@r1,
    },
}

`retired-vector` is a `group-schema` for group `retired` and tests
`give-retired-findings`. Each line is a `vector-line` (with `json-value`
strings as `text`s) whose meaning follows `vector-meaning`. Each vector
stands for a `tree` with a valid `tree-object-store`, `persons` unbound,
and valid bindings of `approval-kinds`, `file-readers`, and
`external-namespaces`, where no other process changes the inputs during
the run.

| field | type | meaning |
|---|---|---|
| `input.historical-paths` | array of strings | binding of `historical-paths` (`path-set`, valid or invalid), holding its path set members in order |
| `input.edges` | array of objects | citation edges of the tree (`tree-edge`) |
| `input.edges[].kind` | string | edge kind: `"cites"`, `"satisfies"`, `"verifies"`, `"refines"`, or `"supersedes"` |
| `input.edges[].fits` | boolean | `true` when the edge fits its kind (`edge`), `false` otherwise |
| `input.edges[].source-kind` | string | `"declared"` for a `declared-item`, `"example"` for an `example` object (`object-kind`, `example-block`), and `"other"` for a `test` or `site` |
| `input.edges[].source-in-force` | boolean (optional) | present when `source-kind` is `"declared"` or `"example"` (absent for `"other"`): `true` when that declared item, or the parent declared item of that `example` object, is in force (`in-force-item`), `false` otherwise |
| `input.edges[].cited-kind` | string | `"declared"` for a `declared-item`, and `"external"` for an `external-item` or when the edge has no cited item |
| `input.edges[].cited-in-force` | boolean (optional) | present when `cited-kind` is `"declared"` (absent for `"external"`): `true` when that declared item is in force (`in-force-item`), `false` otherwise |
| `input.edges[].cited-has-successor` | boolean (optional) | present when `cited-kind` is `"declared"` (absent for `"external"`): `true` when that declared item has one or more `successor`s, `false` otherwise |
| `input.edges[].path` | string | valid `path` of the `read-file` of the edge (never inside `.sinter/`) |
| `input.edges[].subject` | string | `edge-finding-subject` when `source-kind` is `"declared"` or `"example"` (targeting a `computed-identity` object: `"pin"`, `"name"`, or `"ext"`), or `position-subject` when `source-kind` is `"other"` |
| `values.findings` | array of objects (optional) | present when `input.historical-paths` is a valid `path-set` (one element per `retired-finding` of the tree, in `code-point-order` of `subject`); absent (`values` is `{}`) when `input.historical-paths` is invalid |
| `values.findings[].subject` | string | finding subject (`finding-part`) |
| `values.findings[].ackable` | boolean | `true` when the finding is `ackable` (`ackable-finding`), `false` otherwise |

Each object in `input` and `values` holds only the members listed in
this table. When `values` is `{}`, a `conforming-program` returns no
finding of the `finding-class` `retired` for the tree
(`reject-invalid-inputs`). When `values` is not `{}` and a conforming
program returns the `retired` findings of the tree under
`give-retired-findings`, the program returns one `retired` finding per
element of `values.findings`, with its `subject` and `ackable` value,
and returns no other finding of that class.

@example Sample lines testing
[give-retired-findings](sinter:#give-retired-findings@r1) and
[retired-finding](sinter:#retired-finding@r1) on an `example` object
source ([example-block](sinter:documents#example-block@r1)) and on an
invalid [historical-paths](sinter:#historical-paths@r1) binding
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#retired-vector@r1","group":"retired","input":{"edges":[{"cited-has-successor":true,"cited-in-force":false,"cited-kind":"declared","fits":true,"kind":"cites","path":"docs/guide.md","source-in-force":true,"source-kind":"example","subject":"example:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee cites pin:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}],"historical-paths":[]},"note":"inline citation inside an example block of an in-force item to a retired item gives a finding","values":{"findings":[{"ackable":false,"subject":"example:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee cites pin:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]}}
{"form":"#retired-vector@r1","group":"retired","input":{"edges":[{"cited-has-successor":true,"cited-in-force":false,"cited-kind":"declared","fits":true,"kind":"cites","path":"docs/guide.md","source-kind":"other","subject":"docs/guide.md@L3C1"}],"historical-paths":["!docs/archive/**"]},"note":"invalid historical-paths binding gives empty values","values":{}}
```

## Edge cycles

@spec cycles@r1

Replacement (`supersedes`) and specialization (`refines`) edges link
declared items in the text encoding of a tree. A `cycle` finding reports
a loop that those edges form.

### Definitions

#### Cycle findings

@atom cycle-finding@r1
@cites {
    text#code-point-order@r1,
    identifiers#{
        external-namespaces@r1, declaration@r1, tag-line-text@r1,
    },
    ontology#{
        declared-item@r1, item-name@r1, edge@r1, supersedes-edge@r1,
        refines-edge@r1, tree@r1, parameter@r1, encoding@r1,
    },
    findings#location@r1,
    documents#{
        file-readers@r1, item-file@r1, tree-edge@r1, origin@r1,
        slice-location@r1, tree-finding@r1,
    },
    #{historical-paths@r1, historical-file@r1},
}

This atom applies to a `tree` `T`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, and `historical-paths` unbound
or bound to a valid binding `H` (with unbound using the empty path set).
Under those inputs, the `declared-item`s of `T` come from the text
`encoding` of `T` (`item-file`).

A pair `(x, y)` of `declared-item`s of `T` (including when `x` and `y`
are the same declared item) is a **cycle step** in `T` when, and only
when, some `tree-edge` of `T` is of the kind `supersedes`
(`supersedes-edge`) or `refines` (`refines-edge`), fits its kind
(`ontology#edge`), and has `x` as its source and `y` as its cited item.

A `declared-item` `a` of `T` **reaches** a `declared-item` `b` of `T`
along cycle steps when a finite sequence of one or more cycle steps of
`T` has `a` as the first item of its first pair, has `b` as the second
item of its last pair, and has the second item of each pair before the
last equal to the first item of the next pair.

An **edge cycle** in `T` under those inputs is a non-empty set `C` of
`declared-item`s of `T` that meets both of these conditions:

1. For every `declared-item` `a` in `C` and every `declared-item` `b` in
   `C` (including when `a` and `b` are the same declared item), `a`
   reaches `b` along cycle steps in `T`.
2. No set of `declared-item`s of `T` that holds every `declared-item` of
   `C` and at least one other `declared-item` of `T` meets condition 1.

The **anchor member** of an edge cycle `C` in `T` is the `declared-item`
of `C` whose `item-name` in `T` comes first in `code-point-order` among
the names of all `declared-item`s of `C`.

Under those inputs, `T` has one `tree-finding` of the class `cycle` for
each edge cycle `C` in `T` whose anchor member `d` has a file
(`item-file`) that is not a `historical-file` of `T` under `H`. The
subject of that `tree-finding` is the `item-name` of `d` in `T`. The
`location` of that `tree-finding` is the `slice-location` of the
`origin` slice of the `tag-line-text` of the `declaration` of `d` in the
text of the file of `d` in `T`.

@example Two scenarios illustrate cycle merging and historical-anchor
handling:

1. Decision records `a` and `b` supersede each other
   ([supersedes-edge](sinter:ontology#supersedes-edge@r1)) while `b` and
   `c` refine each other
   ([refines-edge](sinter:ontology#refines-edge@r1)). Every member of
   `{a, b, c}` reaches every other member along cycle steps, so they
   form one maximal edge cycle and produce one `cycle`
   [tree finding](sinter:documents#tree-finding@r1) with subject `a`.
2. Requirements `old#p` and `old#q` supersede each other, making `old#p`
   the anchor member in
   [code-point order](sinter:text#code-point-order@r1). When `old#p`
   stands in a [historical file](sinter:#historical-file@r1) under
   [historical-paths](sinter:#historical-paths@r1) and `old#q` does not,
   the cycle produces no `cycle` finding. When only `old#q` stands in a
   historical file, the tree still has one `cycle` finding anchored at
   `old#p`.

### Returning cycle findings

@req give-cycle-findings@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, tree@r1, parameter@r1},
    documents#{file-readers@r1, tree-finding@r1},
    #{historical-paths@r1, cycle-finding@r1},
}

For a `tree` `T`, valid bindings of the `parameter`s `file-readers` and
`external-namespaces`, and `historical-paths` unbound or bound to a
valid binding, when a conforming program returns the findings of the
`finding-class` `cycle` of `T` (`give-results-over-canonical-objects`,
`read-defined-encodings`), the program must return once each
`cycle-finding` (`tree-finding`) that `T` has under those inputs, and
must return no other finding of the class `cycle`.

When any binding of `file-readers`, `external-namespaces`, or
`historical-paths` is invalid, a conforming program must return no
finding of the class `cycle` for `T` (`reject-invalid-inputs`).

### Test vectors

@schema cycles-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#{text@r1, code-point-order@r1, position@r1, span@r1},
    files#{path@r1, path-set@r1},
    data-forms#{
        index@r1, json-value@r1, vector-line@r1, test-vector-set@r1,
        group-schema@r1, vector-meaning@r1,
    },
    identifiers#{
        external-namespaces@r1, declaration@r1, tag-line-text@r1,
    },
    ontology#{
        declared-item@r1, item-name@r1, object-kind@r1, content-id@r1,
        edge@r1, supersedes-edge@r1, refines-edge@r1, tree@r1,
    },
    findings#{finding-subject@r1, location@r1},
    documents#{
        file-readers@r1, read-file@r1, canonical-object@r1,
        tree-edge@r1, origin-position@r1,
    },
    #{historical-paths@r1, cycle-finding@r1, give-cycle-findings@r1},
}

`cycles-vector` is a `group-schema` for group `cycles` in the
design-level test-vector file
[lifecycle.test-vectors.jsonl](lifecycle.test-vectors.jsonl) and tests
`give-cycle-findings`. That file is a `test-vector-set` of `vector-line`
entries whose meaning follows `vector-meaning`. Group `cycles` uses no
`needs` and omits `result`. Each vector stands for a `tree` and valid
bindings of `file-readers` and `external-namespaces`, where no other
process changes the inputs during the run, and `input.items` and
`input.edges` hold the `declared-item`s and the `supersedes` and
`refines` `tree-edge`s of that tree.

| field | type | meaning |
|---|---|---|
| `input.historical-paths` | array of strings | binding of `historical-paths` (`path-set`, valid or invalid), holding its path set members in order |
| `input.items` | array of objects | `declared-item`s of the `tree`, indexed from `1` (`index`) |
| `input.items[].name` | string | `item-name` of the declared item |
| `input.items[].kind` | string | declared item kind (`"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`, `"term"`, or `"decision"`, matching the object kind word of `id` under `object-kind`) |
| `input.items[].id` | string | `content-id` of the `canonical-object` of the declared item |
| `input.items[].path` | string | valid `path` of the `read-file` of the declared item (never inside `.sinter/`) |
| `input.items[].line` | integer (`>= 1`) | 1-based line number of the `origin-position` of the `tag-line-text` of the `declaration` of the item |
| `input.items[].column` | integer (`>= 1`) | 1-based column of that `origin-position` |
| `input.edges` | array of objects | `supersedes` (`supersedes-edge`) and `refines` (`refines-edge`) `tree-edge`s of the tree |
| `input.edges[].kind` | string | `"supersedes"` or `"refines"` |
| `input.edges[].fits` | boolean | `true` when the edge fits its kind (`ontology#edge`) in the tree, `false` otherwise |
| `input.edges[].source` | integer (`>= 1`) | 1-based `index` in `input.items` of the source of the edge |
| `input.edges[].cited` | integer (`>= 1`) | 1-based `index` in `input.items` of the cited item of the edge |
| `values.findings` | array of objects (optional) | present when `input.historical-paths` is a valid `path-set` (one element per `cycle` finding of the tree (`cycle-finding`), in `code-point-order` of `subject`); absent (`values` is `{}`) when `input.historical-paths` is invalid |
| `values.findings[].subject` | string | `finding-subject` of the finding |
| `values.findings[].path` | string | valid `path` of the finding's `location` |
| `values.findings[].line` | integer (`>= 1`) | 1-based line number of the start `position` of the finding's `location` (`span`) |
| `values.findings[].column` | integer (`>= 1`) | 1-based column of the start `position` of the finding's `location` (`span`) |

Each `json-value` object in `input` and `values` holds only the members
listed in this table, and each JSON string represents a `text`.

When `values` is `{}`, a `conforming-program` returns no finding of the
class `cycle` for the tree under `give-cycle-findings`
(`reject-invalid-inputs`). When `values` is not `{}` and a conforming
program returns findings of the class `cycle` of the tree under those
bindings, the program returns one finding of that class for each element
of `values.findings`, with its `subject`, and no other finding of that
class; when the program returns a finding's `location`, that location
has the `path` and start `position` given by `line` and `column` that
the element states.

@example Sample lines testing
[give-cycle-findings](sinter:#give-cycle-findings@r1) and
[cycle-finding](sinter:#cycle-finding@r1) on a mixed
[supersedes](sinter:ontology#supersedes-edge@r1) and
[refines](sinter:ontology#refines-edge@r1) cycle and on an invalid
binding of [historical-paths](sinter:#historical-paths@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#cycles-vector@r1","group":"cycles","input":{"edges":[{"cited":2,"fits":true,"kind":"supersedes","source":1},{"cited":1,"fits":true,"kind":"refines","source":2}],"historical-paths":[],"items":[{"column":1,"id":"req:000000000000000000000000000001cd","kind":"req","line":5,"name":"d#r1","path":"docs/d.md"},{"column":1,"id":"req:000000000000000000000000000001ce","kind":"req","line":12,"name":"d#r2","path":"docs/d.md"},{"column":1,"id":"design:000000000000000000000000000001cf","kind":"design","line":2,"name":"d","path":"docs/d.md"}]},"note":"mixed cycle of one supersedes edge and one refines edge","values":{"findings":[{"column":1,"line":5,"path":"docs/d.md","subject":"d#r1"}]}}
{"form":"#cycles-vector@r1","group":"cycles","input":{"edges":[{"cited":1,"fits":true,"kind":"supersedes","source":1}],"historical-paths":["docs/**","docs/**"],"items":[{"column":1,"id":"decision:00000000000000000000000000000227","kind":"decision","line":2,"name":"d1","path":"docs/d1.md"}]},"note":"invalid historical-paths binding gives empty values","values":{}}
```

## Decision permanence

@spec decision-permanence@r1

Decision records document standing choices and practices of a
repository, so authors revise or supersede a decision record instead of
deleting it. Comparing a tree against a base tree flags decision records
whose names no longer name any declared item in the shared set of names
of the tree.

### Definitions

#### Findings of the class `deleted-decision`

@atom deleted-decision-finding@r1
@cites {
    identifiers#external-namespaces@r1,
    ontology#{
        declared-item@r1, item-name@r1, same-item@r1, tree@r1,
        parameter@r1, encoding@r1,
    },
    findings#location@r1,
    documents#{file-readers@r1, item-file@r1, name-set@r1, tree-finding@r1},
    text#text@r1,
    #historical-paths@r1,
}

This atom is for a `tree` `T`, a base `tree` `B`, and valid bindings of
the `parameter`s `file-readers` and `external-namespaces`. The
`declared-item`s, their kinds, their `item-name`s, and the `name-set`s
of `T` and `B` are those that `T` and `B` hold in the text `encoding`
under those bindings (`item-file`).

Under those inputs, `T` has one `tree-finding` of the class
`deleted-decision` against `B` for each `text` `t` that is the
`item-name` in `B` of a decision record (`declared-item` of kind
`"decision"`) of `B` such that no `declared-item` in the shared set
(`name-set`) of `T` (of any kind, `same-item`) has an `item-name` in `T`
equal to `t`.

The subject of that `tree-finding` is `t`. That `tree-finding` has no
`location`. Valid bindings of `historical-paths` never suppress
`deleted-decision` findings.

@example When a change deletes the text file of
`@decision rust-bridge@r1` or leaves its file with invalid UTF-8
content, the tree has one `deleted-decision` finding with subject
`rust-bridge` and no [location](sinter:findings#location@r1). By
contrast, moving a decision record between directories, or replacing
`@decision x@r1` with `@req x@r1` in the shared set
([name-set](sinter:documents#name-set@r1),
[same-item](sinter:ontology#same-item@r1)), keeps the name in the shared
set and produces no `deleted-decision` finding.

### Returning `deleted-decision` findings

@req give-deleted-decision-findings@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, tree@r1, parameter@r1},
    documents#{file-readers@r1, tree-finding@r1},
    #{historical-paths@r1, deleted-decision-finding@r1},
}

For a `tree` `T`, a base `tree` `B`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, and `historical-paths` unbound
or bound to a valid binding, when a conforming program returns the
findings of the `finding-class` `deleted-decision` of `T` against `B`
(`give-results-over-canonical-objects`, `read-defined-encodings`), the
program must return each `deleted-decision-finding` (`tree-finding`)
that `T` has against `B` once, and must return no other finding of that
class.

When `file-readers`, `external-namespaces`, or (when bound)
`historical-paths` is invalid, a conforming program must return no
`deleted-decision` finding (`reject-invalid-inputs`).

### Comparing a commit change for deleted decisions

@req compare-change-for-deleted-decisions@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, tree@r1, parameter@r1},
    changes#{
        commit@r1, commit-file@r1, default-branch-name@r1,
        commit-change@r1, change-base@r1, repository-read@r1,
        undisturbed-read@r1,
    },
    documents#file-readers@r1,
    #{historical-paths@r1, give-deleted-decision-findings@r1},
}

For a `commit` `h` of a git repository under valid bindings of the
`parameter`s `default-branch-name`, `file-readers`, and
`external-namespaces`, and `historical-paths` unbound or bound to a
valid binding, when `h` has a `change-base` `b` and every
`repository-read` from which a conforming program reads `b` and the
`commit-file`s of the `tree` of `h` and of the `tree` of `b` is
undisturbed (`undisturbed-read`), when the program returns the findings
of the `finding-class` `deleted-decision` for `h` (`commit-change`), the
program must return the findings that `give-deleted-decision-findings`
obliges for the `tree` of `h` against the `tree` of `b`.

When `default-branch-name`, `file-readers`, `external-namespaces`, or
(when bound) `historical-paths` is invalid, a conforming program must
return no `deleted-decision` finding for `h` (`reject-invalid-inputs`).

### Reporting a commit change with no base

@req report-change-missing-base@r1
@cites {
    conformance#{
        conforming-program@r1, report@r1, reject-invalid-inputs@r1,
        report-missing-parts@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, parameter@r1},
    changes#{
        commit@r1, default-branch-name@r1, commit-change@r1,
        change-base@r1, repository-read@r1, undisturbed-read@r1,
    },
    documents#file-readers@r1,
    #{historical-paths@r1, deleted-decision-finding@r1},
}

For a `commit` `h` of a git repository under valid bindings of the
`parameter`s `default-branch-name`, `file-readers`, and
`external-namespaces`, and `historical-paths` unbound or bound to a
valid binding, when every `repository-read` from which a conforming
program reads whether `h` has a `change-base` is undisturbed
(`undisturbed-read`):

- **When `h` has no `change-base` (including when the default branch has
  no commit):** When a conforming program returns the findings of the
  `finding-class` `deleted-decision` (`deleted-decision-finding`) for
  `h` (`commit-change`), the program must return a `conformance#report`
  stating that `h` has no `change-base` (as the report for that missing
  base under `report-missing-parts`) and must return no
  `deleted-decision` finding.
- **When `h` has a `change-base`:** When a conforming program returns
  the findings of the `finding-class` `deleted-decision` for `h`, or
  returns whether `h` has a `change-base`, the program must not return
  that `h` has no `change-base`.

When `default-branch-name`, `file-readers`, `external-namespaces`, or
(when bound) `historical-paths` is invalid, a conforming program must
return neither `deleted-decision` findings for `h` nor that `h` has no
`change-base` (`reject-invalid-inputs`).

### Test vectors

@schema deleted-decisions-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#{text@r1, code-point-order@r1},
    files#path-set@r1,
    data-forms#{
        group-schema@r1, json-value@r1, vector-line@r1,
        test-vector-set@r1, vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{
        declared-item@r1, item-name@r1, tree@r1, finding-class@r1,
        parameter@r1,
    },
    findings#{finding-subject@r1, location@r1},
    documents#{file-readers@r1, name-set@r1, tree-finding@r1},
    #{
        historical-paths@r1, deleted-decision-finding@r1,
        give-deleted-decision-findings@r1,
    },
}

`deleted-decisions-vector` is a `group-schema` for group
`deleted-decisions` in the design-level test-vector file
[lifecycle.test-vectors.jsonl](lifecycle.test-vectors.jsonl) and tests
`give-deleted-decision-findings`. That file is a `test-vector-set` of
`vector-line` entries whose meaning follows `vector-meaning`. Group
`deleted-decisions` uses no `needs` and omits `result`. Each vector
stands for a base `tree` and a target `tree` and valid bindings of the
`parameter`s `file-readers` and `external-namespaces`, where no other
process changes the inputs during the run. Each JSON string represents a
`text`.

| field | type | meaning |
|---|---|---|
| `input.historical-paths` | array of strings | binding of `historical-paths` (`path-set`, valid or invalid): path set members in order |
| `input.base` | array of objects | sequence of `declared-item`s of the base `tree` |
| `input.tree` | array of objects | sequence of `declared-item`s of the target `tree` |
| `input.base[].name`, `input.tree[].name` | string | `item-name` of the declared item |
| `input.base[].kind`, `input.tree[].kind` | string | object kind word of the declared item: one of `"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`, `"term"`, and `"decision"` |
| `input.base[].set`, `input.tree[].set` | string (optional) | `name-set` of the declared item when it belongs to one: `"shared"` for the shared set, `"design:"` followed by the `item-name` of the `design` item for that design's set, or `"spec:"` followed by the `item-name` of the top-level specification for that specification's set; absent when the item belongs to no name set |
| `values.findings` | array of strings (optional) | present when `input.historical-paths` is a valid `path-set` (`finding-subject` values of all `deleted-decision-finding` (`tree-finding`) findings of `input.tree` against `input.base`, each once, in `code-point-order`); absent (`values` is `{}`) when `input.historical-paths` is invalid |

The `json-value` objects `input`, `values`, and each element of
`input.base` and `input.tree` hold only the members listed in this
table. When `values` is `{}`, a `conforming-program` returns no finding
of the `finding-class` `deleted-decision` (`reject-invalid-inputs`).
When `values` is not `{}` and a conforming program returns the findings
of the `finding-class` `deleted-decision` of `input.tree` against
`input.base` under those bindings, the program returns one
`deleted-decision-finding` with no `location` for each subject in
`values.findings` and returns no other finding of that class.

@example Sample lines testing
[give-deleted-decision-findings](sinter:#give-deleted-decision-findings@r1)
and [deleted-decision-finding](sinter:#deleted-decision-finding@r1) on a
deleted decision record, under a valid wildcard
[historical-paths](sinter:#historical-paths@r1) binding, and under an
invalid `historical-paths` binding
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#deleted-decisions-vector@r1","group":"deleted-decisions","input":{"base":[{"kind":"decision","name":"rust-bridge","set":"shared"}],"historical-paths":[],"tree":[]},"note":"deleted decision record gives one finding","values":{"findings":["rust-bridge"]}}
{"form":"#deleted-decisions-vector@r1","group":"deleted-decisions","input":{"base":[{"kind":"decision","name":"rust-bridge","set":"shared"}],"historical-paths":["**"],"tree":[]},"note":"historical paths never remove deleted-decision findings because they have no location","values":{"findings":["rust-bridge"]}}
{"form":"#deleted-decisions-vector@r1","group":"deleted-decisions","input":{"base":[{"kind":"decision","name":"rust-bridge","set":"shared"}],"historical-paths":["!docs/**"],"tree":[]},"note":"invalid historical-paths binding gives empty values","values":{}}
```
