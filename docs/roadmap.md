<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Roadmap

- **Scanner** — the language-pack interface, design notes section 5.2.
- **`sinter scan`**
  - Conformance fixtures for fetched language packs.
  - Optional scan records: `setting` and `gate` records (for future
    `config-changed`), `hunk` and `tombstone` records (for future
    `sinter scan --diff`), and derived plugin-state records
    (`subject-state`, `successor`, and JUnit `tree-outcome`). Not
    designed.
- **`sinter check`**
  - The built-in finding classes, `spec/algebra.md` section 9.
- **The query algebra and `sinter query`** — a design of queries over
  the graph of objects, and a command that runs one from the command
  line. v0.1 has neither; a script reads the JSON lines of Interchange
  instead. The work starts from a study of prior art, and it comes
  before SinterScript. `spec/algebra.md` describes an earlier algebra;
  no layered design holds one yet.
- **SinterScript** — a small language of its own in which a repository
  writes its own declarative checks and plugins over the streaming
  `PLUGIN` interface (`builtin-streaming-plugins`), such as "every
  requirement cites an issue of our tracker". Not designed.
  - A check is code in a file of its own. Its declaration, its reason,
    and its citations stand in a comment above the code, as Sinter
    tags. So a check has a revision and a reason, as every other item
    has.
  - It is built around the query algebra (`spec/algebra.md`), which
    comes first: a user runs a query from the command line. Until
    SinterScript exists, a repository gets most of the power of its own
    checks from a script that runs a query and fails when the result is
    not empty. Sinter does not report such a result as a finding.
  - Sinter stays a function of the checked trees. So a check always
    ends, it gives the same result for the same inputs, and it reads and
    writes nothing else.
  - It replaces rule files, the form of `spec/manifest.md` section 14
    and of the record `rule-files`: a rule or a finding class as a
    markdown file with its queries in the front matter. That form is
    withdrawn.
  - The work starts from a study of languages with the same aim, such
    as CodeQL, Rego, CEL, and Datalog.
- **Custom tag vocabularies and `designs` as a core plugin** — reify
  `designs` as a built-in core plugin rather than an always-on substrate
  feature, and allow custom namespaced tag vocabularies spelled
  `@ns/tag` (`builtin-streaming-plugins`). v0.1 keeps canonical JSONL
  and `.sinter/` schemas forward-compatible with this extension. As part
  of that work, evaluate moving `@atom` out of the core `designs`
  vocabulary into a Sinter-specific plugin vocabulary (such as
  `@finding` for finding classes, with another form for the fixed sets
  of state words and result words). Not designed.
- **Streaming WebAssembly plugin adapter** — a sandboxed WebAssembly
  adapter in `bridge/` (`wasmtime`) over the streaming `PLUGIN`
  interface, running third-party plugins with bounded memory and fuel
  (`builtin-streaming-plugins`). Not designed.
- **External subprocess plugin adapter** — an optional adapter over the
  streaming `PLUGIN` interface for external plugin binaries, considered
  only if later designed together with the Security design
  (`builtin-streaming-plugins`). Not designed.
- **Extensions that add their own checks and commands** — commands that
  an extension names as `<namespace>/<verb>`, extension commands that
  write files (for example, under `.sinter/local/<namespace>/` outside
  read-only `sinter check`), a default severity for each extension
  finding class and a setting that changes that severity,
  acknowledgments of extension findings, and the stream that carries
  extension results into `sinter check`. Not designed.
- **Architecture boundaries as Sinter findings** — an extension plugin
  for the boundaries of code. A repository declares the boundaries of
  its code in the plugin, such as its libraries, their layers, and the
  dependencies that each library may use. The plugin reports each
  broken boundary as a finding. When extension plugins exist, the
  boundary declarations of `docs/ocaml-architecture.md` and the
  dependency checks of `test/test_architecture.ml` can move onto that
  plugin. Not designed.
- **Non-JUnit test-runner plugins** — plugins for test runners whose
  reports are not JUnit XML (such as Go, RSpec, Gradle, and non-JUnit
  `nextest` output), implemented over the streaming WebAssembly plugin
  adapter or as standalone tools consuming `sinter scan` JSONL
  (`builtin-streaming-plugins`). Not designed.
- **Work tracking extension (`sinter-work`)** — a future external
  extension for tasks, plans, scopes, commit delivery lines, and
  post-merge delivery tracking, storing its own namespaced records in
  `.sinter/` (`two-tree-checks`). Not designed.
- **Revision-label reuse history audit (`reused-label`)** — an explicit
  history-walking audit that detects when a change reuses an earlier
  revision label of an item across git history (`two-tree-checks`). Not
  designed.
- **A dictionary of terms** — one definition for each term of a
  repository, in any file that Sinter reads. Every text, and every
  agent, then uses a term with one meaning. Not designed.
  - A new tag, `@term`, declares one term and its definition. A term has
    a slug, such as `default-branch` for the term "default branch".
  - The definition is normative: it fixes what the term means in every
    text of the repository.
  - The slugs of terms form one namespace for the whole repository,
    apart from the slug namespaces of `spec/vocabulary.md` section 4.1.
  - A slug of a term can start with a prefix and `/`, as in
    `ledger/claim`, to group the terms of one area. Today the slug
    pattern does not allow `/`. Also, `<ns>/<id>` is the form of an
    external id (`spec/vocabulary.md` section 4.2).
  - A citation of a term states the kind of its target, as in
    `@cites term:ledger/claim`. Today a citation never states a kind
    (`spec/vocabulary.md` section 4.1).
  - A term has no revision. Today every declaration has a revision
    (`spec/vocabulary.md` sections 5 and 9). The ledger also binds each
    approval to a revision (`spec/ledger.md` section 5.2).
  - A command that searches the terms and prints a definition. The same
    search can be a tool of the MCP server that the item
    **`sinter serve --mcp`** describes. The command overlaps with the
    item **`sinter search`**.
  - How Sinter shows a person that a definition changed. A changed
    definition changes the meaning of each text that uses the term. A
    possible way: Sinter compares the extent hash of each definition
    (`spec/vocabulary.md` section 6.1) at the diff base and in the
    working tree. It then reports each text that cites a term whose
    definition changed. That way does not find a text
    that uses a term with no citation. Undecided.
- **`sinter patch` and structured fixes** — restore normative edit sets
  and optional `edits` and SARIF `fixes` output fields additively at
  schema version 1 (`defer-auto-fixers`), and print the mechanical fixes
  of findings as a diff for `git apply`, design notes section 11.10.
  Sinter itself writes no file. Not designed.
  - Among its fixes: move a citation of a superseded item to its
    successor, and bump the revision of the citing declaration (record
    `cite-the-successor`).
- **Store commands and JUnit report import**
- **`sinter explain`** — design notes section 11.7. `sinter explain
  --short <class>` prints the sentence of the class that SARIF also
  writes (record `sarif-output`). Without `--short`, a paragraph of
  explanation and an example follow. SARIF can then take that
  paragraph for the full description and the help of each rule.
- **Show the approval delta so that a person reads it** — a person
  approves the changes to a set of items since their last approval
  (design notes section 6.4). How to show those changes so that the
  person actually reads what they approve is open. Not designed.
- **Signed judgments** — a judgment or a void in `.sinter/` (an
  approval, a decline, or a void) carries a signature that only the
  person who gives it can make. The list of persons of Approval says
  whose judgments and voids count, but it does not stop a forged `by`; a
  signature closes that gap. Today a program takes a judgment only on a
  confirmation that its standard input, its arguments, and its
  environment cannot give, such as an answer at the controlling
  terminal. An agent that runs the program on a pseudo-terminal can
  still give that answer; a signature closes that route. The record of
  decision R9 keeps signing as a later opt-in feature. Not designed.
  - The signing key stays with the person, for example in an SSH agent
    or on a hardware key, so that a program that an agent runs cannot
    use it without the person.
  - Readers check the signature of each judgment against the keys that
    the repository trusts, and a judgment without a valid signature
    counts for nothing.
  - It needs the designs Object store and Approval.
- **`sinter doctor` (repository and `.sinter/` diagnostics)** — an
  explicit diagnostic command for deep `.sinter/` and working-tree
  hygiene checks that routine `sinter check` does not run: checking
  `.sinter/local`, nested `.git` directories, FIFOs and other
  non-regular entries, non-UTF-8 entry names, `core.precomposeUnicode`
  path normalization, and full-store enumeration of broken
  `.sinter/objects/` files. Not designed.
- **Deferred v0.1 computations** — computations and query captures that
  v0.1 leaves out because no v0.1 feature reads them, to add only
  alongside a consuming feature: `changes#diffs` (git commit diff
  inspection) together with diff-mode baseline finding subtraction
  (subtraction of the findings of the base tree from the findings of the
  checked tree, where `@ack` lines apply before the subtraction),
  `documents#code-hash` (normalized definition body hashing for
  `code-drift`), `object-store#keep-tracker-data-out` (with future
  issue-tracker import), and `packs` definition `name`/`body` and
  `test-label` capture extraction. Not designed.
- **A security design** — a layered design of its own that states what
  Sinter defends against, and the guarantees that follow from that.
  Today the layered design Changes, which reads git repositories, holds
  its black-box safety obligations: during a repository read, Sinter
  runs no hook, repository executable or loadable, or program configured
  by an accessed repository, performs no fetch or other remote transfer,
  writes no working-tree file, changes no git ref, and follows no
  working-tree symbolic link when reading tree files. Not designed.
  - The cases that these obligations leave open: programs that the
    search path finds; settings files outside an accessed repository
    that user or system configuration includes; programs inside a
    working tree, also Sinter itself when it runs from its own checkout;
    and future commands that perform explicit network fetches (such as
    pack fetching).
  - The design can also hold the other guarantees of that kind, such as
    the confinement of grammar code in language packs and the
    confirmation of judgments (see "Signed judgments").
  - It is written among the last of the layered designs, even where its
    place in the order of dependencies is earlier, so that it covers the
    whole surface at once. It may be split into parts, or its work
    shared out, later.
  - v0.1 holds a Security design narrowed to the surfaces of v0.1, and
    it is written after the other designs of v0.1. The guarantees for
    the surfaces that come after v0.1 wait for those surfaces.
- **Reconsider the finding class `config-changed`** — the layered
  designs of v0.1 drop the class.
- **The host's own review as approval** — after the merge, the job reads
  through the host adapter which listed persons approved the pull
  request, and records it as an observation.
- **Host adapters beyond GitHub and the local adapter** — for example
  GitLab, with `refs/merge-requests/<iid>/head`.
- **Proofs of properties over well-formed graphs of objects** — proofs
  of properties of Sinter's algorithms over graphs of objects that obey
  the rules of the Ontology.
- **More detail in the JSON form of a claim from code** — richer detail
  on non-object citation edges, such as a `cone` code span, added only
  by extending the form.
- **A text form for task and plan definitions** — task and plan
  tracking moves out of v0.1 to the future `sinter-work` extension
  (`two-tree-checks`), which can consider both `.sinter/` and text
  representations. Not designed.
- **A design names the path of its vectors** — in v0.1, the parameter
  `vector-files` of the built-in `vectors` plugin locates vector files.
- **Parameter bindings on cited designs** — a citing design binds
  parameters of a cited lower design directly in its `@cites` tag, with
  syntax of the form
  `@cites other@rN with {param-1="foo", param-2=42}`. In v0.1,
  parameters remain unbound across designs until top-level
  configuration binds them globally. Not designed.
  - Binding parameters at the citation specializes `other` for the
    citing design, and Sinter checks the supplied values against the
    parameter schemas of `other`.
- **Local aliases for cited designs and items** — a citing design binds
  a local name to a cited design or a cited item, with syntax of the
  form `@cites third@rN as new-id` (or
  `@cites third#item@rN as local-name`). References inside the citing
  design then use the local name instead of the target's global slug or
  item name. Not in v0.1. Not designed.
  - Local aliases shorten long slugs and decouple internal references
    from global names.
  - Combined with parameter bindings on cited designs, local aliases
    let one design cite the same parameterized design multiple times
    under different parameter bindings, each with its own local name.
- **A fix that adds an object file in `.sinter/`** — v0.1 offers no
  fixes (`defer-auto-fixers`); once `sinter patch` restores in-place
  edits, adding `.sinter/` object files through fixes waits for a later
  design. Not designed.
- **Acknowledgments in `.sinter/`** — a kind of record for an
  acknowledgment of a finding. v0.1 has no acknowledgments there.
- **Planned revisions of items in `.sinter/`** — a future extension of
  `sinter-work` (`two-tree-checks`) in which a task definition names the
  declared items that its work may revise or add. Not designed.
- **Identity objects for tests, sites, persons, agents, findings, and
  commits** — in v0.1, none of these gets an identity object, and commit
  names stay values.
- **Sinter's index as a cached database** — a cache, probably SQLite,
  that Sinter reads in most operations instead of reading repository
  trees and `.sinter/` again. Content ids are its primary keys, and
  edges are rows that name two content ids. The index stays a cache:
  every result equals the result of a fresh read of the checked trees.
  It adds `sinter tracker fetch`, the tracker keys, and `--no-cache`,
  which v0.1 defers.
- **Store-change export and readable views of changes to `.sinter/`** —
  two-tree export of the objects that a change adds to `.sinter/` and
  of the identity objects that those objects name. Tools, views, and
  automated comments on pull requests then show each new object with
  the keys of its identity objects (names, external ids, pins) in place
  of their content ids. Both the store-change export and the readable
  views wait for a later design; in v0.1, Interchange exports the
  objects of one tree and writes check findings without store objects.
- **The Command line specification, Views, and Reports' forms for
  persons** — designs that v0.1 defers.
- **Ideas from OpenSpec** — OpenSpec (openspec.dev) is a framework in
  which an AI coding assistant, a program such as Claude Code that
  writes code, writes a specification of each change before the
  assistant writes the code. A person reviews the specification. The
  checks of OpenSpec test only the form of the specifications, and
  nothing ties a specification to the code or to the tests. The ideas
  below are to explore when the work reaches them. Not designed, and
  not decided.
  - A view of the requirements that a change adds, changes, removes,
    or replaces. In OpenSpec, the assistant writes this view by hand
    for each change, as a "delta spec". Sinter knows each item and its
    revision at the diff base and in the working tree, so it can
    compute the view from the diff. The view can serve the item **Show
    the approval delta so that a person reads it**.
  - An example for each requirement. OpenSpec checks that each
    requirement has at least one scenario: a condition and its outcome.
    Sinter could report each requirement of a design that no group of
    conformance vectors and no test with a `@verifies` covers.
  - A reason when a requirement goes out of force. OpenSpec asks for a
    reason and a migration for each requirement that a change removes.
    Sinter could ask for one line of description on a status tag that
    takes a requirement out of force, and on a `@supersedes` that
    replaces a requirement. The line says why the requirement goes, and
    what a user of the requirement does instead.
  - A reader of OpenSpec repositories. The reader takes the
    requirements and the scenarios of OpenSpec specifications as Sinter
    items. A project that plans its changes with OpenSpec can then cite
    those requirements from its code and its tests with Sinter's tags.
    Sinter then reports the suspect citations of those requirements,
    and it reads the test evidence for them. Which part of Sinter
    reads OpenSpec specifications is undecided.
  - Citations across repositories. In OpenSpec, a "store" keeps the
    specifications in a repository of their own, and code repositories
    refer to the store and only read it. Nothing copies a change from
    one repository to another by itself. OpenSpec never finds a store
    by its name alone, because two repositories in different
    organizations can have the same name. The same shape could serve
    citations from one repository to the items of another, and it
    agrees with the rule that `sinter check` never reads the network.
  - A guided first change. The `onboard` workflow of OpenSpec takes a
    person through one small, real change in a repository that already
    exists, from start to end, in about 15 minutes. The user manual
    (plan `sinter-user-manual`) could start the same way, on a
    repository that the reader already has.
- **The coverage ladder** — whether a test ran the code that it claims
  to verify (design notes section 4). The layered design of test
  evidence counts a promise as kept from test results alone: a passing
  test keeps it, also when the test never ran the code that satisfies
  the requirement. A later layered design of its own adds coverage: a
  promise then counts in full only when a coverage report shows that
  the test ran that code. Not designed.
  - Most coverage formats have no specification, and none ties a
    coverage record to a test name of a report file. The design starts
    from research on the formats.
  - The finding classes `unexercised` and `unmeasured` wait for that
    design.
- **The coverage of each test for Rust and Go** — rung 4 of the
  evidence ladder needs the coverage of each test (design notes
  section 4). To run each test that carries a `@verifies` in its own
  process is correct and slow. A driver could merge the coverage files
  of `cargo llvm-cov` by test name, or run `go test -run` for each
  test. Whether either can be fast enough for the hook after each
  edit, and not only for CI, is unknown. Until then, these packs
  report rung 4 as `unmeasured` on a local machine, and as
  `unexercised` or `passing` in CI. Not designed.
- **Issue trackers** — plans and steps that point at issues in a
  tracker such as GitHub, GitLab, or Jira.
  - A pointer from a plan or a step to an issue that is not a promise.
    Today every tag in a plan file is a promise, so `@cites gh/42` in a
    step promises a citation; it does not say that the step carries out
    the issue. It shares its design with `@pin`.
  - The state of an issue, read by a routine outside Sinter and written
    into a file, as the next item describes; `sinter check` never reads
    the network.
  - A converter outside Sinter that turns a sequence of issues into a
    plan file and opens a pull request, or into a draft that a person
    records in the ledger.
  - Nothing flows back to the tracker when a plan closes. Not designed.
- **Observations of the outside world** — an obligation that a
  decision record makes and that never ends, where the work depends on
  events outside the repository. An example is a decision to keep
  every dependency at its newest release.
  - A routine outside Sinter checks outside sources on a schedule,
    for example new releases and security advisories. It writes what
    it finds into a file in the repository, as evidence import does.
    `sinter check` never reads the network.
  - A check that the repository writes (the item **SinterScript**),
    whose origin is the record, reports on that file. A plan that cites
    the observation, or an `@ack`, clears the report.
  - It shares its design with `@pin` (`spec/vocabulary.md` section
    7.4) and with evidence import. Not designed.
- **Assumptions about dependencies** — a design can rest on the
  behavior of something that the project runs but does not control: a
  library, a grammar, or a tool, each at a version. Today a design
  states such behavior, with the version, in a term or a requirement.
  Not designed.
  - A new kind of declared item, an assumption, states one such fact and
    names the dependency and its version.
  - A test that observes the fact verifies the assumption with
    `@verifies`, as a test verifies a requirement. When an update of the
    dependency breaks the fact, the test fails, and Sinter reports the
    assumption as not verified.
  - Sinter reports an assumption that no test verifies, as it reports an
    untraced requirement.
  - An assumption has a revision, and citations pin it as they pin any
    other item.
  - A team that writes Sinter again from the designs (the item **A
    clean-room implementation as the acceptance test of the designs**)
    learns from the assumptions what each design takes from outside the
    repository.
  - It needs the design of test evidence, and a revision of the designs
    Identifiers and Ontology for the new kind.
- **Plans with their journals** — show each plan step with the
  journal entries for the step (record `plan-journals`): the step and
  its promises by default, the journal entries on request. Not
  designed.
- **Plans made of plans**: a step of one plan names another plan as
  its work, so that a large plan can split into smaller plans. The
  step is done when the plan it names is completed. For example, a
  step of `sinter-v0.1` would name the plan `readable-output`. Not
  designed.
- **Branches that deliver one plan at the same time** — two branches
  that deliver steps of one plan at once are not reported as an
  overlap, because the plan is no claim on either branch (record
  `plans-span-branches`). Not designed.
- **Commit trailers** — read the `Step:`, `Record:`, `Issue:`, and
  `Meets:` trailers of the commits on a branch (record
  `commit-messages`) and check them against the plan and the diff.
  Not designed.
- **jj repositories without `.git`** — support a jj repository that
  is not colocated, and a jj workspace that has no `.git`. A small
  locator asks `jj` for the git folder and for the parent of the
  working-copy commit, and Sinter then runs git as it does today. Not
  designed.
- **`sinter search`**
  - Keyword search over titles, descriptions, and extents.
  - Semantic search: a bundled local model, an external service
    behind an opt-in, or a pluggable backend. Undecided.
  - Scope: all declaration kinds and plans, or decisions only.
    Undecided.
- **`sinter serve --mcp`**
  - An MCP server over stdio; tools named after the CLI verbs.
  - The decision record answers the "no MCP server" argument in the
    design notes, section 9.1.
  - A richer Claude Code plugin on top of the server: MCP Apps UI that
    shows plans, decisions, and other Sinter information to the user
    inside the client. A desired outcome, not yet designed.
- **`sinter serve --detach`** — a mode that outlives its caller, on a
  socket, for several clients.
- **`sinter serve --lsp`** — a Language Server Protocol adapter on the
  serve loop, after the MCP adapter. A child of the editor; it informs
  and never blocks a save.
  - Diagnostics on edit from the findings, and code actions from the
    mechanical fixes of `sinter patch`: re-pin, bump, rename fix-up,
    `@ack` insertion.
  - Hover, go to definition, and find references over the graph: a
    citation to its declaration, a declaration to its citing sites and
    tests, a `@verifies` to its rung, a `@decision` to its record.
  - Completion: the tag words, the slugs in the index, the test names
    a pack captures.
  - Rename as deletion plus declaration across the repository.
  - One server for a person's editor and for the Claude Code plugin
    (`.lsp.json`), so an agent gets diagnostics on every edit through
    the same protocol.
- **`spec/protocol.md`** — the `serve` request and response protocol,
  as a specification of its own.
- **The serve loop, the porcelain form, and `sinter parse`** — the
  migration to the designs removes `sinter serve`, the output form
  `-o porcelain` with `spec/porcelain.md`, and `sinter parse`, because
  no design of v0.1 holds them. When the migration removes each one,
  this entry names the last commit on `main` that holds its code, so
  that a later design can start from it. The entries for `sinter serve
  --mcp`, `--detach`, and `--lsp` wait for that later design.
- **The harness specification** — `sinter brief`, `sinter declare`, and
  `sinter hook`, which v0.1 defers.
- **Plugins for coding-agent harnesses** — a package for each harness
  that runs Sinter at the right moments of an agent's session, so that
  no person wires it up by hand.
  - An OpenCode plugin: run the preview at the hand-back, show the
    findings to the agent, and stop the hand-back on a finding that
    blocks.
  - The same for Claude Code (beyond the skills in `plugins/`), Codex
    CLI, Gemini CLI, and Cursor.
  - Each plugin says that an agent runs Sinter, so that Sinter writes no
    judgment and no void for an agent.
  - Each waits for the harness specification.
- **Views inside OpenCode** — OpenCode's plugins for its terminal and
  graphical interfaces can show Sinter's state beside the agent's work.
  First research what those plugins allow; then, for example, a panel
  of the findings of the current change, the tasks of the session with
  their states and promises, and the requirements that the change
  touches.
- **Hooks of git and of the harness** — `sinter init` registers hooks:
  pre-commit and pre-push for a person, and the hand-back of a harness
  for an agent. They go with the harness specification.
- **Editor extensions** — VS Code, Zed, Neovim, and JetBrains, on the
  Language Server Protocol adapter: go to the definition of a cited
  item, show findings in place, show the state of a requirement or a
  task on hover, and name any object by its hash.
- **CI templates** — a GitHub Action and a GitLab CI template that run
  `sinter check` at both gates and import JUnit test reports.
- **Skills for agents** — skills and prompts that teach an agent to
  write task and plan definitions, to write delivery lines, and to read
  and answer findings.
- **The look of Sinter** — a visual identity: a logo and an icon, colors
  and type for the documentation site, the user manual, and the views of
  editors and harnesses, and a short guide to the style of Sinter's own
  output.
- **Rank the items of the brief** — the brief ranks its items by
  their distance in the graph from the step's scope (design notes
  section 8.1). A wrong brief is worse than a short one, because it
  fills the budget with the wrong requirements. Other weights are
  possible: the number of citations, the recency of approval, or the
  declarations that the step's promises reach through `@refines`.
  Measurements of real sessions will decide; the metrics of the
  ledger (design notes section 6.4) will show the answer as fewer
  violations in each turn report. Not designed.
- **Pack distribution and `sinter pack verify`** — a fast-follow after
  v0.1: a packs repository that publishes each language pack with its
  hash, `sinter pack add`, `sinter pack verify` (carrying the whole-pack
  verification checks that routine `sinter check` does not run:
  `well-named-pack`, `pack-hash`, `licenses/` directory checks, and
  eager compilation of all declared grammars), the lock file
  `sinter.lock`, a user cache, and the check of each archive. In v0.1,
  only the markdown pack is built in, and the pack of every other
  language comes from a local folder for that language, which the
  project's settings name (record `local-pack-folders`).
- **`sinter-packs` repository** — the language packs, in the
  repository `sinterworks/sinter-packs`, with the licenses that
  `docs/licensing-setup.md` describes.
- **Run the examples of the user manual in the browser** — a reader
  of the user manual, which the plan `sinter-user-manual` builds, runs
  each example command on the web page, and edits the files of the
  example. Not designed.
  - Sinter runs in the browser of the reader. wasm_of_ocaml compiles
    Sinter to WebAssembly, the program format that browsers run.
  - A second bridge, in JavaScript, loads the tree-sitter grammars with
    web-tree-sitter. The bridge in `bridge/` uses wasmtime, which
    cannot run in a browser.
  - A layer in `lib/git.ml` lets Sinter use a git written in
    JavaScript, such as isomorphic-git. Today Sinter starts the `git`
    program as a separate process, and a browser cannot start a
    process.
  - A preprocessor of mdBook, the program that builds the manual,
    turns each example command into an element that the reader can
    run. The setting `additional-js` adds the editor and the terminal
    to each page.
  - Ways that were put forward and not chosen: Linux and the `sinter`
    program in one WebAssembly image, made with container2wasm, which
    is a large download and slow to start; WebVM, because its engine,
    CheerpX, needs a commercial license for use by an organization;
    and a server that runs the examples, which needs hosting and a
    secure sandbox.
- **"Developing With Sinter"** — a second text beside the user manual,
  "Using Sinter". The user manual teaches the tool. This text teaches a
  way of working: how a person who works at the level of design uses
  Sinter with coding agents, and why. Such a person sets the direction,
  writes the contracts, gives the work to agents, and reviews by
  intent. The text has an opinion, and it reads as a long essay in
  sections more than as a manual. Its readers decide how a team works,
  and many of them do not use Sinter yet. Not designed.
  - Where it lives: a second mdBook book beside the user manual, one
    long page, or a post outside the repository. Undecided.
  - Its voice: the rules of the section "Writing" in `CONTRIBUTING.md`
    apply to every text in the repository. An essay with an opinion may
    need a freer voice. Undecided.
  - When to write it: after the method of work and the design of Sinter
    stop changing. Undecided.
- **JUnit test evidence for Sinter itself** — JUnit XML output from the
  test suite, for the built-in `junit` plugin.
- **Tests with no name** — the OCaml tests of `ppx_expect` and
  `ppx_inline_test` are anonymous extension nodes, and the runner
  reports no name for them. The OCaml pack needs a way to bind their
  results before it can read them as tests. This matters because
  Sinter checks its own code. Not designed.
- **Libraries for Sinter in several languages** — one library for each
  of a few common languages, each in a repository of its own under
  `sinterworks`, such as `sinter-rs`, `sinter-go`, and `sinter-py`. A
  library holds what a program in that language needs to work with
  Sinter's formats, in modules that a person can use one at a time. Not
  designed.
  - One module supports authors writing streaming WebAssembly plugins
    over the post-v0.1 WebAssembly plugin adapter (including non-JUnit
    test-runner plugins, `builtin-streaming-plugins`).
  - The module holds the boilerplate that every plugin repeats: reading
    input streams, encoding canonical JSON objects, writing derived and
    finding streams, and exporting the host interface.
  - Where a language has common bindings for WebAssembly, the module is
    written against them.
  - Another module is the test adapter for conformance vectors of that
    language's test frameworks (see the next item).
  - Which languages come first, and which other modules each library
    has, are open.
- **Test adapters for conformance vectors** — a library for each test
  framework that loads the conformance vectors of a design and runs one
  test case for each vector, so that a test of an implementation cites
  the vector-group `@schema` item that it checks. Not designed.
  - A test cites its vector-group schema directly, such as
    `@verifies data-forms#toml-document-vector@r1`. The adapter loads
    the vectors whose `form` pin matches that schema from the bound
    vector file (`vectors`).
  - Each vector becomes one test case, so a failure names the vector by
    its line number and its group.
  - The adapter fails a test whose pinned schema revision no longer
    matches the schema's current revision.
  - The built-in `vectors` plugin traces each such passing test to the
    vector `@schema` it verifies and reports each in-force pinned schema
    that lacks a passing verifying test when JUnit test evidence exists.
  - Each adapter is a module of the library for its language (see
    "Libraries for Sinter in several languages").
  - The first adapter is for Python and pytest, as a decorator. Others
    follow for the test frameworks of the language packs.
  - In Python, the decorator can read the schema pin directly so the
    language pack recognizes the `@verifies` edge without a separate
    comment.
- **A clean-room implementation as the acceptance test of the designs**
  — before the release of v0.1, a new implementation of the core
  features of Sinter, in another language, written from the designs
  alone. Probably done once. Not designed.
  - The people or agents that write it read only the designs, their
    conformance vectors, and the standards that the designs cite. They
    do not read Sinter's code, its tests, or the history of the designs.
  - The new implementation passes every conformance vector of the
    designs that it implements.
  - Both implementations then run on Sinter's own repository and on a
    corpus of small example repositories. Each example holds a known
    issue that Sinter must report, such as a citation that pins an old
    revision. Both implementations must report the same findings.
  - Each disagreement is a gap in a design or a defect in one of the
    implementations. A gap is fixed in the design.
  - Which features count as the core, and which language the new
    implementation uses, are not decided.
- **An acceptance kit for designs** — a tool of its own beside Sinter:
  a local page on which a person reads each scenario of a design, runs
  independent models of the design on the scenario's input, changes the
  input, and marks whether the behavior is wanted. The design work of
  Sinter uses a first version of it. Not designed.
  - Each scenario shows the requirements, schemas, and other items of
    the design that it rests on, with their text in expandable detail.
  - A person can highlight any shown text and attach a comment to it, as
    feedback or as a question, and later also a screenshot or another
    file.
  - A common framework with hooks for each design replaces the page
    elements and scaffolding that each kit builds again.
  - The texts of each kit are edited for plain, tight language before a
    person reviews them.
  - The review shows a few fully worked scenarios, and then only the
    scenarios where the models disagree, where behavior emerges from
    several rules and can confuse, or where a contentious behavior has a
    real alternative. The other scenarios stay as reference.
- **Reference models of states, and mutation testing mapped to
  requirements** — how executable models and mutation testing check
  Sinter's code. Not designed.
  - A reference model is a short program, written from a design alone,
    that computes what the design says. A property test gives the same
    generated inputs to the product and to the model, and compares
    their outputs.
  - Models are written only for the computation of states, such as the
    states of items and the pins that become suspect. There a naive
    program recomputes the result from scratch, with no cache, no
    incremental update, and no error messages, so the model stays much
    smaller than the product.
  - No models are written for parsers, hashes, or file formats. There
    the design gives the algorithm itself, so a model is a second
    implementation of it, and both implementations tend to share the
    same misreadings of the design. The conformance vectors and the
    test suites of the cited standards check these parts.
  - Mutation testing changes the product's code. Each mutant that no
    test kills maps, through the `@satisfies` tag of the changed code,
    to a requirement whose tests or vectors are weak. A requirement
    that no code satisfies needs no mutant: the traceability check
    already reports it.
  - A model is mutated only where a small model already exists. A
    mutant of the model that no vector kills shows a part of the design
    that the vectors do not fix.
  - The executable models that check each design while the design is
    written stay. They have another aim: they check that the
    conformance vectors of a draft agree with its text. They do not
    test the product.
- **Tags in Python docstrings** — in Python, a docstring is a statement
  that consists of one string literal, not an f-string, and that is
  the first statement of a module, a class, or a function. Python
  keeps the documentation of that module, class, or function in its
  docstring. The language pack for Python (`spec/packs.md` section 2)
  reads tags only in `#` comments:
  its query file `tags.scm` (`spec/packs.md` section 4.2) captures no
  string literal, and `spec/vocabulary.md` section 2 forbids tags in a
  string literal. So Sinter reads no tag line (`spec/vocabulary.md`
  section 3.1) in a docstring. A new release of the pack could read
  tag lines in docstrings too. Not designed. This list is a sketch of
  the places that such a change would probably touch, and it is not
  complete:
  - `spec/vocabulary.md` section 2: an exception for docstrings to the
    rule against tags in string literals.
  - `spec/packs.md` section 4.2: a way for `tags.scm` to capture a
    docstring and no other string literal. A query captures a node of
    the syntax tree (`spec/packs.md` section 4.1). The grammar that
    the pack pins, tree-sitter-python v0.25.0, has no kind of node for
    a docstring.
  - `spec/packs.md` section 3.4: the quotes of a docstring as comment
    sigils, the texts that open a comment, close it, or start an inner
    line of it. A sigil is a fixed text, and a string literal can start
    with a prefix such as `r`, `R`, `u`, or `U`, so the sigils need a
    new form or a new rule.
  - `spec/packs.md` sections 6.1 and 6.2: a docstring would become a
    comment and stop being code. A `#` comment on the line before or
    after a docstring would then join its run, the sequence of
    comments that Sinter reads as one unit.
  - `spec/packs.md` section 6.4: the attachment of a docstring's run
    to the class or function whose docstring it is. A run attaches
    only to an attachment target that starts after the run. A
    docstring is part of the body of its class or function, so its run
    starts inside its target and cannot attach to it. It can attach
    instead to the next attachment target, such as the first method of
    a class, when the three conditions of section 6.4 hold. Otherwise
    it is unattached. An attachment target is a definition, a test,
    or a group (`spec/packs.md` section 6.4). The docstring of a
    module needs a target of a new kind, because a file is not an
    attachment target.
  - If `documents#code-hash` returns in a future revision, a docstring
    with tag lines would also interact with how definition body hashing
    strips comment sigils and tag lines.
  - `spec/packs.md` section 2.5: the kind of the new release. A minor
    release changes no extent hash (`spec/vocabulary.md` section 6.1).
    The extent of a block of tag lines (`spec/vocabulary.md` sections
    3.1 and 6.1) is the tag-bearing text of its run. So a `#` comment
    that joins the run of a docstring changes the extent of each block
    in that comment, and the release may need to be a major release.
  - The code of Sinter's scanner, and its tests.
- **Drop the pins on the measuring tools** when upstream `bisect_ppx`
  and `mutaml` release versions that install beside the lock file
  (`docs/decisions/instrumented-tooling.md`).
- **A fuzz target for the bridge boundary** — `crowbar` under AFL over
  the result-buffer decoder and the wasm export reader, built outside
  the test suite. `docs/decisions/test-rigor.md` notes the choice.
- **Grammars that cannot reach outside their tables** — tree-sitter
  0.26.13 parses in native code, with the parse tables that it copies
  out of the WebAssembly module of a grammar, and it reads those tables
  with no bound check (`ts_language_lookup` in its `src/language.h`). So
  the tables of a crafted grammar in a pack can make the parser read
  memory outside the tables, in Sinter's own process, or loop. The
  layered design of language packs states the guarantee that the
  content of a pack reaches no file outside its folder tree, no network,
  no clock, and no process, and that each reading ends. Today's bridge
  does not meet it. Not designed.
  - One way: check the tables of a grammar when Sinter loads it, so that
    each index and each count stays inside its table.
  - Another way: run the parse in a sandbox, such as the parser of
    tree-sitter itself compiled to WebAssembly and run in wasmtime with
    limits.
  - A fuzz target over the tables of grammars, as for the bridge
    boundary.
  - Packs are pinned by their hashes, so a crafted grammar reaches Sinter
    only in a pack that a person installed.
- **Fuzz targets for the readers of text** — `crowbar` under AFL over
  the readers that Sinter builds from the designs Text and Identifiers:
  the UTF-8 decoder, the reader of tag lines, the reader of id patterns
  and bindings, and the reader of inline citations in Markdown. Built
  outside the test suite, as the target for the bridge boundary is.
  Not designed.
  - A target feeds a reader generated input and reports each input
    that makes the reader raise an exception or run past a time limit.
  - Inputs that take time out of proportion to their length are a main
    aim, such as square brackets nested many levels deep in Markdown.
- **A generated third-party list** — `THIRD_PARTY.md` built in CI from
  `bridge/Cargo.lock` and `sinter.opam.locked` (`cargo about` or
  `cargo license` for the Rust tree), with a drift check. `cargo deny`
  checks the Rust licences against an allowlist until then.
