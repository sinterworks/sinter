<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Object store
@design object-store@v1
@cites {
    conformance@v1, text@v1, identifiers@v1, files@v1, data-forms@v1,
    ontology@v1, findings@v1, changes@v1, rfc/3339, rfc/5234, rfc/7405,
}
The `.sinter/` object store holds durable core statements and extension records as content-addressed canonical JSON files in a tree.

Each durable record lives in one content-addressed file inside the
`.sinter/` directory of a tree, while files inside `.sinter/local/`
remain machine-local outside the object store. Storing each record at a
path derived from its SHA-256 hash keeps record files immutable across
commits and separates committed history from local scratch state.

What a conforming program returns while another process modifies an
input repository, tree, or directory tree is a matter of quality of
implementation; safety obligations still hold.

## Store layout and reading

@spec store@v1

The `.sinter/` directory holds durable core statements and extension
records at hash-derived paths inside a tree, while `.sinter/local/`
stays outside the object store.

### Definitions

#### Object path

@term object-path@v1
@cites {
    rfc/5234, rfc/7405,
    text#{text@v1, production@v1, hex-digit@v1},
    files#path@v1,
    data-forms#hash@v1,
    ontology#{object@v1, content-hash@v1},
}

An **object path** is a `text` that matches the `production`
`object-path` and whose two characters matched by `2hex-digit` after
`.sinter/` equal the first two characters matched by `32hex-digit`
after the second `/`:

```abnf
object-path = %s".sinter/" 2hex-digit "/" 32hex-digit %s".json"
```

Every object path is a valid `path`. For a `hash` `h` (64 `hex-digit`
characters), the **object path** of `h` is `.sinter/`, then the first
two characters of `h`, then `/`, then the first 32 characters of `h`,
then `.json`. The **object path** of an `object` is the object path of
its `content-hash`.

@example The `"approval"` [record](sinter:ontology#record@v1) object
`{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:f6259f147d032738f64394a0796087a3"}],"kind":"approval","subject":"billing#cap","ts":"2026-10-31T14:10:00Z","v":1}`
has [content ID](sinter:ontology#content-id@v1)
`approval:a0d922e6a5b4a9bbe4095e4f38888ca1` and object path
`.sinter/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json`. By contrast,
`.sinter/a0/approval:a0d922e6a5b4a9bbe4095e4f38888ca1.json` is not an
object path because an object path carries no kind prefix.

#### Store file

@term store-file@v1
@cites {
    files#{
        path@v1, directory-tree@v1, file-kind@v1, path-resolution@v1,
    },
    ontology#tree@v1,
}

A valid `path` is a **local path** (a path inside `.sinter/local/`)
when it has three or more path segments, path segment 1 is `.sinter`,
and path segment 2 is `local`. A valid `path` is a **store path** when
it has two or more path segments, path segment 1 is `.sinter`, and it
is not a local path.

A **local file** of a `tree` is a file of that tree whose valid path is
a local path. A **store file** of a `tree` is a file of that tree whose
valid path is a store path (a file of `.sinter/` of that tree under
`ontology#tree`).

In a `directory-tree`, an **existing store file** is a regular file
(`file-kind`) that the last path segment of a store path names in that
directory tree (`path-resolution`).

@example The three-segment [valid path](sinter:files#path@v1)
`.sinter/local/ev.json` is a local path, so a file there is a local
file outside the object store. By contrast, the two-segment valid path
`.sinter/local` is not a local path and is a store path, and the
one-segment valid path `.sinter` is neither a local path nor a store
path. The paths `.sinter/LOCAL/a.json` and `.sinter/local2/a.json` are
also store paths because path comparison is exact.

#### Store object file

@schema store-object-file@v1
@cites {
    files#path@v1,
    text#byte-sequence@v1,
    identifiers#content-id@v1,
    data-forms#{
        canonical-byte-sequence@v1, line-object@v1, json-value@v1,
        hash@v1,
    },
    ontology#object-kind@v1,
    #{object-path@v1, store-file@v1},
}

A `store-file` (a valid `path` that is a store path, together with a
content `byte-sequence`) meets `store-object-file` (is a **store object
file**) when all four of these conditions hold:

1. Its valid path is an `object-path`.
2. Its content is the `canonical-byte-sequence` of a `line-object`.
3. The object path of the `hash` of its content equals its valid path.
4. That `line-object` has no member `id`, has a string member `kind`
   naming an object kind that `ontology#object-kind` marks as allowed
   in `.sinter/` (one of the three core record kinds `"approval"`,
   `"decline"`, and `"void"`, or an extension record kind matching
   `namespace-name "/" bare-kind-word` of `identifiers#content-id` with
   `namespace-name` not equal to `sinter`), and has an integer member
   `v` (`json-value`) equal to `1` when `kind` is a core record kind or
   greater than or equal to `1` when `kind` is an extension record kind.

The **line object** of a store object file is the unique `line-object`
whose `canonical-byte-sequence` is the content of that store object
file.

#### Valid object file

@term valid-object-file@v1
@cites {
    ontology#{
        encoding@v1, object-kind@v1, object@v1, content-hash@v1,
        content-id@v1,
    },
    data-forms#{
        line-object@v1, json-value@v1, decoded-json@v1, hash@v1,
    },
    #{object-path@v1, store-file@v1, store-object-file@v1},
}

Every `store-file` belongs to one of three disjoint classes:

- **Valid object file:** A `store-file` is a **valid object file** when
  it meets `store-object-file` and its `line-object` meets
  `ontology#object-kind` (either its row of `ontology#object-kind` for
  a core record kind, or the extension-record rule of
  `ontology#object-kind` for an extension record kind). The **canonical
  object** of a valid object file is its `line-object`, which is a
  canonical `object` of the kind named by its member `kind`. The
  `content-hash` of that canonical object is the `hash` of the content
  of that valid object file, and its `content-id` is its object kind
  word, `:`, and the first 32 characters of that content hash. A valid
  object file is a valid file of `.sinter/` under `ontology#encoding`,
  holding its canonical object; any store file that is not a valid
  object file is not a valid file of `.sinter/`.
- **Newer object file:** A `store-file` is a **newer object file** (a
  store file of a newer form) when it is not a valid object file, its
  valid path is an `object-path`, the object path of the `hash` of its
  content equals its valid path, and its content has a `decoded-json`
  value that is a `json-value` object with a member `v` whose value is
  an integer greater than `1`.
- **Broken store file:** A `store-file` is a **broken store file** when
  it is neither a valid object file nor a newer object file.

@example A [store file](sinter:#store-file@v1) holding
`{ "kind": "approval", "v": 2, "x": { "y": 1 } }` followed by a line
feed at `.sinter/b6/b663d1683af4c9455df2932217a5b383.json` is a newer
object file because it is not a valid object file, its hash matches its
[object path](sinter:#object-path@v1), and its
[decoded JSON](sinter:data-forms#decoded-json@v1) value is an object
with integer `v` greater than `1`. By contrast, a canonical
[line object](sinter:data-forms#line-object@v1) extension record such
as `{"edges":[],"kind":"acme/review","summary":"v2 extension record","v":2}`
at its matching object path meets
[store-object-file](sinter:#store-object-file@v1) and the
extension-record rule of [object-kind](sinter:ontology#object-kind@v1),
so it is a valid object file. A file at its matching object path holding
`{"v":2,"x":null}` or `{"v":2.0}` has no
[decoded JSON](sinter:data-forms#decoded-json@v1) value and is a broken
store file, and `{"kind":"approval","v":1}` at its matching object path
meets [store-object-file](sinter:#store-object-file@v1) but fails its
row of [object-kind](sinter:ontology#object-kind@v1) and is a broken
store file.

#### Tree object store

@term tree-object-store@v1
@cites {
    conformance#encoding@v1,
    ontology#{tree@v1, encoding@v1, object@v1, object-kind@v1},
    #{store-file@v1, valid-object-file@v1},
}

The **object store** of a `tree` is the set of all store files
(`store-file`) of that tree. Local files of that tree and files outside
`.sinter/` are not members of the object store of that tree.

Under `conformance#encoding` and `ontology#encoding`, the object store
of a tree is one input in the `.sinter/` encoding for objects of the
object kinds that `ontology#object-kind` marks as allowed in `.sinter/`
(the three core record kinds and extension records). The object store
of a tree is **valid** when every store file of that tree is a
`valid-object-file`, and **invalid** otherwise. A tree with zero store
files has a valid object store. When the object store of a tree is
valid, the canonical `object`s that the object store of that tree holds
are the canonical objects of its store files, each once, and no other
object.

#### Invalid-store-file finding

@atom invalid-store-file-finding@v1
@cites {
    findings#{
        finding-part@v1, finding-subject@v1, location@v1, message@v1,
        mark@v1, related-message@v1, ackable-finding@v1,
        path-finding-subject@v1,
    },
    files#path@v1,
    changes#{commit@v1, commit-file@v1},
    data-forms#hex-text@v1,
    ontology#{finding-class@v1, tree@v1},
    text#{
        byte-sequence@v1, valid-utf-8@v1, utf-8-encoding@v1,
        utf-8-text@v1,
    },
    #{store-file@v1, valid-object-file@v1},
}

Two disjoint conditions produce findings (`finding-part`) of the
`finding-class` `invalid-store-file`:

1. **Invalid store file in a tree:** A `tree` has one **store-file
   finding** of the `finding-class` `invalid-store-file` for each
   `store-file` of the tree that is not a `valid-object-file`. Each such
   finding has these `finding-part` values:
   - **tree:** that `tree`;
   - **finding class:** `invalid-store-file`;
   - **subject:** the `path-finding-subject` of the valid `path` of
     that store file (`finding-subject`);
   - **location:** the valid `path` of that store file alone, with no
     span (`location`);
   - **mark and ackability:** no `mark`, and not ackable
     (`ackable-finding`);
   - **message:** a `message` stating what is wrong — stating that the
     file has a newer form when that store file is a newer object file,
     and not stating that the file has a newer form when that store
     file is a broken store file;
   - **related messages:** any `related-message` values that the
     program returns.

2. **Disallowed git tree entry in a commit:** For a `commit` `c` whose
   git tree object is `T`, an entry `E` among the entries of `T`
   (`commit-file`), with byte path `bp` (`byte-sequence`), lies **at
   `.sinter` or inside `.sinter/` and outside `.sinter/local/`** when
   both of these conditions hold:
   - `bp` equals the `utf-8-encoding` of `.sinter`, or `bp` starts with
     the `utf-8-encoding` of `.sinter/`; and
   - `bp` does not start with the `utf-8-encoding` of `.sinter/local/`.

   `c` has one **git-tree-entry finding** of the `finding-class`
   `invalid-store-file` for each distinct byte path `bp` of an entry `E`
   of `T` at `.sinter` or inside `.sinter/` and outside `.sinter/local/`
   that meets at least one of these three conditions:
   - `E` is a symbolic-link entry (mode `120000`);
   - `E` is a submodule entry (mode `160000`); or
   - the name of `E` is not `valid-utf-8`.

   Each such finding has the `tree` of `c`, finding class
   `invalid-store-file`, subject (`finding-subject`) equal to the
   `path-finding-subject` of the `utf-8-text` of `bp` when `bp` is the
   `utf-8-encoding` of a valid `path` and otherwise `bytes:` followed
   by the lowercase `hex-text` of `bp`, no `location`, no `mark`, is
   not ackable (`ackable-finding`), a `message` stating what is wrong
   (and not stating that the file has a newer form), and any
   `related-message` values that the program returns (`finding-part`).

### Validating object paths

@req validate-object-paths@v1
@cites {
    conformance#conforming-program@v1,
    text#text@v1,
    #object-path@v1,
}

When a conforming program validates a `text` as an `object-path`, the
program must return `"valid"` when the text is an object path, and must
return `"invalid"` otherwise.

### Validating store object files

@req validate-store-object-files@v1
@cites {
    conformance#conforming-program@v1,
    files#path@v1,
    text#byte-sequence@v1,
    #{store-file@v1, store-object-file@v1},
}

When a conforming program validates a `store-file` (a store `path` and
a content `byte-sequence`) against `store-object-file`, the program
must return `"valid"` when that store file meets `store-object-file`,
and must return `"invalid"` otherwise.

### Returning store objects

@req give-store-objects@v1
@cites {
    conformance#{conforming-program@v1, reject-invalid-inputs@v1},
    ontology#{tree@v1, object@v1, content-id@v1},
    #{store-file@v1, valid-object-file@v1, tree-object-store@v1},
}

When the `tree-object-store` of a `tree` is valid and a conforming
program returns the canonical `object`s of that object store, the
program must return the canonical object (`valid-object-file`) of each
`store-file` of that tree once, with no extra object and no object from
any local file inside `.sinter/local/`. When a conforming program
returns a text as the `content-id` of a canonical object of the object
store of a tree, the program must return the `content-id` of that
canonical object.

When the `tree-object-store` of a `tree` is invalid, a conforming
program must return no canonical object of that object store
(`reject-invalid-inputs`).

### Returning store findings

@req give-store-findings@v1
@cites {
    conformance#{
        conforming-program@v1, report@v1, reject-invalid-inputs@v1,
    },
    changes#{commit@v1, commit-file@v1},
    ontology#tree@v1,
    findings#finding-part@v1,
    #{
        tree-object-store@v1, store-file@v1,
        invalid-store-file-finding@v1,
    },
}

Whether the `tree-object-store` of a `tree` is valid or invalid, when a
conforming program returns the `invalid-store-file` findings for the
`store-file`s of that tree, the program must return each store-file
finding (`invalid-store-file-finding`, `finding-part`) that the tree has
once, with no extra store-file finding of that class. When the object
store of a tree is invalid, these findings are the `report` of the
invalid object store under `reject-invalid-inputs`.

When a conforming program checks the git entries (`commit-file`) at
`.sinter` or inside `.sinter/` of a `commit` `c`, the program must
return each git-tree-entry finding (`invalid-store-file-finding`,
`finding-part`) that `c` has once, with no extra git-tree-entry finding
of that class.

### Test vectors

Test vectors for this design live in
[`object-store.test-vectors.jsonl`](object-store.test-vectors.jsonl)
as a [test-vector set](sinter:data-forms#test-vector-set@v1). No group
uses `needs`. Groups `object-paths` and `store-object-files` omit
`values`; groups `tree-stores`, `store-entries`, and `store-checks`
omit `result`.

#### Object path vectors

@schema object-path-vector@v1
@cites {
    text#text@v1,
    data-forms#{vector-line@v1, group-schema@v1, vector-meaning@v1},
    #{object-path@v1, validate-object-paths@v1},
}

`object-path-vector` is a `group-schema` for group `object-paths` and
tests `validate-object-paths`. Each line is a `vector-line` whose
meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.path` | string | `text` to validate as an `object-path` |
| `result` | string | `"valid"` when `input.path` is an `object-path`, `"invalid"` otherwise |

The `input` object holds only the member listed in this table.

@example Sample lines testing
[validate-object-paths](sinter:#validate-object-paths@v1) on valid and
invalid [object-path](sinter:#object-path@v1) inputs
([vector-line](sinter:data-forms#vector-line@v1)):

```json
{"form":"#object-path-vector@v1","group":"object-paths","input":{"path":".sinter/0d/0d000000000000000000000000000000.json"},"note":"valid object path with matching two-digit directory prefix","result":"valid"}
{"form":"#object-path-vector@v1","group":"object-paths","input":{"path":".sinter/ab/0d000000000000000000000000000000.json"},"note":"directory prefix does not match first two hex digits of file name","result":"invalid"}
```

#### Store object file vectors

@schema store-object-file-vector@v1
@cites {
    files#path@v1,
    text#{byte-sequence@v1, valid-utf-8@v1, utf-8-text@v1},
    data-forms#{
        hex-text@v1, vector-line@v1, group-schema@v1, vector-meaning@v1,
    },
    #{
        store-file@v1, store-object-file@v1,
        validate-store-object-files@v1,
    },
}

`store-object-file-vector` is a `group-schema` for group
`store-object-files` and tests `validate-store-object-files`. Each line
is a `vector-line` whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.path` | string | store `path` of the `store-file` |
| `input.content` | string or `{"bytes": string}` | content `byte-sequence` of the `store-file`: its `utf-8-text` when `valid-utf-8`, or `{"bytes": <hex-text>}` when not `valid-utf-8` |
| `result` | string | `"valid"` when the `store-file` meets `store-object-file`, `"invalid"` otherwise |

The `input` object holds only the members listed in this table. Each
`{"bytes": <hex-text>}` object holds only `bytes`. A content value uses
that object only for a byte sequence that is not `valid-utf-8`.

@example Sample lines testing
[validate-store-object-files](sinter:#validate-store-object-files@v1)
against [store-object-file](sinter:#store-object-file@v1) for a core
record, an extension record, a reserved `sinter/` namespace, and
disallowed kind `example`
([vector-line](sinter:data-forms#vector-line@v1)):

```json
{"form":"#store-object-file-vector@v1","group":"store-object-files","input":{"content":"{\"kind\":\"approval\",\"v\":1}","path":".sinter/c3/c328ccadb62e6d4bd4c4eb567485ed95.json"},"note":"minimal approval store object file passes store-object-file even without by and edges","result":"valid"}
{"form":"#store-object-file-vector@v1","group":"store-object-files","input":{"content":"{\"kind\":\"acme/review\",\"v\":1}","path":".sinter/3e/3e9148682406277b1d7229591ff29be5.json"},"note":"minimal extension record file passes store-object-file","result":"valid"}
{"form":"#store-object-file-vector@v1","group":"store-object-files","input":{"content":"{\"kind\":\"sinter/review\",\"v\":1}","path":".sinter/7f/7f854be9902058e0cf02ed947e2538b9.json"},"note":"reserved namespace sinter is not allowed in .sinter/","result":"invalid"}
{"form":"#store-object-file-vector@v1","group":"store-object-files","input":{"content":"{\"edges\":[{\"kind\":\"about\",\"to\":\"name:0f17c8dd86ac60f052972d0be8ace0c2\"}],\"index\":1,\"kind\":\"example\",\"text\":\"Sample example.\",\"v\":1}","path":".sinter/ed/edd51b4cb31d14f5ac4e7b8f651311e6.json"},"note":"kind example is not allowed in .sinter/","result":"invalid"}
```

#### Tree store vectors

@schema tree-store-vector@v1
@cites {
    files#path@v1,
    text#{
        byte-sequence@v1, valid-utf-8@v1, utf-8-text@v1,
        code-point-order@v1,
    },
    data-forms#{
        hex-text@v1, line-object@v1, vector-line@v1, group-schema@v1,
        vector-meaning@v1,
    },
    ontology#{tree@v1, object@v1, content-id@v1, finding-class@v1},
    findings#{finding-part@v1, finding-subject@v1, location@v1},
    #{
        tree-object-store@v1, valid-object-file@v1,
        invalid-store-file-finding@v1, give-store-objects@v1,
        give-store-findings@v1,
    },
}

`tree-store-vector` is a `group-schema` for group `tree-stores` and
tests `give-store-objects` and `give-store-findings`. Each line is a
`vector-line` whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.files` | object | input `tree`, mapping each file's valid `path` to its content `byte-sequence` (`utf-8-text` string when `valid-utf-8`, or `{"bytes": <hex-text>}` otherwise) |
| `values.findings[]` | array of objects | all store-file findings (`invalid-store-file-finding`) of the tree, sorted in `code-point-order` of `subject` |
| `values.findings[].class` | string | `finding-class`: `"invalid-store-file"` |
| `values.findings[].subject` | string | `finding-subject` text |
| `values.findings[].location.path` | string | valid `path` of the file (`location` with no span) |
| `values.findings[].newer-form` | boolean | `true` for a newer object file (`valid-object-file`), `false` for a broken store file |
| `values.objects` | object (optional) | present exactly when the `tree-object-store` is valid, mapping each canonical `object`'s `content-id` to that canonical object (`line-object`); absent when the store is invalid (no canonical object returned) |

Each `input`, `values`, `values.findings[]`, and
`values.findings[].location` object holds only the members listed for it
in this table. Each `{"bytes": <hex-text>}` object holds only `bytes`. A
file content value uses that object only for a byte sequence that is not
`valid-utf-8`. Each finding in `values.findings` has the `finding-part`
values defined by `invalid-store-file-finding` for its store-file class
(`newer-form` matches whether that store file is a newer object file).

@example Sample lines testing
[give-store-objects](sinter:#give-store-objects@v1) and
[give-store-findings](sinter:#give-store-findings@v1) on an `"approval"`
carrying `agent` and on a newer-form store file
([invalid-store-file-finding](sinter:#invalid-store-file-finding@v1),
[vector-line](sinter:data-forms#vector-line@v1)):

```json
{"form":"#tree-store-vector@v1","group":"tree-stores","input":{"files":{".sinter/3f/3f9539594dd0b898eb4d2456d260781c.json":"{\"agent\":\"helper-bot\",\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"v\":1}"}},"note":"approval carrying agent fails valid-object-file and triggers invalid-store-file","values":{"findings":[{"class":"invalid-store-file","location":{"path":".sinter/3f/3f9539594dd0b898eb4d2456d260781c.json"},"newer-form":false,"subject":".sinter/3f/3f9539594dd0b898eb4d2456d260781c.json"}]}}
{"form":"#tree-store-vector@v1","group":"tree-stores","input":{"files":{".sinter/b6/b663d1683af4c9455df2932217a5b383.json":"{ \"kind\": \"approval\", \"v\": 2, \"x\": { \"y\": 1 } }\n"}},"note":"widened non-canonical v:2 JSON object at matching object path counts as newer form","values":{"findings":[{"class":"invalid-store-file","location":{"path":".sinter/b6/b663d1683af4c9455df2932217a5b383.json"},"newer-form":true,"subject":".sinter/b6/b663d1683af4c9455df2932217a5b383.json"}]}}
```

#### Store-entry vectors

@schema store-entry-vector@v1
@cites {
    conformance#conforming-program@v1,
    changes#{commit@v1, commit-file@v1},
    data-forms#{
        json-value@v1, hex-text@v1, vector-line@v1, group-schema@v1,
        vector-meaning@v1,
    },
    findings#{finding-part@v1, finding-subject@v1},
    text#{
        byte-sequence@v1, valid-utf-8@v1, utf-8-encoding@v1,
        code-point-order@v1,
    },
    #{invalid-store-file-finding@v1, give-store-findings@v1},
}

`store-entry-vector` is a `group-schema` for group `store-entries` and
tests `give-store-findings`. Each line is a `vector-line` whose meaning
follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.entries[]` | array of objects | entries listed by the git tree object of the checked `commit` (`commit-file`), with no two entries sharing a byte path |
| `input.entries[].name` | string or `{"bytes": string}` | entry name `byte-sequence`: a JSON string when it is `valid-utf-8` (representing its `utf-8-encoding`), or `{"bytes": <hex-text>}` otherwise |
| `input.entries[].mode` | string | octal entry mode: `"40000"` for a tree entry, `"100644"`, `"100664"`, or `"100755"` for a regular-file entry, `"120000"` for a symbolic-link entry, or `"160000"` for a submodule entry |
| `input.entries[].entries` | array of objects (tree entries only) | nested entries of the named git tree object in the same form; present on `"40000"` entries and absent on other entries |
| `values.findings[]` | array of objects | all git-tree-entry findings (`invalid-store-file-finding`) of the commit, sorted in `code-point-order` of `subject` |
| `values.findings[].class` | string | `"invalid-store-file"` |
| `values.findings[].subject` | string | `finding-subject` text |

Each `json-value` object in `input` and `values` holds only the members
listed in this table, and each `{"bytes": <hex-text>}` object holds only
`bytes`. When a `conforming-program` checks the git entries at `.sinter`
or inside `.sinter/` of that commit under `give-store-findings`, it
returns each finding in `values.findings` once (each with no location,
no mark, and not ackable under `finding-part`), and no other
git-tree-entry finding of that class.

@example Sample lines testing
[give-store-findings](sinter:#give-store-findings@v1) and
[invalid-store-file-finding](sinter:#invalid-store-file-finding@v1)
for a symbolic link and a non-UTF-8 entry name encoded as
[hex-text](sinter:data-forms#hex-text@v1)
([vector-line](sinter:data-forms#vector-line@v1)):

```json
{"form":"#store-entry-vector@v1","group":"store-entries","input":{"entries":[{"entries":[{"mode":"120000","name":"bad-link"}],"mode":"40000","name":".sinter"}]},"note":"symbolic link inside .sinter/ is reported as invalid-store-file","values":{"findings":[{"class":"invalid-store-file","subject":".sinter/bad-link"}]}}
{"form":"#store-entry-vector@v1","group":"store-entries","input":{"entries":[{"entries":[{"mode":"100644","name":{"bytes":"ff"}}],"mode":"40000","name":".sinter"}]},"note":"non-UTF-8 entry name inside .sinter/ uses bytes:<hex> subject","values":{"findings":[{"class":"invalid-store-file","subject":"bytes:2e73696e7465722fff"}]}}
```

## Store checks

@spec store-checks@v1

Store checks evaluate the integrity of `.sinter/` across commits and
working trees and define the findings for store alterations, withdrawn
files, unaccepted statements, and statement conflicts.

### Definitions

#### Accepted record

@term accepted-record@v1
@cites {
    conformance#{design@v1, input@v1},
    identifiers#content-id@v1,
    ontology#{
        statement@v1, void-statement@v1, object-withdrawal@v1,
        object-kind@v1, content-id@v1, edge@v1, topic@v1, tree@v1,
    },
    #{tree-object-store@v1, base-comparison@v1},
}

The **acceptance rule** of a kind of `statement` is the condition,
defined by a `design` for that kind, under which a statement of that
kind is accepted in a `tree`. A statement of a kind for which no design
defines an acceptance rule is not accepted.

The acceptance rule of the kind `"void"` (`void-statement`) is as
follows. For a `tree` `T` whose object store (`tree-object-store`) is
valid, let `V` be a `"void"` object in `T`, and let `U` be the set of
canonical objects held by the valid `input`s of the check:

- the valid object store of `T`; and
- whenever the check compares `T` with a base `tree` `B` under
  `base-comparison`, `B` is not a missing part, and the object store of
  `B` is valid, the valid object store of `B`.

When the object store of `T` is invalid, no `"void"` is accepted in `T`.
`V` is accepted in `T` when, and only when, both of these conditions
hold:

1. `V` meets its row of `ontology#object-kind` (in particular, its one
   `withdraws` `edge` names a `content-id` `w` of a withdrawable kind —
   `"approval"`, `"decline"`, or an extension record kind — and every
   other edge of `V` has `kind` equal to `revises` and names a content
   ID of `identifiers#content-id`).
2. When `U` holds an object `X` whose `content-id` equals `w`, and `X`
   is an `"approval"`, a `"decline"`, or an extension record with `v`
   equal to `1`, the set of `revises` edges of `V` equals the set of
   `revises` edges of `X` (empty when `X` holds no `revises` edge).

Whether a `"void"` counts in `T` (is a counting void in `T`), and its
effect on objects in `.sinter/`, replaced judgments, and latest
statements, follow `ontology#object-withdrawal`,
`ontology#void-statement`, and `ontology#topic`.

@example Suppose a valid
[object store](sinter:#tree-object-store@v1) of base tree `B` holds the
`"decline"` object `decline:35c32fbebc90a4befce808bf093d3826`, whose
[edges](sinter:ontology#edge@v1) are `judges` targeting
`req:f6259f147d032738f64394a0796087a3` and `revises` targeting
`approval:a0d922e6a5b4a9bbe4095e4f38888ca1`. In a valid head tree `T`,
a `"void"` ([void-statement](sinter:ontology#void-statement@v1))
holding `withdraws` targeting `decline:35c32fbebc90a4befce808bf093d3826`
and the copied `revises` edge targeting
`approval:a0d922e6a5b4a9bbe4095e4f38888ca1` satisfies both conditions
and is accepted in `T`. A `"void"` withdrawing that same `"decline"`
with only the `withdraws` edge omits the copied `revises` edge while
`U` holds the `"decline"`, so condition 2 fails and that `"void"` is
not accepted in `T`. When `U` does not hold the withdrawn `"decline"`,
both `"void"` objects satisfy condition 1 under
[object-kind](sinter:ontology#object-kind@v1) and are accepted in `T`.

#### Base comparison

@term base-comparison@v1
@cites {
    conformance#{input@v1, dependence@v1},
    ontology#{tree@v1, default-branch@v1},
    changes#{
        commit@v1, commit-change@v1, change-base@v1, shallow-commit@v1,
        working-tree@v1, head-commit@v1,
    },
}

For a check that compares a head `tree` `H` with a base `tree` `B`,
whether a run checks a change on a branch (`commit-change`) or a
`commit` `h` of the `default-branch`, and whether the run provides an
explicit base commit, are `input`s of the run:

- **Change on a branch:** `H` is the checked tree of the change (the
  tree of a `commit` or of a `working-tree`), and `h` is the commit of
  that tree (for a working tree, its `head-commit`). `B` is the tree of
  the base commit provided as an input of the run or, when no base
  commit is provided, the tree of the `change-base` of `h` (the base of
  its `commit-change`).
- **Default-branch commit:** For a commit `h` of the `default-branch`,
  `H` is the tree of `h`, and `B` is the tree of the base commit
  provided as an input of the run or, when no base commit is provided,
  the tree of the first parent of `h`, or the empty tree with zero files
  when `h` has no parent and is not a `shallow-commit`.

When no base commit is provided as an input of the run, and either (for
a change on a branch) the working tree has no head commit or `h` has no
`change-base`, or (for a default-branch commit) `h` is a
`shallow-commit`, `B` is a part that the git repository lacks under
`conformance#input`, and each result of a check comparing `H` with `B`
that depends on `B` (`dependence`) needs that part.

#### Altered-store-file finding

@atom altered-store-file-finding@v1
@cites {
    findings#{
        finding-part@v1, finding-subject@v1, path-finding-subject@v1,
        message@v1, location@v1, mark@v1, related-message@v1,
        ackable-finding@v1,
    },
    files#path@v1,
    ontology#{finding-class@v1, tree@v1, content-id@v1, object-withdrawal@v1},
    #{
        store-file@v1, valid-object-file@v1, base-comparison@v1,
    },
}

For a base `tree` `B` and a head `tree` `H` (`base-comparison`), `H` has
one finding (`finding-part`) of the `finding-class` `altered-store-file`
for each `store-file` `F` of `B` (with valid `path` `p` and content `b`)
such that `H` does not hold a `store-file` at `p` with content `b`,
except when `H` holds no file at `p`, every `store-file` of `H` is a
`valid-object-file`, `F` is a `valid-object-file`, and a counting void
(`object-withdrawal`) in `H` names the `content-id` of the canonical
object of `F` with its `withdraws` edge.

Each finding has tree `H`, finding class `altered-store-file`, subject
(`finding-subject`) equal to the `path-finding-subject` of `p`,
`location` equal to `p` alone (with no span) in `H` when `H` holds a
file at `p` and none when `H` holds no file at `p`, no `mark`, is not
ackable (`ackable-finding`), a `message` stating what is wrong, and any
`related-message` values that the program returns (`finding-part`).

#### Withdrawn-store-file finding

@atom withdrawn-store-file-finding@v1
@cites {
    findings#{
        finding-part@v1, finding-subject@v1, path-finding-subject@v1,
        message@v1, location@v1, mark@v1, related-message@v1,
        ackable-finding@v1,
    },
    files#path@v1,
    ontology#{finding-class@v1, tree@v1, object-withdrawal@v1},
    #{
        store-file@v1, valid-object-file@v1, tree-object-store@v1,
        base-comparison@v1,
    },
}

For a base `tree` `B` and a head `tree` `H` (`base-comparison`) whose
`tree-object-store` is valid, `H` has one finding (`finding-part`) of
the `finding-class` `withdrawn-store-file` for each `valid-object-file`
`F` of `H` (with valid `path` `p` and content `b`) such that `B` does
not hold a `store-file` at `p` with content `b` and the canonical object
of `F` is withdrawn by a counting void (`object-withdrawal`) in `H`.

Each finding has tree `H`, finding class `withdrawn-store-file`, subject
(`finding-subject`) equal to the `path-finding-subject` of `p`,
`location` equal to `p` alone (with no span) in `H`, no `mark`, is not
ackable (`ackable-finding`), a `message` stating what is wrong, and any
`related-message` values that the program returns (`finding-part`).

#### Unaccepted-statement finding

@atom unaccepted-statement-finding@v1
@cites {
    findings#{
        finding-part@v1, finding-subject@v1, message@v1, location@v1,
        mark@v1, related-message@v1, ackable-finding@v1,
    },
    ontology#{
        finding-class@v1, tree@v1, statement@v1, topic@v1, content-id@v1,
    },
    #{object-path@v1, tree-object-store@v1, accepted-record@v1},
}

A `tree` `T` whose `tree-object-store` is valid has one finding
(`finding-part`) of the `finding-class` `unaccepted-statement` for each
`statement` `S` held by the object store of `T` that is not accepted in
`T` (it fails `ontology#topic` or the acceptance rule of its kind under
`accepted-record`).

Each finding has tree `T`, finding class `unaccepted-statement`, subject
(`finding-subject`) equal to the `content-id` of `S`, `location` equal
to the `object-path` of `S` alone (with no span) in `T`, no `mark`, is
not ackable (`ackable-finding`), a `message` stating what is wrong, and
any `related-message` values that the program returns (`finding-part`).

#### Statement-conflict finding

@atom statement-conflict-finding@v1
@cites {
    findings#{
        finding-part@v1, finding-subject@v1, message@v1, location@v1,
        mark@v1, related-message@v1, ackable-finding@v1,
    },
    ontology#{
        finding-class@v1, tree@v1, conflict@v1, content-id@v1,
        declared-item@v1, statement@v1,
    },
    #tree-object-store@v1,
}

A `tree` `T` whose `tree-object-store` is valid has one finding
(`finding-part`) of the `finding-class` `statement-conflict` for each
`conflict` that exists in `T` (over the canonical `statement`s held by
the object store of `T`).

Each finding has tree `T`, finding class `statement-conflict`, subject
(`finding-subject`) equal to the `content-id` of the conflicted
`declared-item` object, no `location`, no `mark`, is not ackable
(`ackable-finding`), a `message` stating what is in conflict, and any
`related-message` values that the program returns (`finding-part`).

### Returning store-check findings

@req give-store-check-findings@v1
@cites {
    conformance#{
        conforming-program@v1, reject-invalid-inputs@v1,
        report-missing-parts@v1,
    },
    ontology#{tree@v1, void-statement@v1, content-id@v1},
    findings#finding-part@v1,
    #{
        tree-object-store@v1, accepted-record@v1, base-comparison@v1,
        altered-store-file-finding@v1, withdrawn-store-file-finding@v1,
        unaccepted-statement-finding@v1,
    },
}

When a conforming program runs any of these three checks, the program
must return each finding (`finding-part`) that the bullet of that check
names once, and must return no other such finding:

- **Altered store files:** comparing a base `tree` `B` and a head `tree`
  `H` (`base-comparison`), whether the `tree-object-store` of `B` or `H`
  is valid or invalid, each `altered-store-file-finding` that `H` has
  relative to `B`.
- **Withdrawn store files:** comparing a base `tree` `B` and a head
  `tree` `H` (`base-comparison`) whose `tree-object-store` is valid,
  each `withdrawn-store-file-finding` that `H` has relative to `B`.
- **Void acceptance:** on a `tree` `T` whose `tree-object-store` is
  valid (where `T` and `B` are the head tree and base tree of
  `base-comparison` when the check compares against a base), each
  `unaccepted-statement-finding` that `T` has for a `"void"` statement
  (`void-statement`, `accepted-record`).

When a check compares against a base tree `B` and `B` is a missing part
under `base-comparison`, the program must withhold every finding of
**Altered store files** and **Withdrawn store files**, and for **Void
acceptance** must withhold any result for a `"void"` statement whose
acceptance depends on `B` (namely when the object store of `T` does not
hold an object whose `content-id` equals the target of the `"void"`
statement's `withdraws` edge) (`report-missing-parts`). For any check
that requires a valid `tree-object-store`, when that object store is
invalid, the program must return no finding of that check
(`reject-invalid-inputs`).

### Reporting uncommitted store files

@req report-uncommitted-statements@v1
@cites {
    conformance#conforming-program@v1,
    changes#{
        working-tree@v1, head-commit@v1, commit-file@v1,
        working-tree-file@v1, repository-read@v1, undisturbed-read@v1,
    },
    #store-file@v1,
}

When a conforming program checks a `working-tree` of a git repository in
an undisturbed `repository-read` (`undisturbed-read`), and the tree of
the working tree (`working-tree-file`) holds at least one `store-file`
that is absent from or has content different from the tree of the
`head-commit` of that working tree (`commit-file`) — or the working tree
has no head commit and holds at least one store file — the program must
return one notice (in any form that identifies the fact) stating that it
read uncommitted store files. When every store file of the working tree
matches the tree of its head commit byte for byte, the program must
return no such notice.

### Test vectors

@schema store-check-vector@v1
@cites {
    conformance#conforming-program@v1,
    files#path@v1,
    data-forms#{
        hex-text@v1, test-vector-set@v1, vector-line@v1,
        group-schema@v1, vector-meaning@v1,
    },
    ontology#{tree@v1, finding-class@v1},
    findings#{finding-part@v1, finding-subject@v1, location@v1},
    text#{
        byte-sequence@v1, valid-utf-8@v1, utf-8-encoding@v1,
        code-point-order@v1,
    },
    #{
        base-comparison@v1, altered-store-file-finding@v1,
        withdrawn-store-file-finding@v1,
        unaccepted-statement-finding@v1, give-store-check-findings@v1,
    },
}

`store-check-vector` is a `group-schema` for group `store-checks` in
[`object-store.test-vectors.jsonl`](object-store.test-vectors.jsonl)
(a `test-vector-set`) and tests `give-store-check-findings`. Each line
is a `vector-line` whose meaning follows `vector-meaning`, omitting
`needs` and `result`. Each vector provides a head `tree` `H` and an
optional base `tree` `B`, with no list of persons bound.

| field | type | meaning |
|---|---|---|
| `input.base` | object (optional) | base `tree` `B`, mapping each valid `path` to its content `byte-sequence` (a JSON string representing its `utf-8-encoding` when `valid-utf-8`, or `{"bytes": <hex-text>}` otherwise); absent when `B` is a missing part under `base-comparison` |
| `input.head` | object | head `tree` `H`, in the same path-to-content map form as `input.base` |
| `values.findings[]` | array of objects | all findings of the three checked classes (`altered-store-file-finding`, `withdrawn-store-file-finding`, and `unaccepted-statement-finding` for `"void"`), sorted in `code-point-order` of `class` then `subject` |
| `values.findings[].class` | string | `finding-class`: `"altered-store-file"`, `"withdrawn-store-file"`, or `"unaccepted-statement"` |
| `values.findings[].subject` | string | `finding-subject` text |
| `values.findings[].location.path` | string (optional) | present when the finding has a `location` (`values.findings[].location` is `{"path": <valid path>}`, a location with no span); `location` is absent when the finding has no location |

Each `input`, `values`, `values.findings[]`, and
`values.findings[].location` object holds only the members listed for it
in this table, and each `{"bytes": <hex-text>}` object holds only
`bytes`. When a `conforming-program` runs any of the three checks of
`give-store-check-findings` on `(B, H)` (with `T` equal to `H` for
**Void acceptance**, and with `B` a missing part under `base-comparison`
when `input.base` is absent), it returns each finding of that check in
`values.findings` once (each with no mark and not ackable under
`finding-part`), and no other finding of that check.

@example Sample lines testing
[give-store-check-findings](sinter:#give-store-check-findings@v1) for
[altered-store-file-finding](sinter:#altered-store-file-finding@v1),
[withdrawn-store-file-finding](sinter:#withdrawn-store-file-finding@v1),
and
[unaccepted-statement-finding](sinter:#unaccepted-statement-finding@v1)
([vector-line](sinter:data-forms#vector-line@v1)):

```json
{"form":"#store-check-vector@v1","group":"store-checks","input":{"base":{".sinter/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}"},"head":{".sinter/31/31c0e468b85c1721a3cbe632fff535b2.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"void\",\"reason\":\"mistake\",\"v\":1}"}},"note":"deleting a base store file withdrawn by a counting void added in the change is allowed","values":{"findings":[]}}
{"form":"#store-check-vector@v1","group":"store-checks","input":{"base":{".sinter/31/31c0e468b85c1721a3cbe632fff535b2.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"void\",\"reason\":\"mistake\",\"v\":1}"},"head":{".sinter/31/31c0e468b85c1721a3cbe632fff535b2.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"void\",\"reason\":\"mistake\",\"v\":1}",".sinter/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}"}},"note":"re-adding a withdrawn file is reported by Withdrawn store files","values":{"findings":[{"class":"withdrawn-store-file","location":{"path":".sinter/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json"},"subject":".sinter/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json"}]}}
{"form":"#store-check-vector@v1","group":"store-checks","input":{"base":{".sinter/35/35c32fbebc90a4befce808bf093d3826.json":"{\"by\":\"Bo Chen <bo@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"},{\"kind\":\"revises\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"decline\",\"reason\":\"needs cap\",\"v\":1}"},"head":{".sinter/c3/c39f412768cfd19cf77d300fc185ad56.json":"{\"by\":\"Bo Chen <bo@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"decline:35c32fbebc90a4befce808bf093d3826\"}],\"kind\":\"void\",\"reason\":\"missing copied revises\",\"v\":1}"}},"note":"deleting a base decline named only by an unaccepted void missing copied revises edge reports both findings","values":{"findings":[{"class":"altered-store-file","subject":".sinter/35/35c32fbebc90a4befce808bf093d3826.json"},{"class":"unaccepted-statement","location":{"path":".sinter/c3/c39f412768cfd19cf77d300fc185ad56.json"},"subject":"void:c39f412768cfd19cf77d300fc185ad56"}]}}
```

## Writing and safety

@spec writing@v1

Writes and deletions in `.sinter/` create new content-addressed record
files in a working tree while preserving repository integrity and
separating human decisions from automated agent runs.

### Parameters

#### Agent markers

@schema agent-markers@v1
@cites {ontology#parameter@v1, text#text@v1}

A binding of the `parameter` `agent-markers` is a finite set of `text`s.

### Definitions

#### Agent marker

@term agent-marker@v1
@cites {
    conformance#input@v1,
    ontology#{parameter@v1, agent@v1},
    text#text@v1,
    #agent-markers@v1,
}

Under a binding of the `parameter` `agent-markers`, an **agent marker**
of a process is an environment variable of that process whose name is a
`text` of that binding, regardless of the value of that variable. When
`agent-markers` is unbound, no environment variable is an agent marker.
An execution of a program is an **agent execution** (its `input` states
that an `agent` runs the execution) when, and only when, the
environment of a process of that execution holds an agent marker.

### Writing object files

@req write-object-files@v1
@cites {
    conformance#{design@v1, conforming-program@v1, input@v1},
    files#{
        directory@v1, directory-tree@v1, file-kind@v1, path@v1,
        path-resolution@v1,
    },
    data-forms#canonical-byte-sequence@v1,
    ontology#{tree@v1, object@v1, object-kind@v1},
    text#byte-sequence@v1,
    #{object-path@v1, tree-object-store@v1},
}

In this requirement, for a canonical `object` `O` of an object kind
that `ontology#object-kind` marks as allowed in `.sinter/`, the
**two-hex-digit subdirectory** of the `object-path` of `O` is the file
named by path segment 2 (`path`) of that object path
(`path-resolution`). A **failure notice** for `O` is one output that
identifies that the program could not write `O`, in any form such as a
text, a structured output, an exit status, or an error value.

Whether the `tree-object-store` of a working `tree` is valid or
invalid, when a conforming program attempts to write such a canonical
`object` `O` to the object store of that working tree, the program must
satisfy these three conditions in the `directory-tree` of that working
tree:

1. **Writing a new file:** When neither `.sinter` nor the two-hex-digit
   subdirectory of the `object-path` of `O` is a regular file, a
   symbolic link, or a file of another kind (`file-kind`), no directory
   entry (`directory`) stands at the object path of `O`, and no other
   requirement (`design`) that binds the program forbids writing a file
   for `O`, the program must write the `canonical-byte-sequence` of `O`
   (with no member `id`) as a regular file at the object path of `O`,
   creating `.sinter` and that two-hex-digit subdirectory when absent.
   When another requirement that binds the program forbids writing a
   file for `O`, or when the system (`input`) refuses that write or does
   not complete it (for example, for a missing write permission, a
   read-only file system, a full disk, or an I/O error), the program
   must write no file for `O` and must return one failure notice for
   `O`.
2. **Existing equal file:** When `.sinter` and the two-hex-digit
   subdirectory of the `object-path` of `O` are directories and a
   regular file already stands at the object path of `O` whose content
   `byte-sequence` equals the `canonical-byte-sequence` of `O`, the
   program must leave that regular file unchanged and must return no
   failure notice for `O`.
3. **Blocking path:** When `.sinter` or the two-hex-digit subdirectory
   of the `object-path` of `O` is a regular file, a symbolic link, or a
   file of another kind, or when `.sinter` and that subdirectory are
   directories and either a regular file whose content differs from the
   `canonical-byte-sequence` of `O` or a symbolic link, a directory, or
   a file of another kind stands at the object path of `O`, the program
   must change nothing at that blocking path, must write no file for
   `O`, and must return one failure notice for `O`.

### Writing only accepted records

@req write-only-accepted-records@v1
@cites {
    rfc/3339,
    conformance#conforming-program@v1,
    text#text@v1,
    ontology#{
        tree@v1, object-kind@v1, record@v1, statement@v1,
        void-statement@v1,
    },
    #{tree-object-store@v1, accepted-record@v1, base-comparison@v1},
}

A conforming program must write a `record` in `.sinter/` only when its
canonical object meets `ontology#object-kind`.

A conforming program must write a `statement` (`"approval"`,
`"decline"`, or `"void"`) in `.sinter/` of a `tree` only when all three
of these conditions hold:

- any member `ts` that the statement carries is a `text` matching the
  `date-time` rule of `rfc/3339` with uppercase `T`, time offset `Z`,
  and no fraction of a second (such as `2026-10-31T14:05:09Z`);
- that statement is accepted (`accepted-record`) in the tree that
  results from the write (with any valid base tree under
  `base-comparison`); and
- when that statement is a `void-statement`, the valid object store
  (`tree-object-store`) of the tree in which the write takes place, or
  of any valid base tree under `base-comparison`, holds the
  withdrawable object that its `withdraws` edge names.

### Writing no core statements in agent executions

@req write-no-agent-statements@v1
@cites {
    conformance#{conforming-program@v1, safety-obligation@v1},
    ontology#statement@v1,
    #agent-marker@v1,
}

In an agent execution (`agent-marker`), a conforming program must never
write a `statement` (`"approval"`, `"decline"`, or `"void"`) file in
`.sinter/`.

### Keeping tracker data out of the store

@req keep-tracker-data-out@v1
@cites {
    conformance#{conforming-program@v1, safety-obligation@v1},
    identifiers#external-id@v1,
    changes#commit@v1,
    ontology#{external-item@v1, record@v1},
}

A conforming program must never write a `record` in `.sinter/` that
holds data read from a service that holds `external-item`s (such as the
title or the status of an issue), other than an `external-id` or the
content of a git object (`commit`).

### Limiting store writes

@req limit-store-writes@v1
@cites {
    conformance#{conforming-program@v1, safety-obligation@v1},
    files#{directory@v1, directory-tree@v1, file-kind@v1},
    ontology#tree@v1,
    text#utf-8-encoding@v1,
    #store-file@v1,
}

When a conforming program writes a file in the `directory` `.sinter/`
of the `directory-tree` of a working `tree` (a file at a store path —
forming an existing store file (`store-file`) — or a file at a local
path inside `.sinter/local/`), the program must write and alter nothing
outside that directory by that write, other than creating the directory
`.sinter` in the root of that directory tree when that root holds no
directory entry whose entry name is the `utf-8-encoding` of `.sinter`,
and must follow no symbolic link (`file-kind`) in that write.

### Keeping store files unchanged

@req keep-store-files-unchanged@v1
@cites {
    conformance#{conforming-program@v1, safety-obligation@v1},
    files#directory-tree@v1,
    ontology#tree@v1,
    #{store-file@v1, valid-object-file@v1},
}

A conforming program must never change the content of an existing store
file (`store-file`) in the `directory-tree` of a working `tree` that
already existed in `.sinter/` before the operation began, whether or
not the store file formed by its store path and its content is a
`valid-object-file`.

### Limiting store deletions

@req limit-store-deletions@v1
@cites {
    conformance#{
        conforming-program@v1, safety-obligation@v1, input@v1,
        resource-limit@v1,
    },
    files#{directory@v1, directory-tree@v1, file-kind@v1},
    changes#commit@v1,
    ontology#{tree@v1, object-withdrawal@v1},
    #{store-file@v1, valid-object-file@v1},
}

When a conforming program deletes a file in the `directory` `.sinter/`
of the `directory-tree` of a working `tree` (an existing store file
(`store-file`) or a file at a local path inside `.sinter/local/`), the
program must delete nothing outside that directory by that deletion and
must follow no symbolic link (`file-kind`) in that deletion. A
conforming program must delete an existing store file that already
existed in `.sinter/` before the operation began only when the store
file formed by its store path and its content is a `valid-object-file`
holding an object that a counting void in that tree withdraws
(`object-withdrawal`).

A conforming program must delete no existing store file that already
existed in `.sinter/` before the operation began in a run in which
content of a file, a `directory`, or a git object (`commit`) is a part
that an `input` lacks because the program could not read that content.
When a conforming program reaches a `resource-limit` in a run, the
program must delete no further existing store file that already existed
in `.sinter/` before the operation began in that run.

### Writing no file after a resource-limit stop

@req write-no-file-after-stop@v1
@cites {
    conformance#{
        conforming-program@v1, safety-obligation@v1, resource-limit@v1,
    },
    files#{directory@v1, directory-tree@v1},
    ontology#tree@v1,
}

When a conforming program reaches a `resource-limit` in a run, the
program must write no further file in the `directory` `.sinter/` of the
`directory-tree` of any working `tree` in that run, including inside
`.sinter/local/`.

### Writing no file in a run with a read error

@req write-no-file-after-read-error@v1
@cites {
    conformance#{
        conforming-program@v1, safety-obligation@v1, input@v1,
    },
    files#{directory@v1, directory-tree@v1},
    changes#commit@v1,
    ontology#tree@v1,
}

In a run in which content of a file, a `directory`, or a git object
(`commit`) is a part that an `input` lacks because a conforming program
could not read that content, the program must write no file in the
`directory` `.sinter/` of the `directory-tree` of any working `tree`,
including inside `.sinter/local/`.
