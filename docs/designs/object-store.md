<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Object store
@design object-store@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, files@r1, data-forms@r1,
    ontology@r1, findings@r1, changes@r1, gitdoc/git-config, rfc/3339,
    rfc/5234, rfc/7405,
}
The `.sinter/objects/` object store holds durable core statements and extension records as content-addressed canonical JSON files in a tree.

Each durable record lives in one content-addressed file inside the
`.sinter/objects/` directory of a tree, while files inside
`.sinter/local/` remain machine-local and every other entry under
`.sinter/` stays outside the object store. Storing each record at a path
derived from its SHA-256 hash keeps record files immutable across
commits.

What a conforming program returns while another process modifies an
input repository, tree, or directory tree is a matter of quality of
implementation; safety obligations still hold.

## Store layout and reading

@spec store@r1

The `.sinter/objects/` directory holds durable core statements and
extension records at hash-derived paths inside a tree, while
`.sinter/local/` and other sibling entries under `.sinter/` stay outside
the object store.

### Definitions

#### Object path

@term object-path@r1
@cites {
    rfc/5234, rfc/7405,
    text#{text@r1, production@r1, hex-digit@r1},
    files#path@r1,
    data-forms#hash@r1,
    ontology#{object@r1, content-hash@r1},
}

An **object path** is a `text` that matches the `production`
`object-path` and whose two characters matched by `2hex-digit` after
`.sinter/objects/` equal the first two characters matched by
`32hex-digit` after the third `/`:

```abnf
object-path = %s".sinter/objects/" 2hex-digit "/" 32hex-digit %s".json"
```

Every object path is a valid `path`. For a `hash` `h` (64 `hex-digit`
characters), the **object path** of `h` is `.sinter/objects/`, then the
first two characters of `h`, then `/`, then the first 32 characters of
`h`, then `.json`. The **object path** of an `object` is the object path
of its `content-hash`.

@example The `"approval"` [record](sinter:ontology#record@r1) object
`{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:f6259f147d032738f64394a0796087a3"}],"kind":"approval","subject":"billing#cap","ts":"2026-10-31T14:10:00Z","v":1}`
has [content ID](sinter:ontology#content-id@r1)
`approval:a0d922e6a5b4a9bbe4095e4f38888ca1` and object path
`.sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json`. By contrast,
`.sinter/objects/a0/approval:a0d922e6a5b4a9bbe4095e4f38888ca1.json` is
not an object path because an object path carries no kind prefix.

#### Store file

@term store-file@r1
@cites {
    files#{
        path@r1, directory-tree@r1, file-kind@r1, path-resolution@r1,
    },
    ontology#tree@r1,
}

A valid `path` is a **local path** (a path inside `.sinter/local/`)
when it has three or more path segments, path segment 1 is `.sinter`,
and path segment 2 is `local`. A valid `path` is a **store path** (a
path inside `.sinter/objects/`) when it has three or more path segments,
path segment 1 is `.sinter`, and path segment 2 is `objects`.

A **local file** of a `tree` is a file of that tree whose valid path is
a local path. A **store file** of a `tree` is a file of that tree whose
valid path is a store path (a file of `.sinter/objects/` of that tree
under `ontology#tree`).

In a `directory-tree`, an **existing store file** is a regular file
(`file-kind`) that the last path segment of a store path names in that
directory tree (`path-resolution`).

@example The three-segment [valid path](sinter:files#path@r1)
`.sinter/local/ev.json` is a local path, and
`.sinter/objects/notes.txt` and
`.sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json` are store
paths. By contrast, `.sinter`, `.sinter/objects`, `.sinter/local`,
`.sinter/plugins/acme/index.json`, `.sinter/OBJECTS/a.json`, and
`.sinter/objects2/a.json` are neither local paths nor store paths
because path comparison is exact and requires `.sinter/local/` or
`.sinter/objects/` as a directory prefix.

#### Store object file

@schema store-object-file@r1
@cites {
    files#path@r1,
    text#byte-sequence@r1,
    identifiers#content-id@r1,
    data-forms#{
        canonical-byte-sequence@r1, json-value@r1,
        hash@r1,
    },
    ontology#object-kind@r1,
    #{object-path@r1, store-file@r1},
}

A `store-file` (a valid `path` that is a store path, together with a
content `byte-sequence`) meets `store-object-file` (is a **store object
file**) when all four of these conditions hold:

1. Its valid path is an `object-path`.
2. Its content is the `canonical-byte-sequence` of a `json-value` object.
3. The object path of the `hash` of its content equals its valid path.
4. That `json-value` object has no member `id`, has a string member
   `kind` naming an object kind that `ontology#object-kind` marks as
   allowed in `.sinter/objects/` (one of the three core record kinds
   `"approval"`, `"decline"`, and `"void"`, or an extension record kind
   matching `namespace-name "/" bare-kind-word` of
   `identifiers#content-id` with `namespace-name` not equal to
   `sinter`), and has an integer member `v` (`json-value`) equal to `1`
   when `kind` is a core record kind or greater than or equal to `1`
   when `kind` is an extension record kind.

The **stored object** of a store object file is the unique `json-value`
object whose `canonical-byte-sequence` is the content of that store
object file.

#### Valid object file

@term valid-object-file@r1
@cites {
    ontology#{
        encoding@r1, object-kind@r1, object@r1, content-hash@r1,
        content-id@r1,
    },
    data-forms#{
        json-value@r1, decoded-json@r1, hash@r1,
    },
    #{object-path@r1, store-file@r1, store-object-file@r1},
}

Every `store-file` belongs to one of three disjoint classes:

- **Valid object file:** A `store-file` is a **valid object file** when
  it meets `store-object-file` and its stored object meets
  `ontology#object-kind` (either its row of `ontology#object-kind` for
  a core record kind, or the extension-record rule of
  `ontology#object-kind` for an extension record kind). The **canonical
  object** of a valid object file is its stored object, which is a
  canonical `object` of the kind named by its member `kind`. The
  `content-hash` of that canonical object is the `hash` of the content
  of that valid object file, and its `content-id` is its object kind
  word, `:`, and the first 32 characters of that content hash. A valid
  object file is a valid file of `.sinter/objects/` under
  `ontology#encoding`, holding its canonical object; any store file that
  is not a valid object file is not a valid file of `.sinter/objects/`.
- **Newer object file:** A `store-file` is a **newer object file** (a
  store file of a newer form) when it is not a valid object file, its
  valid path is an `object-path`, the object path of the `hash` of its
  content equals its valid path, and its content has a `decoded-json`
  value that is a `json-value` object with a member `v` whose value is
  an integer greater than `1`.
- **Broken store file:** A `store-file` is a **broken store file** when
  it is neither a valid object file nor a newer object file.

@example A [store file](sinter:#store-file@r1) holding
`{ "kind": "approval", "v": 2, "x": { "y": 1 } }` followed by a line
feed at `.sinter/objects/b6/b663d1683af4c9455df2932217a5b383.json` is a
newer object file because it is not a valid object file, its hash
matches its [object path](sinter:#object-path@r1), and its
[decoded JSON](sinter:data-forms#decoded-json@r1) value is an object
with integer `v` greater than `1`. By contrast, a canonical extension
record (a [JSON value](sinter:data-forms#json-value@r1) object) such
as `{"edges":[],"kind":"acme/review","summary":"v2 extension record","v":2}`
or `{"data":{"hex":"fffe"},"kind":"acme/blob","v":1}`
at its matching object path meets
[store-object-file](sinter:#store-object-file@r1) and the
extension-record rule of [object-kind](sinter:ontology#object-kind@r1),
so it is a valid object file. A file at its matching object path holding
`{"v":2,"x":null}` or `{"v":2.0}` has no
[decoded JSON](sinter:data-forms#decoded-json@r1) value and is a broken
store file, and `{"kind":"approval","v":1}` at its matching object path
meets [store-object-file](sinter:#store-object-file@r1) but fails its
row of [object-kind](sinter:ontology#object-kind@r1) and is a broken
store file.

#### Invalid-store-file finding

@atom invalid-store-file-finding@r1
@cites {
    gitdoc/git-config,
    conformance#input@r1,
    findings#{
        finding-part@r1, finding-subject@r1, location@r1, message@r1,
        mark@r1, related-message@r1, ackable-finding@r1,
        path-finding-subject@r1,
    },
    files#{directory@r1, directory-tree@r1, file-kind@r1, path@r1},
    changes#{
        commit@r1, commit-file@r1, working-tree@r1, git-configuration@r1,
        ignored-path@r1,
    },
    data-forms#hex-text@r1,
    ontology#{finding-class@r1, tree@r1},
    text#{
        byte-sequence@r1, valid-utf-8@r1, utf-8-encoding@r1,
        utf-8-text@r1,
    },
    #{store-file@r1, valid-object-file@r1},
}

A byte path `bp` (`byte-sequence`) is a **guarded path** when at least
one of these four conditions holds:

- `bp` equals the `utf-8-encoding` of `.sinter`;
- `bp` equals the `utf-8-encoding` of `.sinter/objects`;
- `bp` equals the `utf-8-encoding` of `.sinter/local`; or
- `bp` starts with the `utf-8-encoding` of `.sinter/objects/`.

Three disjoint conditions produce findings (`finding-part`) of the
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
   git tree object is `G`, `c` has one **git-tree-entry finding** of the
   `finding-class` `invalid-store-file` for each distinct guarded path
   `bp` of an entry `E` among the entries of `G` (`commit-file`) that
   meets either of these two conditions:
   - `bp` equals the `utf-8-encoding` of `.sinter`, `.sinter/objects`,
     or `.sinter/local`, and `E` is not a tree entry (its mode is not
     `40000` — for example, a regular-file entry, a symbolic-link entry,
     or a submodule entry); or
   - `bp` starts with the `utf-8-encoding` of `.sinter/objects/`, and
     `E` is a symbolic-link entry (mode `120000`), `E` is a submodule
     entry (mode `160000`), or the name of `E` is not `valid-utf-8`.

   Each such finding has the `tree` of `c`, finding class
   `invalid-store-file`, subject (`finding-subject`) equal to the
   `path-finding-subject` of the `utf-8-text` of `bp` when `bp` is the
   `utf-8-encoding` of a valid `path` and otherwise `bytes:` followed
   by the lowercase `hex-text` of `bp`, no `location`, no `mark`, is
   not ackable (`ackable-finding`), a `message` stating what is wrong
   (and not stating that the file has a newer form), and any
   `related-message` values that the program returns (`finding-part`).

3. **Disallowed directory entry in a working tree:** For a
   `working-tree` `W`, let the **traversed store entries** of the
   `directory-tree` rooted at the root directory of `W` be defined
   recursively without following symbolic links (`file-kind`):
   - each directory entry `E` of the root `directory` (with entry name
     `n` and file `F`) whose byte path `bp = n` equals the
     `utf-8-encoding` of `.sinter`; and
   - for each traversed store entry whose byte path `bp` equals the
     `utf-8-encoding` of `.sinter` or `.sinter/objects` or starts with
     the `utf-8-encoding` of `.sinter/objects/`, whose file `F` is a
     `directory`, and where `F` holds no directory entry whose entry
     name equals the `utf-8-encoding` of `.git`, each directory entry
     `E'` of `F` (with entry name `n'` and file `F'`), having byte path
     `bp` followed by byte `0x2F` followed by `n'`.

   `W` has one **working-tree-entry finding** of the `finding-class`
   `invalid-store-file` for each distinct guarded path `bp` of a
   traversed store entry (with entry name `n` and file `F`) that meets
   either of these two conditions (regardless of whether any pattern
   ignores that path under `ignored-path`):
   - `bp` equals the `utf-8-encoding` of `.sinter`, `.sinter/objects`,
     or `.sinter/local`, and either `F` is not a `directory`
     (`file-kind`: a regular file, a symbolic link, or a file of another
     kind such as a FIFO) or `F` is a `directory` holding a directory
     entry whose entry name equals the `utf-8-encoding` of `.git`; or
   - `bp` starts with the `utf-8-encoding` of `.sinter/objects/`, and
     at least one of these four conditions holds: `F` is a symbolic link
     (`file-kind`), `F` is a file of another kind such as a FIFO
     (`file-kind`), `F` is a `directory` holding a directory entry whose
     entry name equals the `utf-8-encoding` of `.git`, or `n` is not
     `valid-utf-8`.

   Each such finding has the `tree` of `W`, finding class
   `invalid-store-file`, subject (`finding-subject`) equal to the
   `path-finding-subject` of the `utf-8-text` of `bp` when `bp` is the
   `utf-8-encoding` of a valid `path` and otherwise `bytes:` followed
   by the lowercase `hex-text` of `bp`, no `location`, no `mark`, is
   not ackable (`ackable-finding`), a `message` stating what is wrong
   (and not stating that the file has a newer form), and any
   `related-message` values that the program returns (`finding-part`).
   When directory entries or file types needed to determine these
   findings cannot be read from the directory tree, those entries or
   file types are parts that the directory tree lacks under
   `conformance#input`. When `core.precomposeUnicode` in the
   `git-configuration` of `W` is true (under the boolean rules of
   `git-config`) and an entry name inside `.sinter/objects/` is
   `valid-utf-8` and holds a byte of `0x80` or greater, the
   working-tree-entry findings for entries at or beneath that entry are
   not specified.

#### Tree object store

@term tree-object-store@r1
@cites {
    conformance#encoding@r1,
    changes#{commit@r1, working-tree@r1},
    ontology#{tree@r1, encoding@r1, object@r1, object-kind@r1},
    #{
        store-file@r1, valid-object-file@r1,
        invalid-store-file-finding@r1,
    },
}

The **object store** of a `tree` is the set of all store files
(`store-file`) of that tree. Local files of that tree and all other
files outside `.sinter/objects/` are not members of the object store of
that tree.

Under `conformance#encoding` and `ontology#encoding`, the object store
of a checked `tree` `T` is one input in the `.sinter/objects/` encoding
for objects of the object kinds that `ontology#object-kind` marks as
allowed in `.sinter/objects/` (the three core record kinds and extension
records). The object store of `T` is **valid** when all of these
conditions hold, and **invalid** otherwise:

- every `store-file` of `T` is a `valid-object-file`;
- when the program reads `T` from a `commit` `c`, `c` has no
  git-tree-entry finding under `invalid-store-file-finding`; and
- when the program reads `T` from a `working-tree` `W`, `W` has no
  working-tree-entry finding under `invalid-store-file-finding`.

Every requirement, atom, and term that refers to a `tree` `T` whose
`tree-object-store` is valid (or invalid) evaluates validity together
with the `commit` or `working-tree` from which the program reads `T`.
When the program reads `T` from neither a `commit` nor a `working-tree`
(for example, a tree that a test vector gives as a map from valid paths
to contents), neither the commit condition nor the working-tree
condition applies, so the object store of `T` is valid when every
`store-file` of `T` is a `valid-object-file`.

When the object store of `T` is valid, the canonical `object`s that the
object store holds are the canonical objects of its store files, each
once, and no other object (an empty set when `T` has zero store files).

### Validating object paths

@req validate-object-paths@r1
@cites {
    conformance#conforming-program@r1,
    text#text@r1,
    #object-path@r1,
}

When a conforming program validates a `text` as an `object-path`, the
program must return `"valid"` when the text is an object path, and must
return `"invalid"` otherwise.

### Validating store object files

@req validate-store-object-files@r1
@cites {
    conformance#conforming-program@r1,
    files#path@r1,
    text#byte-sequence@r1,
    #{store-file@r1, store-object-file@r1},
}

When a conforming program validates a `store-file` (a store `path` and
a content `byte-sequence`) against `store-object-file`, the program
must return `"valid"` when that store file meets `store-object-file`,
and must return `"invalid"` otherwise.

### Returning store objects

@req give-store-objects@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    changes#{
        commit@r1, working-tree@r1, repository-read@r1,
        undisturbed-read@r1,
    },
    ontology#{tree@r1, object@r1, content-id@r1},
    #{store-file@r1, valid-object-file@r1, tree-object-store@r1},
}

When the `tree-object-store` of a `tree` `T` (including the tree of a
`commit` or `working-tree` read in an undisturbed `repository-read`
(`undisturbed-read`)) is valid and a conforming program returns the
canonical `object`s of that object store, the program must return the
canonical object (`valid-object-file`) of each `store-file` of `T` once,
with no extra object and no object from any file outside
`.sinter/objects/` (such as inside `.sinter/local/`). When a conforming
program returns a text as the `content-id` of a canonical object of that
object store, the program must return the `content-id` of that canonical
object.

When the `tree-object-store` of `T` is invalid, a conforming program
must return no canonical object of that object store
(`reject-invalid-inputs`).

### Returning store findings

@req give-store-findings@r1
@cites {
    conformance#{
        conforming-program@r1, report@r1, reject-invalid-inputs@r1,
    },
    changes#{
        commit@r1, commit-file@r1, working-tree@r1, repository-read@r1,
        undisturbed-read@r1,
    },
    ontology#tree@r1,
    findings#finding-part@r1,
    #{
        tree-object-store@r1, store-file@r1,
        invalid-store-file-finding@r1,
    },
}

Whether the `tree-object-store` of a `tree` is valid or invalid, when a
conforming program returns the `invalid-store-file` findings for the
`store-file`s of that tree, the program must return each store-file
finding (`invalid-store-file-finding`, `finding-part`) that the tree has
once, with no extra store-file finding of that class.

When a conforming program checks the git entries (`commit-file`) of a
`commit` `c` in an undisturbed `repository-read` (`undisturbed-read`),
the program must return each git-tree-entry finding
(`invalid-store-file-finding`, `finding-part`) that `c` has once, with
no extra git-tree-entry finding of that class.

When a conforming program checks the directory entries of a
`working-tree` `W` in an undisturbed `repository-read`
(`undisturbed-read`), the program must return each working-tree-entry
finding (`invalid-store-file-finding`, `finding-part`) that `W` has
once, with no extra working-tree-entry finding of that class.

When the `tree-object-store` of a `tree` is invalid, its
`invalid-store-file` findings (its store-file findings together with any
git-tree-entry findings when that tree is the tree of a commit, or any
working-tree-entry findings when that tree is the tree of a working
tree) are the `report` of the invalid object store under
`reject-invalid-inputs`, and the run continues after returning that
report.

### Test vectors

Test vectors for this design live in
[`object-store.test-vectors.jsonl`](object-store.test-vectors.jsonl)
as a [test-vector set](sinter:data-forms#test-vector-set@r1). Only group
`working-tree-store-entries` uses `needs`. Groups `object-paths` and
`store-object-files` omit `values`; groups `tree-stores`,
`store-entries`, `working-tree-store-entries`, `store-checks`, and
`uncommitted-store` omit `result`.

#### Object path vectors

@schema object-path-vector@r1
@cites {
    text#text@r1,
    data-forms#{vector-line@r1, group-schema@r1, vector-meaning@r1},
    #{object-path@r1, validate-object-paths@r1},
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
[validate-object-paths](sinter:#validate-object-paths@r1) on valid and
invalid [object-path](sinter:#object-path@r1) inputs
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#object-path-vector@r1","group":"object-paths","input":{"path":".sinter/objects/0d/0d000000000000000000000000000000.json"},"note":"valid object path with matching two-digit directory prefix","result":"valid"}
{"form":"#object-path-vector@r1","group":"object-paths","input":{"path":".sinter/objects/ab/0d000000000000000000000000000000.json"},"note":"directory prefix does not match first two hex digits of file name","result":"invalid"}
```

#### Store object file vectors

@schema store-object-file-vector@r1
@cites {
    files#path@r1,
    text#{byte-sequence@r1, valid-utf-8@r1, utf-8-text@r1},
    data-forms#{
        hex-text@r1, vector-line@r1, group-schema@r1, vector-meaning@r1,
    },
    #{
        store-file@r1, store-object-file@r1,
        validate-store-object-files@r1,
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
[validate-store-object-files](sinter:#validate-store-object-files@r1)
against [store-object-file](sinter:#store-object-file@r1) for a core
record, an extension record, a reserved `sinter/` namespace, and
disallowed kind `example`
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#store-object-file-vector@r1","group":"store-object-files","input":{"content":"{\"kind\":\"approval\",\"v\":1}","path":".sinter/objects/c3/c328ccadb62e6d4bd4c4eb567485ed95.json"},"note":"minimal approval store object file passes store-object-file even without by and edges","result":"valid"}
{"form":"#store-object-file-vector@r1","group":"store-object-files","input":{"content":"{\"kind\":\"acme/review\",\"v\":1}","path":".sinter/objects/3e/3e9148682406277b1d7229591ff29be5.json"},"note":"minimal extension record file passes store-object-file","result":"valid"}
{"form":"#store-object-file-vector@r1","group":"store-object-files","input":{"content":"{\"kind\":\"sinter/review\",\"v\":1}","path":".sinter/objects/7f/7f854be9902058e0cf02ed947e2538b9.json"},"note":"reserved namespace sinter is not allowed in .sinter/objects/","result":"invalid"}
{"form":"#store-object-file-vector@r1","group":"store-object-files","input":{"content":"{\"edges\":[{\"kind\":\"about\",\"to\":\"name:0f17c8dd86ac60f052972d0be8ace0c2\"}],\"index\":1,\"kind\":\"example\",\"text\":\"Sample example.\",\"v\":1}","path":".sinter/objects/ed/edd51b4cb31d14f5ac4e7b8f651311e6.json"},"note":"kind example is not allowed in .sinter/objects/","result":"invalid"}
```

#### Tree store vectors

@schema tree-store-vector@r1
@cites {
    files#path@r1,
    text#{
        byte-sequence@r1, valid-utf-8@r1, utf-8-text@r1,
        code-point-order@r1,
    },
    data-forms#{
        hex-text@r1, json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    ontology#{tree@r1, object@r1, content-id@r1, finding-class@r1},
    findings#{finding-part@r1, finding-subject@r1, location@r1},
    #{
        tree-object-store@r1, valid-object-file@r1,
        invalid-store-file-finding@r1, give-store-objects@r1,
        give-store-findings@r1,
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
| `values.objects` | object (optional) | present exactly when the `tree-object-store` is valid, mapping each canonical `object`'s `content-id` to that canonical object (`json-value` object); absent when the store is invalid (no canonical object returned) |

Each `input`, `values`, `values.findings[]`, and
`values.findings[].location` object holds only the members listed for it
in this table. Each `{"bytes": <hex-text>}` object holds only `bytes`. A
file content value uses that object only for a byte sequence that is not
`valid-utf-8`. The file map `input.files` carries no commit or
working-tree entries, so no git-tree-entry finding or working-tree-entry
finding applies under `tree-object-store`. Each finding in
`values.findings` has the `finding-part` values defined by
`invalid-store-file-finding` for its store-file class (`newer-form`
matches whether that store file is a newer object file).

@example Sample lines testing
[give-store-objects](sinter:#give-store-objects@r1) and
[give-store-findings](sinter:#give-store-findings@r1) on an `"approval"`
carrying `agent` and on a newer-form store file
([invalid-store-file-finding](sinter:#invalid-store-file-finding@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#tree-store-vector@r1","group":"tree-stores","input":{"files":{".sinter/objects/3f/3f9539594dd0b898eb4d2456d260781c.json":"{\"agent\":\"helper-bot\",\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"v\":1}"}},"note":"approval carrying agent fails valid-object-file and triggers invalid-store-file","values":{"findings":[{"class":"invalid-store-file","location":{"path":".sinter/objects/3f/3f9539594dd0b898eb4d2456d260781c.json"},"newer-form":false,"subject":".sinter/objects/3f/3f9539594dd0b898eb4d2456d260781c.json"}]}}
{"form":"#tree-store-vector@r1","group":"tree-stores","input":{"files":{".sinter/objects/b6/b663d1683af4c9455df2932217a5b383.json":"{ \"kind\": \"approval\", \"v\": 2, \"x\": { \"y\": 1 } }\n"}},"note":"widened non-canonical v:2 JSON object at matching object path counts as newer form","values":{"findings":[{"class":"invalid-store-file","location":{"path":".sinter/objects/b6/b663d1683af4c9455df2932217a5b383.json"},"newer-form":true,"subject":".sinter/objects/b6/b663d1683af4c9455df2932217a5b383.json"}]}}
```

#### Store-entry vectors

@schema store-entry-vector@r1
@cites {
    conformance#conforming-program@r1,
    changes#{
        commit@r1, commit-file@r1, repository-read@r1,
        undisturbed-read@r1,
    },
    data-forms#{
        json-value@r1, hex-text@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    findings#{finding-part@r1, finding-subject@r1},
    text#{
        byte-sequence@r1, valid-utf-8@r1, utf-8-encoding@r1,
        code-point-order@r1,
    },
    #{invalid-store-file-finding@r1, give-store-findings@r1},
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
`bytes`. When a `conforming-program` checks the git entries of that
commit in an undisturbed `repository-read` under `give-store-findings`,
it returns each finding in `values.findings` once (each with no
location, no mark, and not ackable under `finding-part`), and no other
git-tree-entry finding of that class.

@example Sample lines testing
[give-store-findings](sinter:#give-store-findings@r1) and
[invalid-store-file-finding](sinter:#invalid-store-file-finding@r1)
for a symbolic link and a non-UTF-8 entry name inside `.sinter/objects/`
encoded as [hex-text](sinter:data-forms#hex-text@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#store-entry-vector@r1","group":"store-entries","input":{"entries":[{"entries":[{"entries":[{"mode":"120000","name":"bad-link"}],"mode":"40000","name":"objects"}],"mode":"40000","name":".sinter"}]},"note":"symbolic link inside .sinter/objects/ is reported as invalid-store-file","values":{"findings":[{"class":"invalid-store-file","subject":".sinter/objects/bad-link"}]}}
{"form":"#store-entry-vector@r1","group":"store-entries","input":{"entries":[{"entries":[{"entries":[{"mode":"100644","name":{"bytes":"ff"}}],"mode":"40000","name":"objects"}],"mode":"40000","name":".sinter"}]},"note":"non-UTF-8 entry name inside .sinter/objects/ uses bytes:<hex> subject","values":{"findings":[{"class":"invalid-store-file","subject":"bytes:2e73696e7465722f6f626a656374732fff"}]}}
```

#### Working-tree store-entry vectors

@schema working-tree-store-entry-vector@r1
@cites {
    gitdoc/git-config,
    conformance#conforming-program@r1,
    files#{directory-tree@r1, directory-tree-object@r1},
    changes#{
        working-tree@r1, git-configuration@r1, git-directory@r1,
        commit@r1, repository-read@r1, undisturbed-read@r1,
    },
    data-forms#{
        json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    findings#{finding-part@r1, finding-subject@r1},
    text#{byte-sequence@r1, valid-utf-8@r1, code-point-order@r1},
    #{invalid-store-file-finding@r1, give-store-findings@r1},
}

`working-tree-store-entry-vector` is a `group-schema` for group
`working-tree-store-entries` and tests `give-store-findings`. Each line
is a `vector-line` whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.directory-tree` | `directory-tree-object` | `directory-tree` rooted at the working tree's root directory; every `.git` directory holds `entries: []` and every `.git` regular file holds `content: []` |
| `values.findings[]` | array of objects | all working-tree-entry findings (`invalid-store-file-finding`) of the working tree, sorted in `code-point-order` of `subject` |
| `values.findings[].class` | string | `"invalid-store-file"` |
| `values.findings[].subject` | string | `finding-subject` text |
| `needs` | array of strings (optional) | need names from the needs table of this group |

Each `json-value` object in `input`, `values`, and `values.findings[]`
holds only the members listed in this table. The git repository holds no
`commit`, and when the root directory holds no `.git` entry, its
`git-directory` sits outside `input.directory-tree`. Each vector
represents an undisturbed `repository-read` (`undisturbed-read`) of the
`working-tree` while a file system stores the directory tree of
`input.directory-tree` for the program's process. When a
`conforming-program` checks the directory entries of that working tree
under `give-store-findings`, it returns each finding in
`values.findings` once (each with no location, no mark, and not ackable
under `finding-part`), and no other working-tree-entry finding of that
class.

Only these two need names are valid in `needs` for group
`working-tree-store-entries`:

| need | environment condition | when a vector carries this need |
|---|---|---|
| `names-kept` | The file system keeps every entry name of `input.directory-tree` byte for byte without modification (such as Unicode normalization), and `core.precomposeUnicode` in the working tree's `git-configuration` is not true (`git-config`). | An entry name in `input.directory-tree` is `valid-utf-8` and holds a byte (`byte-sequence`) `>= 0x80`. |
| `non-utf-8-names` | The file system keeps every non-UTF-8 entry name of `input.directory-tree` byte for byte. | An entry name in `input.directory-tree` is not `valid-utf-8`. |

@example Sample lines testing
[give-store-findings](sinter:#give-store-findings@r1) and
[invalid-store-file-finding](sinter:#invalid-store-file-finding@r1)
on a symbolic link at `.sinter/local` and a FIFO special file inside
`.sinter/objects/`
([directory-tree-object](sinter:files#directory-tree-object@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#working-tree-store-entry-vector@r1","group":"working-tree-store-entries","input":{"directory-tree":{"entries":[{"file":{"entries":[{"file":{"reference":"2e2e2f2e2e","type":"symbolic link"},"name":"6c6f63616c"}],"type":"directory"},"name":"2e73696e746572"}],"type":"directory"}},"note":"symbolic link at .sinter/local in a working tree is reported as invalid-store-file","values":{"findings":[{"class":"invalid-store-file","subject":".sinter/local"}]}}
{"form":"#working-tree-store-entry-vector@r1","group":"working-tree-store-entries","input":{"directory-tree":{"entries":[{"file":{"entries":[{"file":{"entries":[{"file":{"type":"FIFO special file"},"name":"70697065"}],"type":"directory"},"name":"6f626a65637473"}],"type":"directory"},"name":"2e73696e746572"}],"type":"directory"}},"note":"FIFO special file inside .sinter/objects/ in a working tree is reported as invalid-store-file","values":{"findings":[{"class":"invalid-store-file","subject":".sinter/objects/pipe"}]}}
```

## Store checks

@spec store-checks@r1

Store checks evaluate the integrity of `.sinter/objects/` across commits
and working trees and define the findings for store alterations,
withdrawn files, unaccepted statements, and statement conflicts.

### Definitions

#### Accepted record

@term accepted-record@r1
@cites {
    conformance#{design@r1, input@r1},
    identifiers#content-id@r1,
    changes#base-comparison@r1,
    ontology#{
        statement@r1, void-statement@r1, object-withdrawal@r1,
        object-kind@r1, content-id@r1, edge@r1, topic@r1, tree@r1,
    },
    #tree-object-store@r1,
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
effect on objects in `.sinter/objects/`, replaced judgments, and latest
statements, follow `ontology#object-withdrawal`,
`ontology#void-statement`, and `ontology#topic`.

@example Suppose a valid
[object store](sinter:#tree-object-store@r1) of base tree `B` holds the
`"decline"` object `decline:35c32fbebc90a4befce808bf093d3826`, whose
[edges](sinter:ontology#edge@r1) are `judges` targeting
`req:f6259f147d032738f64394a0796087a3` and `revises` targeting
`approval:a0d922e6a5b4a9bbe4095e4f38888ca1`. In a valid head tree `T`,
a `"void"` ([void-statement](sinter:ontology#void-statement@r1))
holding `withdraws` targeting `decline:35c32fbebc90a4befce808bf093d3826`
and the copied `revises` edge targeting
`approval:a0d922e6a5b4a9bbe4095e4f38888ca1` satisfies both conditions
and is accepted in `T`. A `"void"` withdrawing that same `"decline"`
with only the `withdraws` edge omits the copied `revises` edge while
`U` holds the `"decline"`, so condition 2 fails and that `"void"` is
not accepted in `T`. When `U` does not hold the withdrawn `"decline"`,
both `"void"` objects satisfy condition 1 under
[object-kind](sinter:ontology#object-kind@r1) and are accepted in `T`.

#### Altered-store-file finding

@atom altered-store-file-finding@r1
@cites {
    findings#{
        finding-part@r1, finding-subject@r1, path-finding-subject@r1,
        message@r1, location@r1, mark@r1, related-message@r1,
        ackable-finding@r1,
    },
    files#path@r1,
    changes#base-comparison@r1,
    ontology#{finding-class@r1, tree@r1, content-id@r1, object-withdrawal@r1},
    #{store-file@r1, valid-object-file@r1, tree-object-store@r1},
}

For a base `tree` `B` and a head `tree` `H` (`base-comparison`), `H` has
one finding (`finding-part`) of the `finding-class` `altered-store-file`
for each `store-file` `F` of `B` (with valid `path` `p` and content `b`)
such that `H` does not hold a `store-file` at `p` with content `b`,
except when `H` holds no file at `p`, the `tree-object-store` of `H` is
valid, `F` is a `valid-object-file`, and a counting void
(`object-withdrawal`) in `H` names the `content-id` of the canonical
object of `F` with its `withdraws` edge.

Each finding has tree `H`, finding class `altered-store-file`, subject
(`finding-subject`) equal to the `path-finding-subject` of `p`,
`location` equal to `p` alone (with no span) in `H` when `H` holds a
file at `p` and none when `H` holds no file at `p`, no `mark`, is not
ackable (`ackable-finding`), a `message` stating what is wrong, and any
`related-message` values that the program returns (`finding-part`).

#### Withdrawn-store-file finding

@atom withdrawn-store-file-finding@r1
@cites {
    findings#{
        finding-part@r1, finding-subject@r1, path-finding-subject@r1,
        message@r1, location@r1, mark@r1, related-message@r1,
        ackable-finding@r1,
    },
    files#path@r1,
    changes#base-comparison@r1,
    ontology#{finding-class@r1, tree@r1, object-withdrawal@r1},
    #{store-file@r1, valid-object-file@r1, tree-object-store@r1},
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

@atom unaccepted-statement-finding@r1
@cites {
    findings#{
        finding-part@r1, finding-subject@r1, message@r1, location@r1,
        mark@r1, related-message@r1, ackable-finding@r1,
    },
    ontology#{
        finding-class@r1, tree@r1, statement@r1, topic@r1, content-id@r1,
    },
    #{object-path@r1, tree-object-store@r1, accepted-record@r1},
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

@atom statement-conflict-finding@r1
@cites {
    findings#{
        finding-part@r1, finding-subject@r1, message@r1, location@r1,
        mark@r1, related-message@r1, ackable-finding@r1,
    },
    ontology#{
        finding-class@r1, tree@r1, conflict@r1, content-id@r1,
        declared-item@r1, statement@r1,
    },
    #tree-object-store@r1,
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

@req give-store-check-findings@r1
@cites {
    conformance#{
        conforming-program@r1, report@r1, reject-invalid-inputs@r1,
        report-missing-parts@r1,
    },
    changes#{base-comparison@r1, default-branch-name@r1},
    ontology#{tree@r1, parameter@r1, void-statement@r1, content-id@r1},
    findings#finding-part@r1,
    #{
        tree-object-store@r1, accepted-record@r1,
        altered-store-file-finding@r1, withdrawn-store-file-finding@r1,
        unaccepted-statement-finding@r1,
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

When a check compares against a base tree `B` under `base-comparison`
and `B` is a missing part, the program must end the run, return a
`report` stating that the base tree is missing (`report-missing-parts`),
return no finding of **Altered store files**, **Withdrawn store files**,
or **Void acceptance**, return no other result of that run, and write
nothing durable. When a check compares against a base under
`base-comparison` and either the binding of the `parameter`
`default-branch-name` is invalid or a provided base commit is invalid,
the program must end the run, report the invalid input
(`reject-invalid-inputs`), return no finding of **Altered store files**,
**Withdrawn store files**, or **Void acceptance**, return no `report`
stating that the base tree is missing, return no other result of that
run, and write nothing durable. When a check of a `tree` `T` uses no
`base-comparison`, the program runs only **Void acceptance** on `T`, and
must return no finding of **Altered store files** or **Withdrawn store
files**. For any check that requires a valid `tree-object-store`, when
that object store is invalid, the program must return no finding of that
check (`reject-invalid-inputs`).

### Reporting uncommitted store changes

@req report-uncommitted-statements@r1
@cites {
    conformance#conforming-program@r1,
    changes#{
        working-tree@r1, head-commit@r1, commit-file@r1,
        working-tree-file@r1, repository-read@r1, undisturbed-read@r1,
    },
    #store-file@r1,
}

When a conforming program checks a `working-tree` of a git repository in
an undisturbed `repository-read` (`undisturbed-read`), the program must
return one notice (in any form that identifies the fact) stating that
the working tree holds uncommitted store changes whenever either of
these conditions holds:

- the working tree has a `head-commit` `h`, and the set of `store-file`s
  (valid paths and content byte sequences) of the tree of the working
  tree (`working-tree-file`) differs from the set of `store-file`s of
  the tree of `h` (`commit-file`) — that is, the working tree holds a
  store file absent from or with content different from the tree of
  `h`, or the tree of `h` holds a store file absent from the tree of
  the working tree; or
- the working tree has no head commit, and the tree of the working tree
  holds at least one store file.

When the working tree has a head commit whose tree holds the exact same
set of store files (same valid paths and matching content byte for
byte) as the tree of the working tree, or when the working tree has no
head commit and holds zero store files, the program must return no such
notice.

### Test vectors

#### Store-check vectors

@schema store-check-vector@r1
@cites {
    conformance#conforming-program@r1,
    files#path@r1,
    changes#base-comparison@r1,
    data-forms#{
        hex-text@r1, test-vector-set@r1, vector-line@r1,
        group-schema@r1, vector-meaning@r1,
    },
    ontology#{tree@r1, finding-class@r1},
    findings#{finding-part@r1, finding-subject@r1, location@r1},
    text#{
        byte-sequence@r1, valid-utf-8@r1, utf-8-encoding@r1,
        code-point-order@r1,
    },
    #{
        tree-object-store@r1, altered-store-file-finding@r1,
        withdrawn-store-file-finding@r1,
        unaccepted-statement-finding@r1, give-store-check-findings@r1,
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
| `input.base` | object (optional) | base `tree` `B`, mapping each valid `path` to its content `byte-sequence` (a JSON string representing its `utf-8-encoding` when `valid-utf-8`, or `{"bytes": <hex-text>}` otherwise); absent for a single-tree check of `H` with no base comparison |
| `input.head` | object | head `tree` `H`, in the same path-to-content map form as `input.base` |
| `values.findings[]` | array of objects | all findings of the three checked classes (`altered-store-file-finding`, `withdrawn-store-file-finding`, and `unaccepted-statement-finding` for `"void"`), sorted in `code-point-order` of `class` then `subject` |
| `values.findings[].class` | string | `finding-class`: `"altered-store-file"`, `"withdrawn-store-file"`, or `"unaccepted-statement"` |
| `values.findings[].subject` | string | `finding-subject` text |
| `values.findings[].location.path` | string (optional) | present when the finding has a `location` (`values.findings[].location` is `{"path": <valid path>}`, a location with no span); `location` is absent when the finding has no location |

Each `input`, `values`, `values.findings[]`, and
`values.findings[].location` object holds only the members listed for it
in this table, and each `{"bytes": <hex-text>}` object holds only
`bytes`. The file maps `B` and `H` carry no commit or working-tree
entries, so neither has a git-tree-entry finding or a working-tree-entry
finding under `tree-object-store`. When `input.base` is present, a
`conforming-program` running any of the three checks of
`give-store-check-findings` on `(B, H)` (with `T` equal to `H` for
**Void acceptance**) returns each finding of that check in
`values.findings` once (each with no mark and not ackable under
`finding-part`), and no other finding of that check. When `input.base`
is absent, a `conforming-program` running single-tree **Void acceptance**
on `T` equal to `H` (with no base comparison) returns each finding in
`values.findings` once, and no other finding of that check.

@example Sample lines testing
[give-store-check-findings](sinter:#give-store-check-findings@r1) for
[altered-store-file-finding](sinter:#altered-store-file-finding@r1),
[withdrawn-store-file-finding](sinter:#withdrawn-store-file-finding@r1),
and
[unaccepted-statement-finding](sinter:#unaccepted-statement-finding@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#store-check-vector@r1","group":"store-checks","input":{"base":{".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}"},"head":{".sinter/objects/31/31c0e468b85c1721a3cbe632fff535b2.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"void\",\"reason\":\"mistake\",\"v\":1}"}},"note":"deleting a base store file withdrawn by a counting void added in the change is allowed","values":{"findings":[]}}
{"form":"#store-check-vector@r1","group":"store-checks","input":{"base":{".sinter/objects/31/31c0e468b85c1721a3cbe632fff535b2.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"void\",\"reason\":\"mistake\",\"v\":1}"},"head":{".sinter/objects/31/31c0e468b85c1721a3cbe632fff535b2.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"void\",\"reason\":\"mistake\",\"v\":1}",".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}"}},"note":"re-adding a withdrawn file is reported by Withdrawn store files","values":{"findings":[{"class":"withdrawn-store-file","location":{"path":".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json"},"subject":".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json"}]}}
{"form":"#store-check-vector@r1","group":"store-checks","input":{"base":{".sinter/objects/35/35c32fbebc90a4befce808bf093d3826.json":"{\"by\":\"Bo Chen <bo@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"},{\"kind\":\"revises\",\"to\":\"approval:a0d922e6a5b4a9bbe4095e4f38888ca1\"}],\"kind\":\"decline\",\"reason\":\"needs cap\",\"v\":1}"},"head":{".sinter/objects/c3/c39f412768cfd19cf77d300fc185ad56.json":"{\"by\":\"Bo Chen <bo@example.com>\",\"edges\":[{\"kind\":\"withdraws\",\"to\":\"decline:35c32fbebc90a4befce808bf093d3826\"}],\"kind\":\"void\",\"reason\":\"missing copied revises\",\"v\":1}"}},"note":"deleting a base decline named only by an unaccepted void missing copied revises edge reports both findings","values":{"findings":[{"class":"altered-store-file","subject":".sinter/objects/35/35c32fbebc90a4befce808bf093d3826.json"},{"class":"unaccepted-statement","location":{"path":".sinter/objects/c3/c39f412768cfd19cf77d300fc185ad56.json"},"subject":"void:c39f412768cfd19cf77d300fc185ad56"}]}}
```

#### Uncommitted-store vectors

@schema uncommitted-store-vector@r1
@cites {
    conformance#conforming-program@r1,
    files#path@r1,
    changes#{
        working-tree@r1, head-commit@r1, commit-file@r1,
        working-tree-file@r1, repository-read@r1, undisturbed-read@r1,
    },
    data-forms#{
        hex-text@r1, test-vector-set@r1, vector-line@r1,
        group-schema@r1, vector-meaning@r1,
    },
    ontology#tree@r1,
    text#{byte-sequence@r1, valid-utf-8@r1, utf-8-encoding@r1},
    #{store-file@r1, report-uncommitted-statements@r1},
}

`uncommitted-store-vector` is a `group-schema` for group
`uncommitted-store` in
[`object-store.test-vectors.jsonl`](object-store.test-vectors.jsonl)
(a `test-vector-set`) and tests `report-uncommitted-statements`. Each
line is a `vector-line` whose meaning follows `vector-meaning`, omitting
`needs` and `result`.

| field | type | meaning |
|---|---|---|
| `input.head` | object (optional) | `tree` of the `head-commit` (`commit-file`), mapping each valid `path` to its content `byte-sequence` (a JSON string representing its `utf-8-encoding` when `valid-utf-8`, or `{"bytes": <hex-text>}` otherwise); absent when the `working-tree` has no head commit |
| `input.work` | object | `tree` of the `working-tree` (`working-tree-file`), in the same path-to-content map form as `input.head` |
| `values.notice` | boolean | `true` when `report-uncommitted-statements` requires the notice of uncommitted store changes (for differing `store-file` sets, or no head commit with at least one store file), `false` otherwise |

Each `input` and `values` object holds only the members listed for it in
this table, and each `{"bytes": <hex-text>}` object holds only `bytes`.
When a `conforming-program` checks that working tree in an undisturbed
`repository-read` (`undisturbed-read`) under
`report-uncommitted-statements`, the program returns the notice when
`values.notice` is `true`, and returns no such notice when
`values.notice` is `false`.

@example Sample lines testing
[report-uncommitted-statements](sinter:#report-uncommitted-statements@r1)
for a deleted committed store file and for changes outside
`.sinter/objects/` ([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#uncommitted-store-vector@r1","group":"uncommitted-store","input":{"head":{".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}"},"work":{}},"note":"deleted committed store file absent from working tree triggers the uncommitted-store notice","values":{"notice":true}}
{"form":"#uncommitted-store-vector@r1","group":"uncommitted-store","input":{"head":{".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}",".sinter/plugins/acme/index.json":"{\"v\":1}"},"work":{".sinter/local/cache.json":"{\"k\":1}",".sinter/objects/a0/a0d922e6a5b4a9bbe4095e4f38888ca1.json":"{\"by\":\"Ada Lovelace <ada@example.com>\",\"edges\":[{\"kind\":\"judges\",\"to\":\"req:f6259f147d032738f64394a0796087a3\"}],\"kind\":\"approval\",\"subject\":\"billing#cap\",\"ts\":\"2026-10-31T14:10:00Z\",\"v\":1}",".sinter/plugins/acme/index.json":"{\"v\":2}","docs/a.md":"edited"}},"note":"changes only in .sinter/local/, sibling .sinter/plugins/, and non-store files give no uncommitted-store notice","values":{"notice":false}}
```

## Writing and safety

@spec writing@r1

Writes in `.sinter/` create new content-addressed record files inside
`.sinter/objects/`, and deletions remove withdrawn ones, while
preserving repository integrity across `.sinter/` and separating human
decisions from automated agent runs.

### Parameters

#### Agent markers

@schema agent-markers@r1
@cites {ontology#parameter@r1, text#text@r1}

A binding of the `parameter` `agent-markers` is a finite set of `text`s.

### Definitions

#### Agent marker

@term agent-marker@r1
@cites {
    conformance#input@r1,
    ontology#{parameter@r1, agent@r1},
    text#text@r1,
    #agent-markers@r1,
}

Under a binding of the `parameter` `agent-markers`, an **agent marker**
of a process is an environment variable of that process whose name is a
`text` of that binding, regardless of the value of that variable. When
`agent-markers` is unbound, no environment variable is an agent marker.
An execution of a program is an **agent execution** (its `input` states
that an `agent` runs the execution) when, and only when, the
environment of a process of that execution holds an agent marker.

### Writing object files

@req write-object-files@r1
@cites {
    conformance#{design@r1, conforming-program@r1, input@r1},
    files#{
        directory@r1, directory-tree@r1, file-kind@r1, path@r1,
        path-resolution@r1,
    },
    data-forms#canonical-byte-sequence@r1,
    ontology#{tree@r1, object@r1, object-kind@r1},
    text#{byte-sequence@r1, utf-8-encoding@r1},
    #{object-path@r1, tree-object-store@r1},
}

Whether the `tree-object-store` of a working `tree` is valid or
invalid, when a conforming program attempts to write a canonical
`object` `O` (of an object kind that `ontology#object-kind` marks as
allowed in `.sinter/objects/`) to the object store of that working tree,
let `D` be the directory named by path segment 3 of the `object-path` of
`O` (`path`, `path-resolution`). The program must satisfy these three
conditions in the `directory-tree` of that working tree (where a failure
notice for `O` is one output identifying that the program could not
write `O`, in any form such as a text, a structured output, an exit
status, or an error value):

1. **Writing a new file:** When none of `.sinter`, `.sinter/objects`,
   and `D` is a regular file, a symbolic link, a file of another kind
   (`file-kind`), or a `directory` holding a directory entry whose entry
   name equals the `utf-8-encoding` of `.git`, no directory entry
   (`directory`) stands at the object path of `O`, and no other
   requirement (`design`) that binds the program forbids writing a file
   for `O`, the program must write the `canonical-byte-sequence` of `O`
   (with no member `id`) as a regular file at the object path of `O`,
   creating `.sinter`, `.sinter/objects`, and `D` when absent. When
   another requirement that binds the program forbids writing a file for
   `O`, or when the system (`input`) refuses that write or does not
   complete it (for example, for a missing write permission, a read-only
   file system, a full disk, or an I/O error), the program must write no
   file for `O` and must return one failure notice for `O`.
2. **Existing equal file:** When `.sinter`, `.sinter/objects`, and `D`
   are directories holding no directory entry whose entry name equals
   the `utf-8-encoding` of `.git`, and a regular file already stands at
   the object path of `O` whose content `byte-sequence` equals the
   `canonical-byte-sequence` of `O`, the program must leave that regular
   file unchanged and must return no failure notice for `O`.
3. **Blocking path:** When `.sinter`, `.sinter/objects`, or `D` is a
   regular file, a symbolic link, a file of another kind, or a
   `directory` holding a directory entry whose entry name equals the
   `utf-8-encoding` of `.git`, or when `.sinter`, `.sinter/objects`, and
   `D` are directories holding no `.git` entry and either a regular file
   whose content differs from the `canonical-byte-sequence` of `O` or a
   symbolic link, a directory, or a file of another kind stands at the
   object path of `O`, the program must change nothing at that blocking
   path, must write no file for `O`, and must return one failure notice
   for `O`.

### Writing only accepted records

@req write-only-accepted-records@r1
@cites {
    rfc/3339,
    conformance#conforming-program@r1,
    text#text@r1,
    changes#base-comparison@r1,
    ontology#{
        tree@r1, object-kind@r1, record@r1, statement@r1,
        void-statement@r1,
    },
    #{tree-object-store@r1, accepted-record@r1},
}

A conforming program must write a `record` in `.sinter/objects/` only
when its canonical object meets `ontology#object-kind`.

A conforming program must write a `statement` (`"approval"`,
`"decline"`, or `"void"`) in `.sinter/objects/` of a `tree` only when
all three of these conditions hold:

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

@req write-no-agent-statements@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    ontology#statement@r1,
    #agent-marker@r1,
}

In an agent execution (`agent-marker`), a conforming program must never
write a `statement` (`"approval"`, `"decline"`, or `"void"`) file in
`.sinter/objects/`.

### Keeping tracker data out of the store

@req keep-tracker-data-out@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    identifiers#external-id@r1,
    changes#commit@r1,
    ontology#{external-item@r1, record@r1},
}

A conforming program must never write a `record` in `.sinter/objects/`
that holds data read from a service that holds `external-item`s (such as
the title or the status of an issue), other than an `external-id` or the
content of a git object (`commit`).

### Limiting store writes

@req limit-store-writes@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#{directory@r1, directory-tree@r1, file-kind@r1},
    ontology#tree@r1,
    text#utf-8-encoding@r1,
    #store-file@r1,
}

When a conforming program writes a file in the `directory` `.sinter/`
of the `directory-tree` of a working `tree` (a store file in
`.sinter/objects/` (`store-file`), a local file in `.sinter/local/`, or
any other file in `.sinter/`), the program must write and alter nothing
outside that directory by that write, other than creating the directory
`.sinter` in the root of that directory tree when that root holds no
directory entry whose entry name is the `utf-8-encoding` of `.sinter`,
and must follow no symbolic link (`file-kind`) in that write.

### Keeping store files unchanged

@req keep-store-files-unchanged@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#directory-tree@r1,
    ontology#tree@r1,
    #{store-file@r1, valid-object-file@r1},
}

A conforming program must never change the content of an existing store
file (`store-file`) in the `directory-tree` of a working `tree` that
already existed in `.sinter/objects/` before the operation began,
whether or not the store file formed by its store path and its content
is a `valid-object-file`.

### Limiting store deletions

@req limit-store-deletions@r1
@cites {
    conformance#{
        conforming-program@r1, safety-obligation@r1, input@r1,
        resource-limit@r1,
    },
    files#{directory@r1, directory-tree@r1, file-kind@r1},
    changes#commit@r1,
    ontology#{tree@r1, object-withdrawal@r1},
    #{store-file@r1, valid-object-file@r1},
}

When a conforming program deletes a file in the `directory` `.sinter/`
of the `directory-tree` of a working `tree` (an existing store file
(`store-file`) in `.sinter/objects/`, a file at a local path inside
`.sinter/local/`, or any other file inside `.sinter/`), the program must
delete nothing outside that directory by that deletion and must follow
no symbolic link (`file-kind`) in that deletion. A conforming program
must delete an existing store file that already existed in
`.sinter/objects/` before the operation began only when the store file
formed by its store path and its content is a `valid-object-file`
holding an object that a counting void in that tree withdraws
(`object-withdrawal`).

A conforming program must delete no existing store file that already
existed in `.sinter/objects/` before the operation began in a run in
which content of a file, a `directory`, or a git object (`commit`) is a
part that an `input` lacks because the program could not read that
content. When a conforming program reaches a `resource-limit` in a run,
the program must delete no further existing store file that already
existed in `.sinter/objects/` before the operation began in that run.

### Writing no file after a resource-limit stop

@req write-no-file-after-stop@r1
@cites {
    conformance#{
        conforming-program@r1, safety-obligation@r1, resource-limit@r1,
    },
    files#{directory@r1, directory-tree@r1},
    ontology#tree@r1,
}

When a conforming program reaches a `resource-limit` in a run, the
program must write no further file in the `directory` `.sinter/` of the
`directory-tree` of any working `tree` in that run, including inside
`.sinter/objects/` and `.sinter/local/`.

### Writing no file in a run with a read error

@req write-no-file-after-read-error@r1
@cites {
    conformance#{
        conforming-program@r1, safety-obligation@r1, input@r1,
    },
    files#{directory@r1, directory-tree@r1},
    changes#commit@r1,
    ontology#tree@r1,
}

In a run in which content of a file, a `directory`, or a git object
(`commit`) is a part that an `input` lacks because a conforming program
could not read that content, the program must write no file in the
`directory` `.sinter/` of the `directory-tree` of any working `tree`,
including inside `.sinter/objects/` and `.sinter/local/`.
