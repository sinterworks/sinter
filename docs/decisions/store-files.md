<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Keep durable records as fixed content-addressed files in `.sinter/`
@decision store-files
@supersedes ledger-layout v1
@cites json-handling
@cites two-tree-checks
Each object of `.sinter/` is one file that holds its canonical bytes at a path from its content id and never changes; `.sinter/` holds durable core records and namespaced extension records only, with no sequence numbers and no sidecar identity files; and any store file that is not a valid object file holds back every result over the objects of its tree.

## Context

Record `ledger-layout` kept the ledger in closed chunks of entries,
numbered every entry, and ordered the ledger by that number. Record
`two-tree-checks` keeps declared items in human text files, drops the
separate log branch, and keeps only durable records in `.sinter/` on
ordinary git branches. States follow from edges, so a sequence number
that orders statements has no reader, and two branches can never agree
on one sequence order. The objects of `.sinter/` are fixed once written:
`.sinter/` is a store of durable records named by their content. Its
folder `.sinter/local/` holds files of one clone, which are not
committed. The terms of this record come from the designs in
`docs/designs/`, chiefly Object store (`object-store.md`) and the
Ontology (`ontology.md`).

## Decision

- **One file for each durable record.** A store file of `.sinter/` holds
  only the canonical bytes of one object, with no envelope and no final
  line feed. Its path comes from the object's content id: a folder of
  the first two hexadecimal digits, and a `.json` file named by the 32
  digits. `.sinter/` holds only durable core records (`approval`,
  `decline`, `void`) and `<namespace>/<name>` extension records, with no
  declared-item files, no sidecar identity files, and no sequence
  numbers (`seq`).
- **Core and extension forms.** A core record in `.sinter/` must match
  its v1 schema in the Ontology. An extension record in `.sinter/` must
  carry a `<namespace>/<name>` kind (with `sinter` reserved against
  extension use) and canonical `line-object` form; a v1 extension record
  also obeys the uniform edge and common-member rules, while an
  extension record with `v` greater than 1 in canonical `line-object`
  form stays a valid store file so plugins can evolve their own schemas
  independently. A core record (or a non-canonical or nested JSON object
  matching its path hash) with integer `v` greater than 1 counts as a
  newer object file and asks for a newer program. A regular file at
  `.sinter/local` counts as a store file, so store validation reports
  it.
- **One bad file holds back the store.** When any store file is not a
  valid object file, or when a git commit holds a symbolic link, a
  submodule, or a non-UTF-8 name at `.sinter` or inside `.sinter/`
  outside `.sinter/local/`, the class `invalid-store-file` reports it
  (merging the former `invalid-object-file` and `invalid-store-entry`
  classes), and the program gives no result over the objects of that
  tree. An executable file mode is accepted.
- **Append-only store changes and voids.** Object store holds the
  two-tree store checks directly (replacing the retired Ledger design):
  `altered-store-file` reports any store file removed or replaced in a
  change without a counting void, and `withdrawn-store-file` reports a
  store file added for a record that a counting void withdraws. When a
  change check lacks a reachable base commit, Sinter reports the missing
  base and skips those base-comparison store checks.
- **Writes.** A write of bytes that are already in place succeeds and
  changes nothing. Other bytes, a link, a folder, or a special file in
  the way change nothing and give a report.
- **Safety.** A write or a deletion of a file in `.sinter/`
  (`.sinter/local/` included) changes nothing outside `.sinter/`, apart
  from creating `.sinter` when it is absent, and follows no symbolic
  link. A program never changes the content of an existing store file,
  valid or not. In a run that could not read a file or a folder, it
  writes no file in `.sinter/` (`.sinter/local/` included) and deletes
  no store file. After it reaches a limit of its own, it writes no
  further file in `.sinter/` (`.sinter/local/` included) and deletes no
  further store file in that run. A program deletes a store file only
  when a counting void withdraws the file's object. No program writes an
  approval, a decline, or a void on behalf of an agent.

## Alternatives considered

- **A file name with 30 digits, or with the kind word.** Not chosen: the
  full 32 digits fit the form of a content id, so a search for those
  digits finds the file; no further reason against the kind word in file
  names was recorded.
- **Typed subfolders of `.sinter/`.** Not chosen: they invite more
  subfolders and limit which records can go there and how they relate.
- **Reject `<namespace>/<name>` extension records with `v` greater than
  1 or reject unknown extension kinds.** Not chosen: extensions must
  store durable records in `.sinter/` and evolve their own schema
  versions without breaking core `sinter check`.
- **Keep `invalid-object-file` and `invalid-store-entry` as separate
  finding classes.** Not chosen: both name a broken file or non-file
  entry under `.sinter/` that invalidates the tree's object store, and
  one class `invalid-store-file` covers both without losing the
  diagnostic detail.
- **Drop `withdrawn-store-file`.** Not chosen: keeping
  `withdrawn-store-file` catches a branch that re-introduces a record
  that a counting void already withdrew.
- **A broken file holds back only the results that read statements, or
  only that file is skipped.** Not chosen: skipping a broken file could
  silently ignore a newer or mistyped `decline` or `void`.
- **Any existing file stops a write.** Not chosen: two writers of the
  same content-addressed object would fail instead of succeeding
  idempotently.
- **Safety only for valid object files, no rule for deletions of store
  files, or no rule for `.sinter/local/`.** Not chosen: the first would
  not bind where a program is most likely to overwrite a file; the
  second lets a program lose uncommitted approvals; and the third lets a
  committed link such as `.sinter/local -> ../../..` remove files
  outside the repository.
- **No deletion by any program.** Not chosen: a person needs a clean way
  to garbage-collect a store file after a counting void withdraws it.

## Consequences

One bad file in `.sinter/` holds back every object-based check on that
tree until a person fixes or removes the broken file in a change. No
program repairs a broken file in place. Extensions can write durable
namespaced records into `.sinter/` under one shared content-addressed
layout without altering core store validation. A program that keeps a
cache in `.sinter/local/` cannot update that cache in a run that could
not read a file.
