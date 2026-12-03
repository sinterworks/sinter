<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Keep durable records as fixed content-addressed files in `.sinter/objects/`
@decision store-files v2
@supersedes ledger-layout v1
@cites json-handling
@cites two-tree-checks
@cites core-tag-and-finding-set
@cites uniform-item-approval
Each durable object lives in `.sinter/objects/` as one fixed file holding its canonical JSON object bytes at a path derived from its content hash; `.sinter/objects/` holds durable core records and namespaced extension records only, leaving top-level `.sinter/` clean for `.sinter/local/` and future sibling layout; and any invalid store file, any non-directory or directory holding `.git` at `.sinter`, `.sinter/objects`, or `.sinter/local`, or any symbolic link, submodule, file of another kind, directory holding `.git`, or non-UTF-8 name inside `.sinter/objects/` holds back every result over the objects of its tree.

## Context

Record `ledger-layout` kept the ledger in closed chunks of entries,
numbered every entry, and ordered the ledger by that number. Record
`two-tree-checks` keeps declared items in human text files, drops the
separate log branch, and keeps only durable records in
`.sinter/objects/` on ordinary git branches. States follow from edges,
so a sequence number that orders statements has no reader, and two
branches can never agree on one sequence order. The objects of
`.sinter/objects/` are fixed once written: `.sinter/objects/` is a store
of durable records named by their content. Placing content-addressed
object files under `.sinter/objects/` keeps the top level of `.sinter/`
clean for `.sinter/local/` (machine-local files of one clone that a
project does not commit) and for future Sinter or plugin layout. The
terms of this record come from the designs in `docs/designs/`, chiefly
Object store (`object-store.md`), Changes (`changes.md`), and the
Ontology (`ontology.md`).

## Decision

- **One file for each durable record under `.sinter/objects/`.** A store
  file of `.sinter/objects/` holds only the canonical bytes of one
  object, with no envelope and no final line feed. Its path comes from
  the object's content hash: `.sinter/objects/`, a folder of the first
  two hexadecimal digits, and a `.json` file named by the first 32
  hexadecimal digits. `.sinter/objects/` holds only durable core records
  (`approval`, `decline`, `void`) and `<namespace>/<name>` extension
  records, with no declared-item files, no sidecar identity files, and
  no sequence numbers (`seq`).
- **Core and extension forms.** A core record in `.sinter/objects/` must
  match its v1 schema in the Ontology; any additional member that its
  row does not list can hold any `json-value` (including nested objects
  and arrays). An extension record in
  `.sinter/objects/` must carry a `<namespace>/<name>` kind (with
  `sinter` reserved against extension use) and canonical `json-value`
  object form (allowing nested objects and arrays, such as one-key
  self-describing binary payload objects `{"hex":"..."}` and
  `{"base64":"..."}`, while still forbidding `null` and non-integer
  numbers); a v1 extension record also obeys the uniform edge and
  common-member rules, while an extension record with `v` greater than 1
  in canonical `json-value` object form stays a valid store file so
  plugins can evolve their own schemas independently. A core record (or
  a non-canonical JSON object matching its path hash) with integer `v`
  greater than 1 counts as a newer object file and asks for a newer
  program.
- **Scoped object store and guarded paths.** Only files inside
  `.sinter/objects/` count as store files; files inside `.sinter/local/`
  and other sibling files or folders under `.sinter/` stay outside the
  object store so future Sinter features and plugins remain
  forward-compatible. The four guarded paths are `.sinter`,
  `.sinter/objects`, `.sinter/local`, and any path inside
  `.sinter/objects/`. The class `invalid-store-file`
  (`core-tag-and-finding-set`) reports each of these cases and holds
  back every result over the objects of that tree, commit, or working
  tree:
  - any store file inside `.sinter/objects/` that is not a valid object
    file;
  - any non-directory entry (regular file, symbolic link, submodule, or
    file of another kind such as a FIFO) or working-tree directory
    holding `.git` at `.sinter`, `.sinter/objects`, or `.sinter/local`;
    and
  - any symbolic link, submodule, file of another kind (such as a FIFO),
    working-tree directory holding `.git`, or non-UTF-8 entry name
    inside `.sinter/objects/`.
  An executable regular file mode inside `.sinter/objects/` is accepted,
  and plain empty directories inside `.sinter/objects/` produce no
  finding.
- **Store checks in Object store.** Object store holds these store
  checks: `invalid-store-file`, `altered-store-file`,
  `withdrawn-store-file`, `unaccepted-statement`, `statement-conflict`,
  and the notice of uncommitted store changes (comparing working-tree
  and head-commit `.sinter/objects/` store-file sets symmetrically,
  including deleted committed store files). Base-comparison store checks
  (`altered-store-file` and `withdrawn-store-file`) use the shared
  `base-comparison` term in Changes; in two-tree mode, when
  `base-comparison` leaves the base tree missing (for example, when a
  branch change has no change base, a default-branch commit is shallow,
  or a provided base commit object is absent from the repository),
  Sinter fails fast (`two-tree-checks`), reporting the missing base and
  returning no findings; explicit single-tree mode runs Void acceptance
  on the head tree alone.
- **Writes.** A write of bytes that are already in place succeeds and
  changes nothing. At `.sinter`, `.sinter/objects`, or the two-hex-digit
  subdirectory, a regular file, a symbolic link, a file of another kind,
  or a directory holding `.git` in the way changes nothing and gives a
  report. At the object path, other bytes, a symbolic link, a folder, or
  a file of another kind in the way also changes nothing and gives a
  report.
- **Safety.** A write or a deletion of a file in `.sinter/`
  (`.sinter/objects/`, `.sinter/local/`, and any sibling path included)
  changes nothing outside `.sinter/`, apart from creating `.sinter` when
  it is absent, and follows no symbolic link. A program never changes
  the content of an existing store file in `.sinter/objects/`, valid or
  not. In a run that could not read a file or a folder, it writes no
  file in `.sinter/` and deletes no existing store file in
  `.sinter/objects/`. After it reaches a limit of its own, it writes no
  further file in `.sinter/` and deletes no further existing store file
  in `.sinter/objects/` in that run. A program deletes an existing store
  file in `.sinter/objects/` only when a counting void withdraws the
  file's object. Record `uniform-item-approval` governs the write-time
  guard against agent writes of core records.

## Alternatives considered

- **Object files directly under `.sinter/<2hex>/`, or rejecting every
  unknown top-level `.sinter/` file inside Object store.** Not chosen:
  putting 256 hash-fanout folders directly under `.sinter/` clutters the
  top level, and rejecting sibling top-level `.sinter/` folders as
  `invalid-store-file` would break forward compatibility when future
  Sinter versions or plugins add top-level directories under `.sinter/`.
- **Report entry findings only in git commits.** Not chosen: local
  working-tree checks should catch non-directories at guarded roots,
  symbolic links, FIFOs, nested `.git` directories, and non-UTF-8 names
  before commit so working-tree results stay consistent with commit
  checks.
- **Report uncommitted store notices only on added or modified files.**
  Not chosen: a deleted committed store file is an uncommitted change
  that alters the object store at the next commit and needs the same
  notice before commit.
- **Accept regular files at `.sinter`, `.sinter/objects`, or
  `.sinter/local`.** Not chosen: a regular file at any of those three
  fixed directory roots blocks every write to the object store or local
  directory, so letting checks pass silently would hide a broken store
  layout.
- **A file name with 30 digits, or with the kind word.** Not chosen: the
  full 32 digits fit the form of a content id, so a search for those
  digits finds the file, and omitting the kind word keeps every object
  file name a fixed 32-digit hash with one uniform path shape.
- **Typed subfolders of `.sinter/objects/`.** Not chosen: they invite
  more subfolders and limit which records can go there and how they
  relate.
- **Reject `<namespace>/<name>` extension records with `v` greater than
  1 or reject unknown extension kinds.** Not chosen: extensions must
  store durable records in `.sinter/objects/` and evolve their own
  schema versions without breaking core `sinter check`.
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

One bad file inside `.sinter/objects/`, any non-directory or directory
holding `.git` at `.sinter`, `.sinter/objects`, or `.sinter/local`, or
any symbolic link, submodule, file of another kind, directory holding
`.git`, or non-UTF-8 entry name inside `.sinter/objects/`, holds back
every object-based check on that tree, commit, or working tree until a
person fixes or removes that file or entry. No program repairs a broken
store file in place. Top-level `.sinter/` stays clean and
forward-compatible alongside `.sinter/objects/` and `.sinter/local/`.
Extensions can write durable namespaced records into `.sinter/objects/`
under one shared content-addressed layout without altering core store
validation. A program that keeps a cache in `.sinter/local/` cannot
update that cache in a run that could not read a file.
