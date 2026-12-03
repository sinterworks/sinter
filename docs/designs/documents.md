<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Documents
@design documents@r1
@cites {
    conformance@r1,
    text@r1,
    identifiers@r1,
    files@r1,
    data-forms@r1,
    ontology@r1,
    packs@r1,
    findings@r1,
    commonmark/0.31.2,
    rfc/5234,
    rfc/7405,
    rfc/8259,
}
Conforming programs read Markdown files and code files of a tree to derive declared items, example blocks, tests, code hashes, sites, canonical objects, containment, edges, extern directives, and tree findings.

Declared items and trailing example blocks live in the text encoding of
Markdown and code files outside `.sinter/`. Parameter bindings select
which files outside `.sinter/` a program reads with CommonMark 0.31.2 or
with a language pack (`file-readers`) and list the configured external
namespaces (`external-namespaces`).

From parsed Markdown blocks and language-pack parse trees, a program
extracts tag texts, trailing example blocks, code tests, and code
hashes, resolves declarations into extents, sites, containment, and
canonical objects, and produces citation edges, extern directives, and
tree findings. The grammar productions use ABNF (RFC 5234) with the
case-sensitive strings of RFC 7405.

## Parameters

### File readers

@schema file-readers@r1
@cites {
    files#path-set@r1,
    ontology#parameter@r1,
    packs#{pack@r1, valid-pack@r1},
    text#text@r1,
}

A binding of the `parameter` `file-readers` is a finite sequence of
pairs (which can be empty). Each pair consists of a **reader** and a
`path-set`. A reader is either the `text` `markdown` or a `pack`.

A binding meets the schema `file-readers` when every `path-set` in the
binding is valid and every `pack` in the binding is a `valid-pack`.
Otherwise, the binding is invalid.

## Definitions

### Read files

@term read-file@r1
@cites {
    files#{path@r1, path-set@r1, path-set-membership@r1},
    ontology#{parameter@r1, tree@r1},
    packs#pack@r1,
    text#{character@r1, text@r1},
    #file-readers@r1,
}

This term applies under a valid binding of the `parameter`
`file-readers`.

The **reader** of a valid `path` is the reader of the first pair in the
binding whose `path-set` has that valid path in its set
(`path-set-membership`). A valid path that is in the set of no path set
of the binding has no reader.

A **read file** of a `tree` is a file of that tree whose valid `path`
meets all four of these conditions:

- its valid path has a reader;
- its valid path does not start with `.sinter/` (it does not have two
  or more path segments with path segment 1 equal to `.sinter`);
- its valid path contains no line feed (U+000A); and
- its valid path neither starts nor ends with a space (U+0020) or a tab
  (U+0009).

The **reader** of a read file is the reader of its valid path. A read
file is a **markdown file** when its reader is the `text` `markdown`,
and a **code file** when its reader is a `pack` (the **pack** of that
code file).

### Unreadable files

@term unreadable-file@r1
@cites {
    files#path@r1,
    ontology#{parameter@r1, tree@r1},
    packs#{file-parse@r1, parse-result@r1},
    text#{text@r1, utf-8-text@r1, valid-utf-8@r1},
    #{file-readers@r1, read-file@r1},
}

For a `tree` and a valid binding of the `parameter` `file-readers`, a
`read-file` of the tree is **unreadable** when either of these
conditions holds:

- the content of the read file is not `valid-utf-8`; or
- the read file is a code file, and the `file-parse` of its
  `utf-8-text` (taken as the text of a file at its valid `path`) with
  its pack has `parse-result` `"no grammar"` or `"parse failure"`.

Every other read file of the tree is **readable**.

### Position subjects

@term position-subject@r1
@cites {
    files#path@r1,
    ontology#tree@r1,
    text#{decimal-numeral@r1, position@r1, text@r1},
}

For a file of a `tree` at valid `path` `p` and a `position` with
1-based line number `l` and 1-based column `c`, the **position
subject** of that position in that file is the `text` formed by `p`,
then `@L`, then the `decimal-numeral` of `l`, then `C`, then the
`decimal-numeral` of `c` (`<path>@L<line>C<column>`).

### Position order

@term position-order@r1
@cites text#position@r1

A `position` `a` **comes before** a `position` `b` in **position
order** when either of these conditions holds:

- the line number of `a` is less than the line number of `b`; or
- both positions have the same line number and the column of `a` is
  less than the column of `b`.

### Slice locations

@term slice-location@r1
@cites {
    files#path@r1,
    findings#location@r1,
    ontology#tree@r1,
    text#{body@r1, slice@r1, span@r1, utf-8-text@r1, valid-utf-8@r1},
}

For a file of a `tree` at valid `path` `p` whose content is
`valid-utf-8` and a `slice` `r` of its `utf-8-text` whose start
boundary and end boundary are boundaries of the `body` (so `r` is a
`span`) and are not inside a line ending (`findings#location`), the
**slice location** of `r` in that file is the `location` in that tree
with valid path `p` and `span` `r`.

### Tree findings

@term tree-finding@r1
@cites {
    findings#{
        ackable-finding@r1, finding-part@r1, finding-subject@r1,
        location@r1, mark@r1, message@r1, related-message@r1,
    },
    ontology#{finding-class@r1, tree@r1},
}

A **tree finding** of a `tree`, of a `finding-class` name `c`, with a
`finding-subject` `s` and either a `location` `p` in that tree or no
location, is a finding with these `finding-part` values:

- **tree:** that `tree`;
- **finding class:** `c`;
- **subject:** `s`;
- **location:** `p` when a location `p` is supplied, and no location
  otherwise;
- **ackable:** not ackable (`ackable-finding`);
- **message, mark, and related messages:** the `message`, `mark`, and
  `related-message` values chosen by the program that returns the
  finding.

## Code files

@spec code-files@r1

A code file is parsed with the grammar of its pack into comment,
definition, decoration, and test nodes. From those parse nodes, a
program groups adjacent comments into comment sequences, strips comment
sigils and shared indentation, attaches comment sequences to
definitions and tests, and derives code texts, code hashes, and file
tests.

### Definitions

#### Code characters

@term code-character@r1
@cites {
    packs#{comment-node@r1, file-parse@r1, node-slice@r1},
    text#{body@r1, character@r1, line@r1, slice@r1, text@r1},
    #{read-file@r1, unreadable-file@r1},
}

A **code character** of a readable (`unreadable-file`) code file
(`read-file`) is a `character` at a 1-based character index (`text`) of
the `body` of the file's text such that all three of these conditions
hold:

- that 1-based character index is not a character index of the
  `node-slice` (`slice`) of any `comment-node` in the `file-parse` of
  the file's text with its pack;
- that character is neither a space (U+0020) nor a tab (U+0009); and
- that 1-based character index is not a character index of any line
  ending (`line`) of the file's text.

#### Slice lines

@term slice-line@r1
@cites text#{line@r1, slice@r1, text@r1}

The **slice lines** of a `slice` `r` of a `text`, where `r` has start
boundary `from_r` and end boundary `to_r`, are these slices of that
text, ordered by their start boundaries:

- for each `line` `L` of the text (with start boundary `from_L` and end
  boundary `to_L`) that shares at least one 1-based character index
  with `r`, the slice `(max(from_r, from_L), min(to_r, to_L))`; and
- each empty `line` `(b, b)` of the text whose boundary `b` satisfies
  `from_r < b < to_r`.

#### Comment sequences

@term comment-sequence@r1
@cites {
    packs#{
        comment-node@r1, enclosed-node@r1, file-parse@r1,
        node-slice@r1, parse-tree-order@r1,
    },
    text#{character@r1, line@r1, position@r1, slice@r1, text@r1},
    #{code-character@r1, read-file@r1, unreadable-file@r1},
}

This term applies to a readable (`unreadable-file`) code file
(`read-file`) and the `comment-node`s of the `file-parse` of its text
with its pack.

The **first line number** of a comment node is the 1-based line number
of the `position` of the start boundary of its `node-slice`. The **last
line number** of a comment node is the 1-based line number of the
`line` containing the last 1-based character index of its `node-slice`
that belongs to a `line`, or the first line number of that comment node
when no character index of its `node-slice` belongs to a `line`. Thus,
when a comment node's `node-slice` includes the line ending after its
last line, its last line number is still the line number of that last
line.

A line number **has a code character** when the file's text has a
`line` with that line number and that line contains a `code-character`. An
**outer comment node** is a `comment-node` that no other `comment-node`
encloses (`enclosed-node`). A comment node enclosed by another comment
node belongs to no comment sequence.

The **comment sequences** of the file are sequences of outer comment
nodes formed by processing each outer comment node in turn, ordered
first by the start boundary of its `node-slice` and then, for two outer
comment nodes starting at the same boundary, by `parse-tree-order`:

1. When the first line number of the comment node has a code character,
   the comment node starts a new comment sequence, and no other comment
   node joins that comment sequence.
2. Otherwise, when an outer comment node `P` immediately precedes the
   comment node in that order and all three of these conditions hold,
   the comment node joins the comment sequence of `P`:
   - the first line number of the comment node equals the last line
     number of `P` or is 1 greater than the last line number of `P`;
   - the start boundary of the comment node's `node-slice` is at or
     after the end boundary of `P`'s `node-slice`, and the `slice` of
     the file's text between those two boundaries contains only spaces
     (U+0020), tabs (U+0009), and characters of line endings (`line`);
     and
   - rule 1 did not start the comment sequence of `P`.
3. Otherwise, the comment node starts a new comment sequence.

A comment sequence **starts** at the start boundary of its first
comment node's `node-slice` and **ends** at the end boundary of its
last comment node's `node-slice`; the **slice** of the comment sequence
is the `slice` from that start boundary to that end boundary. The
**first line number** of a comment sequence is the first line number of
its first comment node, and the **last line number** of a comment
sequence is the last line number of its last comment node.

#### Comment lines

@term comment-line@r1
@cites {
    packs#{
        comment-node@r1, comment-sigil@r1, node-slice@r1,
        valid-descriptor@r1, valid-pack@r1,
    },
    text#{character@r1, slice@r1, text@r1},
    #{read-file@r1, slice-line@r1, unreadable-file@r1},
}

This term applies to a tagged `comment-node` of a readable
(`unreadable-file`) code file (`read-file`), using the `comment-sigil`s
of the `valid-descriptor` of the file's pack (`valid-pack`).

To **remove** a text from the start of a `slice` is to make that slice
start immediately after that text. To **remove** a text from the end of
a `slice` is to make that slice end immediately before that text. The
**comment lines** of the comment node are the `slice-line`s of its
`node-slice`, each shortened by these sigil-removal rules and then by
shared-indentation removal:

- **First slice line:** Remove all leading spaces (U+0020) and tabs
  (U+0009) from the start of the first slice line. Then remove the
  longest text, among the line sigils and the opening sigils of the
  block pairs, with which the remaining text starts.
  - When that removed text is a line sigil, the comment node is a
    **line comment**.
  - When that removed text is an opening sigil and not a line sigil,
    the comment node is a **block comment** of the first block pair (in
    the array order of `packs#comment-sigil`) whose opening sigil equals
    that removed text.
  - When the remaining text starts with no line sigil and no opening
    sigil, the comment node is a **comment with no sigil**.
  - When the first slice line is also the last slice line of the
    comment node's `node-slice`, the comment node is a block comment,
    and the remaining text ends with the closing sigil of the comment
    node's block pair, remove that closing sigil from the end of the
    remaining slice.
- **Each later slice line of a block comment:** When the slice line is
  the last slice line of the comment node's `node-slice` and its text
  ends with the closing sigil of the block comment's block pair, remove
  that closing sigil from the end of the slice line. Then, when the
  remaining text starts, after any leading spaces (U+0020) and tabs
  (U+0009), with an inner sigil, remove those leading spaces and tabs
  and then remove the longest inner sigil with which the rest starts.
- **Each later slice line of a line comment:** Remove all leading
  spaces (U+0020) and tabs (U+0009) from the start of the slice line.
  Then, when the remaining text starts with a line sigil, remove the
  longest line sigil with which that remaining text starts.

The **margin** of a finite sequence `r` of texts is the empty text when
no text in `r` contains a `character` other than a space (U+0020) or a
tab (U+0009). Otherwise, the margin of `r` is the longest text
containing only spaces (U+0020) and tabs (U+0009) with which every text
in `r` that contains a character other than a space or a tab starts.

The **bare lines** of the comment node are each later slice line of a
block comment from which those sigil-removal rules remove no inner
sigil, and each later slice line of a comment with no sigil. Let `m` be
the margin of the sequence of texts of the bare lines, in order, after
applying those sigil-removal rules. From each bare line whose text
after those rules starts with `m`, remove `m` from the start of that
bare line. From each other bare line, remove all leading spaces
(U+0020) and tabs (U+0009) from the start of that bare line.

@example With the block pair `/*` and `*/` and the inner sigil `*`
([comment-sigil](sinter:packs#comment-sigil@r1)), this tagged
[comment-node](sinter:packs#comment-node@r1) has three
[slice-line](sinter:#slice-line@r1)s:

```c
/* @req a@r1
 * A text.
 */
```

Removing `/*` from the first line leaves ` @req a@r1`. Removing the
leading space and `*` from the second line leaves ` A text.`. Removing
`*/` from the third line leaves one space (` `), which has no inner
sigil and is the sole bare line. No bare line contains a character other
than a space or a tab, so the margin is the empty text, and the third
comment line stays a single space.

#### Attachment

@term attachment@r1
@cites {
    packs#{
        comment-node@r1, decoration-node@r1, definition-node@r1,
        file-parse@r1, node-slice@r1, parse-tree-order@r1,
        test-node@r1,
    },
    text#{line@r1, position@r1, slice@r1, text@r1},
    #{
        code-character@r1, comment-sequence@r1, read-file@r1,
        slice-line@r1, unreadable-file@r1,
    },
}

This term applies to a readable (`unreadable-file`) code file
(`read-file`). Its **attachment targets** are the `definition-node`s
and `test-node`s of the `file-parse` of its text with its pack. The
**first line number** of an attachment target is the 1-based line
number of the `position` of the start boundary of its `node-slice`.

A `comment-sequence` `R` **attaches** to an attachment target `T` when
all three of these conditions hold:

1. Among all attachment targets whose `node-slice` starts at or after
   the end boundary of `R`, `T` starts at the earliest boundary; among
   those starting at that boundary, `T` ends at the latest boundary;
   and among those starting and ending at those boundaries, `T` comes
   first in `parse-tree-order`.
2. No `code-character` lies at a 1-based character index before the
   start boundary of `R` on the `line` of the file's text whose line
   number is the first line number of `R`.
3. Every `code-character` at a 1-based character index of the `slice`
   from the end boundary of `R` to the start boundary of `T`'s
   `node-slice` lies at a character index of the `node-slice` of a
   `decoration-node`. In addition, every `line` `L` of the file's text
   whose 1-based line number is strictly greater than the last line
   number of `R` and strictly less than the first line number of `T`
   either contains a `code-character` at a character index of the
   `node-slice` of a `decoration-node`, or contains a `slice-line` of
   the `node-slice` of a `comment-node` (a slice line whose start and
   end boundaries are boundaries of `L`).

A comment sequence that attaches to no attachment target is
**unattached**. Two or more comment sequences can attach to one
attachment target.

@example When `#[test]` is a
[decoration-node](sinter:packs#decoration-node@r1) and `fn t() {}` is a
[test-node](sinter:packs#test-node@r1) (or a
[definition-node](sinter:packs#definition-node@r1)), both
[comment-sequence](sinter:#comment-sequence@r1)s attach to `fn t() {}`:

```rust
// @verifies x#y@r1
#[test]
// @satisfies a#b@r1
fn t() {}
```

Inserting a blank line between the first comment and `#[test]` leaves
the first comment sequence unattached.

#### Tests of a read file

@term file-test@r1
@cites {
    ontology#test@r1,
    packs#{file-parse@r1, node-slice@r1, test-name@r1, test-node@r1},
    #{
        attachment@r1, comment-sequence@r1, read-file@r1,
        unreadable-file@r1,
    },
}

A markdown file has no `test`. An unreadable (`unreadable-file`)
`read-file` has no `test`.

For a readable code file, each `test-node` of the `file-parse` of its
text with its pack defines one `test` of the file, and the file has no
other test:

- its **name** is the name path (`test-name`) of that `test-node`;
- its **code** is the `node-slice` of that `test-node`; and
- each **comment on** that test is a `comment-sequence` of the file
  that attaches (`attachment`) to an attachment target whose
  `node-slice` equals that `test-node`'s `node-slice`.

#### Code hashes

@term code-hash@r1
@cites {
    data-forms#hash@r1,
    packs#{comment-node@r1, definition-node@r1, node-slice@r1},
    text#{
        algorithm@r1, character@r1, line@r1, slice@r1, text@r1,
        utf-8-encoding@r1,
    },
    #{
        attachment@r1, comment-line@r1, comment-sequence@r1,
        read-file@r1, slice-line@r1, unreadable-file@r1,
    },
}

For a `slice` `r` of the text of a readable (`unreadable-file`) code
file (`read-file`):

- When a `line` of that text starts at the start boundary of `r`, the
  **measured lines** of `r` are the `slice-line`s of `r` that contain at
  least one `character` other than a space (U+0020) or a tab (U+0009),
  in order.
- When no `line` of that text starts at the start boundary of `r`, the
  **measured lines** of `r` are the `slice-line`s of `r`, excluding the
  first slice line of `r`, that contain at least one `character` other
  than a space (U+0020) or a tab (U+0009), in order.

The code text of an attachment target *a* is the text that these steps
return.

1. Let *r* be the node slice of *a*.
2. If *a* is a definition node, set *r* to the slice of the text of the
   file of *a* from the least boundary where the node slice of a body
   node of *a* starts to the greatest boundary where the node slice of
   a body node of *a* ends.
3. If a line of the text of the file of *a* starts at or before the
   start boundary of *r* and ends at or after the start boundary of *r*,
   then:
   1. Let *l* be that line.
   2. If every character of the slice of the text of the file of *a*
      from the start boundary of *l* to the start boundary of *r* is a
      space (U+0020) or a tab (U+0009), set *r* to the slice of the text
      of the file of *a* from the start boundary of *l* to the end
      boundary of *r*.
4. Let *shared* be the margin of the sequence of the texts of the
   measured lines of *r*, in order.
5. Let *c* be the empty text.
6. For each *x* of the slice lines of *r*, in order:
   1. Let *t* be the text of *x* without any trailing spaces (U+0020)
      and tabs (U+0009).
   2. If *x* is a measured line of *r*, remove the first characters of
      *t*, as many characters as *shared* has, from *t*.
   3. Append *t* to *c*.
   4. Append a line feed (U+000A) to *c*.
7. Return *c*.

A `comment-sequence` that contains at least one tagged `comment-node`
and attaches (`attachment`) to an attachment target `a` has a **code
hash**: the `hash` of the `utf-8-encoding` of the code text of `a`.
Every other comment sequence has no code hash.

### Computing code hashes and code texts

@req compute-code-hashes@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#tree@r1,
    text#slice@r1,
    #{
        attachment@r1, code-hash@r1, comment-sequence@r1,
        file-readers@r1, read-file@r1, unreadable-file@r1,
    },
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when a conforming program computes the code
hashes of that tree, the program must return once each
`comment-sequence` of each readable (`unreadable-file`) code file
(`read-file`) of the tree that has a `code-hash`, together with its
file, its `slice`, its `code-hash`, and, when the program returns code
texts, the code text (`code-hash`) of the attachment target to which
that comment sequence attaches (`attachment`).

When `file-readers` or `external-namespaces` is invalid, a conforming
program must return no code hash and no code text
(`reject-invalid-inputs`).

### Returning tests

@req give-tests@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#{test@r1, tree@r1},
    packs#{node-slice@r1, test-name@r1},
    #{
        comment-sequence@r1, file-readers@r1, file-test@r1,
        read-file@r1, unreadable-file@r1,
    },
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when a conforming program returns the `test`s of
that tree, the program must return once each `file-test` of each
readable (`unreadable-file`) code file (`read-file`) of the tree,
together with its file, its name path (`test-name`), its code
`node-slice`, and each `comment-sequence` that is a comment on that
test.

When `file-readers` or `external-namespaces` is invalid, a conforming
program must return no `test` (`reject-invalid-inputs`).

## Tag extraction

@spec tag-extraction@r1

Markdown files and code files supply tag texts, file lines, origins,
and trailing example blocks from single-file syntax. Findings of three
classes flag unreadable files, misspelled tag words, and tag lines
that declare nothing.

### Definitions

#### Markdown lines

@term markdown-line@r1
@cites {
    commonmark/0.31.2,
    text#{character@r1, text@r1, slice@r1, body@r1},
}

A **markdown line ending** of a `text` is a `slice` of its `body` that
is a line ending as CommonMark 0.31.2 defines it: a carriage return
(U+000D) immediately followed by a line feed (U+000A), a line feed not
immediately preceded in the `body` by a carriage return, or a carriage
return not immediately followed in the `body` by a line feed.

A **markdown line** of a `text` is a `slice` of its `body` that meets
all three of these conditions:

- The slice starts at the start boundary of the `body` or at the end
  boundary of a markdown line ending.
- The slice ends at the earliest boundary at or after its start where a
  markdown line ending starts, or at the end boundary of the `body` when
  no markdown line ending starts at or after its start.
- When the slice ends at the end boundary of the `body`, the slice is
  non-empty.

A leading byte order mark (U+FEFF) lies outside the `body` and belongs
to no markdown line and no markdown line ending. The markdown lines of a
`text` stand in the order of their start boundaries.

#### Front matter and markdown text

@term front-matter@r1
@cites {
    rfc/5234,
    identifiers#link@r1,
    text#{character@r1, text@r1, slice@r1, production@r1},
    #{read-file@r1, unreadable-file@r1, markdown-line@r1},
}

A **front-matter line** is a `markdown-line` whose text matches the
`production` `front-matter-line`:

```abnf
front-matter-line  = ( "+++" / "---" ) *WSP
```

A readable markdown file (`read-file`, `unreadable-file`) starts with
**front matter** when its first `markdown-line` is a front-matter line
and a later `markdown-line` of its text is a front-matter line whose
first three characters equal the first three characters of that first
markdown line. The **front matter** of that markdown file is the
sequence of `markdown-line` slices from the first markdown line through
the earliest such later markdown line.

The **markdown slice** of a readable markdown file is a `slice` of the
file's text that ends at the last boundary of that text:

- When the file has no front matter, its markdown slice starts at
  boundary 0.
- When the file has front matter, its markdown slice starts at the end
  boundary of the markdown line ending immediately after the last line
  of its front matter, or at the last boundary of the file's text when
  no markdown line ending follows that line.

The **markdown text** of a readable markdown file is the text of its
markdown slice. The **markdown lines of the markdown text** are the
`markdown-line` slices of the file's text whose start boundary is at or
after the start boundary of the markdown slice, in order. The **markdown
document** of the file is the Markdown document (`identifiers#link`) of
its markdown text.

#### Markdown sections

@term markdown-section@r1
@cites {
    commonmark/0.31.2,
    text#slice@r1,
    #{
        read-file@r1, unreadable-file@r1, markdown-line@r1,
        front-matter@r1,
    },
}

For a readable markdown file (`read-file`, `unreadable-file`),
CommonMark 0.31.2 parses its markdown document (`front-matter`) into
blocks. A blank line is not a block, and a link reference definition is
a block. A **top-level block** of the markdown document is a block that
no block quote, no list, and no list item contains. The `k`-th
CommonMark 0.31.2 line of the markdown document comes from the `k`-th
`markdown-line` of the markdown text. The **markdown lines that a block
takes** are the `markdown-line` slices from which the CommonMark 0.31.2
lines of that block come.

A **section-opening heading** is a top-level block that is an ATX
heading or a setext heading. The **line** of a section-opening heading
is the first `markdown-line` that the heading takes. For a
section-opening heading `H`, the **section** of `H` is the sequence of
`markdown-line` slices of the markdown text from the line of `H` through
the `markdown-line` immediately before the line of the next
section-opening heading whose level is less than or equal to the level
of `H`, or through the last `markdown-line` of the markdown text when no
such heading follows `H`. The **section of level 0** is the sequence of
`markdown-line` slices of the markdown text before the line of the first
section-opening heading, or all `markdown-line` slices of the markdown
text when no heading opens a section. The section of level 0 can be
empty. The **first line** of a non-empty section is its first
`markdown-line`, and the **last line** of a non-empty section is its
last `markdown-line`.

The **first paragraph** of the section of a section-opening heading `H`
is the first top-level block after `H`, when that block is a paragraph.
The **first paragraph** of the section of level 0 is the first top-level
block of the markdown document, when that block is a paragraph. Every
other section has no first paragraph.

#### Markdown list items

@term markdown-list-item@r1
@cites {
    commonmark/0.31.2,
    #{
        read-file@r1, unreadable-file@r1, markdown-line@r1,
        front-matter@r1, markdown-section@r1,
    },
}

For a readable markdown file (`read-file`, `unreadable-file`), the
**list items** of the file are the list items of CommonMark 0.31.2 of
its markdown document (`front-matter`), at every nesting depth of lists,
that no block quote contains.

The **markdown lines** of a list item are the `markdown-line` slices of
the markdown text from the first `markdown-line` that the list item
takes (`markdown-section`) through the last `markdown-line` of the last
block that the list item contains, or through that first `markdown-line`
when the list item contains no block. The **first line** of a list item
is the first of its markdown lines, and the **last line** of a list item
is the last of its markdown lines.

The **first paragraph** of a list item is the first block that the list
item contains and that no block quote, no list, and no inner list item
contains, when that block is a paragraph. Otherwise, the list item has
no first paragraph.

#### Paragraph lines

@term paragraph-line@r1
@cites {
    rfc/5234,
    rfc/7405,
    commonmark/0.31.2,
    text#{character@r1, text@r1, slice@r1, production@r1},
    #{
        read-file@r1, unreadable-file@r1, markdown-line@r1,
        front-matter@r1, markdown-section@r1, markdown-list-item@r1,
    },
}

A **task marker** is a `text` that matches the `production`
`task-marker`:

```abnf
task-marker  = "[" ( SP / %s"x" / %s"X" ) "]" 1*WSP
```

The **lines of a paragraph** of the markdown document (`front-matter`)
of a readable markdown file (`read-file`, `unreadable-file`) are `slice`
values of the file's text, one for each `markdown-line` that the
paragraph takes (`markdown-section`), in order:

- The first line of the paragraph is a `slice` of the first
  `markdown-line` that the paragraph takes. That `slice` starts at the
  boundary immediately before the first character of that
  `markdown-line` that CommonMark 0.31.2 assigns to the content of the
  paragraph and that is neither a space (U+0020) nor a tab (U+0009), and
  ends at the end boundary of that `markdown-line`. When the paragraph
  is the first paragraph of a `markdown-list-item` and that `slice`
  starts with a prefix `slice` whose text matches `task-marker`, the
  first line of the paragraph starts instead at the end boundary of the
  longest such prefix `slice` and ends at the end boundary of that
  `markdown-line`.
- Each remaining line of the paragraph is the whole corresponding
  `markdown-line`.

#### Tag texts

@term tag-text@r1
@cites {
    packs#comment-node@r1,
    text#{character@r1, text@r1, slice@r1},
    #{
        file-readers@r1, read-file@r1, unreadable-file@r1,
        markdown-section@r1, markdown-list-item@r1, paragraph-line@r1,
        comment-sequence@r1, comment-line@r1,
    },
}

Under a valid binding of `file-readers`, a readable file (`read-file`,
`unreadable-file`) has these **tag texts**, and no other tag text:

- For a markdown file: one tag text for each first paragraph of a
  `markdown-section` and one tag text for each first paragraph of a
  `markdown-list-item`. That tag text joins the `paragraph-line` slices
  of that paragraph, in order.
- For a code file: one tag text for each `comment-sequence` that
  contains at least one tagged `comment-node`. That tag text joins the
  `comment-line` slices of the tagged comment nodes of that
  `comment-sequence`, with the comment lines of each tagged comment node
  in order and the tagged comment nodes in their order in that
  `comment-sequence`.

A tag text that joins a sequence of `slice` values is the `text` formed
by concatenating the texts of those slices in order, with one line feed
(U+000A) between each adjacent pair. Those slices are the **lines that
the tag text joins**. The `k`-th line of a tag text (1-based) comes from
the `k`-th line that the tag text joins. An unreadable file
(`unreadable-file`) has no tag text.

@example In this Markdown file, only the first paragraph of the
[section](sinter:#markdown-section@r1) and the first paragraph of the
[list item](sinter:#markdown-list-item@r1) form tag texts:

```markdown
# Billing
@design billing@r1
Invoices ask a customer to pay.

@req stray@r1

- [x] @req limit@r1
  Reject amounts over 10,000.
```

The first tag text joins `@design billing@r1` and
`Invoices ask a customer to pay.`. After
[paragraph-line](sinter:#paragraph-line@r1) strips the task marker
`[x] `, the second tag text joins `@req limit@r1` and
`  Reject amounts over 10,000.`. The second paragraph `@req stray@r1`
forms no tag text.

#### Origins

@term origin@r1
@cites {
    commonmark/0.31.2,
    identifiers#{
        link@r1, tag-line@r1, tag-line-text@r1, continuation-line@r1,
        citation@r1, citation-entry@r1, citation-line@r1, match@r1,
    },
    text#{character@r1, text@r1, slice@r1, body@r1},
    #{read-file@r1, unreadable-file@r1, front-matter@r1, tag-text@r1},
}

For a readable file (`read-file`, `unreadable-file`), each character of
the following texts comes from one 1-based character index (`text#text`)
in the file's text, or from no character index:

- Each character of the file's text comes from its own 1-based character
  index in the file's text.
- In a `tag-text` of the file, each line feed (U+000A) inserted between
  two adjacent lines that the tag text joins comes from no character
  index. Each other character of the tag text is a character of one of
  the `slice` values that the tag text joins and comes from that
  character's 1-based character index in the file's text.
- The character at 1-based character index `k` of the markdown text
  (`front-matter`) of a markdown file comes from the `k`-th 1-based
  character index of the file's markdown slice.
- The character at 1-based character index `k` of the Markdown document
  (`identifiers#link`) of a `tag-text` or of a markdown text comes from
  the same 1-based character index in the file's text as the `k`-th
  character of the `body` of that tag text or markdown text, or from no
  character index when that character comes from none.
- Each character of the `tag-line-text` of a `tag-line` of a `tag-text`
  is a character of that tag line's line, a character of one of its
  `continuation-line`s (after removing leading spaces and tabs), or the
  line feed (U+000A) inserted before a `continuation-line`; it comes
  from the same 1-based character index in the file's text as the
  corresponding character of that `tag-text`, or from no character index
  when that character comes from none.

For a `citation` of a `tag-text` whose `tag-line-text` has a `match` by
the production `citation-line`, each `citation-entry` has a `slice` in
that `tag-line-text`: the `slice` matched by `cites-single` or
`fixed-single` for a single target, or the `slice` matched by
`cites-part` or `fixed-part` for a part of a scoped list. A `link` of a
Markdown document is the `slice` of that Markdown document from the
boundary immediately before the opening `[` or `<` at which CommonMark
0.31.2 starts the link to the boundary immediately after the last
character of the link.

The **origin** of a `slice` `r` of any of these texts (the file's text,
a `tag-text`, a `tag-line-text`, or the Markdown document of a
`tag-text` or of a markdown text) is the set of 1-based character
indices in the file's text from which the characters of `r` come. When
the origin of `r` is non-empty, let `min` be its least 1-based character
index and let `max` be its greatest 1-based character index. The **slice
of `r` in the file's text** is the `slice` `(min - 1, max)` of the
file's text. For the `tag-line-text` of a `tag-line`, the slice in the
file's text starts instead at the boundary immediately before the
1-based character index from which the `@` of that tag line comes, and
ends at boundary `max`.

#### Origin positions

@term origin-position@r1
@cites {
    identifiers#{tag-line@r1, tag-line-text@r1},
    text#{text@r1, slice@r1, position@r1},
    #{
        read-file@r1, unreadable-file@r1, front-matter@r1, tag-text@r1,
        origin@r1,
    },
}

For a `slice` `r` of a readable file's text (`read-file`,
`unreadable-file`), of a `tag-text`, of a `tag-line-text`, or of the
Markdown document of a `tag-text` or of a markdown text
(`front-matter`), when the `origin` of `r` is non-empty, the **origin
position** of `r` is the `position` in the file's text of the least
1-based character index in the `origin` of `r`.

For the `tag-line-text` of a `tag-line`, the **origin position** is
instead the `position` in the file's text of the 1-based character index
from which the `@` of that tag line comes.

#### File lines

@term file-line@r1
@cites {
    identifiers#{tag-line@r1, tag-line-text@r1, continuation-line@r1},
    text#{text@r1, slice@r1},
    #{
        read-file@r1, unreadable-file@r1, markdown-line@r1,
        front-matter@r1, tag-text@r1, origin@r1,
    },
}

The **file lines** of a readable file (`read-file`, `unreadable-file`)
are `slice` values of the file's text:

- For a markdown file, its file lines are its `markdown-line` slices.
- For a code file, its file lines are the distinct `slice` values that
  its `tag-text` values join.

The file lines of a readable file stand in the order of their start
boundaries, with two file lines that share a start boundary ordered by
their end boundaries.

The **file lines** of a part of a readable file are:

- of a file line: the set containing only that file line;
- of a line `l` of a `tag-text` of a code file: the set containing only
  the file line from which `l` comes;
- of a line `l` of a `tag-text` of a markdown file: the set containing
  only the `markdown-line` whose start boundary is at or before the
  start boundary of the `slice` from which `l` comes and whose end
  boundary is at or after the end boundary of that `slice`;
- of the `tag-line-text` of a `tag-line` of a `tag-text`: the union of
  the file lines of the line of that tag line and of its
  `continuation-line`s;
- of any other `slice` `r` of a `tag-text`, of a `tag-line-text`, or of
  the Markdown document of a `tag-text` or of a markdown text
  (`front-matter`): the set of file lines that contain at least one
  1-based character index in the `origin` of `r`.

A part is **in** a set of file lines when its set of file lines is
non-empty and is a subset of that set. A part is **outside** a set of
file lines when none of its file lines belongs to that set.

#### Tree inputs and accepted inputs

@term accepted-input@r1
@cites {
    conformance#conforming-program@r1,
    identifiers#{
        external-namespaces@r1, citation@r1, continuation-line@r1,
        line-result@r1, give-line-results@r1, link@r1, link-result@r1,
        give-link-results@r1,
    },
    ontology#tree@r1,
    text#text@r1,
    #{
        file-readers@r1, read-file@r1, unreadable-file@r1,
        front-matter@r1, tag-text@r1,
    },
}

For a `tree` under valid bindings of `file-readers` and
`external-namespaces`, the **inputs of the tree** are the line inputs
and link inputs evaluated by a conforming program of Identifiers
(`give-line-results`, `give-link-results`) under that binding of
`external-namespaces` across every readable file (`read-file`,
`unreadable-file`) of the tree:

- each line of each `tag-text` of a readable file that is not a
  `continuation-line` of a preceding `citation`, paired with its
  `continuation-line`s when that line is a `citation`;
- each `link` of the markdown document (`front-matter`) of each readable
  markdown file;
- each `link` of the Markdown document (`identifiers#link`) of each
  `tag-text` of each readable code file.

The **result** of an input of the tree is the `line-result` or
`link-result` that a conforming program of Identifiers returns for that
input under that binding of `external-namespaces`. An **accepted input**
of the tree is an input of the tree whose result is `"valid"`. The
**file** of an input of the tree is the readable file whose `tag-text`
or markdown text contains that input.

#### Raw extents

@term raw-extent@r1
@cites {
    commonmark/0.31.2,
    identifiers#{
        tag-line@r1, citation@r1, example-tag@r1, continuation-line@r1,
        declaration-line@r1, example-line@r1, link@r1,
    },
    text#{text@r1, slice@r1},
    #{
        read-file@r1, unreadable-file@r1, markdown-line@r1,
        markdown-section@r1, markdown-list-item@r1, tag-text@r1,
        file-line@r1,
    },
}

A `markdown-line`, a line of a `tag-text`, or a `file-line` is a
**blank line** (and is **blank**) when its `text` is a blank line as
`continuation-line` defines it.

In a `tag-text` of a readable file (`read-file`, `unreadable-file`), a
line is an **example-tag opener** when it is an `example-tag` whose text
meets `example-line` and, for a code file, that line also belongs to a
paragraph of the Markdown document (`identifiers#link`) of that
`tag-text` that no block quote contains. Scanning the lines of a
`tag-text` that are not `continuation-line`s of a preceding `citation`
in line order, a line is a **text declaration** of that `tag-text` when
its text meets `declaration-line` and no earlier line of that `tag-text`
is an example-tag opener that follows an earlier text declaration of
that `tag-text`.

In a `tag-text` of a readable code file, a **tag-text block** starts at
each `tag-line` of that `tag-text` that meets both of these conditions:

- The line is the first line of the `tag-text` or comes immediately
  after a line that is neither a `tag-line` nor a `continuation-line` of
  a preceding `citation`.
- The line does not stand at or after an example-tag opener that follows
  a text declaration of that `tag-text`.

For such a starting line, let `H` be that line together with every
immediately following line that is a `tag-line` or a `continuation-line`
of a preceding `citation`, stopping before any example-tag opener that
follows a text declaration in `H`. The **trailing prose** of the
tag-text block consists of the lines after `H`, one after another,
stopping before the next `tag-line`. When `H` contains a text
declaration, an example-tag opener does not stop the trailing prose:
that example-tag opener and every remaining line of the `tag-text`
belong to the trailing prose of that tag-text block. The lines of the
tag-text block are the lines of `H` followed by its trailing prose, in
their order in the `tag-text`.

For a text declaration `d` in a `tag-text` `T` of a readable file, with
the text declarations of `T` ordered by their line in `T`, the **raw
extent** of `d` is a set of `file-line` `slice`s of that file:

1. For a markdown file, `T` comes from the first paragraph of a
   `markdown-section` or `markdown-list-item` `S`. The raw extent starts
   at the first line of `S` when `d` is the first text declaration of
   `T`, and at the `file-line` of `d` otherwise. The raw extent ends at
   the `markdown-line` immediately before the `file-line` of the next
   text declaration of `T` when one follows `d`, and at the last line of
   `S` otherwise. The initial raw extent consists of every
   `markdown-line` from that start line through that end line.
2. For a code file, `d` lies in one tag-text block `B` of `T`, with the
   text declarations in `B` ordered by their line in `B`. The raw extent
   starts at the first line of `B` when `d` is the first text
   declaration in `B`, and at the line of `d` in `B` otherwise. The raw
   extent ends at the line of `B` immediately before the next text
   declaration in `B` when one follows `d`, and at the last line of `B`
   otherwise. The initial raw extent consists of the `file-line` of each
   line of `B` from that start line through that end line.
3. Remove every trailing blank line from the initial raw extent: every
   `file-line` that comes after the last non-blank `file-line` of the
   initial raw extent in `file-line` order.

#### Example blocks

@term example-block@r1
@cites {
    commonmark/0.31.2,
    identifiers#{example-tag@r1, example-line@r1},
    #{
        read-file@r1, unreadable-file@r1, markdown-line@r1,
        front-matter@r1, paragraph-line@r1, tag-text@r1, file-line@r1,
        raw-extent@r1,
    },
}

For a readable file `f` (`read-file`, `unreadable-file`) and a text
declaration `d` in `f` (`raw-extent`), the **own file lines** of `d` are
the `file-line` slices in the `raw-extent` of `d` that belong to the
`raw-extent` of no other text declaration `e` in `f` whose `raw-extent`
is a subset of the `raw-extent` of `d`.

An **example opener** of `d` is a `file-line` in the own file lines of
`d` that comes strictly after the `file-line` of `d` in `file-line`
order and meets the rule for the file's reader:

- For a markdown file: that `file-line` is a `markdown-line` that
  contains a `paragraph-line` of a paragraph of the markdown document
  (`front-matter`) of `f` that no block quote contains, and that
  `paragraph-line` is an `example-tag` whose text meets `example-line`.
- For a code file: that `file-line` is the `file-line` of a line of
  `d`'s `tag-text` that is an example-tag opener (`raw-extent`).

Order the example openers of `d` in `file-line` order of `f`, assigning
them 1-based indices `1, 2, ...`. Each example opener `op` with 1-based
index `k` opens one **example block** of `d` with 1-based index `k`. The
`file-line` slices of that example block are the maximal contiguous
sequence, in `file-line` order of `f`, of `file-line` slices starting at
`op` such that every line belongs to the own file lines of `d` and no
line after `op` is an example opener of `d`.

@example In this Markdown file, the [raw extent](sinter:#raw-extent@r1)
of `r` is removed from the own [file lines](sinter:#file-line@r1) of
`d`:

```markdown
# D
@design d@r1
Intro.

@example Intro example.

## R
@req r@r1
Norm.
@example
@req fake@r1
See [r](sinter:#r@r1).

## After
Trailing.
```

Example block 1 of `d` stops before `## R` and leaves `## After` outside
every example block of `d`. Inside example block 1 of `r`, `@req
fake@r1` is plain example text and declares no item, while
`[r](sinter:#r@r1)` remains an active
[inline citation](sinter:identifiers#inline-citation@r1) link input
([accepted-input](sinter:#accepted-input@r1)).

In a code file whose pack lists `@example` as a
[foreign tag word](sinter:packs#foreign-tag-word@r1), an `@example` line
in the trailing prose of the tag-text block
([raw-extent](sinter:#raw-extent@r1)) that contains `@req d#r@r1` opens an
example block of that declaration, whereas a standalone `@example`
comment outside every text declaration, or a JSDoc `@example` after a
`@param` line that starts a new tag-text block, opens no example block.

#### Edit distance

@term edit-distance@r1
@cites text#{character@r1, text@r1}

An **edit** of a `text` inserts one `character`, removes one
`character`, replaces one `character` with another `character`, or swaps
two adjacent characters. The **edit distance** between two `text` values
`a` and `b` is the least non-negative integer `n` such that a sequence
of `n` edits transforms `a` into `b`, where each edit acts on the `text`
produced by the preceding edits.

#### Findings of the class `parse-error`

@atom parse-error-finding@r1
@cites {
    files#path@r1,
    findings#{location@r1, path-finding-subject@r1},
    ontology#tree@r1,
    #{read-file@r1, unreadable-file@r1, tree-finding@r1},
}

A `tree` has one `tree-finding` of the class `parse-error` for each
`read-file` of the tree that is an `unreadable-file`. Its subject is the
`path-finding-subject` of the file's valid `path`. Its `location` is the
file's valid `path` alone, with no span.

#### Findings of the class `typo-tag`

@atom typo-tag-finding@r1
@cites {
    identifiers#{
        tag-line@r1, tag-word@r1, sinter-tag-word@r1, tag-line-text@r1,
    },
    ontology#tree@r1,
    packs#{valid-pack@r1, valid-descriptor@r1, foreign-tag-word@r1},
    #{
        read-file@r1, unreadable-file@r1, tag-text@r1, origin@r1,
        origin-position@r1, file-line@r1, example-block@r1,
        edit-distance@r1, position-subject@r1, slice-location@r1,
        tree-finding@r1,
    },
}

A `tree` has one `tree-finding` of the class `typo-tag` for each line of
a `tag-text` of a readable file (`read-file`, `unreadable-file`) of the
tree when all four of these conditions hold:

- The line is a `tag-line` whose `file-line` belongs to no
  `example-block` of that file.
- Its `tag-word` is not a `sinter-tag-word`.
- When the file is a code file, its `tag-word` is not a
  `foreign-tag-word` of the `valid-descriptor` of the file's
  `valid-pack`.
- The `edit-distance` between its `tag-word` and at least one
  `sinter-tag-word` is 1 or 2.

Its subject is the `position-subject` of the `origin-position` of the
`tag-line-text` of that tag line. Its `location` is the `slice-location`
of the slice of that `tag-line-text` in the file's text (`origin`).

#### Findings of the class `ignored-tag`

@atom ignored-tag-finding@r1
@cites {
    commonmark/0.31.2,
    identifiers#{
        tag-line@r1, tag-word@r1, sinter-tag-word@r1, declaration@r1,
        citation@r1, status-tag@r1, directive@r1, tag-line-text@r1,
        inline-description@r1, link@r1,
    },
    ontology#tree@r1,
    text#{character@r1, text@r1, slice@r1, production@r1},
    #{
        read-file@r1, unreadable-file@r1, markdown-line@r1,
        front-matter@r1, markdown-section@r1, markdown-list-item@r1,
        paragraph-line@r1, tag-text@r1, origin@r1, origin-position@r1,
        file-line@r1, example-block@r1, edit-distance@r1,
        position-subject@r1, slice-location@r1, tree-finding@r1,
    },
}

The **heading lines** of a setext heading of a readable markdown file
are `slice` values of the file's text, one for each `markdown-line` that
the setext heading takes (`markdown-section`) other than its last
`markdown-line`. For each such `markdown-line`, take the characters of
that `markdown-line` that CommonMark 0.31.2 assigns to the content of
the setext heading; the heading line is the `slice` of that
`markdown-line` from the boundary immediately before the first of those
characters that is neither a space (U+0020) nor a tab (U+0009) to the
end boundary of that `markdown-line`.

A `tree` has one `tree-finding` of the class `ignored-tag` for each
`slice` `L` of each block `B` of the markdown document (`front-matter`)
of a readable markdown file (`read-file`, `unreadable-file`) of the tree
when all of these conditions hold:

- `B` is a paragraph and `L` is one of its `paragraph-line` slices, or
  `B` is a setext heading and `L` is one of its heading lines.
- No block quote contains `B`.
- `B` is a top-level block of the markdown document
  (`markdown-section`), or `B` is a block that a `markdown-list-item`
  contains and that no block quote, no list, and no inner list item
  contains.
- When `B` is a paragraph, `B` is neither the first paragraph of a
  `markdown-section` nor the first paragraph of a `markdown-list-item`.
- The `markdown-line` containing `L` belongs to no `example-block` of
  that file.
- `L` is a `tag-line` whose `tag-word` is a `sinter-tag-word` or has an
  `edit-distance` of 1 or 2 from a `sinter-tag-word`.

Let `A` be the `slice` of the file's text from the boundary immediately
before the first `@` of `L` to the end boundary of `L`. Its subject is
the `position-subject` of the `origin-position` of `A`, and its
`location` is the `slice-location` of `A`.

A **tag word of an inline description** is the text of a `slice` of an
`inline-description` that starts at boundary 0 of that
`inline-description` or immediately after a space (U+0020) or a tab
(U+0009), and that is the longest `slice` starting there whose text
matches the `production` `tag-word`.

A `tree` also has one `tree-finding` of the class `ignored-tag` for each
`tag-line` `M` of a `tag-text` of a readable file (`read-file`,
`unreadable-file`) of the tree when all three of these conditions hold:

- No `file-line` of the `tag-line-text` of `M` belongs to any
  `example-block` of that file.
- `M` is a `declaration`, a `citation`, a `status-tag`, or an `@extern`
  `directive`.
- At least one tag word of the `inline-description` of `M` is a
  `sinter-tag-word` whose `@` comes (`origin`) from a 1-based character
  index in the file's text from which no character of a CommonMark
  0.31.2 code span comes.

For a markdown file, those code spans are the CommonMark 0.31.2 code
spans of the markdown document (`front-matter`) of the file. For a code
file, those code spans are the CommonMark 0.31.2 code spans of the
Markdown document (`identifiers#link`) of the `tag-text` of `M`. Let `R`
be the `slice` of the `tag-line-text` of `M` from the boundary
immediately before the `@` of the first such tag word to the end
boundary of the `tag-line-text` of `M`, and let `C` be the slice of `R`
in the file's text (`origin`). Its subject is the `position-subject` of
the `origin-position` of `C`, and its `location` is the `slice-location`
of `C`.

### Returning read files

@req give-read-files@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#tree@r1,
    #{file-readers@r1, read-file@r1},
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when a conforming program returns the read files
of that tree, the program must return each `read-file` of the tree once,
paired with its reader, and no other file.

When `file-readers` or `external-namespaces` is invalid, a conforming
program must return no read file (`reject-invalid-inputs`).

### Returning file findings

@req give-file-findings@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#{tree@r1, finding-class@r1},
    #{
        file-readers@r1, tree-finding@r1, parse-error-finding@r1,
        typo-tag-finding@r1, ignored-tag-finding@r1,
    },
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when a conforming program returns the findings of
that tree of one of the finding classes (`finding-class`) `parse-error`,
`typo-tag`, or `ignored-tag`, the program must return once each
`tree-finding` of that class that the tree has (`parse-error-finding`,
`typo-tag-finding`, `ignored-tag-finding`), and no other finding of that
class.

When `file-readers` or `external-namespaces` is invalid, a conforming
program must return no finding of any of these three classes
(`reject-invalid-inputs`).

## Declarations

@spec declarations@r1

Declarations in Markdown and code files supply the declared items of a
tree. Each declared item occupies lines of one file, and lines outside
every declared item and every comment on a test that carry citations or
`@ack` lines form sites.

### Definitions

#### Declared items and files

@term item-file@r1
@cites {
    identifiers#{declaration@r1, label@r1, external-namespaces@r1},
    ontology#{declared-item@r1, tree@r1, revised-content@r1},
    #{
        file-readers@r1, read-file@r1, tag-text@r1, accepted-input@r1,
        example-block@r1,
    },
}

For a `tree` with valid bindings of `file-readers` and
`external-namespaces`, each `accepted-input` that is a `declaration` and
does not lie inside an `example-block` declares one **declared item** of
the tree, and the tree has no other declared item. That accepted input
is the **declaration** of that declared item. The **file** of that
declared item is the `read-file` whose `tag-text` contains that
declaration. The declaration word determines the item's kind
(`declared-item`), and its revision `label` (when present) follows
`revised-content`.

#### Declaration scopes

@term declaration-scope@r1
@cites {
    ontology#{tree@r1, declared-item@r1},
    text#{text@r1, slice@r1},
    packs#node-slice@r1,
    #{
        read-file@r1, item-file@r1, raw-extent@r1, file-line@r1,
        tag-text@r1, comment-sequence@r1, attachment@r1,
        code-character@r1, markdown-line@r1, markdown-section@r1,
        markdown-list-item@r1,
    },
}

The **declaration scope** of a declared item `d` of the kind `design` or
`spec` of a tree is a set of `file-line`s of the file of `d`:

- When the file of `d` is a markdown file (`read-file`), and `S` is the
  `markdown-section` or `markdown-list-item` whose first paragraph
  produces the `tag-text` containing the declaration of `d`, the
  declaration scope of `d` is the `markdown-line`s of `S`.
- When the file of `d` is a code file and `d` is of the kind `design`,
  the declaration scope of `d` is the lines of the `raw-extent` of `d`.
- When the file of `d` is a code file, `d` is of the kind `spec`, and
  `R` is the `comment-sequence` whose `tag-text` contains the
  declaration of `d`:
  - when `R` attaches (`attachment`) to an attachment target `T`, the
    lines that the `tag-text` of `R` joins, together with each
    `file-line` of the file whose `slice` starts at or after the start
    boundary of the `node-slice` of `T` and ends at or before the end
    boundary of the `node-slice` of `T`;
  - when `R` is unattached and no `code-character` of the file lies at a
    1-based character index (`text#text`) before the start boundary of
    `R`, every `file-line` of the file;
  - otherwise, the lines that the `tag-text` of `R` joins.

A thing lies **in the declaration scope** of `d` when every `file-line`
of that thing belongs to this set of file lines.

#### Innermost items

@term innermost-item@r1
@cites {
    ontology#declared-item@r1,
    #{file-line@r1, item-file@r1, declaration-scope@r1},
}

Take a thing and a collection of declared items (`item-file`), each
paired with a set of `file-line`s that contains the thing. When exactly
one of these declared items has a set of file lines that is a subset of
the set of every other item in the collection, that declared item is the
**innermost** of these items by those sets. Otherwise, none of these
items is the innermost.

The **innermost `design`** (or **innermost `spec`**) in whose
`declaration-scope` a thing lies is the innermost, by their declaration
scopes, of the declared items of that kind in whose declaration scopes
the thing lies.

#### Scope owners of slugs

@term slug-owner@r1
@cites {
    identifiers#{slug@r1, target@r1},
    ontology#{tree@r1, declared-item@r1},
    #{item-file@r1, declaration-scope@r1},
}

In a `tree`, a declared item `S` of the kind `spec` is a **top-level
specification** when the name in the `target` of the declaration of `S`
is a `slug` and the declaration of `S` lies in the `declaration-scope`
of no `design` and of no other `spec` in the same file.

For a `slug` `u`, the **shared-slug items** with slug `u` are each
`design` of the tree whose declaration `target` has name `u`, each
`decision` of the tree whose declaration `target` has name `u`, and each
top-level specification of the tree whose declaration `target` has name
`u`.

- The **design of a slug** `u` is the unique shared-slug item with slug
  `u` when the tree has exactly one shared-slug item with slug `u` and
  that item is of the kind `design`. Otherwise, `u` has no design.
- The **top-level specification of a slug** `u` is the unique
  shared-slug item with slug `u` when the tree has exactly one
  shared-slug item with slug `u` and that item is a top-level
  specification. Otherwise, `u` has no top-level specification.
- The **scope owner of a slug** `u` is the design of `u` when `u` has a
  design, the top-level specification of `u` when `u` has a top-level
  specification, and none otherwise.

#### Home containers

@term home-container@r1
@cites {
    identifiers#{
        tag-line@r1, tag-line-text@r1, inline-citation@r1, full-name@r1,
        slug@r1, target@r1, declaration@r1,
    },
    ontology#{tree@r1, declared-item@r1},
    #{
        read-file@r1, tag-text@r1, file-line@r1, raw-extent@r1,
        item-file@r1, declaration-scope@r1, innermost-item@r1,
        slug-owner@r1,
    },
}

The **home container** of a `tag-line` of a `tag-text` (by its
`tag-line-text`) or of an `inline-citation` in a `tree` is determined
by the first matching case:

1. When the declared items of the kind `design` in whose
   `declaration-scope`s the tag line or inline citation lies have an
   `innermost-item`, the home container is that innermost `design`.
2. When all four of these conditions hold, the home container is `C`:
   - the tag line or inline citation lies in a code file (`read-file`);
   - the declared items of the kinds `req`, `schema`, `atom`, and `term`
     in whose `raw-extent`s the tag line or inline citation lies have an
     `innermost-item` by their raw extents;
   - the name in the `target` of the `declaration` of that innermost
     item is a `full-name`;
   - the `slug` of that full name has a scope owner (`slug-owner`), and
     that scope owner is `C`.
3. When the declared items of the kind `spec` in whose
   `declaration-scope`s the tag line or inline citation lies have an
   `innermost-item` `S`:
   - when the name in the `target` of the `declaration` of `S` is a
     `full-name` and the `slug` of that full name has a design `D`
     (`slug-owner`), the home container is `D`;
   - when `S` is a top-level specification (`slug-owner`), the home
     container is `S`;
   - otherwise, the tag line or inline citation has no home container.
4. Otherwise, the tag line or inline citation has no home container.

#### Containment in a tree

@term tree-containment@r1
@cites {
    identifiers#{target@r1, full-name@r1, slug@r1, segment@r1},
    ontology#{tree@r1, containment@r1, declared-item@r1},
    #{
        item-file@r1, home-container@r1, declaration-scope@r1,
        innermost-item@r1, slug-owner@r1,
    },
}

In a `tree`, design containment and specification containment
(`containment`) hold only as follows:

- **Design containment:** A declared item `d` of one of the kinds
  `spec`, `req`, `schema`, `atom`, and `term` belongs to an item of the
  kind `design` as follows:
  - when the name in the declaration `target` of `d` is a `full-name`
    and the `slug` of that full name has a design (`slug-owner`), `d`
    belongs to that design;
  - when the name in the declaration `target` of `d` is a single
    `segment` and the declaration of `d` has a `home-container` of the
    kind `design`, `d` belongs to that design;
  - otherwise, `d` belongs to no item of the kind `design`.
- **Specification containment:** A declared item `d` of one of the kinds
  `req`, `schema`, `atom`, and `term` belongs to a declared item `S` of
  the kind `spec` when one of these three conditions holds, and belongs
  to no item of the kind `spec` otherwise:
  - `S` belongs to a `design` `D`, `d` belongs to that same `design`
    `D`, and `S` is the `innermost-item` among the declared items of the
    kind `spec` in whose `declaration-scope` the declaration of `d`
    lies;
  - `S` is a top-level specification (`slug-owner`), `d` belongs to no
    `design`, the name in the declaration `target` of `d` is a
    `full-name`, and the `slug` of that full name has top-level
    specification `S` (`slug-owner`);
  - `S` is a top-level specification (`slug-owner`), `d` belongs to no
    `design`, the name in the declaration `target` of `d` is a single
    `segment`, and `S` is the `innermost-item` among the declared items
    of the kind `spec` in whose `declaration-scope` the declaration of
    `d` lies.

@example In this code file, the
[comment sequence](sinter:#comment-sequence@r1) containing
`@spec journal#entry-ids@r2` attaches
([attachment](sinter:#attachment@r1)) to the module definition:

```ocaml
(* @spec journal#entry-ids@r2
   Each entry of the journal has an id fixed by its bytes. *)
module Entry_id = struct
  (* @req id-form@r1
     An id starts with "e-" and SHA-256 hex digits. *)
  let of_line line = digest line
end
```

The [declaration scope](sinter:#declaration-scope@r1) of
`journal#entry-ids` covers its comment lines and the
[file lines](sinter:#file-line@r1) inside the module's
[node slice](sinter:packs#node-slice@r1). When the
[slug](sinter:identifiers#slug@r1) `journal` has a
[design](sinter:#slug-owner@r1) in the tree, case 3 of
[home-container](sinter:#home-container@r1) assigns that design as the
home container of `@req id-form@r1`. Because `id-form` is a single
[segment](sinter:identifiers#segment@r1), the requirement belongs to
`journal` and to `journal#entry-ids`, so its resolved
[item name](sinter:ontology#item-name@r1) is `journal#id-form`.

#### Extents

@term extent@r1
@cites {
    ontology#{tree@r1, containment@r1, declared-item@r1},
    #{item-file@r1, raw-extent@r1, file-line@r1, tree-containment@r1},
}

The **extent** of a declared item `d` of a `tree` is the set of these
`file-line`s of the file of `d`, in file-line order:

- each line of the `raw-extent` of `d` that is not a line of the
  `raw-extent` of another declared item `e` of the file of `d` whose
  `raw-extent` is a subset of the `raw-extent` of `d` and that does not
  belong to `d` under `tree-containment`;
- each line of the `extent` of each declared item `h` of the file of `d`
  that belongs to `d` under `tree-containment`.

#### Hashed lines

@term hashed-line@r1
@cites {
    ontology#{tree@r1, declared-item@r1, containment@r1},
    #{
        item-file@r1, extent@r1, tree-containment@r1, file-line@r1,
        example-block@r1,
    },
}

The **hashed lines** of a declared item `d` of a `tree` are these
`file-line`s of the file of `d`, in file-line order:

- When `d` is of the kind `design` or `spec`, the lines of the `extent`
  of `d`, excluding the lines of the `extent` of each declared item that
  belongs to `d` under `tree-containment`, and excluding every
  `file-line` of each `example-block` of `d`.
- When `d` is of another kind (`req`, `schema`, `atom`, `term`, or
  `decision`), the lines of the `extent` of `d`, excluding every
  `file-line` of each `example-block` of `d`.

@example In this Markdown file, `d` holds `d#r1` under
[tree containment](sinter:#tree-containment@r1) and both items carry
trailing [example blocks](sinter:#example-block@r1):

```markdown
# D
@design d@r1
Intro.

@example Design intro example.

## R1
@req r1@r1
Must hold.

@example Requirement example.

## After
Trailing under D.
```

The [extent](sinter:#extent@r1) of `d` spans all fourteen lines,
including both example blocks and `d#r1`. The hashed lines of `d`
exclude the design's intro example block and the entire extent of
`d#r1`, keeping `# D`, `@design d@r1`, `Intro.`, `## After`, and
`Trailing under D.` (with separating blank lines). The extent of `d#r1`
spans `## R1` through `@example Requirement example.`, whereas the
hashed lines of `d#r1` exclude `@example Requirement example.`.

#### Sets of names

@term name-set@r1
@cites {
    identifiers#slug@r1,
    ontology#{tree@r1, item-name@r1, declared-item@r1},
    #{item-file@r1, slug-owner@r1, tree-containment@r1},
}

The **sets of names** of a `tree` consist of:

- the **shared set**, containing every declared item of the tree of the
  kind `design`, every declared item of the tree of the kind `decision`,
  every top-level specification (`slug-owner`), and every declared item
  of the tree of the kinds `spec`, `req`, `schema`, `atom`, and `term`
  that belongs to neither a `design` nor a top-level specification
  (`tree-containment`) and whose name (`item-name`) is a `slug`;
- for each declared item `D` of the kind `design` of the tree, the **set
  of `D`**, containing every declared item of the tree of the kinds
  `spec`, `req`, `schema`, `atom`, and `term` that belongs to `D`
  (`tree-containment`);
- for each top-level specification `S` (`slug-owner`) of the tree, the
  **set of `S`**, containing every declared item of the tree of the
  kinds `req`, `schema`, `atom`, and `term` that belongs to `S`
  (`tree-containment`).

#### Sites

@term tree-site@r1
@cites {
    identifiers#{
        tag-line@r1, tag-line-text@r1, citation@r1, inline-citation@r1,
        directive@r1,
    },
    packs#{comment-node@r1, node-slice@r1},
    ontology#{tree@r1, site@r1, test@r1},
    text#{text@r1, line@r1, slice@r1},
    #{
        read-file@r1, unreadable-file@r1, tag-text@r1, front-matter@r1,
        markdown-section@r1, markdown-line@r1, comment-sequence@r1,
        file-test@r1, file-line@r1, extent@r1, item-file@r1,
    },
}

In a `tree`, a **line of an extent** is a `file-line` that belongs to
the `extent` of at least one declared item (`item-file`) of the tree. A
thing is **outside every extent** when none of its `file-line`s is a
line of an extent. The **sites** (`ontology#site`) of a readable
`read-file` (`unreadable-file`) of the tree are these sets of
`file-line`s of the file, each ordered in file-line order:

- **In a markdown file:** Take each of these things that is outside
  every extent: each `citation` (accepted or not) of a `tag-text` of the
  file, each `@ack` line (`directive`, accepted or not) of a `tag-text`
  of the file, and each `inline-citation` (accepted or not) of the
  markdown document of the markdown text (`front-matter`) of the file.
  For each such thing `X`, the **site lines** of `X` are the
  `markdown-line`s of the markdown text that are not lines of an extent
  and that run from a first line to a last line:
  - When a heading that opens a section (`markdown-section`) has its
    line at or before the first `file-line` of `X`, the first line is
    the line of the last such heading; otherwise, the first line is the
    first `markdown-line` of the markdown text.
  - The last line is the `markdown-line` immediately before the line of
    the next heading that opens a section after that first line, or the
    last `markdown-line` of the markdown text when no such heading
    follows.
  Two such sets of site lines are **linked** when a `line` of the `text`
  of the file shares a 1-based character index (`slice`) with a
  `markdown-line` of each set. For each maximal connected group of such
  sets of site lines linked directly or through others of the group, the
  union of the `markdown-line`s of its sets is one site of the file.
- **In a code file:** Take each `comment-sequence` of the file that is
  not a comment on a test (`file-test`) and whose `tag-text` contains at
  least one of these things that is outside every extent: a `citation`
  (accepted or not), an `@ack` line (`directive`, accepted or not), or
  an `inline-citation` (accepted or not) of the markdown document of
  that `tag-text`. The **site lines** of such a comment sequence are the
  `file-line`s that its `tag-text` joins and that are not lines of an
  extent. Two such comment sequences are **linked** when a `line` of the
  `text` of the file shares a 1-based character index (`slice`) with the
  `node-slice` of a `comment-node` of each comment sequence. For each
  maximal connected group of such comment sequences linked directly or
  through others of the group, the union of the site lines of its
  comment sequences is one site of the file.

A site **covers** a `markdown-line`, a line of a `tag-text`, the
`tag-line-text` of a `tag-line`, or an `inline-citation` when, and only
when, that thing has at least one `file-line` and every `file-line` of
that thing belongs to that site.

#### Parts of declared items

@term item-part@r1
@cites {
    identifiers#{tag-line@r1, tag-line-text@r1, inline-citation@r1},
    text#slice@r1,
    packs#node-slice@r1,
    ontology#{
        tree@r1, edge-source@r1, declared-item@r1, test@r1, site@r1,
    },
    #{
        item-file@r1, extent@r1, example-block@r1, innermost-item@r1,
        file-line@r1, file-test@r1, comment-sequence@r1, tag-text@r1,
        markdown-line@r1, tree-site@r1,
    },
}

In a `tree`, take a thing that is a `file-line` (including a
`markdown-line`), a line of a `tag-text`, the `tag-line-text` of a
`tag-line`, or an `inline-citation`, and that has at least one
`file-line`:

- The thing is **a part of** a declared item `d` when, and only when,
  every `file-line` of the thing belongs to the `extent` of `d`.
- A comment on a test (`file-test`, a `comment-sequence` attached to
  that test) **covers** the thing when, and only when, every `file-line`
  of the thing is a line that the `tag-text` of that comment sequence
  joins.

Under `ontology#edge-source`, such a thing **stands in** the first
matching target:

1. When the thing is a part of one or more declared items, let `d` be
   the unique `innermost-item` among them by their `extent`s. If every
   `file-line` of the thing belongs to an `example-block` `E` of `d`,
   the thing stands in `E` rather than in `d`; otherwise, the thing
   stands in `d`.
2. Otherwise, when one or more tests (`file-test`) have a comment on
   that test that covers the thing, and exactly one of those tests `T`
   has no other such test whose code `node-slice` lies within the code
   `node-slice` of `T` (start boundary of `T` less than or equal to the
   other's start boundary, and the other's end boundary less than or
   equal to the end boundary of `T`, `text#slice`), the thing stands in
   `T`.
3. Otherwise, when a `site` of the file (`tree-site`) covers the thing,
   the thing stands in that site.
4. Otherwise, the thing stands in no item and no `example-block`.

### Returning declared items and extents

@req give-declared-items@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        read-defined-encodings@r1,
    },
    identifiers#{external-namespaces@r1, label@r1, tag-line-text@r1},
    ontology#{
        tree@r1, declared-item@r1, item-name@r1, revised-content@r1,
    },
    #{
        file-readers@r1, item-file@r1, tree-containment@r1,
        origin-position@r1, extent@r1, file-line@r1,
    },
}

A conforming program (`conforming-program`, `read-defined-encodings`)
must return each declared item of a `tree` (`item-file`) once, and must
return no other declared item. For each declared item, the program must
return:

- its kind of item (`declared-item`);
- its name (`item-name`, under `tree-containment`);
- its file (`item-file`);
- its revision `label` (`revised-content`), or that it carries no
  revision label when absent;
- the `origin-position` of the `tag-line-text` of its declaration; and
- its `extent` (its `file-line`s in file-line order).

When `file-readers` or `external-namespaces` is invalid, a conforming
program must withhold all declared items and extents
(`reject-invalid-inputs`).

### Returning containment

@req give-containment@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#{tree@r1, declared-item@r1, containment@r1},
    #{file-readers@r1, tree-containment@r1},
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when a conforming program returns the item of the
kind `design`, or the item of the kind `spec`, to which a declared item
of the tree belongs (`tree-containment`), the conforming program must
return the item of that kind to which the declared item belongs, or
return that the declared item belongs to no item of that kind when it
belongs to none. When `file-readers` or `external-namespaces` is
invalid, the conforming program must withhold all containment results
(`reject-invalid-inputs`).

### Returning sites

@req give-sites@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#external-namespaces@r1,
    ontology#{tree@r1, site@r1},
    #{file-readers@r1, read-file@r1, file-line@r1, tree-site@r1},
}

A conforming program (`conforming-program`) must return each site
(`tree-site`, `ontology#site`) of each `read-file` of a `tree` once,
with its file and its `file-line`s in file-line order, and must return
no other site. When `file-readers` or `external-namespaces` is invalid,
a conforming program must withhold all sites (`reject-invalid-inputs`).

### Returning status-tag sources

@req give-status-tag-items@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#{
        external-namespaces@r1, status-tag@r1, tag-line-text@r1,
    },
    ontology#{tree@r1, edge-source@r1},
    #{
        file-readers@r1, read-file@r1, accepted-input@r1,
        example-block@r1, origin-position@r1, item-part@r1,
        tree-site@r1, file-test@r1,
    },
}

A conforming program (`conforming-program`) must return once each
`accepted-input` of a `tree` that is a `status-tag` and does not lie
inside an `example-block`, and must return no other status tag. For each
such status tag, the program must return its `read-file`, the
`origin-position` of its `tag-line-text`, and the item in which it
stands (`item-part`, `file-test`, `tree-site`, `edge-source`) or that it
stands in no item. When `file-readers` or `external-namespaces` is
invalid, a conforming program must withhold all status-tag results
(`reject-invalid-inputs`).

## Canonical objects

@spec canonical-objects@r1

Each declared item and example block of a tree maps to a deterministic
canonical JSON object with a content hash and content ID. Declared items
and example blocks normalize CommonMark blocks and inline elements to a
line-oriented form, and citations resolve locally to deterministic
computed identity objects (`"pin"`, `"name"`, and `"ext"`).

### Definitions

#### Normalized inline text

@term normalized-inline-text@r1
@cites {
    commonmark/0.31.2,
    identifiers#{
        external-namespaces@r1, link@r1, destination@r1,
        inline-citation@r1, link-text@r1, plain-string-content@r1,
        link-result@r1,
    },
    ontology#content-id@r1,
    text#{character@r1, text@r1, algorithm@r1},
    #{markdown-line@r1, accepted-input@r1},
}

This term is for a valid binding of `external-namespaces`
(`accepted-input`) and a target mapping *m* that maps each accepted
inline citation to a canonical target `content-id`. Inline elements are
those of CommonMark 0.31.2: textual content, code spans, emphasis,
strong emphasis, links (`identifiers#link`), images, raw HTML, hard line
breaks, and soft line breaks. Inline markup is encoded in braced forms
(`{code:...}`, `{em:...}`, `{strong:...}`, `{link{...}{...}}`,
`{image{...}{...}}`, `{html:...}`, and `{br}`). An `inline-citation` is
**accepted** when an inline citation with the same `destination` and the
same `plain-string-content` of its `link-text` has outcome `"valid"`
under `identifiers#link-result` for that binding of
`external-namespaces`.

The text of textual content is its characters, with each backslash
escape, entity reference, and numeric character reference replaced by
the characters that CommonMark 0.31.2 defines for it. The content of a
code span of CommonMark 0.31.2 is its content as CommonMark 0.31.2
defines it. The destination of an image is the destination that
`identifiers#destination` defines for an inline link with the same link
destination. The **normalized destination** of an inline link, a
reference link, or an image is its destination; of a URI autolink is the
text of that autolink between `<` and `>`; and of an email autolink is
`mailto:` followed by the text of that autolink between `<` and `>`. The
title of a link or an image that has a link title is that link title as
CommonMark 0.31.2 defines it, without its enclosing characters, with
each backslash escape, entity reference, and numeric character reference
replaced by the characters that CommonMark 0.31.2 defines for it, and
then with each markdown line ending (`markdown-line`) replaced by a line
feed (U+000A). Another link or image, and each autolink, has no title.
The raw text of raw HTML is its characters, with each markdown line
ending (`markdown-line`) replaced by a line feed (U+000A).

The inline elements of emphasis and of strong emphasis are the inline
elements that they contain. The inline elements of an inline link or a
reference link are the inline elements between the `[` that starts that
link and the `]` that closes that `[`, in their order. The inline
elements of an image are the inline elements of the description of that
image, in their order.

The escaped text of a text *t* is the text that these steps return.

1. Let *u* be the empty text.
2. For each *c* of *t*, in order:
   1. If *c* is a line feed (U+000A), append `\n` to *u*.
   2. Otherwise:
      1. If *c* is `\`, `{`, or `}`, append `\` to *u*.
      2. Append *c* to *u*.
3. Return *u*.

The single-spaced text of a text *t* is the text that these steps return.

1. Let *u* be the empty text.
2. For each *c* of *t*, in order:
   1. If *c* is a space (U+0020) or a tab (U+0009), then:
      1. If *u* is empty or the last character of *u* is not a space
         (U+0020), append a space (U+0020) to *u*.
   2. Otherwise, append *c* to *u*.
3. Return *u*.

The normalized inline text of a sequence *s* of inline elements under
target mapping *m* is the text that these steps return.

1. Let *w* be the empty text.
2. Let *pending* be the empty text.
3. For each *x* of *s*, in order:
   1. If *x* is textual content, append the text of *x* to *pending*.
   2. If *x* is a soft line break, append a space (U+0020) to *pending*.
   3. If *x* is neither textual content nor a soft line break, then:
      1. Append the escaped text of the single-spaced text of *pending*
         to *w*.
      2. Set *pending* to the empty text.
   4. If *x* is a code span of CommonMark 0.31.2, then:
      1. Append `{code:` to *w*.
      2. Append the escaped text of the content of *x* to *w*.
      3. Append `}` to *w*.
   5. If *x* is emphasis, then:
      1. Append `{em:` to *w*.
      2. Append the normalized inline text of the inline elements of *x*
         under *m* to *w*.
      3. Append `}` to *w*.
   6. If *x* is strong emphasis, then:
      1. Append `{strong:` to *w*.
      2. Append the normalized inline text of the inline elements of *x*
         under *m* to *w*.
      3. Append `}` to *w*.
   7. If *x* is a link or an image, then:
      1. Let *to* be the normalized destination of *x*.
      2. If *x* is an accepted inline citation, set *to* to `sinter:`
         followed by the canonical target content ID that *m* maps *x*
         to.
      3. If *x* is a link, append `{link{` to *w*.
      4. Otherwise, append `{image{` to *w*.
      5. If *x* is an autolink, then:
         1. Let *shown* be the text of *x* between `<` and `>`.
         2. If *x* is an accepted inline citation, set *shown* to *to*.
         3. Append the escaped text of *shown* to *w*.
      6. Otherwise, append the normalized inline text of the inline
         elements of *x* under *m* to *w*.
      7. Append `}{` to *w*.
      8. Append the escaped text of *to* to *w*.
      9. If *x* has a title, then:
         1. Append `}{` to *w*.
         2. Append the escaped text of the title of *x* to *w*.
      10. Append `}}` to *w*.
   8. If *x* is raw HTML, then:
      1. Append `{html:` to *w*.
      2. Append the escaped text of the raw text of *x* to *w*.
      3. Append `}` to *w*.
   9. If *x* is a hard line break, append `{br}` to *w*.
4. Append the escaped text of the single-spaced text of *pending* to
   *w*.
5. Return *w*.

#### Normalized lines

@term normalized-line@r1
@cites {
    commonmark/0.31.2,
    rfc/5234,
    identifiers#{
        external-namespaces@r1, tag-line@r1, declaration@r1,
        citation@r1, status-tag@r1, directive@r1, continuation-line@r1,
        tag-line-text@r1, inline-description@r1, link-text@r1,
    },
    ontology#{tree@r1, declared-item@r1},
    text#{
        character@r1, text@r1, slice@r1, production@r1,
        decimal-numeral@r1, algorithm@r1,
    },
    #{
        file-readers@r1, read-file@r1, unreadable-file@r1,
        comment-line@r1, markdown-line@r1, front-matter@r1,
        markdown-section@r1, markdown-list-item@r1, paragraph-line@r1,
        tag-text@r1, file-line@r1, accepted-input@r1, example-block@r1,
        item-file@r1, hashed-line@r1, normalized-inline-text@r1,
    },
}

A **section number** is a `text` that matches the `production`
`section-number`:

```abnf
section-number  = 1*DIGIT "." [ 1*DIGIT *( "." 1*DIGIT ) [ "." ] ] 1*WSP
```

This term is for a `tree`, a valid binding of `file-readers`, a valid
binding of `external-namespaces` (`accepted-input`), and a target
mapping *m* (`normalized-inline-text`). Normalized lines encode blocks
and tag clusters with a leading **prefix** (`heading `, `paragraph: `,
`code`, `html:`, `break`, `quote:`, `bullet list:`,
`ordered list from `, `item:`, `task: `, `tag: `, or `| `) after depth
indentation.

A block in this term is a block of CommonMark 0.31.2 of a Markdown
document: either the Markdown document of a readable Markdown file
(`markdown-section`, `front-matter`) or a Markdown document parsed by
the steps of this term. A blank line is not a block, and a link
reference definition is a block. A heading of a Markdown document parsed
by the steps of this term opens no section and is no declared item's
own heading, and no paragraph of such a Markdown document produces a
`tag-text`.

When the file of a declared item *d* (`item-file`) is a Markdown file
and a heading that opens a section has a line before the file line of
the declaration of *d*, the **base level** of *d* is the level of the
last such heading. Otherwise, the **base level** of *d* is `0`. The
**own heading** of *d* is the heading that opens a section whose first
paragraph produces the `tag-text` containing the declaration of *d*
(none when *d* is not declared in a section's first paragraph). When the
declaration of *d* stands in the `tag-text` of the first paragraph of a
`markdown-list-item`, the **list indentation** of *d* is the number of
characters on the first markdown line of that paragraph before the first
character of that markdown line that CommonMark 0.31.2 assigns to the
content of that paragraph and that is not a space (U+0020) or a tab
(U+0009); otherwise, the **list indentation** of *d* is `0`.

The children of a block quote or of a list item are the blocks that it
contains and that no other block inside it contains, in their order. The
children of a list are its list items, in their order. The start number
of an ordered list is the start number that CommonMark 0.31.2 defines
for it. The info string of a fenced code block is the info string that
CommonMark 0.31.2 defines for that fenced code block, without leading
and trailing spaces (U+0020) and tabs (U+0009), and with each backslash
escape, entity reference, and numeric character reference replaced by
the characters that CommonMark 0.31.2 defines for it. A code block has
an info string only when it is a fenced code block and that text is not
empty.

The content lines of a code block or of an HTML block are the markdown
lines of the content that CommonMark 0.31.2 produces for the block, in
their order. CommonMark 0.31.2 produces each content line from one
CommonMark line that the block takes, which comes from one markdown line
of the file. A block of the Markdown document of a Markdown file starts
in a set of file lines when the first markdown line that the block takes
is in that set. A content line of a block of the Markdown document of a
Markdown file comes from a set of file lines when its source markdown
line is in that set. Every block of a Markdown document parsed by the
steps of this term starts in every set of file lines, and every content
line of such a block comes from every set of file lines.

The **raw content lines** of a paragraph are, for each CommonMark
0.31.2 line that the paragraph takes in order, the characters of that
line that CommonMark 0.31.2 assigns to the content of the paragraph,
without leading spaces (U+0020) and tabs (U+0009). A raw content line of
a paragraph of the Markdown document of a Markdown file comes from a set
of file lines when its source markdown line is in that set; every raw
content line of a paragraph of a Markdown document parsed by the steps
of this term comes from every set of file lines.

The **content text** of a line of a Markdown `tag-text` is the text of
the characters of that file line that CommonMark 0.31.2 assigns to the
content of the paragraph, in their order, without leading spaces
(U+0020) and tabs (U+0009). The **content text** of a line of a code
`tag-text` is the text of that line as a line of that `tag-text`.

A line of a Markdown `tag-text` has a task marker when it comes from the
first line of the first paragraph of a `markdown-list-item` and
`paragraph-line` produces that first line as the part of its `slice`
after the longest `slice` at the start whose text matches `task-marker`.
The task marker of the line is then the text of that longest `slice`
without trailing spaces (U+0020) and tabs (U+0009). The **normalized
task marker** of the line is its task marker with each `X` replaced by
`x`.

The indent of a non-negative integer *k* is the text that these steps
return.

1. If *k* is less than 1, return the empty text.
2. Let *j* be *k* minus 1.
3. Let *pad* be the indent of *j*.
4. Append a space (U+0020) to *pad*.
5. Append a space (U+0020) to *pad*.
6. Return *pad*.

The normalized lines of a block *b* at depth *k* with base level *base*
for a declared item *d* in a set *e* of file lines under *m* is the
sequence that these steps return.

1. Let *lines* be the empty sequence.
2. Let *pad* be the indent of *k*.
3. If *b* is an ATX heading or a setext heading, *b* starts in *e*, and
   no declared item of the tree has *b* as its own heading, then:
   1. Let *inlines* be the inline elements of *b*.
   2. If *b* is a heading that opens a section, then:
      1. Let *content* be the raw content of *b* (`link-text`).
      2. Remove the characters of the longest `slice` at the start of
         *content* whose text, with each line feed (U+000A) replaced by
         a space (U+0020), is a section number from *content*.
      3. Set *inlines* to the inline elements that CommonMark 0.31.2
         produces for a heading whose raw content is *content*, with the
         link reference definitions of the Markdown document that
         contains *b*.
   3. Let *line* be *pad*.
   4. Append `heading ` to *line*.
   5. If the level of *b* is greater than *base*, then:
      1. Append `+` to *line*.
      2. Append the decimal numeral of the level of *b* minus *base* to
         *line*.
   6. If the level of *b* equals *base*, append `0` to *line*.
   7. If the level of *b* is less than *base*, then:
      1. Append `-` to *line*.
      2. Append the decimal numeral of *base* minus the level of *b* to
         *line*.
   8. Append `: ` to *line*.
   9. Append the normalized inline text of *inlines* under *m* to
      *line*.
   10. Append *line* to *lines*.
4. If *b* is a paragraph of the Markdown document of a Markdown file
   that produces a `tag-text` containing a `tag-line`, then:
   1. For each *w* of the normalized tag lines of the `tag-text` that
      *b* produces at depth *k* for *d* in *e* under *m*, in order:
      1. Append *w* to *lines*.
5. If *b* is a paragraph that does not meet the condition of step 4, and
   *b* starts in *e*, then:
   1. Let *inlines* be the inline elements of *b*.
   2. If *b* is a paragraph of the Markdown document of a Markdown file
      and not every markdown line that *b* takes lies in *e*, then:
      1. Let *raw* be the empty text.
      2. Let *gap* be the empty text.
      3. For each *rc* of the raw content lines of *b*, in order:
         1. If *rc* comes from *e*, then:
            1. Append *gap* to *raw*.
            2. Append *rc* to *raw*.
            3. Set *gap* to a line feed (U+000A).
      4. Remove trailing spaces (U+0020) and tabs (U+0009) from *raw*.
      5. Set *inlines* to the inline elements that CommonMark 0.31.2
         produces when it parses *raw* as inlines (as it parses the raw
         content of a paragraph) with the link reference definitions of
         the Markdown document of the file of *d*.
   3. Let *norm* be the normalized inline text of *inlines* under *m*.
   4. If *norm* is not empty, then:
      1. Let *line* be *pad*.
      2. Append `paragraph: ` to *line*.
      3. Append *norm* to *line*.
      4. Append *line* to *lines*.
6. If *b* is a code block and *b* starts in *e*, then:
   1. Let *line* be *pad*.
   2. Append `code` to *line*.
   3. If *b* has an info string, then:
      1. Append a space (U+0020) to *line*.
      2. Append the info string of *b* to *line*.
   4. Append `:` to *line*.
   5. Append *line* to *lines*.
   6. For each *c* of the content lines of *b*, in order:
      1. If *c* comes from *e*, then:
         1. Let *row* be *pad*.
         2. Append `| ` to *row*.
         3. Append the text of *c* to *row*.
         4. Append *row* to *lines*.
7. If *b* is an HTML block and *b* starts in *e*, then:
   1. Let *line* be *pad*.
   2. Append `html:` to *line*.
   3. Append *line* to *lines*.
   4. For each *c* of the content lines of *b*, in order:
      1. If *c* comes from *e*, then:
         1. Let *row* be *pad*.
         2. Append `| ` to *row*.
         3. Append the text of *c* to *row*.
         4. Append *row* to *lines*.
8. If *b* is a thematic break and *b* starts in *e*, then:
   1. Let *line* be *pad*.
   2. Append `break` to *line*.
   3. Append *line* to *lines*.
9. If *b* is a block quote, a list, or a list item, then:
   1. Let *inner* be the empty sequence.
   2. For each *child* of the children of *b*, in order:
      1. For each *w* of the normalized lines of *child* at depth *k*
         plus 1 with base level *base* for *d* in *e* under *m*, in
         order:
         1. Append *w* to *inner*.
   3. If *inner* is not empty, then:
      1. Let *line* be *pad*.
      2. If *b* is a block quote, append `quote:` to *line*.
      3. If *b* is a bullet list, append `bullet list:` to *line*.
      4. If *b* is an ordered list, then:
         1. Append `ordered list from ` to *line*.
         2. Append the decimal numeral of the start number of *b* to
            *line*.
         3. Append `:` to *line*.
      5. If *b* is a list item, append `item:` to *line*.
      6. Append *line* to *lines*.
      7. For each *w* of *inner*, in order:
         1. Append *w* to *lines*.
10. Return *lines*.

A `tag-line` of a `tag-text` is **accepted** when the input of the tree
formed by that line together with its `continuation-line`s is an
`accepted-input`.

The **clusters** of a `tag-text` *t* in a set *e* of file lines are
sequences of lines. Let *L* be the sequence of the lines of *t* that lie
in *e* and that are neither `@ack` lines (`directive`), accepted
`@extern` lines (`directive`), nor `continuation-line`s, in their order.
*L* is cut immediately before each `tag-line` of *L* that immediately
follows a line of *L* that is not a `tag-line`, and immediately before
each `declaration` of a declared item when the lines of *L* from the
last cut before it (or from the first line of *L* when no earlier cut
exists) contain another `declaration` of a declared item. The clusters
of *t* in *e* are the contiguous sequences of the lines of *L* from the
first line of *L* or a cut to the next cut or the last line of *L*, in
their order.

The normalized tag lines of a tag text *t* at depth *k* for a declared
item *d* in a set *e* of file lines under *m* is the sequence that these
steps return.

1. Let *lines* be the empty sequence.
2. For each *c* of the clusters of *t* in *e*, in order:
   1. Let *tags* be the empty sequence.
   2. Let *notes* be the empty sequence.
   3. Let *shared* be the empty text.
   4. If the file of *d* is a code file, set *shared* to the margin
      (`comment-line`) of the sequence of the texts of the lines of *c*,
      as lines of *t*, in their order.
   5. For each *l* of *c*, in order:
      1. If *l* is a `tag-line`, then:
         1. Append *l* to *tags*.
         2. If *l* is accepted and is a `declaration`, a `citation`, or
            a `status-tag`, and the `inline-description` of *l* is not
            empty, append the `inline-description` of *l* to *notes*.
      2. Otherwise:
         1. Let *y* be the content text of *l*.
         2. If *y* starts with *shared*, remove the first characters of
            *y*, as many as *shared* has, from *y*.
         3. Otherwise, set *y* to the empty text.
         4. Append *y* to *notes*.
   6. For each *w* of the normalized cluster of *tags* and *notes* for
      *t* at depth *k*, *d*, and *e* under *m*, in order:
      1. Append *w* to *lines*.
3. Return *lines*.

The normalized cluster of a sequence *p* of tag lines and a sequence *r*
of texts for a tag text *t* at depth *k*, a declared item *d*, and a set
*e* of file lines under *m* is the sequence that these steps return.

1. Let *lines* be the empty sequence.
2. Let *pad* be the indent of *k*.
3. For each *l* of *p*, in order:
   1. If *l* has a task marker and *l* is not the declaration of *d*,
      then:
      1. Let *line* be *pad*.
      2. Append `task: ` to *line*.
      3. Append the normalized task marker of *l* to *line*.
      4. Append *line* to *lines*.
4. For each *l* of *p*, in order:
   1. If *l* is not accepted, then:
      1. Let *flat* be the empty text.
      2. For each *c* of the `tag-line-text` of *l*, in order:
         1. If *c* is a line feed (U+000A), append a space (U+0020) to
            *flat*.
         2. Otherwise, append *c* to *flat*.
      3. Set *flat* to the single-spaced text of *flat*.
      4. Remove leading and trailing spaces (U+0020) from *flat*.
      5. Let *line* be *pad*.
      6. Append `tag: ` to *line*.
      7. Append *flat* to *line*.
      8. Append *line* to *lines*.
5. For each *w* of the normalized prose of *r* after *p* for *t* at
   depth *k*, *d*, and *e* under *m*, in order:
   1. Append *w* to *lines*.
6. Return *lines*.

The normalized prose of a sequence *r* of texts after a sequence *p* of
tag lines for a tag text *t* at depth *k*, a declared item *d*, and a
set *e* of file lines under *m* is the sequence that these steps return.

1. Let *lines* be the empty sequence.
2. Let *raw* be the empty text.
3. Let *gap* be the empty text.
4. For each *note* of *r*, in order:
   1. Append *gap* to *raw*.
   2. Append *note* to *raw*.
   3. Set *gap* to a line feed (U+000A).
5. If the file of *d* is a Markdown file, then:
   1. Remove leading and trailing spaces (U+0020) and tabs (U+0009) from
      *raw*.
   2. If *raw* is not empty, then:
      1. Let *line* be the indent of *k*.
      2. Append `paragraph: ` to *line*.
      3. Let *inner* be the inline elements that CommonMark 0.31.2
         produces when it parses *raw* as inlines (as it parses the raw
         content of a paragraph) with the link reference definitions of
         the Markdown document of the file of *d*.
      4. Append the normalized inline text of *inner* under *m* to
         *line*.
      5. Append *line* to *lines*.
6. If the file of *d* is a code file, then:
   1. Let *doc* be the empty text.
   2. If *p* is not empty, then:
      1. Append `x` to *doc*.
      2. Append a line feed (U+000A) to *doc*.
   3. Append *raw* to *doc*.
   4. For each *b* of the blocks of the Markdown document of *doc* that
      no other block contains, as CommonMark 0.31.2 parses that document
      with the link reference definitions of the Markdown document of
      *t* before its own so that a link label takes the first of these
      definitions whose link label it matches, in order:
      1. If *p* is not empty and *b* takes the first line of *doc*,
         then:
         1. Let *rest* be the raw content of *b* (`link-text`).
         2. Remove the first character of *rest* from *rest*.
         3. Remove leading and trailing line feeds (U+000A), spaces
            (U+0020), and tabs (U+0009) from *rest*.
         4. Let *inner* be the inline elements that CommonMark 0.31.2
            produces when it parses *rest* as inlines (as it parses the
            raw content of a paragraph) with the link reference
            definitions of the Markdown document of *t* before those of
            the Markdown document of *doc*.
         5. Let *line* be the indent of *k*.
         6. If *b* is a setext heading, then:
            1. Append `heading +` to *line*.
            2. Append the decimal numeral of the level of *b* minus the
               base level of *d* to *line*.
            3. Append `: ` to *line*.
            4. Append the normalized inline text of *inner* under *m* to
               *line*.
            5. Append *line* to *lines*.
         7. If *b* is a paragraph and *rest* is not empty, then:
            1. Append `paragraph: ` to *line*.
            2. Append the normalized inline text of *inner* under *m* to
               *line*.
            3. Append *line* to *lines*.
      2. Otherwise:
         1. For each *w* of the normalized lines of *b* at depth *k*
            with base level equal to the base level of *d* for *d* in
            *e* under *m*, in order:
            1. Append *w* to *lines*.
7. Return *lines*.

The normalized text of a declared item *d* under target mapping *m* is
the text that these steps return.

1. Let *e* be the hashed lines (`hashed-line`) of *d*.
2. Let *lines* be the empty sequence.
3. If the file of *d* is a Markdown file, then:
   1. Let *blocks* be the sequence of the top-level blocks of the
      Markdown document of the file of *d* in their order, or, when the
      declaration of *d* stands in the `tag-text` of the first paragraph
      of a `markdown-list-item`, the children of that list item in their
      order.
   2. For each *b* of *blocks*, in order:
      1. For each *w* of the normalized lines of *b* at depth 0 with
         base level equal to the base level of *d* for *d* in *e* under
         *m*, in order:
         1. Append *w* to *lines*.
4. If the file of *d* is a code file, then:
   1. Let *texts* be the sequence of the `tag-text`s of the file of *d*
      in the order of the boundaries where their first lines start.
   2. For each *t* of *texts*, in order:
      1. For each *w* of the normalized tag lines of *t* at depth 0 for
         *d* in *e* under *m*, in order:
         1. Append *w* to *lines*.
5. Let *out* be the empty text.
6. For each *w* of *lines*, in order:
   1. Append *w* to *out*.
   2. Append a line feed (U+000A) to *out*.
7. Return *out*.

The normalized text of an `example-block` *x* of a declared item *d*
under target mapping *m* is the text that these steps return.

1. Let *raw-lines* be the empty sequence.
2. If the file of *d* is a Markdown file, then:
   1. Let *indent* be the list indentation of *d*.
   2. Let *first-md* be true.
   3. For each *fl* of the file lines of *x*, in order:
      1. Let *s* be the text of *fl*.
      2. Let *n* be 0.
      3. While *n* is less than *indent* and *s* is not empty and the
         character at 1-based character index 1 of *s* is a space
         (U+0020) or a tab (U+0009):
         1. Remove the character at 1-based character index 1 of *s*
            from *s*.
         2. Set *n* to *n* plus 1.
      4. If *first-md* is true, then:
         1. Set *first-md* to false.
         2. While *s* is not empty and the character at 1-based
            character index 1 of *s* is a space (U+0020) or a tab
            (U+0009):
            1. Remove the character at 1-based character index 1 of *s*
               from *s*.
         3. If *s* starts with `@example`, remove the first 8 characters
            of *s* from *s*.
         4. While *s* is not empty and the character at 1-based
            character index 1 of *s* is a space (U+0020) or a tab
            (U+0009):
            1. Remove the character at 1-based character index 1 of *s*
               from *s*.
         5. If *s* is not empty, append *s* to *raw-lines*.
      5. Otherwise, append *s* to *raw-lines*.
3. If the file of *d* is a code file, then:
   1. Let *kept* be the empty sequence.
   2. Let *first-code* be true.
   3. For each *l* of the lines of *x* as lines of the `tag-text` of
      *d*, in order:
      1. Let *cs* be the text of *l*.
      2. If *first-code* is true, then:
         1. Set *first-code* to false.
         2. While *cs* is not empty and the character at 1-based
            character index 1 of *cs* is a space (U+0020) or a tab
            (U+0009):
            1. Remove the character at 1-based character index 1 of *cs*
               from *cs*.
         3. If *cs* starts with `@example`, remove the first 8
            characters of *cs* from *cs*.
         4. While *cs* is not empty and the character at 1-based
            character index 1 of *cs* is a space (U+0020) or a tab
            (U+0009):
            1. Remove the character at 1-based character index 1 of *cs*
               from *cs*.
         5. If *cs* is not empty, append *cs* to *kept*.
      3. Otherwise, append *cs* to *kept*.
   4. Let *shared* be the margin (`comment-line`) of *kept*.
   5. For each *ks* of *kept*, in order:
      1. Let *line* be *ks*.
      2. If *line* starts with *shared*, remove the first characters of
         *line*, as many as *shared* has, from *line*.
      3. Otherwise, set *line* to the empty text.
      4. Append *line* to *raw-lines*.
4. Let *doc* be the empty text.
5. Let *gap* be the empty text.
6. For each *rl* of *raw-lines*, in order:
   1. Append *gap* to *doc*.
   2. Append *rl* to *doc*.
   3. Set *gap* to a line feed (U+000A).
7. Let *defs* be the Markdown document of the file of *d* when the file
   of *d* is a Markdown file, or the Markdown document of the `tag-text`
   of *d* when the file of *d* is a code file.
8. Let *lines* be the empty sequence.
9. For each *b* of the blocks of the Markdown document of *doc* that no
   other block contains, as CommonMark 0.31.2 parses that document with
   the link reference definitions of *defs* before its own so that a
   link label takes the first of these definitions whose link label it
   matches, in order:
   1. For each *w* of the normalized lines of *b* at depth 0 with base
      level 0 for *d* in the empty set under *m*, in order:
      1. Append *w* to *lines*.
10. Let *out* be the empty text.
11. For each *w* of *lines*, in order:
    1. Append *w* to *out*.
    2. Append a line feed (U+000A) to *out*.
12. Return *out*.

@example Under a level-1 design heading (`# Q` and `@design qa@r1`), the
two Markdown blocks

```markdown
Use *x*, __y__, and [l]( http://a.org ).
One  
two.

~~~json
{"k": 1}
~~~
```

produce the normalized text (using prefixes and
[normalized inline text](sinter:#normalized-inline-text@r1) braced
forms):

```text
paragraph: Use {em:x}, {strong:y}, and {link{l}{http://a.org}}. One{br}two.
code json:
| {"k": 1}
```

#### Canonical targets

@term canonical-target@r1
@cites {
    identifiers#{
        citation@r1, citation-entry@r1, inline-citation@r1,
        external-id@r1, external-target@r1, label@r1,
        canonical-entry@r1,
    },
    ontology#{
        tree@r1, object-kind@r1, content-id@r1,
        computed-identity@r1, declared-item@r1, item-name@r1,
    },
    #{
        accepted-input@r1, item-file@r1, home-container@r1,
        normalized-inline-text@r1,
    },
}

**Expanded name.** For an accepted `citation-entry` or accepted
`inline-citation` (`normalized-inline-text`) with `home-container` *h*
(or none), its **expanded name** is its entry name
(`identifiers#canonical-entry`), prefixed by the name of *h* when that
entry name starts with `#` and *h* is present.

**Canonical target of an accepted citation entry or accepted inline
citation.** For an accepted `citation-entry` (`accepted-input`) or
accepted `inline-citation` with `home-container` *h* (or none):

1. **Exact pin `(n, l)`** (where *n* is the expanded name and *l* is the
   `label`):
   - When the tree has exactly one declared item (`item-file`) whose
     `item-name` equals *n*, let *k* be the declared-item object kind
     word (`"design"`, `"spec"`, `"schema"`, `"req"`, `"atom"`,
     `"term"`, or `"decision"`, `ontology#object-kind`) of that declared
     item; the canonical target is the `content-id` of
     `{"kind":"pin","label":l,"name":n,"target-kind":k,"v":1}`
     (`ontology#computed-identity`).
   - Otherwise (the tree has zero or two or more declared items whose
     `item-name` equals *n*, including `#<part-name>` with no
     `home-container`), the canonical target is the `content-id` of
     `{"kind":"pin","label":l,"name":n,"v":1}`.
2. **Unpinned citation (`@*`):** with expanded name *n*, the canonical
   target is the `content-id` of `{"kind":"name","name":n,"v":1}`.
3. **External target:** for an `external-target` with `external-ref` *r*
   (`external-id`, dropping any written kind word), the canonical target
   is the `content-id` of `{"external-ref":r,"kind":"ext","v":1}`.

#### Canonical objects of a tree

@term canonical-object@r1
@cites {
    conformance#encoding@r1,
    data-forms#{
        json-value@r1, canonical-form@r1, canonical-byte-sequence@r1,
    },
    identifiers#{
        citation-entry@r1, inline-citation@r1, status-tag@r1,
        external-namespaces@r1,
    },
    ontology#{
        tree@r1, encoding@r1, object@r1, object-kind@r1,
        content-hash@r1, content-id@r1, computed-identity@r1,
        declared-item@r1, item-name@r1, revised-content@r1, edge@r1,
    },
    text#code-point-order@r1,
    #{
        file-readers@r1, read-file@r1, accepted-input@r1,
        example-block@r1, item-file@r1, home-container@r1,
        tree-containment@r1, hashed-line@r1, item-part@r1,
        normalized-inline-text@r1, normalized-line@r1,
        canonical-target@r1,
    },
}

In the sense of `conformance#encoding` and `ontology#encoding`, the read
files of a `tree` (`read-file`) constitute one input in the text
encoding. That input is valid when the bindings of `file-readers` and
`external-namespaces` are valid.

Over a valid text encoding of a `tree`, the canonical objects of the
tree, each with a `content-hash` and a `content-id`, are these canonical
`json-value` objects (without `id`):

1. **Declared items (`declared-item`, `revised-content`).** For a
   declared item *d* (`item-file`), let *m* be the target mapping
   (`normalized-inline-text`) that maps each accepted inline citation in
   the `hashed-line`s of *d* to its `canonical-target` content ID (using
   the `home-container` of that inline citation when it is a link input
   of the file, or the `home-container` of *d*'s declaration otherwise).
   The canonical object of *d* is the `json-value` object with these
   members:
   - `kind`: the short object kind word of *d* (`design`, `spec`,
     `schema`, `req`, `atom`, `term`, or `decision`);
   - `v`: the integer `1`;
   - `name`: the `item-name` of *d*;
   - `label`: the label of *d* when its declaration carries a label
     (omitted for a `term` with no label);
   - `text`: the normalized text of *d* (`normalized-line`) under *m*;
   - `status`: the duplicate-free set of tag words without `@` of the
     accepted `status-tag`s standing in *d* (`item-part`), sorted in
     `code-point-order` of their `canonical-form`s, omitted when empty;
   - `edges`: the duplicate-free set of `{"kind","to"}` `json-value`
     objects, sorted in `code-point-order` of their `canonical-form`s,
     containing `{"kind":"about","to":a}` where *a* is the content ID of
     `{"kind":"name","name":d.name,"v":1}`, plus
     `{"kind":"items","to":h}` where *h* is the content ID of
     `{"kind":"name","name":x.name,"v":1}` for each declared item *x*
     belonging to *d* under `tree-containment` when *d* is a `spec`,
     plus `{"kind":k,"to":t}` for the `canonical-target` *t* of each
     accepted `citation-entry` and each accepted `inline-citation`
     standing in *d* (`item-part`).
2. **Example objects (`example`).** For each declared item *d* and each
   `example-block` *x* of *d* (with 1-based index *i* `>= 1` among the
   `example-block`s of *d*), let *m* be the target mapping
   (`normalized-inline-text`) that maps each accepted inline citation in
   *x* to its `canonical-target` content ID (using the `home-container`
   of that inline citation when it is a link input of the file, or the
   `home-container` of *d*'s declaration otherwise). The canonical
   `example` object of *x* is the `json-value` object with these
   members:
   - `kind`: `"example"`;
   - `v`: the integer `1`;
   - `index`: the integer *i*;
   - `text`: the normalized text of *x* (`normalized-line`) under *m*
     (the empty string `""` when *x* produces zero normalized lines);
   - `edges`: the duplicate-free set of `{"kind","to"}` `json-value`
     objects, sorted in `code-point-order` of their `canonical-form`s,
     containing `{"kind":"about","to":a}` where *a* is the content ID of
     `{"kind":"name","name":d.name,"v":1}`, plus
     `{"kind":"cites","to":t}` for the `canonical-target` *t* of each
     accepted `inline-citation` standing in *x* (`item-part`).
   An `example` object is anonymous and uncitable
   (`ontology#object-kind`).
3. **Computed identity objects (`computed-identity`).** Each transient
   `"name"`, `"pin"`, and `"ext"` object referenced by a declared item,
   an `example` object, or a citation edge has the canonical
   `json-value` object defined by `ontology#computed-identity`.

The `content-hash` and `content-id` of every canonical object follow
`ontology#content-hash` and `ontology#content-id` over its
`canonical-byte-sequence`.

@example For this Markdown design with a requirement and a trailing
[example block](sinter:#example-block@r1):

```markdown
# D
@design d@r1

## R1
@req r1@r1
Norm.

@example Uses [r1](sinter:#r1@r1) and [missing](sinter:#nope@r1).
```

The parent requirement `d#r1` excludes the `@example` block from its
[hashed lines](sinter:#hashed-line@r1) and `edges`, producing
`req:35cebe414f86a9701447e1818f52b009`:

```json
{"edges":[{"kind":"about","to":"name:1e78c58765669d51857b196ddab3a206"}],"kind":"req","label":"r1","name":"d#r1","text":"paragraph: Norm.\n","v":1}
```

Its 1-based `example` object
(`example:414b23ecdbfcf4ca9c1d086448fa12cc`) has its own
[normalized lines](sinter:#normalized-line@r1) and resolves both inline
citations locally through
[canonical-target](sinter:#canonical-target@r1) (`#r1@r1` yields the
`"pin"` object with `"target-kind":"req"`, while `#nope@r1` yields the
`"pin"` object without `"target-kind"`):

```json
{"edges":[{"kind":"about","to":"name:1e78c58765669d51857b196ddab3a206"},{"kind":"cites","to":"pin:8b1b22067c884a86ccd145270c4e5c7f"},{"kind":"cites","to":"pin:cd235a8da07db0a510526113df731f65"}],"index":1,"kind":"example","text":"paragraph: Uses {link{r1}{sinter:pin:8b1b22067c884a86ccd145270c4e5c7f}} and {link{missing}{sinter:pin:cd235a8da07db0a510526113df731f65}}.\n","v":1}
```

### Returning canonical objects

@req give-canonical-objects@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
        read-defined-encodings@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{
        tree@r1, declared-item@r1, object@r1, content-hash@r1,
        content-id@r1,
    },
    #{
        file-readers@r1, example-block@r1, canonical-object@r1,
    },
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces` (`read-defined-encodings`,
`give-results-over-canonical-objects`):

- When a conforming program returns the canonical object, content hash,
  and content ID of a declared item of the tree, the conforming program
  must return its `canonical-object`, content hash, and content ID.
- When a conforming program returns the canonical `example` objects of
  the tree, the conforming program must return once each `example-block`
  of each declared item of the tree, identified by its parent declared
  item and 1-based index, together with its canonical object, content
  hash, and content ID.

When `file-readers` or `external-namespaces` is invalid, the conforming
program must return no canonical object, content hash, or content ID
(`reject-invalid-inputs`).

## Edges, extern directives, and tree findings

@spec edges-and-findings@r1

Citation edges link declared items, examples, tests, and sites across
files, while `@extern` directives connect designs and top-level
specifications to held items in other files. Tree findings flag invalid
targets, name duplicates, dangling citations, invalid edges, misplaced
declarations, and extern mismatches.

### Definitions

#### Tree edges

@term tree-edge@r1
@cites {
    identifiers#{
        citation@r1, citation-entry@r1, inline-citation@r1,
        external-id@r1, external-namespaces@r1,
    },
    ontology#{
        edge@r1, edge-source@r1, tree@r1, declared-item@r1,
        item-name@r1, computed-identity@r1, external-item@r1,
    },
    #{
        accepted-input@r1, example-block@r1, canonical-target@r1,
        item-part@r1,
    },
}

The **tree edges** of a `tree` are the citation edges (`cites`,
`satisfies`, `verifies`, `refines`, and `supersedes`) from these two
sources:

- each `citation-entry` of each accepted `citation` in a read file that
  does not lie on any file line of an `example-block`, with edge kind
  equal to the citation word without `@` and source equal to the item,
  test, or site in which the citation stands (`item-part`), or none;
- each accepted `inline-citation` in a read file, with edge kind
  `cites` and source equal to the item, `example` object, test, or site
  in which the inline citation stands (`item-part`), or none, including
  any accepted inline citation inside an `example-block`, whose source
  is that `example` object rather than its parent declared item
  (`edge-source`).

Edges of structural and record kinds (`about`, `items`, `judges`,
`revises`, and `withdraws`) are not tree edges. The **file** of a tree
edge is the read file of its `accepted-input`.

These rules determine the **cited item** of a tree edge in the tree (or
none when they produce no item):

- **Target `"pin"` or `"name"` (`canonical-target`,
  `computed-identity`):** the one declared item of the tree whose
  `item-name` equals the expanded name of the edge, or none when zero or
  two or more declared items of the tree have that name.
- **Target `"ext"`:** the `external-item` named by its `external-ref`
  (`external-id`, `external-namespaces`).

#### Extern directives

@term extern-directive@r1
@cites {
    identifiers#{
        extern-line@r1, directive@r1, kind-word@r1, part-name@r1,
        match@r1,
    },
    ontology#{declared-item@r1, containment@r1, item-name@r1},
    #{
        accepted-input@r1, example-block@r1, tag-text@r1, item-file@r1,
        slug-owner@r1, item-part@r1, tree-containment@r1,
    },
}

An `@extern` line (`directive`, `extern-line`) that is a line of a
`tag-text`, that is an `accepted-input` of a tree, that does not lie on
any file line of an `example-block`, and that stands (`item-part`) in a
`design` `C` or a top-level specification `C` (`slug-owner`) states one
**extern directive** of `C`. Its **kind word** is the text that
`kind-word` matches in the match of that line by `extern-line`. Its
**part name** is the text that `part-name` matches in that match. Its
**name** is the name of `C`, `#`, and its part name.

An `@extern` line that stands in neither a `design` nor a top-level
specification states no extern directive.

An extern directive of a `design` `D` is **valid** when, and only when,
one of these conditions holds for a declared item `x`:

- its kind word is `spec`, and `D` holds (`tree-containment`) a declared
  item `x` of the kind `spec` whose name equals the extern directive's
  name and whose file (`item-file`) is not the file of `D`;
- its kind word is `req`, `schema`, `atom`, or `term`, and `D` holds
  directly (`tree-containment`) a declared item `x` of that kind whose
  name equals the extern directive's name and whose file (`item-file`)
  is not the file of `D`.

An extern directive of a top-level specification `S` is **valid** when,
and only when, its kind word is `req`, `schema`, `atom`, or `term`
(never `spec`), and `S` holds (`tree-containment`) a declared item `x`
of that kind whose name equals the extern directive's name and whose
file (`item-file`) is not the file of `S`.

#### Edge finding subjects

@term edge-finding-subject@r1
@cites {
    findings#finding-subject@r1,
    identifiers#{citation-entry@r1, inline-citation@r1},
    ontology#{content-id@r1, edge@r1, declared-item@r1, object-kind@r1},
    text#{character@r1, text@r1},
    #{
        origin@r1, slice-location@r1, canonical-target@r1,
        canonical-object@r1,
    },
}

For a declared item or an `example` object whose `canonical-object` has
`content-id` `s`, a **canonical edge** of that source is an element
`{"kind":k,"to":t}` of the `edges` member of that `canonical-object`
where `k` is one of the five citation edge kinds (`cites`, `satisfies`,
`verifies`, `refines`, or `supersedes`) and `t` is a `canonical-target`
`content-id`. The **edge finding subject** of that canonical edge is the
`finding-subject` formed by `s`, then a space (U+0020), then `k`, then a
space (U+0020), then `t`:
`<source-content-id> <edge-kind> <target-content-id>` (such as
`example:<32 hex> cites <target-content-id>` when the source is an
`example` object).

The **object edge location** of that canonical edge in a tree is:

- when exactly one `citation-entry` or `inline-citation` across the tree
  produces that canonical edge: the `slice-location` of the `origin`
  slice of that citation entry or inline citation in the text of its
  read file;
- when two or more occurrences in the tree produce that same canonical
  edge: no location.

#### Invalid-target findings

@atom invalid-target-finding@r1
@cites {
    identifiers#{
        tag-line@r1, link@r1, citation@r1, citation-entry@r1,
        inline-citation@r1, inline-destination@r1, part-name@r1,
        tag-line-text@r1, line-result@r1, link-result@r1, match@r1,
    },
    #{
        accepted-input@r1, example-block@r1, origin@r1,
        origin-position@r1, home-container@r1, position-subject@r1,
        slice-location@r1, tree-finding@r1,
    },
}

A tree has one `tree-finding` of the class `invalid-target` for each
`X` among these four cases:

- each tag-line input of the tree (a tag line with its continuation
  lines) that does not lie on any file line of an `example-block` and
  whose `line-result` is `"invalid"` (`accepted-input`);
- each `link` input of the tree whose `link-result` is `"invalid"`
  (`accepted-input`);
- each `citation-entry` of an accepted `citation` (outside every
  `example-block`) whose entry name is `#` and a `part-name`, when that
  citation has no `home-container`;
- each accepted `inline-citation` for which the text that `name`
  matches in the match of its destination by `inline-destination` is
  `#` followed by a `part-name`, when that inline citation has no
  `home-container`.

When `X` is a tag-line input, let `Y` be its `tag-line-text`; otherwise
let `Y` be `X` itself (the link, the citation entry, or the inline
citation). The subject of the finding is the `position-subject` of the
`origin-position` of `Y`, and the location of the finding is the
`slice-location` of the `origin` slice of `Y` in the text of its file.

#### Duplicate findings

@atom duplicate-finding@r1
@cites {
    ontology#{declared-item@r1, item-name@r1},
    text#{character@r1, text@r1},
    #{name-set@r1, slug-owner@r1, tree-finding@r1},
}

The **ASCII lowercase folding** of a `text` replaces each ASCII
uppercase letter (`U+0041` to `U+005A`, `character`) with the
corresponding ASCII lowercase letter (`U+0061` to `U+007A`).

For each `name-set` of a tree and each maximal group of two or more
declared items in that set whose names have equal ASCII lowercase
foldings, the tree has one `tree-finding` of the class `duplicate`, with
no location:

- for the shared set, the subject is the ASCII lowercase folding of
  their names;
- for the set of a `design` `D` or of a top-level specification `S`
  (`slug-owner`), the subject is the exact name of `D` or `S`, then `#`,
  then the ASCII lowercase folding of their part names.

#### Dangling findings

@atom dangling-finding@r1
@cites {
    identifiers#{citation-entry@r1, inline-citation@r1, part-name@r1},
    ontology#{edge@r1, declared-item@r1, object-kind@r1},
    #{
        tree-edge@r1, canonical-object@r1, home-container@r1, origin@r1,
        origin-position@r1, position-subject@r1,
        edge-finding-subject@r1, slice-location@r1, tree-finding@r1,
    },
}

A tree has one `tree-finding` of the class `dangling` for each
`tree-edge` that has no cited item, excluding the two no-home-container
cases (a citation entry or inline citation whose entry name is `#` and a
`part-name` with no `home-container`):

- When the source of the edge is a declared item or an `example` object:
  one finding per distinct canonical edge
  `<source-content-id> <edge-kind> <target-content-id>`, with its
  `edge-finding-subject` and object edge location
  (`edge-finding-subject`).
- When the source of the edge is a test, a site, or none: subject is
  the `position-subject` of the `origin-position` of its citation entry
  or inline citation, and location is the `slice-location` of the
  `origin` slice of that citation entry or inline citation in its file.

#### Invalid-edge findings

@atom invalid-edge-finding@r1
@cites {
    identifiers#{
        citation-entry@r1, inline-citation@r1, external-target@r1,
        kind-word@r1,
    },
    ontology#{
        edge@r1, edge-source@r1, declared-item@r1, external-item@r1,
        object-kind@r1, cites-edge@r1, satisfies-edge@r1,
        verifies-edge@r1, refines-edge@r1, supersedes-edge@r1,
    },
    #{
        tree-edge@r1, canonical-object@r1, origin@r1,
        origin-position@r1, position-subject@r1,
        edge-finding-subject@r1, slice-location@r1, tree-finding@r1,
    },
}

A written `kind-word` states the item kinds in this table, and states no
object of another kind:

| written kind word | stated item kinds |
|---|---|
| `design` | `design` |
| `spec` | `spec`, or `external-item` |
| `req` | `req` |
| `schema` | `schema` |
| `atom` | `atom` |
| `term` | `term`, or `external-item` |
| `decision` | `decision` |

Three conditions apply to each `tree-edge`:

1. **Source condition:** the edge has no source, or its source is not of
   a kind that its edge kind permits as its source (`cites-edge`,
   `satisfies-edge`, `verifies-edge`, `refines-edge`,
   `supersedes-edge`).
2. **Cited kind condition:** the edge has a cited item, and that cited
   item is not of a kind that the edge's kind permits as its cited item
   (`cites-edge`, `satisfies-edge`, `verifies-edge`, `refines-edge`,
   `supersedes-edge`). For a `refines` or `supersedes` edge that has no
   source or whose source is not a declared item, this condition is
   instead that the cited item is not a declared item.
3. **Written kind word condition:** the edge has a cited item, and its
   citation entry or inline citation starts with a written `kind-word`
   that does not state the kind of that cited item per the table in this
   item (including before an `external-target`).

A tree has these `tree-finding` values of the class `invalid-edge`:

- When the source of the edge is a declared item or an `example` object:
  when condition 1 or condition 2 (or both) holds, one finding per
  distinct canonical edge
  `<source-content-id> <edge-kind> <target-content-id>`, with its
  `edge-finding-subject` and object edge location
  (`edge-finding-subject`); when condition 3 holds, one finding whose
  subject is the `position-subject` of the `origin-position` of its
  citation entry or inline citation and whose location is the
  `slice-location` of the `origin` slice of that citation entry or
  inline citation in its file.
- When the source of the edge is a test, a site, or none, and condition
  1, condition 2, or condition 3 (or any combination) holds: one finding
  whose subject is the `position-subject` of the `origin-position` of
  its citation entry or inline citation and whose location is the
  `slice-location` of the `origin` slice of that citation entry or
  inline citation in its file.

#### Misplaced-declaration findings

@atom misplaced-declaration-finding@r1
@cites {
    identifiers#{
        declaration@r1, extern-line@r1, target@r1, full-name@r1,
        tag-line-text@r1,
    },
    ontology#{declared-item@r1, containment@r1, edge-source@r1},
    #{
        read-file@r1, accepted-input@r1, example-block@r1,
        item-file@r1, tag-text@r1, declaration-scope@r1, slug-owner@r1,
        tree-containment@r1, item-part@r1, innermost-item@r1,
        origin@r1, origin-position@r1, position-subject@r1,
        slice-location@r1, tree-finding@r1,
    },
}

A tree has one `tree-finding` of the class `misplaced-declaration` for
each `declaration` of a declared item `d` of the tree that meets one or
more of the first eight conditions, and for each `@extern` line that
meets the ninth condition:

1. `d` is of the kind `design`, and its file is a code file
   (`read-file`).
2. `d` is of the kind `design`, and its declaration lies in the
   `declaration-scope` of another `design` or of a `spec` in the same
   file.
3. `d` is of the kind `spec`, `req`, `schema`, `atom`, or `term`; the
   innermost `design` in whose `declaration-scope` its declaration lies
   (`innermost-item`) is `D`; and `d` does not belong
   (`tree-containment`) to `D`.
4. `d` is of the kind `req`, `schema`, `atom`, or `term`; the innermost
   `spec` in whose `declaration-scope` its declaration lies
   (`innermost-item`) is `S`; and `d` does not belong
   (`tree-containment`) to `S`.
5. `d` is of the kind `spec`, and its declaration lies in the
   `declaration-scope` of another `spec` in the same file.
6. `d` is of the kind `req`, `schema`, `atom`, or `term`, and `d`
   belongs (`tree-containment`) to neither a `design` nor a `spec`.
7. `d` is of the kind `spec`, `d` belongs (`tree-containment`) to no
   `design`, and the name in the `target` of the declaration of `d` is a
   `full-name`.
8. `d` is of the kind `req`, `schema`, `atom`, or `term`; the name in
   the `target` of the declaration of `d` is a `full-name`; the file of
   `d` is a Markdown file; and either:
   - `d` belongs (`tree-containment`) to a `design` `D`, the file of `d`
     is not the file of `D`, and, when `d` also belongs to a `spec` `S`,
     the file of `d` is not the file of `S`; or
   - `d` belongs to a top-level specification `S` (`slug-owner`), and
     the file of `d` is not the file of `S`.
9. The line is an `@extern` line (`extern-line`) that is a line of a
   `tag-text`, that is an `accepted-input`, that does not lie on any
   file line of an `example-block`, and that stands (`item-part`) in
   neither a `design` nor a top-level specification (`slug-owner`).

The subject of the finding is the `position-subject` of the
`origin-position` of the `tag-line-text` of the declaration or
`@extern` line. The location of the finding is the `slice-location` of
the `origin` slice of that text in its file.

#### Extern-mismatch findings

@atom extern-mismatch-finding@r1
@cites {
    identifiers#{tag-line-text@r1, kind-word@r1, part-name@r1},
    ontology#{
        containment@r1, item-name@r1, declared-item@r1, object-kind@r1,
    },
    #{
        item-file@r1, slug-owner@r1, tree-containment@r1,
        extern-directive@r1, origin@r1, origin-position@r1,
        position-subject@r1, slice-location@r1, tree-finding@r1,
    },
}

A tree has these `tree-finding` values of the class `extern-mismatch`:

- one for each `extern-directive` of the tree that is not valid. Its
  subject is the `position-subject` of the `origin-position` of the
  `tag-line-text` of that `@extern` line, and its location is the
  `slice-location` of the `origin` slice of that text in the file of
  that `@extern` line.
- one for each `design` `D` and each declared item `x` that is either a
  `spec` that `D` holds, or an item of the kind `req`, `schema`, `atom`,
  or `term` that `D` holds directly (`tree-containment`), when both of
  these conditions hold: the file of `x` (`item-file`) is not the file
  of `D`, and `D` has no `extern-directive` whose part name equals the
  part name of the name of `x` and whose kind word equals the object
  kind word of `x` (`spec`, `req`, `schema`, `atom`, or `term`). Its
  subject is the `position-subject` of the `origin-position` of the
  `tag-line-text` of the declaration of `x`, and its location is the
  `slice-location` of the `origin` slice of that text in the file of
  `x`.
- one for each top-level specification `S` (`slug-owner`) and each
  declared item `x` of the kind `req`, `schema`, `atom`, or `term` that
  `S` holds (`tree-containment`), when both of these conditions hold:
  the file of `x` (`item-file`) is not the file of `S`, and `S` has no
  `extern-directive` whose part name equals the part name of the name of
  `x` and whose kind word equals the object kind word of `x` (`req`,
  `schema`, `atom`, or `term`). Its subject is the `position-subject` of
  the `origin-position` of the `tag-line-text` of the declaration of
  `x`, and its location is the `slice-location` of the `origin` slice of
  that text in the file of `x`.

### Returning edges

@req give-edges@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#{
        external-namespaces@r1, citation-entry@r1, inline-citation@r1,
    },
    ontology#{edge@r1, edge-source@r1, tree@r1, content-id@r1},
    #{file-readers@r1, tree-edge@r1, origin-position@r1},
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when returning the edges of that tree, a
conforming program must return each `tree-edge` of the tree once (and
no other edge) with:

- the file of that edge;
- the `origin-position` of its `citation-entry` or `inline-citation`;
- the kind of edge;
- its canonical target `content-id`;
- its source (`edge-source`), or that the edge has no source; and
- its cited item, or that the edge has no cited item.

When `file-readers` or `external-namespaces` is invalid, the program
must return no edges (`reject-invalid-inputs`).

### Returning extern directives

@req give-extern-directives@r1
@cites {
    conformance#{conforming-program@r1, reject-invalid-inputs@r1},
    identifiers#{external-namespaces@r1, tag-line-text@r1},
    ontology#{tree@r1, declared-item@r1},
    #{file-readers@r1, extern-directive@r1, origin-position@r1},
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when returning the extern directives of that
tree, a conforming program must return each `extern-directive` of the
tree once (and no other extern directive) with the file and
`origin-position` of the `tag-line-text` of its `@extern` line, the
`design` or top-level `spec` of that extern directive, and whether that
extern directive is valid. When `file-readers` or `external-namespaces`
is invalid, the program must return no extern directives
(`reject-invalid-inputs`).

### Returning tree findings

@req give-tree-findings@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
        give-results-over-canonical-objects@r1,
    },
    identifiers#external-namespaces@r1,
    ontology#{finding-class@r1, tree@r1},
    #{
        file-readers@r1, tree-finding@r1, invalid-target-finding@r1,
        duplicate-finding@r1, dangling-finding@r1,
        invalid-edge-finding@r1, misplaced-declaration-finding@r1,
        extern-mismatch-finding@r1,
    },
}

Given a `tree` and valid bindings of `file-readers` and
`external-namespaces`, when returning findings of the tree of any of the
six classes `invalid-target`, `duplicate`, `dangling`, `invalid-edge`,
`misplaced-declaration`, and `extern-mismatch`, a conforming program
must return each `tree-finding` of that class that the tree has once,
and no other finding of that class
(`give-results-over-canonical-objects`).

When `file-readers` or `external-namespaces` is invalid, the program
must return no finding of any of these six classes
(`reject-invalid-inputs`).

## Test vectors

Test vectors for this design live in
[`documents.test-vectors.jsonl`](documents.test-vectors.jsonl) as a
test-vector set under
[test-vectors](sinter:data-forms#test-vectors@r1). Two groups cover pure
Markdown trees (`markdown`) and trees with code files (`code`). Neither
group uses `result` or `needs`.

### Shared vector encoding

@schema vector-encoding@r1
@cites {
    rfc/8259,
    text#{
        text@r1, slice@r1, position@r1, byte-sequence@r1,
        valid-utf-8@r1, utf-8-text@r1, code-point-order@r1,
    },
    files#path@r1,
    data-forms#{json-value@r1, index@r1, hex-text@r1},
    identifiers#{
        external-namespaces@r1, namespace-name@r1, external-id@r1,
        status-tag@r1,
    },
    ontology#{
        tree@r1, declared-item@r1, containment@r1, site@r1, test@r1,
        edge@r1, edge-source@r1, external-item@r1, finding-class@r1,
        content-id@r1, object-kind@r1,
    },
    findings#{location@r1, finding-subject@r1},
    #{
        file-readers@r1, read-file@r1, origin-position@r1,
        position-order@r1, example-block@r1, extent@r1,
        canonical-object@r1, tree-containment@r1, tree-site@r1,
        tree-edge@r1, extern-directive@r1, tree-finding@r1,
    },
}

The two vector groups of this design share these RFC 8259 JSON encodings
in `input` and `values` (every JSON object has only its listed members):

- **file content:** a `utf-8-text` string when `valid-utf-8`, or
  `{"bytes": "<hex>"}` (`hex-text` of the `byte-sequence`) otherwise.
- **slice:** `{"from": int, "to": int}` (boundaries of the file's
  `text`, `text#slice`).
- **position:** `{"line": int, "column": int}` (1-based line and
  column, `text#position`).
- **location:** `{"path": string}` (valid `path` with no span) or
  `{"path": string, "span": slice}` (`findings#location`).
- **reference:** one of `{"item": k}` (1-based `index` `k` in
  `values.items`), `{"example": i, "of": k}` (1-based `index` `i` of an
  `example-block` on item `k`), `{"site": k}` (1-based `index` `k` in
  `values.sites`), `{"test": k}` (1-based `index` `k` in
  `values.tests`, in group `code` only), or `{"external": t}`
  (`external-ref` text `t` of an `external-item`).

Shared `input` and `values` members across both groups:

| field | type | meaning |
|---|---|---|
| `input.files` | object | input `tree`, mapping each file's valid `path` to its file content |
| `input.external-namespaces` | array of strings | binding of `external-namespaces` (`namespace-name` strings; element order has no meaning; no two elements are equal) |
| `values.read-files` | object (optional) | maps each `read-file` valid `path` to the 1-based `index` in `input.file-readers` of the first matching pair |
| `values.items[]` | array of objects (optional) | declared items sorted by `code-point-order` of `file`, then `position-order` of `at` |
| `values.items[].kind` | string | object kind word: `design`, `spec`, `req`, `schema`, `atom`, `term`, or `decision` |
| `values.items[].name` | string | resolved item name |
| `values.items[].file` | string | valid `path` of the item's file |
| `values.items[].at` | position | `origin-position` of the declaration |
| `values.items[].extent` | array of slices | file lines of the item's `extent`, in order |
| `values.items[].content-id` | string | `content-id` of the item's `canonical-object` |
| `values.items[].object` | `json-value` object | item's canonical object |
| `values.items[].design` | integer (optional) | 1-based `index` in `items` of the containing `design` (`tree-containment`) |
| `values.items[].specification` | integer (optional) | 1-based `index` in `items` of the containing `spec` (`tree-containment`) |
| `values.examples[]` | array of objects (optional) | `example` objects of declared items, sorted by `(of, index)` |
| `values.examples[].of` | integer | 1-based `index` in `items` of the parent declared item |
| `values.examples[].index` | integer (`>= 1`) | 1-based index of the `example-block` on its parent |
| `values.examples[].content-id` | string | `content-id` of the `example` object |
| `values.examples[].object` | `json-value` object | canonical `example` object |
| `values.sites[]` | array of objects (optional) | `tree-site` values sorted by `code-point-order` of `file`, then start boundary of first line |
| `values.sites[].file` | string | valid `path` of the site's file |
| `values.sites[].lines` | array of slices | file lines of the site, in order |
| `values.edges[]` | array of objects (optional) | `tree-edge` values sorted by `code-point-order` of `file`, `position-order` of `at`, `code-point-order` of `kind`, then `code-point-order` of `to` |
| `values.edges[].kind` | string | citation edge kind (`cites`, `satisfies`, `verifies`, `refines`, or `supersedes`) |
| `values.edges[].file` | string | valid `path` of the edge's file |
| `values.edges[].at` | position | `origin-position` of the citation entry or inline citation |
| `values.edges[].to` | string | canonical target `content-id` |
| `values.edges[].source` | reference (optional) | edge source (`edge-source`, including `{"example": i, "of": k}` for inline citations inside `@example`); absent when no source |
| `values.edges[].cited` | reference (optional) | cited item; absent when none |
| `values.status-tags[]` | array of objects (optional) | accepted `status-tag` inputs outside `example-block`s, sorted by `code-point-order` of `file`, then `position-order` of `at` |
| `values.status-tags[].file` | string | valid `path` of the status tag's file |
| `values.status-tags[].at` | position | `origin-position` of the status tag |
| `values.status-tags[].item` | reference (optional) | what the status tag stands in; absent when none |
| `values.extern-directives[]` | array of objects (optional) | `extern-directive` values sorted by `code-point-order` of `file`, then `position-order` of `at` |
| `values.extern-directives[].file` | string | valid `path` of the `@extern` line's file |
| `values.extern-directives[].at` | position | `origin-position` of the `@extern` line |
| `values.extern-directives[].owner` | integer | 1-based `index` in `items` of the directive's `design` or top-level `spec` |
| `values.extern-directives[].valid` | boolean | whether the `extern-directive` is valid |
| `values.findings[]` | array of objects (optional) | `tree-finding` values of all nine classes sorted by `code-point-order` of `class`, then `subject` |
| `values.findings[].class` | string | `finding-class` slug |
| `values.findings[].subject` | string | `finding-subject` |
| `values.findings[].location` | location (optional) | finding `location`; absent when no location |

Each group schema specifies when `values` is `{}` for invalid inputs.
When `values` is `{}`, a conforming program returns none of the outputs
listed in this table. When a program returns an output represented by a
present member, its output matches that member, and for any absent
optional field on an element, the program returns that the element has
no such value.

### Markdown vectors

@schema markdown-vector@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
    },
    files#{path@r1, path-set@r1},
    data-forms#{
        test-vector-set@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    #{
        file-readers@r1, vector-encoding@r1,
        give-read-files@r1, give-file-findings@r1,
        give-declared-items@r1, give-sites@r1,
        give-status-tag-items@r1, give-canonical-objects@r1,
        give-containment@r1, give-edges@r1, give-extern-directives@r1,
        give-tree-findings@r1,
    },
}

`markdown-vector` is a `group-schema` for group `markdown` on trees
with no code files. Each line is a `vector-line` in the
`test-vector-set`, omits `result` and `needs`, follows `vector-meaning`,
and uses the encodings and shared `input` and `values` members of
`vector-encoding`, testing `give-read-files`, `give-file-findings`,
`give-declared-items`, `give-sites`, `give-status-tag-items`,
`give-canonical-objects`, `give-containment`, `give-edges`,
`give-extern-directives`, `give-tree-findings`, and
`reject-invalid-inputs`.

| field | type | meaning |
|---|---|---|
| `input.file-readers` | array of arrays | one `path-set` string array per pair in `file-readers` order, each paired with reader `"markdown"` |

Invalid-input omission in `values`:

- When `file-readers` or `external-namespaces` is invalid, `values` is
  `{}` (every listed output requirement returns no output when either
  binding is invalid).
- Otherwise, `values` has all eight shared members of `vector-encoding`.

@example Sample lines testing
[give-read-files](sinter:#give-read-files@r1),
[give-file-findings](sinter:#give-file-findings@r1), and
[reject-invalid-inputs](sinter:conformance#reject-invalid-inputs@r1)
for invalid [file-readers](sinter:#file-readers@r1) and invalid
[external-namespaces](sinter:identifiers#external-namespaces@r1)
bindings ([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#markdown-vector@r1","group":"markdown","input":{"external-namespaces":["gh"],"file-readers":[["!docs/old/"]],"files":{"docs/a.md":"# A\n@design a@v1\n"}},"note":"a path set whose members are all ! members is not valid","values":{}}
{"form":"#markdown-vector@r1","group":"markdown","input":{"external-namespaces":["gh-"],"file-readers":[["docs/"]],"files":{"docs/d.md":"# D\n@design d@v1\n"}},"note":"a namespace name ending with a hyphen makes the binding of external-namespaces invalid and gives no output","values":{}}
```

### Code vectors

@schema code-vector@r1
@cites {
    conformance#{
        conforming-program@r1, reject-invalid-inputs@r1,
    },
    text#{slice@r1, valid-utf-8@r1, code-point-order@r1},
    files#{path@r1, path-set@r1},
    data-forms#{
        test-vector-set@r1, vector-line@r1, group-schema@r1,
        vector-meaning@r1,
    },
    identifiers#external-namespaces@r1,
    packs#{
        valid-pack@r1, comment-sigil@r1, foreign-tag-word@r1,
        file-parse@r1, parse-result@r1, node-slice@r1,
        parse-tree-order@r1, comment-node@r1, definition-node@r1,
        decoration-node@r1, test-node@r1, test-name@r1,
    },
    #{
        file-readers@r1, comment-sequence@r1, attachment@r1,
        file-test@r1, code-hash@r1, vector-encoding@r1,
        give-read-files@r1, give-file-findings@r1,
        give-tests@r1, compute-code-hashes@r1,
        give-declared-items@r1, give-sites@r1,
        give-status-tag-items@r1, give-canonical-objects@r1,
        give-containment@r1, give-edges@r1, give-extern-directives@r1,
        give-tree-findings@r1,
    },
}

`code-vector` is a `group-schema` for group `code` on trees that can
contain code files. Each line is a `vector-line` in the `test-vector-set`,
omits `result` and `needs`, follows `vector-meaning`, and uses the
encodings and shared `input` and `values` members of `vector-encoding`,
testing `give-read-files`, `give-file-findings`, `give-tests`,
`compute-code-hashes`, `give-declared-items`, `give-sites`,
`give-status-tag-items`, `give-canonical-objects`, `give-containment`,
`give-edges`, `give-extern-directives`, `give-tree-findings`, and
`reject-invalid-inputs`.

A **name path** (`test-name`) is an array of own names in order, where
each own name is an array of piece objects (`{"text": string}` for a
text piece or `{"placeholder": string}` for a placeholder). References
can use `{"test": k}` (1-based index in `values.tests`).

| field | type | meaning |
|---|---|---|
| `input.file-readers[]` | array of objects | pairs of `file-readers` in order |
| `input.file-readers[].paths` | array of strings | `path-set` of the pair |
| `input.file-readers[].reader` | string or object | `"markdown"`, or a pack object standing for a `valid-pack` |
| `input.file-readers[].reader.line` | array of strings | line `comment-sigil` strings of the pack's descriptor, in order |
| `input.file-readers[].reader.inner` | array of strings | inner `comment-sigil` strings of the pack's descriptor, in order |
| `input.file-readers[].reader.foreign-tags` | array of strings | `foreign-tag-word` strings of the pack's descriptor, in order |
| `input.file-readers[].reader.block` | array of 2-string arrays | `[opening-sigil, closing-sigil]` pairs of the pack's descriptor, in order |
| `input.file-readers[].reader.parses` | object | maps each `valid-utf-8` read file matched by this pair (and no earlier pair) to its `file-parse` object: `{"result": parse-result}` plus `nodes[]` only when `result` is `"parsed"` |
| `input.file-readers[].reader.parses.<path>.nodes[]` | array of objects | every `comment-node`, `definition-node`, `decoration-node`, and `test-node` in `parse-tree-order`, each having `slice` (`node-slice`) plus applicable kind members: `comment` (`"tagged"` or `"untagged"`), `body` (array of `slice`s of body nodes in `parse-tree-order`), `decoration` (`true`), and `test` (name path); a node that is both a definition node and a test node carries both `body` and `test` |
| `values.tests[]` | array of objects (optional) | `file-test` entries sorted by `code-point-order` of `file`, start boundary of `code`, then `parse-tree-order` of `test-node` |
| `values.tests[].file` | string | valid `path` of the test's file |
| `values.tests[].name` | name path | `test-name` of the test |
| `values.tests[].code` | slice | code slice of the test |
| `values.tests[].comments` | array of slices | slices of attached `comment-sequence`s on the test, sorted by start boundary |
| `values.code-hashes[]` | array of objects (optional) | `code-hash` entries sorted by `code-point-order` of `file`, then start boundary of `comments` |
| `values.code-hashes[].file` | string | valid `path` of the comment sequence's file |
| `values.code-hashes[].comments` | slice | slice from start to end boundary of the `comment-sequence` |
| `values.code-hashes[].code-text` | string | normalized code text of the `attachment` target |
| `values.code-hashes[].code-hash` | string | 64-character SHA-256 hex digest of `code-text` |

In `nodes[]`, for every element and every later element, either the
later element's `slice` lies within the earlier element's `slice` or
the earlier element's `slice` ends at or before the later element's
`slice` starts (`node-slice`, `parse-tree-order`). Under a valid
`file-readers` binding, each pack reader's `parses` object has no other
key; under an invalid `file-readers` binding, each key of `parses` is a
valid `path` mapped to a parse object. Each element of `nodes[]` carries
at least one of `comment`, `body`, `decoration`, or `test`; `body` is
non-empty; and `test` has at least one own name. The input stands for
every binding of `file-readers` whose pairs have those path sets,
`"markdown"` readers, and valid packs with those comment sigils and
foreign tag words that produce those `file-parse` results on those
files.

Invalid-input omission in `values`:

- When `file-readers` or `external-namespaces` is invalid, `values` is
  `{}` (every listed output requirement returns no output when either
  binding is invalid, including no tests, no code texts, and no code
  hashes).
- Otherwise, `values` has `tests`, `code-hashes`, and all eight shared
  members of `vector-encoding`.

@example Sample lines testing
[give-file-findings](sinter:#give-file-findings@r1) on unreadable code
files and [give-tests](sinter:#give-tests@r1) with an empty
[test-name](sinter:packs#test-name@r1)
([vector-line](sinter:data-forms#vector-line@r1)):

```json
{"form":"#code-vector@r1","group":"code","input":{"external-namespaces":["gh"],"file-readers":[{"paths":["lib/"],"reader":{"block":[],"foreign-tags":[],"inner":[],"line":["//"],"parses":{"lib/a.rs":{"result":"parse failure"},"lib/b.rs":{"result":"no grammar"}}}}],"files":{"lib/a.rs":"// @req a@v1\n","lib/b.rs":"// @req b@v1\n","lib/c.rs":{"bytes":"2f2f20ff0a"}}},"note":"a code file cannot be read when its parse has the result no grammar or parse failure, or when its content is not valid UTF-8","values":{"code-hashes":[],"edges":[],"examples":[],"extern-directives":[],"findings":[{"class":"parse-error","location":{"path":"lib/a.rs"},"subject":"lib/a.rs"},{"class":"parse-error","location":{"path":"lib/b.rs"},"subject":"lib/b.rs"},{"class":"parse-error","location":{"path":"lib/c.rs"},"subject":"lib/c.rs"}],"items":[],"read-files":{"lib/a.rs":1,"lib/b.rs":1,"lib/c.rs":1},"sites":[],"status-tags":[],"tests":[]}}
{"form":"#code-vector@r1","group":"code","input":{"external-namespaces":["gh"],"file-readers":[{"paths":["tests/"],"reader":{"block":[],"foreign-tags":[],"inner":[],"line":["//"],"parses":{"tests/a.test.ts":{"nodes":[{"slice":{"from":0,"to":4},"test":[[]]}],"result":"parsed"}}}}],"files":{"tests/a.test.ts":"it()\n"}},"note":"a test node whose kept matches capture no node under name or placeholder has an own name with no piece (packs test-name), and that is the name of its test (file-test)","values":{"code-hashes":[],"edges":[],"examples":[],"extern-directives":[],"findings":[],"items":[],"read-files":{"tests/a.test.ts":1},"sites":[],"status-tags":[],"tests":[{"code":{"from":0,"to":4},"comments":[],"file":"tests/a.test.ts","name":[[]]}]}}
```
