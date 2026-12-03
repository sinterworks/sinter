<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# JUnit test evidence
@design junit@r1
@cites {
    conformance@r1, text@r1, identifiers@r1, files@r1, data-forms@r1,
    ontology@r1, object-store@r1, findings@r1, packs@r1, documents@r1,
    w3c/rec-xml-20081126, rfc/5234, rfc/7405, ecma/262-2025,
}
Conforming programs read JUnit XML report files for a tree, evaluate test outcomes and outcome sources across imports, and return evidence findings for `verifies` edges and ambiguous test results.

A test runner executes the tests of a repository and writes JUnit XML
report files that record test statuses. A caller supplies the report
files from one execution of test runners for a tree together as an
import, with an optional narrowing to resolve ambiguous test results.
The imports supplied for a tree form the evidence for that tree.

A program reads each JUnit XML report file under a named runner profile
holding runner data. That reading produces test results and
result links to test entries from the tree's code files. From those
links, a program derives each test's outcome and its outcome sources,
and returns findings when a tree's evidence shows failing tests, tests
that did not run, or ambiguous test results.

## Parameters

### Runner profiles

@schema runner-profiles@r1
@cites {
    data-forms#toml-value@r1,
    identifiers#segment@r1,
    ontology#parameter@r1,
    text#text@r1,
    #runner-data@r1,
}

A binding of the `parameter` `runner-profiles` is a finite map from
profile names (`text`) to `toml-value` values. A binding can be empty.

A binding meets the schema `runner-profiles` (and is **valid**) when
both of these conditions hold:

1. Every profile name in the map matches `identifiers#segment`.
2. Every value paired with a profile name in the map meets
   `runner-data`.

Otherwise, the binding does not meet the schema `runner-profiles` and is
invalid.

## Definitions

### Runner data

@schema runner-data@r1
@cites {
    ecma/262-2025,
    data-forms#toml-value@r1,
    text#text@r1,
}

**Runner data** is a finite map (such as a TOML table, `toml-value`)
from key names (`text`) to `toml-value` values. The sixteen keys of
runner data, their required `toml-value` kinds and constraints, and
their defaults are:

| key | value kind and constraints | default |
|---|---|---|
| `path` | TOML array of one or more TOML strings | none |
| `anchor` | TOML string `"whole"` or `"tail"` | `"whole"` |
| `prefix` | TOML string `"none"`, `"path"`, or `"directories"` | `"none"` |
| `prefix-separator` | TOML string | none |
| `suite-separator` | TOML string | none |
| `test-separator` | TOML string | none |
| `lead` | TOML array of TOML strings | `[]` |
| `suite-suffixes` | TOML array of TOML strings | `[]` |
| `name-suffixes` | TOML array of TOML strings | `[]` |
| `placeholders` | TOML array of TOML strings, each a valid ECMA-262 2025 RegExp pattern with flag `u` | `[]` |
| `rewrite` | TOML array of TOML arrays, each holding exactly two TOML strings | `[]` |
| `file` | TOML array of TOML strings | `[]` |
| `line` | TOML string | none |
| `line-base` | TOML integer `0` or `1` | `1` |
| `not-run` | TOML array of TOML strings, each containing `=` | `[]` |
| `recognize` | TOML array of TOML strings, each containing no `@` or containing `=` after its first `@` | `[]` |

A string `p` of `placeholders` is valid when `p` alone is a `Pattern`
that `RegExp` of ECMA-262 2025 accepts with flag `u` and no other flag.

A map meets the schema `runner-data` (and is **valid**) when, and only
when, all three of these conditions hold:

1. Every key in the map is one of the sixteen keys in the table.
2. For each key in the map, its paired `toml-value` satisfies the value
   kind and constraints for that key.
3. `path` is a key in the map.

Otherwise, the runner data is invalid.

When runner data is valid, the **value** of each key is determined by
the first matching rule:

1. When the map holds that key, the key's value is the `toml-value`
   paired with that key in the map.
2. When the map does not hold that key and the key has a default in the
   table, the key's value is that default.
3. Otherwise, that key has **no value**.

@example Valid runner data for `vitest` using
[ECMA-262 2025](sinter:ecma/262-2025) RegExp patterns in `placeholders`:

```toml
path = ["name"]
suite-separator = " > "
test-separator = " > "
placeholders = ["%[sdifjoOc]", "[$][A-Za-z_][A-Za-z0-9_.]*"]
file = ["classname"]
recognize = ["testsuites@name=vitest tests"]
```

### Test evidence

@term test-evidence@r1
@cites {
    ontology#{test@r1, tree@r1},
    text#text@r1,
}

**Test evidence** is the record of one execution of test runners on the
code of a `tree`, consisting of the **test results** produced by reading
the report files of that execution. Each test result carries:

- **name:** a `text` naming the reported test case;
- **status:** one of `"pass"`, `"fail"`, `"error"`, or `"skip"`;
- **file (optional):** a `text` naming a source file;
- **line (optional):** a positive integer (`>= 1`); and
- **duration (optional):** a non-negative integer in whole milliseconds.

Each test result of an execution **names** zero or more `test`s of that
tree.

### Report file

@term report-file@r1
@cites {
    text#{byte-sequence@r1, text@r1},
}

A **report file** is a file written by a test runner about the tests
that it ran, such as a JUnit XML file. As an input, a report file holds
three parts:

- **report content:** a `byte-sequence` holding the bytes of the file;
- **report name:** a `text`, such as the path of the file as supplied by
  a caller; and
- **profile name:** a `text`, the name of a runner profile.

### Import

@term import@r1
@cites {
    conformance#input@r1,
    object-store#store-file@r1,
    ontology#{test@r1, tree@r1},
    #{report-file@r1, test-evidence@r1},
}

An **import** is an `input` representing one execution of test runners
(`test-evidence`): the runs of test runners whose report files are
supplied together in that import. That execution runs on the code of one
`tree`, the **tree of the import**, which holds no local file
(`store-file`). An import is **given for a tree** when, and only when,
the tree of the import is that tree without its local files.

An import holds three parts:

- **tree of the import:** that `tree` with no local file;
- **report files:** a sequence of one or more `report-file` values
  written by that execution (the same report content can appear more
  than once in the sequence, such as with two runner profiles), where
  the **number** of a report file is its 1-based position in that
  sequence (1 for the first, increasing by 1 for each following report
  file); and
- **narrowing:** a finite set of triples `(f, n, T)`, where `f` is the
  number of a report file of the import, `n` is a positive integer
  (`>= 1`), and `T` is a `test` of the tree of the import.

When no narrowing is supplied with the import, the narrowing is the
empty set. The narrowing consists solely of the triples supplied with
the import and is not derived from the report files or from the tree.

### Evidence for a tree

@term tree-evidence@r1
@cites {ontology#tree@r1, #import@r1}

The **evidence for a tree** is the multiset of all `import`s given for
that `tree`, counting each import once for each time it is given for
that tree (so the same import can appear more than once). A tree **has
evidence** when, and only when, the evidence for that tree holds at
least one import.

### Report path match

@term report-path-match@r1
@cites {
    files#path@r1,
    text#{character@r1, text@r1},
}

The **path parts** of a `text` are the sequence of texts produced by
these four steps in order:

1. Replace each `\` `character` in the text with `/`.
2. Split the resulting text at each `/` into a sequence of texts.
3. Remove every empty text and every text equal to `.`.
4. Remove every leading `..` (every text equal to `..` that has no text
   other than `..` before it).

A text **matches** a valid `files#path` when, and only when, both of
these conditions hold:

- The text has at least one path part.
- Between the sequence of the text's path parts and the sequence of the
  valid path's path segments (`files#path`), the shorter sequence equals
  the end of the longer sequence.

The **length of the match** is the number of texts in the shorter of
those two sequences.

## Report reading

@spec report-reading@r1

Report reading turns a JUnit XML report file into test results and
result links to test entries using the matching keys of a runner
profile.

### Definitions

#### JUnit XML report

@term junit-report@r1
@cites {
    w3c/rec-xml-20081126,
    text#{byte-sequence@r1, text@r1},
    #report-file@r1,
}

A `byte-sequence` (such as the report content of a `report-file`) is a
**JUnit XML report** when, and only when, all four of these conditions
hold:

1. It is a well-formed XML document as XML 1.0 (Fifth Edition) defines
   one; its `VersionNum`, when present, is `1.` followed by one or more
   ASCII digits.
2. Its encoding is UTF-8 or UTF-16 as Section 4.3.3 of XML 1.0 (Fifth
   Edition) uses those names. A UTF-16 report starts with a byte order
   mark. Any encoding declaration names `UTF-8` or `UTF-16` when
   compared without regard to ASCII letter case, and never a related
   encoding such as `UTF-16LE` or `UTF-16BE`.
3. It contains no document type declaration.
4. Its root element has the name `testsuites` or the name `testsuite`.

These definitions apply to a JUnit XML report:

- The **name of an element** is the `text` written for that element in
  its start tag or empty-element tag. The **name of an attribute** is
  the `text` written for that attribute in its attribute specification.
- A **suite element** is an element named `testsuite` that is the root
  element, is a child of a root element named `testsuites`, or is a
  child of another suite element.
- A **case element** is an element named `testcase` whose parent is a
  suite element.
- The **outer suite elements** of an element are the suite elements of
  which that element is a descendant, ordered from outermost to
  innermost.
- An element **has an attribute** with a name when its start tag or
  empty-element tag holds an attribute specification with that name. The
  **value** of that attribute is its normalized value for an attribute
  of type CDATA under XML 1.0 (Fifth Edition).
- An element **has a child** with a name when at least one child element
  of that element has that name.

@example This [XML 1.0 (Fifth Edition)](sinter:w3c/rec-xml-20081126)
output from pytest is a JUnit XML report with one suite element and two
case elements:

```xml
<?xml version="1.0" encoding="utf-8"?>
<testsuites name="pytest tests">
  <testsuite name="pytest" tests="2" failures="1">
    <testcase classname="tests.test_math.TestAdd" name="test_one" time="0.001"/>
    <testcase classname="tests.test_math.TestAdd" name="test_two" time="0.002">
      <failure message="assert 3 == 4">...</failure>
    </testcase>
  </testsuite>
</testsuites>
```

#### Case result

@term case-result@r1
@cites {
    rfc/5234,
    text#{character@r1, production@r1, text@r1},
    #{
        junit-report@r1, report-path-match@r1, runner-data@r1,
        test-evidence@r1,
    },
}

For a `junit-report` and valid `runner-data`, the **test results**
(`test-evidence`) of the report are one test result for each case
element (`junit-report`), in document order, each carrying these fields:

- **name parts:** the sequence of `text` values yielded by the members
  of `path`, in array order. A member equal to `suites` yields, for each
  outer suite element of the case element in outermost-to-innermost
  order, the value of that outer suite element's `name` attribute. Any
  other member yields the value of the case element's attribute with
  that name. When `path` holds `suites` and an outer suite element lacks
  the attribute `name`, or when the case element lacks the attribute
  named by another member of `path`, the test result has **no name
  parts** (the empty sequence).
- **name:** the test result's name parts joined with one space (U+0020,
  `character`) between each adjacent pair, or the empty text when the
  test result has no name parts.
- **status:** determined by the first matching case:
  1. `"error"` when the case element has a child named `error`;
  2. `"fail"` when the case element has a child named `failure`;
  3. `"skip"` when the case element has a child named `skipped`, or when
     at least one member of `not-run` applies to the case element;
  4. `"pass"` otherwise.
  A member of `not-run` **applies** to a case element when the case
  element has an attribute whose name equals the text before the first
  `=` of that member and whose value equals the text after that first
  `=`.
- **file:** the first `text` yielded by a member of `file`, in array
  order, that has at least one path part (`report-path-match`), or **no
  file** when no member yields such a text:
  - A member starting with `suite:` followed by `a` yields the value of
    attribute `a` on the innermost outer suite element of the case
    element that has attribute `a`.
  - A member starting with `document:` followed by `a` yields the value
    of attribute `a` on the first suite element of the report in
    document order that has attribute `a`.
  - Any other member yields the value of the case element's attribute
    with that name.
  When the target XML element lacks that attribute, the member yields no
  text.
- **line:** when `line` has a value, the case element has an attribute
  with that name, and that attribute's value matches the `production`
  `line-text` writing non-negative base-10 integer `k`: let `b` be the
  value of `line-base`; when `k + 1 - b >= 1`, the line is `k + 1 - b`.
  In every other case, the test result has **no line**.
- **duration:** when the case element has an attribute named `time`
  whose value matches the `production` `duration-text` writing
  non-negative base-10 number `x` of seconds, the duration is the
  greatest integer not exceeding `1000 * x` (in whole milliseconds).
  Otherwise, the test result has **no duration**.

```abnf
line-text      = 1*DIGIT
duration-text  = 1*DIGIT [ "." 1*DIGIT ]
```

#### Test entry

@term test-entry@r1
@cites {
    files#path@r1,
    ontology#test@r1,
    packs#{test-name@r1, test-node@r1},
    text#text@r1,
}

A **test entry** represents one `test` for JUnit report reading and
holds four parts:

- **test entry id:** a `text` identifying the entry;
- **path:** the valid `files#path` of the test's file;
- **kind:** test case or test suite (`test-node`); and
- **name path:** the `test-name` of the test.

#### Name pattern

@term name-pattern@r1
@cites {
    ecma/262-2025,
    data-forms#{index@r1, key-order@r1},
    files#path@r1,
    packs#test-name@r1,
    text#{character@r1, slice@r1, text@r1},
    #{case-result@r1, runner-data@r1, test-entry@r1},
}

For a `test-entry` and valid `runner-data`, each **pattern** is a
sequence of **pattern parts**, where each pattern part is a sequence of
**pattern elements**. Each pattern element is a `character`, a
**placeholder**, or an **affix slot** for one of the keys `lead`,
`suite-suffixes`, or `name-suffixes`. A **part break** separates two
adjacent pattern parts.

These five steps produce the **patterns** of a `test-entry` under valid
`runner-data`:

1. **Rewrite:** For each text piece (`test-name`) of each name in the
   test entry's name path, apply each pair `[a, b]` of `rewrite` in
   array order whose first string `a` is non-empty. Scan the text from
   boundary `0`: repeatedly take the earliest `slice` equal to `a` whose
   start boundary is at or after the end boundary of the preceding
   matched slice (or `0` for the first), replace each matched slice with
   `b`, and pass the resulting text to the next pair.
2. **Placeholders:** Convert each rewritten text piece of length `n`
   into a sequence of pattern elements by scanning from boundary `0` to
   boundary `n`. At boundary `i < n`, consider every non-empty `slice`
   `(i, j)` (`i < j <= n`) whose text matches at least one member `p` of
   `placeholders`: an ECMA-262 2025 RegExp compiled for `^(?:<p>)$` with
   flag `u` and no other flag (where `p` is already valid as
   `Pattern[+UnicodeMode]` under `runner-data`) matches the ECMA-262
   2025 String holding the UTF-16 code-unit sequence (`key-order`) of
   that slice's text, as `RegExp.prototype.test` of ECMA-262 2025
   defines. When at least one such slice exists, choose the longest such
   slice `(i, j)`, emit one placeholder pattern element, and continue at
   boundary `j`; otherwise, emit the `character` at 1-based character
   index `i + 1` as a character pattern element, and continue at
   boundary `i + 1`. Each placeholder piece (`test-name`) of the name
   path becomes one placeholder pattern element. The pattern elements of
   each name in the name path are the pattern elements of its pieces in
   order.
3. **Names:** Let `segments` be the path segments of the test entry's
   valid `files#path`, in order. The **prefix names** are:
   - when `prefix` is `"path"`: every path segment of `segments` except
     the last, in order, followed by the prefix of the last path segment
     before its last `.` when that last `.` lies at a 1-based character
     index greater than `1`, or the whole last path segment otherwise;
   - when `prefix` is `"directories"`: every path segment of `segments`
     except the last, in order; and
   - when `prefix` is `"none"`: the empty sequence.
   The pattern elements of each prefix name are its characters in order.
   The **suite names** are all names of the test entry's name path
   except its last name, in order, and the **own name** is its last
   name.
4. **Join:** Let `m` be the number of prefix names. Produce one pattern
   for `k = 1` when `anchor` is `"whole"`, and one pattern for each
   integer `k` from `1` to `m + 1` when `anchor` is `"tail"`. For a
   given `k`, the pattern's names are prefix names `k` through `m` (none
   when `k = m + 1`), followed by the suite names, followed by the own
   name. Before each name after the first stands a separator:
   - `prefix-separator` when the preceding name is a prefix name and
     this name is a prefix name or a suite name;
   - `suite-separator` when both the preceding name and this name are
     suite names; and
   - `test-separator` when this name is the own name.
   A separator key with no value produces a part break; any other
   separator produces the characters of its string as pattern elements
   in order.
5. **Sequence:** Form the sequence consisting of an affix slot for
   `lead`, followed for each of the pattern's names in order by its
   preceding separator (if any), the pattern elements of that name, and
   an affix slot for `suite-suffixes` after a suite name or an affix
   slot for `name-suffixes` after the own name. Splitting this sequence
   at its part breaks produces the pattern's **pattern parts** in order
   (a sequence with `p` part breaks yields `p + 1` pattern parts, each
   possibly empty).

An **affix pattern** is a `text`. A `text` is an **instance** of an
affix pattern when that text equals the result of replacing each `*` in
the affix pattern with some `text` (including the empty text).

The name parts of a `case-result` **match** a pattern when, and only
when, both of these conditions hold:

1. The number of name parts equals the number of pattern parts in the
   pattern.
2. There exists a choice of a `text` for every pattern element of every
   pattern part—each `character` pattern element taking its own
   character, each placeholder taking any `text` (including the empty
   text), and each affix slot taking either the empty text or an
   instance of a member of that slot's key (`lead`, `suite-suffixes`, or
   `name-suffixes`)—such that for every 1-based `index`, concatenating
   the chosen texts in pattern part `index` equals the name part at that
   same `index`.

@example With `vitest` [runner data](sinter:#runner-data@r1)
(`path = ["name"]`, `suite-separator = " > "`, `test-separator = " > "`,
`file = ["classname"]`, and `placeholders` holding `"%[sdifjoOc]"`),
consider a [test entry](sinter:#test-entry@r1) for
`it.each(...)("each %i + %i = %i", ...)` inside `describe("outer", ...)`
in `src/math.test.ts` (whose [name path](sinter:packs#test-name@r1) is
`outer` then `each %i + %i = %i`) and this case element:

```xml
<testcase classname="src/math.test.ts" name="outer &gt; each 1 + 2 = 3" time="0.001"/>
```

Each `%i` matches `^(?:%[sdifjoOc])$` with flag `u` under
[ECMA-262 2025](sinter:ecma/262-2025) and becomes a placeholder,
producing one pattern part (`outer > each <placeholder> + <placeholder>
= <placeholder>`), where `lead`, `suite-suffixes`, and `name-suffixes`
are empty so every affix slot takes only the empty text. That pattern
matches the [case-result](sinter:#case-result@r1)'s single name part
`outer > each 1 + 2 = 3`.

#### JUnit recognition

@atom junit-recognition@r1
@cites {
    text#{byte-sequence@r1, character@r1, text@r1},
    #{junit-report@r1, runner-data@r1},
}

This atom applies to a report content (`byte-sequence`) and valid
`runner-data`. JUnit recognition tests whether a report content fits a
runner profile. Report reading does not use `recognize`.

The **JUnit recognition** result is one of two values:

- `"recognized"` when the report content is a `junit-report` and either
  `recognize` is the empty array or at least one member of `recognize`
  applies to the root element of that JUnit XML report;
- `"not recognized"` otherwise.

A member of `recognize` **applies** to the root element under these
rules:

- When the member contains no `@` `character`, it applies when the root
  element's name equals that member.
- When the member contains `@`, it applies when the root element's name
  equals the `text` before the first `@` and the root element has an
  attribute whose name equals the `text` between that first `@` and the
  first `=` after it, with value equal to the `text` after that `=`.

#### JUnit reader result

@term junit-reader-result@r1
@cites {
    files#path@r1,
    text#byte-sequence@r1,
    #{
        case-result@r1, junit-report@r1, name-pattern@r1,
        report-path-match@r1, runner-data@r1, test-entry@r1,
        test-evidence@r1,
    },
}

This term applies to a report content (`byte-sequence`), a finite set of
`test-entry` values with distinct test entry ids, and valid
`runner-data`.

When the report content is not a `junit-report`, the **JUnit reading**
has **reading result** `"unreadable"` and produces no test results and
no result links.

When the report content is a `junit-report`, the **JUnit reading** has
**reading result** `"bound"` and produces:

- the **test results** (`test-evidence`) of the report (`case-result`),
  in document order; and
- the **result links** of the JUnit reading, each pairing one of those
  test results with one of the input `test-entry` values.

A test result with no name parts has no result link. For a test result
with name parts, its result links are determined in two steps:

1. **Path filtering:** Start with all input `test-entry` values as
   candidates. When the test result has a file, keep only the candidates
   whose valid `files#path` that file matches (`report-path-match`). If
   at least one of those kept candidates has a match length equal to the
   number of path parts of that file, keep only the candidates with that
   match length.
2. **Pattern matching:** Produce one result link from the test result to
   each remaining candidate that has at least one pattern
   (`name-pattern`) matched by the test result's name parts.

@example Suppose a [case-result](sinter:#case-result@r1) has file
`pkg/tests/test_utils.py` (three path parts under
[report-path-match](sinter:#report-path-match@r1)) and name `test_load`,
while the input [test entries](sinter:#test-entry@r1) are `test_save` in
`pkg/tests/test_utils.py` (match length 3) and `test_load` in
`tests/test_utils.py` (match length 2). Path filtering keeps only
`pkg/tests/test_utils.py` before
[name-pattern](sinter:#name-pattern@r1) matching runs, so the test
result produces no result link.

#### Report test entry

@term report-test-entry@r1
@cites {
    data-forms#index@r1,
    documents#{
        file-readers@r1, file-test@r1, read-file@r1, unreadable-file@r1,
    },
    files#path@r1,
    ontology#{parameter@r1, tree@r1},
    packs#{file-parse@r1, parse-tree-order@r1, test-name@r1, test-node@r1},
    text#{decimal-numeral@r1, text@r1},
    #{import@r1, test-entry@r1},
}

Under a valid binding of the `parameter` `file-readers`, for an
`import`, consider every readable (`unreadable-file`) code file
(`read-file`) of the `tree` of that import.

For each such code file at valid `files#path` `p`, take the `test-node`
values produced by the `file-parse` of that code file's text with its
pack (the test nodes defining the `file-test`s of that file), ordered in
`parse-tree-order`. The **report test entries** of that import are, for
each such code file and each such `test-node` at 1-based `index` `n` in
that order, the `test-entry` with test entry id equal to the `text`
formed by `p`, then `#`, then the `decimal-numeral` of `n`, path `p`,
kind equal to the kind of that `test-node` (test case or test suite),
and name path equal to the `test-name` of that `test-node`.

#### Report read result

@atom report-read-result@r1
@cites {
    documents#file-readers@r1,
    ontology#parameter@r1,
    #{
        import@r1, junit-reader-result@r1, report-file@r1,
        report-test-entry@r1, runner-data@r1, runner-profiles@r1,
        test-entry@r1, test-evidence@r1,
    },
}

This atom applies under valid bindings of the `parameter`s
`file-readers` and `runner-profiles`, for a `report-file` of an `import`
whose profile name is a key in `runner-profiles`. A `report-file`
**has a report read result** when this atom applies to it.

The **reading of a report file** is the JUnit reading
(`junit-reader-result`) of the report content of the report file, the
`report-test-entry` set of that import, and the `runner-data` paired
with that report file's profile name in `runner-profiles`. Its
**reading result** is the reading result of that JUnit reading
(`"bound"` or `"unreadable"`). When the reading result is `"bound"`, its
**test results** (`test-evidence`) and **result links** are those of
that JUnit reading; when `"unreadable"`, it produces no test results and
no result links.

A **result link** of a reading of a report file is any pair of a test
result and a `test-entry` produced by that reading when its reading
result is `"bound"`.

### Recognizing JUnit reports

@req recognize-junit-reports@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    text#byte-sequence@r1,
    #{junit-recognition@r1, runner-data@r1},
}

When a conforming program recognizes a report content (`byte-sequence`)
under a candidate `runner-data` map:

- When the map meets `runner-data`, the program must return the
  `junit-recognition` result (`"recognized"` or `"not recognized"`).
- When the map does not meet `runner-data`, the program must return
  neither `"recognized"` nor `"not recognized"`
  (`reject-invalid-inputs`).

### Reading report files

@req read-report-file@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    documents#file-readers@r1,
    identifiers#external-namespaces@r1,
    ontology#parameter@r1,
    text#byte-sequence@r1,
    #{
        import@r1, junit-reader-result@r1, report-file@r1,
        report-read-result@r1, runner-data@r1, runner-profiles@r1,
        test-entry@r1, test-evidence@r1,
    },
}

When a conforming program reads a `report-file` of an `import` with
bindings of the `parameter`s `file-readers`, `external-namespaces`, and
`runner-profiles`:

- When `file-readers` is invalid, `external-namespaces` is invalid,
  `runner-profiles` is invalid, or the report file's profile name is
  not a key in `runner-profiles`, the program must end the run, report
  the invalid input (`reject-invalid-inputs`), return no reading result,
  no test results, no result links, and no other result of that run, and
  write nothing durable.
- Otherwise, when returning the reading result of that reading of the
  report file, the program must return the `report-read-result` reading
  result (`"bound"` or `"unreadable"`).
- When that reading result is `"bound"` and the program returns the test
  results (`test-evidence`) of that reading, the program must return
  each test result of that `report-read-result` once, in order, with its
  name, its status, and its file, line, and duration when present.
- When that reading result is `"bound"` and the program returns the
  result links of that reading, the program must return each result link
  of that `report-read-result` once.
- When that reading result is `"unreadable"`, the program must return no
  test results and no result links for that reading.

When a conforming program performs a JUnit reading of a report content
(`byte-sequence`) against a finite set of `test-entry` values with
distinct test entry ids under a candidate `runner-data` map:

- When the map does not meet `runner-data`, the program must return no
  reading result, no test results, and no result links
  (`reject-invalid-inputs`).
- When the map meets `runner-data`, the program must return the
  `junit-reader-result` reading result (`"bound"` or `"unreadable"`).
  When that reading result is `"bound"`, the program must return each
  test result of that JUnit reading once, in order (with its name, its
  status, and its file, line, and duration when present), and each
  result link of that JUnit reading once. When that reading result is
  `"unreadable"`, the program must return no test results and no result
  links.

### Reading only report content

@req read-only-report-content@r1
@cites {
    w3c/rec-xml-20081126,
    conformance#{conforming-program@r1, safety-obligation@r1},
    text#byte-sequence@r1,
    #{junit-reader-result@r1, junit-recognition@r1},
}

In any `junit-recognition` or JUnit reading (`junit-reader-result`) of a
report content (`byte-sequence`), a conforming program must read the XML
document solely from the bytes of that report content and must never
read any external file or network resource named by that report content.

### Ending report readings

@req end-report-readings@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    #{
        junit-reader-result@r1, junit-recognition@r1,
        report-read-result@r1,
    },
}

A conforming program must end every `junit-recognition`, every JUnit
reading (`junit-reader-result`), and every reading of a report file
(`report-read-result`) that it starts.

### Test vectors

Test vectors for `report-reading` live in
[junit.test-vectors.jsonl](junit.test-vectors.jsonl) as a test-vector
set under [test-vectors](sinter:data-forms#test-vectors@r1). Neither
group uses `needs`.

#### Recognition vectors

@schema recognition-vector@r1
@cites {
    data-forms#{
        group-schema@r1, hex-text@r1, json-value@r1, toml-value@r1,
        vector-line@r1, vector-meaning@r1,
    },
    text#{byte-sequence@r1, utf-8-text@r1, valid-utf-8@r1},
    #{
        junit-recognition@r1, recognize-junit-reports@r1,
        runner-data@r1,
    },
}

`recognition-vector` is a `group-schema` for group `recognitions` and
tests `recognize-junit-reports`. Each line is a `vector-line` whose
meaning follows `vector-meaning`. In each vector, each `toml-value` in
`input.runner` appears as a `json-value` of the same kind (string,
boolean, integer, array, or object for a table).

| field | type | meaning |
|---|---|---|
| `input.runner` | object | candidate `runner-data` map (`toml-value` table) |
| `input.report` | string or `{"bytes": string}` | report content (`byte-sequence`): its `utf-8-text` when `valid-utf-8`, or `{"bytes": <hex-text>}` otherwise |
| `result` | string (optional) | `"recognized"` or `"not recognized"` (`junit-recognition`) when `input.runner` meets `runner-data`; absent when `input.runner` is invalid |
| `values` | object | always `{}`; when `result` is present, represents no additional output; when `result` is absent, represents reporting that the runner data is invalid and where, while returning neither `"recognized"` nor `"not recognized"` |

@example Sample lines testing
[recognize-junit-reports](sinter:#recognize-junit-reports@r1) with
[junit-recognition](sinter:#junit-recognition@r1) and
[runner-data](sinter:#runner-data@r1) on a recognized report and on
invalid runner data ([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#recognition-vector@r1","group":"recognitions","input":{"report":"<testsuites name=\"vitest tests\"><testsuite name=\"a\"/></testsuites>","runner":{"path":["name"],"recognize":["testsuites@name=vitest tests"]}},"note":"the attribute name of the root element has the value that the member gives","result":"recognized","values":{}}
{"form":"#recognition-vector@r1","group":"recognitions","input":{"report":"<testsuite/>","runner":{"path":[]}},"note":"path is the empty array","values":{}}
```

#### Reading vectors

@schema reading-vector@r1
@cites {
    data-forms#{
        group-schema@r1, hex-text@r1, index@r1, json-value@r1,
        toml-value@r1, vector-line@r1, vector-meaning@r1,
    },
    files#path@r1,
    packs#test-name@r1,
    text#{
        byte-sequence@r1, code-point-order@r1, text@r1, utf-8-text@r1,
        valid-utf-8@r1,
    },
    #{
        case-result@r1, junit-reader-result@r1, read-report-file@r1,
        runner-data@r1, test-entry@r1, test-evidence@r1,
    },
}

`reading-vector` is a `group-schema` for group `readings` and tests
`read-report-file` for a JUnit reading. Each line is a `vector-line`
whose meaning follows `vector-meaning`. In each vector, each
`toml-value` in `input.runner` appears as a `json-value` of the same
kind (string, boolean, integer, array, or object for a table).

| field | type | meaning |
|---|---|---|
| `input.runner` | object | candidate `runner-data` map (`toml-value` table) |
| `input.report` | string or `{"bytes": string}` | report content (`byte-sequence`): its `utf-8-text` when `valid-utf-8`, or `{"bytes": <hex-text>}` otherwise |
| `input.tests[]` | array of objects | `test-entry` values with distinct `id` values (no duplicate `id`), sorted in `code-point-order` of `id` |
| `input.tests[].id` | string | test entry id (`text`) |
| `input.tests[].path` | string | valid `files#path` of the test entry |
| `input.tests[].suite` | boolean | `true` for test suite; `false` for test case |
| `input.tests[].names` | array of arrays | name path (`test-name`): one array per name in order, holding `{"text": string}` for each text piece and `{"placeholder": string}` for each placeholder |
| `result` | string (optional) | reading result (`"bound"` or `"unreadable"`, `junit-reader-result`) when `input.runner` meets `runner-data`; absent (`values` is `{}`, representing reporting that the runner data is invalid and where, and returning no reading result, no test results, and no result links) when `input.runner` is invalid |
| `values.results[]` | array of objects (optional) | ordered test results (`case-result`, `test-evidence`) when `result` is `"bound"`; absent (`values` is `{}`) when `result` is `"unreadable"` or absent |
| `values.results[].name` | string | `name` of the test result |
| `values.results[].status` | string | `status` of the test result (`"pass"`, `"fail"`, `"error"`, or `"skip"`) |
| `values.results[].file` | string (optional) | `file` of the test result, present only when the test result has a file |
| `values.results[].line` | integer (optional) | `line` of the test result, present only when the test result has a line |
| `values.results[].ms` | integer (optional) | `duration` of the test result in whole milliseconds, present only when the test result has a duration |
| `values.links[]` | array of `[integer, string]` pairs (optional) | result links `[n, id]` pairing the test result at 1-based `index` `n` in `values.results` with the `test-entry` whose test entry id is `id`, sorted by `n` ascending then `code-point-order` of `id`, when `result` is `"bound"`; absent (`values` is `{}`) when `result` is `"unreadable"` or absent |

@example Sample lines testing
[read-report-file](sinter:#read-report-file@r1) with
[junit-reader-result](sinter:#junit-reader-result@r1),
[case-result](sinter:#case-result@r1), and
[runner-data](sinter:#runner-data@r1) on a bound report and on an
unreadable report ([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#reading-vector@r1","group":"readings","input":{"report":"<testsuites name=\"vitest tests\"><testsuite name=\"src/math.test.ts\"><testcase classname=\"src/math.test.ts\" name=\"outer &gt; each 1 + 2 = 3\" time=\"0.001\"/></testsuite></testsuites>","runner":{"file":["classname"],"path":["name"],"placeholders":["%[sdifjoOc]","[$][A-Za-z_][A-Za-z0-9_.]*"],"recognize":["testsuites@name=vitest tests"],"suite-separator":" > ","test-separator":" > "},"tests":[{"id":"src/math.test.ts#1","names":[[{"text":"outer"}]],"path":"src/math.test.ts","suite":true},{"id":"src/math.test.ts#2","names":[[{"text":"outer"}],[{"text":"each %i + %i = %i"}]],"path":"src/math.test.ts","suite":false}]},"note":"each %i becomes a placeholder, and the file matches the path","result":"bound","values":{"links":[[1,"src/math.test.ts#2"]],"results":[{"file":"src/math.test.ts","ms":1,"name":"outer > each 1 + 2 = 3","status":"pass"}]}}
{"form":"#reading-vector@r1","group":"readings","input":{"report":"<testsuite><testcase name=\"a\"></testsuite>","runner":{"path":["name"]},"tests":[]},"note":"not well-formed","result":"unreadable","values":{}}
```

## Test outcomes and sources

@spec outcomes@r1

Outcome evaluation links test results from readings of report files to
tests in a tree, filters those links with any caller-supplied narrowing,
and derives whether each test passed, failed, or did not run in each
import and across the tree's evidence.

### Definitions

#### Enclosed tests

@term enclosed-test@r1
@cites {
    documents#file-test@r1,
    ontology#{test@r1, tree@r1},
    packs#{enclosed-node@r1, node-slice@r1, test-node@r1},
}

In a `tree`, a `test` `T` **encloses** a `test` `U` (and `U` is an
**enclosed test** of `T`) when, and only when, `U` lies in the file of
`T` (`file-test`) and the `test-node` of `T`, whose `node-slice` is the
code of `T`, is one of the test suites that enclose (`test-node`) the
`test-node` of `U`. A `test` `U` of the tree is a part of a `test` `T`
of the tree, as `ontology#test` defines enclosing tests, when, and only
when, `T` encloses `U`.

#### Linked tests

@term linked-test@r1
@cites {
    documents#{file-readers@r1, file-test@r1},
    files#path@r1,
    ontology#{test@r1, tree@r1},
    packs#{test-name@r1, test-node@r1},
    #{
        enclosed-test@r1, import@r1, report-file@r1,
        report-path-match@r1, report-read-result@r1, runner-profiles@r1,
        test-entry@r1, test-evidence@r1,
    },
}

Under valid bindings of `file-readers` and `runner-profiles`, for an
`import` in which each `report-file` has a report read result
(`report-read-result`), the **test results of the import** are the test
results of those readings of report files whose reading result is
`"bound"`. The test results of an import are the test results
(`test-evidence`) of the execution of test runners that the import
represents. The **number** of a test result is 1 more than the number of
test results before it in the reading of its report file.

A test result of an import is **linked** to a `test` `T` of the `tree`
of the import when, and only when, all three of these conditions hold:

- the reading of the test result's report file has a result link pairing
  that test result with a `test-entry` whose `path` equals the valid
  `path` of the file of `T` (`file-test`), whose name path is equal
  (`test-name`) to the name of `T`, and whose kind equals the kind of
  the `test-node` of `T`;
- the test result has no file, or has a file that matches
  (`report-path-match`) the valid `path` of the file of `T`; and
- when the `test-node` of `T` is a test suite, `T` encloses
  (`enclosed-test`) at least one test.

#### Import narrowings

@term import-narrowing@r1
@cites {
    documents#file-test@r1,
    ontology#{test@r1, tree@r1},
    packs#{test-name@r1, test-node@r1},
    #{import@r1, linked-test@r1, test-evidence@r1},
}

For an `import` whose test results are defined (`linked-test`), a triple
`(f, n, T)` of the import's narrowing **stands for** the pair `(r, T)`
when the import has a test result `r` whose report file has number `f`
and whose number in the reading of its report file is `n`.

Two tests of a `tree` are **alike** when they lie in the same file
(`file-test`), have equal names (`test-name`), and have `test-node`s of
the same kind (both test cases or both test suites).

The narrowing of an `import` is **valid** when, and only when, all three
of these conditions hold:

- every triple of the narrowing stands for a pair of a test result of
  the import and a test;
- for every such pair `(r, T)`, `r` is linked (`linked-test`) to `T`;
  and
- for every test result `r` that appears in at least one such pair, `r`
  is linked to at least one test that is not alike to any test paired
  with `r` by a triple of the narrowing.

Otherwise, the narrowing is **invalid**.

#### Named tests and ambiguous results

@term named-test@r1
@cites {
    ontology#{test@r1, tree@r1},
    #{
        import@r1, import-narrowing@r1, linked-test@r1, report-file@r1,
        report-read-result@r1, test-evidence@r1, tree-evidence@r1,
    },
}

For an `import` whose narrowing is valid (`import-narrowing`) and in
which each `report-file` has a report read result
(`report-read-result`), a test result `r` of that import **names** a
`test` `T` of the `tree` of that import (as `test-evidence` uses
"names") when, and only when, both of these conditions hold:

- `r` is linked (`linked-test`) to `T`; and
- the narrowing of the import has no triple that stands for
  (`import-narrowing`) the pair of `r` and a test alike to `T`.

A test result names no other test.

In an `import` whose narrowing is valid and in which each `report-file`
has a report read result, a `test` `T` of the `tree` **has an ambiguous
result** when some test result of that import names `T` and also names a
test of the tree that is not alike (`import-narrowing`) to `T`.

In the `tree-evidence` for a `tree`, a `test` `T` of the tree **has an
ambiguous result** when `T` has an ambiguous result in at least one
`import` of that evidence.

#### Import outcomes

@atom import-outcome@r1
@cites {
    ontology#{test@r1, tree@r1},
    packs#test-node@r1,
    #{
        enclosed-test@r1, import@r1, import-narrowing@r1,
        linked-test@r1, named-test@r1, report-file@r1,
        report-read-result@r1, test-evidence@r1,
    },
}

For a test result (`test-evidence`):

- status `"pass"` **states that the tests it names passed**;
- status `"fail"` or `"error"` **states that the tests it names
  failed**; and
- status `"skip"` states neither.

By the **suite rule**, the test evidence of the execution represented by
an `import` shows that a `test` `T` enclosing one or more tests
(`enclosed-test`) passed when, and only when, all three of these
conditions hold:

- `T` encloses at least one test whose `test-node` is a test case;
- every test `U` that `T` encloses and whose `test-node` is a test case
  has a test result of the import that names (`named-test`) `U` and
  states that `U` passed; and
- no test result of the import names `T`, or any test that `T` encloses,
  and states that its named tests failed.

For an `import` whose narrowing is valid (`import-narrowing`) and in
which each `report-file` has a report read result
(`report-read-result`), the **outcome in that import** of a `test` `T`
of the `tree` of that import is one of three values:

- `"passed"`:
  - when `T` encloses no test: at least one test result of the import
    names `T` and states that `T` passed, and no test result of the
    import names `T` and states that `T` failed;
  - when `T` encloses one or more tests: the suite rule holds for `T`.
- `"failed"`: otherwise, when at least one test result of the import
  names `T`, or a test that `T` encloses, and states that its named
  tests failed.
- `"not run"`: otherwise.

When the narrowing of an import is invalid or any `report-file` of the
import lacks a report read result, a test has no outcome in that import.

@example Suppose `describe("limits")`
[encloses](sinter:#enclosed-test@r1) `it("small")` and `it("large")`. In
an [import](sinter:#import@r1), `limits` has outcome `"passed"` when
`small` and `large` each have a test result that
[names](sinter:#named-test@r1) that test case with status `"pass"`, and
no test result naming `limits`, `small`, or `large` has status `"fail"`
or `"error"`. `limits` has outcome `"not run"` when no test result names
`large` with status `"pass"` and no test result naming any of the three
has status `"fail"` or `"error"`. `limits` has outcome `"failed"` when
any test result naming `limits`, `small`, or `large` has status `"fail"`
or `"error"`. A [test suite](sinter:packs#test-node@r1) that encloses no
test case—such as a `describe` block enclosing only an empty `describe`
block—never has outcome `"passed"`.

#### Tree outcomes

@atom tree-outcome@r1
@cites {
    ontology#{test@r1, tree@r1},
    #{import@r1, import-outcome@r1, tree-evidence@r1},
}

The **outcome in the evidence for a tree** of a `test` of a `tree` is
one of three values:

- `"passed"` when the test has an `import-outcome` in every `import` of
  the `tree-evidence` and has `import-outcome` `"passed"` in at least
  one `import` of the `tree-evidence`;
- `"failed"` when the test has an `import-outcome` in every `import` of
  the `tree-evidence`, does not have `import-outcome` `"passed"` in any
  `import` of the `tree-evidence`, and has `import-outcome` `"failed"`
  in at least one `import` of the `tree-evidence`; and
- `"not run"` when the test has `import-outcome` `"not run"` in every
  `import` of the `tree-evidence` (including when the `tree-evidence`
  contains zero imports).

Otherwise—when the test lacks an `import-outcome` in at least one
`import` of the `tree-evidence`—the test has no outcome in the
`tree-evidence`.

#### Outcome sources

@term outcome-source@r1
@cites {
    data-forms#hash@r1,
    ontology#{test@r1, tree@r1},
    #{
        enclosed-test@r1, import@r1, import-narrowing@r1,
        import-outcome@r1, linked-test@r1, named-test@r1,
        report-file@r1, report-read-result@r1, test-evidence@r1,
        tree-evidence@r1, tree-outcome@r1,
    },
}

When a `test` `T` of a `tree` has a `tree-outcome` in the
`tree-evidence` for that tree, the **sources of that outcome** are one
source for each occurrence of an `import` in the `tree-evidence` in
which `T` has an `import-outcome`. Each source contains these four
parts:

- for each `report-file` of the import, in import order, the `hash` of
  its report content and the reading result (`"bound"` or
  `"unreadable"`) of its `report-read-result`;
- the `import-outcome` of `T` in that import;
- each triple of the import's narrowing that stands for
  (`import-narrowing`) the pair of a test result and a test that is `T`,
  a test that `T` encloses (`enclosed-test`), or a test alike
  (`import-narrowing`) to `T` or to a test that `T` encloses; and
- the contributing test results (`test-evidence`) of the import, ordered
  by increasing report-file number (`import`) and then by increasing
  test-result number (`linked-test`):
  - when `T`'s `import-outcome` is `"passed"`, each test result of the
    import that names (`named-test`) `T`, or a test that `T` encloses,
    and states that its named tests passed;
  - when `T`'s `import-outcome` is `"failed"`, each test result of the
    import that names `T`, or a test that `T` encloses, and states that
    its named tests failed; and
  - when `T`'s `import-outcome` is `"not run"`, each test result of the
    import that names `T`, or a test that `T` encloses, and has status
    `"skip"`.

Each contributing test result carries the number of its report file, the
`hash` of that report file's report content, and the number, name, and
status of the test result.

### Isolating tree evidence

@req isolate-tree-evidence@r1
@cites {
    conformance#conforming-program@r1,
    ontology#tree@r1,
    #{import@r1, tree-evidence@r1},
}

A conforming program must count an `import` in the `tree-evidence` for a
`tree` only when that import is given for that tree.

### Returning test outcomes and sources

@req give-test-outcomes@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    documents#file-readers@r1,
    identifiers#external-namespaces@r1,
    ontology#{test@r1, tree@r1},
    #{
        import@r1, import-narrowing@r1, import-outcome@r1,
        named-test@r1, outcome-source@r1, report-file@r1,
        report-read-result@r1, runner-profiles@r1, tree-evidence@r1,
        tree-outcome@r1,
    },
}

Given a `tree`, its `tree-evidence`, and bindings of `file-readers`,
`external-namespaces`, and `runner-profiles`:

- When `file-readers`, `external-namespaces`, or `runner-profiles` is
  invalid, when any `import` of the `tree-evidence` has an invalid
  narrowing (`import-narrowing`), or when any `report-file` of any
  `import` of the `tree-evidence` lacks a report read result
  (`report-read-result`), a conforming program must end the run, report
  the invalid input (`reject-invalid-inputs`), return no import outcome,
  no tree outcome, no source, no ambiguous-result status, and no other
  result of that run, and write nothing durable.
- Under valid bindings of `file-readers`, `external-namespaces`, and
  `runner-profiles`, when every `import` of the `tree-evidence` has a
  valid narrowing and a `report-read-result` for each of its
  `report-file`s, when returning the outcome of a `test` `T` of a
  `tree` in an `import` of that tree, a conforming program must return
  `T`'s `import-outcome` (`"passed"`, `"failed"`, or `"not run"`), and
  no other outcome.
- Under valid bindings of `file-readers`, `external-namespaces`, and
  `runner-profiles`, when every `import` of the `tree-evidence` has a
  valid narrowing and a `report-read-result` for each of its
  `report-file`s, when returning the outcome of a `test` `T` of a
  `tree` in the `tree-evidence` for that tree, a conforming program must
  return `T`'s `tree-outcome` (`"passed"`, `"failed"`, or `"not run"`),
  and no other outcome, together with each `outcome-source` of that
  outcome once and no other source, and whether `T` has an ambiguous
  result (`named-test`) in the `tree-evidence`.

### Keeping no import after a read error

@req write-no-import-after-read-error@r1
@cites {
    conformance#{conforming-program@r1, input@r1, safety-obligation@r1},
    files#{directory@r1, directory-tree@r1},
    ontology#tree@r1,
    #import@r1,
}

In a run in which content of a file or a `directory` is a part that an
`input` lacks because a conforming program could not read that content,
the program must keep no `import` of that run for a later run, neither
in the `directory` `.sinter/local/` of the `directory-tree` of any
working `tree` nor anywhere else.

### Test vectors

Test vectors for `outcomes` live in
[junit.test-vectors.jsonl](junit.test-vectors.jsonl) as a test-vector
set under [test-vectors](sinter:data-forms#test-vectors@r1). Group
`outcomes` uses no `needs`.

#### Outcome vectors

@schema outcome-vector@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    data-forms#{
        group-schema@r1, hash@r1, json-value@r1, vector-line@r1,
        vector-meaning@r1,
    },
    documents#file-readers@r1,
    files#path@r1,
    ontology#{test@r1, tree@r1},
    packs#{test-name@r1, test-node@r1},
    #{
        enclosed-test@r1, give-test-outcomes@r1, import@r1,
        import-narrowing@r1, import-outcome@r1, linked-test@r1,
        named-test@r1, outcome-source@r1, report-file@r1,
        report-read-result@r1, runner-profiles@r1, test-entry@r1,
        test-evidence@r1, tree-evidence@r1, tree-outcome@r1,
    },
}

`outcome-vector` is a `group-schema` for group `outcomes` and tests
`give-test-outcomes` (with invalid narrowings governed by
`reject-invalid-inputs`). Each line is a `vector-line` whose meaning
follows `vector-meaning`. Each vector stands for a `tree` that has no
test outside `input.tests` that a test result names. The vector assumes
valid bindings of `file-readers` and `runner-profiles` producing the
`report-read-result` values in `input.imports`. JSON values follow
`json-value`.

| field | type | meaning |
|---|---|---|
| `input.tests[]` | array of objects | tests (`ontology#test`) of the tree |
| `input.tests[].path` | string | valid `files#path` of the test's file |
| `input.tests[].name` | array of strings | `test-name` of the test, one string per own name in order (each a single text piece) |
| `input.tests[].suite` | boolean | `true` for a test suite `test-node`, `false` for a test case |
| `input.tests[].suites` | array of integers | distinct 0-based indices (no duplicates) in `input.tests` of the `suite: true` tests in the same file that enclose (`enclosed-test`) this test (forming an acyclic, transitive enclosing relation) |
| `input.imports[]` | array of objects | imports (`import`) of the `tree-evidence` |
| `input.imports[].files[]` | array of objects | report files (`report-file`) of the import in order (1-based report-file numbers follow array position) |
| `input.imports[].files[].hash` | string | `data-forms#hash` of the report content |
| `input.imports[].files[].reading` | string | reading result (`"bound"` or `"unreadable"`, `report-read-result`) |
| `input.imports[].files[].results[]` | array of objects (optional) | test results (`test-evidence`, `linked-test`) in order when `reading` is `"bound"` (1-based test-result numbers follow array position); absent when `"unreadable"` |
| `input.imports[].files[].results[].name` | string | name of the test result |
| `input.imports[].files[].results[].status` | string | `"pass"`, `"fail"`, `"error"`, or `"skip"` |
| `input.imports[].files[].results[].file` | string (optional) | file of the test result, present only when the test result has a file |
| `input.imports[].files[].results[].links` | array of integers | distinct 0-based indices (no duplicates) in `input.tests` of every test whose path, name, and kind equal those of the `test-entry` of a result link |
| `input.imports[].narrowing` | array of 3-integer arrays (optional) | distinct `[report-number, result-number, test-index]` triples (no duplicates) (`import-narrowing`), with 1-based `report-number` in `input.imports[].files`, 1-based `result-number`, and 0-based `test-index` in `input.tests`; absent when empty |
| `input.test` | integer | 0-based index in `input.tests` of the target test |
| `result` | string (optional) | `"passed"`, `"failed"`, or `"not run"` (`tree-outcome`) of `input.tests[input.test]` when it has a `tree-outcome`; absent when it has no `tree-outcome` (representing the end of the run with a report that the narrowing is invalid, under `give-test-outcomes`) |
| `values.ambiguous` | boolean (optional) | `true` when `input.tests[input.test]` has an ambiguous result in the `tree-evidence` (`named-test`), `false` otherwise; absent (`values` is `{}`) when `result` is absent |
| `values.sources[]` | array of objects (optional) | `outcome-source` records for `input.tests[input.test]`, in `input.imports` order in the vector file (order among sources is not part of the obligation); absent (`values` is `{}`) when `result` is absent |
| `values.sources[].files[]` | array of objects | `{"hash": string, "reading": "bound" \| "unreadable"}` for each `report-file` of the import, in import order |
| `values.sources[].narrowing` | array of 3-integer arrays | triples of the source in input form, sorted by `report-number`, `result-number`, `test-index` in the vector file (order among triples is not part of the obligation) |
| `values.sources[].outcome` | string | `"passed"`, `"failed"`, or `"not run"` (`import-outcome` in that import) |
| `values.sources[].results[]` | array of objects | contributing test results in report-number then result-number order, each with `report-number` (1-based integer), `report` (`data-forms#hash`), `n` (1-based test-result number), `name` (string), and `status` (`"pass"`, `"fail"`, `"error"`, or `"skip"`) |

@example Sample lines testing
[give-test-outcomes](sinter:#give-test-outcomes@r1) for a test with no
imports ([tree-outcome](sinter:#tree-outcome@r1)) and for an invalid
[import-narrowing](sinter:#import-narrowing@r1) governed by
[reject-invalid-inputs](sinter:conformance#reject-invalid-inputs@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#outcome-vector@r1","group":"outcomes","input":{"imports":[],"test":0,"tests":[{"name":["t"],"path":"t.ts","suite":false,"suites":[]}]},"note":"no import: no source","result":"not run","values":{"ambiguous":false,"sources":[]}}
{"form":"#outcome-vector@r1","group":"outcomes","input":{"imports":[{"files":[{"hash":"0000000000000000000000000000000000000000000000000000000000000001","reading":"bound","results":[{"links":[0],"name":"a","status":"fail"}]}],"narrowing":[[1,1,0]]}],"test":0,"tests":[{"name":["a"],"path":"t.ts","suite":false,"suites":[]}]},"note":"a narrowing with one triple that removes the only linked test is not valid","values":{}}
```

## Evidence findings

@spec findings@r1

When a tree has evidence, the evidence findings report `verifies` edges
whose tests did not pass and ambiguous test results.

### Definitions

#### Never-ran findings

@atom never-ran-finding@r1
@cites {
    identifiers#citation-entry@r1,
    ontology#{
        edge@r1, edge-source@r1, verifies-edge@r1, declared-item@r1,
        test@r1, tree@r1,
    },
    documents#{
        tree-edge@r1, origin@r1, origin-position@r1,
        position-subject@r1, slice-location@r1, tree-finding@r1,
    },
    #{tree-evidence@r1, tree-outcome@r1},
}

A `tree` that has evidence (`tree-evidence`) has one `tree-finding` of
the class `never-ran` for each `tree-edge` of the kind `verifies`
(`verifies-edge`, `edge`) that meets both of these conditions:

- its source (`edge-source`) is a `test` of the tree with `tree-outcome`
  `"not run"` in the `tree-evidence` for the tree; and
- its cited item is a `declared-item` of the kind requirement or schema.

A tree that has no evidence has no `tree-finding` of the class
`never-ran`. The subject of the finding is the `position-subject` of the
`origin-position` of the `citation-entry` of the edge. Its location is
the `slice-location`, in the file of the edge (`tree-edge`), of the
slice in the file's text (`origin`) of the slice of that
`citation-entry`.

#### Failed findings

@atom failed-finding@r1
@cites {
    identifiers#citation-entry@r1,
    ontology#{
        edge@r1, edge-source@r1, verifies-edge@r1, declared-item@r1,
        test@r1, tree@r1,
    },
    documents#{
        tree-edge@r1, origin@r1, origin-position@r1,
        position-subject@r1, slice-location@r1, tree-finding@r1,
    },
    #{tree-evidence@r1, tree-outcome@r1},
}

A `tree` that has evidence (`tree-evidence`) has one `tree-finding` of
the class `failed` for each `tree-edge` of the kind `verifies`
(`verifies-edge`, `edge`) that meets both of these conditions:

- its source (`edge-source`) is a `test` of the tree with `tree-outcome`
  `"failed"` in the `tree-evidence` for the tree; and
- its cited item is a `declared-item` of the kind requirement or schema.

A tree that has no evidence has no `tree-finding` of the class `failed`.
The subject of the finding is the `position-subject` of the
`origin-position` of the `citation-entry` of the edge. Its location is
the `slice-location`, in the file of the edge (`tree-edge`), of the
slice in the file's text (`origin`) of the slice of that
`citation-entry`.

#### Ambiguous-result findings

@atom ambiguous-result-finding@r1
@cites {
    packs#{test-node@r1, node-slice@r1},
    documents#{
        file-test@r1, position-subject@r1, slice-location@r1,
        tree-finding@r1,
    },
    ontology#{test@r1, tree@r1},
    text#{position@r1, slice@r1},
    #{tree-evidence@r1, import@r1, named-test@r1},
}

A `tree` that has evidence (`tree-evidence`) has one `tree-finding` of
the class `ambiguous-result` for each `test` `T` of the tree that has an
ambiguous result (`named-test`) in at least one `import` of that
evidence. A tree that has no evidence has no `tree-finding` of the class
`ambiguous-result`.

The subject of the finding is the `position-subject` of the `position`
of the start boundary of the code `slice` of `T` (the `node-slice` of
the `test-node` of `T`, `file-test`) in the file of `T`. Its location is
the `slice-location` of that `slice` in the file of `T`.

### Returning evidence findings

@req give-evidence-findings@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    documents#{file-readers@r1, tree-finding@r1},
    ontology#{finding-class@r1, tree@r1},
    #{
        import@r1, import-narrowing@r1, report-file@r1,
        report-read-result@r1, runner-profiles@r1, tree-evidence@r1,
        never-ran-finding@r1, failed-finding@r1,
        ambiguous-result-finding@r1,
    },
}

Given a `tree`, its `tree-evidence`, and bindings of `file-readers`,
`runner-profiles`, and `external-namespaces`:

- When `file-readers`, `runner-profiles`, or `external-namespaces` is
  invalid, when any `import` of the `tree-evidence` has an invalid
  narrowing (`import-narrowing`), or when any `report-file` of any
  `import` of the `tree-evidence` lacks a report read result
  (`report-read-result`), a conforming program must end the run, report
  the invalid input (`reject-invalid-inputs`), return no finding of any
  of the three `finding-class` values `ambiguous-result`, `never-ran`,
  or `failed`, return no other result of that run, and write nothing
  durable.
- Under valid bindings of `file-readers`, `runner-profiles`, and
  `external-namespaces`, when every `import` of the `tree-evidence` has
  a valid narrowing and a `report-read-result` for each of its
  `report-file`s, when a conforming program returns the findings of the
  tree of one of the `finding-class` values `ambiguous-result`,
  `never-ran`, or `failed`, the program must return each `tree-finding`
  of that class that the tree has (`ambiguous-result-finding`,
  `never-ran-finding`, `failed-finding`) once, and no other finding of
  that class.

### Test vectors

Test vectors for `findings` live in
[junit.test-vectors.jsonl](junit.test-vectors.jsonl) as a test-vector
set under [test-vectors](sinter:data-forms#test-vectors@r1). Group
`findings` uses no `needs`.

#### Finding vectors

@schema finding-vector@r1
@cites {
    conformance#conforming-program@r1,
    text#code-point-order@r1,
    data-forms#{
        json-value@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    identifiers#{external-namespaces@r1, citation-entry@r1},
    documents#{
        file-readers@r1, tree-edge@r1, origin-position@r1,
        position-subject@r1,
    },
    findings#finding-subject@r1,
    ontology#{
        tree@r1, test@r1, edge@r1, verifies-edge@r1, edge-source@r1,
        declared-item@r1, finding-class@r1,
    },
    #{
        runner-profiles@r1, tree-evidence@r1, tree-outcome@r1,
        never-ran-finding@r1, failed-finding@r1,
        give-evidence-findings@r1,
    },
}

`finding-vector` is a `group-schema` for group `findings` and tests
`give-evidence-findings` for the finding classes `never-ran` and
`failed`. Each line is a `vector-line` whose meaning follows
`vector-meaning` and omits `result`.

Each vector stands for a `tree` under valid bindings of `file-readers`,
`runner-profiles`, and `external-namespaces`. The tree has no other
`verifies` edge (`verifies-edge`), and the `tree-outcome` of each `test`
(when it has one) is given as an input.

| field | type | meaning |
|---|---|---|
| `input.evidence` | boolean | `true` when the `tree` has evidence (`tree-evidence`); `false` when it has no evidence |
| `input.tests[]` | array of objects | `test`s of the tree, indexed from `0` |
| `input.tests[].outcome` | string (optional) | `tree-outcome` of that test (`"passed"`, `"failed"`, or `"not run"`); absent (`{}`) when that test has no outcome |
| `input.edges[]` | array of objects | `tree-edge`s of the kind `verifies` (`edge`) of the tree |
| `input.edges[].source` | integer (`>= 0`) | 0-based index in `input.tests` of the `test` that is the `edge-source` of that edge |
| `input.edges[].subject` | string | `position-subject` of the `origin-position` of the `citation-entry` of that edge |
| `input.edges[].cited.kind` | string | cited item kind: `"requirement"` or `"schema"` (`declared-item`), `"other"` (another kind), or `"none"` (no cited item) |
| `values.findings[]` | array of 2-string arrays | `[class, subject]` (`finding-class` slug and `finding-subject`) for every `never-ran-finding` and `failed-finding` of the tree, sorted in `code-point-order` of `class`, then `subject` |

For each of the two classes (`never-ran` and `failed`), a conforming
program returning findings of that class for the tree returns one
finding of that class with the subject of each matching entry in
`values.findings`, and no other finding of that class.

@example Sample lines testing
[give-evidence-findings](sinter:#give-evidence-findings@r1) for a tree
that has no [evidence](sinter:#tree-evidence@r1) and for a tree with
both a [failed-finding](sinter:#failed-finding@r1) and a
[never-ran-finding](sinter:#never-ran-finding@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#finding-vector@r1","group":"findings","input":{"edges":[{"cited":{"kind":"requirement"},"source":0,"subject":"t.py@L3C3"}],"evidence":false,"tests":[{"outcome":"not run"}]},"note":"a tree with no evidence has no finding of these classes","values":{"findings":[]}}
{"form":"#finding-vector@r1","group":"findings","input":{"edges":[{"cited":{"kind":"requirement"},"source":0,"subject":"t.py@L3C3"},{"cited":{"kind":"requirement"},"source":1,"subject":"t.py@L9C3"},{"cited":{"kind":"requirement"},"source":2,"subject":"t.py@L15C3"},{"cited":{"kind":"requirement"},"source":1,"subject":"t.py@L10C3"}],"evidence":true,"tests":[{"outcome":"not run"},{"outcome":"failed"},{"outcome":"passed"}]},"note":"one finding for each verifies edge whose test did not run or failed","values":{"findings":[["failed","t.py@L10C3"],["failed","t.py@L9C3"],["never-ran","t.py@L3C3"]]}}
```
