<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Identifiers
@design identifiers@r1
@cites {
    conformance@r1, text@r1, rfc/5234, rfc/7405, rfc/8259,
    commonmark/0.31.2,
}
Sinter identifiers name items and external references through tag lines, inline Markdown citations, external namespaces, and canonical entry forms.

Names, revision labels, content IDs, and external IDs identify items
inside a design and artifacts outside a repository. Tag lines in plain
text and inline citations in Markdown prose carry those references in
compact written forms. Canonical forms write each reference as a single
uniform text.

## Definitions

### Segment

@term segment@r1
@cites text#{text@r1, production@r1}

A segment is a text that matches the production `segment`:

```
alnum      = ALPHA / DIGIT
segment    = 1*alnum *( ( "-" / "_" / "." ) 1*alnum )
```

### Slug

@term slug@r1
@cites {#{segment@r1}, text#{text@r1, production@r1}}

A slug is a text that matches the production `slug`:

```
slug       = segment *( "/" segment )
```

### Part name

@term part-name@r1
@cites {#{segment@r1}, text#{text@r1, production@r1}}

A part name is a text that matches the production `part-name`:

```
part-name  = segment
```

### Full name

@term full-name@r1
@cites {#{slug@r1, part-name@r1}, text#{text@r1, production@r1}}

A full name is a text that matches the production `full-name`:

```
full-name  = slug "#" part-name
```

### Name

@term name@r1
@cites {
    #{slug@r1, part-name@r1, full-name@r1},
    text#{text@r1, production@r1},
}

A name is a text that matches the production `name`:

```
name       = slug / full-name / "#" part-name
```

### Kind word

@term kind-word@r1
@cites text#{text@r1, production@r1}

A kind word is a text that matches the production `kind-word`:

```
kind-word  = %s"atom" / %s"decision" / %s"design" / %s"req"
           / %s"schema" / %s"spec" / %s"term"
```

### Label

@term label@r1
@cites text#{text@r1, production@r1}

A label is a text that matches the production `label`:

```
label     = 1*( %x21-22 / %x24-29 / %x2B / %x2D-2E / %x30-3C
              / %x3E-3F / %x41-5A / %x5C / %x5E-7A / %x7C / %x7E )
```

@example Revision labels carry no required prefix or numbering format:
`r1`, `r2`, `v1`, `2026-01`, and `draft-2` all match `label`. Naming
revisions `r1`, `r2`, and so on is a project convention rather than a
grammar rule.

### Revision

@term revision@r1
@cites {#{label@r1}, text#{text@r1, production@r1}}

A revision is a text that matches the production `revision`:

```
revision  = label / "*"
```

The revision `*` stands for any label.

### Content ID

@term content-id@r1
@cites {
    #{match@r1, namespace-name@r1},
    text#{text@r1, hex-digit@r1, production@r1},
}

These productions define the syntax of object kind words and content IDs:

```
content-id        = object-kind-word ":" 32hex-digit
object-kind-word  = bare-kind-word / namespace-name "/" bare-kind-word
bare-kind-word    = %x61-7A *( %x61-7A / DIGIT )
                    *( "-" 1*( %x61-7A / DIGIT ) )
```

A text is an **object kind word** when both of these conditions hold:

- The text matches the production `object-kind-word`.
- When that match uses `namespace-name`, the text that `namespace-name`
  matches does not equal `sinter`.

A text is a **content ID** when it matches the production `content-id`
and, in that match, the text that `object-kind-word` matches is an object
kind word.

@example `req`, `approval`, and `acme/review` are object kind words, so
`req:0123456789abcdef0123456789abcdef` and
`acme/review:0123456789abcdef0123456789abcdef` are content IDs.
`sinter/req` is not an object kind word because its
[namespace name](sinter:#namespace-name@r1) is `sinter`.

### Match

@term match@r1
@cites text#{character@r1, text@r1, slice@r1, production@r1}

A **match** of a text by a production is one complete derivation in which
the text **matches the production**. That derivation fixes one
alternative at each `/`, one repeat count at each repetition (including
an optional sequence in `[ ]`), one terminal value at each range of
terminal values, and one letter case at each case-insensitive string
literal, such that the terminal values equal the characters of the text
in order.

In a match, each use of a rule through a rule name matches a slice of the
text: the slice that holds the characters equal to the terminal values of
that use. One rule use lies **within** another rule use when the
enclosing use reaches the inner use through rule names, directly or
through other rules.

- A match **uses** a rule when a use of that rule matches a slice in that
  match. The text that the rule matches in that match is the text of that
  slice.
- Inside a slice that a use of a first rule matches, the text that a
  second rule matches is the text of the slice of a use of the second
  rule that lies within that use of the first rule.
- A text **uses** a rule by a production when a match of that text by
  that production uses that rule.

## External namespaces

@spec external-ids@r1

External references identify artifacts outside a repository, such as
issue numbers or published standards, under named external namespaces.

### Parameters

@schema external-namespaces@r1
@cites {#{namespace-name@r1}, text#{text@r1, production@r1}}

A binding of the parameter `external-namespaces` is a finite set of
texts. Each text is an **external namespace** of the binding. A binding
can be empty.

A binding meets the schema `external-namespaces` when every text in the
binding matches the production `namespace-name`. Otherwise, the binding
does not meet the schema `external-namespaces` and is invalid.

### Definitions

#### Namespace names

@term namespace-name@r1
@cites text#{text@r1, production@r1}

The production `namespace-name` defines the valid form of a namespace
name:

```
namespace-name  = %x61-7A *( %x61-7A / DIGIT )
                  *( "-" 1*( %x61-7A / DIGIT ) )
```

#### External IDs

@term external-id@r1
@cites {
    #{part-name@r1, namespace-name@r1},
    text#{text@r1, production@r1},
}

An external ID is a text that matches the production `external-id`, and
an external reference is a text that matches the production
`external-ref`:

```
external-ref  = external-id [ "#" part-name ]
external-id   = namespace-name "/" id-text
id-text       = 1*( %x21-22 / %x24-2B / %x2D-2E / %x30-3C / %x3E-3F
                    / %x41-5A / %x5F-7A / %x7C / %x7E )
```

#### External targets

@term external-target@r1
@cites {
    #{kind-word@r1, external-namespaces@r1, external-id@r1},
    text#{text@r1, production@r1},
}

A text **starts with a kind word** when the text contains `:` and the
text before its first `:` matches the production `kind-word`. The
**unprefixed text** of a text is the text after that kind word and the
first `:` when the text starts with a kind word, and the whole text
otherwise. The **head** of a text is the prefix of its unprefixed text
before the first `#` or `@` in that unprefixed text, or the whole
unprefixed text when that unprefixed text contains no `#` or `@`.

Under a valid binding of `external-namespaces`, a text is an **external
target** when either of these conditions holds:

- The head contains `/`, and the text of the head before its first `/`
  belongs to the binding.
- The head contains no `/`, and the whole head belongs to the binding.

Under a valid binding of `external-namespaces`, a text is a **valid
external target** when both of these conditions hold:

- The text is an external target under that binding.
- The unprefixed text of that text matches the production `external-ref`.

@example Under a valid
[external-namespaces](sinter:#external-namespaces@r1) binding that holds
`gh`:

- `gh/42`, `gh/0`, and `spec:gh/42#section-1` are valid external targets
  ([kind-word](sinter:#kind-word@r1),
  [external-id](sinter:#external-id@r1)).
- `gh@r1` and `gh/42@r1` are external targets, but neither is a valid
  external target because neither unprefixed text matches `external-ref`.

### Validating external-namespace bindings

@req validate-bindings@r1
@cites {
    conformance#conforming-program@r1,
    #{external-namespaces@r1},
}

When a conforming program validates a binding of `external-namespaces`,
the program must return `"valid"` when the binding meets the schema
`external-namespaces`, and must return `"invalid"` otherwise.

### Test vectors

@schema binding-vector@r1
@cites {
    #{
        vector-line@r1, validate-bindings@r1, external-namespaces@r1,
        namespace-name@r1,
    },
    text#text@r1,
}

Group `bindings` tests `validate-bindings`. Each line meets the schema
`vector-line`.

| field | type | meaning |
|---|---|---|
| `input` | array of strings | binding of `external-namespaces` (`[]` for the empty binding; element order has no meaning; no two elements are equal) |
| `result` | string | `"valid"` when `input` meets `external-namespaces`, `"invalid"` otherwise |
| `values` | object | always `{}` (no output values) |

@example Sample lines testing
[validate-bindings](sinter:#validate-bindings@r1) with
[external-namespaces](sinter:#external-namespaces@r1):

```json
{"form":"#binding-vector@r1","group":"bindings","input":[],"result":"valid","values":{}}
{"form":"#binding-vector@r1","group":"bindings","input":["GH"],"note":"`GH` does not match `namespace-name`","result":"invalid","values":{}}
```

## Tag lines

@spec tag-lines@r1

Tag lines declare items, cite targets, mark status, carry directives,
and introduce examples in text files. A citation can continue on the
next lines while a braced list stays open.

### Definitions

#### Tag lines

@term tag-line@r1
@cites text#{character@r1, line@r1}

A tag line is a line whose first character after any leading spaces
(U+0020) and tabs (U+0009) is `@`.

#### Tag words

@term tag-word@r1
@cites {
    #{tag-line@r1},
    text#{line@r1, text@r1, slice@r1, production@r1},
}

The tag word of a tag line is the text of the longest slice of the line
that starts at the boundary immediately before the first `@` of the line
and matches the production `tag-word`:

```
tag-word  = "@" *( ALPHA / DIGIT / "-" )
```

#### Sinter tag words

@term sinter-tag-word@r1
@cites {#{tag-word@r1}, text#text@r1}

The Sinter tag words are these sixteen tag words, in five sets:

- declaration words: `@atom`, `@decision`, `@design`, `@req`, `@schema`,
  `@spec`, and `@term`;
- citation words: `@cites`, `@refines`, `@satisfies`, `@supersedes`, and
  `@verifies`;
- status word: `@deprecated`;
- directive words: `@ack` and `@extern`;
- example word: `@example`.

A tag word is a Sinter tag word when it equals one of these sixteen
texts.

#### Declarations

@term declaration@r1
@cites #{tag-line@r1, tag-word@r1, sinter-tag-word@r1}

A declaration is a tag line whose tag word is a declaration word.

#### Citations

@term citation@r1
@cites #{tag-line@r1, tag-word@r1, sinter-tag-word@r1}

A citation is a tag line whose tag word is a citation word.

#### Status tags

@term status-tag@r1
@cites #{tag-line@r1, tag-word@r1, sinter-tag-word@r1}

A status tag is a tag line whose tag word is the status word.

#### Directives

@term directive@r1
@cites #{tag-line@r1, tag-word@r1, sinter-tag-word@r1}

A directive is a tag line whose tag word is a directive word. An `@ack`
line is a directive whose tag word is `@ack`. An `@extern` line is a
directive whose tag word is `@extern`.

#### Example tags

@term example-tag@r1
@cites #{tag-line@r1, tag-word@r1, sinter-tag-word@r1}

An example tag is a tag line whose tag word is the example word
(`@example`).

#### Continuation lines

@term continuation-line@r1
@cites {
    #{tag-line@r1, tag-word@r1, citation@r1},
    text#{character@r1, text@r1, line@r1},
}

A blank line is a line that holds zero characters or holds only spaces
(U+0020) and tabs (U+0009).

Only a citation has continuation lines. A citation has continuation
lines only when the character immediately after its tag word is a space
(U+0020) or a tab (U+0009).

For such a citation, a scan determines its continuation lines and builds
a working text. The working text starts as the text of the citation's
line. The scan begins at the first character after the spaces (U+0020)
and tabs (U+0009) that immediately follow the tag word, or at the end of
the working text when no character follows them. At any position of the
scan, the brace count holds two numbers over the characters scanned from
that start before the current position: the count of `{` characters and
the count of `}` characters. At each position, one case applies:

- At a space (U+0020), at a tab (U+0009), or at the end of the working
  text, when the count of `{` does not exceed the count of `}`, the scan
  stops.
- At the end of the working text, when the count of `{` exceeds the
  count of `}` and the next line of the same text exists and is neither
  a tag line nor a blank line, that next line is a continuation line of
  the citation. The scan appends a line feed (U+000A) and the text of
  that line without its leading spaces (U+0020) and tabs (U+0009) to the
  working text, and resumes at that line feed.
- At the end of the working text, when the count of `{` exceeds the
  count of `}` and either no next line exists or the next line is a tag
  line or a blank line, the scan stops.
- At any other character, the scan reads that character (incrementing
  the count of `{` for `{` or the count of `}` for `}`) and advances to
  the next position.

The next line is the line of the same text whose 1-based line number is
1 greater than the line number of the last added continuation line, or 1
greater than the line number of the citation's line when the scan adds
no earlier continuation line.

@example An open [citation](sinter:#citation@r1) continues across
non-blank lines that are not [tag lines](sinter:#tag-line@r1); each
continuation line loses only its leading spaces and tabs:

```text
@cites #{
    segment@r1,
    slug@r1,
}
```

Because an [example tag](sinter:#example-tag@r1) is a
[tag line](sinter:#tag-line@r1), `@example text` after an unclosed
`@cites {docs@r1,` stops the continuation scan and forms its own line
input. Likewise, `@example {` followed by `x` has no continuation line
because only a [citation](sinter:#citation@r1) has continuation lines.

#### Tag-line text

@term tag-line-text@r1
@cites {
    #{tag-line@r1, tag-word@r1, citation@r1, continuation-line@r1},
    text#{character@r1, text@r1, line@r1},
}

For a citation whose character immediately after the tag word is a space
(U+0020) or a tab (U+0009), the text of the tag line is the final
working text that `continuation-line` builds when its scan stops. For
every other tag line, the text of the tag line is the text of its line.

#### Targets

@term target@r1
@cites {
    #{
        tag-line@r1, tag-word@r1, declaration@r1, citation@r1,
        directive@r1, tag-line-text@r1,
    },
    text#{character@r1, text@r1, slice@r1},
}

The target of a declaration, a citation, or an `@extern` line is the
text of the slice of the text of the tag line that starts immediately
after any spaces (U+0020) and tabs (U+0009) following the tag word. That
slice ends immediately before the first space (U+0020) or tab (U+0009)
before which the characters from the start of that slice hold no more
`{` than `}`, or at the end of the text of the tag line when no such
space or tab follows.

#### Inline descriptions

@term inline-description@r1
@cites {
    #{
        tag-line@r1, tag-word@r1, declaration@r1, citation@r1,
        status-tag@r1, directive@r1, example-tag@r1, tag-line-text@r1,
        target@r1,
    },
    text#{character@r1, text@r1},
}

The inline description of a tag line is a text (which can be empty):

- For a declaration, a citation, or an `@extern` line, the inline
  description is the text of the tag line after its target, without any
  leading spaces (U+0020) and tabs (U+0009).
- For a status tag or an example tag, the inline description is the text
  of the tag line after its tag word, without any leading spaces
  (U+0020) and tabs (U+0009).

An `@ack` line has no inline description.

#### Tag-line layout

@term tag-line-layout@r1
@cites {#{tag-line@r1}, text#{character@r1, production@r1}}

These productions define the horizontal whitespace and trailing content
of a tag line:

```
line-char = %x0-9 / %xB-D7FF / %xE000-10FFFF
indent    = *WSP
gap       = 1*WSP
rest      = [ gap *line-char ]
```

#### Declaration lines

@schema declaration-line@r1
@cites {
    #{
        declaration@r1, tag-line-layout@r1, slug@r1, full-name@r1,
        label@r1,
    },
    text#{text@r1, production@r1},
}

A text meets the schema `declaration-line` when it matches the
production `declaration-line`:

```
declaration-line  = indent ( %s"@decision" / %s"@design" )
                    gap slug "@" label rest
                  / indent ( %s"@atom" / %s"@req" / %s"@schema"
                    / %s"@spec" ) gap ( slug / full-name )
                    "@" label rest
                  / indent %s"@term" gap ( slug / full-name )
                    [ "@" label ] rest
```

#### Citation lines

@schema citation-line@r1
@cites {
    #{
        citation@r1, tag-line-text@r1, tag-line-layout@r1, kind-word@r1,
        name@r1, slug@r1, part-name@r1, label@r1, revision@r1,
        external-id@r1, match@r1,
    },
    text#{text@r1, slice@r1, production@r1},
}

These productions define the syntax of the text of a citation:

```
citation-line  = indent %s"@cites" gap ( cites-target / cites-list )
                 rest
               / indent ( %s"@refines" / %s"@satisfies"
                 / %s"@supersedes" / %s"@verifies" ) gap
                 ( fixed-target / fixed-list ) rest
cites-list     = "{" list-space cites-target
                 *( comma cites-target ) [ list-space "," ]
                 list-space "}"
fixed-list     = "{" list-space fixed-target
                 *( comma fixed-target ) [ list-space "," ]
                 list-space "}"
cites-target   = cites-single / cites-scoped
fixed-target   = fixed-single / fixed-scoped
cites-single   = [ kind-word ":" ] ( name "@" revision / external-ref )
fixed-single   = [ kind-word ":" ] ( name "@" label / external-ref )
cites-scoped   = [ kind-word ":" ] [ slug ] "#{" list-space
                 cites-part *( comma cites-part )
                 [ list-space "," ] list-space "}"
fixed-scoped   = [ kind-word ":" ] [ slug ] "#{" list-space
                 fixed-part *( comma fixed-part )
                 [ list-space "," ] list-space "}"
cites-part     = part-name "@" revision
fixed-part     = part-name "@" label
comma          = list-space "," list-space
list-space     = *( WSP / LF )
```

In a match of a text by the production `citation-line`, the entries of
the match are each slice that `cites-single` or `fixed-single` matches,
and, inside each slice that `cites-scoped` or `fixed-scoped` matches,
each slice that `cites-part` or `fixed-part` matches:

- For a `cites-single` or `fixed-single` slice, the entry name is the
  text that `name` or `external-ref` matches in that slice.
- For a `cites-part` or `fixed-part` slice inside an enclosing
  `cites-scoped` or `fixed-scoped` slice, the entry name is the text
  that `slug` matches in the enclosing slice, `#`, and the text that
  `part-name` matches in the part slice when the enclosing slice uses
  `slug`, or `#` followed by the text that `part-name` matches in the
  part slice when the enclosing slice uses no `slug`.

A text meets the schema `citation-line` when it has a match by the
production `citation-line` in which no two entries have the same entry
name.

@example `@cites {#a@r1, req:#a@r2}` fails `citation-line` because both
entries share entry name `#a` (the leading
[kind word](sinter:#kind-word@r1) and [revision](sinter:#revision@r1) do
not distinguish them). By contrast,
`@cites {catalog#descriptor@r1, catalog#size@r1}` meets `citation-line`
because the two entries have different entry names.

#### Citation entries

@term citation-entry@r1
@cites {
    #{
        citation@r1, tag-word@r1, sinter-tag-word@r1, tag-line-text@r1,
        citation-line@r1, match@r1,
    },
    text#{text@r1, slice@r1, production@r1},
}

In a match of the text of a citation by the production `citation-line`:

- A single target is a slice that `cites-single` or `fixed-single`
  matches.
- A scoped list is a slice that `cites-scoped` or `fixed-scoped`
  matches. Each slice inside a scoped list that `cites-part` or
  `fixed-part` matches stands for a single target that combines the text
  of the scoped list before its `{` and the text of that part slice.

The citation entries of the match are, in their order in the text of the
citation, the texts of the single targets of the match and the single
targets for which the parts of the scoped lists of the match stand.

The match of a citation entry is its match by the production
`cites-single` when the citation's tag word is `@cites`, and by
`fixed-single` for every other citation word. The entry name of a
citation entry is the entry name that `citation-line` defines for the
corresponding single-target or scoped-part entry in the match of the
citation.

#### Status lines

@schema status-line@r1
@cites {
    #{status-tag@r1, tag-line-layout@r1},
    text#{text@r1, production@r1},
}

A text meets the schema `status-line` when it matches the production
`status-line`:

```
status-line  = indent %s"@deprecated" rest
```

#### Extern lines

@schema extern-line@r1
@cites {
    #{directive@r1, tag-line-layout@r1, kind-word@r1, part-name@r1},
    text#{text@r1, production@r1},
}

A text meets the schema `extern-line` when it matches the production
`extern-line`:

```
extern-line  = indent %s"@extern" gap kind-word ":" part-name rest
```

#### Ack lines

@schema ack-line@r1
@cites {
    #{directive@r1, tag-line-layout@r1, namespace-name@r1, match@r1},
    text#{text@r1, hex-digit@r1, production@r1},
}

These productions define the syntax of an `@ack` line:

```
ack-line     = indent %s"@ack" gap ack-class [ gap subject ] gap
               hash-prefix *WSP
ack-class    = class-word / namespace-name "/" class-word
class-word   = %x61-7A *( %x61-7A / DIGIT )
               *( "-" 1*( %x61-7A / DIGIT ) )
subject      = non-wsp [ *line-char non-wsp ]
non-wsp      = %x0-8 / %xB-1F / %x21-D7FF / %xE000-10FFFF
hash-prefix  = 8*64hex-digit
```

A text meets the schema `ack-line` when both of these conditions hold:

- The text matches the production `ack-line`.
- When that match uses `namespace-name`, the text that `namespace-name`
  matches does not equal `sinter`.

#### Example lines

@schema example-line@r1
@cites {
    #{example-tag@r1, tag-line-layout@r1},
    text#{text@r1, production@r1},
}

A text meets the schema `example-line` when it matches the production
`example-line`:

```
example-line  = indent %s"@example" rest
```

#### Line results

@atom line-result@r1
@cites {
    #{
        tag-line@r1, tag-word@r1, sinter-tag-word@r1, declaration@r1,
        citation@r1, status-tag@r1, directive@r1, example-tag@r1,
        continuation-line@r1, tag-line-text@r1, target@r1,
        declaration-line@r1, citation-line@r1, citation-entry@r1,
        status-line@r1, extern-line@r1, ack-line@r1, example-line@r1,
        match@r1, external-namespaces@r1, namespace-name@r1,
        external-id@r1, external-target@r1,
    },
    text#{text@r1, slice@r1, line@r1, production@r1},
}

For a tag line whose tag word is a Sinter tag word, the schema of the
tag line is `declaration-line` for a declaration, `citation-line` for a
citation, `status-line` for a status tag, `extern-line` for an `@extern`
line, `ack-line` for an `@ack` line, and `example-line` for an example
tag.

Under a valid binding of `external-namespaces`, a match of the text of
such a tag line by its schema's production is a valid tag-line match
when all of these conditions hold:

- For a citation, the match satisfies the duplicate-entry constraint of
  `citation-line`.
- For an `@ack` line, the match satisfies the reserved-namespace
  constraint of `ack-line`.
- For a declaration, its target is not an external target under that
  binding.
- For a citation, the unprefixed text of each citation entry of the
  match that is an external target under that binding matches the
  production `external-ref`.
- For each slice that `external-id` matches in the match, the text that
  `namespace-name` matches in that slice belongs to that binding.

Under a valid binding of `external-namespaces`, the line result of a
line that is not a continuation line of a preceding citation is one of
four outcomes:

- `"not a tag line"`, when the line is not a tag line;
- `"other tag word"`, when the line is a tag line whose tag word is not
  a Sinter tag word;
- `"valid"`, when the line is a declaration, a citation, a status tag, a
  directive, or an example tag, and the text of the tag line has a valid
  tag-line match under that binding;
- `"invalid"`, when the line is a declaration, a citation, a status tag,
  a directive, or an example tag, and the text of the tag line has no
  valid tag-line match under that binding.

### Returning line results

@req give-line-results@r1
@cites {
    conformance#conforming-program@r1,
    #{
        external-namespaces@r1, tag-line@r1, tag-word@r1,
        declaration@r1, citation@r1, status-tag@r1, directive@r1,
        example-tag@r1, continuation-line@r1, inline-description@r1,
        citation-entry@r1, ack-line@r1, line-result@r1, kind-word@r1,
        slug@r1, part-name@r1, external-id@r1, namespace-name@r1,
        revision@r1, label@r1, match@r1,
    },
    text#{text@r1, line@r1},
}

Given a text and a valid binding of `external-namespaces`, a conforming
program must return the results of the line inputs of the text in the
order of their first lines. Each citation together with its continuation
lines forms one line input, and each other line of the text forms one
line input. A conforming program must return no separate result for a
continuation line.

For each line input, a conforming program must return its `line-result`
under that binding and its extracted values as follows:

- When `line-result` is `"not a tag line"`, the program must return no
  extracted values.
- When `line-result` is `"other tag word"` or `"invalid"`, the program
  must return only `tag-word` (the line's tag word).
- When `line-result` is `"valid"`, the program must return `tag-word`,
  each applicable line-level value from the first table, and the
  applicable match-level values from the second table. For a citation,
  the program must return `entries` as an ordered sequence holding one
  set of match-level values per citation entry in citation-entry order,
  from the match of that citation entry. For a declaration, an `@extern`
  line, or an `@ack` line, the program must return each applicable
  match-level value directly on the line, from its valid tag-line match.

| field | applies to | value |
|---|---|---|
| `tag-line-kind` | every valid tag line | `"declaration"`, `"citation"`, `"status tag"`, `"directive"`, or `"example tag"`: the one that the tag line is |
| `inline-description` | declaration, citation, status tag, `@extern` line, or example tag | its `inline-description` (can be empty) |
| `subject` | `@ack` line | text that `subject` matches, or empty text when the match uses no `subject` |
| `hash-prefix` | `@ack` line | text that `hash-prefix` matches |

| field | condition | value |
|---|---|---|
| `kind-word` | match uses `kind-word` | text that `kind-word` matches |
| `slug` | match uses `slug` or `ack-class` | text that `slug` matches, or text that `ack-class` matches for an `@ack` line |
| `custom-namespace` | match uses `slug` containing `/` or `ack-class` containing `/` | text of that `slug` or `ack-class` before its last `/` |
| `part-name` | match uses `part-name` | text that `part-name` matches |
| `namespace-name` | match uses `external-id` | text that `namespace-name` matches in `external-id` |
| `id` | match uses `external-id` | text that `id-text` matches in `external-id` |
| `revision` | match uses `revision` or `label` | text that `revision` matches, or text that `label` matches when the match uses no `revision` |

### Test vectors

#### Tag lines

@schema tag-line-vector@r1
@cites {
    #{
        vector-line@r1, give-line-results@r1, external-namespaces@r1,
        line-result@r1, tag-line@r1, tag-word@r1, sinter-tag-word@r1,
        declaration@r1, citation@r1, status-tag@r1, directive@r1,
        example-tag@r1, inline-description@r1, ack-line@r1,
        citation-entry@r1, kind-word@r1, slug@r1, part-name@r1,
        namespace-name@r1, label@r1, revision@r1,
    },
    text#{text@r1, line@r1},
}

Six groups test `give-line-results` on one-line texts under a valid
binding of `external-namespaces`: `other-lines` (lines that are not tag
lines or that carry a tag word other than a Sinter tag word),
`declarations`, `citations`, `status-tags`, `directives` (`@extern` and
`@ack` lines), and `examples`. Each line meets the schema `vector-line`.

| field | type | meaning |
|---|---|---|
| `input.binding` | array of strings | valid binding of `external-namespaces` (`[]` for the empty binding; element order has no meaning; no two elements are equal) |
| `input.text` | string | `text` with one `line` matching the group's line category (not a `tag-line`, or a `tag-line` whose tag word is not a `sinter-tag-word`, in `other-lines`; a `declaration` in `declarations`; a `citation` in `citations`; a `status-tag` in `status-tags`; a `directive` in `directives`; an `example-tag` in `examples`) |
| `result` | string | `line-result` (`"not a tag line"` or `"other tag word"` in `other-lines`; `"valid"` or `"invalid"` in the other five groups) |
| `values` | object | extracted values from `give-line-results` (`{}` for `"not a tag line"`, `{"tag-word": ...}` for `"other tag word"` or `"invalid"`, or the valid-line keys for `"valid"`) |

For a valid tag line, `values` holds these keys (with match-level keys
directly on `values` for declarations, `@extern` lines, and `@ack`
lines, and inside each object of `values.entries[]` in citation-entry
order for citations):

| key | JSON type | meaning |
|---|---|---|
| `tag-word` | string | tag word of the line |
| `tag-line-kind` | string | `"declaration"`, `"citation"`, `"status tag"`, `"directive"`, or `"example tag"` |
| `inline-description` | string | inline description (can be `""`; absent for `@ack`) |
| `subject` | string | `@ack` subject (can be `""`) |
| `hash-prefix` | string | `@ack` hash prefix |
| `entries` | array of objects | citation entries in order (citations only) |
| `kind-word` | string | leading kind word |
| `slug` | string | slug (or `ack-class` for `@ack`) |
| `custom-namespace` | string | prefix of `slug` or `ack-class` before its last `/` |
| `part-name` | string | part name |
| `namespace-name` | string | external namespace name |
| `id` | string | external ID text |
| `revision` | string | revision (`label` or `*`) |

@example Sample lines testing
[give-line-results](sinter:#give-line-results@r1) for a
[citation](sinter:#citation@r1) and an
[example tag](sinter:#example-tag@r1) under
[external-namespaces](sinter:#external-namespaces@r1):

```json
{"form":"#tag-line-vector@r1","group":"citations","input":{"binding":["gh","rfc"],"text":"@cites {gh/42, rfc/8259#section-6}"},"result":"valid","values":{"entries":[{"id":"42","namespace-name":"gh"},{"id":"8259","namespace-name":"rfc","part-name":"section-6"}],"inline-description":"","tag-line-kind":"citation","tag-word":"@cites"}}
{"form":"#tag-line-vector@r1","group":"examples","input":{"binding":["gh","rfc"],"text":"@example A short example.  "},"result":"valid","values":{"inline-description":"A short example.  ","tag-line-kind":"example tag","tag-word":"@example"}}
```

#### Continuation lines

@schema continuation-line-vector@r1
@cites {
    #{
        vector-line@r1, give-line-results@r1, external-namespaces@r1,
        line-result@r1, tag-line@r1, citation@r1, continuation-line@r1,
        citation-entry@r1,
    },
    text#{text@r1, line@r1},
}

Group `continuation-lines` tests `give-line-results` on texts of one or
more lines that start with a tag line to check which following lines
join a citation as continuation lines and which lines form separate line
inputs. Each line meets the schema `vector-line` and omits `result`.

| field | type | meaning |
|---|---|---|
| `input.binding` | array of strings | valid binding of `external-namespaces` (`[]` for the empty binding; element order has no meaning; no two elements are equal) |
| `input.text` | string | `text` of one or more lines starting with a tag line |
| `values.inputs` | array of objects | one element per line input of `input.text`, in first-line order |
| `values.inputs[].result` | string | `line-result` for that line input |
| `values.inputs[].values` | object | extracted values from `give-line-results` for that line input (`{}` when none); each text field is a JSON string, and `entries` is a JSON array of entry objects in citation-entry order |

@example Sample lines testing
[give-line-results](sinter:#give-line-results@r1) and
[continuation-line](sinter:#continuation-line@r1) with an
[example tag](sinter:#example-tag@r1):

```json
{"form":"#continuation-line-vector@r1","group":"continuation-lines","input":{"binding":["gh","rfc"],"text":"@cites {docs@v1,\n@example text"},"note":"the target list is not closed, and the next line is an `@example` tag line; the line `@example text` is an input of its own","values":{"inputs":[{"result":"invalid","values":{"tag-word":"@cites"}},{"result":"valid","values":{"inline-description":"text","tag-line-kind":"example tag","tag-word":"@example"}}]}}
{"form":"#continuation-line-vector@r1","group":"continuation-lines","input":{"binding":["gh","rfc"],"text":"@example {\nx"},"note":"only a citation has continuation lines","values":{"inputs":[{"result":"valid","values":{"inline-description":"{","tag-line-kind":"example tag","tag-word":"@example"}},{"result":"not a tag line","values":{}}]}}
```

## Inline citations

@spec inline-citations@r1

Markdown documents embed references to Sinter items and external IDs
inside prose as links. CommonMark 0.31.2 determines which links and
images a document holds.

### Definitions

#### Links

@term link@r1
@cites {commonmark/0.31.2, text#{text@r1, slice@r1, body@r1}}

The Markdown document of a text is the text of its `body`.

A link of a Markdown document is an inline link, a full reference link,
a collapsed reference link, a shortcut reference link, or an autolink of
that Markdown document, each as CommonMark 0.31.2 defines it. An image
of a Markdown document is an inline image or a reference image of that
Markdown document, as CommonMark 0.31.2 defines it. An image is not a
link. An autolink inside the link text of an inline link or reference
link does not prevent that enclosing link from forming, matching the
CommonMark 0.31.2 parsing algorithm.

Each link starts at the 1-based character index of its opening `[` or
`<` in the Markdown document. Each image starts at the 1-based character
index of its opening `!` in the Markdown document.

#### Destinations

@term destination@r1
@cites {
    commonmark/0.31.2,
    #{link@r1},
    text#{character@r1, text@r1},
}

The destination of an inline link or a reference link is its link
destination as CommonMark 0.31.2 defines it. The destination of an
autolink is its URI as CommonMark 0.31.2 defines it.

Neither percent-encoding nor percent-decoding applies to a destination.

@example For the [link](sinter:#link@r1)
`[x](sinter:catalog%23size-limit@r2)`, the destination is
`sinter:catalog%23size-limit@r2` rather than
`sinter:catalog#size-limit@r2`. For `[x](<sinter:docs@r1 x>)`, the
destination is `sinter:docs@r1 x` and keeps its space unencoded. For
`[x](sinter:docs\@r1)` and `[x](sinter:docs&#64;r1)`,
[CommonMark 0.31.2](sinter:commonmark/0.31.2) resolves the backslash
escape and character reference, so both destinations are
`sinter:docs@r1`.

#### Inline citations

@term inline-citation@r1
@cites {#{link@r1, destination@r1}, text#{character@r1, text@r1}}

An inline citation is a link whose destination starts with the exact
seven characters `sinter:`.

The **target** of an inline citation is the text of its destination
after the leading `sinter:`.

#### Link text

@term link-text@r1
@cites {
    commonmark/0.31.2,
    #{link@r1},
    text#{character@r1, text@r1, algorithm@r1},
}

A CommonMark line is a line as CommonMark 0.31.2 defines it, after
CommonMark 0.31.2 replaces each U+0000 with U+FFFD.

The raw content of a paragraph or heading *b* is the text that these
steps return.

1. Let *lines* be the sequence of the CommonMark lines of *b*, in order.
2. If *b* is a setext heading, remove the underline of *b* from *lines*.
3. Let *content* be the empty text.
4. For each *l* of *lines*, in order:
   1. Let *t* be *l* without the markers and indentation of the block
      quotes and list items that hold *b*, as CommonMark 0.31.2 defines
      them.
   2. If *b* is an ATX heading, set *t* to *t* without its opening
      sequence of `#` and its closing sequence of `#`.
   3. While *t* is not empty and the character at 1-based character
      index 1 of *t* is a space (U+0020) or a tab (U+0009):
      1. Remove the character at 1-based character index 1 of *t* from
         *t*.
   4. Append *t* to *content*.
   5. Append a line feed (U+000A) to *content*.
5. If *lines* is not empty, remove the last character of *content* from
   *content*.
6. While *content* is not empty and the last character of *content* is a
   space (U+0020) or a tab (U+0009):
   1. Remove the last character of *content* from *content*.
7. Return *content*.

The link text of an inline link or a reference link is the text between
the `[` that starts the link and the `]` that closes that `[`, as
CommonMark 0.31.2 parses the link, in the raw content of the paragraph
or heading that holds the link. The link text of an autolink is the text
of that autolink between `<` and `>`. Link text keeps every backslash
escape, entity reference, and numeric character reference unchanged.

@example For the [link](sinter:#link@r1)
`[*the* limit](sinter:catalog#size-limit@r2)`, the link text keeps its
markup and is `*the* limit`. Inside a block quote,
`> [the` followed by `> limit](sinter:catalog#size-limit@r2)` has the
link text `the`, U+000A, `limit`. For `[a  ` followed by
`b](sinter:catalog#size-limit@r2)`, step 6 strips trailing spaces only at
the end of the raw content, so the link text keeps the two spaces before
U+000A, although [CommonMark 0.31.2](sinter:commonmark/0.31.2) reads
those spaces as a hard line break.

#### Plain string content

@term plain-string-content@r1
@cites {
    commonmark/0.31.2,
    #{link@r1, link-text@r1},
    text#{character@r1, text@r1},
}

The plain string content of a sequence of inline elements inside the
link text of a link, as CommonMark 0.31.2 parses them, joins in element
order the texts that these rules produce:

- Textual content produces its characters after CommonMark 0.31.2
  replaces each backslash escape, entity reference, and numeric
  character reference.
- A CommonMark 0.31.2 code span produces its code span content.
- Emphasis and strong emphasis each produce the plain string content of
  their enclosed inline elements.
- An autolink produces its text between `<` and `>`, and keeps every
  backslash escape, entity reference, and numeric character reference
  unchanged.
- An image produces the plain string content of the inline elements of
  its image description.
- A soft line break and a hard line break each produce a single line
  feed (U+000A).
- Raw HTML produces the empty text.

The plain string content of the link text of an inline link or a
reference link is the plain string content of the inline elements that
CommonMark 0.31.2 parses between the `[` that starts the link and the
`]` that closes that `[`. The plain string content of the link text of
an autolink is that link text.

@example For `[*the* limit](sinter:catalog#size-limit@r2)`, the
[link text](sinter:#link-text@r1) is `*the* limit`, while its plain
string content is `the limit`. For
`[<!-- -->&nbsp;](sinter:catalog#size-limit@r2)`, raw HTML produces the
empty text and `&nbsp;` resolves under
[CommonMark 0.31.2](sinter:commonmark/0.31.2) to U+00A0, so the plain
string content is U+00A0 alone.

#### Inline destinations

@schema inline-destination@r1
@cites {
    rfc/5234, rfc/7405,
    #{
        inline-citation@r1, destination@r1, kind-word@r1, name@r1,
        revision@r1, external-id@r1,
    },
    text#{text@r1, production@r1},
}

An inline destination is a destination of an inline citation that
matches the production `inline-destination`:

```
inline-destination  = %s"sinter:" [ kind-word ":" ]
                      ( name "@" revision / external-ref )
```

#### Link results

@atom link-result@r1
@cites {
    commonmark/0.31.2,
    #{
        link@r1, inline-citation@r1, destination@r1,
        inline-destination@r1, link-text@r1, plain-string-content@r1,
        external-namespaces@r1, external-target@r1, external-id@r1,
        namespace-name@r1, match@r1,
    },
    text#{character@r1, text@r1, slice@r1, production@r1},
}

A blank character is one of these characters:

- a Unicode whitespace character as CommonMark 0.31.2 defines it; or
- U+200B, U+200C, U+200D, U+2060, or U+FEFF.

Under a valid binding of `external-namespaces`, the link result of a
link or an image of a Markdown document is one of three outcomes:

- `"not an inline citation"`: for an image, or for a link that is not an
  inline citation.
- `"valid"`: for an inline citation when all of these conditions hold:
  1. Its destination matches the production `inline-destination`.
  2. When its target is an `external-target` under that binding, that
     match uses `external-ref`.
  3. When that match uses `external-id`, the text that `namespace-name`
     matches in the slice matched by `external-id` belongs to that
     binding.
  4. The plain string content of its link text holds at least one
     character that is not a blank character.
- `"invalid"`: for an inline citation when one or more of those four
  conditions do not hold.

@example Under an [external-namespaces](sinter:#external-namespaces@r1)
binding that holds `gh`:

- `[auth](sinter:billing/auth@r3)` has outcome `"valid"`:
  `billing/auth@r3` matches `name "@" revision` in
  [inline-destination](sinter:#inline-destination@r1), and because
  `billing` is not in the binding, its
  [target](sinter:#inline-citation@r1) is not an
  [external target](sinter:#external-target@r1).
- `[issue](sinter:gh/42)` has outcome `"valid"` because `gh` belongs to
  the binding and `gh/42` matches `external-ref`
  ([external-id](sinter:#external-id@r1)).
- `[x](sinter:gh/42@r2)` has outcome `"invalid"` because its
  [target](sinter:#inline-citation@r1) `gh/42@r2` is an
  [external target](sinter:#external-target@r1) under `gh` and does not
  match `external-ref` ([external-id](sinter:#external-id@r1)).

### Returning link results

@req give-link-results@r1
@cites {
    conformance#conforming-program@r1,
    #{
        external-namespaces@r1, link@r1, destination@r1,
        inline-citation@r1, link-text@r1, inline-destination@r1,
        link-result@r1, kind-word@r1, slug@r1, part-name@r1,
        external-id@r1, namespace-name@r1, revision@r1, match@r1,
    },
    text#{text@r1, production@r1},
}

Given a text and a valid binding of `external-namespaces`, a conforming
program must return the `link-result` under that binding for each link
and each image of the text's Markdown document—and for no other part of
the text—in the order in which those links and images start in the
Markdown document.

For each link whose `link-result` is `"valid"`, the program must also
return every applicable field in this table from its `link-text` and
from the match of its `destination` by the production
`inline-destination`, each once, and no other extracted field. For each
image and each link whose `link-result` is `"not an inline citation"` or
`"invalid"`, the program must return no extracted field.

| field | condition | value |
|---|---|---|
| `link-text` | always | `link-text` of the inline citation |
| `kind-word` | match uses `kind-word` | text that `kind-word` matches |
| `slug` | match uses `slug` | text that `slug` matches |
| `custom-namespace` | match uses `slug` and that `slug` contains `/` | text of that `slug` before its last `/` |
| `part-name` | match uses `part-name` | text that `part-name` matches |
| `namespace-name` | match uses `external-id` | text that `namespace-name` matches in `external-id` |
| `id` | match uses `external-id` | text that `id-text` matches in `external-id` |
| `revision` | match uses `revision` | text that `revision` matches |

### Test vectors

@schema inline-citation-vector@r1
@cites {
    #{
        vector-line@r1, give-link-results@r1, external-namespaces@r1,
        namespace-name@r1, link@r1, link-result@r1, link-text@r1,
        kind-word@r1, slug@r1, part-name@r1, revision@r1,
    },
    text#{text@r1},
}

Group `inline-citations` tests `give-link-results`. Each line meets the
schema `vector-line` and omits `result`.

| field | type | meaning |
|---|---|---|
| `input.binding` | array of strings | valid binding of `external-namespaces` (`[]` for the empty binding; element order has no meaning; no two elements are equal) |
| `input.text` | string | input `text` whose Markdown document can hold links and images |
| `values.links` | array of objects | one element per link and per image of the Markdown document of `input.text`, in start order (`[]` when none exist) |
| `values.links[].result` | string | `link-result` for that link or image |
| `values.links[].values` | object | extracted fields when `result` is `"valid"`; `{}` otherwise |
| `values.links[].values.link-text` | string (optional) | `link-text` field of `give-link-results`; present when `result` is `"valid"` |
| `values.links[].values.kind-word` | string (optional) | `kind-word` field of `give-link-results` |
| `values.links[].values.slug` | string (optional) | `slug` field of `give-link-results` |
| `values.links[].values.custom-namespace` | string (optional) | `custom-namespace` field of `give-link-results` |
| `values.links[].values.part-name` | string (optional) | `part-name` field of `give-link-results` |
| `values.links[].values.namespace-name` | string (optional) | `namespace-name` field of `give-link-results` |
| `values.links[].values.id` | string (optional) | `id` field of `give-link-results` |
| `values.links[].values.revision` | string (optional) | `revision` field of `give-link-results` |

@example Sample lines that test
[give-link-results](sinter:#give-link-results@r1) with
[link-result](sinter:#link-result@r1), [link-text](sinter:#link-text@r1),
and [plain-string-content](sinter:#plain-string-content@r1):

```json
{"form":"#inline-citation-vector@r1","group":"inline-citations","input":{"binding":["gh","rfc"],"text":"[the size limit](sinter:req:catalog#size-limit@v2)"},"values":{"links":[{"result":"valid","values":{"kind-word":"req","link-text":"the size limit","part-name":"size-limit","revision":"v2","slug":"catalog"}}]}}
{"form":"#inline-citation-vector@r1","group":"inline-citations","input":{"binding":["gh","rfc"],"text":"[&nbsp;](sinter:catalog#size-limit@v2)"},"note":"the plain string content of the link text is U+00A0, a blank character","values":{"links":[{"result":"invalid","values":{}}]}}
```

## Canonical forms

@spec canonical-forms@r1

Different citation entries and different inline citations can name the
same thing. A canonical form writes each of them as one text.

### Definitions

#### Canonical forms of entries and targets

@term canonical-entry@r1
@cites {
    #{
        slug@r1, name@r1, kind-word@r1, match@r1, external-id@r1,
        citation@r1, tag-line-text@r1, citation-line@r1,
        citation-entry@r1, destination@r1, inline-citation@r1,
        inline-destination@r1,
    },
    text#{character@r1, text@r1, production@r1, algorithm@r1},
}

In this term, *c* is either a citation entry from a match of the text of
a citation by the production `citation-line`, or the target of an inline
citation whose destination matches the production `inline-destination`.
In this term, *s* is a slug or the empty text. In this term, *k* is a
kind word or the empty text. For the target of an inline citation whose
destination has a match by the production `inline-destination`, the
**entry name** of that target is the text that `name` or `external-ref`
matches in that match of the destination.

The canonical form of *c* with a slug *s* and a kind word *k* is the
text that these steps return.

1. Let *n* be the entry name of *c*.
2. If *s* is not empty and the first character of *n* is `#`, then:
   1. Let *full* be *s*.
   2. Append *n* to *full*.
   3. Set *n* to *full*.
3. Let *form* be the empty text.
4. If *k* is not empty, then:
   1. Append *k* to *form*.
   2. Append `:` to *form*.
5. Append *n* to *form*.
6. Return *form*.

@example Canonical forms of [citation entries](sinter:#citation-entry@r1)
and [inline-citation](sinter:#inline-citation@r1) targets across
[slugs](sinter:#slug@r1), [kind words](sinter:#kind-word@r1), and
[external IDs](sinter:#external-id@r1) (under an
[external-namespaces](sinter:#external-namespaces@r1) binding that holds
`gh`):

| entry or target | enclosing slug | kind word | canonical form |
|---|---|---|---|
| `#notation@r1` | `docs` | `term` | `term:docs#notation` |
| `#notation@r1` | none | `req` | `req:#notation` |
| `spec:catalog#size@*` | `docs` | `req` | `req:catalog#size` |
| `gh/42` | `docs` | none | `gh/42` |

For the inline citation `[the notation](sinter:#notation@r1)`, the
target is `#notation@r1`, so with the enclosing slug `docs` and the kind
word `term`, its canonical form is `term:docs#notation`.

### Returning canonical forms

@req give-canonical-entries@r1
@cites {
    conformance#conforming-program@r1,
    #{
        external-namespaces@r1, slug@r1, kind-word@r1, citation@r1,
        citation-entry@r1, line-result@r1, inline-citation@r1,
        link-result@r1, canonical-entry@r1,
    },
    text#text@r1,
}

Given a text and a valid binding of `external-namespaces`, a conforming
program takes a `slug` or no `slug`, a `kind-word` or no `kind-word`,
and either a citation entry of a citation in that text whose
`line-result` is `"valid"` or the target of an inline citation in that
text whose `link-result` is `"valid"`. When the program returns the
canonical form of that citation entry or target, the program must return
its canonical form (`canonical-entry`) with that `slug` (or the empty
text when the program takes no `slug`) and with that `kind-word` (or the
empty text when the program takes no `kind-word`).

### Test vectors

@schema canonical-entry-vector@r1
@cites {
    #{
        vector-line@r1, give-canonical-entries@r1,
        external-namespaces@r1, slug@r1, kind-word@r1, tag-line@r1,
        citation@r1, continuation-line@r1, citation-entry@r1,
        line-result@r1, link@r1, inline-citation@r1, link-result@r1,
        canonical-entry@r1,
    },
    text#{text@r1, line@r1},
}

Group `canonical-entries` tests `give-canonical-entries`. Each line
meets the schema `vector-line` and omits `result`.

| field | type | meaning |
|---|---|---|
| `input.binding` | array of strings | valid binding of `external-namespaces` (`[]` for the empty binding; element order has no meaning; no two elements are equal) |
| `input.text` | string | `text` holding either one `citation` (`line-result` is `"valid"`, all remaining lines are its `continuation-line` lines, and the Markdown document holds no `link` or image) or no `tag-line` and one `inline-citation` (`link-result` is `"valid"`, and the Markdown document holds no other `link` or image) |
| `input.slug` | string (optional) | enclosing `slug`; absent when the input supplies no `slug` |
| `input.entries` | array of objects | one element per `citation-entry` of the `citation`, in order, or one element for the target of the `inline-citation` |
| `input.entries[].kind-word` | string (optional) | `kind-word` for that entry or target; absent when the input supplies no `kind-word` (leaving `{}`) |
| `values.forms` | array of strings | canonical form (`canonical-entry`) for each corresponding element of `input.entries`, in order |

@example Sample lines testing
[give-canonical-entries](sinter:#give-canonical-entries@r1) with
[canonical-entry](sinter:#canonical-entry@r1) on a
[citation](sinter:#citation@r1) and an
[inline-citation](sinter:#inline-citation@r1):

```json
{"form":"#canonical-entry-vector@r1","group":"canonical-entries","input":{"binding":["gh","rfc"],"entries":[{"kind-word":"req"},{"kind-word":"spec"}],"text":"@cites catalog#{size@v1, descriptor@v2}"},"note":"each part of a scoped list gives the canonical form of the single target for which it stands","values":{"forms":["req:catalog#size","spec:catalog#descriptor"]}}
{"form":"#canonical-entry-vector@r1","group":"canonical-entries","input":{"binding":["gh","rfc"],"entries":[{"kind-word":"term"}],"slug":"docs","text":"[the notation](sinter:#notation@v1)"},"note":"the target of an inline citation: the slug goes before a name that starts with `#`, and the revision is dropped","values":{"forms":["term:docs#notation"]}}
```

## Test vectors

@schema vector-line@r1
@cites {
    rfc/8259,
    conformance#{design@r1, conforming-program@r1, input@r1},
    text#{
        canonical-vector-line@r1, byte-sequence@r1, valid-utf-8@r1,
        utf-8-text@r1, character@r1, text@r1, line@r1, production@r1,
    },
    #{part-name@r1, label@r1},
}

The test-vector file
[`identifiers.test-vectors.jsonl`](identifiers.test-vectors.jsonl) is a
`valid-utf-8` byte sequence that holds zero or more vector lines. Its
`utf-8-text` has no leading byte order mark (U+FEFF), no carriage return
(U+000D), and no empty line. When non-empty, its `utf-8-text` ends with a
single line feed (U+000A). Only a line feed ends a line of the file.
Characters U+0085, U+2028, and U+2029 can appear inside JSON strings and
do not end a line.

Each line of the file is a vector line: a JSON text (RFC 8259) that meets
`canonical-vector-line` and holds only these members, with at least one
of `result` or `values` present. All vector lines in the file with the
same `group` name the same `#` and `part-name` in `form` (their `label`
values can differ).

| field | type | meaning |
|---|---|---|
| `form` | string | `"#<part-name>@<label>"`, where `<part-name>` matches the production `part-name` and names a vector-group schema of this design and `<label>` matches the production `label` |
| `group` | string | lowercase hyphenated group name (an ASCII lowercase letter followed by zero or more ASCII lowercase letters or digits, plus zero or more `-` each followed by one or more ASCII lowercase letters or digits) that equals one of the group names that the vector-group schema named in `form` states |
| `input` | JSON value | input data handed to a conforming program in the form defined by the group schema |
| `note` | string (optional) | non-normative explanation; ignored by conforming programs |
| `result` | string (optional) | expected result string, without surrounding quotation marks, when the group tests one |
| `values` | object (optional) | expected structured outputs defined by the group schema; `{}` when no output values apply |

In every vector of this file, a text appears as a JSON string that holds
its characters in order (`""` for the empty text), and an ordered
sequence appears as a JSON array of its elements in order (`[]` for an
empty sequence).
