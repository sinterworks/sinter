<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Approval
@design approval@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, files@r1, data-forms@r1,
    ontology@r1, object-store@r1, findings@r1, documents@r1, rfc/5234,
    rfc/7405,
}
Conforming programs validate and write person judgments in `.sinter/objects/`, determine approval states for declared items from judgments and container conjunction, and return findings for declined or unapproved items.

A project chooses which kinds of declared item need approval by a
person. Declared items of every other kind are approved directly in a
tree without person judgments. An optional parameter names the persons
whose judgments and voids count in the repository.

A person records an approval or decline as a canonical statement in
`.sinter/objects/` tied to one declared-item object and to any earlier
judgments that the statement replaces. Those judgments, together with
container conjunction on designs and specifications, determine whether a
declared item is approved or declined, which declared items stay in
force, and which approval findings a program returns.

## Parameters

### Approval kinds

@schema approval-kinds@r1
@cites ontology#{
    subject-of-approval@r1, declared-item@r1, person@r1, parameter@r1,
}

The `parameter` `approval-kinds` is required and names the kinds of
`subject-of-approval` that need approval by a `person`. A binding of
`approval-kinds` meets `approval-kinds` when the binding is a subset of
the seven kinds of `subject-of-approval` (the seven `declared-item`
kinds: `design`, `spec`, `schema`, `req`, `atom`, `term`, and
`decision`). The empty set is a valid binding. Otherwise, the binding is
invalid.

Under a valid binding `A` of `approval-kinds`, a `subject-of-approval`
**needs approval** when its kind is in `A`, and needs no approval by a
person otherwise.

### Persons

@schema persons@r1
@cites {ontology#{parameter@r1, person@r1}, text#text@r1}

The `parameter` `persons` is optional and supplies a set of `person`s.
A binding of `persons` meets `persons` when the binding is a finite set
of `text`s. The empty set is a valid binding. Otherwise, the binding is
invalid.

## Definitions

### Listed persons

@term listed-person@r1
@cites {
    ontology#{
        parameter@r1, person@r1, judgment@r1, void-statement@r1,
        object-withdrawal@r1, topic@r1,
    },
    data-forms#json-value@r1,
    text#text@r1,
    #persons@r1,
}

The optional `parameter` `persons` names the `person`s whose `judgment`s
(`"approval"` and `"decline"`) and `"void"` statements
(`void-statement`) count under `ontology#topic` and
`ontology#object-withdrawal`. A `judgment` or `"void"` statement is
**by a listed person** (satisfies `listed-person`) under these rules:

- When `persons` is unbound, every `judgment` and every `"void"`
  statement is by a listed person.
- When `persons` is bound to a valid binding `L` (`persons`), a
  `judgment` or a `"void"` statement is by a listed person under `L`
  when the value of its member `by` (`json-value`) is equal as a `text`
  to an element of `L`, and is not by a listed person otherwise. Under
  the empty binding of `persons`, no `judgment` and no `"void"`
  statement is by a listed person.

## Approval and decline judgments

@spec judgments@r1

An `"approval"` or `"decline"` statement in `.sinter/objects/` records a
person's decision on one canonical declared-item object and names any
earlier judgments that the statement replaces with `revises` edges.

### Definitions

#### Judgment acceptance rule

@atom judgment-acceptance-rule@r1
@refines object-store#accepted-record@r1
@cites {
    ontology#{
        object@r1, object-kind@r1, content-id@r1, declared-item@r1,
        statement@r1, void-statement@r1, object-withdrawal@r1,
        edge@r1, tree@r1, parameter@r1,
    },
    object-store#{tree-object-store@r1, accepted-record@r1},
    #{persons@r1, listed-person@r1},
}

For a `tree` `T` whose `tree-object-store` is valid, a `statement` `E`
of kind `"approval"` or `"decline"` that meets its row of
`ontology#object-kind`, and the `parameter` `persons` unbound or bound
to a valid binding `L`, `judgment-acceptance-rule` holds for `E` in `T`
when, for each `revises` `edge` of `E` naming a `content-id` `c`, at
least one of these conditions holds in `T`:

- `T` holds a canonical `object` of kind `"approval"` or `"decline"`
  with content ID `c` (in the valid object store of `T`) whose `judges`
  edge names the same `declared-item` content ID as the `judges` edge of
  `E`; or
- `T` holds a counting void (`object-withdrawal`, `void-statement`,
  `object-store#accepted-record`, under `listed-person`) whose
  `withdraws` edge names `c`.

Whether a void in `T` counts follows `object-store#accepted-record`,
including the base tree of the check when the check compares `T` with a
base tree.

@example This canonical `"approval"`
[statement](sinter:ontology#statement@r1) meets its row of
[object-kind](sinter:ontology#object-kind@r1), names one
[declared-item](sinter:ontology#declared-item@r1) object by
[content ID](sinter:ontology#content-id@r1) on its `judges`
[edge](sinter:ontology#edge@r1), and carries no `revises` edge, so that
statement is accepted in a [tree](sinter:ontology#tree@r1) whose
[object store](sinter:object-store#tree-object-store@r1) is valid, even
when that tree does not hold `req:7692c3ad3540bb803c020b3aee66cd88`:

```json
{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:7692c3ad3540bb803c020b3aee66cd88"}],"kind":"approval","v":1}
```

#### Latest counting judgment

@term latest-judgment@r1
@cites {
    ontology#{
        object@r1, content-id@r1, declared-item@r1, statement@r1,
        judgment@r1, void-statement@r1, object-withdrawal@r1, topic@r1,
        edge@r1, tree@r1, parameter@r1,
    },
    object-store#{tree-object-store@r1, accepted-record@r1},
    #{persons@r1, listed-person@r1, judgment-acceptance-rule@r1},
}

For a `tree` `T` whose `tree-object-store` is valid, a `declared-item`
`object`'s `content-id` `t`, and the `parameter` `persons` unbound or
bound to a valid binding `L`, an `"approval"` or `"decline"` `statement`
`E` in `T` **counts for `t` in `T`** (under `persons`) when all four of
these conditions hold (`ontology#topic`):

1. `judgment-acceptance-rule` holds for `E` in `T`.
2. No counting void (`object-withdrawal`, `object-store#accepted-record`,
   under `listed-person`) in `T` withdraws `E`.
3. `E` satisfies `listed-person` under `persons`.
4. The `judges` `edge` of `E` names `t`.

Whether a void in `T` counts follows `object-store#accepted-record`,
including the base tree of the check when the check compares `T` with a
base tree.

A statement `E` that counts for `t` in `T` is **replaced** in `T` (under
`persons`) when either of these conditions holds (`ontology#topic`):

- another `"approval"` or `"decline"` statement that counts for `t` in
  `T` holds a `revises` edge naming the content ID of `E`; or
- a counting void (`object-withdrawal`, `object-store#accepted-record`,
  `void-statement`, under `listed-person`) in `T` whose `withdraws` edge
  names a content ID of kind `"approval"` or `"decline"` holds a
  `revises` edge naming the content ID of `E`.

The **latest counting judgments** of `t` in `T` (under `persons`) are
the `"approval"` and `"decline"` statements that count for `t` in `T`
and are not replaced in `T`.

#### Judgment conflict

@atom judgment-conflict@r1
@refines ontology#conflict@r1
@cites {
    ontology#{
        declared-item@r1, content-id@r1, statement@r1, tree@r1,
        parameter@r1,
    },
    object-store#tree-object-store@r1,
    #{persons@r1, latest-judgment@r1},
}

For a `tree` `T` whose `tree-object-store` is valid, a `declared-item`
`content-id` `t`, and the `parameter` `persons` unbound or bound to a
valid binding `L`, let `J` be the set of latest counting judgments of
`t` in `T` under `persons` (`latest-judgment`). A **conflict** exists
for `t` in `T` (the latest counting judgments of `t` **conflict** in
`T`) when `J` holds at least one `statement` of kind `"approval"` and
at least one `statement` of kind `"decline"`.

@example Five scenarios for one
[declared-item](sinter:ontology#declared-item@r1) object `O` under
[latest-judgment](sinter:#latest-judgment@r1):

1. Two concurrent `"approval"`
   [judgments](sinter:ontology#judgment@r1) of `O` with no `revises`
   [edge](sinter:ontology#edge@r1) are both latest counting judgments
   and agree, so no conflict exists.
2. One `"approval"` judgment `A` of `O` and one `"decline"` judgment `D`
   of `O` with no `revises` edge between them are both latest counting
   judgments and conflict; one new `"approval"` or `"decline"` judgment
   with `revises` edges naming both `A` and `D` settles the conflict.
3. Ada writes an `"approval"` judgment of `O`, and Bo writes a second
   `"approval"` judgment of `O` whose `revises` edge names Ada's
   judgment; Bo's judgment is accepted
   ([judgment-acceptance-rule](sinter:#judgment-acceptance-rule@r1)),
   replaces Ada's judgment, and leaves one latest counting `"approval"`.
4. Ada's `"approval"` `A` replaced Bo's `"decline"` `D`, and Cy writes a
   [counting void](sinter:ontology#object-withdrawal@r1) `V` withdrawing
   `A` (carrying `withdraws` naming `A` and the copied `revises` edge
   naming `D` per [object-kind](sinter:ontology#object-kind@r1)); `A` is
   withdrawn, `D` stays replaced through `V`'s copied `revises` edge,
   and `O` has zero latest counting judgments.
5. An `"approval"` whose `by` is outside a valid binding of
   [persons](sinter:#persons@r1)
   ([listed-person](sinter:#listed-person@r1)) or that fails
   [judgment-acceptance-rule](sinter:#judgment-acceptance-rule@r1) does
   not count and neither replaces nor conflicts with an earlier counting
   `"decline"` of `O`.

### Returning judgment acceptance

@req give-judgment-acceptance@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    ontology#{statement@r1, tree@r1, parameter@r1},
    object-store#{tree-object-store@r1, accepted-record@r1},
    #{persons@r1, judgment-acceptance-rule@r1},
}

For a `tree` `T` whose `tree-object-store` is valid, the `parameter`
`persons` unbound or bound to a valid binding, and a `statement` `E` of
kind `"approval"` or `"decline"`, when a conforming program returns
whether `E` is accepted in `T` (`accepted-record`):

- When `judgment-acceptance-rule` holds for `E` in `T`, the program must
  return `"accepted"` and no other acceptance result for `E`.
- When `judgment-acceptance-rule` does not hold for `E` in `T`, the
  program must return `"not accepted"` and no other acceptance result
  for `E`.

When the `tree-object-store` of `T` or the binding of `persons` is
invalid, a conforming program must return no acceptance result for `E`
(`reject-invalid-inputs`).

### Writing approval and decline judgments

@req write-judgments@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    ontology#{
        object@r1, object-kind@r1, content-id@r1, statement@r1,
        judgment@r1, person@r1, subject-of-approval@r1,
        declared-item@r1, item-name@r1, revised-content@r1, tree@r1,
        edge@r1, parameter@r1, write-judgments-only-for-persons@r1,
    },
    object-store#{tree-object-store@r1, write-object-files@r1},
    #{persons@r1, judgment-acceptance-rule@r1, latest-judgment@r1},
}

For a working `tree` `T` whose `tree-object-store` is valid, the
`parameter` `persons` unbound or bound to a valid binding `L`, and a
`subject-of-approval` `S` of `T` whose `declared-item` has canonical
`object` `content-id` `t`, when a conforming program writes in
`.sinter/objects/` of `T` a `statement` `E` of kind `"approval"` or
`"decline"` to record a decision of a `person` on the `revised-content`
of `S` in `T`, all of these rules apply:

- The program must write `E` only to record a decision that the `person`
  confirmed under `write-judgments-only-for-persons`.
- `E` must meet its row of `ontology#object-kind`, with `kind` equal to
  `"approval"` when the person approved that revised content and
  `"decline"` when the person declined that revised content.
- The member `by` of `E` must name the `person` whose decision `E`
  records.
- When `E` holds the optional member `subject`, the value of `subject`
  must equal the `item-name` of the `declared-item` of `S`.
- The one `judges` `edge` of `E` must have `to` equal to `t`.
- `judgment-acceptance-rule` must hold for `E` in `T` under `persons`.
- The `revises` `edge`s of `E` must name every latest counting
  `judgment` of `t` in `T` under `persons` (`latest-judgment`), and no
  other object.
- Before the `person` whose decision `E` records confirms that decision,
  the program must show that person each exact `"approval"` or
  `"decline"` judgment that a `revises` edge of `E` names.
- The program must write `E` as a store object file in
  `.sinter/objects/` of `T` under `write-object-files`.

When the `tree-object-store` of `T` or the binding of `persons` is
invalid, a conforming program must write no `"approval"` or `"decline"`
statement (`reject-invalid-inputs`).

### Returning judgment check findings

@req give-judgment-check-findings@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    ontology#{
        finding-class@r1, statement@r1, judgment@r1, declared-item@r1,
        content-id@r1, tree@r1, parameter@r1,
    },
    object-store#{
        tree-object-store@r1, unaccepted-statement-finding@r1,
        statement-conflict-finding@r1,
    },
    #{
        persons@r1, judgment-acceptance-rule@r1, judgment-conflict@r1,
    },
}

For a `tree` `T` whose `tree-object-store` is valid and the `parameter`
`persons` unbound or bound to a valid binding `L`:

- When a conforming program returns findings of the `finding-class`
  `unaccepted-statement` (`unaccepted-statement-finding`) for
  `"approval"` and `"decline"` statements of `T`: for each `"approval"`
  or `"decline"` `statement` `E` in the object store of `T` for which
  `judgment-acceptance-rule` does not hold in `T`, the program must
  return once the `unaccepted-statement-finding` for `E`, and must
  return no `unaccepted-statement-finding` for any `"approval"` or
  `"decline"` statement in `T` for which `judgment-acceptance-rule`
  holds.
- When a conforming program returns findings of the `finding-class`
  `statement-conflict` (`statement-conflict-finding`) for `"approval"`
  and `"decline"` `judgment`s of `T`: for each `declared-item`
  `content-id` `t` for which `judgment-conflict` holds in `T`, the
  program must return once the `statement-conflict-finding` for `t`, and
  must return no `statement-conflict-finding` for any `declared-item`
  `content-id` `t` for which `judgment-conflict` does not hold in `T`.

When the `tree-object-store` of `T` or the binding of `persons` is
invalid, a conforming program must return no
`unaccepted-statement-finding` and no `statement-conflict-finding` for
`"approval"` and `"decline"` statements of `T`
(`reject-invalid-inputs`).

### Test vectors

Test vectors for `judgments` live in
[approval.test-vectors.jsonl](approval.test-vectors.jsonl) as a
[test-vector set](sinter:data-forms#test-vector-set@r1). Neither group
uses `needs`, and neither group uses `result`.

#### Acceptance vectors

@schema acceptance-vector@r1
@cites {
    conformance#conforming-program@r1,
    text#{text@r1, code-point-order@r1},
    data-forms#{
        group-schema@r1, vector-meaning@r1, json-value@r1,
        vector-line@r1, canonical-byte-sequence@r1,
    },
    ontology#{
        object@r1, object-kind@r1, content-id@r1, statement@r1,
        void-statement@r1, parameter@r1, tree@r1,
    },
    object-store#tree-object-store@r1,
    #{
        persons@r1, judgment-acceptance-rule@r1,
        give-judgment-acceptance@r1,
    },
}

`acceptance-vector` is a `group-schema` for group `acceptance` and tests
`give-judgment-acceptance`. Each line is a `vector-line` whose meaning
follows `vector-meaning`. Each vector represents a `tree` checked with
no base tree whose `tree-object-store` is valid and holds the
listed statements (with no duplicate canonical `object` across
`input.judgments` and `input.voids`), together with the optional
`parameter` `persons`.

| field | type | meaning |
|---|---|---|
| `input.judgments` | array of objects | distinct canonical `"approval"` and `"decline"` `statement` objects (`json-value` objects meeting their rows of `object-kind`, with no `id` member; each `object`'s `content-id` comes from its `canonical-byte-sequence`), in an order that aligns with `values.accepted` |
| `input.voids` | array of objects (optional) | distinct canonical `"void"` `statement` objects (`void-statement`, `json-value` objects meeting their row of `object-kind`, with no `id` member); when absent, the object store holds no `"void"` statement |
| `input.persons` | array of strings (optional) | distinct `text` strings in `code-point-order` forming a valid binding of `persons`; absent when `persons` is unbound |
| `values.accepted` | array of booleans | one boolean per element of `input.judgments` in the same order: `true` when `judgment-acceptance-rule` holds in that tree, `false` otherwise |

The objects `input` and `values` hold only the members listed in this
table. When a `conforming-program` returns whether an element of
`input.judgments` is accepted in that tree under
`give-judgment-acceptance`, the program returns `"accepted"` when the
matching element of `values.accepted` is `true`, and `"not accepted"`
when that element is `false`.

@example Sample lines testing
[give-judgment-acceptance](sinter:#give-judgment-acceptance@r1) and
[judgment-acceptance-rule](sinter:#judgment-acceptance-rule@r1) on an
accepted `"approval"` and on an unaccepted `"approval"` whose `revises`
[edge](sinter:ontology#edge@r1) targets another
[declared-item](sinter:ontology#declared-item@r1) object
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#acceptance-vector@r1","group":"acceptance","input":{"judgments":[{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:7692c3ad3540bb803c020b3aee66cd88"}],"kind":"approval","v":1}]},"note":"a first approval with no `revises` edge is accepted","values":{"accepted":[true]}}
{"form":"#acceptance-vector@r1","group":"acceptance","input":{"judgments":[{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:3fc4ccfe745870e2c0d99f71f30ff065"}],"kind":"approval","v":1},{"by":"Bo Chen <bo@example.com>","edges":[{"kind":"judges","to":"req:7692c3ad3540bb803c020b3aee66cd88"},{"kind":"revises","to":"approval:78efa0652722999f6fe5fa9f83b40311"}],"kind":"approval","v":1}]},"note":"an approval revising a judgment whose `judges` edge names another declared-item object is not accepted","values":{"accepted":[true,false]}}
```

#### Statement-check vectors

@schema checks-vector@r1
@cites {
    conformance#conforming-program@r1,
    text#{text@r1, code-point-order@r1},
    data-forms#{
        group-schema@r1, vector-meaning@r1, json-value@r1,
        vector-line@r1, canonical-byte-sequence@r1,
    },
    ontology#{
        object@r1, object-kind@r1, content-id@r1, declared-item@r1,
        statement@r1, void-statement@r1, parameter@r1, tree@r1,
    },
    object-store#{
        tree-object-store@r1, unaccepted-statement-finding@r1,
        statement-conflict-finding@r1,
    },
    #{
        persons@r1, judgment-acceptance-rule@r1, judgment-conflict@r1,
        give-judgment-check-findings@r1,
    },
}

`checks-vector` is a `group-schema` for group `checks` and tests
`give-judgment-check-findings`. Each line is a `vector-line` whose
meaning follows `vector-meaning`. Each vector represents a `tree`
checked with no base tree whose `tree-object-store` is valid and
holds the listed statements (with no duplicate canonical `object` across
`input.judgments` and `input.voids`), together with the optional
`parameter` `persons`.

| field | type | meaning |
|---|---|---|
| `input.judgments` | array of objects | distinct canonical `"approval"` and `"decline"` `statement` objects (`json-value` objects meeting their rows of `object-kind`, with no `id` member; each `object`'s `content-id` comes from its `canonical-byte-sequence`) |
| `input.voids` | array of objects (optional) | distinct canonical `"void"` `statement` objects (`void-statement`, `json-value` objects meeting their row of `object-kind`, with no `id` member); when absent, the object store holds no `"void"` statement |
| `input.persons` | array of strings (optional) | distinct `text` strings in `code-point-order` forming a valid binding of `persons`; absent when `persons` is unbound |
| `values.unaccepted` | array of strings | `content-id` values of the `"approval"` and `"decline"` statements in `input.judgments` for which `judgment-acceptance-rule` does not hold in that tree, each once in `code-point-order` |
| `values.conflicts` | array of strings | `declared-item` `content-id` values for which `judgment-conflict` holds in that tree, each once in `code-point-order` |

The objects `input` and `values` hold only the members listed in this
table. When a `conforming-program` returns
`unaccepted-statement-finding` or `statement-conflict-finding` findings
for `"approval"` and `"decline"` statements of that tree under
`give-judgment-check-findings`, the program returns one
`unaccepted-statement-finding` for each `content-id` in
`values.unaccepted`, one `statement-conflict-finding` for each
`content-id` in `values.conflicts`, and no other finding of those
classes for `"approval"` and `"decline"` statements.

@example Sample lines testing
[give-judgment-check-findings](sinter:#give-judgment-check-findings@r1)
for [judgment-conflict](sinter:#judgment-conflict@r1)
([statement-conflict](sinter:object-store#statement-conflict-finding@r1))
and for
[unaccepted-statement](sinter:object-store#unaccepted-statement-finding@r1)
under [judgment-acceptance-rule](sinter:#judgment-acceptance-rule@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#checks-vector@r1","group":"checks","input":{"judgments":[{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:7692c3ad3540bb803c020b3aee66cd88"}],"kind":"approval","v":1},{"by":"Bo Chen <bo@example.com>","edges":[{"kind":"judges","to":"req:7692c3ad3540bb803c020b3aee66cd88"}],"kind":"decline","reason":"needs a clearer bound","v":1}]},"note":"an approval and a decline of the same declared-item object give a conflict finding","values":{"conflicts":["req:7692c3ad3540bb803c020b3aee66cd88"],"unaccepted":[]}}
{"form":"#checks-vector@r1","group":"checks","input":{"judgments":[{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:3fc4ccfe745870e2c0d99f71f30ff065"}],"kind":"approval","v":1},{"by":"Bo Chen <bo@example.com>","edges":[{"kind":"judges","to":"req:7692c3ad3540bb803c020b3aee66cd88"},{"kind":"revises","to":"approval:78efa0652722999f6fe5fa9f83b40311"}],"kind":"approval","v":1},{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"req:7692c3ad3540bb803c020b3aee66cd88"},{"kind":"revises","to":"approval:00000000000000000000000000000000"}],"kind":"approval","v":1}]},"note":"each unaccepted approval or decline gives an unaccepted-statement finding by its content id","values":{"conflicts":[],"unaccepted":["approval:584ca30c995ecbfda14d3f50100e5fb3","approval:ff5aef1db155e90ce396feab70d39ffd"]}}
```

## Approval states

@spec states@r1

Each declared item in a repository tree takes one of three approval
states: approved, declined, or neither. Judgments of persons decide the
state of each kind that needs approval. Every other kind is approved
directly in the tree. A design or a specification is approved only when
every item that it holds is approved as well. That state decides whether
a `supersedes` edge takes effect and which declared items stay in force.

### Definitions

#### Subject text

@term subject-text@r1
@cites {
    rfc/5234,
    rfc/7405,
    identifiers#{slug@r1, full-name@r1, kind-word@r1},
    ontology#{
        subject-of-approval@r1, declared-item@r1, item-name@r1,
    },
    text#{text@r1, production@r1},
}

A **subject text** is a `text` that matches the `production`
`subject-text` (written in ABNF per RFC 5234 with the case-sensitive
strings of RFC 7405):

```abnf
subject-text  = ( %s"design" / %s"decision" ) ":" slug
              / ( %s"spec" / %s"schema" / %s"req" / %s"atom"
                  / %s"term" ) ":" ( slug / full-name )
```

Each of the seven `kind-word`s maps to one kind of `subject-of-approval`
(its **kind word**):

| kind word | kind of subject of approval |
|---|---|
| `design` | an item of the kind design |
| `spec` | an item of the kind specification |
| `schema` | a schema |
| `req` | an item of the kind requirement |
| `atom` | an atom |
| `term` | a term |
| `decision` | a decision record |

The **subject text** of a `subject-of-approval` is the kind word of its
kind of subject of approval, followed by `:`, followed by the
`item-name` of its `declared-item`.

#### Subject state

@atom subject-state@r1
@refines ontology#approval-state@r1
@cites {
    documents#{file-readers@r1, tree-containment@r1},
    identifiers#external-namespaces@r1,
    object-store#tree-object-store@r1,
    ontology#{
        subject-of-approval@r1, declared-item@r1, containment@r1,
        content-id@r1, tree@r1, parameter@r1,
    },
    #{
        approval-kinds@r1, persons@r1, latest-judgment@r1,
        judgment-conflict@r1,
    },
}

For a `tree` `T` whose object store is valid (`tree-object-store`),
valid bindings of the `parameter`s `approval-kinds` (`A`),
`file-readers` (`F`), and `external-namespaces` (`N`), and `persons`
unbound or bound to a valid binding `L`, each `declared-item` `S` of `T`
(with canonical object `content-id` `t` and its own
`subject-of-approval`) has an **own approval state** and a
**declared-item approval state**, each equal to exactly one of
`"approved"`, `"declined"`, and `"neither"`:

- **Own approval state** of `S` (the approval state of `S`'s own
  `subject-of-approval`):
  - When `S` needs approval under `A` (`approval-kinds`), let `J` be the
    set of latest counting judgments of `t` in `T` under `persons`
    (`latest-judgment`):
    - `S`'s own approval state is `"approved"` when `J` is not empty and
      every element of `J` has kind `"approval"`.
    - `S`'s own approval state is `"declined"` when `J` is not empty and
      every element of `J` has kind `"decline"`.
    - `S`'s own approval state is `"neither"` when `J` is empty or
      `judgment-conflict` holds for `t` in `T`.
  - When `S` does not need approval under `A`, `S`'s own approval state
    is `"approved"` directly in `T` (and is never `"declined"`).
- **Declared-item approval state** of `S` (container conjunction on
  designs and specifications under `ontology#approval-state`):
  - When `S` is a schema, an item of the kind requirement, an atom, a
    term, or a decision record, `S`'s declared-item approval state is
    equal to `S`'s own approval state in `T`.
  - When `S` is an item of the kind specification or an item of the kind
    design:
    - `S`'s declared-item approval state is `"approved"` when `S`'s own
      approval state is `"approved"` in `T` and every `declared-item`
      that `S` holds (`containment`, `tree-containment`) has
      declared-item approval state `"approved"` in `T`.
    - `S`'s declared-item approval state is `"declined"` when `S`'s own
      approval state is `"declined"` in `T`.
    - `S`'s declared-item approval state is `"neither"` otherwise.

The own approval state of `S` and the declared-item approval state of
`S` refine the subject-of-approval state and declared-item state of
`ontology#approval-state` in `T`.

@example Editing a trailing `@example` block on a
[declared item](sinter:ontology#declared-item@r1) `billing#limit` leaves
its [hashed lines](sinter:documents#hashed-line@r1), its canonical
[object](sinter:documents#canonical-object@r1), and its
[content hash](sinter:ontology#content-hash@r1) unchanged. Because an
`"approval"` judgment targets that canonical object by
[content ID](sinter:ontology#content-id@r1)
([latest-judgment](sinter:#latest-judgment@r1)), `billing#limit` keeps
its `"approved"` state without re-approval.

@example Under [approval-kinds](sinter:#approval-kinds@r1) bound to
`["req", "spec"]`, suppose specification `billing#auth` holds
requirement `billing#limit`
([tree-containment](sinter:documents#tree-containment@r1)),
`billing#auth` has a counting `"approval"` judgment, and `billing#limit`
has a counting `"decline"` judgment. Then `billing#auth` has own
approval state `"approved"` and declared-item approval state `"neither"`
(not `"declined"`), because a container is `"declined"` only when its
own subject of approval is `"declined"`.

#### In-force item

@term in-force-item@r1
@cites {
    documents#{file-readers@r1, tree-containment@r1, tree-edge@r1},
    identifiers#{external-namespaces@r1, status-tag@r1},
    object-store#tree-object-store@r1,
    ontology#{
        declared-item@r1, containment@r1, retired-item@r1,
        effective-supersedes-edge@r1, supersedes-edge@r1,
        approval-state@r1, tree@r1, parameter@r1,
    },
    #{approval-kinds@r1, persons@r1, subject-state@r1},
}

For a `tree` `T` whose object store is valid (`tree-object-store`),
valid bindings of the `parameter`s `approval-kinds` (`A`),
`file-readers` (`F`), and `external-namespaces` (`N`), and `persons`
unbound or bound to a valid binding `L`, a `declared-item` of `T` is
**in force under the bindings** in `T` when that declared item is in
force in `T` under `ontology#retired-item`, evaluated with:

- the `approval-state` of the source of each `supersedes-edge` (read by
  `effective-supersedes-edge`) taken from the declared-item approval
  state of `subject-state` for `T` under these bindings; and
- every declared item, `status-tag`, `containment` relation
  (`tree-containment`), and `tree-edge` taken from the text files of `T`
  under `F` and `N`.

Otherwise, that declared item is retired under the bindings in `T`.

### Returning subject states

@req give-subject-states@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    documents#file-readers@r1,
    identifiers#external-namespaces@r1,
    object-store#tree-object-store@r1,
    ontology#{declared-item@r1, tree@r1, parameter@r1},
    #{approval-kinds@r1, persons@r1, subject-state@r1},
}

For a `tree` `T` whose object store is valid (`tree-object-store`),
valid bindings of the `parameter`s `approval-kinds` (`A`),
`file-readers` (`F`), and `external-namespaces` (`N`), `persons` unbound
or bound to a valid binding, and a `declared-item` `S` of `T`, when a
`conforming-program` returns the approval state of `S` in `T`, the
program must return exactly one result—`"approved"`, `"declined"`, or
`"neither"`—matching the declared-item approval state of `subject-state`
for `S` in `T`.

When the `tree-object-store` of `T` or any binding of `approval-kinds`,
`file-readers`, `external-namespaces`, or `persons` is invalid, a
conforming program must return no approval state for `S`
(`reject-invalid-inputs`).

### Test vectors

@schema states-vector@r1
@cites {
    conformance#conforming-program@r1,
    data-forms#{
        json-value@r1, canonical-byte-sequence@r1, hash-form@r1,
        vector-line@r1, test-vector-set@r1, group-schema@r1,
        vector-meaning@r1,
    },
    documents#file-readers@r1,
    identifiers#external-namespaces@r1,
    object-store#tree-object-store@r1,
    ontology#{
        subject-of-approval@r1, declared-item@r1, containment@r1,
        object-kind@r1, content-hash@r1, content-id@r1, tree@r1,
        statement@r1, void-statement@r1, parameter@r1,
    },
    text#{text@r1, code-point-order@r1},
    #{
        approval-kinds@r1, persons@r1, subject-text@r1,
        subject-state@r1, give-subject-states@r1,
    },
}

`states-vector` is a `group-schema` for group `states` in
[approval.test-vectors.jsonl](approval.test-vectors.jsonl) and tests
`give-subject-states`. That file is a `test-vector-set` of `vector-line`
entries whose meaning follows `vector-meaning`. Group `states` uses no
`needs` and omits `values`.

| field | type | meaning |
|---|---|---|
| `input.binding` | array of strings | valid binding of `approval-kinds`, holding the kind word (`subject-text`) of each kind of subject of approval in the binding, each once, in `code-point-order` |
| `input.subject` | string | `subject-text` of the queried `declared-item` `S` of `tree` `T` |
| `input.hash` | string | `text` matching `hash-form`: the `content-hash` of the canonical object of `S` in `T` (so its `content-id` is the kind word of `S`, `:`, and the first 32 characters of `input.hash`) |
| `input.judgments` | array of objects | distinct canonical `"approval"` and `"decline"` `statement` objects (`json-value` objects meeting their rows of `object-kind`, with no `id` member) in the valid object store of `T`; each object's `content-id` derives from its `canonical-byte-sequence` |
| `input.voids` | array of objects (optional) | distinct canonical `"void"` `void-statement` objects (`json-value` objects meeting their row of `object-kind`, with no `id` member) in the valid object store of `T`; when absent, the object store holds no `"void"` statement |
| `input.persons` | array of strings (optional) | distinct strings in `code-point-order` representing a valid binding of `persons`; when absent, `persons` is unbound |
| `input.held` | array of objects (optional) | non-empty array of distinct `(subject, hash)` entries listing every declared item that `S` holds in `T` under `containment`, present when `S` is a `spec` or `design` that holds one or more declared items and absent otherwise |
| `input.held[].subject` | string | `subject-text` of a declared item held by `S` in `T` |
| `input.held[].hash` | string | `text` matching `hash-form`: the `content-hash` of that held item's canonical object in `T` |
| `result` | string | `"approved"`, `"declined"`, or `"neither"`, matching the declared-item approval state of `subject-state` |

The object `input` and each object of `input.held[]` hold only the
members listed in this table, and no canonical object appears twice
across `input.judgments` and `input.voids`. Each vector stands for a
tree `T` checked with no base tree whose object store is valid
(`tree-object-store`), valid bindings of the `parameter`s `file-readers`
and `external-namespaces`, `approval-kinds` bound to `input.binding`,
and `persons` bound to `input.persons` (or unbound when absent), with no
other process changing those inputs while the program reads them.

When a `conforming-program` returns the approval state of `S` in `T`
under `give-subject-states`, the program returns the string value of
`result` and no other result.

@example Sample lines testing
[give-subject-states](sinter:#give-subject-states@r1) for a requirement
with no judgment, direct approval under the empty binding of
[approval-kinds](sinter:#approval-kinds@r1), and container conjunction
on a specification under [subject-state](sinter:#subject-state@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#states-vector@r1","group":"states","input":{"binding":["req","spec"],"hash":"7692c3ad3540bb803c020b3aee66cd8887123234ea0c6e7143c0add73ff431ed","judgments":[],"subject":"req:billing#limit"},"note":"no judgment","result":"neither"}
{"form":"#states-vector@r1","group":"states","input":{"binding":[],"hash":"8b5b9db0c13db24256c829aa364aa90c6d2eba318b9232a4ab9313b954d3555f","judgments":[],"subject":"decision:store-ref"},"note":"under the empty binding of `approval-kinds`, every subject is approved directly","result":"approved"}
{"form":"#states-vector@r1","group":"states","input":{"binding":["req","spec"],"hash":"8b5b9db0c13db24256c829aa364aa90c6d2eba318b9232a4ab9313b954d3555f","held":[{"hash":"7692c3ad3540bb803c020b3aee66cd8887123234ea0c6e7143c0add73ff431ed","subject":"req:billing#limit"}],"judgments":[{"by":"Ada Lovelace <ada@example.com>","edges":[{"kind":"judges","to":"spec:8b5b9db0c13db24256c829aa364aa90c"}],"kind":"approval","v":1}],"subject":"spec:billing#auth"},"note":"container conjunction: an approved specification holding an unapproved requirement has state neither","result":"neither"}
```

## Approval findings

@spec findings@r1

Approval findings tell a team which subjects of approval and which
`satisfies` and `verifies` edges wait on a person's approval or carry a
decline.

### Definitions

#### Subject order

@term subject-order@r1
@cites {
    files#path@r1,
    text#code-point-order@r1,
    identifiers#tag-line-text@r1,
    ontology#{
        subject-of-approval@r1, declared-item@r1, object@r1,
        content-id@r1, tree@r1,
    },
    documents#{
        item-file@r1, origin@r1, origin-position@r1, position-order@r1,
        slice-location@r1,
    },
    #subject-text@r1,
}

One `subject-of-approval` `S1` of a `tree` `T` comes before another
`subject-of-approval` `S2` of `T` in the **subject order** when, and
only when, one of these three conditions holds:

1. The `content-id` of the canonical `object` of the `declared-item` of
   `S1` comes before the `content-id` of the canonical `object` of the
   `declared-item` of `S2` in `code-point-order`.
2. Those two content IDs are equal, and the valid `path` of the file
   (`item-file`) of the declared item of `S1` comes before the valid
   `path` of the file of the declared item of `S2` in
   `code-point-order`.
3. Those two content IDs are equal, both declared items stand in the
   same text file of `T`, and the `origin-position` of the
   `tag-line-text` of the declaration of the declared item of `S1` comes
   before the `origin-position` of the `tag-line-text` of the
   declaration of the declared item of `S2` in `position-order`.

For a `tree` `T` and a `subject-text` `t` that is the subject text of
one or more subjects of approval of `T`, let `S0` be the first subject
of approval of `T`, in the subject order, whose subject text is `t`. The
**subject location** of `t` in `T` is the `slice-location` of the
`origin` slice of the `tag-line-text` of the declaration of `S0` in the
text of its file (`item-file`).

#### Declined findings

@atom declined-finding@r1
@cites {
    ontology#{
        subject-of-approval@r1, declared-item@r1, containment@r1,
        tree@r1,
    },
    documents#{tree-containment@r1, tree-finding@r1},
    #{
        subject-text@r1, subject-state@r1, in-force-item@r1,
        subject-order@r1,
    },
}

For a `tree` `T` and bindings as in `in-force-item`, `T` has one
`tree-finding` of the class `declined` for each `subject-text` `t` that
is the subject text of at least one `subject-of-approval` `S` of `T`
such that both of these conditions hold:

1. `S`'s own approval state (equally, its declared-item approval state)
   is `"declined"` in `T` under those bindings (`subject-state`).
2. The `declared-item` of `S` is in force in `T` under those bindings
   (`in-force-item`), or belongs (`containment`, `tree-containment`) to
   an item of the kind specification or design that is in force in `T`
   under those bindings.

Its subject is `t`, and its location is the subject location of `t` in
`T` (`subject-order`).

#### Awaiting-approval findings

@atom awaiting-approval-finding@r1
@cites {
    ontology#{
        subject-of-approval@r1, declared-item@r1, containment@r1,
        tree@r1,
    },
    documents#{tree-containment@r1, tree-finding@r1},
    #{
        approval-kinds@r1, subject-text@r1, subject-state@r1,
        in-force-item@r1, subject-order@r1,
    },
}

For a `tree` `T` and bindings as in `in-force-item`, `T` has one
`tree-finding` of the class `awaiting-approval` for each `subject-text`
`t` that is the subject text of at least one `subject-of-approval` `S`
of `T` such that all three of these conditions hold:

1. `S` needs approval under the binding of `approval-kinds`.
2. The `declared-item` of `S` is in force in `T` under those bindings
   (`in-force-item`), or belongs (`containment`, `tree-containment`) to
   an item of the kind specification or design that is in force in `T`
   under those bindings.
3. `S`'s own approval state is `"neither"` in `T` under those bindings
   (`subject-state`).

Its subject is `t`, and its location is the subject location of `t` in
`T` (`subject-order`).

#### Unapproved-requirement findings

@atom unapproved-req-finding@r1
@cites {
    identifiers#citation-entry@r1,
    ontology#{
        edge@r1, satisfies-edge@r1, verifies-edge@r1,
        subject-of-approval@r1, declared-item@r1, containment@r1,
        test@r1, site@r1, tree@r1,
    },
    documents#{
        tree-containment@r1, tree-edge@r1, origin@r1,
        origin-position@r1, position-subject@r1,
        edge-finding-subject@r1, slice-location@r1, tree-finding@r1,
    },
    #{approval-kinds@r1, subject-state@r1, in-force-item@r1},
}

For a `tree` `T` and bindings as in `in-force-item`, consider each
`tree-edge` of `T` such that all four of these conditions hold:

1. The edge is of the kind `satisfies` (`satisfies-edge`) or `verifies`
   (`verifies-edge`), and fits its kind (`ontology#edge`).
2. The cited item of the edge is a `declared-item` `C` of the kind
   requirement or schema.
3. `C` is in force in `T` under those bindings (`in-force-item`).
4. At least one of these two conditions holds in `T`:
   - `C`'s `subject-of-approval` needs approval under the binding of
     `approval-kinds` and `C`'s own approval state is not `"approved"`
     in `T` under those bindings (`subject-state`); or
   - `C` belongs (`containment`, `tree-containment`) to an item `P` of
     the kind specification whose `subject-of-approval` needs approval
     under the binding of `approval-kinds` and whose own approval state
     is not `"approved"` in `T` under those bindings (`subject-state`).

`T` has these `tree-finding` values of the class `unapproved-req`:

- When the source of such an edge is a `declared-item`, `T` has one
  finding for each distinct canonical edge among those edges. Its
  subject is the `edge-finding-subject` of that canonical edge, and its
  location is the object edge location of that canonical edge
  (`edge-finding-subject`).
- When the source of such an edge is a `test` or a `site`, `T` has one
  finding for that edge. Its subject is the `position-subject` of the
  `origin-position` of its `citation-entry`, and its location is the
  `slice-location` of the `origin` slice of that citation entry in the
  text of the file of the edge.

### Returning approval findings

@req give-approval-findings@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, tree@r1, parameter@r1},
    object-store#tree-object-store@r1,
    documents#{file-readers@r1, tree-finding@r1},
    #{
        approval-kinds@r1, persons@r1, in-force-item@r1,
        declined-finding@r1, awaiting-approval-finding@r1,
        unapproved-req-finding@r1,
    },
}

For a `tree` `T` whose `tree-object-store` is valid, valid bindings of
the `parameter`s `approval-kinds` (`A`), `file-readers` (`F`), and
`external-namespaces` (`N`), and `persons` unbound or bound to a valid
binding, when a conforming program returns the findings of `T` of a
`finding-class` `c` among `declined`, `awaiting-approval`, and
`unapproved-req`, the program must return once each `tree-finding` of
class `c` that `T` has under those bindings (`in-force-item`,
`declined-finding`, `awaiting-approval-finding`, or
`unapproved-req-finding`), and must return no other finding of class
`c`.

When the `tree-object-store` of `T` or any binding of `approval-kinds`,
`file-readers`, `external-namespaces`, or `persons` is invalid, a
conforming program must return no finding of the classes `declined`,
`awaiting-approval`, or `unapproved-req` (`reject-invalid-inputs`).

@example Under [approval-kinds](sinter:#approval-kinds@r1) bound to
`["req", "spec"]`, suppose specification `billing#auth` holds
requirements `billing#limit` and `billing#fee`
([tree-containment](sinter:documents#tree-containment@r1)), all three
items are [in force](sinter:#in-force-item@r1), `billing#auth` and
`billing#limit` each have own approval state `"approved"`, and
`billing#fee` has own approval state `"neither"`
([subject-state](sinter:#subject-state@r1)). Then
[awaiting-approval-finding](sinter:#awaiting-approval-finding@r1) fires
only for `req:billing#fee` (not for `spec:billing#auth`, whose own
approval state is `"approved"`), and
[unapproved-req-finding](sinter:#unapproved-req-finding@r1) fires on
`satisfies` and `verifies` edges to `billing#fee` while leaving edges to
`billing#limit` clear.

### Test vectors

@schema findings-vector@r1
@cites {
    conformance#conforming-program@r1,
    data-forms#{
        index@r1, group-schema@r1, vector-line@r1, test-vector-set@r1,
        vector-meaning@r1,
    },
    text#code-point-order@r1,
    identifiers#external-namespaces@r1,
    ontology#{
        subject-of-approval@r1, declared-item@r1, containment@r1,
        test@r1, site@r1, tree@r1, edge@r1,
    },
    object-store#tree-object-store@r1,
    documents#{
        file-readers@r1, tree-edge@r1, position-subject@r1,
        edge-finding-subject@r1, tree-finding@r1,
    },
    findings#finding-subject@r1,
    #{
        approval-kinds@r1, persons@r1, subject-text@r1,
        subject-state@r1, in-force-item@r1, declined-finding@r1,
        awaiting-approval-finding@r1, unapproved-req-finding@r1,
        give-approval-findings@r1,
    },
}

`findings-vector` is a `group-schema` for group `findings` in
[approval.test-vectors.jsonl](approval.test-vectors.jsonl) and tests
`give-approval-findings`. That file is a `test-vector-set` of
`vector-line` entries whose meaning follows `vector-meaning`. Group
`findings` uses no `needs` and omits `result`. Each vector stands for a
`tree` with a valid `tree-object-store`, valid bindings of
`approval-kinds`, `file-readers`, and `external-namespaces`, and
`persons` unbound or bound to a valid binding, with no other process
changing the inputs during the run, where a `conforming-program` returns
the expected `tree-finding` values under `give-approval-findings`.

| field | type | meaning |
|---|---|---|
| `input.binding` | array of strings | valid binding of `approval-kinds`: kind words of the kinds in the binding (`subject-text`), each once, in `code-point-order` |
| `input.subjects` | array of objects | sequence of the subjects of approval (`subject-of-approval`) of the `tree` |
| `input.subjects[].subject` | string | `subject-text` of the subject of approval |
| `input.subjects[].state` | string | `"approved"`, `"declined"`, or `"neither"`: the own approval state (`subject-state`) of the subject of approval (always `"approved"` when its kind is not in `input.binding`) |
| `input.subjects[].in-force` | boolean | `true` when the `declared-item` of the subject of approval is in force (`in-force-item`), `false` otherwise |
| `input.subjects[].spec` | integer (`>= 1`, optional) | present when the subject of approval is a `schema`, `req`, `atom`, or `term` belonging to an item of the kind specification (`containment`): 1-based `index` of that enclosing specification in `input.subjects` (when that enclosing specification has `"in-force"` equal to `false`, this item also has `"in-force"` equal to `false`); absent otherwise |
| `input.subjects[].design` | integer (`>= 1`, optional) | present when the subject of approval belongs to an item of the kind design (`containment`): 1-based `index` of that enclosing design in `input.subjects` (when that enclosing design has `"in-force"` equal to `false`, this item also has `"in-force"` equal to `false`); absent otherwise |
| `input.edges` | array of objects | sequence of the `tree-edge` values of the `tree` |
| `input.edges[].kind` | string | kind of edge (`ontology#edge`) |
| `input.edges[].fits` | boolean | `true` when the edge fits its kind (`ontology#edge`), `false` otherwise |
| `input.edges[].at` | string | `finding-subject` for the edge: `edge-finding-subject` when its source is a `declared-item`, or `position-subject` when its source is a `test` or `site` |
| `input.edges[].cited` | integer (`>= 1`, optional) | present when the edge's cited item is a requirement or schema in the tree: 1-based `index` of that requirement or schema in `input.subjects`; absent otherwise |
| `values.findings.awaiting-approval` | array of strings | `finding-subject` values of all `awaiting-approval-finding` findings of the tree, each once, in `code-point-order` |
| `values.findings.declined` | array of strings | `finding-subject` values of all `declined-finding` findings of the tree, each once, in `code-point-order` |
| `values.findings.unapproved-req` | array of strings | `finding-subject` values of all `unapproved-req-finding` findings of the tree, each once, in `code-point-order` |

Each JSON object in `input` and `values` holds only the members listed
in this table.

@example Sample lines testing
[give-approval-findings](sinter:#give-approval-findings@r1) under an
empty [approval-kinds](sinter:#approval-kinds@r1) binding and on an
approved specification holding one approved requirement and one
unapproved sibling
([awaiting-approval-finding](sinter:#awaiting-approval-finding@r1),
[unapproved-req-finding](sinter:#unapproved-req-finding@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#findings-vector@r1","group":"findings","input":{"binding":[],"edges":[{"at":"src/fee.ml@L3C4","cited":1,"fits":true,"kind":"satisfies"}],"subjects":[{"in-force":true,"state":"approved","subject":"req:billing#limit"},{"in-force":true,"state":"approved","subject":"spec:billing#auth"}]},"note":"under the empty binding, every subject is approved directly and nothing waits for a person","values":{"findings":{"awaiting-approval":[],"declined":[],"unapproved-req":[]}}}
{"form":"#findings-vector@r1","group":"findings","input":{"binding":["req","spec"],"edges":[{"at":"src/limit.ml@L3C4","cited":2,"fits":true,"kind":"satisfies"},{"at":"src/fee.ml@L5C4","cited":3,"fits":true,"kind":"satisfies"}],"subjects":[{"in-force":true,"state":"approved","subject":"spec:billing#auth"},{"in-force":true,"spec":1,"state":"approved","subject":"req:billing#limit"},{"in-force":true,"spec":1,"state":"neither","subject":"req:billing#fee"}]},"note":"an approved specification holding an approved requirement and an unapproved sibling flags only the unapproved sibling, not the specification or the approved sibling","values":{"findings":{"awaiting-approval":["req:billing#fee"],"declined":[],"unapproved-req":["src/fee.ml@L5C4"]}}}
```
