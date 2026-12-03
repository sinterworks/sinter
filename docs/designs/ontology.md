<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Ontology
@design ontology@r1
@cites {
    conformance@r1, data-forms@r1, files@r1, identifiers@r1, text@r1,
}
Sinter traces items (declared items, tests, sites, and external items) and canonical objects (declared items, examples, computed identity objects, and records), linked by typed edges, deriving item and approval states from repository trees and parameter bindings.

Declared items and trailing example blocks live in the text encoding of
repository files, while durable core records and extension records live
as canonical byte sequences in files of `.sinter/objects/`. Transient
computed identity objects stand for names, local pins, and external
references. Typed, directed edges connect objects and items, and states
such as approved, declined, deprecated, suspect, and retired depend only
on canonical objects and state inputs without depending on record order.

## Definitions

### Tree

@term tree@r1
@cites {
    files#{path@r1, directory@r1, directory-tree@r1},
    text#{
        byte-sequence@r1, valid-utf-8@r1, utf-8-text@r1,
        line@r1, text@r1,
    },
}

A **tree** is a set whose members are the **files of the tree**. A
**file of a tree** pairs a valid path (`files#path`) with a **content**,
which is a byte sequence (`text#byte-sequence`). No two files of a tree
have the same valid path.

A commit of a git repository has one tree, the **tree of the commit**. A
working tree of a git repository has one tree, the **tree of the working
tree**. A working tree of a git repository also has a directory tree
(`files#directory-tree`), holding directories (`files#directory`) and
files, in which the files of the tree of the working tree stand.

The **text of a file of a tree** is the UTF-8 text (`text#utf-8-text`)
of the content of that file when that content is valid UTF-8
(`text#valid-utf-8`). A **line of a file of a tree** is a line
(`text#line`) of that text, numbered by its 1-based line number. A
**file of `.sinter/objects/` of a tree** is a file of that tree whose
valid path starts with `.sinter/objects/` (three or more path segments
with path segment 1 equal to `.sinter` and path segment 2 equal to
`objects`).

### Person

@term person@r1

A **person** is a human who works on a repository.

### Agent

@term agent@r1
@cites {text#text@r1, #person@r1}

An **agent** is a program that uses a language model to write texts
(`text#text`), such as code, as one person runs that program. Several
people can run one program, and each of them then runs a different
agent. Each agent acts for one person: the person who runs that agent.

### Default branch

@term default-branch@r1
@cites #person@r1

The **default branch** of a git repository is the branch into which the
people who work on the repository bring their work.

### Parameter

@term parameter@r1
@cites {
    conformance#{design@r1, input@r1, reject-invalid-inputs@r1},
    identifiers#{external-namespaces@r1, part-name@r1},
}

A **parameter** is a word, such as `external-namespaces`, whose value a
design (`conformance#design`) leaves open. A **binding** of a parameter
is a value that configuration supplies for that parameter. When a design
declares a schema whose part name (`identifiers#part-name`) is the name
of a parameter, a binding of that parameter is valid when that binding
meets that schema, and invalid otherwise. A binding of
`external-namespaces` is a binding as `identifiers#external-namespaces`
defines that binding.

An invalid binding of a parameter is an invalid input
(`conformance#input`) under `conformance#reject-invalid-inputs`.

### Finding class

@term finding-class@r1
@cites identifiers#{ack-line@r1, namespace-name@r1}

A **finding** is a diagnostic result naming one condition at one part of
a repository. A finding is a result and not an object. A **finding
class** is a kind of finding whose name matches `ack-class` of
`identifiers#ack-line` with `namespace-name` not equal to `sinter`:

- a **core finding class** has a bare `class-word` name;
- an **extension finding class** has a namespaced name
  `<namespace>/<name>` (`namespace-name "/" class-word`), where
  `namespace-name` does not equal `sinter`.

The namespace `sinter` is reserved and names no extension finding class.

## Canonical objects and withdrawal

@spec objects@r1

Sinter represents declared items, examples, computed identity objects,
core records, and extension records as canonical JSON objects. Each
canonical object has a SHA-256 content hash and a prefixed content ID. A
counting `"void"` record can withdraw a durable record in
`.sinter/objects/`.

### Definitions

#### Object kind

@term object-kind@r1
@cites {
    conformance#input@r1,
    data-forms#{json-value@r1, canonical-form@r1},
    text#{text@r1, hex-digit@r1, code-point-order@r1},
    identifiers#{
        slug@r1, full-name@r1, name@r1, label@r1, external-id@r1,
        content-id@r1, namespace-name@r1, sinter-tag-word@r1,
    },
    #{tree@r1, agent@r1},
}

Sinter defines fourteen **core object kinds** in the schema table of
this term and one generic **extension record** rule. Each core object
kind has one `bare-kind-word` (`identifiers#content-id`), which is both
the value of the object's member `kind` and the object kind word of its
content ID. Each extension record has an **extension object kind word**:
an object kind word matching `namespace-name "/" bare-kind-word` of
`identifiers#content-id` where `namespace-name` does not equal `sinter`.

Every canonical object holds the required member `kind` (its object kind
word) and the required integer member `v`, and holds no member `id`.
Every core object holds `v` equal to `1`; every extension record holds
an integer `v >= 1`.

Every array member that a row of `object-kind` lists, and `edges` (on
any core kind allowing edges and on any extension record with `v` equal
to `1`), is a set with no duplicates, sorted in code point order
(`text#code-point-order`) of the canonical forms
(`data-forms#canonical-form`) of its elements (`edges` and `status` are
sets). A text **matches the content-ID form**
for an object kind word `k` (`identifiers#content-id`) when that text is
a content ID (`identifiers#content-id`) consisting of `k`, `:`, and
exactly `32` `hex-digit` characters (`text#hex-digit`), and does not
match otherwise.

For any core kind whose row allows edges, the member `edges` is optional
and is absent when empty (`"edges":[]` is not a valid canonical form).
Each element of `edges` is a `json-value` object holding exactly `kind`
(a string naming an edge kind allowed by the row) and `to` (a string
that matches the content-ID form for an object kind word among the
target kinds allowed by the row for that edge kind). For any core kind
whose row lists `none` for edges, the member `edges` is absent.

In the schema table:

- **any declared-item kind** means any of `"design"`, `"spec"`,
  `"schema"`, `"req"`, `"atom"`, `"term"`, and `"decision"`;
- **any computed identity kind** means any of `"name"`, `"pin"`, and
  `"ext"`;
- **any extension record kind** means any extension object kind word
  (`namespace-name "/" bare-kind-word`, where `namespace-name` does not
  equal `sinter`);
- **citation edges** means `cites`, `satisfies`, `verifies`, `refines`,
  and `supersedes`, each targeting any computed identity kind;
- **withdrawable kind** means `"approval"`, `"decline"`, or any
  extension record kind;
- **any content ID** means any content ID of `identifiers#content-id`
  (for any object kind word);
- **status words** means the status words of
  `identifiers#sinter-tag-word` without the leading `@`;
- `(1: ...)` means exactly one edge of that kind, and an edge kind with
  no count occurs zero or more times.

| kind | category | members (beyond `kind`, `v`, and optional `edges`) | `by` | allowed edges and target kinds | in `.sinter/objects/` |
|---|---|---|---|---|---|
| `"design"` | declared item | `name` (string that is a `slug`, required), `label` (string that is a `label`, required), `text` (string, required), `status` (set of status words, optional; absent when empty) | no | `about` (1: `"name"`, matching member `name`); citation edges | no |
| `"spec"` | declared item | `name` (string that is a `slug` or a `full-name`, required), `label` (string that is a `label`, required), `text` (string, required), `status` (set of status words, optional; absent when empty) | no | `about` (1: `"name"`, matching member `name`); `items` (`"name"`); citation edges | no |
| `"schema"` | declared item | `name` (string that is a `slug` or a `full-name`, required), `label` (string that is a `label`, required), `text` (string, required), `status` (set of status words, optional; absent when empty) | no | `about` (1: `"name"`, matching member `name`); citation edges | no |
| `"req"` | declared item | `name` (string that is a `slug` or a `full-name`, required), `label` (string that is a `label`, required), `text` (string, required), `status` (set of status words, optional; absent when empty) | no | `about` (1: `"name"`, matching member `name`); citation edges | no |
| `"atom"` | declared item | `name` (string that is a `slug` or a `full-name`, required), `label` (string that is a `label`, required), `text` (string, required), `status` (set of status words, optional; absent when empty) | no | `about` (1: `"name"`, matching member `name`); citation edges | no |
| `"term"` | declared item | `name` (string that is a `slug` or a `full-name`, required), `label` (string that is a `label`, optional), `text` (string, required), `status` (set of status words, optional; absent when empty) | no | `about` (1: `"name"`, matching member `name`); citation edges | no |
| `"decision"` | declared item | `name` (string that is a `slug`, required), `label` (string that is a `label`, required), `text` (string, required), `status` (set of status words, optional; absent when empty) | no | `about` (1: `"name"`, matching member `name`); citation edges | no |
| `"example"` | example | `index` (integer `>= 1`, required), `text` (string, required) | no | `about` (1: `"name"`, naming the parent declared item's `"name"` object); `cites` (any computed identity kind) | no |
| `"name"` | computed identity | `name` (string that matches `identifiers#name`, required) | no | none | no |
| `"pin"` | computed identity | `name` (string that matches `identifiers#name`, required), `label` (string that is a `label`, required), `target-kind` (string equal to any declared-item kind, optional) | no | none | no |
| `"ext"` | computed identity | `external-ref` (string that matches `external-ref` of `identifiers#external-id`, required) | no | none | no |
| `"approval"` | record | `by` (string, required), `subject` (string that is a `slug` or a `full-name`, optional), `ts` (string, optional); no `agent` | yes | `judges` (1: any declared-item kind); `revises` (`"approval"`, `"decline"`) | yes |
| `"decline"` | record | `by` (string, required), `reason` (string, optional), `subject` (string that is a `slug` or a `full-name`, optional), `ts` (string, optional); no `agent` | yes | `judges` (1: any declared-item kind); `revises` (`"approval"`, `"decline"`) | yes |
| `"void"` | record | `by` (string, required), `reason` (string, required), `ts` (string, optional); no `agent` | yes | `withdraws` (1: any withdrawable kind); `revises` (any content ID) | yes |

The **extension-record rule** governs every object whose `kind` is an
extension record kind (`<namespace>/<name>`, where `<namespace>` is not
`sinter`). Every such object belongs to the category extension record,
is allowed in `.sinter/objects/`, is withdrawable by `"void"`, and
satisfies all of these conditions:

- its canonical form is a `json-value` object (`data-forms#json-value`)
  holding the required member `kind` (that extension record kind) and
  the required integer member `v >= 1`, and holding no member `id`;
- it can hold any additional members permitted by `json-value` (unknown
  extension members, including nested objects and arrays, are allowed,
  and `by` is neither required nor forbidden);
- when `v` is `1`, the member `edges` is optional and absent when empty
  (`"edges":[]` is not a valid canonical form); when present, `edges` is
  a duplicate-free set sorted in `code-point-order` of the canonical
  forms of its elements, and each element is a `json-value` object
  holding exactly `kind` (a string that matches `object-kind-word` of
  `identifiers#content-id`) and `to` (a string that is a content ID of
  `identifiers#content-id`);
- when `v` is `2` or greater, `edges` is constrained only by
  `json-value`.

These five **table rules** bind the fourteen core rows:

- A `"design"` holds no `items` edge.
- An `items` edge on a `"spec"` names a `"name"` object and carries no
  position or order.
- A `judges` edge names a declared-item object, never a computed
  identity object or a record.
- A `withdraws` edge on a `"void"` names a withdrawable kind
  (`"approval"`, `"decline"`, or any extension record kind), never a
  `"void"`, a declared item, an `"example"`, or a computed identity
  object.
- A `"void"` has no topic and holds only its one `withdraws` edge plus
  zero or more copied `revises` edges matching the `revises` edges of
  the withdrawn object when the valid inputs of the check
  (`conformance#input`) hold that object.

An object of one of the fourteen core kinds **meets its row of
`object-kind`** when all of these conditions hold, and does not meet its
row otherwise:

- its member `kind` names one of the fourteen core rows;
- its member `v` is the integer `1` and it holds no member `id`;
- every required member of that row is present, and every member listed
  by that row that is present has its declared `json-value` type and
  value constraint;
- it holds no member that its row does not list, unless its category is
  record (an object whose category is record may hold additional members
  that its row does not list, and each such member can hold any
  `json-value`, including nested objects and arrays);
- when its category is record, it holds no member `agent`;
- `by` is present when the row marks `by` as `yes`, and absent when the
  row marks `by` as `no`;
- every array member that its row lists, and `edges`, stands in code
  point order of the canonical forms of its elements with no duplicates
  (`edges` and `status`);
- `edges` is absent when empty, and otherwise holds only `json-value`
  objects each with exactly `kind` and `to` permitted by the row's
  allowed edges and target kinds;
- every agreement and cardinality rule of the row that reads only that
  object holds, and every part of the five table rules of this term that
  reads only that object holds.

An object whose `kind` is an extension record kind **meets the
extension-record rule of `object-kind`** when it satisfies every
condition of the extension-record rule of this term. An object **meets
`object-kind`** when it either meets its row of `object-kind` or meets
the extension-record rule of `object-kind`.

@example An `"example"` object for `billing#amount`, with its `edges` in
[code point order](sinter:text#code-point-order@r1) of their
[canonical forms](sinter:data-forms#canonical-form@r1) and its `to`
values in [content-ID](sinter:identifiers#content-id@r1) form (targeting
the `"name"` object for `billing#amount` and the `"pin"` object for
`billing#amount` at `r1` with `target-kind` `"term"`):

```json
{"edges":[{"kind":"about","to":"name:6b0304008f2b8f613ff8a27edbf38909"},{"kind":"cites","to":"pin:7defbb175171ebce0027a45bb821b857"}],"index":1,"kind":"example","text":"Amount 100 passes.","v":1}
```

#### Object

@term object@r1
@cites {
    conformance#object@r1,
    data-forms#json-value@r1,
    identifiers#content-id@r1,
    #{finding-class@r1, person@r1, agent@r1, object-kind@r1},
}

Entities of each of the fourteen core kinds and each extension record
kind in `object-kind` are **objects** in the sense of
`conformance#object`. Findings (`finding-class`), persons (`person`),
agents (`agent`), and git commits are not objects (commit object names
are scalar values).

The **canonical form** of an object is a `json-value` object
(`data-forms#json-value`) with no member `id` that meets `object-kind`
and obeys all five **rules of regularity**:

1. **One word for each kind:** the member `kind` and the object kind
   word (`identifiers#content-id`) of the object's content ID are the
   same object kind word.
2. **Every list is a set:** every array member that a row of
   `object-kind` lists, and `edges` (on any core kind allowing edges and
   on any extension record with `v` equal to `1`), is a duplicate-free
   sorted set as `object-kind` defines (`edges` and `status`).
3. **One topic edge:** every declared item and `"example"` object names
   its `"name"` computed identity object with `about`, and every
   judgment (`"approval"` or `"decline"`) names its topic (the judged
   declared-item object) with `judges`.
4. **One schema definition:** every core object meets its row of
   `object-kind`, and every extension record meets the extension-record
   rule of `object-kind`.
5. **Authorship by a fixed rule:** for core object kinds, an object
   carries `by` when its row of `object-kind` marks `by` as `yes` (the
   three core record kinds), and omits `by` when its row marks `by` as
   `no` (all other eleven core kinds).

Every object belongs to one of five categories from `object-kind`:
declared items (seven kinds), examples (`"example"`), computed identity
objects (`"name"`, `"pin"`, and `"ext"`), core records (`"approval"`,
`"decline"`, and `"void"`), and extension records (`<namespace>/<name>`).
Every object other than a declared item is not an item.

#### Content hash

@term content-hash@r1
@cites {
    data-forms#{canonical-byte-sequence@r1, hash@r1},
    #object@r1,
}

The **content hash** of an object is the hash (`data-forms#hash`, 64 hex
digits from SHA-256) of the canonical byte sequence
(`data-forms#canonical-byte-sequence`) of its canonical object, with no
member `id` and no final line feed.

#### Content ID

@term content-id@r1
@cites {
    data-forms#{
        canonical-byte-sequence@r1, hash@r1, id-prefix@r1, hash-id@r1,
    },
    text#slice@r1,
    identifiers#content-id@r1,
    #{object@r1, object-kind@r1, content-hash@r1},
}

The **content ID** of an object is the text that joins the object's
object kind word (`object-kind`), `:`, and the text of slice `(0, 32)`
(`text#slice`) of its `content-hash`: `<kind>:<first 32 hex digits of
its content hash>`. For every core object kind in `object-kind`, the
content ID equals the hash ID (`data-forms#hash-id`) of the canonical
byte sequence (`data-forms#canonical-byte-sequence`) of its canonical
object with ID prefix (`data-forms#id-prefix`) `<kind>:` and length
`32`. For every core object kind and every extension record kind, the
content ID matches the content-ID form for its object kind word and is a
content ID in the sense of `identifiers#content-id`. The prefix
`<kind>:` is not part of the canonical byte sequence hashed for the
content hash; the member `kind` is part of that canonical byte sequence.

@example The `"name"` [object](sinter:#object@r1)
`{"kind":"name","name":"billing#amount","v":1}`
([object kind](sinter:#object-kind@r1)) has the
[canonical byte sequence](sinter:data-forms#canonical-byte-sequence@r1)
of those 45 UTF-8 bytes, with no `id` and no final line feed. Its
[content hash](sinter:#content-hash@r1) is
`6b0304008f2b8f613ff8a27edbf389094c5ef0616e3df2103aae85792d67f093`. Its
content ID is `name:6b0304008f2b8f613ff8a27edbf38909`
([slice](sinter:text#slice@r1) `(0, 32)`).

#### Object withdrawal

@term object-withdrawal@r1
@cites {
    conformance#{design@r1, object@r1, input@r1},
    text#text@r1,
    #{
        tree@r1, person@r1, parameter@r1, object-kind@r1, object@r1,
        content-id@r1,
    },
}

A `"void"` object that a valid file of `.sinter/objects/` of a tree
holds **counts** in that tree (is a **counting void** in that tree) when
all three of these conditions hold, and does not count otherwise:

- a design (`conformance#design`) defines an acceptance rule for
  `"void"` that holds for that `"void"` object in that tree;
- when a valid binding of a parameter that a design names supplies the
  list of persons whose judgments and voids count, the `"void"` object's
  `by` value equals a text in that list (an empty list means that no
  person's voids count; when no list is bound, every person's voids
  count);
- when the valid inputs of the check (`conformance#input`) hold the
  object that the `withdraws` edge of the `"void"` object names, and
  that withdrawn object is an `"approval"`, a `"decline"`, or an
  extension record with `v` equal to `1`, the `"void"` object's
  `revises` edges are equal to the set of `revises` edges of that
  withdrawn object (absent when that withdrawn object holds no `revises`
  edge).

A `"void"` object that does not count withdraws nothing.

A withdrawable object (`object-kind`: `"approval"`, `"decline"`, or any
extension record) that a valid file of `.sinter/objects/` of a tree
holds is **withdrawn** in that tree when a counting void in that tree
names its content ID with a `withdraws` edge, and is not withdrawn
otherwise. A counting void withdraws no declared item, no `"example"`
object, no computed identity object, and no `"void"`.

@example Suppose `.sinter/objects/` of a [tree](sinter:#tree@r1) holds a
`"decline"` judgment `A` and an `"approval"` judgment `B` for the same
declared-item object, where `B` holds a `revises` edge naming `A`, and a
counting `"void"` withdraws `B` (carrying `withdraws` naming `B` and a
copied `revises` edge naming `A`, with no `judges` edge, per
[object kind](sinter:#object-kind@r1)). In that tree, `B` is withdrawn
and `A` stays replaced through the counting `"void"`'s copied `revises`
edge.

## Traceable items, identity, and encodings

@spec items@r1

Sinter traces declared items, tests, sites, and external items across
the trees of a repository. Each declared item has a name, revisions, and
its own subject of approval. Transient computed identity objects stand
for names, local pins, and external references. The text encoding holds
declared items and examples, and the `.sinter/objects/` encoding holds
durable records.

### Definitions

#### Declared item

@term declared-item@r1
@cites {
    identifiers#{
        declaration@r1, sinter-tag-word@r1, external-namespaces@r1,
        line-result@r1, give-line-results@r1,
    },
    conformance#{design@r1, conforming-program@r1, encoding@r1},
    #{tree@r1, object-kind@r1, object@r1},
}

A **declared item** is an item of one of seven declared-item kinds:

| kind | object kind word | declaration word | role |
|---|---|---|---|
| design | `"design"` | `@design` | a design (`conformance#design`) |
| specification | `"spec"` | `@spec` | declares one specification (`conformance#design`), either inside a design or at top level outside any design |
| schema | `"schema"` | `@schema` | defines the layout and self-contained constraints of an input or output crossing the boundary of a conforming program, or of a test-vector file for a design |
| requirement | `"req"` | `@req` | declares one requirement (`conformance#design`) of the design or specification that holds it |
| atom | `"atom"` | `@atom` | defines a named result, state, or classification that a conforming program returns, with the condition under which the conforming program returns that name |
| term | `"term"` | `@term` | defines a word or fixed phrase, a grammar rule used by other rules, a form, or a computed value for other items to use |
| decision record | `"decision"` | `@decision` | records one standing practice of a repository, or one choice with the reason for that choice |

This term widens `conformance#design` so that declared items include
designs, top-level specifications (which scope their own definitions and
requirements as standalone specifications), and decision records (which
record project choices rather than program obligations). A **schema**,
an **atom**, a **term**, or a **decision record** is a declared item of
the corresponding kind in the table. Declared items exist only in the
text encoding (`conformance#encoding`) and are never stored in
`.sinter/objects/`.

In the text encoding, a declared item is what a declaration declares,
occupying a part of one file of a tree that holds that declaration. The
declaration word of that declaration alone determines the kind of the
declared item, as shown in the table. Only a declaration for which a
conforming program of `identifiers` returns `"valid"` (`line-result`,
`give-line-results`) under a valid binding of `external-namespaces`
declares a declared item in the text encoding.

#### Containment

@term containment@r1
@cites #{object@r1, object-kind@r1, declared-item@r1}

**Containment** is a relation in which one declared item **holds**
another declared item, and that other declared item **belongs to** the
first declared item:

- An item of the kind design holds items of the kind specification,
  schemas, items of the kind requirement, atoms, and terms.
- An item of the kind specification—whether belonging to an item of the
  kind design or standing outside any item of the kind design—holds
  schemas, items of the kind requirement, atoms, and terms.
- No other declared item holds a declared item.

Each declared item belongs to at most one item of the kind design and to
at most one item of the kind specification. When an item of the kind
specification belongs to an item of the kind design, every schema, item
of the kind requirement, atom, or term that belongs to that
specification also belongs to that design. An item of the kind
specification that belongs to no item of the kind design is a
**top-level specification**; every schema, item of the kind requirement,
atom, or term that belongs to a top-level specification belongs to no
item of the kind design. An item of the kind design **holds directly** a
schema, an item of the kind requirement, an atom, or a term when that
declared item belongs to that design and belongs to no item of the kind
specification.

In canonical form, an item of the kind specification names each declared
item that it holds with an `items` edge targeting that held item's
`"name"` object (`object-kind`), carrying no position or order. An
item of the kind design holds no `items` edge, so the declared items
that a design holds are not part of its canonical object.

#### Item name

@term item-name@r1
@cites {
    identifiers#{
        slug@r1, full-name@r1, segment@r1, declaration@r1, target@r1,
    },
    #{tree@r1, declared-item@r1, containment@r1},
}

In a tree, the canonical member `name` of a declared item holds its
**name**.

In the text encoding, the name of an item of the kind design or of a
decision record is the name in the target of its declaration (a `slug`,
such as `billing`). The name of an item of the kind specification, a
schema, an item of the kind requirement, an atom, or a term in the text
encoding is:

- when the name in the target of its declaration is a `full-name`, that
  full name;
- when the name in the target of its declaration is one `segment` and
  the item belongs to an item of the kind design in that tree, the name
  of that item of the kind design, `#`, and that segment (such as
  `billing#amount`);
- when the name in the target of its declaration is one `segment` and
  the item belongs to a top-level specification (`containment`) whose
  name is a `slug` in that tree, the name of that top-level
  specification, `#`, and that segment (such as `invoice#amount`);
- otherwise, the name in the target of its declaration.

@example In this text-encoded design, the
[declared items](sinter:#declared-item@r1) form a
[containment](sinter:#containment@r1) hierarchy in which `billing` holds
specification `invoice`, and `invoice` holds term `amount` and
requirement `limit-amount`:

```markdown
# Billing
@design billing@r4

## Invoices
@spec invoice@r2

### Amount
@term amount@r1

### Amount limit
@req limit-amount@r2
```

Their resolved names are `billing`, `billing#invoice`, `billing#amount`,
and `billing#limit-amount`. In canonical form
([object](sinter:#object@r1)), `billing#invoice` holds `items` edges
targeting the `"name"` computed identity objects for `billing#amount`
and `billing#limit-amount`, while `billing` holds no `items` edge. When
`@spec invoice@r2` stands at top level outside any `@design` and holds
`@term amount@r1`, their resolved names are `invoice` and
`invoice#amount`.

#### Test

@term test@r1
@cites {
    identifiers#declaration@r1,
    #{tree@r1, object@r1},
}

A **test** is a unit of code that a test runner runs and that can pass
or fail, such as a test function, or a set of such units that the code
groups under one name, such as the tests of one `describe` block. No
declaration declares a test. A test is an item and not an object.

Each test lies in one file of a tree, the **file of the test**. Each
test has an **own name**, such as `t` for the test function `t`. The
**name of a test** is a sequence of own names: the own names of the
enclosing tests of which the test is a part, from outermost to
innermost, followed by the own name of the test. Thus, the test function
`t` in the `describe` block `a` and the test function `t` in the
`describe` block `b` of one file of a tree have different names.

The **code of a test** is the part of the file of the test that the test
occupies. A **comment on a test** is a comment attached to the code of
the test, such as the comment immediately before a test function.

#### Site

@term site@r1
@cites {
    identifiers#{citation@r1, inline-citation@r1, directive@r1},
    text#line@r1,
    #{tree@r1, object@r1, declared-item@r1, test@r1},
}

A **site** is a part of a file of a tree that lies outside every
declared item (including its trailing `@example` blocks) and every
comment on a test, and that holds a citation, an inline citation, or an
`@ack` line, such as one section of a Markdown file or one comment in
code. No two sites of a file of a tree share a line. A site has no name.
A site is an item and not an object.

#### External item

@term external-item@r1
@cites identifiers#{external-id@r1, part-name@r1}

An **external item** is an entity outside the repository that an
external ID names, even when nothing outside the repository holds that
external ID. An external ID followed by `#` and a part name (such as
`rfc/8259#section-6`) names a part of such an entity, and that part is
also an external item.

#### Computed identity object

@term computed-identity@r1
@cites {
    data-forms#canonical-byte-sequence@r1,
    identifiers#{kind-word@r1, external-id@r1, citation@r1},
    #{
        tree@r1, object-kind@r1, object@r1, content-id@r1,
        declared-item@r1, item-name@r1, external-item@r1,
    },
}

A **computed identity object** is a transient canonical graph object of
one of the three kinds `"name"`, `"pin"`, and `"ext"`. Computed identity
objects are never stored in `.sinter/objects/`. Each computed identity
object holds only `kind`, `v` (the integer `1`), and its key members,
with no `edges`, no `by`, and no `ts`. Any program computes a computed
identity object deterministically from its key, so two computed identity
objects with the same kind and key members have equal canonical byte
sequences and one content ID:

- **`"name"`** (`{"kind":"name","name":<name>,"v":1}`): stands for the
  identity of a declared item's name across revisions and across kinds.
  Unpinned citations (`@*`), `about` edges of declared items and
  `"example"` objects, and `items` edges of `"spec"` objects name a
  `"name"` object. The presence of a `"name"` object never implies that
  a current declared-item object of that name exists in a tree.
- **`"pin"`**
  (`{"kind":"pin","label":<label>,"name":<name>,"target-kind":<kind>,"v":1}`
  when `target-kind` is present, or
  `{"kind":"pin","label":<label>,"name":<name>,"v":1}` when
  `target-kind` is absent): stands for a pinned citation in the text
  encoding naming declared-item name `<name>` at revision label
  `<label>`. When compiled in a tree `T`, the optional string member
  `target-kind` is present and equals the declared-item object kind word
  (`"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`, `"term"`, or
  `"decision"`) of the unique declared item of name `<name>` in `T` when
  `T` holds exactly one declared item of name `<name>`, and is absent
  when `T` holds zero or two or more declared items of name `<name>`.
- **`"ext"`** (`{"external-ref":<ref>,"kind":"ext","v":1}`): stands for
  an external item and carries no written kind word (`kind-word`).

#### Item

@term item@r1
@cites #{object@r1, declared-item@r1, test@r1, site@r1, external-item@r1}

An **item** is an entity that Sinter traces. Each item has exactly one
of ten **kinds of item**:

- the seven declared-item kinds: design, specification, schema,
  requirement, atom, term, and decision record;
- test, site, and external item.

An `"example"` object is an object and not an item.

#### Item identity across trees

@term same-item@r1
@cites {
    files#path@r1,
    #{
        tree@r1, declared-item@r1, item-name@r1, test@r1,
        external-item@r1, computed-identity@r1, item@r1,
    },
}

An item of one tree and an item of another tree are the **same item**
when one of these conditions holds, and in no other case:

- both are declared items with the same name, regardless of their kinds
  of item;
- both are external items whose `"ext"` objects hold the same member
  `external-ref`;
- both are tests whose files have the same valid path and whose test
  names are equal.

#### Revised content

@term revised-content@r1
@cites {
    identifiers#{
        label@r1, declaration@r1, declaration-line@r1, match@r1,
    },
    text#text@r1,
    #{
        tree@r1, object@r1, content-hash@r1, content-id@r1,
        declared-item@r1, containment@r1, test@r1, site@r1,
        external-item@r1, item@r1, same-item@r1,
    },
}

In the text encoding, the **label** of a declared item is the text that
`label` matches in the match of its declaration by `declaration-line`,
when that match uses `label`. In canonical form, the **label** of a
declared item is the value of its member `label`, when present.

The **revised content** of a declared item is its canonical `object`:
its `kind`, its `v`, its `name`, its `label` when present, its `status`
when present, its `text` (which excludes trailing `@example` blocks,
each hashed as a separate `"example"` object), and its `edges` (which
for an item of the kind specification include `items` edges to the
`"name"` objects of its held items, and for an item of the kind design
include no `items` edge). Two revised contents of the same
declared item (in two trees) are the **same revised content** when their
canonical objects have the same content hash (and therefore the same
content ID), and not otherwise.

Each declared item has a revised content. A test, a site, and an
external item have no revised content.

#### Item revision

@term item-revision@r1
@cites {
    identifiers#label@r1,
    #{
        tree@r1, object@r1, declared-item@r1, item-name@r1, item@r1,
        revised-content@r1,
    },
}

A **revision** of a declared item is a label that the item carries,
naming a revised content (canonical object) of the item with that label.
The **current declared-item objects** of a name in a tree are the
canonical objects of the declared items of that name in that tree
(`declared-item`). When exactly one declared item of that name exists in
a tree, its canonical object is the **current declared-item object** of
that name, and of that declared item, in that tree. When two or more
declared items of that name exist in a tree, they are duplicates rather
than revisions of each other, and that name has no current declared-item
object in that tree.

The **current revision** of a declared item in a tree is the label of
its current declared-item object in that tree, regardless of what its
revised content is (for example, `r2` in `@req limit-amount@r2`; any
`label` such as `v1` or `2026-01` is equally valid, with no required
prefix or ordering). A term with no label has a revised content and no
revision. An item that has no revised content has no revision.

#### Subject of approval

@term subject-of-approval@r1
@cites #{
    tree@r1, person@r1, declared-item@r1, same-item@r1,
    revised-content@r1,
}

A **subject of approval** is a declared item that a person approves as a
unit. Every declared item of any of the seven declared-item kinds
(design, specification, schema, requirement, atom, term, and decision
record) is its own subject of approval. The **kind** of a subject of
approval is the declared-item kind of its declared item.

The **revised content** of a subject of approval is the revised content
of its declared item. A subject of approval of one tree and a subject of
approval of another tree are the **same subject of approval** when their
declared items are the same item (`same-item`), and not otherwise.

#### Encoding

@term encoding@r1
@cites {
    conformance#{design@r1, encoding@r1},
    data-forms#canonical-byte-sequence@r1,
    #{
        tree@r1, object-kind@r1, object@r1, declared-item@r1,
        computed-identity@r1,
    },
}

Two encodings, in the sense of `conformance#encoding`, store objects at
rest in a tree:

- **The text encoding:** text in files of a tree, holding declared items
  (as tag blocks and prose), `"example"` objects (from trailing
  `@example` blocks of declared items), and keys from which transient
  computed identity objects (`"name"`, `"pin"`, and `"ext"`) derive.
  Declared items and `"example"` objects exist only in the text
  encoding, and no record uses the text encoding. A design defines what
  constitutes an input in the text encoding, when that input is valid,
  and which canonical objects it holds, including the value of the
  member `text` of each declared item and each `"example"` object.
- **The `.sinter/objects/` encoding:** fixed files of `.sinter/objects/`
  of a tree (`tree`), each holding the canonical byte sequence of one
  durable record (`"approval"`, `"decline"`, `"void"`, or an extension
  record) with no `id` and no final line feed. No declared item,
  `"example"` object, or computed identity object uses the
  `.sinter/objects/` encoding. A design defines when a file of
  `.sinter/objects/` is valid and which canonical object it holds; every
  such object meets `object-kind` and has a kind that `object-kind`
  marks as allowed in `.sinter/objects/`.

## Edges and citations

@spec edges@r1

Objects and items link to one another through typed, directed edges.
Citation edges connect declared items, `"example"` objects, tests, and
sites to the items on which they depend. Structural and record edges
bind containment, identity, judgments, revisions, and withdrawals.
Pinned citation edges track specific revisions of declared items, and a
change to the cited item's revision label makes a pinned edge suspect.

### Definitions

#### Edge source

@term edge-source@r1
@cites {
    identifiers#{citation@r1, inline-citation@r1, example-tag@r1},
    text#line@r1,
    #{
        tree@r1, object@r1, object-kind@r1, declared-item@r1, test@r1,
        site@r1, item@r1, encoding@r1,
    },
}

A line of a file of a tree, a citation, or an inline citation stands in
one item, in one `"example"` object, or in nothing, according to the
first matching case (the item or `"example"` object in which it stands
is its **edge source**):

1. When the line, citation, or inline citation lies inside a trailing
   `@example` block of a declared item in the text encoding, it belongs
   to that `"example"` object and stands in that `"example"` object
   rather than in the parent declared item.
2. Otherwise, when the line, citation, or inline citation is part of a
   declared item, it stands in the innermost declared item of which it
   is a part. That innermost declared item is the declared item of which
   the line, citation, or inline citation is a part and that has no
   other such declared item in the part of the file of the tree that
   this declared item takes up.
3. Otherwise, when a comment on a test holds the line, citation, or
   inline citation, it stands in the innermost test whose comment holds
   it. That innermost test is the test that has no other such test in
   the code of that test.
4. Otherwise, when a site holds the line, citation, or inline citation,
   it stands in that site.
5. Otherwise, the line, citation, or inline citation stands in no item
   and no `"example"` object.

#### Edge

@term edge@r1
@cites {
    identifiers#{
        slug@r1, citation@r1, citation-entry@r1, canonical-entry@r1,
        sinter-tag-word@r1, example-tag@r1, inline-citation@r1,
        external-namespaces@r1, give-line-results@r1,
        give-link-results@r1, line-result@r1, link-result@r1,
        kind-word@r1, label@r1, revision@r1, citation-line@r1,
        inline-destination@r1, destination@r1, match@r1,
        external-target@r1, content-id@r1,
    },
    conformance#{design@r1, conforming-program@r1},
    data-forms#json-value@r1,
    text#text@r1,
    #{
        tree@r1, object@r1, object-kind@r1, content-id@r1,
        declared-item@r1, containment@r1, item-name@r1, test@r1,
        site@r1, external-item@r1, item@r1, computed-identity@r1,
        encoding@r1, edge-source@r1,
    },
}

An **edge** is a directed relation of one **kind of edge** from a
**source** to a **target**. The ten core kinds of edge form two groups:

- the five citation kinds: `cites`, `satisfies`, `verifies`, `refines`,
  and `supersedes`;
- the five structural and record kinds: `about`, `items`, `judges`,
  `revises`, and `withdraws`.

Extension records can also hold extension edge kinds permitted by
`object-kind`.

On every core object (and on every extension record with `v` equal to
`1`), every edge lives in its member `edges` (absent when empty) as a
`json-value` object holding exactly `kind` and `to` (a content ID). The
source of each edge in an object's `edges` is that object.

In the text encoding, a citation or an inline citation produces edges
only when a conforming program of `identifiers` returns `"valid"` for
that citation or inline citation under a valid binding of
`external-namespaces`:

- Outside a trailing `@example` block, each citation entry of a valid
  citation produces one edge whose kind of edge is the citation word
  without `@`, regardless of the kinds of its source and target. Inside
  a trailing `@example` block, non-`@example` tag lines count as plain
  example text and produce no edges.
- Each valid inline citation produces one `cites` edge.
- The source of an edge produced by a citation or inline citation is the
  edge source in which it stands (or none when it stands in no edge
  source).
- When a citation or inline citation stands in a test or a site (neither
  of which is an object), it produces a **claim from code** in what a
  program returns for that citation: the edge (`kind` and `to`) together
  with its location (file and line) beside the edge, never inside the
  edge.

In the text encoding, the **name** of a citation entry, or of the target
of an inline citation, in a tree is its entry name
(`identifiers#canonical-entry`) when that entry name does not start with
`#`. When its entry name starts with `#` and the design that defines the
text encoding assigns it a home design or top-level specification `H`
whose name is a `slug`, its name is the name of `H` followed by that
entry name; otherwise, its name is that entry name. A written kind word
(`identifiers#kind-word`) changes neither the name nor the target.

In the text encoding, its match determines the **revision** of a
citation entry or an inline citation:

- When the match of a citation entry uses `revision`, the revision of
  that citation entry is the text that `revision` matches in that match.
- When the match of a citation entry does not use `revision` and uses
  `label`, the revision of that citation entry is the text that `label`
  matches in that match.
- A citation entry whose match uses neither `revision` nor `label` has
  no revision.
- When the match of the destination of an inline citation by
  `inline-destination` uses `revision`, the revision of that inline
  citation is the text that `revision` matches in that match; otherwise
  that inline citation has no revision.

An **exact pin** is a citation entry or an inline citation whose
revision is a `label` (`identifiers#label`); its name and its label are
its name and its revision.

In canonical form, each target of a citation edge in a tree `T` is the
content ID of a computed identity object (`computed-identity`):

- **Exact pin `(n, l)`:** the content ID of the `"pin"` computed
  identity object for `(n, l)` in `T` (`computed-identity`).
- **Unpinned citation (`@*`):** the content ID of the `"name"` computed
  identity object for that name.
- **External target:** the content ID of the `"ext"` computed identity
  object for that external reference (dropping any written kind word).

The **cited item** of a citation edge in a tree is one item, or none:

- for a target that is a `"pin"` object or a `"name"` object: the one
  declared item of that tree whose name is the member `name` of that
  target object, when exactly one exists;
- for an `"ext"` object: the external item that its member
  `external-ref` names.

When that tree holds no such item, the edge has no cited item in that
tree. An edge has at most one source and at most one cited item.

For the five citation kinds of edge, each kind of edge is **for**
certain kinds of item or object as its source and as its cited item. A
citation edge **fits its kind** when its source and its cited item are
of those kinds; otherwise it does not fit its kind and states nothing.

The five structural and record kinds of edge have these meanings:

- `about`: from a declared item to its own `"name"` computed identity
  object, or from an `"example"` object to its parent declared item's
  `"name"` computed identity object.
- `items`: from a `"spec"` to the `"name"` computed identity object of
  each declared item (`"schema"`, `"req"`, `"atom"`, `"term"`) that it
  holds, with no position or order.
- `judges`: from an `"approval"` or `"decline"` judgment to the judged
  declared-item object (by content ID).
- `revises`: from an `"approval"` or `"decline"` judgment to another
  `"approval"` or `"decline"` judgment of the same judged declared-item
  object; or copied on a `"void"` from the withdrawn object.
- `withdraws`: from a `"void"` to the one withdrawable record in
  `.sinter/objects/` that the void withdraws.

@example In a [design](sinter:#declared-item@r1) `billing` that holds a
term `billing#amount@r1` and a requirement `billing#limit-amount@r2`
([item-name](sinter:#item-name@r1),
[item-revision](sinter:#item-revision@r1)):

- `@cites #{amount@r1}` on `billing#limit-amount` is an exact pin whose
  canonical target is the [content ID](sinter:#content-id@r1) of the
  `"pin"` [computed identity](sinter:#computed-identity@r1) object
  `{"kind":"pin","label":"r1","name":"billing#amount","target-kind":"term","v":1}`.
  Changing `billing#amount` from `@term` to `@req` changes `target-kind`
  to `"req"` and therefore changes the content hash of
  `billing#limit-amount`.
- `@cites billing#amount@*` targets the `"name"` computed identity
  object for `billing#amount`.
- An [inline citation](sinter:identifiers#inline-citation@r1)
  `[amount](sinter:#amount@r1)` inside a trailing `@example` block of
  `billing#limit-amount` ([edge-source](sinter:#edge-source@r1))
  produces a `cites` edge whose source is that `"example"` object, and
  produces no edge whose source is `billing#limit-amount`.

#### Pinned edge

@term pinned-edge@r1
@cites {
    identifiers#{label@r1, citation-entry@r1, inline-citation@r1},
    #{
        content-id@r1, declared-item@r1, item-revision@r1,
        computed-identity@r1, encoding@r1, edge@r1,
    },
}

Over canonical objects, a citation edge is **pinned** when its target
content ID names a `"pin"` object; otherwise the edge is not pinned. In
the text encoding, a citation entry or inline citation whose revision is
a label yields a pinned edge.

A citation edge targeting a `"name"` object (`@*`) is not pinned and
relates its source to its cited item at every revision of that item. A
pinned edge relates its source to its cited item at the `"pin"` object's
`label` (and its `target-kind`, when present).

#### Cites edge

@term cites-edge@r1
@cites #{
    object@r1, object-kind@r1, declared-item@r1, test@r1, site@r1,
    external-item@r1, computed-identity@r1, edge@r1, pinned-edge@r1,
}

A `cites` edge states that its source refers to its cited item and rests
on what its cited item states. The kind of edge `cites` is for a
declared item, an `"example"` object, a test, or a site as its source,
and for a declared item (pinned by `"pin"` or unpinned by `"name"`) or
an external item (`"ext"`) as its cited item.

#### Satisfies edge

@term satisfies-edge@r1
@cites #{object-kind@r1, declared-item@r1, test@r1, site@r1, edge@r1}

A `satisfies` edge states that its source does what its cited item
states. The kind of edge `satisfies` is for a declared item, a test, or
a site as its source (never an `"example"` object), and for an item of
the kind requirement or a schema as its cited item.

#### Verifies edge

@term verifies-edge@r1
@cites #{object-kind@r1, declared-item@r1, test@r1, site@r1, edge@r1}

A `verifies` edge states that its source checks code. The kind of edge
`verifies` is for a test as its source (never a declared item, an
`"example"` object, or a site), and for an item of the kind requirement
or a schema as its cited item. A `verifies` edge states that the code
that its source runs checks that the code meets that requirement or
schema.

#### Refines edge

@term refines-edge@r1
@cites #{declared-item@r1, item@r1, edge@r1}

A `refines` edge states that its source specifies all or part of its
cited item in more detail. The kind of edge `refines` is for a declared
item as its source and for a declared item as its cited item when the
kind of item of its source and the kind of item of its cited item belong
to the same group among these three:

- design, specification, and requirement;
- schema, atom, and term;
- decision record.

#### Supersedes edge

@term supersedes-edge@r1
@cites #{declared-item@r1, item@r1, edge@r1}

A `supersedes` edge states that its source replaces a different declared
item (its cited item). The kind of edge `supersedes` is for a declared
item as its source and for a declared item of the same kind of item as
its cited item.

@example Writing `@supersedes billing#old-limit@r1` on an item of the
kind requirement `billing#limit-amount@r2`
([declared-item](sinter:#declared-item@r1)) produces a `supersedes`
[edge](sinter:#edge@r1) stating that `billing#limit-amount` replaces the
different declared item `billing#old-limit`.

#### Suspect edge

@atom suspect-edge@r1
@cites #{
    tree@r1, declared-item@r1, item-name@r1, item-revision@r1,
    computed-identity@r1, edge@r1, pinned-edge@r1,
}

An edge is **suspect** in a tree when all three of these conditions
hold:

- the edge is pinned (its target is a `"pin"` object);
- a declared item with name `n` exists in that tree, where `n` is the
  member `name` of the edge's target `"pin"` object;
- either `n` has no current declared-item object in that tree, that
  current declared-item object has no label, or the `"pin"` object's
  `label` differs from the label of that current declared-item object in
  that tree.

Otherwise, the edge is not suspect in that tree.

@example Suppose a [pinned edge](sinter:#pinned-edge@r1) targets the
`"pin"` [computed identity](sinter:#computed-identity@r1) object for
`billing#limit-amount` at label `r1`
([item-revision](sinter:#item-revision@r1)). If the current `"req"`
object for `billing#limit-amount` in the [tree](sinter:#tree@r1) carries
label `r2`, the `"pin"` object's `label` differs from `r2`, so the edge
is suspect. If no [declared item](sinter:#declared-item@r1) named
`billing#limit-amount` exists in that tree, the edge is not suspect.

## Records

@spec records@r1

Persons write core statements (`"approval"`, `"decline"`, and `"void"`)
as fixed object files of `.sinter/objects/`, and extensions store
extension records in `.sinter/objects/` under namespaced object kinds.
The latest counting judgments of each topic, and the conflicts between
them, decide the approval states that a tree records.

### Definitions

#### Record

@term record@r1
@cites #{
    object@r1, object-kind@r1, content-id@r1, edge@r1, person@r1,
    agent@r1, tree@r1,
}

A **record** is a durable object stored in `.sinter/objects/` of a tree:
either one of the three **core record kinds** in `object-kind`
(`"approval"`, `"decline"`, and `"void"`) or an **extension record**
(`<namespace>/<name>`). Every record has a content ID and holds its
links in `edges` (when `v` is `1` for extension records). Every core
record carries the member `by` (naming a person), can carry `ts` (a
timestamp), and carries no `agent`.

#### Statement

@term statement@r1
@cites #{record@r1, object-kind@r1, encoding@r1, agent@r1, tree@r1}

A **statement** is a core record of one of the three core record kinds
in `object-kind` (`"approval"`, `"decline"`, or `"void"`) held in a
valid file of `.sinter/objects/` of a tree. No statement uses the text
encoding, and no statement carries `agent`.

#### Void statement

@term void-statement@r1
@cites {
    conformance#input@r1,
    #{
        statement@r1, record@r1, object-kind@r1, object-withdrawal@r1,
        declared-item@r1, computed-identity@r1, edge@r1, content-id@r1,
        person@r1, tree@r1,
    },
}

A **void statement** (also called a **void**) is a statement of the kind
`"void"` with which a person withdraws one withdrawable record in
`.sinter/objects/` (`object-kind`: an `"approval"`, a `"decline"`, or an
extension record). No void withdraws a `"void"`, a declared item, an
`"example"` object, or a computed identity object.

Whether a `"void"` counts in a tree (is a counting void in that tree)
and when a counting void withdraws an object in that tree follow
`object-withdrawal`. A `"void"` holds one `withdraws` edge plus zero or
more copied `revises` edges matching the `revises` edges of the
withdrawn object when the valid inputs of the check
(`conformance#input`) hold that object.

A counting void takes the place of the object that its `withdraws` edge
names, and the withdrawn object decides nothing. Objects that a
withdrawn judgment replaced stay replaced through the void's copied
`revises` edges. When no file of `.sinter/objects/` of a tree holds an
object whose content ID a counting void in that tree names with
`withdraws`, that counting void stands in `.sinter/objects/` of that
tree as the record of that content ID's withdrawal and holds those
copied `revises` edges. A void has no topic.

#### Judgment

@term judgment@r1
@cites #{
    statement@r1, person@r1, subject-of-approval@r1,
    revised-content@r1, declared-item@r1, item-name@r1, edge@r1,
    content-id@r1,
}

A **judgment** is a statement that records a decision of a person about
one revised content (exact declared-item object) of one subject of
approval. Every judgment names that exact declared-item object with one
`judges` edge (never a computed identity object or a record), can carry
the optional informational member `subject` naming that item, and names
zero or more judgments of that same declared-item object that the
judgment replaces with `revises` edges. A judgment is one of two kinds
of statement:

- An **`"approval"` judgment** records that a person approved that
  revised content of that subject of approval.
- A **`"decline"` judgment** records that a person declined that revised
  content of that subject of approval, with an optional `reason`.

#### Topic

@term topic@r1
@cites {
    conformance#{design@r1, input@r1},
    #{
        object-kind@r1, object-withdrawal@r1, content-id@r1,
        computed-identity@r1, statement@r1, judgment@r1,
        void-statement@r1, declared-item@r1, edge@r1, parameter@r1,
        person@r1, tree@r1,
    },
}

The **topic** of an object is determined by its kind:

- for a declared item, its own `"name"` computed identity object (named
  by its `about` edge);
- for an `"example"` object, its parent declared item's `"name"`
  computed identity object (named by its `about` edge);
- for an `"approval"` judgment or a `"decline"` judgment, the judged
  declared-item object content ID (named by its `judges` edge).

A `"void"`, a computed identity object, and an extension record have no
topic. For a declared-item object content ID `t`, the **statements of
topic `t`** are the `"approval"` and `"decline"` judgments whose
`judges` edge names `t`. An `"example"` object is not a statement of its
topic.

A judgment is **accepted** in a tree when all three conditions hold:

- for each `revises` edge of the judgment naming a content ID `c`,
  either the valid inputs of the check (`conformance#input`) hold an
  `"approval"` or `"decline"` object with content ID `c` whose `judges`
  edge names the same declared-item object as the judgment's `judges`
  edge, or a counting void in that tree withdraws `c`;
- a design defines an acceptance rule for its kind of judgment;
- that acceptance rule holds for that judgment in that tree.

A judgment **counts** in a tree when all three of these conditions hold:

1. the judgment is accepted in that tree;
2. no counting void in that tree withdraws the judgment (names the
   judgment's content ID with its `withdraws` edge);
3. when a valid binding of a parameter that a design names lists the
   persons whose judgments and voids count, the judgment's `by` value is
   equal to a text in that list (an empty list means that no person's
   judgments or voids count; when no list is bound, every person's
   judgments and voids count).

A judgment that does not count takes no part in the graph of `revises`
and `judges` edges of its topic: the judgment replaces nothing, is never
a latest statement, and a `revises` edge naming that judgment replaces
nothing. Whether a void counts follows `object-withdrawal`; a void that
does not count withdraws nothing.

Within the statements of a topic `t`, a counting judgment `E` is
replaced when either of these conditions holds:

- another counting judgment of topic `t` names `E`'s content ID with a
  `revises` edge; or
- a counting void in that tree whose `withdraws` edge names an
  `"approval"` or `"decline"` content ID holds a copied `revises` edge
  naming `E`'s content ID.

A **latest statement** of topic `t` is a counting judgment of topic `t`
that is not replaced. When a counting void withdraws the only latest
statement of a topic, that topic has no latest statement.

#### Conflict

@term conflict@r1
@cites #{
    topic@r1, statement@r1, judgment@r1, void-statement@r1,
    declared-item@r1, content-id@r1, edge@r1, tree@r1,
}

Two or more latest statements of a topic **agree** when they assign
their topic the same decision:

- two `"approval"` judgments of the same declared-item object agree;
- two `"decline"` judgments of the same declared-item object agree.

A **conflict** exists for a declared-item object `t` in a tree when the
latest statements of topic `t` include at least one `"approval"`
judgment and at least one `"decline"` judgment.

A conflict decides nothing: no latest statement that takes part in a
conflict decides an approval state. Either of these settles a conflict
for topic `t`:

- one new counting `"approval"` or `"decline"` judgment of topic `t`
  whose `revises` edges name every latest statement that takes part in
  the conflict; or
- counting voids that withdraw every latest `"approval"` judgment of
  topic `t`, or every latest `"decline"` judgment of topic `t`.

@example Suppose topic `t` ([topic](sinter:#topic@r1)) has one latest
counting `"approval"` [judgment](sinter:#judgment@r1) `A` and one latest
counting `"decline"` judgment `D`. Those two judgments form a conflict
and decide nothing. Writing a new counting `"approval"` judgment `A2` of
topic `t` whose `revises` [edges](sinter:#edge@r1) name both `A` and
`D`, or writing a counting [void statement](sinter:#void-statement@r1)
withdrawing `D`, settles the conflict.

### Writing judgments and voids only for persons

@req write-judgments-only-for-persons@r1
@cites {
    conformance#conforming-program@r1,
    #{judgment@r1, void-statement@r1, person@r1},
}

A conforming program must write a judgment (`"approval"` or `"decline"`)
or a void (`"void"`) only to record a decision that a person supplies to
the program through a confirmation that the standard input, the
arguments, and the environment of the program cannot supply.

## Derived states

@spec states@r1

A state is a named condition of an item, an edge, or a subject of
approval in a tree, such as approved, declined, deprecated, suspect, or
retired. A program derives each state from the repository's canonical
objects and state inputs. Quality of implementation governs program
behavior while another process changes a state input.

### Definitions

#### Deprecated item

@atom deprecated-item@r1
@cites {
    conformance#{design@r1, conforming-program@r1},
    identifiers#{
        status-tag@r1, external-namespaces@r1, give-line-results@r1,
        line-result@r1,
    },
    #{declared-item@r1, tree@r1, edge-source@r1, encoding@r1},
}

A declared item is **deprecated** in a tree when the member `status` of
its canonical object holds `"deprecated"` (in the text encoding, when a
`@deprecated` status tag stands in that declared item in that tree and a
conforming program of `identifiers` returns `"valid"` for that
status tag under a valid binding of `external-namespaces`); otherwise,
that declared item is not deprecated in that tree. That status tag marks
that the declared item no longer applies and that nothing replaces that
item.

#### Approved and declined

@term approval-state@r1
@cites {
    conformance#design@r1,
    #{
        subject-of-approval@r1, person@r1, revised-content@r1,
        item-revision@r1, containment@r1, declared-item@r1, tree@r1,
        judgment@r1, topic@r1, conflict@r1, parameter@r1, edge@r1,
    },
}

In a repository, a binding of a parameter that a design names specifies
the declared-item kinds that need approval by a person. Every other
declared-item kind needs no approval by a person. Whether a judgment
counts follows `topic` (including the persons that a binding of a
parameter that a design names specifies, when bound).

In a tree `T`, these rules determine the approval state of each subject
of approval (each declared item as an individual unit):

- For a declared item of a kind that needs approval by a person,
  consider the latest counting judgments whose `judges` edge names the
  canonical object (revised content) of that declared item in `T`:
  - its subject of approval is **approved** when at least one such
    latest counting judgment exists and every such latest counting
    judgment is an `"approval"` judgment;
  - its subject of approval is **declined** when at least one such
    latest counting judgment exists and every such latest counting
    judgment is a `"decline"` judgment;
  - its subject of approval is **neither** (neither approved nor
    declined) when no such latest counting judgment exists, or when
    those latest counting judgments conflict (at least one `"approval"`
    judgment and at least one `"decline"` judgment).
- For a declared item of a kind that needs no approval by a person, its
  subject of approval is **approved** directly in `T` (and is never
  declined).

In `T`, these rules determine the approval state of each declared item
(including container conjunction on designs and specifications):

- A declared item that is neither an item of the kind design nor an item
  of the kind specification (a schema, a requirement, an atom, a term,
  or a decision record) is **approved** in `T` when its own subject of
  approval is approved in `T`, **declined** in `T` when its own subject
  of approval is declined in `T`, and **neither** otherwise.
- An item of the kind specification is **approved** in `T` when both its
  own subject of approval is approved in `T` and every declared item
  that it holds (`containment`) is approved in `T`. An item of the kind
  specification is **declined** in `T` when its own subject of approval
  is declined in `T`, and is **neither** otherwise.
- An item of the kind design is **approved** in `T` when both its own
  subject of approval is approved in `T` and every declared item that it
  holds (`containment`) is approved in `T`. An item of the kind design
  is **declined** in `T` when its own subject of approval is declined in
  `T`, and is **neither** (a **draft**) otherwise.

@example Suppose a [design](sinter:#declared-item@r1) `billing` holds
specification `billing#invoice`, which holds requirement
`billing#limit-amount` ([containment](sinter:#containment@r1)), and both
`spec` and `req` need approval by a person while `design` does not. If
`billing#invoice` has a counting `"approval"`
[judgment](sinter:#judgment@r1) but `billing#limit-amount` has none,
then `billing#invoice`'s own
[subject of approval](sinter:#subject-of-approval@r1) is approved,
neither `billing#limit-amount` nor `billing#invoice` is approved as a
declared item, and `billing` is a **draft**. Once
`billing#limit-amount` gains a counting `"approval"` judgment, all three
items are **approved**.

#### Effective supersedes edge

@atom effective-supersedes-edge@r1
@cites #{
    edge@r1, supersedes-edge@r1, declared-item@r1,
    containment@r1, deprecated-item@r1, approval-state@r1, tree@r1,
}

A `supersedes` edge is **effective** in a tree when all of these
conditions hold:

- the edge fits its kind in that tree;
- neither the source of the edge nor any declared item that holds that
  source is deprecated in that tree;
- the source of the edge is approved in that tree.

Otherwise, the `supersedes` edge is not effective in that tree.

#### Retired item

@atom retired-item@r1
@cites #{
    declared-item@r1, deprecated-item@r1, supersedes-edge@r1,
    effective-supersedes-edge@r1, edge@r1, containment@r1, tree@r1,
}

A **cycle of `supersedes` edges** in a tree is a finite sequence of one
or more pairs `(x, y)` of declared items in that tree that meets both of
these conditions:

- for each pair `(x, y)` in the sequence, some `supersedes` edge in that
  tree fits its kind in that tree with `x` as its source and `y` as its
  cited item;
- for each pair before the last, its second item is the first item of
  the next pair, and the second item of the last pair is the first item
  of the first pair.

A declared item is **on a cycle of `supersedes` edges** in a tree when
it is the first item of a pair in a cycle of `supersedes` edges in that
tree.

In a tree, each declared item is either **retired** or **in force**:

- A declared item is **retired** in that tree when any of these
  conditions holds:
  - the declared item is deprecated in that tree;
  - the declared item is the cited item of an effective `supersedes`
    edge in that tree and is on no cycle of `supersedes` edges in that
    tree;
  - the declared item belongs to a retired item of the kind design or to
    a retired item of the kind specification in that tree.
- A declared item is **in force** in that tree when it is not retired in
  that tree.

A retired item no longer applies in that tree.

@example Suppose two declared items `A` and `B` of the same kind each
hold an [effective](sinter:#effective-supersedes-edge@r1) `supersedes`
edge ([supersedes-edge](sinter:#supersedes-edge@r1)) naming the other,
and neither item is [deprecated](sinter:#deprecated-item@r1) or belongs
to a retired design or specification
([containment](sinter:#containment@r1)). Both `A` and `B` lie on a cycle
of `supersedes` edges, so neither `supersedes` edge retires its target
and both `A` and `B` remain **in force**.

#### State input

@term state-input@r1
@cites {
    conformance#design@r1,
    #{tree@r1, default-branch@r1, parameter@r1},
}

A **state input** of a repository is one of these:

- the tree of the checked commit and, for a change, the tree of its base
  commit;
- the tree of the working tree;
- the commit of the default branch (`default-branch`);
- the bindings of the parameters that designs name.

### Computing states from repository artifacts

@req compute-states-from-artifacts@r1
@cites {
    conformance#{conforming-program@r1, input@r1},
    #{
        state-input@r1, item@r1, edge@r1, subject-of-approval@r1,
        suspect-edge@r1, deprecated-item@r1, approval-state@r1,
        effective-supersedes-edge@r1, retired-item@r1,
    },
}

A conforming program must return the same states for each item, edge,
and subject of approval for which the program returns states, for two
inputs that meet both of these conditions:

- the two inputs agree in each state input, as each state input stands
  when the program returns those states;
- no other process changes either input while the program runs.

### Treating equivalent records alike

@req treat-records-alike@r1
@cites {
    conformance#{conforming-program@r1, input@r1},
    #{
        item@r1, edge@r1, subject-of-approval@r1, record@r1,
        object-kind@r1, content-id@r1, judgment@r1, void-statement@r1,
        topic@r1, person@r1, agent@r1, parameter@r1, suspect-edge@r1,
        deprecated-item@r1, approval-state@r1,
        effective-supersedes-edge@r1, retired-item@r1,
    },
}

A conforming program must return the same states for each item, edge,
and subject of approval for which the program returns states, for two
inputs that meet both of these conditions:

- one input turns into the other by changing only one or more of the
  following on records (keeping each changed record valid under
  `object-kind`), together with the matching update of every content ID
  (in edges and object file paths, and transitively for every record
  whose edges change) that names each changed record:
  - the `ts` values of records;
  - the `subject` values of `"approval"` and `"decline"` judgments;
  - the `reason` values of `"decline"` judgments and `"void"`
    statements;
  - members of records that no row of `object-kind` names (other than
    `agent` and `id`);
  - the `by` values of judgments and voids where each changed `by`
    remains either inside the bound list of persons whose judgments and
    voids count or outside that list (or any `by` when no list is
    bound);
- no other process changes either input while the program runs.
