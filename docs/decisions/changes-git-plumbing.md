<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Read the git directory through git's plumbing commands and the working tree with Sinter's own code
@decision changes-git-plumbing
@supersedes git-format-readers v1
@cites git-versions
@cites file-read-calls
@cites licensing
@cites layered-designs
The library `sinter.changes` reads the objects, refs, configuration, and index of a git repository through a fixed set of git's plumbing commands. The library runs these commands with options and an environment that turn off every program and every transfer that git could start. Sinter's own code reads the working tree, the ignore files, and the attributes files. Sinter's own code also computes the check-in conversion, which is the change that git makes to a working-tree file before git stores the file, without a filter program.

## Context

The design Changes (`docs/designs/changes.md`) specifies the results
of a repository read. A program may read a repository in any way that
gives those results. The design also states six safety requirements:
`perform-no-remote-transfers`, `keep-working-tree-files-unchanged`,
`keep-refs-unchanged`, `follow-no-working-tree-links`,
`run-no-configured-programs`, and `gain-no-repository-privileges`.

The record `git-format-readers` chose readers of Sinter's own for
every format of a git repository: loose and packed objects with SHA-1
or SHA-256 ids, refs in the files format and in reftable, the
configuration, and git's index. That record counts about 4,000 lines of
such readers. Those readers need the OCaml packages `decompress`,
`checkseum`, and `optint`, which inflate the zlib data of git objects.
Each new git format needs new reader code.

Git's plumbing commands are the commands that git gives for other
programs. Their output has a fixed form. They read every format that
the installed git reads.

The record `git-format-readers` reports two failures of git 2.54 on
test repositories:

- Git waited without end on a named pipe in the place of an included
  configuration file or of an ignore file. This failure broke the
  requirement `avoid-working-tree-waits`.
- Git changed a repository whose index was split. This failure broke
  the requirement `keep-repositories-unchanged`.

The design Changes no longer holds either requirement.

The check-in conversion includes the end-of-line conversion of
`gitattributes`. A clean filter is a program that the git
configuration names for this conversion.

## Decision

- `sinter.changes` runs only these git commands:
  - `rev-parse`, for the git directory, the object format, and the
    root of the working tree;
  - `config --list -z`, for the configuration;
  - `for-each-ref`, for the refs under `refs/`;
  - `symbolic-ref --no-recurse -q`, `show-ref --exists`, and
    `rev-parse --verify --quiet --end-of-options`, for a ref that the
    listing of `for-each-ref` does not hold;
  - `cat-file --batch-command`, for the objects;
  - `ls-files -s -v -z --full-name -- :/`, for git's index;
  - `var`, for the paths of the system and global attributes files.
- No command writes git's index or a ref.
- Each open repository read runs one `cat-file --batch-command`
  process. A read of a submodule is a separate repository read, with
  its own `cat-file` process.
- A root ref is a ref whose name does not start with `refs/`, such as
  `HEAD`. `sinter.changes` reads a root ref only when its name meets
  the rules of `gitglossary`: `HEAD`, one of the five irregular root
  refs, or upper-case ASCII letters and underscores that end in
  `_HEAD`. `symbolic-ref --no-recurse -q` reads a symbolic root ref.
  `show-ref --exists` tells whether a direct root ref exists.
  `rev-parse --verify --quiet --end-of-options` gives the object name
  of a direct root ref. `cat-file --batch-command` gives the kind of
  that object.
- Sinter's OCaml code decodes the output of each command.
- Sinter's OCaml code computes merge bases from the parents of
  commits. The same code computes the change base from the parents of
  commits. The design Changes defines the change base of a commit as
  the one merge base of that commit and the commit of the default
  branch.
- Each run starts the `git` program directly, with no shell, at an
  absolute pathname. The caller gives the pathname, or the library
  takes the first executable file named `git` in the absolute
  directories of `PATH`.
- Every run starts with the options `--no-pager`,
  `--no-replace-objects`, and `--no-optional-locks`. Every run also
  starts with `-c core.fsmonitor=false`, `-c core.hooksPath=/dev/null`,
  `-c protocol.allow=never`, `-c core.alternateRefsCommand=false`, and
  `-c core.untrackedCache=false`. Options of the command line take
  precedence over every configuration file.
- The environment of git holds `GIT_TERMINAL_PROMPT=0`,
  `GIT_OPTIONAL_LOCKS=0`, `GIT_NO_LAZY_FETCH=1`,
  `GIT_NO_REPLACE_OBJECTS=1`, and `LC_ALL=C`.
- The environment of git also holds these variables of the caller,
  when the caller gives them:
  - `PATH`, with only its absolute directories;
  - a fixed list of variables that select the configuration or limit
    the search for the repository, such as `HOME`, `GIT_CONFIG_GLOBAL`,
    and `GIT_CEILING_DIRECTORIES`;
  - each variable whose name starts with `GIT_CONFIG_KEY_` or
    `GIT_CONFIG_VALUE_`;
  - the six variables that select the repository: `GIT_DIR`,
    `GIT_WORK_TREE`, `GIT_COMMON_DIR`, `GIT_INDEX_FILE`,
    `GIT_OBJECT_DIRECTORY`, and `GIT_ALTERNATE_OBJECT_DIRECTORIES`.
- The environment of git for a read of a submodule does not hold the
  six variables that select the repository.
- The environment of git holds no other variable of the caller. The
  library reads no variable of its own process.
- The requests to `cat-file` go through a pair of connected sockets.
  A write to a socket raises no `SIGPIPE`:
  - The socket has the option `SO_NOSIGPIPE` where the system defines
    that option.
  - Each `send` has the flag `MSG_NOSIGNAL` where the system defines
    that flag.
  - The build fails when the system defines neither.
- The library changes no signal handling of the process.
- Sinter's own code reads the working tree. The C stubs of
  `sinter.changes` are C functions that the OCaml code of the library
  calls through `external` declarations. These C stubs open each
  directory under the root of the working tree one name at a time, with
  `O_NOFOLLOW`. The C stubs take the kind of each entry from the entry
  itself. The C stubs open each file with `O_NOFOLLOW` and
  `O_NONBLOCK`. The flag
  `O_NONBLOCK` stops the open of a named pipe from waiting for a
  writer.
- Sinter reads a `.gitignore` or `.gitattributes` file only when that
  file is a regular file.
- The OCaml modules `Wildmatch` and `Ignore` give the matches of the
  ignore patterns.
- The check of uncommitted work (`changes#uncommitted-work@r1`) runs
  no filter program. When the attribute `filter` of a file names a
  driver whose clean filter applies, the content of the file counts as
  equal to its index blob. The configuration decides whether the clean
  filter of a driver applies:
  - The last entry of `filter.<driver>.process` decides first when
    that entry has a value. The filter applies when that value is not
    empty. An empty value turns the filter off, even when
    `filter.<driver>.clean` has a value that is not empty.
  - When `filter.<driver>.process` has no entry, or when its last
    entry has no value, the last entry of `filter.<driver>.clean`
    decides in the same way.
- For every other file, OCaml code applies the end-of-line conversion
  of `gitattributes`. The check does not apply the attributes `ident`
  and `working-tree-encoding`.

## Alternatives considered

- **Readers of Sinter's own for every git format** (record
  `git-format-readers`). Not chosen: Sinter keeps about 4,000 lines of
  readers and three packages for inflation. Each new git format needs
  new code. The plumbing commands meet the six safety requirements of
  the design with the options above.
- **Run git also for the working tree**, for example
  `git status` or `git ls-files --others`. Not chosen: git then
  reads the ignore files of the working tree. A run of git 2.54 waited
  without end on an ignore file that was a named pipe (record
  `git-format-readers`).
- **A git library.** Not chosen, for the reasons of
  `git-format-readers`:
  - libgit2 is under a license that the record `licensing` does not
    allow.
  - ocaml-git depends on a library under LGPL-2.1-only.
  - gitoxide reads no reftable.

## Consequences

`sinter.changes` needs an installed `git` program. The record
`git-versions` gives the git versions that `sinter.changes` supports.

The output of each command is input from outside the process. The
module `Decode` validates that output. A malformed output ends the read
with an error. Two commands are exceptions:

- When `rev-parse --show-toplevel` fails or does not give one line,
  the read counts the repository as a repository with no working tree.
- When `var` fails or does not give one line, the read counts the
  attributes file as absent.

The C stubs of `sinter.changes` make the POSIX calls that the OCaml
`Unix` library lacks, for the reasons of `file-read-calls`.

A layered library is one of the dune libraries that hold the code of
Layers 0 to 5 of the layered designs (record `layered-designs`). No
layered library depends on `decompress`.

A repository that uses a clean filter can hide a change of content
from the check of uncommitted work.
