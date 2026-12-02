<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Conformance test vectors
@design vectors@r1
@cites {
    conformance@r1, text@r1, files@r1, data-forms@r1, identifiers@r1,
    ontology@r1, object-store@r1, findings@r1, documents@r1,
    approval@r1, lifecycle@r1, junit@r1,
}
Conformance test-vector checks bind test-vector files to designs and specifications, validate vector files and their `form` pins against declared schemas, and report unverified vector schemas under JUnit test evidence.

A repository maps designs and specifications to conformance test-vector
files through the optional `vector-files` parameter. Each bound vector
file holds a canonical test-vector set whose vector lines pin declared
schemas in the owning design or specification.

Conformance test-vector checks report invalid binding pairs, malformed
vector files, and unmapped vector files, check each vector line's `form`
pin against declared items and retirement state, and report in-force
vector schemas that lack a passing verifying test when JUnit test
evidence exists for the tree.

## Parameters

### Vector files

@schema vector-files@r1
@cites {
    files#path@r1,
    identifiers#{full-name@r1, slug@r1},
    ontology#parameter@r1,
    text#text@r1,
}

The `parameter` `vector-files` is optional. A binding of `vector-files`
is a finite set (which can be empty) of pairs, each pairing a **target
name** (a `text`) with a **file path** (a `text`).

A binding meets the schema `vector-files` when all four of these
conditions hold:

- Every target name is a `slug` (for a design or a top-level
  specification) or a `full-name` (for a specification belonging to a
  design).
- No two pairs in the binding have equal target names.
- Every file path is a valid `path` whose path segment 1 is not
  `.sinter`, containing no line feed (U+000A), and neither starting nor
  ending with a space (U+0020) or a tab (U+0009).
- No two pairs in the binding have equal file paths.

Otherwise, the binding is invalid. When `vector-files` is unbound, every
rule uses the empty set as its binding. A valid binding of
`vector-files` is a finite one-to-one partial map from target names to
valid paths, and **maps** a target name `k` to a valid `path` `p` when
the binding holds the pair `(k, p)`.

## Vector-file bindings

@spec bindings@r1

Bindings connect uniquely named designs and specifications in a tree to
their test-vector files. File checks flag binding pairs whose paths are
absent, whose targets are ineligible, or whose vector files fail the
test-vector set format, and flag unmapped `.test-vectors.jsonl` files
outside `.sinter/`.

### Definitions

#### Vector file

@term vector-file@r1
@cites {
    data-forms#test-vector-set@r1,
    documents#{
        file-readers@r1, item-file@r1, name-set@r1, slug-owner@r1,
        tree-containment@r1,
    },
    files#path@r1,
    identifiers#external-namespaces@r1,
    ontology#{
        declared-item@r1, encoding@r1, item-name@r1, parameter@r1,
        tree@r1,
    },
    #vector-files@r1,
}

This term applies for a `tree` `T`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, and `vector-files` unbound or
bound to a valid binding `V` (with unbound using the empty set). The
`declared-item`s, their kinds, their `item-name`s, their `name-set`s,
and their containment (`tree-containment`, `slug-owner`) are those that
`T` holds in the text `encoding` (`item-file`).

A `declared-item` `x` of `T` is **eligible for a vector file** when `x`
meets one of these three conditions:

1. `x` is of the kind `design`, and `x` is the only declared item in the
   shared set (`name-set`) of `T` with `item-name` equal to the name of
   `x`.
2. `x` is a top-level specification (`slug-owner`), and `x` is the only
   declared item in the shared set (`name-set`) of `T` with `item-name`
   equal to the name of `x`.
3. `x` is of the kind `spec` belonging (`tree-containment`) to a
   `design` `D` of `T`, `D` is the only declared item in the shared set
   of `T` with `item-name` equal to the name of `D`, and `x` is the only
   declared item in the set of `D` (`name-set`) with `item-name` equal
   to the name of `x`.

When an eligible declared item `x` of `T` has its `item-name` mapped by
`V` to a valid `path` `p` and `T` holds a file at `p`, that file is the
**vector file** of `x` in `T`, and `x` is the **owner** of that vector
file. When `x` has a vector file in `T` and the content of that file is
a `test-vector-set`, that content is the **vector set** of `x` in `T`,
and that vector file is a **valid vector file** of `T`; otherwise, `x`
has no vector set. A pair `(k, p)` of `V` whose path `p` names no file
of `T`, or whose target name `k` names no eligible declared item of `T`,
produces no vector file.

#### Invalid-vector-file findings

@atom invalid-vector-file-finding@r1
@cites {
    data-forms#test-vector-set@r1,
    documents#{file-readers@r1, tree-finding@r1},
    files#path@r1,
    findings#{location@r1, path-finding-subject@r1},
    identifiers#external-namespaces@r1,
    ontology#{declared-item@r1, item-name@r1, parameter@r1, tree@r1},
    #{vector-files@r1, vector-file@r1},
}

This atom applies for a `tree` `T`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, and `vector-files` unbound or
bound to a valid binding `V` (with unbound using the empty set).

Under those inputs, `T` has one `tree-finding` of the class
`invalid-vector-file` for each pair `(k, p)` in `V` that meets one or
more of these three conditions:

1. `T` holds no file at valid `path` `p`.
2. No `declared-item` of `T` that is eligible for a `vector-file` has
   `item-name` equal to `k`.
3. `p` is the `vector-file` of an eligible declared item of `T`, and the
   content of the file at `p` in `T` is not a `test-vector-set`.

The subject of that `tree-finding` is the `path-finding-subject` of `p`.
When `T` holds a file at `p`, the `location` of that finding is `p`
alone, with no span; when `T` holds no file at `p`, that finding has no
location.

#### Orphan-vector-file findings

@atom orphan-vector-file-finding@r1
@cites {
    documents#tree-finding@r1,
    files#path@r1,
    findings#{location@r1, path-finding-subject@r1},
    ontology#tree@r1,
    text#text@r1,
    #vector-files@r1,
}

This atom applies for a `tree` `T` and `vector-files` unbound or bound
to a valid binding `V` (with unbound using the empty set).

Under those inputs, `T` has one `tree-finding` of the class
`orphan-vector-file` for each file of `T` whose valid `path` `p` meets
all three of these conditions:

1. Its valid `path` `p` does not start with `.sinter/` (it does not have
   two or more path segments with path segment 1 equal to `.sinter`).
2. The `text` of `p` ends with `.test-vectors.jsonl`.
3. `V` holds no pair `(k, p)` whose file path equals `p`.

The subject of that `tree-finding` is the `path-finding-subject` of `p`.
The `location` of that finding is `p` alone, with no span.

### Returning vector files

@req give-vector-files@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        read-defined-encodings@r1,
    },
    data-forms#test-vector-set@r1,
    documents#file-readers@r1,
    files#path@r1,
    identifiers#external-namespaces@r1,
    ontology#{declared-item@r1, parameter@r1, tree@r1},
    #{vector-files@r1, vector-file@r1},
}

Given a `tree` `T`, valid bindings of the `parameter`s `file-readers`
and `external-namespaces`, and `vector-files` unbound or bound to a
valid binding, when a conforming program (`read-defined-encodings`)
returns the vector files of `T`, the program must return once each
`declared-item` of `T` that has a `vector-file` in `T`, together with
the valid `path` of that vector file, and must return no vector file for
any other item. When that vector file is a valid vector file
(`test-vector-set`), the program must also return its vector set.
Otherwise, the program must return that the item has no vector set.

When `file-readers`, `external-namespaces`, or (when bound)
`vector-files` is invalid, a conforming program must return no vector
file and no vector set (`reject-invalid-inputs`).

### Returning vector-file findings

@req give-vector-file-findings@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        read-defined-encodings@r1,
    },
    documents#{file-readers@r1, tree-finding@r1},
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, parameter@r1, tree@r1},
    #{
        vector-files@r1, invalid-vector-file-finding@r1,
        orphan-vector-file-finding@r1,
    },
}

Given a `tree` `T`, valid bindings of the `parameter`s `file-readers`
and `external-namespaces`, and `vector-files` unbound or bound to a
valid binding, when a conforming program (`read-defined-encodings`)
returns the findings of `T` of one of the `finding-class` values
`invalid-vector-file` or `orphan-vector-file`, the program must return
once each `tree-finding` of that class that `T` has
(`invalid-vector-file-finding`, `orphan-vector-file-finding`), and must
return no other finding of that class.

When `file-readers`, `external-namespaces`, or (when bound)
`vector-files` is invalid, a conforming program must return no finding
of either class (`reject-invalid-inputs`).

### Test vectors

@schema vector-files-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#{
        byte-sequence@r1, code-point-order@r1, text@r1, utf-8-text@r1,
        valid-utf-8@r1,
    },
    files#{path@r1, path-set@r1},
    data-forms#{
        group-schema@r1, hex-text@r1, json-value@r1, test-vector-set@r1,
        vector-line@r1, vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, item-name@r1, tree@r1},
    findings#{finding-subject@r1, location@r1},
    documents#{file-readers@r1, tree-finding@r1},
    #{
        vector-files@r1, vector-file@r1, invalid-vector-file-finding@r1,
        orphan-vector-file-finding@r1, give-vector-files@r1,
        give-vector-file-findings@r1,
    },
}

`vector-files-vector` is a `group-schema` for group `files` in
[`vectors.test-vectors.jsonl`](vectors.test-vectors.jsonl) and tests
`give-vector-files` and `give-vector-file-findings`. That file is a
`test-vector-set` of `vector-line` entries whose meaning follows
`vector-meaning`. Each `json-value` object in `input` and `values` holds
only the members listed in this table, and each JSON string represents a
`text`.

| field | type | meaning |
|---|---|---|
| `input.files` | object | input `tree`, mapping each file's valid `path` to its content `byte-sequence` (`utf-8-text` string when `valid-utf-8`, or `{"bytes": "<hex-text>"}` otherwise) |
| `input.file-readers` | array of arrays | binding of `file-readers` in pair order: each element is one `path-set` string array paired with reader `"markdown"` |
| `input.external-namespaces` | array of strings | binding of `external-namespaces` (element order has no meaning; no two elements are equal) |
| `input.vector-files` | array of 2-string arrays (optional) | binding of `vector-files` (valid or invalid), holding `[target-name, file-path]` pairs (element order has no meaning); absent when `vector-files` is unbound |
| `values.bound[]` | array of objects (optional) | present when `file-readers`, `external-namespaces`, and (when present) `vector-files` are valid; absent (`values` is `{}`) when any of those bindings is invalid; sorted in `code-point-order` of `owner` |
| `values.bound[].owner` | string | `item-name` of the `design` or `spec` owning the `vector-file` |
| `values.bound[].path` | string | valid `path` of that `vector-file` |
| `values.bound[].valid-set` | boolean | `true` when the vector file's content is a `test-vector-set`, `false` otherwise |
| `values.bound[].lines` | integer (`>= 0`, optional) | count of `vector-line` entries in the `test-vector-set` when `valid-set` is `true`; absent when `valid-set` is `false` |
| `values.findings[]` | array of objects (optional) | present when `file-readers`, `external-namespaces`, and (when present) `vector-files` are valid; absent (`values` is `{}`) when any of those bindings is invalid; sorted in `code-point-order` of `class` then `subject` |
| `values.findings[].class` | string | `finding-class` name: `"invalid-vector-file"` or `"orphan-vector-file"` |
| `values.findings[].subject` | string | `finding-subject` text |
| `values.findings[].path` | string (optional) | valid `path` of the finding's `location` (with no span); absent when the finding has no location |

When `values` is `{}`, a `conforming-program` returns no vector file, no
vector set, and no finding of either class (`reject-invalid-inputs`).
Otherwise, `values.bound` holds each bound `vector-file` of `input.files`
and `values.findings` holds each `invalid-vector-file-finding` and each
`orphan-vector-file-finding` (`tree-finding`) of `input.files`.

@example Sample lines testing
[give-vector-files](sinter:#give-vector-files@r1) and
[give-vector-file-findings](sinter:#give-vector-file-findings@r1) on a
valid design-level vector file and on an invalid
[vector-files](sinter:#vector-files@r1) binding mapping two files to one
target ([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#vector-files-vector@r1","group":"files","input":{"external-namespaces":["gh"],"file-readers":[["*.md"]],"files":{"d.md":"# D\n@design d@v1\n\n## Q\n@schema q@v1\nShape.\n","d.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"valid\"}\n{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"y\",\"result\":\"valid\"}\n"},"vector-files":[["d","d.test-vectors.jsonl"]]},"note":"valid design-level vector file with two canonical vector lines","values":{"bound":[{"lines":2,"owner":"d","path":"d.test-vectors.jsonl","valid-set":true}],"findings":[]}}
{"form":"#vector-files-vector@r1","group":"files","input":{"external-namespaces":["gh"],"file-readers":[["*.md"]],"files":{"a.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"valid\"}\n","b.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"y\",\"result\":\"valid\"}\n","d.md":"# D\n@design d@v1\n"},"vector-files":[["d","a.test-vectors.jsonl"],["d","b.test-vectors.jsonl"]]},"note":"duplicate target name in vector-files is an invalid binding and gives empty values","values":{}}
```

## Form-pin checks

@spec form-pins@r1

Each vector line of a valid vector file pins a schema in its owning
design or specification through its `form` member. Form-pin checks
report missing targets, non-schema targets, mismatched schema revision
labels, and retired schemas outside historical files.

### Definitions

#### Form-pin target

@term form-pin-target@r1
@cites {
    data-forms#{
        canonical-form@r1, form-pin@r1, vector-line@r1, vector-object@r1,
    },
    documents#{
        file-readers@r1, item-file@r1, slug-owner@r1,
        tree-containment@r1,
    },
    identifiers#{external-namespaces@r1, full-name@r1},
    ontology#{declared-item@r1, item-name@r1, parameter@r1, tree@r1},
    text#{line@r1, position@r1, slice@r1, utf-8-text@r1},
    #{vector-files@r1, vector-file@r1},
}

This term applies for a `tree` `T`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, `vector-files` unbound or
bound to a valid binding, and a `vector-line` `L` of a valid
`vector-file` `f` whose owner in `T` is `x`. Let `#<part>@<label>` be
the `form-pin` of `L`, with schema part name `<part>` and schema label
`<label>`.

- **Form slice and form position:** The **form slice** of `L` is the
  `slice` of the `utf-8-text` of `f`, on `line` `n` of the text of `f`
  (where `L` is the `n`-th vector line of `f`), starting at the boundary
  immediately after the opening `"` of the string form (`canonical-form`)
  of the value of member `form` of `L`'s `vector-object`, and ending at
  the boundary immediately before the closing `"` of that string form
  (covering any escape sequences `\"` and `\\` in that string form). The
  **form position** of `L` is the `position` of the start boundary of its
  form slice in the text of `f` (column 10 on that line under
  `canonical-form`).
- **Pin name:** The **pin name** of `L` is the `full-name` formed by:
  - when `x` is a `design` `D`, or a `spec` belonging (`tree-containment`)
    to a `design` `D`: the `item-name` of `D`, `#`, and `<part>`;
  - when `x` is a top-level specification (`slug-owner`): the
    `item-name` of `x`, `#`, and `<part>`.
- **Resolved item:** Let `n` be the pin name of `L`. When `T` holds
  (`item-file`) exactly one `declared-item` `y` whose `item-name` equals
  `n` and `x` holds `y` under `tree-containment` (for a `design`,
  directly or through a `spec` belonging to `x`; for a `spec`, held by
  `x`), then `y` is the **resolved item** of `L` in `T`. Otherwise, `L`
  has no resolved item in `T`.

@example Suppose design `d` holds specifications `d#s1` and `d#s2`, and
`d#s1` holds `@schema q@r1` (`d#q`) under
[tree containment](sinter:documents#tree-containment@r1). A
[vector line](sinter:data-forms#vector-line@r1) with `"form":"#q@r1"`
in the [vector file](sinter:#vector-file@r1) of `d` or of `d#s1` has
resolved item `d#q`. The same line in the vector file of `d#s2` has no
resolved item because `d#s2` does not hold `d#q`.

#### Dangling form-pin findings

@atom dangling-form-finding@r1
@cites {
    data-forms#vector-line@r1,
    documents#{
        file-readers@r1, position-subject@r1, slice-location@r1,
        tree-finding@r1,
    },
    findings#location@r1,
    identifiers#external-namespaces@r1,
    ontology#{parameter@r1, tree@r1},
    #{vector-files@r1, vector-file@r1, form-pin-target@r1},
}

This atom applies for a `tree` `T`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, and `vector-files` unbound or
bound to a valid binding.

Under those inputs, `T` has one `tree-finding` of the class
`dangling-form` for each `vector-line` `L` of each valid `vector-file`
`f` of `T` such that `L` has no resolved item in `T` (`form-pin-target`).

The subject of that finding is the `position-subject` of the form
position of `L` in `f`. Its `location` is the `slice-location` of the
form slice of `L` in the text of `f`.

#### Invalid form-pin findings

@atom invalid-form-finding@r1
@cites {
    data-forms#vector-line@r1,
    documents#{
        file-readers@r1, position-subject@r1, slice-location@r1,
        tree-finding@r1,
    },
    findings#location@r1,
    identifiers#external-namespaces@r1,
    ontology#{declared-item@r1, parameter@r1, tree@r1},
    #{vector-files@r1, vector-file@r1, form-pin-target@r1},
}

This atom applies for a `tree` `T`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, and `vector-files` unbound or
bound to a valid binding.

Under those inputs, `T` has one `tree-finding` of the class
`invalid-form` for each `vector-line` `L` of each valid `vector-file`
`f` of `T` such that `L` has a resolved item `y` in `T`
(`form-pin-target`) and `y` is not a `declared-item` of the kind
`schema`.

The subject of that finding is the `position-subject` of the form
position of `L` in `f`. Its `location` is the `slice-location` of the
form slice of `L` in the text of `f`.

#### Suspect form-pin findings

@atom suspect-form-finding@r1
@cites {
    data-forms#{form-pin@r1, vector-line@r1},
    documents#{
        file-readers@r1, position-subject@r1, slice-location@r1,
        tree-finding@r1,
    },
    findings#location@r1,
    identifiers#external-namespaces@r1,
    ontology#{declared-item@r1, item-revision@r1, parameter@r1, tree@r1},
    text#text@r1,
    #{vector-files@r1, vector-file@r1, form-pin-target@r1},
}

This atom applies for a `tree` `T`, valid bindings of the `parameter`s
`file-readers` and `external-namespaces`, and `vector-files` unbound or
bound to a valid binding.

Under those inputs, `T` has one `tree-finding` of the class
`suspect-form` for each `vector-line` `L` of each valid `vector-file`
`f` of `T` that meets both of these conditions:

1. `L` has a resolved item `y` in `T` (`form-pin-target`) that is a
   `declared-item` of the kind `schema`.
2. The schema label of `L`'s `form-pin` differs as a `text` from the
   current revision (`item-revision`) of `y` in `T`.

The subject of that finding is the `position-subject` of the form
position of `L` in `f`. Its `location` is the `slice-location` of the
form slice of `L` in the text of `f`.

#### Retired form-pin findings

@atom retired-form-finding@r1
@cites {
    approval#{approval-kinds@r1, in-force-item@r1, persons@r1},
    data-forms#vector-line@r1,
    documents#{file-readers@r1, position-subject@r1, slice-location@r1},
    findings#{ackable-finding@r1, finding-part@r1, location@r1},
    identifiers#external-namespaces@r1,
    lifecycle#{historical-file@r1, historical-paths@r1, successor@r1},
    object-store#tree-object-store@r1,
    ontology#{declared-item@r1, parameter@r1, retired-item@r1, tree@r1},
    #{vector-files@r1, vector-file@r1, form-pin-target@r1},
}

This atom applies for a `tree` `T` whose `tree-object-store` is valid,
valid bindings of the `parameter`s `approval-kinds`, `file-readers`, and
`external-namespaces`, and `vector-files`, `persons`, and
`historical-paths` each unbound or bound to a valid binding (with
unbound `vector-files` using the empty set and unbound
`historical-paths` using the empty path set).

Under those inputs, `T` has one finding of the class `retired-form`
(`finding-part`, with tree `T` and finding class `retired-form`) for each
`vector-line` `L` of each valid `vector-file` `f` of `T` (with owner
`x`) that meets all four of these conditions:

1. `L` has a resolved item `y` in `T` (`form-pin-target`) that is a
   `declared-item` of the kind `schema`.
2. `x` is in force in `T` under these bindings (`in-force-item`).
3. `f` is not a `historical-file` of `T` under `historical-paths`.
4. `y` is retired (not in force) in `T` under these bindings
   (`in-force-item`, `retired-item`).

The subject of that finding is the `position-subject` of the form
position of `L` in `f`. Its `location` is the `slice-location` of the
form slice of `L` in the text of `f`. The message, mark, and related
messages of that finding are chosen by the program that returns the
finding (`finding-part`). That finding is `ackable` (`ackable-finding`)
when, and only when, `y` has no `successor` in `T` under these bindings.
Otherwise, that finding is not ackable.

### Returning form-pin findings

@req give-form-pin-findings@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    documents#{file-readers@r1, tree-finding@r1},
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, parameter@r1, tree@r1},
    #{
        vector-files@r1, dangling-form-finding@r1,
        invalid-form-finding@r1, suspect-form-finding@r1,
    },
}

Given a `tree` `T`, valid bindings of the `parameter`s `file-readers`
and `external-namespaces`, and `vector-files` unbound or bound to a
valid binding, when a conforming program
(`give-results-over-canonical-objects`, `read-defined-encodings`) returns
the findings of `T` of one of the `finding-class` values `dangling-form`,
`invalid-form`, or `suspect-form`, the program must return once each
`tree-finding` of that class that `T` has (`dangling-form-finding`,
`invalid-form-finding`, `suspect-form-finding`), and must return no
other finding of that class.

When `file-readers`, `external-namespaces`, or (when bound)
`vector-files` is invalid, a conforming program must return no finding
of any of those three classes (`reject-invalid-inputs`).

### Returning retired form-pin findings

@req give-retired-form-findings@r1
@cites {
    approval#{approval-kinds@r1, persons@r1},
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    documents#file-readers@r1,
    findings#finding-part@r1,
    identifiers#external-namespaces@r1,
    lifecycle#historical-paths@r1,
    object-store#tree-object-store@r1,
    ontology#{finding-class@r1, parameter@r1, tree@r1},
    #{vector-files@r1, retired-form-finding@r1},
}

For a `tree` `T` whose `tree-object-store` is valid, valid bindings of
the `parameter`s `approval-kinds`, `file-readers`, and
`external-namespaces`, and `vector-files`, `persons`, and
`historical-paths` each unbound or bound to a valid binding, when a
conforming program (`give-results-over-canonical-objects`,
`read-defined-encodings`) returns the findings of the `finding-class`
`retired-form` of `T`, the program must return once each
`retired-form-finding` (`finding-part`) of `T` and must return no other
finding of the class `retired-form` for `T`.

When the `tree-object-store` of `T`, `approval-kinds`, `file-readers`,
`external-namespaces`, or (when bound) `vector-files`, `persons`, or
`historical-paths` is invalid, a conforming program must return no
finding of the class `retired-form` (`reject-invalid-inputs`).

### Test vectors

#### Form-pin finding vectors

@schema form-pins-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#{
        byte-sequence@r1, code-point-order@r1, slice@r1, span@r1,
        text@r1, utf-8-text@r1, valid-utf-8@r1,
    },
    files#{path@r1, path-set@r1},
    data-forms#{
        group-schema@r1, hex-text@r1, json-value@r1, test-vector-set@r1,
        vector-line@r1, vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, tree@r1},
    findings#{finding-subject@r1, location@r1},
    documents#{file-readers@r1, tree-finding@r1},
    #{
        vector-files@r1, dangling-form-finding@r1,
        invalid-form-finding@r1, suspect-form-finding@r1,
        give-form-pin-findings@r1,
    },
}

`form-pins-vector` is a `group-schema` for group `form-pins` in
[`vectors.test-vectors.jsonl`](vectors.test-vectors.jsonl) and tests
`give-form-pin-findings`. That file is a `test-vector-set` of
`vector-line` entries whose meaning follows `vector-meaning`. Each
`json-value` object in `input` and `values` holds only the members
listed in this table, and each JSON string represents a `text`.

| field | type | meaning |
|---|---|---|
| `input.files` | object | input `tree`, mapping each file's valid `path` to its content `byte-sequence` (`utf-8-text` string when `valid-utf-8`, or `{"bytes": "<hex-text>"}` otherwise) |
| `input.file-readers` | array of arrays | binding of `file-readers` in pair order: each element is one `path-set` string array paired with reader `"markdown"` |
| `input.external-namespaces` | array of strings | binding of `external-namespaces` (element order has no meaning; no two elements are equal) |
| `input.vector-files` | array of 2-string arrays (optional) | binding of `vector-files` (valid or invalid), holding `[target-name, file-path]` pairs (element order has no meaning); absent when `vector-files` is unbound |
| `values.findings[]` | array of objects (optional) | present when `file-readers`, `external-namespaces`, and (when present) `vector-files` are valid; absent (`values` is `{}`) when any of those bindings is invalid; sorted in `code-point-order` of `class` then `subject` |
| `values.findings[].class` | string | `finding-class` name: `"dangling-form"`, `"invalid-form"`, or `"suspect-form"` |
| `values.findings[].subject` | string | `finding-subject` text |
| `values.findings[].location` | object | finding `location` |
| `values.findings[].location.path` | string | valid `path` of the vector file |
| `values.findings[].location.span` | object | `span` object of the form `slice` in the vector file's text |
| `values.findings[].location.span.from` | integer (`>= 0`) | start boundary of the form `slice` in the vector file's text |
| `values.findings[].location.span.to` | integer (`>= 0`) | end boundary of the form `slice` in the vector file's text |

When `values` is `{}`, a `conforming-program` returns no finding of any
of these three classes (`reject-invalid-inputs`). Otherwise,
`values.findings` holds each `dangling-form-finding`,
`invalid-form-finding`, and `suspect-form-finding` (`tree-finding`) of
`input.files`.

@example Sample lines testing
[give-form-pin-findings](sinter:#give-form-pin-findings@r1) across
multiple lines ([dangling-form-finding](sinter:#dangling-form-finding@r1),
[invalid-form-finding](sinter:#invalid-form-finding@r1),
[suspect-form-finding](sinter:#suspect-form-finding@r1)) and with
escaped `"` and `\` characters in a
[form pin](sinter:data-forms#form-pin@r1) label
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#form-pins-vector@r1","group":"form-pins","input":{"external-namespaces":["gh"],"file-readers":[["*.md"]],"files":{"d.md":"# D\n@design d@v1\n\n## Ok\n@schema ok@v1\nOne.\n\n## Old\n@schema old@v2\nTwo.\n\n## R\n@req r@v1\nMust hold.\n","d.test-vectors.jsonl":"{\"form\":\"#ok@v1\",\"group\":\"g1\",\"input\":\"a\",\"result\":\"ok\"}\n{\"form\":\"#old@v1\",\"group\":\"g2\",\"input\":\"b\",\"result\":\"ok\"}\n{\"form\":\"#missing@v1\",\"group\":\"g3\",\"input\":\"c\",\"result\":\"ok\"}\n{\"form\":\"#r@v1\",\"group\":\"g4\",\"input\":\"d\",\"result\":\"ok\"}\n"},"vector-files":[["d","d.test-vectors.jsonl"]]},"note":"multi-line vector file reports suspect-form, dangling-form, and invalid-form with exact line spans","values":{"findings":[{"class":"dangling-form","location":{"path":"d.test-vectors.jsonl","span":{"from":124,"to":135}},"subject":"d.test-vectors.jsonl@L3C10"},{"class":"invalid-form","location":{"path":"d.test-vectors.jsonl","span":{"from":186,"to":191}},"subject":"d.test-vectors.jsonl@L4C10"},{"class":"suspect-form","location":{"path":"d.test-vectors.jsonl","span":{"from":66,"to":73}},"subject":"d.test-vectors.jsonl@L2C10"}]}}
{"form":"#form-pins-vector@r1","group":"form-pins","input":{"external-namespaces":["gh"],"file-readers":[["*.md"]],"files":{"d.md":"# D\n@design d@v1\n\n## Q\n@schema q@v\"1\\2\nShape.\n","d.test-vectors.jsonl":"{\"form\":\"#q@v\\\"1\\\\2\",\"group\":\"g1\",\"input\":\"a\",\"result\":\"ok\"}\n{\"form\":\"#q@v\\\"0\\\\0\",\"group\":\"g2\",\"input\":\"b\",\"result\":\"ok\"}\n"},"vector-files":[["d","d.test-vectors.jsonl"]]},"note":"form pin label with quote and backslash escapes matches exact label and reports suspect-form with escaped span length","values":{"findings":[{"class":"suspect-form","location":{"path":"d.test-vectors.jsonl","span":{"from":70,"to":80}},"subject":"d.test-vectors.jsonl@L2C10"}]}}
```

#### Retired form-pin vectors

@schema retired-forms-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#{
        byte-sequence@r1, code-point-order@r1, slice@r1, span@r1,
        text@r1, utf-8-text@r1, valid-utf-8@r1,
    },
    files#{path@r1, path-set@r1},
    data-forms#{
        group-schema@r1, hex-text@r1, json-value@r1, test-vector-set@r1,
        vector-line@r1, vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{
        containment@r1, declared-item@r1, finding-class@r1,
        item-name@r1, retired-item@r1, tree@r1,
    },
    object-store#tree-object-store@r1,
    findings#{ackable-finding@r1, finding-subject@r1, location@r1},
    documents#{file-readers@r1, tree-containment@r1},
    approval#{approval-kinds@r1, in-force-item@r1, persons@r1},
    lifecycle#{historical-paths@r1, successor@r1},
    #{
        vector-files@r1, retired-form-finding@r1,
        give-retired-form-findings@r1,
    },
}

`retired-forms-vector` is a `group-schema` for group `retired-forms` in
[`vectors.test-vectors.jsonl`](vectors.test-vectors.jsonl) and tests
`give-retired-form-findings`. That file is a `test-vector-set` of
`vector-line` entries whose meaning follows `vector-meaning`. Each
vector stands for a `tree` with a valid `tree-object-store`, `persons`
unbound, and valid bindings of `approval-kinds`, `file-readers`, and
`external-namespaces` producing the declared items and states in
`input.items`. Each `json-value` object in `input` and `values` holds
only the members listed in this table, and each JSON string represents a
`text`.

| field | type | meaning |
|---|---|---|
| `input.files` | object | vector files of the `tree`, mapping each file's valid `path` to its content `byte-sequence` (`utf-8-text` string when `valid-utf-8`, or `{"bytes": "<hex-text>"}` otherwise) |
| `input.items[]` | array of objects | `declared-item`s of the tree |
| `input.items[].kind` | string | declared-item kind: `"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`, `"term"`, or `"decision"` |
| `input.items[].name` | string | `item-name` of the declared item |
| `input.items[].design` | string (optional) | `item-name` of the `design` that holds the item (`containment`, `tree-containment`); absent when no design holds the item |
| `input.items[].spec` | string (optional) | `item-name` of the `spec` that holds the item (`containment`, `tree-containment`); absent when no spec holds the item |
| `input.items[].in-force` | boolean | `true` when in force (`in-force-item`), `false` when retired (`retired-item`) |
| `input.items[].has-successor` | boolean | `true` when the item has one or more `successor`s in the tree, `false` otherwise |
| `input.vector-files` | array of 2-string arrays (optional) | binding of `vector-files` (valid or invalid), holding `[target-name, file-path]` pairs (element order has no meaning); absent when `vector-files` is unbound |
| `input.historical-paths` | array of strings (optional) | binding of `historical-paths` (`path-set`, valid or invalid), holding its path set members in order; absent when `historical-paths` is unbound |
| `values.findings[]` | array of objects (optional) | present when `vector-files` and `historical-paths` (when present) are valid; absent (`values` is `{}`) when either is invalid; sorted in `code-point-order` of `subject` |
| `values.findings[].subject` | string | `finding-subject` text |
| `values.findings[].location` | object | finding `location` |
| `values.findings[].location.path` | string | valid `path` of the vector file |
| `values.findings[].location.span` | object | `span` object of the form `slice` in the vector file's text |
| `values.findings[].location.span.from` | integer (`>= 0`) | start boundary of the form `slice` in the vector file's text |
| `values.findings[].location.span.to` | integer (`>= 0`) | end boundary of the form `slice` in the vector file's text |
| `values.findings[].ackable` | boolean | `true` when the finding is `ackable` (`ackable-finding`), `false` otherwise |

When `values` is `{}`, a `conforming-program` returns no finding of the
`finding-class` `retired-form` (`reject-invalid-inputs`). Otherwise,
`values.findings` holds each `retired-form-finding` of the tree.

@example Sample lines testing
[give-retired-form-findings](sinter:#give-retired-form-findings@r1) and
[retired-form-finding](sinter:#retired-form-finding@r1) on a retired
schema with no [successor](sinter:lifecycle#successor@r1) and on an
invalid [historical-paths](sinter:lifecycle#historical-paths@r1) binding
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#retired-forms-vector@r1","group":"retired-forms","input":{"files":{"docs/d.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"valid\"}\n"},"items":[{"has-successor":false,"in-force":true,"kind":"design","name":"d"},{"design":"d","has-successor":false,"in-force":false,"kind":"schema","name":"d#q"}],"vector-files":[["d","docs/d.test-vectors.jsonl"]]},"note":"retired schema with no successor gives ackable retired-form finding when historical-paths is unbound","values":{"findings":[{"ackable":true,"location":{"path":"docs/d.test-vectors.jsonl","span":{"from":9,"to":14}},"subject":"docs/d.test-vectors.jsonl@L1C10"}]}}
{"form":"#retired-forms-vector@r1","group":"retired-forms","input":{"files":{"docs/d.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"valid\"}\n"},"historical-paths":["!archive/**"],"items":[{"has-successor":false,"in-force":true,"kind":"design","name":"d"},{"design":"d","has-successor":false,"in-force":false,"kind":"schema","name":"d#q"}],"vector-files":[["d","docs/d.test-vectors.jsonl"]]},"note":"invalid historical-paths binding gives empty values","values":{}}
```

## Verification coverage

@spec coverage@r1

When a tree has JUnit test evidence, conformance vectors pinning an
in-force schema expect a passing test carrying a `verifies` edge to that
schema. Coverage checks report each in-force schema pinned by a bound
vector file that lacks a passing verifying test.

### Definitions

#### Unverified-vector findings

@atom unverified-vector-finding@r1
@cites {
    approval#{approval-kinds@r1, in-force-item@r1, persons@r1},
    data-forms#vector-line@r1,
    documents#{file-readers@r1, tree-edge@r1, tree-finding@r1},
    files#path@r1,
    findings#location@r1,
    identifiers#external-namespaces@r1,
    junit#{runner-profiles@r1, tree-evidence@r1, tree-outcome@r1},
    object-store#tree-object-store@r1,
    ontology#{
        declared-item@r1, edge@r1, edge-source@r1, item-name@r1,
        parameter@r1, test@r1, tree@r1, verifies-edge@r1,
    },
    #{vector-files@r1, vector-file@r1, form-pin-target@r1},
}

This atom applies for a `tree` `T` whose `tree-object-store` is valid,
its `tree-evidence`, valid bindings of the `parameter`s
`approval-kinds`, `file-readers`, `external-namespaces`, and
`runner-profiles`, and `vector-files` and `persons` each unbound or
bound to a valid binding (with unbound `vector-files` using the empty
set).

For an in-force `declared-item` `Q` of `T` (`in-force-item`) of the kind
`schema`, a valid `vector-file` `f` of `T` **pins `Q` in force** when at
least one `vector-line` of `f` has `Q` as its resolved item in `T`
(`form-pin-target`).

When `T` has evidence (`tree-evidence`), `T` has one `tree-finding` of
the class `unverified-vector` for each in-force `declared-item` `Q` of
`T` of the kind `schema` that meets all three of these conditions:

1. At least one valid `vector-file` of `T` pins `Q` in force.
2. No `test` of `T` with `tree-outcome` `"passed"` in the
   `tree-evidence` for `T` is the source (`edge-source`) of a
   `tree-edge` of the kind `verifies` that fits its kind in `T`
   (`edge`, `verifies-edge`) and whose cited item is `Q`.
3. Every `test` of `T` that is the source (`edge-source`) of a
   `tree-edge` of the kind `verifies` that fits its kind in `T`
   (`edge`, `verifies-edge`) and whose cited item is `Q` has a
   `tree-outcome` in the `tree-evidence` for `T`.

The subject of that finding is the `item-name` of `Q`. When exactly one
valid `vector-file` of `T` pins `Q` in force, the `location` of that
finding is the valid `path` of that vector file alone, with no span;
when two or more valid `vector-file`s of `T` pin `Q` in force, that
finding has no location.

A `tree` that has no evidence has no `tree-finding` of the class
`unverified-vector`.

### Returning unverified-vector findings

@req give-unverified-vector-findings@r1
@cites {
    approval#{approval-kinds@r1, persons@r1},
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    documents#{file-readers@r1, tree-finding@r1},
    identifiers#external-namespaces@r1,
    junit#{runner-profiles@r1, tree-evidence@r1},
    object-store#tree-object-store@r1,
    ontology#{finding-class@r1, parameter@r1, tree@r1},
    #{vector-files@r1, unverified-vector-finding@r1},
}

Given a `tree` `T` whose `tree-object-store` is valid, its
`tree-evidence`, valid bindings of the `parameter`s `approval-kinds`,
`file-readers`, `external-namespaces`, and `runner-profiles`, and
`vector-files` and `persons` each unbound or bound to a valid binding,
when a conforming program (`give-results-over-canonical-objects`,
`read-defined-encodings`) returns the findings of the `finding-class`
`unverified-vector` of `T`, the program must return once each
`unverified-vector-finding` (`tree-finding`) of `T` and must return no
other finding of that class.

When the `tree-object-store` of `T`, `approval-kinds`, `file-readers`,
`external-namespaces`, `runner-profiles`, or (when bound) `vector-files`
or `persons` is invalid, a conforming program must return no finding of
the class `unverified-vector` (`reject-invalid-inputs`).

### Test vectors

@schema coverage-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#{
        byte-sequence@r1, code-point-order@r1, text@r1, utf-8-text@r1,
        valid-utf-8@r1,
    },
    files#path@r1,
    data-forms#{
        group-schema@r1, hex-text@r1, json-value@r1, test-vector-set@r1,
        vector-line@r1, vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{
        containment@r1, declared-item@r1, edge@r1, edge-source@r1,
        finding-class@r1, item-name@r1, retired-item@r1, test@r1,
        tree@r1, verifies-edge@r1,
    },
    object-store#tree-object-store@r1,
    findings#{finding-subject@r1, location@r1},
    documents#{file-readers@r1, tree-containment@r1, tree-edge@r1},
    approval#{approval-kinds@r1, in-force-item@r1, persons@r1},
    junit#{runner-profiles@r1, tree-evidence@r1, tree-outcome@r1},
    #{
        vector-files@r1, unverified-vector-finding@r1,
        give-unverified-vector-findings@r1,
    },
}

`coverage-vector` is a `group-schema` for group `coverage` in
[`vectors.test-vectors.jsonl`](vectors.test-vectors.jsonl) and tests
`give-unverified-vector-findings`. That file is a `test-vector-set` of
`vector-line` entries whose meaning follows `vector-meaning`. Each
vector stands for a `tree` with a valid `tree-object-store`, `persons`
unbound, and valid bindings of `approval-kinds`, `file-readers`,
`external-namespaces`, and `runner-profiles` producing the declared
items, test outcomes, and `verifies` edges in `input`. Each `json-value`
object in `input` and `values` holds only the members listed in this
table, and each JSON string represents a `text`.

| field | type | meaning |
|---|---|---|
| `input.evidence` | boolean | `true` when the `tree` has evidence (`tree-evidence`); `false` when it has no evidence |
| `input.files` | object | vector files of the `tree`, mapping each file's valid `path` to its content `byte-sequence` (`utf-8-text` string when `valid-utf-8`, or `{"bytes": "<hex-text>"}` otherwise) |
| `input.items[]` | array of objects | `declared-item`s of the tree, indexed from `0` |
| `input.items[].kind` | string | declared-item kind: `"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`, `"term"`, or `"decision"` |
| `input.items[].name` | string | `item-name` of the declared item |
| `input.items[].design` | string (optional) | `item-name` of the `design` that holds the item (`containment`, `tree-containment`); absent when no design holds the item |
| `input.items[].spec` | string (optional) | `item-name` of the `spec` that holds the item (`containment`, `tree-containment`); absent when no spec holds the item |
| `input.items[].in-force` | boolean | `true` when in force (`in-force-item`), `false` when retired (`retired-item`) |
| `input.vector-files` | array of 2-string arrays (optional) | binding of `vector-files` (valid or invalid), holding `[target-name, file-path]` pairs (element order has no meaning); absent when `vector-files` is unbound |
| `input.tests[]` | array of objects | `test`s of the tree, indexed from `0` |
| `input.tests[].outcome` | string (optional) | `tree-outcome` of that test (`"passed"`, `"failed"`, or `"not run"`); absent (`{}`) when that test has no outcome |
| `input.verifies[]` | array of objects | `tree-edge`s of the kind `verifies` (`verifies-edge`) of the tree |
| `input.verifies[].source` | integer (`>= 0`) | 0-based index in `input.tests` of the `test` that is the `edge-source` of that edge |
| `input.verifies[].cited` | integer (`>= 0`) | 0-based index in `input.items` of the cited item of that edge |
| `input.verifies[].fits` | boolean | `true` when the edge fits its kind (`edge`, `verifies-edge`) in the tree, `false` otherwise |
| `values.findings[]` | array of objects (optional) | present when `vector-files` (when present) is valid; absent (`values` is `{}`) when `vector-files` is invalid; sorted in `code-point-order` of `subject` |
| `values.findings[].subject` | string | `finding-subject` text |
| `values.findings[].path` | string (optional) | valid `path` of the finding's `location` (with no span); absent when two or more valid vector files pin that schema in force |

When `values` is `{}`, a `conforming-program` returns no finding of the
`finding-class` `unverified-vector` (`reject-invalid-inputs`).
Otherwise, `values.findings` holds each `unverified-vector-finding` of
the tree.

@example Sample lines testing
[give-unverified-vector-findings](sinter:#give-unverified-vector-findings@r1)
and [unverified-vector-finding](sinter:#unverified-vector-finding@r1) on
an unverified schema pinned by one vector file and on one pinned by two
bound vector files ([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#coverage-vector@r1","group":"coverage","input":{"evidence":true,"files":{"docs/d.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"valid\"}\n"},"items":[{"in-force":true,"kind":"design","name":"d"},{"design":"d","in-force":true,"kind":"schema","name":"d#q"}],"tests":[],"vector-files":[["d","docs/d.test-vectors.jsonl"]],"verifies":[]},"note":"in-force pinned schema with no verifying test gives unverified-vector with vector file path","values":{"findings":[{"path":"docs/d.test-vectors.jsonl","subject":"d#q"}]}}
{"form":"#coverage-vector@r1","group":"coverage","input":{"evidence":true,"files":{"docs/d.s.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"y\",\"result\":\"valid\"}\n","docs/d.test-vectors.jsonl":"{\"form\":\"#q@v1\",\"group\":\"g\",\"input\":\"x\",\"result\":\"valid\"}\n"},"items":[{"in-force":true,"kind":"design","name":"d"},{"design":"d","in-force":true,"kind":"spec","name":"d#s"},{"design":"d","in-force":true,"kind":"schema","name":"d#q","spec":"d#s"}],"tests":[],"vector-files":[["d","docs/d.test-vectors.jsonl"],["d#s","docs/d.s.test-vectors.jsonl"]],"verifies":[]},"note":"two bound vector files pinning the same in-force schema produce one unverified-vector finding with no location","values":{"findings":[{"subject":"d#q"}]}}
```
