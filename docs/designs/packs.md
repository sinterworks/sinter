<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Language packs
@design packs@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, files@r1, data-forms@r1,
    ontology@r1, rfc/5234, rfc/7405, posix/2024,
    tree-sitter/language-format, tree-sitter/abi-versions,
    tree-sitter/query-language, wasm-core/2.0, ecma/262-2025,
}
A language pack supplies the descriptor, directory layout, compiled tree-sitter grammars, and query files that a conforming program uses to validate packs and parse source files.

Each pack is a directory tree that holds the files supporting one
programming language: a TOML descriptor in `pack.toml`, license texts,
compiled WebAssembly tree-sitter grammars, and tree-sitter query files
for comments, definitions, and tests. File listings and SHA-256 pack
hashes identify a pack's content. Parsing selects a file's grammar from
the descriptor, builds a parse tree, and runs the grammar's queries to
extract comments, definitions, decorations, and tests.

## Definitions

### WebAssembly module

@term webassembly-module@r1
@cites {wasm-core/2.0, text#byte-sequence@r1}

A **WebAssembly module** is a `byte-sequence` that is a module in the
binary format of the WebAssembly Core Specification 2.0 and is valid
under that specification.

## Descriptor

@spec descriptor@r1

A pack descriptor is a UTF-8 TOML document that identifies a pack and
declares its comment sigils, foreign tag words, and grammars with
file-name globs. Reading a descriptor validates that document and
decodes its entries, and file-grammar lookup selects the grammar for a
valid path.

### Definitions

#### Grammar name

@term grammar-name@r1
@cites text#{text@r1, production@r1}

A **grammar name** is a `text` that matches the `production`
`grammar-name`:

```abnf
grammar-name  = %x61-7A *( %x61-7A / DIGIT / "_" )
```

#### Valid descriptor

@schema valid-descriptor@r1
@cites {
    data-forms#{
        toml-document@r1, root-table@r1, toml-value@r1, hash-form@r1,
    },
    files#glob@r1,
    text#{
        byte-sequence@r1, text@r1, production@r1, decimal-numeral@r1,
    },
    #grammar-name@r1,
}

These `production` rules define the text forms used inside a descriptor:

```abnf
pack-name       = %x61-7A *( %x61-7A / DIGIT )
                  *( "-" 1*( %x61-7A / DIGIT ) )
release-number  = decimal-numeral "." decimal-numeral "." decimal-numeral
spec-version    = decimal-numeral "." decimal-numeral
foreign-tag     = 1*( ALPHA / DIGIT / "-" )
```

A **valid descriptor** is a `byte-sequence` that matches `toml-document`
and whose `root-table` holds only the keys in this table, with every
required key present and every value meeting its rule:

| key | presence | TOML value rule |
|---|---|---|
| `sinter-spec` | required | TOML string matching `spec-version` |
| `name` | required | TOML string matching `pack-name` |
| `version` | required | TOML string matching `release-number` |
| `license` | required | any TOML string |
| `name-separator` | required | non-empty TOML string |
| `comments` | required | table meeting the `comments` rules |
| `grammar` | required | non-empty TOML array of tables meeting the `grammar` rules |
| `foreign-tags` | optional | TOML array of TOML strings, each matching `foreign-tag` |

The nested tables meet these rules:

- **`comments`:** holds only the optional keys `line` (TOML array of
  TOML strings), `block` (TOML array of TOML arrays, each of exactly two
  TOML strings), and `inner` (TOML array of TOML strings).
- **`grammar`:** each element is a table holding only the required keys
  `name` (TOML string matching `grammar-name`), `sha256` (TOML string
  matching `hash-form`), `license` (any TOML string), and `names` (TOML
  array of TOML strings, each a valid `glob`). No two grammar tables
  hold the same `name` text.

For a valid descriptor, its **spec version** is the text of
`sinter-spec`, its **name** is the text of `name`, its **release
number** is the text of `version`, its **license** is the text of
`license`, and its **name separator** is the text of `name-separator`.
The spec version names the oldest version of the Sinter specifications
that the pack needs. The license names the license of the descriptor and
the query files. The name separator joins names into one text.

@example A valid descriptor
([toml-document](sinter:data-forms#toml-document@r1)) with two
grammars—each with a [grammar name](sinter:#grammar-name@r1), a hash
matching the [hash form](sinter:data-forms#hash-form@r1), and
[globs](sinter:files#glob@r1):

```toml
sinter-spec = "1.0"
name = "typescript"
version = "1.0.0"
license = "Apache-2.0"
name-separator = "."
foreign-tags = ["param", "returns", "throws", "example", "see", "type"]

[comments]
line = ["//"]
block = [["/*", "*/"], ["/**", "*/"]]
inner = ["*"]

[[grammar]]
name = "typescript"
sha256 = "778025db5a8be0e70f8ccc3671e486dfeddd048c25d9e8a70c26de2e1bf6f97d"
license = "MIT"
names = ["*.ts", "*.mts", "*.cts"]

[[grammar]]
name = "tsx"
sha256 = "79e5da75ea62855a0cd67177685f0164eac87d5f630b3cbe1e0a099751ad30f8"
license = "MIT"
names = ["*.tsx"]
```

#### Comment sigil

@term comment-sigil@r1
@cites {
    data-forms#{root-table@r1, toml-value@r1},
    text#{text@r1, line@r1},
    #valid-descriptor@r1,
}

A **comment sigil** of a `valid-descriptor` is a `text` (which can be
empty) that opens a comment, closes a comment, or starts a later `line`
of a block comment. The table `comments` in the `root-table` of a valid
descriptor defines three ordered sequences of comment sigils (each
sequence is empty when its key is absent from `comments`):

- **Line sigils** (from `line`): the texts of the TOML strings in
  `line`, in array order. Each line sigil, such as `//`, opens a comment
  that ends at the end of its `line`.
- **Block pairs** (from `block`): one pair per inner TOML array in
  `block`, in array order. Each block pair holds an **opening sigil**
  (the text of the first TOML string) and a **closing sigil** (the text
  of the second TOML string), such as `/*` and `*/`.
- **Inner sigils** (from `inner`): the texts of the TOML strings in
  `inner`, in array order. Each inner sigil, such as `*`, can start a
  `line` of a block comment after its first `line`.

#### Foreign tag word

@term foreign-tag-word@r1
@cites {
    identifiers#tag-word@r1,
    data-forms#{root-table@r1, toml-value@r1},
    text#{text@r1, production@r1},
    #valid-descriptor@r1,
}

When the `root-table` of a `valid-descriptor` holds `foreign-tags`, the
**foreign tag words** of that descriptor are, for each TOML string in
`foreign-tags` in array order, the `text` `@` followed by the text of
that TOML string. Each foreign tag word matches the `production`
`tag-word` and names a tag word, such as `@param`, that the pack's
language or its tools use in comments with a meaning of their own. When
the `root-table` does not hold `foreign-tags`, the descriptor has no
foreign tag words.

#### Descriptor grammar

@term descriptor-grammar@r1
@cites {
    data-forms#{root-table@r1, toml-value@r1},
    text#text@r1,
    #valid-descriptor@r1,
}

The **grammars** of a `valid-descriptor` are one **descriptor grammar**
for each table in the TOML array `grammar` of its `root-table`, in
array order. Each descriptor grammar has four values from its table:

- **name**: the `text` of `name`;
- **hash**: the `text` of `sha256`;
- **license**: the `text` of `license`; and
- **file-name globs**: the texts of the TOML strings in `names`, in
  array order (each element is a **file-name glob** of that grammar).

#### File grammar

@term file-grammar@r1
@cites {
    files#{path@r1, glob-match@r1},
    #{valid-descriptor@r1, descriptor-grammar@r1},
}

For a `valid-descriptor` and a valid `path`, the **file grammar** of
that valid path is the first `descriptor-grammar`, in the order of the
descriptor's grammars, that has a file-name glob that the last path
segment of the valid path, as a one-segment valid `path`, matches under
`glob-match`. When no grammar of the descriptor has such a file-name
glob, that valid path has no file grammar.

@example Under [glob-match](sinter:files#glob-match@r1), file-grammar
lookup matches each file-name glob against only the last path segment of
a valid [path](sinter:files#path@r1) as a one-segment valid path:

- For `src/a.x`, the file-name glob `src/*.x` does not match the
  one-segment valid path `a.x`, whereas `**/a.x` matches `a.x` (a
  non-final `**` matches zero path segments).
- When two grammars
  ([descriptor-grammar](sinter:#descriptor-grammar@r1)) list `["*"]`
  first and `["*.x"]` second, the file grammar of `a.x` is the first
  grammar.

### Reading descriptors

@req read-descriptor@r1
@cites {
    conformance#conforming-program@r1,
    text#byte-sequence@r1,
    #{
        valid-descriptor@r1, comment-sigil@r1, foreign-tag-word@r1,
        descriptor-grammar@r1,
    },
}

When a conforming program reads a `byte-sequence` as a descriptor:

- When the `byte-sequence` is a `valid-descriptor`, the program must
  return `"valid"` and the values defined by that valid descriptor:
  - its spec version, name, release number, license, and name separator;
  - its foreign tag words (`foreign-tag-word`), in order;
  - its line sigils, block pairs, and inner sigils (`comment-sigil`),
    each in order; and
  - its grammars (`descriptor-grammar`), in order, each with its name,
    hash, license, and file-name globs in order.
- When the `byte-sequence` is not a `valid-descriptor`, the program must
  return `"invalid"` and none of those descriptor or grammar values.

### Returning file grammars

@req give-file-grammars@r1
@cites {
    conformance#conforming-program@r1,
    files#path@r1,
    #{valid-descriptor@r1, descriptor-grammar@r1, file-grammar@r1},
}

When a conforming program looks up the `file-grammar` of a valid `path`
for a `valid-descriptor`, the program must return that `file-grammar`
when the valid path has one, and must return no `descriptor-grammar`
otherwise.

### Test vectors

The file
[`packs.descriptor.test-vectors.jsonl`](packs.descriptor.test-vectors.jsonl)
holds the test vectors of `descriptor`. Neither group uses `needs`.

#### Descriptor vectors

@schema descriptor-vector@r1
@cites {
    data-forms#{
        hex-text@r1, vector-line@r1, group-schema@r1, vector-meaning@r1,
    },
    text#byte-sequence@r1,
    #{
        valid-descriptor@r1, comment-sigil@r1, foreign-tag-word@r1,
        descriptor-grammar@r1, read-descriptor@r1,
    },
}

`descriptor-vector` is a `group-schema` for group `descriptors` of
specification `descriptor` and tests `read-descriptor`. Each line is a
`vector-line` whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input` | string | input `byte-sequence`, encoded as `hex-text` (`""` for empty) |
| `result` | string | `"valid"` when `input` is a `valid-descriptor`, `"invalid"` otherwise |
| `values.spec-version` | string (optional) | spec version when `result` is `"valid"`; absent (`values` is `{}`) when `result` is `"invalid"` |
| `values.name` | string (optional) | descriptor name when `result` is `"valid"` |
| `values.release` | string (optional) | release number when `result` is `"valid"` |
| `values.license` | string (optional) | descriptor license when `result` is `"valid"` |
| `values.name-separator` | string (optional) | name separator when `result` is `"valid"` |
| `values.foreign-tag-words[]` | string (optional) | `foreign-tag-word` values in order when `result` is `"valid"` (`[]` when none) |
| `values.line-sigils[]` | string (optional) | line sigils (`comment-sigil`) in order when `result` is `"valid"` (`[]` when none) |
| `values.block-pairs[]` | 2-element array of strings (optional) | block pairs (`[opening sigil, closing sigil]`) in order when `result` is `"valid"` (`[]` when none) |
| `values.inner-sigils[]` | string (optional) | inner sigils (`comment-sigil`) in order when `result` is `"valid"` (`[]` when none) |
| `values.grammars[].name` | string (optional) | `descriptor-grammar` name, grammars in array order, when `result` is `"valid"` |
| `values.grammars[].hash` | string (optional) | `descriptor-grammar` hash when `result` is `"valid"` |
| `values.grammars[].license` | string (optional) | `descriptor-grammar` license when `result` is `"valid"` |
| `values.grammars[].globs[]` | string (optional) | `descriptor-grammar` file-name globs in order when `result` is `"valid"` |

When `result` is `"valid"`, `values` holds all ten top-level fields
(`spec-version`, `name`, `release`, `license`, `name-separator`,
`foreign-tag-words`, `line-sigils`, `block-pairs`, `inner-sigils`, and
`grammars`). When `result` is `"invalid"`, `values` is `{}` (no
descriptor or grammar value is returned).

@example Sample lines testing
[read-descriptor](sinter:#read-descriptor@r1) on a
[valid-descriptor](sinter:#valid-descriptor@r1) with two
[grammars](sinter:#descriptor-grammar@r1) and on an invalid descriptor
encoded as [hex-text](sinter:data-forms#hex-text@r1):

```json
{"form":"#descriptor-vector@r1","group":"descriptors","input":"73696e7465722d73706563203d2022312e30220a6e616d65203d202274797065736372697074220a76657273696f6e203d2022312e302e30220a6c6963656e7365203d20224170616368652d322e30220a6e616d652d736570617261746f72203d20222e220a666f726569676e2d74616773203d205b22706172616d222c202272657475726e73222c20227468726f7773222c20226578616d706c65222c2022736565222c202274797065225d0a0a5b636f6d6d656e74735d0a6c696e65203d205b222f2f225d0a626c6f636b203d205b5b222f2a222c20222a2f225d2c205b222f2a2a222c20222a2f225d5d0a696e6e6572203d205b222a225d0a0a5b5b6772616d6d61725d5d0a6e616d65203d202274797065736372697074220a736861323536203d202237373830323564623561386265306537306638636363333637316534383664666564646430343863323564396538613730633236646532653162663666393764220a6c6963656e7365203d20224d4954220a6e616d6573203d205b222a2e7473222c20222a2e6d7473222c20222a2e637473225d0a0a5b5b6772616d6d61725d5d0a6e616d65203d2022747378220a736861323536203d202237396535646137356561363238353561306364363731373736383566303136346561633837643566363330623363626531653061303939373531616433306638220a6c6963656e7365203d20224d4954220a6e616d6573203d205b222a2e747378225d0a","note":"the descriptor of a TypeScript pack with two grammars","result":"valid","values":{"block-pairs":[["/*","*/"],["/**","*/"]],"foreign-tag-words":["@param","@returns","@throws","@example","@see","@type"],"grammars":[{"globs":["*.ts","*.mts","*.cts"],"hash":"778025db5a8be0e70f8ccc3671e486dfeddd048c25d9e8a70c26de2e1bf6f97d","license":"MIT","name":"typescript"},{"globs":["*.tsx"],"hash":"79e5da75ea62855a0cd67177685f0164eac87d5f630b3cbe1e0a099751ad30f8","license":"MIT","name":"tsx"}],"inner-sigils":["*"],"license":"Apache-2.0","line-sigils":["//"],"name":"typescript","name-separator":".","release":"1.0.0","spec-version":"1.0"}}
{"form":"#descriptor-vector@r1","group":"descriptors","input":"73696e7465722d73706563203d2022312e30220a6e616d65203d202278220a76657273696f6e203d2022302e312e30220a6c6963656e7365203d20224d4954220a6e616d652d736570617261746f72203d20223a3a220a0a6772616d6d6172203d205b5d0a0a5b636f6d6d656e74735d0a0a","note":"the array grammar of the root table holds one or more tables","result":"invalid","values":{}}
```

#### File-grammar vectors

@schema file-grammar-vector@r1
@cites {
    data-forms#{
        hex-text@r1, json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    files#path@r1,
    text#{byte-sequence@r1, text@r1},
    #{
        valid-descriptor@r1, descriptor-grammar@r1, file-grammar@r1,
        give-file-grammars@r1,
    },
}

`file-grammar-vector` is a `group-schema` for group `file-grammars` of
specification `descriptor` and tests `give-file-grammars`. Each line is
a `vector-line` whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.descriptor` | string | `byte-sequence` of a `valid-descriptor`, encoded as `hex-text` |
| `input.path` | string | valid `path` (`text`) |
| `values.grammar` | string (optional) | name of the `file-grammar` (`descriptor-grammar`) of `input.path`; absent (`values` is `{}`) when `input.path` has no file grammar (no grammar returned) |

Each `input` and `values` object holds only the members listed for it in
this table.

@example Sample lines testing
[give-file-grammars](sinter:#give-file-grammars@r1) for a matched
[file-grammar](sinter:#file-grammar@r1) and an unmatched valid
[path](sinter:files#path@r1) against a
[valid-descriptor](sinter:#valid-descriptor@r1) encoded as
[hex-text](sinter:data-forms#hex-text@r1):

```json
{"form":"#file-grammar-vector@r1","group":"file-grammars","input":{"descriptor":"73696e7465722d73706563203d2022312e30220a6e616d65203d202278220a76657273696f6e203d2022302e312e30220a6c6963656e7365203d20224d4954220a6e616d652d736570617261746f72203d20223a3a220a0a5b636f6d6d656e74735d0a0a5b5b6772616d6d61725d5d0a6e616d65203d202278220a736861323536203d202230303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030220a6c6963656e7365203d20224d4954220a6e616d6573203d205b224d616b6566696c65225d0a","path":"sub/Makefile"},"values":{"grammar":"x"}}
{"form":"#file-grammar-vector@r1","group":"file-grammars","input":{"descriptor":"73696e7465722d73706563203d2022312e30220a6e616d65203d202278220a76657273696f6e203d2022302e312e30220a6c6963656e7365203d20224d4954220a6e616d652d736570617261746f72203d20222e220a5b636f6d6d656e74735d0a5b5b6772616d6d61725d5d0a6e616d65203d202278220a736861323536203d202230303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030303030220a6c6963656e7365203d20224d4954220a6e616d6573203d205b22612a61225d0a","path":"a"},"note":"the characters before and after * do not overlap","values":{}}
```

## Pack files

@spec pack-files@r1

A pack is a directory tree that holds the files that support one
programming language, such as a descriptor, grammars, queries, and
license texts. What a conforming program returns while another process
modifies a pack directory tree is a matter of quality of implementation;
the safety obligations still hold.

### Definitions

#### Pack

@term pack@r1
@cites {
    files#{
        directory-tree@r1, file-kind@r1, path@r1, path-resolution@r1,
    },
    text#text@r1,
}

A **pack** is a `directory-tree`. A **file of a pack** consists of a
valid `path` and a content. For each valid `path` whose last path
segment names a regular file (`file-kind`) in the pack's
`directory-tree` under `path-resolution`, the pack has one file with
that valid path and the content of that regular file, and no other
files. For a `text` `p`, a pack **has the file `p`** when the pack has a
file whose valid path is `p`.

#### Well-named pack

@term well-named-pack@r1
@cites {
    files#{directory@r1, directory-tree@r1, file-kind@r1, path@r1},
    text#{
        character@r1, text@r1, slice@r1, utf-8-encoding@r1,
        production@r1,
    },
    #pack@r1,
}

A **pack path** is a `text` that matches the `production` `pack-path`:

```abnf
pack-path       = pack-path-name *( "/" pack-path-name )
pack-path-name  = *"." pack-path-char *( pack-path-char / "." ) / 3*"."
pack-path-char  = %x20-2D / %x30-5B / %x5D-7E
```

The **paths of a pack** are the valid paths of the pack's files together
with the text of every `slice` `(0, k - 1)` of one of those valid paths
where 1-based character index `k` holds `/`. **ASCII case folding**
replaces each `character` of a `text` whose code point is from 65 to 90
(`A` to `Z`) with the character whose code point is 32 greater (`a` to
`z`), leaving every other character unchanged.

A `pack` is **well named** when all three of these conditions hold:

- For every directory entry of the root or of any `directory` of the
  pack's `directory-tree`, if the file of that directory entry is a
  regular file (`file-kind`) or is a `directory` that is the root of a
  `directory-tree` containing at least one regular file, that directory
  entry's entry name is the `utf-8-encoding` of a `text` that matches
  the `path-segment` production of `files#path`.
- The valid path of every file of the pack is a pack path.
- No two distinct paths of the pack produce equal texts after ASCII case
  folding.

Otherwise, the pack is **not well named**.

@example A [pack](sinter:#pack@r1) holding `queries/rust/tags.scm` and
`queries/Rust/tests.scm` is not well named: its paths include the
directory prefixes `queries/rust` and `queries/Rust`, which fold to the
same [text](sinter:text#text@r1) under ASCII case folding. Likewise, a
pack holding a [regular file](sinter:files#file-kind@r1) `A` and a
[directory](sinter:files#directory@r1) `a` containing `b` is not well
named: `A` and `a` fold to the same text. By contrast, an empty
directory or a symbolic link named `é` leads to no regular file and does
not prevent a pack from being well named.

#### Pack hash

@term pack-hash@r1
@cites {
    data-forms#hash@r1,
    files#path@r1,
    text#{
        character@r1, text@r1, code-point-order@r1, utf-8-encoding@r1,
    },
    #{pack@r1, well-named-pack@r1},
}

The **pack listing** of a well-named `pack` is the `text` formed by
concatenating, for each file of the pack in `code-point-order` of the
files' valid `path` values, the `hash` of the file's content, two spaces
(U+0020), the valid path of the file, and one line feed (U+000A).

The **pack hash** of a well-named pack is the `hash` of the
`utf-8-encoding` of its pack listing. A pack that is not well named has
no pack listing and no pack hash.

### Deciding whether packs are well named

@req decide-well-named-packs@r1
@cites {
    conformance#conforming-program@r1,
    #{pack@r1, well-named-pack@r1},
}

When a conforming program decides whether a `pack` is well named, the
program must return `"well named"` when the pack is well named, and must
return `"not well named"` otherwise.

### Returning pack files and contents

@req give-pack-files@r1
@cites {
    conformance#conforming-program@r1,
    files#path@r1,
    text#byte-sequence@r1,
    #{pack@r1, well-named-pack@r1},
}

When a conforming program returns the valid paths of the files of a
well-named `pack`, the program must return the valid `path` of every
file of the pack, with no missing or extra paths. When a conforming
program returns the content of a file of a `pack`, the program must
return the content `byte-sequence` of that file.

### Computing pack hashes

@req compute-pack-hashes@r1
@cites {
    conformance#conforming-program@r1,
    #{pack@r1, well-named-pack@r1, pack-hash@r1},
}

When a conforming program computes the pack listing of a `pack`, the
program must return the pack listing (`pack-hash`) when the pack is well
named, and must return no pack listing otherwise. When a conforming
program computes the pack hash of a `pack`, the program must return the
pack hash (`pack-hash`) when the pack is well named, and must return no
pack hash otherwise.

### Following no pack symbolic links

@req follow-no-pack-links@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#{directory-tree@r1, file-kind@r1},
    #pack@r1,
}

In any operation that reads a directory tree as a `pack`, a conforming
program must never follow a symbolic link (`file-kind`) of that
`directory-tree` or resolve any file through a symbolic link's
reference.

### Reading only pack directories and regular files

@req read-only-pack-files@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#{directory@r1, directory-tree@r1, file-kind@r1, read-byte@r1},
    #pack@r1,
}

In any operation that reads a directory tree as a `pack`, a conforming
program must read bytes (`read-byte`) from files of that
`directory-tree` only when those files are directories (`directory`) or
regular files (`file-kind`), and must never block on a file of another
kind in that directory tree to wait for another process or a device
(such as for a process to open the other end of a FIFO special file).

### Keeping packs unchanged

@req keep-packs-unchanged@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#directory-tree@r1,
    #pack@r1,
}

In any operation that reads a directory tree as a `pack`, a conforming
program must never modify any file of that `directory-tree`, apart from
automatic metadata updates that the file system makes on its own when
the program accesses that file, such as an update to the time of last
access.

### Gaining no pack privileges

@req gain-no-pack-privileges@r1
@cites {
    posix/2024,
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#directory-tree@r1,
    #pack@r1,
}

In any operation that reads a directory tree as a `pack`, a conforming
program must use only the POSIX.1-2024 permissions and appropriate
privileges that its process holds without a change by the program.

### Test vectors

The file
[`packs.pack-files.test-vectors.jsonl`](packs.pack-files.test-vectors.jsonl)
holds the test vectors of `pack-files`.

#### Well-named pack vectors

@schema well-named-pack-vector@r1
@cites {
    posix/2024,
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    files#{directory@r1, directory-tree@r1, directory-tree-object@r1},
    text#valid-utf-8@r1,
    #{pack@r1, well-named-pack@r1, decide-well-named-packs@r1},
}

`well-named-pack-vector` is a group schema (`group-schema`) for group
`well-named-packs` of specification `pack-files` and tests
`decide-well-named-packs`. Each line is a `vector-line` whose meaning
follows `vector-meaning`. The requirement binds when a file system
stores the `directory-tree` of `input` for the program's process
(`directory-tree-object`) from the start through the end of the
operation with no concurrent modification.

| field | type | meaning |
|---|---|---|
| `input` | `directory-tree-object` | stored `directory-tree` of the `pack`, with no `read`, `search`, `write`, or `owned-by-other` member on any file object |
| `result` | string | `"well named"` when the pack is a `well-named-pack`, `"not well named"` otherwise |
| `needs` | array of strings (optional) | applicable need names for this group (present when one or more apply) |

Group `well-named-packs` uses these four need names:

| need | environment condition | when a vector carries this need |
|---|---|---|
| `case-distinct-names` | The file system treats two entry names in one `directory` that differ only in ASCII letter case as distinct files. | One `directory` in `input` holds two entry names differing only in ASCII letter case. |
| `names-kept` | The file system keeps every `valid-utf-8` entry name of `input` byte for byte. | An entry name in `input` is `valid-utf-8` and holds a byte `>= 0x80`. |
| `non-portable-names` | The file system permits creating every entry name of `input`. | An entry name in `input` holds a byte `< 0x80` outside the POSIX.1-2024 portable filename character set (`A`–`Z`, `a`–`z`, `0`–`9`, `.`, `_`, `-`). |
| `non-utf-8-names` | The file system keeps every non-UTF-8 entry name of `input` byte for byte. | An entry name in `input` is not `valid-utf-8`. |

@example Sample lines testing
[decide-well-named-packs](sinter:#decide-well-named-packs@r1) and
[well-named-pack](sinter:#well-named-pack@r1) on
[directory-tree-object](sinter:files#directory-tree-object@r1) inputs:

```json
{"form":"#well-named-pack-vector@r1","group":"well-named-packs","input":{"entries":[{"file":{"content":[],"type":"regular file"},"name":"7061636b2e746f6d6c"}],"type":"directory"},"result":"well named"}
{"form":"#well-named-pack-vector@r1","group":"well-named-packs","input":{"entries":[{"file":{"content":[],"type":"regular file"},"name":"524541444d452e6d64"},{"file":{"content":[],"type":"regular file"},"name":"726561646d652e6d64"}],"type":"directory"},"needs":["case-distinct-names"],"note":"two files whose paths are the same text after ASCII case folding","result":"not well named"}
```

#### Pack hash vectors

@schema pack-hash-vector@r1
@cites {
    posix/2024,
    data-forms#{
        group-schema@r1, hash-form@r1, vector-line@r1,
        vector-meaning@r1,
    },
    files#{
        directory@r1, directory-tree@r1, directory-tree-object@r1,
        path@r1,
    },
    text#code-point-order@r1,
    #{
        pack@r1, well-named-pack@r1, pack-hash@r1, give-pack-files@r1,
        compute-pack-hashes@r1,
    },
}

`pack-hash-vector` is a group schema (`group-schema`) for group
`pack-hashes` of specification `pack-files` and tests `give-pack-files`
and `compute-pack-hashes`. Each line is a `vector-line` whose meaning
follows `vector-meaning`. The requirements bind when a file system
stores the `directory-tree` of `input` for the program's process
(`directory-tree-object`) from the start through the end of the
operation with no concurrent modification.

| field | type | meaning |
|---|---|---|
| `input` | `directory-tree-object` | stored `directory-tree` of the `pack`, with no `read`, `search`, `write`, or `owned-by-other` member on any file object |
| `values.files` | array of strings (optional) | valid `path` values of the pack's files in `code-point-order` when the pack is well named (the array order is canonical to the vector, not an output-order obligation); absent when the pack is not well named; the vector then states nothing about file paths |
| `values.hash` | string (optional) | expected `pack-hash` (matching the hash form of `hash-form`) when the pack is well named; absent (`values` is `{}`) when the pack is not well named (no pack hash returned) |
| `values.listing` | string (optional) | expected pack listing (`pack-hash`) when the pack is well named; absent (`values` is `{}`) when the pack is not well named (no pack listing returned) |
| `needs` | array of strings (optional) | applicable need names for this group (present when one or more apply) |

In `values`, either all three of `files`, `hash`, and `listing` are
present together (when the pack is well named), or `values` is `{}`
(when the pack is not well named).

Group `pack-hashes` uses these two need names:

| need | environment condition | when a vector carries this need |
|---|---|---|
| `case-distinct-names` | The file system treats two entry names in one `directory` that differ only in ASCII letter case as distinct files. | One `directory` in `input` holds two entry names differing only in ASCII letter case. |
| `non-portable-names` | The file system permits creating every entry name of `input`. | An entry name in `input` holds a byte `< 0x80` outside the POSIX.1-2024 portable filename character set (`A`–`Z`, `a`–`z`, `0`–`9`, `.`, `_`, `-`). |

@example Sample lines testing
[give-pack-files](sinter:#give-pack-files@r1) and
[compute-pack-hashes](sinter:#compute-pack-hashes@r1) with
[pack-hash](sinter:#pack-hash@r1) on
[directory-tree-object](sinter:files#directory-tree-object@r1) inputs:

```json
{"form":"#pack-hash-vector@r1","group":"pack-hashes","input":{"entries":[{"file":{"content":[{"bytes":"610a","times":1}],"type":"regular file"},"name":"7061636b2e746f6d6c"}],"type":"directory"},"note":"the pack listing is the hash of the content, two spaces, pack.toml, and a line feed","values":{"files":["pack.toml"],"hash":"beaeab094a1c0fc028e5e9c88d867c74e190c2cdbe3f6753a6a413588b45a070","listing":"87428fc522803d31065e7bce3cf03fe475096631e5e07bbd7a0fde60c4cf25c7  pack.toml\n"}}
{"form":"#pack-hash-vector@r1","group":"pack-hashes","input":{"entries":[{"file":{"content":[],"type":"regular file"},"name":"524541444d452e6d64"},{"file":{"content":[],"type":"regular file"},"name":"726561646d652e6d64"}],"type":"directory"},"needs":["case-distinct-names"],"note":"a pack that is not well named has no pack hash","values":{}}
```

## Grammars and parsing

@spec parsing@r1

A pack bundles compiled tree-sitter WebAssembly grammars and tree-sitter
query files for one programming language. Parsing a file selects its
grammar from the pack descriptor, builds a parse tree, and runs the
grammar's queries to extract comments, definitions, decorations, and
tests.

### Definitions

#### Usable grammar

@term usable-grammar@r1
@cites {
    tree-sitter/language-format, tree-sitter/abi-versions,
    wasm-core/2.0,
    text#{byte-sequence@r1, valid-utf-8@r1, text@r1},
    #{webassembly-module@r1, grammar-name@r1},
}

This definition uses the tree-sitter language format
(`tree-sitter/language-format`) at ABI versions 13 to 15
(`tree-sitter/abi-versions`). In that format, a language has an **ABI
version** (a non-negative integer), **symbols** (all entries of its
symbol table, including aliases), and **fields**. Each symbol has a
**name** (a `byte-sequence`) and is named or anonymous, visible or
hidden, and a supertype or not. Each field has a **name** (a
`byte-sequence`). At ABI version 15, each supertype also has a list of
**subtypes** (symbols).

A `byte-sequence` is a **usable grammar** with a `grammar-name` `g`
when all three of these conditions hold:

1. The byte sequence is a `webassembly-module`.
2. The module produces a language of an ABI version from 13 to 15 from
   its export `tree_sitter_<g>` (the text `tree_sitter_` followed by
   `g`), as the tree-sitter language format defines.
3. The name of every symbol of that language is `valid-utf-8`.

The **language** of that usable grammar with grammar name `g` is that
language, and its **ABI version** is the ABI version of that language.

#### Parse tree

@term parse-tree@r1
@cites {
    tree-sitter/language-format, wasm-core/2.0,
    text#{
        character@r1, text@r1, slice@r1, body@r1, byte-sequence@r1,
        utf-8-text@r1, utf-8-encoding@r1,
    },
    #{webassembly-module@r1, usable-grammar@r1, grammar-name@r1},
}

Tree-sitter parsing (`tree-sitter/language-format`) takes a language
and a `byte-sequence` and produces either a tree of nodes or no result.
Parsing runs the language's code inside the instance of the
`webassembly-module` from which that module produced that language.
Parsing produces no result when module instantiation or an invocation in
that instance fails, or when a WebAssembly trap occurs in any
WebAssembly instance running code for that parsing (such as the
grammar's instance or an instance running tree-sitter parsing code).

Each resulting tree of nodes has a **root node**. The **children** of a
node are its named and anonymous child nodes in order. Nodes of hidden
symbols are excluded from the tree, with their children standing in
their place. Each node has a **symbol**, a **start byte**, and an **end
byte** (non-negative integers). The **node type** of a node in a parse
tree is the `utf-8-text` of its symbol's name.

An **`ERROR` node** is a node whose symbol is `ERROR`. A **`MISSING`
node** is a node inserted by parsing for a token missing from the text.
A node **has an error** when that node, or any node produced by parsing
inside that node (including nodes of hidden symbols), is an `ERROR`
node or a `MISSING` node.

The **parse text** of a `text` is that text when it ends with a line
feed (`U+000A`), or that text followed by a line feed (`U+000A`)
otherwise.

For a `text` `t` and a `usable-grammar` with `grammar-name` `g`, let
`b` be the start boundary of the `body` of `t`, and let `l` be the last
boundary of `t`. The tree of nodes produced by parsing the
`utf-8-encoding` of the parse text of `t` with the language of that
usable grammar (with nodes of hidden symbols excluded and their
children standing in their place) is the **parse tree** of `t` with
that usable grammar when all four of these conditions hold:

1. For every node, its start byte equals the number of bytes in the
   `utf-8-encoding` of the text of the `slice` `(0, s)` of the parse
   text for some boundary `s` of the parse text, and its end byte
   equals the number of bytes in the `utf-8-encoding` of the text of
   the `slice` `(0, e)` of the parse text for some boundary `e` of the
   parse text.
2. For every node, its start byte is less than or equal to its end
   byte.
3. For every node and each child of that node, the child's slice in `t`
   starts at or after the start boundary of the parent node's slice in
   `t`, and ends at or before the end boundary of the parent node's
   slice in `t`.
4. For every node and any two children of that node where the first
   precedes the second in child order, the first child's slice in `t`
   ends at or before the start boundary of the second child's slice in
   `t`.

For any node satisfying conditions 1 and 2, the **slice of that node in
`t`** is the `slice` `(max(b, min(s, l)), max(b, min(e, l)))` of `t`,
where `s` and `e` are the boundaries of the parse text identified by
condition 1 for that node's start byte and end byte. When parsing
produces no result or produces a tree of nodes that breaks any of these
four conditions, `t` has **no parse tree** with that usable grammar.

#### Parse-tree order

@term parse-tree-order@r1
@cites #parse-tree@r1

The **nodes** of a `parse-tree` are its root node and recursively every
child of every node of that parse tree. The **descendants** of a node
are its children and recursively the descendants of its children.

In **parse-tree order**:

- Each node comes before every one of its descendants.
- For any two children of one node where the first precedes the second
  in child order, the first child and each of its descendants come
  before the second child and each of the second child's descendants.

#### Node slice

@term node-slice@r1
@cites {text#{text@r1, slice@r1}, #parse-tree@r1}

The **node slice** of a node in a `parse-tree` of a `text` is the
`slice` of that node in that text defined by `parse-tree`.

#### Query language

@term query-language@r1
@cites {tree-sitter/query-language, text#text@r1, #parse-tree@r1}

The **query language** is the query language defined by
`tree-sitter/query-language`. A **query** for a language is a `text`
that is a valid query for that language under
`tree-sitter/query-language`. A query is a sequence of zero or more
**patterns**. A pattern captures nodes under **capture names**, each
written `@` followed by the capture name.

Each capture name has one of five **quantifiers** in a pattern, each
standing for a set of non-negative integers: `zero` (`{0}`), `zero or
one` (`{0, 1}`), `zero or more` (every non-negative integer), `one`
(`{1}`), and `one or more` (every integer `>= 1`). The **quantifier**
of a capture name in a pattern is the quantifier whose set is the
smallest set containing every count of nodes that the pattern can
capture under that capture name across all choices of alternatives in
alternations and all repetition counts allowed by `?`, `*`, and `+`. A
capture name written after a quantified element—before or after its
`?`, `*`, or `+`—captures the node of each repetition of that element.

The **matches** of a query over a `parse-tree` are the parts of that
parse tree where a pattern of the query matches under
`tree-sitter/query-language`, each carrying its pattern and the nodes
captured under each capture name.

#### Text predicate

@term text-predicate@r1
@cites {
    ecma/262-2025,
    data-forms#{index@r1, key-order@r1},
    text#{text@r1, slice@r1},
    #{query-language@r1, parse-tree-order@r1, node-slice@r1},
}

The **text predicates** are ten predicates of the `query-language`. The
**text of a node** is the text of its `node-slice`.

| predicates | arguments | pair condition |
|---|---|---|
| `#eq?`, `#any-eq?` | capture, then capture or string | the node's text equals the string or partner node's text |
| `#not-eq?`, `#any-not-eq?` | capture, then capture or string | the node's text does not equal the string or partner node's text |
| `#match?`, `#any-match?` | capture, then string (valid ECMA-262 2025 RegExp pattern with flag `u`) | an ECMA-262 2025 RegExp for the pattern with flag `u` and no other flag matches the node's text |
| `#not-match?`, `#any-not-match?` | capture, then string (valid ECMA-262 2025 RegExp pattern with flag `u`) | that RegExp finds no match in the node's text |
| `#any-of?` | capture, then one or more strings | the node's text equals at least one of the argument strings |
| `#not-any-of?` | capture, then one or more strings | the node's text equals none of the argument strings |

In a match, pairing works as follows:

- When the second argument is a string (or strings, for `#any-of?` and
  `#not-any-of?`), each node captured under the first capture pairs
  with that string or those strings.
- When the second argument is a capture, the nodes captured under the
  first capture and the nodes captured under the second capture are
  each ordered in `parse-tree-order`, and each node pairs with the node
  at the same 1-based `index` in the other sequence. Any node with no
  partner at its index is not compared.

For `#match?`, `#not-match?`, `#any-match?`, and `#any-not-match?`, the
RegExp searches the node's entire text—represented as an ECMA-262 2025
String holding the UTF-16 code-unit sequence (`key-order`) of that
text—starting at index 0, as `RegExp.prototype.test` of ECMA-262 2025
defines. Character classes in the pattern (such as `\w`) match as
ECMA-262 2025 defines.

In a match:

- `#eq?`, `#not-eq?`, `#match?`, `#not-match?`, `#any-of?`, and
  `#not-any-of?` hold when the pair condition holds for every pair (and
  therefore hold when there are zero pairs).
- `#any-eq?`, `#any-not-eq?`, `#any-match?`, and `#any-not-match?` hold
  when the pair condition holds for at least one pair.

#### Query file

@term query-file@r1
@cites {
    text#{
        byte-sequence@r1, valid-utf-8@r1, utf-8-text@r1, text@r1,
        production@r1,
    },
    #{
        grammar-name@r1, usable-grammar@r1, query-language@r1,
        text-predicate@r1,
    },
}

A **query file** has one of three kinds, each with its **role names**
and **other capture names**:

| kind | role names | other capture names |
|---|---|---|
| `comment` | `comment`, `untagged` | none |
| `definition` | `definition`, `decoration` | `name`, `body` |
| `test` | `case`, `suite` | `name`, `placeholder`, and any `text` matching `label-capture` |

```abnf
label-capture  = %s"label." label-word
label-word     = %x61-7A *( %x61-7A / DIGIT / "-" )
```

A `byte-sequence` is a **valid query file** of a kind for a
`usable-grammar` with `grammar-name` `g` when all five of these
conditions hold:

1. The byte sequence is `valid-utf-8`.
2. Its `utf-8-text` is a query of the `query-language` for the language
   of that usable grammar.
3. Every predicate and every directive in every pattern of the query is
   a `text-predicate` with valid arguments for its name.
4. Every capture name in the query that does not start with `_` is a
   role name or another capture name of that kind.
5. In every pattern of the query, the capture-name quantifiers
   (treating any capture name absent from the pattern as having
   quantifier `zero`) satisfy the rule for that kind:
   - `comment`: one of `comment` and `untagged` has quantifier `one`,
     and the other has quantifier `zero`.
   - `definition`: either `definition` has quantifier `one`,
     `decoration` has quantifier `zero`, and `name` and `body` each
     have quantifier `zero`, `zero or one`, or `one`; or `decoration`
     has quantifier `one`, and `definition`, `name`, and `body` each
     have quantifier `zero`.
   - `test`: one of `case` and `suite` has quantifier `one`, and the
     other has quantifier `zero`.

@example Two valid query files of the
[query-language](sinter:#query-language@r1); the OCaml file uses the
[text-predicate](sinter:#text-predicate@r1) `#match?`. This `comment`
query file for OCaml marks doc comments `(** *)` as `untagged` and
plain comments as `comment`:

```scheme
((comment) @untagged (#match? @untagged "^\\(\\*\\*[^*]"))
(comment) @comment
```

This `definition` query file for Rust captures function definitions
with `name` and `body` and attributes as `decoration`:

```scheme
(function_item name: (identifier) @name body: (block) @body) @definition
(attribute_item) @decoration
```

#### Valid pack

@schema valid-pack@r1
@cites {
    files#{directory@r1, directory-tree@r1, file-kind@r1, path@r1},
    data-forms#hash@r1,
    text#text@r1,
    #{
        pack@r1, well-named-pack@r1, valid-descriptor@r1,
        grammar-name@r1, descriptor-grammar@r1, usable-grammar@r1,
        query-file@r1,
    },
}

In this schema, for a `text` `g`, `grammars/<g>.wasm`,
`queries/<g>/tags.scm`, `queries/<g>/definitions.scm`, and
`queries/<g>/tests.scm` denote the paths formed by substituting `g` for
`<g>`.

A `pack` is a **valid pack** when all five of these conditions hold:

1. Every file in the pack's `directory-tree` other than the root is a
   `directory` or a regular file (`file-kind`).
2. The pack is a `well-named-pack`.
3. The pack has the file `pack.toml`, and its content is a
   `valid-descriptor`.
4. For every grammar (`descriptor-grammar`) of that valid descriptor,
   with `grammar-name` `g`:
   - The pack has `grammars/<g>.wasm`, the `hash` of its content equals
     that grammar's hash, and its content is a `usable-grammar` with
     grammar name `g`.
   - The pack has `queries/<g>/tags.scm`, and its content is a valid
     `query-file` of kind `comment` for that usable grammar.
   - When the pack has `queries/<g>/definitions.scm`, its content is a
     valid `query-file` of kind `definition` for that usable grammar.
   - When the pack has `queries/<g>/tests.scm`, its content is a valid
     `query-file` of kind `test` for that usable grammar.
5. The pack has at least one file whose valid `path` starts with
   `licenses/`.

For a valid pack:

- Its **descriptor** is the `valid-descriptor` in `pack.toml`.
- For each grammar of its descriptor with name `g`: its **usable
  grammar** is `grammars/<g>.wasm` as a `usable-grammar` with grammar
  name `g`; its **language** is the language of that usable grammar;
  its **query file of kind `comment`** is the content of
  `queries/<g>/tags.scm`; its **query file of kind `definition`** is
  the content of `queries/<g>/definitions.scm` when present (otherwise
  that grammar has no query file of kind `definition`); and its **query
  file of kind `test`** is the content of `queries/<g>/tests.scm` when
  present (otherwise that grammar has no query file of kind `test`).

#### Joined match

@term joined-match@r1
@cites {
    text#text@r1,
    #{
        usable-grammar@r1, grammar-name@r1, query-language@r1,
        query-file@r1, text-predicate@r1, parse-tree@r1,
        parse-tree-order@r1,
    },
}

For a valid `query-file` of a kind for a `usable-grammar` with
`grammar-name` `g`, and a `text` that has a `parse-tree` with that
usable grammar whose root node has no error, the **query matches** are
the matches of the query (ignoring predicates under `query-language`)
over that parse tree in which every `text-predicate` of the match's
pattern holds. Each query match comes from one pattern of the query;
pattern `A` **comes before** pattern `B` when `A` precedes `B` in the
query file. The **captures** of a query match are its captures whose
capture names do not start with `_`, each pairing a capture name with a
node of the parse tree.

Every query match of a valid query file has exactly one capture whose
capture name is a role name of that query file's kind. That capture
name is the **role name** of the query match, and that captured node is
the **role node** of the query match.

All query matches of one query file over one text that share the same
pattern, the same role name, and the same role node form one **joined
match** with that pattern, role name, and role node. For each capture
name, the joined match holds every node captured under that capture
name by its constituent query matches, each node once, in
`parse-tree-order`.

The **kept matches** of a query file over a text are the joined matches
of that query file over that text whose pattern comes before the
pattern of every other joined match of that query file over that text
with the same role name and the same role node.

#### Comment node

@term comment-node@r1
@cites {
    text#text@r1,
    #{
        usable-grammar@r1, query-file@r1, valid-pack@r1,
        descriptor-grammar@r1, parse-tree@r1, parse-tree-order@r1,
        joined-match@r1,
    },
}

For a `valid-pack`, a `descriptor-grammar` of its descriptor, and a
`text` that has a `parse-tree` with that grammar's `usable-grammar`
whose root node has no error, the **comment nodes** of the text are the
role nodes of the kept matches (`joined-match`) of that grammar's
`query-file` of kind `comment` over the text, each node once, in
`parse-tree-order`.

A comment node is **tagged** when it is the role node of a kept match
with role name `comment` and of no kept match with role name
`untagged`. A comment node that is not tagged remains a comment node.

#### Definition node

@term definition-node@r1
@cites {
    text#text@r1,
    #{
        usable-grammar@r1, query-file@r1, valid-pack@r1,
        descriptor-grammar@r1, parse-tree@r1, parse-tree-order@r1,
        joined-match@r1,
    },
}

For a `valid-pack`, a `descriptor-grammar` of its descriptor, and a
`text` that has a `parse-tree` with that grammar's `usable-grammar`
whose root node has no error:

- When that grammar has no `query-file` of kind `definition`, the text
  has no definition nodes.
- When that grammar has a `query-file` of kind `definition`, the
  **definition nodes** of the text are the role nodes of the kept
  matches (`joined-match`) with role name `definition` of that query
  file over the text, in `parse-tree-order`.
- The **name nodes** of a definition node are the nodes captured under
  `name` by its kept match with role name `definition`, in
  `parse-tree-order`.
- The **body nodes** of a definition node are the nodes captured under
  `body` by that kept match, in `parse-tree-order`, or the single-node
  sequence holding the definition node itself when that kept match
  captures no node under `body`.

#### Decoration node

@term decoration-node@r1
@cites {
    text#text@r1,
    #{
        usable-grammar@r1, query-file@r1, valid-pack@r1,
        descriptor-grammar@r1, parse-tree@r1, parse-tree-order@r1,
        joined-match@r1,
    },
}

For a `valid-pack`, a `descriptor-grammar` of its descriptor, and a
`text` that has a `parse-tree` with that grammar's `usable-grammar`
whose root node has no error, the **decoration nodes** of the text are
the role nodes of the kept matches (`joined-match`) with role name
`decoration` of that grammar's `query-file` of kind `definition` over
the text, in `parse-tree-order`. When that grammar has no `query-file`
of kind `definition`, the text has no decoration nodes.

#### Enclosed node

@term enclosed-node@r1
@cites {
    text#slice@r1,
    #{parse-tree@r1, parse-tree-order@r1, node-slice@r1},
}

In a `parse-tree` of a text, a node `A` **encloses** a distinct node
`B` (and `B` is an **enclosed node** of `A`) when all three of these
conditions hold:

1. The `node-slice` of `A` starts at or before the start boundary of
   the `node-slice` of `B`.
2. The `node-slice` of `A` ends at or after the end boundary of the
   `node-slice` of `B`.
3. `B` does not precede `A` in `parse-tree-order`.

#### Test node

@term test-node@r1
@cites {
    ontology#test@r1,
    files#path@r1,
    text#text@r1,
    #{
        usable-grammar@r1, query-file@r1, valid-pack@r1,
        descriptor-grammar@r1, parse-tree@r1, parse-tree-order@r1,
        joined-match@r1, enclosed-node@r1,
    },
}

For a `valid-pack`, a `descriptor-grammar` of its descriptor, and a
`text` (taken as the text of a file at a valid `path`) that has a
`parse-tree` with that grammar's `usable-grammar` whose root node has
no error:

- When that grammar has no `query-file` of kind `test`, the text has no
  test nodes.
- When that grammar has a `query-file` of kind `test`, the **test
  nodes** of the text are the role nodes of the kept matches
  (`joined-match`) of that query file over the text, each node once, in
  `parse-tree-order`. Under that query file, each test node represents
  the code of one `test` of the file at that valid path (its **test**):
  one unit for a test case, or a group of units under one name for a
  test suite.
- The **kept matches of a test node** are the kept matches whose role
  node is that test node.
- A test node is a **test suite** when either one of its kept matches
  has role name `suite`, or that test node encloses (`enclosed-node`) a
  test node that has a kept match with role name `case`. Every other
  test node is a **test case**.
- The **test suites that enclose** a test node are the test nodes that
  are test suites and enclose that test node, in `parse-tree-order`.

#### Test name

@term test-name@r1
@cites {
    ontology#test@r1,
    text#{text@r1, slice@r1},
    data-forms#index@r1,
    #{
        joined-match@r1, parse-tree@r1, parse-tree-order@r1,
        node-slice@r1, enclosed-node@r1, test-node@r1,
    },
}

A **piece** is either a **text piece** or a **placeholder**, and holds
a `text`. A text piece stands for its text literally as written in the
file, with no quote removal or escape decoding. A placeholder stands
for text that a test runner inserts into the name of a `test` at run
time (which can be any text, including the empty text).

The **own name** of a `test-node` is a sequence of pieces containing
one piece for each node captured under `name` or `placeholder` by any
of that test node's kept matches (`joined-match`), each node once, in
`parse-tree-order`. A node captured under `placeholder` by any of those
kept matches produces a placeholder; every other such node produces a
text piece. Each piece's text is the text of its node's `node-slice`.

The **name path** of a test node is the sequence of the own names of
the test suites that enclose (`enclosed-node`) that test node, in
`parse-tree-order`, followed by the own name of that test node. Under
the test query file, the name path is the name of the test node's
`test` as written in code.

Two name paths are **equal** when they have the same number of own
names, each pair of own names at the same `index` has the same number
of pieces, and each pair of pieces at the same `index` within those own
names has the same kind (both text pieces or both placeholders) and
equal `text`.

@example With this `test` [query-file](sinter:#query-file@r1) for
vitest in TypeScript (using
[text-predicate](sinter:#text-predicate@r1) `#any-of?` and `#eq?`):

```scheme
(call_expression
  function: [(identifier) @_fn
             (member_expression object: (identifier) @_fn)]
  arguments: (arguments .
    (string [(string_fragment) @name (escape_sequence) @placeholder]*))
  (#any-of? @_fn "it" "test")) @case

(call_expression
  function: [(identifier) @_fn
             (member_expression object: (identifier) @_fn)]
  arguments: (arguments .
    (template_string [(string_fragment) @name
                      (escape_sequence) @placeholder
                      (template_substitution) @placeholder]*))
  (#any-of? @_fn "it" "test")) @case

(call_expression
  function: [(identifier) @_fn
             (member_expression object: (identifier) @_fn)]
  arguments: (arguments .
    (string [(string_fragment) @name (escape_sequence) @placeholder]*))
  (#eq? @_fn "describe")) @suite
```

For the source text ``describe("math", () => { it(`adds ${n}`, () =>
{}) })``, the outer call is a test suite
([test-node](sinter:#test-node@r1)) whose own name is the single text
piece `math` (from its [node-slice](sinter:#node-slice@r1)). The inner
call is a test case enclosed ([enclosed-node](sinter:#enclosed-node@r1))
by that suite, and its own name consists of the text piece `adds `
followed by the placeholder `${n}`. The test case's name path consists
of the suite's own name followed by the test case's own name.

#### Test label

@term test-label@r1
@cites {
    text#{text@r1, production@r1},
    #{query-file@r1, joined-match@r1, test-node@r1},
}

The **test labels** of a `test-node` are the set of `text` values `w`
matching the `production` `label-word` (`query-file`) such that at
least one kept match (`joined-match`) of that test node captures a node
under the capture name `label.` followed by `w`.

#### Parse result

@atom parse-result@r1
@cites {
    files#path@r1,
    text#text@r1,
    #{
        grammar-name@r1, valid-pack@r1, descriptor-grammar@r1,
        file-grammar@r1, usable-grammar@r1, parse-tree@r1,
    },
}

A `text` has a **parse failure** with a `usable-grammar` when the text
has no `parse-tree` with that usable grammar, or when the root node of
its `parse-tree` with that usable grammar has an error.

For a `text` (taken as the text of a file at a valid `path` `p`) and a
`valid-pack`, let `g` be the `file-grammar` of `p` for the pack's
descriptor when `p` has one. The **parse result** of that text at `p`
with that valid pack is one of three outcomes:

1. `"no grammar"` when `p` has no `file-grammar` for the pack's
   descriptor;
2. `"parse failure"` when `p` has a `file-grammar` `g` and the text has
   a parse failure with the `usable-grammar` of `g` (with `g`'s
   `grammar-name`);
3. `"parsed"` otherwise.

#### File parse

@term file-parse@r1
@cites {
    files#path@r1,
    text#text@r1,
    #{
        valid-pack@r1, descriptor-grammar@r1, file-grammar@r1,
        parse-tree@r1, node-slice@r1, comment-node@r1,
        definition-node@r1, decoration-node@r1, test-node@r1,
        test-name@r1, test-label@r1, parse-result@r1,
    },
}

The **file parse** of a `text` (taken as the text of a file at a valid
`path` `p`) with a `valid-pack` has the `parse-result` of that text at
`p` with that valid pack.

When that `parse-result` is `"parsed"` (with `file-grammar` `g` of `p`
for the pack's descriptor), the file parse contains these extracted
nodes of the text for `g`, each with its `node-slice` and its node type
(`parse-tree`):

- the comment nodes (`comment-node`), each with whether it is tagged;
- the definition nodes (`definition-node`), each with its name nodes
  and its body nodes, and each name node and body node with its
  `node-slice` and its node type;
- the decoration nodes (`decoration-node`);
- the test nodes (`test-node`), each with whether it is a test case or
  a test suite, its name path (`test-name`), and its test labels
  (`test-label`).

When the `parse-result` is `"no grammar"` or `"parse failure"`, the
file parse contains no nodes.

### Validating packs

@req validate-packs@r1
@cites {
    wasm-core/2.0,
    conformance#conforming-program@r1,
    #{
        pack@r1, valid-pack@r1, descriptor-grammar@r1,
        webassembly-module@r1, usable-grammar@r1, query-language@r1,
        query-file@r1, parse-tree@r1,
    },
}

When a conforming program validates a `pack`, the program must return
`"invalid"` when the pack is not a `valid-pack`, and must return
`"valid"` when the pack is a `valid-pack`, except that the program may
return `"invalid"` for a `valid-pack` in either of these two cases:

- The `usable-grammar` of a `descriptor-grammar` of the pack's
  descriptor is a `webassembly-module` declaring a WebAssembly import
  (`wasm-core/2.0`) that the program does not provide.
- A `query-file` of a `descriptor-grammar` of the pack's descriptor
  holds a pattern that, ignoring its predicates (`query-language`),
  matches no part of any `parse-tree` that the language of that grammar
  can produce.

### Parsing files

@req parse-files@r1
@cites {
    conformance#conforming-program@r1,
    files#path@r1,
    text#text@r1,
    #{
        pack@r1, valid-pack@r1, parse-tree@r1, node-slice@r1,
        comment-node@r1, definition-node@r1, decoration-node@r1,
        test-node@r1, test-name@r1, test-label@r1, parse-result@r1,
        file-parse@r1,
    },
}

When a conforming program parses a `text` as the text of a file at a
valid `path` with a `pack`:

- If the pack is not a `valid-pack`, the program must return no
  `parse-result` and no nodes.
- If the pack is a `valid-pack`, the program must return the
  `parse-result` of the `file-parse` (`"no grammar"`, `"parse failure"`,
  or `"parsed"`).
- When the `parse-result` is `"parsed"` and the program returns the
  comment nodes, definition nodes, decoration nodes, or test nodes of
  the `file-parse`, the program must return each node of that kind once,
  with no missing or extra nodes. For any node attribute that the
  program returns—its `node-slice`, its node type (`parse-tree`),
  whether a `comment-node` is tagged, the name nodes and body nodes of
  a `definition-node` (each with its `node-slice` and node type),
  whether a `test-node` is a test case or a test suite, its name path
  (`test-name`), or its test labels (`test-label`)—the program must
  return the exact value defined by the `file-parse`.
- When the `parse-result` is `"no grammar"` or `"parse failure"`, the
  program must return no comment node, definition node, decoration
  node, or test node.

### Isolating grammars

@req isolate-grammars@r1
@cites {
    wasm-core/2.0,
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#read-byte@r1,
    text#byte-sequence@r1,
    #{webassembly-module@r1, usable-grammar@r1, parse-tree@r1},
}

A conforming program must run the code of every `byte-sequence` used as
a grammar (`usable-grammar`) only inside an instance of its
`webassembly-module` (`wasm-core/2.0`). A conforming program must
prevent that code and its language from reading bytes from a file
(`read-byte`), writing to a file or process output, using a network,
reading a clock, or starting a process. A conforming program must also
prevent that code and any import function provided to that instance from
reading or modifying any memory byte, table element, or global value of
any other WebAssembly instance, other than an instance that runs code
for the same parsing (`parse-tree`) as that code.

### Ending parses

@req end-parses@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    text#{byte-sequence@r1, text@r1},
    #{pack@r1, valid-pack@r1, usable-grammar@r1, file-parse@r1},
}

A conforming program must end every validation of a `pack` against
`valid-pack`, every `file-parse` of a `text` with a `pack`, and every
execution of the code of a `byte-sequence` used as a grammar
(`usable-grammar`).

### Test vectors

@schema invalid-pack-vector@r1
@cites {
    files#{directory@r1, directory-tree@r1, directory-tree-object@r1},
    data-forms#{
        vector-line@r1, test-vector-set@r1, group-schema@r1,
        vector-meaning@r1,
    },
    #{pack@r1, valid-pack@r1, validate-packs@r1},
}

`invalid-pack-vector` is a `group-schema` for group `invalid-packs` of
specification `parsing` and tests `validate-packs`. The file
[`packs.parsing.test-vectors.jsonl`](packs.parsing.test-vectors.jsonl)
holds this group as a `test-vector-set` of `vector-line` entries whose
meaning follows `vector-meaning`.

No file object in `input` has `read`, `search`, `write`, or
`owned-by-other`. The requirement `validate-packs` obliges `result`
under both of these conditions:

- A file system stores the `directory-tree` of `input` for the program's
  process (`directory-tree-object`) from the start through the end of
  the validation.
- No other process modifies the directory tree during the validation.

| field | type | meaning |
|---|---|---|
| `input` | `directory-tree-object` | stored `directory-tree` of the input `pack`, omitting permission and ownership fields |
| `result` | string | `"valid"` or `"invalid"`, answering whether `input` is a `valid-pack` under `validate-packs` |
| `needs` | array of strings (optional) | need names from the needs table for this group |

Only this need name is valid in `needs` for group `invalid-packs`:

| need | environment condition | when a vector carries this need |
|---|---|---|
| `case-distinct-names` | The file system treats two entry names in one `directory` that differ only in ASCII letter case as distinct files. | One `directory` in `input` holds two entry names differing only in ASCII letter case. |

@example Sample lines testing
[validate-packs](sinter:#validate-packs@r1) against
[valid-pack](sinter:#valid-pack@r1) and
[well-named-pack](sinter:#well-named-pack@r1), with `input` encoded as
a [directory-tree-object](sinter:files#directory-tree-object@r1):

```json
{"form":"#invalid-pack-vector@r1","group":"invalid-packs","input":{"entries":[{"file":{"entries":[{"file":{"content":[{"bytes":"0061736d01000000","times":1}],"type":"regular file"},"name":"782e7761736d"}],"type":"directory"},"name":"6772616d6d617273"},{"file":{"entries":[{"file":{"content":[{"bytes":"4d4954204c6963656e73650a","times":1}],"type":"regular file"},"name":"4d49542e747874"}],"type":"directory"},"name":"6c6963656e736573"},{"file":{"entries":[{"file":{"entries":[{"file":{"content":[{"bytes":"28636f6d6d656e74292040636f6d6d656e740a","times":1}],"type":"regular file"},"name":"746167732e73636d"}],"type":"directory"},"name":"78"}],"type":"directory"},"name":"71756572696573"}],"type":"directory"},"note":"the pack has no file pack.toml","result":"invalid"}
{"form":"#invalid-pack-vector@r1","group":"invalid-packs","input":{"entries":[{"file":{"content":[],"type":"regular file"},"name":"524541444d452e6d64"},{"file":{"entries":[{"file":{"content":[{"bytes":"0061736d01000000","times":1}],"type":"regular file"},"name":"782e7761736d"}],"type":"directory"},"name":"6772616d6d617273"},{"file":{"entries":[{"file":{"content":[{"bytes":"4d4954204c6963656e73650a","times":1}],"type":"regular file"},"name":"4d49542e747874"}],"type":"directory"},"name":"6c6963656e736573"},{"file":{"content":[{"bytes":"73696e7465722d73706563203d2022312e30220a6e616d65203d202278220a76657273696f6e203d2022312e302e30220a6c6963656e7365203d20224d4954220a6e616d652d736570617261746f72203d20222e220a0a5b636f6d6d656e74735d0a6c696e65203d205b222f2f225d0a0a5b5b6772616d6d61725d5d0a6e616d65203d202278220a736861323536203d202239336134346262623936633735313231386534633030643437396534633134333538313232613338396163636131363230356231653464306463356639343736220a6c6963656e7365203d20224d4954220a6e616d6573203d205b222a2e78225d0a","times":1}],"type":"regular file"},"name":"7061636b2e746f6d6c"},{"file":{"entries":[{"file":{"entries":[{"file":{"content":[{"bytes":"28636f6d6d656e74292040636f6d6d656e740a","times":1}],"type":"regular file"},"name":"746167732e73636d"}],"type":"directory"},"name":"78"}],"type":"directory"},"name":"71756572696573"},{"file":{"content":[],"type":"regular file"},"name":"726561646d652e6d64"}],"type":"directory"},"needs":["case-distinct-names"],"note":"the pack is not well named","result":"invalid"}
```

