<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Checks
@design checks@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, data-forms@r1, files@r1,
    ontology@r1, findings@r1, changes@r1, object-store@r1, documents@r1,
    dataflow@r1, revisions@r1, approval@r1, junit@r1, lifecycle@r1,
    vectors@r1,
}
Check runs assemble read-only dataflow graphs over git commits and working trees, check traceability, evaluate `@ack` directives, filter findings through historical paths and gate tiers, and return a blocking or non-blocking outcome.

A check run composes Sinter's built-in analyses with a configured subset
of the four built-in plugins (`approval`, `junit`, `lifecycle`, and
`vectors`) into an acyclic, read-only dataflow graph. Before the graph
runs, assembly omits inactive analyses and disabled built-in plugins and
routes every finding through the `check-filter` analysis to produce a
check outcome. What a conforming program returns while another process
modifies an input repository or working tree is a matter of quality of
implementation; every safety obligation still holds.

## Parameters

### Enabled plugins

@schema enabled-plugins@r1
@cites {ontology#parameter@r1, text#text@r1}

A **built-in plugin** is one of the four named components `approval`,
`junit`, `lifecycle`, and `vectors`. Each built-in plugin adds its
parameters, analyses, and finding classes to a check run.

The `parameter` `enabled-plugins` is required. A binding of
`enabled-plugins` is a finite list (which can be empty) of `text`
values, each a built-in plugin name.

A binding meets the schema `enabled-plugins` when every entry in the
list is one of `"approval"`, `"junit"`, `"lifecycle"`, and `"vectors"`,
and no entry appears more than once. Otherwise, the binding is invalid.

### Tier overrides

@schema tier-overrides@r1
@cites {
    ontology#{finding-class@r1, parameter@r1},
    text#text@r1,
    #{built-in-finding-class@r1, enabled-plugins@r1},
}

The `parameter` `tier-overrides` is optional. When `tier-overrides` is
unbound, every rule uses the empty list as its binding.

A binding of `tier-overrides` is a finite list (which can be empty) of
entries, each holding a `text` gate, a `finding-class`, and a `text`
tier. A binding meets the schema `tier-overrides` when all four of
these conditions hold:

1. Every gate is `"review"` or `"merged"`.
2. Every `finding-class` is one of the thirty-three built-in
   `finding-class` names in `built-in-finding-class`. Any unknown class
   name (including any `<namespace>/<name>` extension class name) makes
   the binding invalid.
3. Every tier value is `"off"`, `"warn"`, or `"block"`.
4. No `(gate, finding-class)` pair appears more than once in the list.

Otherwise, the binding is invalid. A valid entry naming a built-in
finding class whose sole owner is a built-in plugin absent from
`enabled-plugins` remains valid.

### Warn-only mode

@schema warn-only@r1
@cites ontology#parameter@r1

The `parameter` `warn-only` is optional. A binding of `warn-only` is a
boolean (`true` or `false`). Any other value is invalid. When
`warn-only` is unbound, every rule uses `false` as its binding.

## Definitions

### Built-in finding class

@term built-in-finding-class@r1
@cites {
    ontology#finding-class@r1,
    text#text@r1,
    #enabled-plugins@r1,
}

The **owner** of each built-in finding class is `core` (Sinter with no
built-in plugin), a built-in plugin, or both (`unaccepted-statement`).
The thirty-three **built-in finding classes** (`finding-class`), their
owners, and their built-in gate tiers for `"review"` and `"merged"` are:

| finding class | owner | `review` tier | `merged` tier |
|---|---|---|---|
| `altered-store-file` | core | `"block"` | `"block"` |
| `withdrawn-store-file` | core | `"block"` | `"block"` |
| `unaccepted-statement` | core (voids) and `approval` (judgments) | `"block"` | `"block"` |
| `statement-conflict` | `approval` | `"block"` | `"block"` |
| `parse-error` | core | `"block"` | `"block"` |
| `typo-tag` | core | `"warn"` | `"warn"` |
| `ignored-tag` | core | `"warn"` | `"warn"` |
| `invalid-target` | core | `"block"` | `"block"` |
| `duplicate` | core | `"block"` | `"block"` |
| `dangling` | core | `"block"` | `"block"` |
| `invalid-edge` | core | `"block"` | `"block"` |
| `misplaced-declaration` | core | `"block"` | `"block"` |
| `extern-mismatch` | core | `"block"` | `"block"` |
| `needs-revision` | core | `"block"` | `"block"` |
| `suspect` | core | `"block"` | `"block"` |
| `stale-ack` | core | `"block"` | `"block"` |
| `untraced` | core | `"warn"` | `"warn"` |
| `declined` | `approval` | `"block"` | `"block"` |
| `awaiting-approval` | `approval` | `"warn"` | `"warn"` |
| `unapproved-req` | `approval` | `"block"` | `"block"` |
| `never-ran` | `junit` | `"block"` | `"block"` |
| `failed` | `junit` | `"block"` | `"block"` |
| `ambiguous-result` | `junit` | `"block"` | `"block"` |
| `retired` | `lifecycle` | `"block"` | `"block"` |
| `cycle` | `lifecycle` | `"block"` | `"block"` |
| `deleted-decision` | `lifecycle` | `"block"` | `"block"` |
| `invalid-vector-file` | `vectors` | `"block"` | `"block"` |
| `orphan-vector-file` | `vectors` | `"warn"` | `"warn"` |
| `dangling-form` | `vectors` | `"block"` | `"block"` |
| `invalid-form` | `vectors` | `"block"` | `"block"` |
| `suspect-form` | `vectors` | `"block"` | `"block"` |
| `retired-form` | `vectors` | `"block"` | `"block"` |
| `unverified-vector` | `vectors` | `"warn"` | `"warn"` |

Under a valid binding `P` of `enabled-plugins`, a `text` `c` **belongs
to a disabled built-in plugin** when `c` appears in this table with a
single built-in plugin as its owner (`approval`, `junit`, `lifecycle`,
or `vectors`) and that plugin is absent from `P`. Classes that `core`
owns (including `unaccepted-statement`, which `core` owns for `"void"`
statements even when `approval` is absent from `P`) and any text
outside this table never belong to a disabled built-in plugin.

### Preview uncommitted work

@term preview-uncommitted-work@r1
@cites {
    changes#{uncommitted-work@r1, working-tree@r1},
    text#{byte-sequence@r1, utf-8-encoding@r1},
}

For a checked `working-tree`, **preview uncommitted work** holds when
`uncommitted-work` holds for that `working-tree` relative to the single
excluded untracked directory prefix equal to the `utf-8-encoding`
(`byte-sequence`) of `.sinter/local`.

## Check modes and graph assembly

@spec graph-assembly@r1

Graph assembly validates a check configuration and parameter bindings,
resolves repository prerequisites, and determines the source slots and
active analyses of a read-only dataflow graph.

### Definitions

#### Check configuration

@schema check-configuration@r1
@cites {
    changes#{
        base-comparison@r1, commit@r1, commit-file@r1, head-commit@r1,
        working-tree@r1, working-tree-file@r1,
    },
    ontology#tree@r1,
    text#text@r1,
    #preview-uncommitted-work@r1,
}

A **check configuration** specifies the selections of one check run:

| field | presence | valid values |
|---|---|---|
| `topology` | required | `"two-tree"` or `"single-tree"` |
| `target` | required | `"commit"` or `"working-tree"` |
| `preview` | required | boolean (`true` for a preview, `false` otherwise) |
| `gate` | optional | `"review"` or `"merged"`; absent for a plain check |
| `strict` | optional | boolean (`false` when absent) |
| `provided-base` | optional | `text` naming a provided base commit (`base-comparison`); absent when no base commit is provided |

A check run with `gate` absent is a **plain check**. A **preview** is a
check run whose `check-configuration` has `preview` equal to `true`. A
preview checks the tree of the `head-commit` of the checked
`working-tree` and reads the working tree's uncommitted changes only to
decide `preview-uncommitted-work`.

A check configuration meets the schema `check-configuration` (is
**valid**) when all four of these conditions hold, and is invalid
otherwise:

1. Every required field is present, and every present field takes one of
   its valid values in the table.
2. `gate` equal to `"merged"` and `target` equal to `"working-tree"` do
   not appear together.
3. Whenever `preview` is `true`, `gate` is `"review"` and `target` is
   `"working-tree"`.
4. `topology` equal to `"single-tree"` and a present `provided-base` do
   not appear together.

For a valid `check-configuration`:

- **Comparison mode (`base-comparison`):** when `topology` is
  `"single-tree"`, no base comparison applies (`"none"`). When
  `topology` is `"two-tree"`, a check run with `gate` equal to `"merged"`
  uses default-branch mode (`"default-branch"`), and a check run with
  `gate` equal to `"review"` or a plain check uses branch-change mode
  (`"branch-change"`).
- **Checked tree `H` (`tree`):** when `target` is `"commit"`, `H` is the
  tree (`commit-file`) of the checked `commit`. When `target` is
  `"working-tree"` and `preview` is `false`, `H` is the tree
  (`working-tree-file`) of the checked `working-tree`. When `preview` is
  `true`, `H` is the tree (`commit-file`) of the `head-commit` of the
  checked `working-tree` when that working tree has a head commit.
- **Base tree `B` (`tree`):** when `topology` is `"two-tree"`, `B` is
  the base tree resolved by `base-comparison` for the run's comparison
  mode and optional `provided-base`. When `topology` is `"single-tree"`,
  no base tree `B` exists.

#### Check parameter bindings

@term check-parameter-binding@r1
@cites {
    approval#{approval-kinds@r1, persons@r1},
    changes#default-branch-name@r1,
    documents#file-readers@r1,
    identifiers#external-namespaces@r1,
    junit#{import@r1, isolate-tree-evidence@r1, runner-profiles@r1},
    lifecycle#historical-paths@r1,
    object-store#{give-store-objects@r1, tree-object-store@r1},
    ontology#{
        approval-state@r1, effective-supersedes-edge@r1,
        object-withdrawal@r1, parameter@r1, retired-item@r1, tree@r1,
    },
    vectors#vector-files@r1,
    #{
        check-configuration@r1, enabled-plugins@r1, tier-overrides@r1,
        warn-only@r1,
    },
}

For a valid `check-configuration` and valid bindings of
`enabled-plugins` (`P`), `tier-overrides`, and `warn-only`, the
`parameter` bindings of the cited designs and object store validity for
a check run follow these rules:

- **Always-on core parameters:**
  - `external-namespaces` is required and is valid when it meets
    `identifiers#external-namespaces`.
  - `file-readers` is required and is valid when it meets
    `documents#file-readers` and is valid for checked tree `H` (when `H`
    exists) and, in `"two-tree"` topology when base tree `B` exists, is
    also valid for `B`. One binding of `file-readers` applies to both
    `H` and `B`; a binding invalid for `B` makes the run's parameters
    invalid.
  - `default-branch-name` is required when comparison mode
    (`check-configuration`) is `"branch-change"` and `provided-base` is
    absent, and is valid when it meets `changes#default-branch-name`.
    Otherwise (when comparison mode is `"default-branch"` or `"none"`,
    or when `provided-base` is present), `default-branch-name` is not
    required and the program ignores any supplied binding without
    failing validation.
  - `historical-paths` is optional (default empty path set when
    unbound), is validated against `lifecycle#historical-paths` whenever
    bound, and always applies during filtering even when `"lifecycle"`
    is absent from `P`.
- **Parameters of built-in plugins:**
  - When `"approval"` is in `P`, `approval-kinds` is required and
    `persons` is optional (validated against `approval#approval-kinds`
    and `approval#persons` when bound). When `"approval"` is absent from
    `P`:
    - `approval-kinds` is waived;
    - the program ignores any supplied bindings for `approval-kinds` and
      `persons` without failing validation;
    - `persons` acts as unbound, so every accepted `core` `"void"`
      record counts under `object-withdrawal`; and
    - every declared item counts as `"approved"` (`approval-state`) for
      `effective-supersedes-edge` and `retired-item`.
  - When `"junit"` is in `P`, `runner-profiles` is required (validated
    against `junit#runner-profiles`). Only JUnit `import` inputs given
    for `H` count, and no `import` is ever given for `B`
    (`isolate-tree-evidence`). When `"junit"` is absent from `P`,
    `runner-profiles` is waived, and the program ignores any supplied
    binding for `runner-profiles` and any supplied JUnit `import` inputs
    without failing validation.
  - When `"vectors"` is in `P`, `vector-files` is optional (default
    empty set, validated against `vectors#vector-files` when bound).
    When `"vectors"` is absent from `P`, the program ignores any
    supplied binding for `vector-files` without failing validation.
- **Object store validity:** whenever checked tree `H` exists,
  `tree-object-store` validity applies to `H` (and to `B` in
  `"two-tree"` topology) regardless of `P`; an invalid object store ends
  the run under `give-store-objects`.

A check run's parameter bindings are **valid for the run** when
`enabled-plugins`, `tier-overrides`, `warn-only`, every required
always-on core parameter, every bound optional always-on core parameter
that these rules do not ignore, every required parameter of each plugin
in `P`, and every bound optional parameter of each plugin in `P` meet
their schemas.

#### Base resolution

@atom base-resolution@r1
@cites {
    changes#{
        base-comparison@r1, commit@r1, default-branch-commit@r1,
        head-commit@r1, merge-base@r1, shallow-commit@r1,
        working-tree@r1,
    },
    #{check-configuration@r1, preview-uncommitted-work@r1},
}

For a valid `check-configuration` and a git repository (with its checked
`commit` or `working-tree`), let `h` be the checked `commit`, or the
`head-commit` of the checked `working-tree` when that working tree has a
head commit, and let `d` be the `default-branch-commit` when one exists.
Let `UW` hold when `preview` is `true` and `preview-uncommitted-work`
holds for the checked `working-tree`.

Evaluating these cases in order assigns the `status` of the first case
that holds, together with its `recovery` codes and (when `status` is
`"ready"`) its `base-tree` classification:

1. **`"invalid-explicit-base"`** (`recovery`: `[]`): `topology` is
   `"two-tree"` and `provided-base` is present and is either not a valid
   object name or names a git object held by the repository that is not
   a `commit` object (`base-comparison`).
2. **`"missing-head-commit"`**: `preview` is `true` and `h` does not
   exist, when either:
   - `topology` is `"two-tree"` (`recovery`:
     `["create-initial-commit", "rerun-single-tree"]`); or
   - `topology` is `"single-tree"` and `UW` does not hold (`recovery`:
     `["create-initial-commit"]`).
3. **`"preview-uncommitted-only"`** (`recovery`: `[]`): `preview` is
   `true`, `topology` is `"single-tree"`, `h` does not exist, and `UW`
   holds.
4. **`"absent-explicit-base"`** (`recovery`:
   `["fetch-commit", "pass-explicit-base"]`): `topology` is `"two-tree"`,
   `provided-base` is a valid object name, and the repository holds no
   git object under that object name (`base-comparison`).
5. **`"multiple-merge-bases"`** (`recovery`:
   `["pass-explicit-base", "rerun-single-tree"]`): `topology` is
   `"two-tree"`, comparison mode is `"branch-change"`, `provided-base`
   is absent, `h` exists, `d` exists, and `h` and `d` have two or more
   `merge-base`s.
6. **`"automatic-missing-base"`**: `topology` is `"two-tree"`,
   `provided-base` is absent, and one of these three conditions holds:
   - comparison mode is `"branch-change"`, `target` is `"working-tree"`,
     and `h` does not exist (`recovery`: `["create-initial-commit",
     "pass-explicit-base", "rerun-single-tree"]`);
   - comparison mode is `"branch-change"`, `h` exists, and either `d`
     does not exist or `h` and `d` have zero `merge-base`s (`recovery`:
     `["fetch-base-history", "pass-explicit-base",
     "rerun-single-tree"]`); or
   - comparison mode is `"default-branch"` and `h` is a
     `shallow-commit` (`recovery`: `["fetch-base-history",
     "pass-explicit-base", "rerun-single-tree"]`).
7. **`"ready"`** (`recovery`: `[]`): none of cases 1 through 6 holds,
   with `base-tree` equal to:
   - `"none"` when `topology` is `"single-tree"`;
   - `"provided"` when `topology` is `"two-tree"` and `provided-base` is
     present;
   - `"change-base"` when `topology` is `"two-tree"`, comparison mode is
     `"branch-change"`, and `provided-base` is absent;
   - `"first-parent"` when `topology` is `"two-tree"`, comparison mode
     is `"default-branch"`, `provided-base` is absent, and non-shallow
     `h` has one or more parents; or
   - `"empty-tree"` when `topology` is `"two-tree"`, comparison mode is
     `"default-branch"`, `provided-base` is absent, and non-shallow `h`
     has zero parents.

Each recovery code names one action that a person can take:

| recovery code | user recovery guidance |
|---|---|
| `create-initial-commit` | create an initial commit in the repository |
| `fetch-base-history` | fetch base history with git |
| `fetch-commit` | fetch the absent base commit with git |
| `pass-explicit-base` | provide a base commit that the repository holds |
| `rerun-single-tree` | rerun the check in explicit single-tree mode |

#### Check graph

@term check-graph@r1
@cites {
    approval#{
        give-approval-findings@r1, give-judgment-check-findings@r1,
        give-subject-states@r1,
    },
    changes#head-commit@r1,
    dataflow#{
        graph-descriptor@r1, report-record@r1, reserved-sink-name@r1,
        slot-name@r1, valid-graph@r1,
    },
    documents#{
        give-canonical-objects@r1, give-containment@r1,
        give-declared-items@r1, give-edges@r1, give-extern-directives@r1,
        give-file-findings@r1, give-read-files@r1, give-sites@r1,
        give-tests@r1, give-tree-findings@r1,
    },
    findings#finding-id@r1,
    junit#{
        give-evidence-findings@r1, give-test-outcomes@r1, import@r1,
        isolate-tree-evidence@r1, report-file@r1,
    },
    lifecycle#{
        give-cycle-findings@r1, give-deleted-decision-findings@r1,
        give-retired-findings@r1, give-successors@r1,
        historical-paths@r1,
    },
    object-store#{
        accepted-record@r1, give-store-check-findings@r1,
        give-store-objects@r1, report-uncommitted-statements@r1,
        tree-object-store@r1,
    },
    revisions#{give-needs-revision-findings@r1, give-suspect-findings@r1},
    vectors#{
        give-form-pin-findings@r1, give-retired-form-findings@r1,
        give-unverified-vector-findings@r1, give-vector-file-findings@r1,
        give-vector-files@r1,
    },
    #{
        accepted-ack-line@r1, check-configuration@r1,
        check-parameter-binding@r1, enabled-plugins@r1,
        give-untraced-findings@r1,
    },
}

An **analysis** is a named part of a check run implemented by one or
more nodes of the run's `graph-descriptor`. For a valid
`check-configuration`, a valid binding `P` of `enabled-plugins`, and a
boolean `has-head-commit` (relevant only when `target` is
`"working-tree"`; a `"commit"` target always checks a commit), assembly
before the graph runs determines the registered tree source slots
(`slot-name`) and the active analyses of the run's `graph-descriptor`.

**Registered source slots (`slot-name`):**

- **Preview without a head commit** (`preview` is `true` and
  `has-head-commit` is `false`): zero tree source slots (`[]`) are
  registered, zero analyses (`[]`) are active, and no `graph-descriptor`
  runs.
- **All other runs:**
  - `head`: bound to checked tree `H` (`check-configuration`).
  - `base`: bound to base tree `B` when `topology` is `"two-tree"`;
    absent when `topology` is `"single-tree"`.
  - `head-commit`: the `head-commit` slot is bound to the tree of the
    working tree's `head-commit` when `target` is `"working-tree"`,
    `preview` is `false`, and `has-head-commit` is `true`; absent
    otherwise.
  - When `"junit"` is in `P`, the run also registers one JUnit
    report-file slot (a valid `slot-name` distinct from `head`, `base`,
    and `head-commit`) for each `report-file` of the JUnit `import`
    inputs.

**Active analyses:**

Every active analysis receives the run's `check-configuration` and the
parameter bindings of the run (`check-parameter-binding`). Except on a
preview without a head commit, the active analyses are the analyses in
this table whose activation condition holds (inactive two-tree,
uncommitted-store, and disabled-plugin analyses are omitted before the
graph runs):

| analysis | activation condition | behavior |
|---|---|---|
| `check-documents` | always | evaluates `give-read-files`, `give-file-findings`, `give-tests`, `give-declared-items`, `give-containment`, `give-sites`, `give-canonical-objects`, `give-edges`, `give-extern-directives`, and `give-tree-findings` on `head` (and `base` in `"two-tree"` topology), producing the nine document finding classes and accepted `@ack` lines (`accepted-ack-line`) of `head` |
| `check-store` | always | validates `tree-object-store` on `head` (and `base` in `"two-tree"` topology) via `give-store-objects` and runs `give-store-check-findings` (`accepted-record`): single-tree `"void"` acceptance on `head` in `"single-tree"` topology, or `altered-store-file`, `withdrawn-store-file`, and two-tree `"void"` acceptance comparing `head` against `base` in `"two-tree"` topology, following `check-parameter-binding` when `"approval"` is absent from `P` |
| `check-suspect` | always | runs `give-suspect-findings` on `head` |
| `check-untraced` | always | runs `give-untraced-findings` on `head` |
| `check-filter` | always | filters raw findings through `@ack` evaluation, `historical-paths` suppression, and gate tiers, routing retained findings onto terminal sink `finding` (`reserved-sink-name`) |
| `check-needs-revision` | `topology` is `"two-tree"` | runs `give-needs-revision-findings` comparing `head` against `base` |
| `check-uncommitted-store` | `target` is `"working-tree"` and `preview` is `false` | runs `report-uncommitted-statements` on `head` against the `head-commit` slot (when present) and emits a `report-record` (`kind: "uncommitted-store"`, `tree: "head"`) onto terminal sink `report` when `report-uncommitted-statements` requires a notice |
| `approval-check` | `"approval"` in `P` | runs `give-subject-states`, `give-judgment-check-findings`, and `give-approval-findings` on `head` |
| `lifecycle-cycles` | `"lifecycle"` in `P` | runs `give-cycle-findings` on `head` |
| `lifecycle-retired` | `"lifecycle"` in `P` | runs `give-successors` and `give-retired-findings` on `head` |
| `lifecycle-deleted-decisions` | `"lifecycle"` in `P` and `topology` is `"two-tree"` | runs `give-deleted-decision-findings` comparing `head` against `base` |
| `junit-check` | `"junit"` in `P` | runs `give-test-outcomes` and `give-evidence-findings` strictly on `head` (`isolate-tree-evidence`) |
| `vectors-check` | `"vectors"` in `P` | runs `give-vector-files`, `give-vector-file-findings`, `give-form-pin-findings`, `give-retired-form-findings` (using retirement status under `check-parameter-binding` even when `"lifecycle"` is absent from `P`), and `give-unverified-vector-findings` (emitting zero `unverified-vector` findings when `"junit"` is absent from `P`) on `head` |

**The findings of `H`** are the findings produced by the active analyses
of the check run for checked tree `H` (and for `H` against `B` in
`"two-tree"` topology), deduplicated by `finding-id`.

**Structural invariants:**

- Every node that produces findings routes those findings through the
  nodes that implement `check-filter`, and only nodes that implement
  `check-filter` include `finding` (`reserved-sink-name`) in `outputs`.
- No node includes `store-write` (`reserved-sink-name`) in `outputs`.
- The assembled `graph-descriptor` meets `valid-graph`.

@example This valid concrete
[graph descriptor](sinter:dataflow#graph-descriptor@r1) meets
[valid-graph](sinter:dataflow#valid-graph@r1) (using
[node descriptors](sinter:dataflow#node-descriptor@r1) and
[stream kinds](sinter:dataflow#stream-kind@r1)) for a two-tree commit
review with all four built-in plugins enabled, illustrating an acyclic
split of approval and retirement (`approval-states`,
`compute-retirement`, and `approval-findings`), optional inputs
(`approval-states` and `test-outcomes`), the built-in
[active-streams](sinter:dataflow#metadata-stream-name@r1) stream as a
required input, and finding routing onto terminal sink
[finding](sinter:dataflow#reserved-sink-name@r1) (the internal node and
stream names below are illustrative rather than normative):

```json
{
  "nodes": [
    {"name": "approval-findings", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["approval-states", "declared-items", "edges", "retirement"], "role": "transform"},
    {"name": "approval-states", "optional-inputs": [], "outputs": ["approval-states", "raw-findings"], "required-inputs": ["declared-items", "store-objects"], "role": "transform"},
    {"name": "check-filter", "optional-inputs": [], "outputs": ["finding"], "required-inputs": ["acks", "active-streams", "declared-items", "edges", "raw-findings"], "role": "transform"},
    {"name": "check-needs-revision", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["declared-items"], "role": "transform"},
    {"name": "check-store", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["active-streams", "store-objects"], "role": "transform"},
    {"name": "check-suspect", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["declared-items", "edges", "examples", "sites", "tests"], "role": "transform"},
    {"name": "check-untraced", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["declared-items", "edges", "retirement"], "role": "transform"},
    {"name": "compute-retirement", "optional-inputs": ["approval-states"], "outputs": ["retirement"], "required-inputs": ["active-streams", "declared-items", "edges"], "role": "transform"},
    {"name": "discover-trees", "optional-inputs": [], "outputs": ["tree-paths"], "required-inputs": [], "role": "host-reader"},
    {"name": "junit-findings", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["edges", "test-outcomes", "tests"], "role": "transform"},
    {"name": "junit-outcomes", "optional-inputs": [], "outputs": ["test-outcomes"], "required-inputs": ["file-contents", "tests"], "role": "transform"},
    {"name": "lifecycle-cycles", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["declared-items", "edges"], "role": "transform"},
    {"name": "lifecycle-deleted-decisions", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["declared-items"], "role": "transform"},
    {"name": "lifecycle-retired", "optional-inputs": [], "outputs": ["raw-findings"], "required-inputs": ["declared-items", "edges", "examples", "retirement", "sites", "tests"], "role": "transform"},
    {"name": "read-documents", "optional-inputs": [], "outputs": ["acks", "declared-items", "edges", "examples", "raw-findings", "sites", "tests"], "required-inputs": ["file-contents"], "role": "transform"},
    {"name": "read-files", "optional-inputs": [], "outputs": ["file-contents"], "required-inputs": ["read-intents"], "role": "host-reader"},
    {"name": "read-store", "optional-inputs": [], "outputs": ["store-objects"], "required-inputs": ["file-contents", "tree-paths"], "role": "transform"},
    {"name": "select-core-files", "optional-inputs": [], "outputs": ["read-intents"], "required-inputs": ["tree-paths"], "role": "transform"},
    {"name": "select-junit-reports", "optional-inputs": [], "outputs": ["read-intents"], "required-inputs": [], "role": "transform"},
    {"name": "select-vector-files", "optional-inputs": [], "outputs": ["read-intents"], "required-inputs": ["tree-paths"], "role": "transform"},
    {"name": "vectors-check", "optional-inputs": ["test-outcomes"], "outputs": ["raw-findings"], "required-inputs": ["active-streams", "declared-items", "edges", "file-contents", "retirement", "tree-paths"], "role": "transform"}
  ],
  "sources": [],
  "streams": {
    "acks": "json-value",
    "approval-states": "json-value",
    "declared-items": "json-value",
    "edges": "json-value",
    "examples": "json-value",
    "file-contents": "file-content",
    "raw-findings": "finding",
    "read-intents": "read-intent",
    "retirement": "json-value",
    "sites": "json-value",
    "store-objects": "canonical-object",
    "test-outcomes": "json-value",
    "tests": "json-value",
    "tree-paths": "json-value"
  }
}
```

### Assembling a check graph

@req assemble-check-graph@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    dataflow#{graph-descriptor@r1, validate-graph@r1},
    #{
        check-configuration@r1, check-graph@r1,
        check-parameter-binding@r1, enabled-plugins@r1,
        tier-overrides@r1, warn-only@r1,
    },
}

When a conforming program assembles a check run from a candidate
`check-configuration`, candidate bindings of `enabled-plugins`,
`tier-overrides`, and `warn-only`, and the parameter bindings of the
cited designs:

- When the candidate `check-configuration` is invalid or the parameter
  bindings are not valid for the run (`check-parameter-binding`), the
  program must end the run, report the invalid input
  (`reject-invalid-inputs`), return no `graph-descriptor` and no other
  result, and write nothing durable.
- When the candidate `check-configuration` and parameter bindings are
  valid for the run and the run is not a preview without a head commit,
  the program must assemble a `graph-descriptor` meeting `check-graph`
  for that configuration, `enabled-plugins`, and `has-head-commit`
  state, with the registered tree source slots and active analyses of
  `check-graph`, validated as `"valid"` under `validate-graph`.
- When the candidate `check-configuration` and parameter bindings are
  valid for the run and the run is a preview without a head commit, the
  program must register zero tree source slots, activate zero analyses,
  and run no `graph-descriptor`.
- When the program returns the comparison mode, the registered tree
  source slots, or the active analyses of a run, the program must return
  the values that `check-configuration` and `check-graph` give.

### Reporting missing base prerequisites

@req report-missing-base@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1, report@r1,
        report-missing-parts@r1,
    },
    dataflow#report-record@r1,
    #{
        base-resolution@r1, check-configuration@r1, check-graph@r1,
    },
}

When a conforming program resolves repository prerequisites for a valid
`check-configuration` under `base-resolution`:

- When `status` is `"invalid-explicit-base"`, the program must end the
  run under `reject-invalid-inputs`, returning a conformance `report`
  identifying the invalid provided base commit, returning no findings
  and no check outcome, and writing nothing durable.
- When `status` is `"absent-explicit-base"`, `"automatic-missing-base"`,
  `"multiple-merge-bases"`, or `"missing-head-commit"`, the program must
  end the run under `report-missing-parts`, returning no findings and no
  check outcome, writing nothing durable, and returning a conformance
  `report` that identifies the missing prerequisite and advises each
  recovery action listed for that `status` in `base-resolution` as an
  alternative.
- When `status` is `"preview-uncommitted-only"`, the program must run no
  check graph (`check-graph`), return one `report-record`
  (`kind: "uncommitted-work"`, `tree: "head"`), return zero findings,
  and return outcome `"blocks"`.
- When `status` is `"ready"`, the program must proceed with the resolved
  `base-tree` and the assembled `check-graph`.
- When a read after base resolution finds that a needed git object is
  absent, the program must end the run under `report-missing-parts`.

### Keeping checks read-only

@req keep-check-read-only@r1
@cites {
    changes#{
        follow-no-working-tree-links@r1,
        gain-no-repository-privileges@r1, keep-refs-unchanged@r1,
        keep-working-tree-files-unchanged@r1,
        perform-no-remote-transfers@r1, run-no-configured-programs@r1,
    },
    conformance#{conforming-program@r1, safety-obligation@r1},
    dataflow#{
        reserved-sink-name@r1, run-graph@r1, start-no-node-processes@r1,
    },
    files#{
        avoid-blocking-on-special-files@r1, follow-no-symbolic-links@r1,
        gain-no-privileges@r1, keep-directory-trees-unchanged@r1,
    },
    #check-graph@r1,
}

When a conforming program runs a check (`check-graph`), the program must
not include `store-write` (`reserved-sink-name`) in `outputs` of any
node, must supply no target working tree to `run-graph`, and must obey
`perform-no-remote-transfers`, `keep-working-tree-files-unchanged`,
`keep-refs-unchanged`, `follow-no-working-tree-links`,
`run-no-configured-programs`, `gain-no-repository-privileges`,
`follow-no-symbolic-links`, `avoid-blocking-on-special-files`,
`keep-directory-trees-unchanged`, `gain-no-privileges`, and
`start-no-node-processes` (`safety-obligation`).

During a check, a conforming program must create, modify, and delete no
file of the checked working tree, including inside `.sinter/` and
`.sinter/local/` (`safety-obligation`).

### Test vectors

Test vectors for the `graph-assembly` specification live in
[`checks.test-vectors.jsonl`](checks.test-vectors.jsonl) as a
[test-vector set](sinter:data-forms#test-vector-set@r1). Groups
`graph-assembly` and `missing-base` omit `needs`.

#### Graph-assembly vectors

@schema graph-assembly-vector@r1
@cites {
    data-forms#{
        group-schema@r1, json-value@r1, test-vector-set@r1,
        vector-line@r1, vector-meaning@r1,
    },
    text#code-point-order@r1,
    #{
        assemble-check-graph@r1, check-configuration@r1, check-graph@r1,
        check-parameter-binding@r1, enabled-plugins@r1,
        tier-overrides@r1, warn-only@r1,
    },
}

`graph-assembly-vector` is a `group-schema` for group `graph-assembly`
in [`checks.test-vectors.jsonl`](checks.test-vectors.jsonl) (a
`test-vector-set`) and tests `assemble-check-graph`. Each line is a
`vector-line` whose meaning follows `vector-meaning`. Each JSON object
in `input` and `values` holds only the members listed in this table.

| field | type | meaning |
|---|---|---|
| `input.topology` | string | candidate `topology` (`"two-tree"`, `"single-tree"`, or invalid string) |
| `input.target` | string | candidate `target` (`"commit"`, `"working-tree"`, or invalid string) |
| `input.preview` | boolean | candidate `preview` flag |
| `input.gate` | string (optional) | candidate `gate` (`"review"`, `"merged"`, or invalid string); absent for a plain check |
| `input.has-explicit-base` | boolean (optional) | `true` when `provided-base` is present (`false` when absent) |
| `input.has-head-commit` | boolean (optional) | present only when `input.target` is `"working-tree"`: whether the working tree has a head commit (`true` when omitted) |
| `input.enabled-plugins` | array of strings | candidate binding of `enabled-plugins` |
| `input.tier-overrides` | array of objects (optional) | candidate binding of `tier-overrides` (`[]` when absent); each object holds `gate`, `class`, and `tier` strings |
| `input.warn-only` | `json-value` (optional) | candidate binding of `warn-only` (`false` when absent) |
| `input.parameters` | object (optional) | map from any subset of `["external-namespaces", "file-readers-head", "file-readers-base", "default-branch-name", "historical-paths", "approval-kinds", "persons", "runner-profiles", "vector-files"]` to `"valid"`, `"invalid"`, or `"unbound"`; any omitted key defaults to `"valid"`. `file-readers-head` gives the schema validity of `file-readers` (checked always) and its head-tree validity (checked when checked tree `H` exists); `file-readers-base` gives its base-tree validity (checked only when `topology` is `"two-tree"` and `B` exists, where `"unbound"` and `"invalid"` both fail) |
| `result` | string | `"valid"` when `check-configuration` and the parameter bindings of the run (`check-parameter-binding`) are valid, `"invalid"` otherwise |
| `values.comparison-mode` | string (optional) | `"branch-change"`, `"default-branch"`, or `"none"` when `result` is `"valid"`; absent (`values` is `{}`) when `result` is `"invalid"` |
| `values.source-slots` | array of strings (optional) | sorted (`code-point-order`) registered tree source slots among `"base"`, `"head"`, and `"head-commit"` when `result` is `"valid"` (`[]` on a preview without a head commit); absent when `result` is `"invalid"` |
| `values.analyses` | array of strings (optional) | sorted (`code-point-order`) active analysis names of `check-graph` when `result` is `"valid"` (`[]` on a preview without a head commit); absent when `result` is `"invalid"` |

@example These vectors for
[assemble-check-graph](sinter:#assemble-check-graph@r1) show a
single-tree preview without a head commit and an invalid `merged` gate
on a working tree ([vector-line](sinter:data-forms#vector-line@r1)):

```jsonl
{"form":"#graph-assembly-vector@r1","group":"graph-assembly","input":{"enabled-plugins":["approval","lifecycle"],"gate":"review","has-head-commit":false,"preview":true,"target":"working-tree","topology":"single-tree"},"note":"single-tree preview without a head commit registers no source slot and activates no analysis","result":"valid","values":{"analyses":[],"comparison-mode":"none","source-slots":[]}}
{"form":"#graph-assembly-vector@r1","group":"graph-assembly","input":{"enabled-plugins":[],"gate":"merged","preview":false,"target":"working-tree","topology":"two-tree"},"note":"merged gate on working-tree is invalid in two-tree topology","result":"invalid","values":{}}
```

#### Missing-base vectors

@schema missing-base-vector@r1
@cites {
    data-forms#{
        group-schema@r1, test-vector-set@r1, vector-line@r1,
        vector-meaning@r1,
    },
    text#code-point-order@r1,
    #{
        base-resolution@r1, check-configuration@r1,
        preview-uncommitted-work@r1, report-missing-base@r1,
    },
}

`missing-base-vector` is a `group-schema` for group `missing-base` in
[`checks.test-vectors.jsonl`](checks.test-vectors.jsonl) (a
`test-vector-set`) and tests `report-missing-base`. Each line is a
`vector-line` whose meaning follows `vector-meaning`. Every input
satisfies all four validity conditions of `check-configuration`. Each
JSON object in `input` and `values` holds only the members listed in
this table.

| field | type | meaning |
|---|---|---|
| `input.topology` | string | `"two-tree"` or `"single-tree"` |
| `input.target` | string | `"commit"` or `"working-tree"` |
| `input.preview` | boolean | `preview` flag |
| `input.gate` | string (optional) | `"review"` or `"merged"`; absent for a plain check |
| `input.explicit-base` | string (optional) | `"present"` (the repository holds a commit under the name), `"absent"` (the repository holds no object under a valid name), or `"invalid"` (not a valid object name or not a commit); omitted when no base commit is provided |
| `input.has-head-commit` | boolean (optional) | present only when `input.target` is `"working-tree"`: whether the working tree has a `head-commit` (`true` when omitted) |
| `input.shallow-head` | boolean (optional) | whether the checked commit is a `shallow-commit` (`false` when omitted) |
| `input.head-parents` | integer (`>= 0`, optional) | parent count of a non-shallow checked commit (`1` when omitted) |
| `input.default-branch-present` | boolean (optional) | whether a `default-branch-commit` exists (`true` when omitted) |
| `input.merge-base-count` | integer (`>= 0`, optional) | count of `merge-base`s when the head commit and the default-branch commit exist (`1` when omitted) |
| `input.uncommitted-work` | boolean (optional) | whether `preview-uncommitted-work` holds on the working tree (`false` when omitted) |
| `result` | string | `status` of `base-resolution`: `"ready"`, `"preview-uncommitted-only"`, `"invalid-explicit-base"`, `"missing-head-commit"`, `"absent-explicit-base"`, `"automatic-missing-base"`, or `"multiple-merge-bases"` |
| `values.recovery` | array of strings | recovery action codes from `base-resolution`, sorted in `code-point-order` (`[]` when none) |
| `values.base-tree` | string (optional) | `"provided"`, `"change-base"`, `"first-parent"`, `"empty-tree"`, or `"none"`; present when and only when `result` is `"ready"` |

@example These vectors for
[report-missing-base](sinter:#report-missing-base@r1) show an absent
provided base commit and a single-tree preview without a head commit
when [preview uncommitted work](sinter:#preview-uncommitted-work@r1)
holds ([base-resolution](sinter:#base-resolution@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```jsonl
{"form":"#missing-base-vector@r1","group":"missing-base","input":{"explicit-base":"absent","gate":"review","preview":false,"target":"commit","topology":"two-tree"},"note":"absent explicit base commit advises fetching or passing a present base","result":"absent-explicit-base","values":{"recovery":["fetch-commit","pass-explicit-base"]}}
{"form":"#missing-base-vector@r1","group":"missing-base","input":{"gate":"review","has-head-commit":false,"preview":true,"target":"working-tree","topology":"single-tree","uncommitted-work":true},"note":"single-tree preview without head commit and with uncommitted work blocks with uncommitted-work report","result":"preview-uncommitted-only","values":{"recovery":[]}}
```

## Traceability completeness

@spec traceability@r1

Traceability checks report each active requirement that lacks an
implementation or test edge.

### Definitions

#### Untraced findings

@atom untraced-finding@r1
@cites {
    approval#{approval-kinds@r1, in-force-item@r1, persons@r1},
    documents#{
        file-readers@r1, item-file@r1, origin@r1, slice-location@r1,
        tree-edge@r1, tree-finding@r1,
    },
    findings#location@r1,
    identifiers#{
        declaration@r1, external-namespaces@r1, tag-line-text@r1,
    },
    lifecycle#{historical-file@r1, historical-paths@r1},
    object-store#tree-object-store@r1,
    ontology#{
        declared-item@r1, edge@r1, item-name@r1, parameter@r1,
        retired-item@r1, satisfies-edge@r1, tree@r1, verifies-edge@r1,
    },
    #{check-parameter-binding@r1, enabled-plugins@r1},
}

This atom applies to a `tree` `T` whose `tree-object-store` is valid and
whose `parameter` bindings are valid for the run
(`check-parameter-binding`): `file-readers`, `external-namespaces`,
`enabled-plugins`, and optional `historical-paths` (bound to `HP`, or
the empty path set when unbound). When `"approval"` is in
`enabled-plugins`, `approval-kinds` and optional `persons` are valid,
and whether a `declared-item` of `T` is in force follows `in-force-item`.
When `"approval"` is absent from `enabled-plugins`, whether a
`declared-item` of `T` is in force follows `retired-item` under the
disabled-plugin rules of `check-parameter-binding`.

A `tree-edge` `e` of `T` **counts** for a `declared-item` `r` of `T` of
the kind `req` when all four of these conditions hold:

1. `e` is a `satisfies` edge that fits `satisfies-edge`, or `e` is a
   `verifies` edge that fits `verifies-edge` (`edge`).
2. The cited item of `e` in `T` is `r` (a suspect pinned edge still
   counts).
3. The file of `e` in `T` is not a `historical-file` of `T` under `HP`.
4. When the source of `e` is a `declared-item`, that source is in force
   in `T`.

Under these inputs, `T` has one `tree-finding` (not ackable, class
`untraced`) for each `item-name` `n` such that at least one
`declared-item` `r` of `T` meets all three of these conditions:

- `r` is of the kind `req`, has `item-name` `n`, and is in force in `T`;
- the file (`item-file`) of `r` is not a `historical-file` of `T` under
  `HP`; and
- `r` has no counting `satisfies` edge in `T` or has no counting
  `verifies` edge in `T`.

The subject of that finding is the `item-name` `n`. When `T` holds
exactly one `declared-item` (`item-file`, of any kind) whose `item-name`
equals `n`, the `location` of that finding is the `slice-location` of
the `origin` slice of the `tag-line-text` of the `declaration` of that
declared item in its file; when two or more declared items of `T` share
`item-name` `n`, that finding has no location.

### Returning `untraced` findings

@req give-untraced-findings@r1
@cites {
    conformance#{
        conforming-program@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    documents#{file-readers@r1, tree-finding@r1},
    identifiers#external-namespaces@r1,
    lifecycle#historical-paths@r1,
    object-store#tree-object-store@r1,
    ontology#{finding-class@r1, parameter@r1, tree@r1},
    #{
        check-parameter-binding@r1, enabled-plugins@r1,
        untraced-finding@r1,
    },
}

For a `tree` `T` whose `tree-object-store` is valid and valid
`parameter` bindings for the run (`check-parameter-binding`,
`file-readers`, `external-namespaces`, `enabled-plugins`, and optional
`historical-paths`), when a conforming program returns the findings of
the `finding-class` `untraced` of `T`, the program must return each
`untraced-finding` (`tree-finding`) of `T` once and must return no other
finding of the class `untraced` for `T`
(`give-results-over-canonical-objects`, `read-defined-encodings`).

### Test vectors

@schema untraced-vector@r1
@cites {
    data-forms#{
        group-schema@r1, index@r1, json-value@r1, test-vector-set@r1,
        vector-line@r1, vector-meaning@r1,
    },
    documents#read-file@r1,
    files#{path@r1, path-set@r1},
    ontology#{declared-item@r1, edge@r1, item-name@r1, tree@r1},
    text#code-point-order@r1,
    #{give-untraced-findings@r1, untraced-finding@r1},
}

`untraced-vector` is a `group-schema` for group `untraced` in
[`checks.test-vectors.jsonl`](checks.test-vectors.jsonl) (a
`test-vector-set`) and tests `give-untraced-findings`. Each line is a
`vector-line` whose meaning follows `vector-meaning`, omitting `needs`
and `result`. Each `json-value` object in `input` and `values` holds
only the members listed in this table.

| field | type | meaning |
|---|---|---|
| `input.historical-paths` | array of strings | valid `path-set` binding of `historical-paths` (`[]` for the empty set) |
| `input.items[]` | array of objects | `declared-item`s of the `tree`, indexed from `1` (`index`) |
| `input.items[].name` | string | `item-name` of the declared item |
| `input.items[].kind` | string | `"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`, `"term"`, or `"decision"` |
| `input.items[].in-force` | boolean | `true` when in force, `false` when retired |
| `input.items[].path` | string | valid `path` of the readable file (`read-file`) holding the declaration (its path does not start with `.sinter/`) |
| `input.items[].line` | integer (`>= 1`) | 1-based line number of the declaration tag line |
| `input.items[].column` | integer (`>= 1`) | 1-based column of the declaration tag line |
| `input.edges[]` | array of objects | citation edges (`edge`) of the tree |
| `input.edges[].kind` | string | `"cites"`, `"satisfies"`, `"verifies"`, `"refines"`, or `"supersedes"` |
| `input.edges[].fits` | boolean | `true` when the edge fits its kind, `false` otherwise |
| `input.edges[].suspect` | boolean (optional) | `true` when the edge is a suspect pin (`false` when absent) |
| `input.edges[].source-kind` | string | `"declared"`, `"example"`, `"test"`, `"site"`, or `"none"` |
| `input.edges[].source-in-force` | boolean (optional) | present when, and only when, `source-kind` is `"declared"`: `true` when the source declared item is in force |
| `input.edges[].cited` | integer (`>= 1`, optional) | 1-based `index` in `input.items` (between `1` and the length of `input.items`) of the cited item; absent when the edge has no cited item |
| `input.edges[].path` | string | valid `path` of the file of the edge |
| `values.findings[]` | array of objects | all `untraced-finding` entries of the tree, sorted in `code-point-order` of `subject` |
| `values.findings[].subject` | string | `item-name` subject |
| `values.findings[].location` | object (optional) | `{"path": string, "line": integer, "column": integer}` when exactly one item in `input.items` has `name` equal to `subject`; absent when two or more items share that `name` |

@example These vectors for
[give-untraced-findings](sinter:#give-untraced-findings@r1) show suspect
pinned edges ([suspect-finding](sinter:revisions#suspect-finding@r1))
counting toward traceability and a duplicate item name emitting a
locationless finding ([untraced-finding](sinter:#untraced-finding@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```jsonl
{"form":"#untraced-vector@r1","group":"untraced","input":{"edges":[{"cited":1,"fits":true,"kind":"satisfies","path":"src/auth.py","source-kind":"site","suspect":true},{"cited":1,"fits":true,"kind":"verifies","path":"test/test_auth.py","source-kind":"test","suspect":true}],"historical-paths":[],"items":[{"column":1,"in-force":true,"kind":"req","line":5,"name":"pinned-req","path":"docs/spec.md"}]},"note":"suspect pinned satisfies and verifies edges still count toward traceability","values":{"findings":[]}}
{"form":"#untraced-vector@r1","group":"untraced","input":{"edges":[{"fits":true,"kind":"satisfies","path":"src/a.py","source-kind":"site"}],"historical-paths":[],"items":[{"column":1,"in-force":true,"kind":"req","line":4,"name":"dup-name","path":"docs/a.md"},{"column":1,"in-force":true,"kind":"spec","line":9,"name":"dup-name","path":"docs/b.md"}]},"note":"duplicate item name across declarations produces locationless untraced finding","values":{"findings":[{"subject":"dup-name"}]}}
```

## Acknowledgments, filtering, and check outcomes

@spec filtering-and-outcomes@r1

Finding filtering transforms the raw findings of a check run into the
emitted findings and check outcome.

### Definitions

#### Accepted `@ack` line

@term accepted-ack-line@r1
@cites {
    documents#{
        accepted-input@r1, example-block@r1, file-line@r1,
        file-readers@r1, item-part@r1, origin@r1, origin-position@r1,
        read-file@r1, unreadable-file@r1,
    },
    identifiers#{
        ack-line@r1, directive@r1, external-namespaces@r1,
        line-result@r1, tag-line-text@r1,
    },
    ontology#tree@r1,
}

For a `tree` `H`, a binding of `file-readers` valid for `H`, and a valid
binding of `external-namespaces`, an **accepted `@ack` line** of `H` is
an `accepted-input` (`line-result` equal to `"valid"`) of a readable
file (`read-file`, `unreadable-file`) of `H` that meets both of these
conditions:

1. The `accepted-input` is an `@ack` line (`directive`, matching
   `ack-line`).
2. No `file-line` of the `tag-line-text` of that line belongs to any
   `example-block` of that file.

Each accepted `@ack` line carries its `ack-class`, `subject`, and
`hash-prefix` (`ack-line`), its readable file, its `origin` slice and
`origin-position`, and the target in which its `tag-line-text` stands
(`item-part`).

@example An `@ack` line written inside an
[example block](sinter:documents#example-block@r1) illustrating directive
syntax is example prose, not an accepted `@ack` line, and produces no
[stale-ack](sinter:#stale-ack-finding@r1) finding.

#### Live `@ack` line

@term live-ack-line@r1
@cites {
    documents#{
        canonical-object@r1, example-block@r1, item-part@r1,
    },
    findings#ackable-finding@r1,
    identifiers#{
        ack-line@r1, citation@r1, citation-entry@r1, inline-citation@r1,
    },
    lifecycle#retired-finding@r1,
    ontology#{content-hash@r1, declared-item@r1, tree@r1},
    #{
        accepted-ack-line@r1, built-in-finding-class@r1,
        enabled-plugins@r1,
    },
}

Under a valid binding `P` of `enabled-plugins`, an `accepted-ack-line`
`a` of checked `tree` `H` whose `ack-class` does not belong to a
disabled built-in plugin (`built-in-finding-class`) is a **live `@ack`
line matching** an `ackable` finding `f` (`ackable-finding`) of `H` when
all four of these conditions hold:

1. `a` stands (`item-part`) in a `declared-item` `d` of `H` (not an
   `example-block`, a test, a site, or no item).
2. The `hash-prefix` (`ack-line`) of `a` is a prefix of the
   `content-hash` of the `canonical-object` of `d` in `H`.
3. The `ack-class` of `a` is `retired`, and `f` is an `ackable`
   `retired-finding` of `H` whose edge source has canonical object equal
   to the `canonical-object` of `d`.
4. The `subject` of `a` equals either the `citation-entry` text of an
   accepted `citation` (outside every `example-block`) standing in `d`
   (`item-part`) that produces `f`'s canonical edge, or the target
   (after `sinter:`) of an accepted `inline-citation` standing in `d`
   that produces `f`'s canonical edge.

An `accepted-ack-line` `a` is a **live `@ack` line** when `a` is a live
`@ack` line matching at least one `ackable` finding of `H`.

#### Acknowledged finding

@term acknowledged-finding@r1
@cites {
    findings#ackable-finding@r1,
    ontology#tree@r1,
    #{
        check-graph@r1, live-ack-line@r1, tier-overrides@r1,
        warn-only@r1,
    },
}

An **acknowledged finding** of checked `tree` `H` is an `ackable`
finding (`ackable-finding`) among the findings of `H` (`check-graph`,
evaluated before gate tiers, `tier-overrides`, `warn-only`, or `strict`)
that is matched by at least one `live-ack-line` of `H`.

#### Stale-ack findings

@atom stale-ack-finding@r1
@cites {
    documents#{
        origin@r1, origin-position@r1, position-subject@r1,
        slice-location@r1, tree-finding@r1,
    },
    findings#location@r1,
    identifiers#{ack-line@r1, tag-line-text@r1},
    ontology#tree@r1,
    #{
        accepted-ack-line@r1, built-in-finding-class@r1,
        enabled-plugins@r1, live-ack-line@r1,
    },
}

Under a valid binding `P` of `enabled-plugins`, checked `tree` `H` has
one `tree-finding` (not ackable, class `stale-ack`) for each
`accepted-ack-line` `a` of `H` that meets both of these conditions:

1. The `ack-class` (`ack-line`) of `a` does not belong to a disabled
   built-in plugin under `P` (`built-in-finding-class`).
2. `a` is not a `live-ack-line` of `H`.

The subject of that finding is the `position-subject` of the
`origin-position` of the `tag-line-text` of `a`. The `location` of that
finding is the `slice-location` of the `origin` slice of the
`tag-line-text` of `a` in its file.

#### Historical-suppressed finding

@term historical-suppressed-finding@r1
@cites {
    files#path@r1,
    findings#{finding-part@r1, location@r1},
    lifecycle#{historical-file@r1, historical-paths@r1},
    ontology#tree@r1,
    #{
        acknowledged-finding@r1, check-graph@r1, enabled-plugins@r1,
        stale-ack-finding@r1,
    },
}

Under a valid binding `HP` of `historical-paths` (empty path set when
unbound), let `F` be the findings of checked `tree` `H` (`check-graph`)
remaining after removing every `acknowledged-finding` and adding every
`stale-ack-finding`. A **historical-suppressed finding** of `H` is a
finding (`finding-part`) in `F` that has a `location` whose valid `path`
is a `historical-file` of `H` under `HP`.

A finding with no `location` is never a historical-suppressed finding.
This suppression applies whenever `historical-paths` is bound, even when
`"lifecycle"` is absent from `enabled-plugins`.

#### Effective tier

@term effective-tier@r1
@cites {
    ontology#finding-class@r1,
    #{
        built-in-finding-class@r1, check-configuration@r1,
        tier-overrides@r1, warn-only@r1,
    },
}

For a gated `check-configuration` (`gate` equal to `"review"` or
`"merged"`), a built-in `finding-class` `c` (`built-in-finding-class`),
a valid binding `W` of `warn-only`, and a valid binding `O` of
`tier-overrides`, the **effective tier** of `c` at `gate` is:

1. When `O` contains an entry for `(gate, c)`, that entry's tier
   (`"off"`, `"warn"`, or `"block"`), taking precedence over both the
   built-in tier and `W`.
2. Otherwise, let `t` be the built-in tier of `c` for `gate` in
   `built-in-finding-class`: when `W` is `true` and `t` is `"block"`,
   the effective tier is `"warn"`; otherwise, the effective tier is `t`.

#### Check outcome

@atom check-outcome@r1
@cites {
    conformance#resource-limit@r1,
    dataflow#{finding-record@r1, graph-execution@r1},
    #{
        accepted-ack-line@r1, acknowledged-finding@r1,
        built-in-finding-class@r1, check-configuration@r1,
        check-graph@r1, effective-tier@r1, enabled-plugins@r1,
        historical-suppressed-finding@r1, live-ack-line@r1,
        preview-uncommitted-work@r1, stale-ack-finding@r1,
        tier-overrides@r1, warn-only@r1,
    },
}

On a completed check run with no run fault (`graph-execution`) and no
stop at a `resource-limit`, the five **preview non-blocking classes**
are `untraced`, `unverified-vector`, `awaiting-approval`,
`unapproved-req`, and `statement-conflict`.

Five declarative filter stages over the findings of `H` (`check-graph`)
determine the emitted findings (`finding-record`) and one of two **check
outcomes**, `"does-not-block"` or `"blocks"`:

1. **Active `@ack` lines:** the active `@ack` lines are every
   `accepted-ack-line` of `H` whose `ack-class` does not belong to a
   disabled built-in plugin under `enabled-plugins`
   (`built-in-finding-class`). Excluded lines produce no
   `stale-ack-finding`.
2. **`@ack` liveness before tiers:** each active `@ack` line is
   evaluated against `H`'s ackable findings (`live-ack-line`) before
   applying `tier-overrides`, `"off"`, `warn-only`, or `strict`.
3. **Post-acknowledgment findings:** the post-acknowledgment findings
   are the findings of `H` excluding every `acknowledged-finding`,
   together with one `stale-ack-finding` for each active `@ack` line
   that is not a `live-ack-line`.
4. **Post-historical findings:** the post-historical findings are the
   post-acknowledgment findings excluding every
   `historical-suppressed-finding` (including any `stale-ack-finding`
   whose location path is a historical file).
5. **Emitted findings and outcome:**
   - **Plain check (`gate` absent, `check-configuration`):** `warn-only`
     and `tier-overrides` do not apply, and the emitted findings are all
     post-historical findings. The check outcome is `"blocks"` when
     `strict` is `true` and at least one finding is emitted; otherwise,
     `"does-not-block"`.
   - **Gated non-preview check (`gate` in `{"review", "merged"}`,
     `preview` is `false`):** the emitted findings are the
     post-historical findings whose `effective-tier` for `gate` is not
     `"off"`. The check outcome is `"blocks"` when at least one emitted
     finding has effective tier `"block"`, or when `strict` is `true`
     and at least one finding is emitted; otherwise, `"does-not-block"`.
   - **Preview (`gate` is `"review"`, `target` is `"working-tree"`,
     `preview` is `true`):** the emitted findings are the
     post-historical findings whose `effective-tier` for `"review"` is
     not `"off"`. Findings in the five preview non-blocking classes
     remain emitted (unless their effective `"review"` tier is `"off"`)
     and never cause `"blocks"`, even when overridden to `"block"` or
     when `strict` is `true`. The check outcome is `"blocks"` when
     `preview-uncommitted-work` holds, when any emitted finding outside
     the five preview non-blocking classes has effective `"review"` tier
     `"block"`, or when `strict` is `true` and at least one emitted
     finding has a class outside those five classes; otherwise,
     `"does-not-block"`.

### Filtering check findings and returning outcomes

@req filter-check-findings@r1
@cites {
    conformance#{conforming-program@r1, resource-limit@r1},
    dataflow#{
        evaluate-finding-sink@r1, finding-record@r1, graph-execution@r1,
        report-record@r1, run-graph@r1,
    },
    object-store#report-uncommitted-statements@r1,
    #{
        acknowledged-finding@r1, check-configuration@r1, check-graph@r1,
        check-outcome@r1, check-parameter-binding@r1, effective-tier@r1,
        historical-suppressed-finding@r1, preview-uncommitted-work@r1,
    },
}

When a conforming program runs a valid check (`check-configuration`,
`check-parameter-binding`, `check-graph`, `run-graph`) and no run fault
(`graph-execution`) or stop at a `resource-limit` occurs:

- The program must emit onto the terminal `finding` sink
  (`evaluate-finding-sink`) exactly the `finding-record`s retained by
  Stage 5 of `check-outcome`, omitting every `acknowledged-finding`,
  every `historical-suppressed-finding`, and every finding with
  `effective-tier` equal to `"off"`.
- When a conforming program returns the acknowledged findings
  (`acknowledged-finding`), the historical-suppressed findings
  (`historical-suppressed-finding`), or the `effective-tier` of each
  emitted finding, the program must return the values that
  `check-outcome` gives.
- On a working-tree check with `preview` equal to `false`, the program
  must emit onto the terminal `report` sink a `report-record` with
  `kind` equal to `"uncommitted-store"` and `tree` equal to `"head"`
  when, and only when, `report-uncommitted-statements` requires a
  notice; on a commit check or on a preview, the program must emit no
  `"uncommitted-store"` report record.
- On a preview, the program must return, alongside the results of the
  check graph, one `report-record` with `kind` equal to
  `"uncommitted-work"` and `tree` equal to `"head"` when, and only when,
  `preview-uncommitted-work` holds.
- The program must return the `check-outcome` (`"does-not-block"` or
  `"blocks"`).

### Never passing a stopped check

@req never-pass-stopped-check@r1
@cites {
    conformance#{
        conforming-program@r1, end-runs-at-limits@r1, resource-limit@r1,
        safety-obligation@r1,
    },
    dataflow#graph-execution@r1,
    #check-outcome@r1,
}

A conforming program must never return `"does-not-block"`
(`check-outcome`) from a check in which a run fault (`graph-execution`)
or a stop at a `resource-limit` (`end-runs-at-limits`) occurs
(`safety-obligation`).

### Test vectors

@schema filter-vector@r1
@cites {
    data-forms#{
        group-schema@r1, test-vector-set@r1, vector-line@r1,
        vector-meaning@r1,
    },
    documents#{edge-finding-subject@r1, position-subject@r1},
    files#{path@r1, path-set@r1},
    identifiers#ack-line@r1,
    ontology#{content-hash@r1, content-id@r1},
    text#code-point-order@r1,
    #{
        accepted-ack-line@r1, acknowledged-finding@r1,
        built-in-finding-class@r1, check-outcome@r1, effective-tier@r1,
        enabled-plugins@r1, filter-check-findings@r1,
        historical-suppressed-finding@r1, preview-uncommitted-work@r1,
        stale-ack-finding@r1, tier-overrides@r1, warn-only@r1,
    },
}

`filter-vector` is a `group-schema` for group `filter` in
[`checks.test-vectors.jsonl`](checks.test-vectors.jsonl) (a
`test-vector-set`) and tests `filter-check-findings`. Each line is a
`vector-line` whose meaning follows `vector-meaning`, omitting `needs`.
Each JSON object in `input` and `values` holds only the members listed
in this table.

| field | type | meaning |
|---|---|---|
| `input.gate` | string (optional) | `"review"` or `"merged"`; absent for a plain check |
| `input.preview` | boolean (optional) | `preview` flag (`false` when absent; when `true`, `gate` is `"review"`) |
| `input.strict` | boolean (optional) | `strict` flag (`false` when absent) |
| `input.warn-only` | boolean (optional) | valid binding of `warn-only` (`false` when absent) |
| `input.enabled-plugins` | array of strings | valid binding of `enabled-plugins` |
| `input.tier-overrides` | array of objects (optional) | valid binding of `tier-overrides` (`[]` when absent); each object holds `gate`, `class`, and `tier` |
| `input.historical-paths` | array of strings (optional) | valid `path-set` binding of `historical-paths` (`[]` when absent) |
| `input.working-tree-changes[]` | array of objects (optional) | non-ignored working-tree or index changes for `preview` (`[]` when absent); each object holds `path` (valid `path`) and `kind` (`"untracked"`, `"staged"`, or `"modified"`) |
| `input.declared-items[]` | array of objects (optional) | declared items of `H` (`[]` when absent) with distinct `id` strings (`content-id` equal to `<kind>:<first 32 hex digits of hash>`), 64-hex `hash` strings (`content-hash`), and `citations[]` arrays of `{"target": string, "edge-subject": string}` mapping written citation-entry texts or inline-citation targets standing in that item to canonical edge finding subjects (`edge-finding-subject`: `<source-content-id> <edge-kind> <target-content-id>`) |
| `input.acks[]` | array of objects (optional) | `accepted-ack-line`s of `H` outside `example-block`s (`[]` when absent) at distinct `(path, line, column)` positions; each object holds `class` (matching `ack-class` of `ack-line`), `subject` (matching `subject` of `ack-line`), `hash-prefix` (8 to 64 lowercase hex digits), `path` (valid `path`), `line` (`>= 1`), `column` (`>= 1`), `owner-kind` (`"declared"`, `"test"`, `"site"`, or `"none"`), and optional `owner-id` (present when, and only when, `owner-kind` is `"declared"`, matching an `id` in `input.declared-items[]`) |
| `input.raw-findings[]` | array of objects | raw findings of `H` holding distinct `(class, subject)` pairs with `class` in `built-in-finding-class` other than `"stale-ack"`; each object holds `class`, `subject` (matching `edge-finding-subject` whenever `class` is `"retired"` and `ackable` is `true`), `ackable` (boolean), optional `path` (valid `path` of `location.path`, absent when locationless), and optional `source-id` (required and matching an `id` in `input.declared-items[]` when `class` is `"retired"` and `ackable` is `true`; optional and matching an `id` in `input.declared-items[]` when `class` is `"retired"` and `ackable` is `false`; absent for all other classes) |
| `result` | string | `check-outcome`: `"does-not-block"` or `"blocks"` |
| `values.acknowledged[]` | array of objects | `{"class": string, "subject": string}` for each `acknowledged-finding`, sorted in `code-point-order` of `class` then `subject` |
| `values.historical-suppressed[]` | array of objects | `{"class": string, "subject": string}` for each `historical-suppressed-finding`, sorted in `code-point-order` of `class` then `subject` |
| `values.findings[]` | array of objects | emitted findings after Stage 5 (including emitted `stale-ack-finding`s whose `subject` is `<path>@L<line>C<column>` per `position-subject`), sorted in `code-point-order` of `class` then `subject`, each holding `class`, `subject`, and (on gated checks including previews) `tier` equal to `effective-tier` (`"warn"` or `"block"`) |
| `values.uncommitted-work-report` | boolean | `true` when `preview` is `true` and `preview-uncommitted-work` holds, `false` otherwise |

@example These vectors for
[filter-check-findings](sinter:#filter-check-findings@r1) show
[live `@ack` line](sinter:#live-ack-line@r1) evaluation before `"off"`
gate tiers and untracked `.sinter/local` entries excluded from
[preview uncommitted work](sinter:#preview-uncommitted-work@r1)
([check-outcome](sinter:#check-outcome@r1),
[vector-line](sinter:data-forms#vector-line@r1)):

```jsonl
{"form":"#filter-vector@r1","group":"filter","input":{"acks":[{"class":"retired","column":1,"hash-prefix":"aaaaaaaa","line":14,"owner-id":"req:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","owner-kind":"declared","path":"docs/spec.md","subject":"#old-item@r1"}],"declared-items":[{"citations":[{"edge-subject":"req:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa cites pin:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","target":"#old-item@r1"}],"hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","id":"req:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}],"enabled-plugins":["lifecycle"],"gate":"review","raw-findings":[{"ackable":true,"class":"retired","path":"docs/spec.md","source-id":"req:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","subject":"req:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa cites pin:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}],"tier-overrides":[{"class":"retired","gate":"review","tier":"off"}]},"note":"ack liveness runs before gate tiers so retired overridden to off does not make live ack stale","result":"does-not-block","values":{"acknowledged":[{"class":"retired","subject":"req:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa cites pin:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}],"findings":[],"historical-suppressed":[],"uncommitted-work-report":false}}
{"form":"#filter-vector@r1","group":"filter","input":{"enabled-plugins":[],"gate":"review","preview":true,"raw-findings":[],"working-tree-changes":[{"kind":"untracked","path":".sinter/local"},{"kind":"untracked","path":".sinter/local/cache.json"}]},"note":"untracked entries at or under .sinter/local do not count as uncommitted work on preview","result":"does-not-block","values":{"acknowledged":[],"findings":[],"historical-suppressed":[],"uncommitted-work-report":false}}
```
