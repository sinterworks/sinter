<!-- SPDX-License-Identifier: CC-BY-4.0 -->
<!-- Copyright 2026 The Sinter Authors -->

# Changes
@design changes@r1
@cites {
    conformance@r1, text@r1, files@r1, data-forms@r1, ontology@r1,
    gitdoc/git, gitdoc/gitrepository-layout, gitdoc/git-worktree,
    gitdoc/gitglossary, gitdoc/gitdatamodel, gitdoc/git-config,
    gitdoc/gitignore, gitdoc/gitattributes, gitdoc/git-check-ref-format,
    gitdoc/git-fetch, gitdoc/git-status, gitdoc/git-update-index,
    gitdoc/githooks, posix/2024,
}
Git repositories store commits, refs, and working trees from which programs read commit parents, trees of files, and change bases under black-box safety obligations.

A git repository holds commits in its object databases, stores refs,
and maintains zero or more working trees. Each commit names its parent
commits and points to a git tree object. Comparing a commit or working
tree with the default branch or a first parent selects the head tree and
base tree of a check.

What a conforming program returns while another process modifies an
input repository or working tree is a matter of quality of
implementation; safety obligations still hold.

## Git repositories and commits

@spec repository@r1

A git repository stores commits in its object databases and holds
configuration and zero or more working trees. Each commit names its
parent commits in order. A program reads values from a git repository in
a repository read under black-box safety obligations.

### Definitions

#### Git directory

@term git-directory@r1
@cites {
    gitdoc/git, gitdoc/gitrepository-layout, gitdoc/git-worktree,
    files#directory@r1,
}

The **git directory** of a git repository is the `directory` that holds
the files of that git repository shared by its working trees:
`$GIT_COMMON_DIR`, or `$GIT_DIR` when no common directory is set, as
`git`, `gitrepository-layout`, and `git-worktree` define those paths
(for example, the `.git` directory of a main working tree).

#### Working tree

@term working-tree@r1
@cites {
    gitdoc/git, gitdoc/gitrepository-layout, gitdoc/git-worktree,
    files#{directory@r1, directory-tree@r1},
    #git-directory@r1,
}

A **working tree** of a git repository is its main working tree or one
of its linked working trees, as `git-worktree` defines them. A working
tree has a **root directory**, which is the root of the `directory-tree`
of files that a person edits, and a **directory of the working tree**,
which holds the `HEAD` of that working tree:

- For the main working tree, the directory of the working tree is the
  `git-directory`.
- For each linked working tree, the directory of the working tree is its
  directory inside the `worktrees` directory of the `git-directory`, as
  `git-worktree` and `gitrepository-layout` define linked working trees.

**Git's index** of a working tree is the file `index` in the directory
of that working tree, with one exception: for the working tree selected
by the environment in which the program started (through `GIT_DIR` and
`GIT_WORK_TREE` or the starting directory, as `git` defines it), when
`GIT_INDEX_FILE` is set in that environment, git's index is the file
that `GIT_INDEX_FILE` names.

The **files of a working tree** are the files of the `directory-tree`
whose root is the root directory of that working tree, excluding the
file of the directory entry `.git` of that root directory and, when that
file is a `directory`, the files of the `directory-tree` rooted at that
`.git` directory.

#### Git configuration

@term git-configuration@r1
@cites {
    gitdoc/git-config,
    #{git-directory@r1, working-tree@r1},
}

The **git configuration** of a `working-tree` is the set of settings,
each with its values in order, defined by `git-config` for that working
tree in the environment in which the program started. The **git
configuration** of a git repository is the set of settings defined in
the same way for its `git-directory` with no working tree.

#### Commit

@term commit@r1
@cites {
    gitdoc/git, gitdoc/gitrepository-layout, gitdoc/gitglossary,
    gitdoc/gitdatamodel, conformance#input@r1, files#directory@r1,
    #git-directory@r1,
}

As an `input`, a git repository has as parts the git objects named by
object names within it, such as the git objects to which its refs point
and the parent commits and git tree objects named by its commits. A
valid git repository, such as a partial clone, can lack such a git
object.

The **object databases** of a git repository are the `objects` directory
of its `git-directory` and, recursively, each `directory` named by the
alternates of one of its object databases, as `gitrepository-layout`
defines object databases and alternates. For the git repository selected
by the environment in which the program started (through `GIT_DIR` or
the starting directory, as `git` defines it):

- when `GIT_OBJECT_DIRECTORY` is set in that environment, the directory
  it names replaces the `objects` directory; and
- each directory named by `GIT_ALTERNATE_OBJECT_DIRECTORIES` in that
  environment is also an object database.

A git repository **holds** a git object when one of its object databases
stores that git object (`gitrepository-layout`).

A **commit** of a git repository is a commit object (`gitglossary`) that
the git repository holds. Each commit has these parts as `gitdatamodel`
defines them:

- one **git tree object**; and
- its **parents**, in the order the commit object names them (the first
  of which is its **first parent**).

A commit named by the `shallow` file of the `git-directory` has no
parents, as `gitglossary` and `gitrepository-layout` define shallow
repositories and `shallow`. When a commit is not named by `shallow` and
its commit object names, as a parent, a held git object that is not a
commit object, the parents of that commit are not specified.

The content of a blob, the entries of a git tree object, and the git
tree object and (apart from the `shallow` rule) parents of a commit are
those held by the git object itself. A **replacement ref** is a ref
whose name starts with `refs/replace/`. Replacement refs have no effect
on blobs, git tree objects, or commits.

#### Shallow commit

@term shallow-commit@r1
@cites {
    gitdoc/gitrepository-layout, gitdoc/gitglossary,
    #{git-directory@r1, commit@r1},
}

A **shallow commit** of a git repository is a `commit` of that git
repository named by the `shallow` file of its `git-directory`, as
`gitglossary` and `gitrepository-layout` define shallow repositories and
`shallow`.

#### Repository read

@term repository-read@r1
@cites {
    gitdoc/gitglossary,
    conformance#{input@r1, report-missing-parts@r1},
    #{working-tree@r1, commit@r1},
}

A **repository read** is an operation in which a program reads, from a
git repository or from one of its `working-tree`s, one or more values
defined by `changes` (such as a `commit`, its parents, a ref per
`gitglossary`, or the files of a tree) to return or use them.

Whenever a result of a repository read needs a git object that the
object databases of the git repository do not hold (such as in a partial
or shallow clone), that git object is a part that the valid git
repository lacks (`input`, `report-missing-parts`).

#### Accessed repository

@term accessed-repository@r1
@cites {
    gitdoc/git-config,
    #{git-directory@r1, working-tree@r1, repository-read@r1},
}

An **accessed repository** is any git repository that a program
(directly or through any program it uses) reads during a
`repository-read`. A configuration value comes from an accessed
repository (is **configured by an accessed repository**) when it appears
in the `config` file of that repository's `git-directory`, in a
`config.worktree` file in the directory of one of its `working-tree`s,
or recursively in any file included by either under `git-config`.

### Returning commit parents

@req give-commit-parents@r1
@cites {
    conformance#conforming-program@r1,
    #{commit@r1, repository-read@r1},
}

When returning the parents of a `commit` of a git repository in a
`repository-read`, a conforming program must return the parents of that
commit in their order, with no missing or extra commits.

### Performing no remote transfers

@req perform-no-remote-transfers@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    #repository-read@r1,
}

During a `repository-read`, a conforming program (directly or through
any program it uses) must never perform a fetch, push, or other remote
network transfer (`safety-obligation`).

### Keeping working-tree files unchanged

@req keep-working-tree-files-unchanged@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    #{working-tree@r1, repository-read@r1},
}

During a `repository-read`, a conforming program (directly or through
any program it uses) must never create, modify, or delete any file of a
`working-tree` (`safety-obligation`).

### Keeping git refs unchanged

@req keep-refs-unchanged@r1
@cites {
    gitdoc/gitglossary,
    conformance#{conforming-program@r1, safety-obligation@r1},
    #{working-tree@r1, repository-read@r1},
}

During a `repository-read`, a conforming program (directly or through
any program it uses) must never create, update, or delete any git ref
(`gitglossary`) of the git repository or of any of its `working-tree`s
(`safety-obligation`).

### Following no working-tree links

@req follow-no-working-tree-links@r1
@cites {
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#file-kind@r1,
    #{
        working-tree@r1, working-tree-file@r1, uncommitted-work@r1,
        repository-read@r1,
    },
}

During a `repository-read`, a conforming program (directly or through
any program it uses) must never follow a symbolic link (`file-kind`)
that is a file of a `working-tree`, or resolve any file through that
symbolic link's reference, when reading or looking up the files of the
tree of that working tree (`working-tree-file`) or checking whether that
working tree has uncommitted work (`uncommitted-work`,
`safety-obligation`).

### Running no configured programs

@req run-no-configured-programs@r1
@cites {
    posix/2024, gitdoc/githooks, gitdoc/git-config,
    conformance#{conforming-program@r1, safety-obligation@r1},
    files#file-kind@r1,
    #{
        accessed-repository@r1, git-directory@r1, working-tree@r1,
        repository-read@r1,
    },
}

During a `repository-read`, a conforming program (directly or through
any program it uses) must never run any git hook (`githooks`), any
executable or loadable file inside the `git-directory` or a
`working-tree` of an accessed repository (`accessed-repository`) (or
reached through a symbolic link (`file-kind`) in either, other than an
installed file of the conforming program), or any program or command
named,
supplied, or triggered by a configuration value from an accessed
repository (such as a filter or `core.fsmonitor`) (`git-config`,
`posix/2024`, `safety-obligation`).

Sandboxed code that runs isolated from the host process (such as
WebAssembly) does not count as running a program under this requirement.

### Gaining no repository privileges

@req gain-no-repository-privileges@r1
@cites {
    posix/2024,
    conformance#{conforming-program@r1, safety-obligation@r1},
    #repository-read@r1,
}

During a `repository-read`, a conforming program must use only the
POSIX.1-2024 permissions and appropriate privileges that its process
holds without a change by the program, and must never gain or use
additional permissions or privileges by changing its user IDs, group
IDs, or privileges, or through another process acting for it
(`safety-obligation`).

### Test vectors

@schema parent-vector@r1
@cites {
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    #{
        commit@r1, shallow-commit@r1, repository-read@r1,
        give-commit-parents@r1,
    },
}

`parent-vector` is a `group-schema` for group `parents` in
[changes.test-vectors.jsonl](changes.test-vectors.jsonl) and tests
`give-commit-parents`. Each line is a `vector-line` whose meaning
follows `vector-meaning`, with no `needs`. Each vector stands for a
`repository-read` of a git repository holding the subject `commit` and
every commit named in `input.named` (each identified by a short commit
name such as `"a"`), and no other commit.

| field | type | meaning |
|---|---|---|
| `input.named` | array of strings | short commit names of the parents listed by the commit object, in order |
| `input.shallow` | boolean | `true` when the subject commit is a `shallow-commit`, `false` otherwise |
| `values.parents` | array of strings | expected ordered parents of the subject commit, as short commit names (`[]` when none) |

@example Sample lines testing
[give-commit-parents](sinter:#give-commit-parents@r1) for ordered
parents of a [commit](sinter:#commit@r1) and for a
[shallow commit](sinter:#shallow-commit@r1):

```json
{"form":"#parent-vector@r1","group":"parents","input":{"named":["a","b"],"shallow":false},"note":"the first parent comes first","values":{"parents":["a","b"]}}
{"form":"#parent-vector@r1","group":"parents","input":{"named":["a"],"shallow":true},"note":"the file `shallow` names the commit","values":{"parents":[]}}
```

## Refs and branches

@spec refs@r1

Git refs point to commits and other git objects directly or through
symbolic refs, and each working tree records its current branch, or a
detached commit, in `HEAD`. A configured branch name identifies the
repository's default branch.

### Parameters

@schema default-branch-name@r1
@cites {
    ontology#{default-branch@r1, parameter@r1},
    text#text@r1,
    #branch-name@r1,
}

The `parameter` `default-branch-name` names the `default-branch` of a
git repository. A binding of `default-branch-name` is a `text`. A
binding meets the schema `default-branch-name` when, and only when, the
binding is a `branch-name`. Otherwise, the binding is invalid.

### Definitions

#### Ref name

@term ref-name@r1
@cites {
    gitdoc/git-check-ref-format,
    gitdoc/gitglossary,
    text#text@r1,
}

A **ref name** is a `text` that meets both of these conditions:

- The text meets the rules of `git-check-ref-format` for ref names,
  except for the rule that a ref name contains `/`.
- The text starts with `refs/` or is a root name.

A **root name** is a name of a ref in the root of the ref hierarchy that
meets the `gitglossary` rules for such names (such as `HEAD` or
`ORIG_HEAD`), or is one of the irregular root refs that `gitglossary`
lists.

#### Ref commit

@term ref-commit@r1
@cites {
    gitdoc/gitrepository-layout,
    gitdoc/gitglossary,
    gitdoc/git-worktree,
    #{git-directory@r1, working-tree@r1, commit@r1, ref-name@r1},
}

A ref of a git repository, or of a `working-tree` of that git
repository, has a `ref-name`. Per `gitglossary`, a ref either points to
a git object or is a symbolic ref.

The **own refs** of a working tree are the refs that `git-worktree` (in
its section on refs) designates as not shared between working trees. A
working tree holds its own refs from the directory of that working tree
and every other ref from the `git-directory` (`gitrepository-layout`).
A git repository holds every ref from the `git-directory`.

A ref **exists** when the git repository, or the working tree, holds a
ref with that ref name, regardless of what that ref points to or names.

The **commit of a ref** is the git object to which that ref resolves
(following any chain of symbolic refs within the same git repository or
working tree) when that git object is a `commit`. A symbolic ref that
names a ref that does not exist, or whose chain of symbolic refs repeats
a ref, resolves to no git object. A ref that does not exist, resolves to
no git object, or resolves to a git object that is not a commit object
has no commit. The commit of a pseudoref (`gitglossary`) is not
specified.

#### Head commit

@term head-commit@r1
@cites {gitdoc/gitglossary, #{working-tree@r1, ref-commit@r1}}

The **HEAD** of a `working-tree` is the ref `HEAD` of that working tree,
stored in the directory of that working tree (`gitglossary`). A working
tree's HEAD names another ref, or, when detached, points directly to a
git object.

The **head commit** of a working tree is the commit (`ref-commit`) of
its HEAD. A working tree whose HEAD has no commit has no head commit.

#### Branch name

@term branch-name@r1
@cites {
    gitdoc/git-check-ref-format,
    text#{character@r1, text@r1},
}

A **branch name** is a `text` `b` that meets all three of these
conditions:

1. The text `refs/heads/` followed by `b` meets the rules of
   `git-check-ref-format` for ref names.
2. `b` is not `HEAD`, and `b` does not start with the `character` `-`.
3. `b` does not start with `refs/`.

@example Under
[git-check-ref-format](sinter:gitdoc/git-check-ref-format) and
[text](sinter:text#text@r1), `main`, `release/2.0`, `@`, `refs`,
`HEADx`, `x-`, and `a/-b` are branch names. `HEAD`, `-x`, `refs/x`,
`refs/heads/main`, `a..b`, `.hidden`, `topic.lock`, and `a b` are not
branch names.

#### Default-branch commit

@term default-branch-commit@r1
@cites {
    gitdoc/gitglossary,
    gitdoc/git-config,
    gitdoc/git-fetch,
    ontology#{default-branch@r1, parameter@r1},
    #{
        git-configuration@r1, ref-commit@r1, branch-name@r1,
        default-branch-name@r1,
    },
}

Under a valid binding `b` (a `branch-name`) of the `parameter`
`default-branch-name`, the `default-branch` of a git repository is the
branch whose ref name is `refs/heads/` followed by `b`. Under that
binding, the three candidate refs of the default branch stand in this
order:

1. **The upstream of `b`:** the upstream branch ref name that
   `gitglossary`, `git-config` (entries `branch.<name>.remote` and
   `branch.<name>.merge`), and `git-fetch` define from those two
   settings, with `b` for `<name>`, in the `git-configuration` of the
   git repository. When `branch.<name>.remote` is not `.`, the values
   of `remote.<name>.fetch` for that remote act as fetch refspecs used
   as a mapping (`git-fetch`). When the git configuration specifies no
   such ref name, `b` has no upstream. The upstream of `b` and the
   commit of the default branch are not specified when any of these
   conditions holds:
   - `branch.<name>.merge`, with `b` for `<name>`, has more than one
     value.
   - A value of `remote.<name>.fetch` for that remote is not a fetch
     refspec.
   - Two values of `remote.<name>.fetch` for that remote map the ref
     name of `branch.<name>.merge` to different ref names.
2. The ref whose name is `refs/heads/` followed by `b`.
3. The ref whose name is `refs/remotes/origin/` followed by `b`.

Under that binding, the **commit of the default branch** is the commit
(`ref-commit`) of the first of these three refs that exists in the git
repository. When none of them exists, or when the first of them that
exists has no commit, the default branch has no commit.

@example Under the binding `main` of
[default-branch-name](sinter:#default-branch-name@r1), suppose the
[git configuration](sinter:#git-configuration@r1) sets
`branch.main.remote` to `origin`, `branch.main.merge` to
`refs/heads/main`, and `remote.origin.fetch` to
`+refs/heads/*:refs/remotes/origin/*`. Under
[git-fetch](sinter:gitdoc/git-fetch), that fetch refspec maps
`refs/heads/main` to the upstream `refs/remotes/origin/main`. If
`refs/remotes/origin/main` exists and resolves to a commit under
[ref-commit](sinter:#ref-commit@r1), that commit is the commit of the
default branch; if `refs/remotes/origin/main` exists but has no commit
(for example, as a dangling symbolic ref), the default branch has no
commit even if `refs/heads/main` exists.

### Validating branch names

@req validate-branch-names@r1
@cites {
    conformance#conforming-program@r1,
    text#text@r1,
    #branch-name@r1,
}

When validating a `text` as a branch name, a conforming program must
return `"valid"` when the text is a `branch-name`, and must return
`"invalid"` otherwise.

### Returning ref commits

@req give-ref-commits@r1
@cites {
    conformance#conforming-program@r1,
    #{commit@r1, ref-commit@r1, repository-read@r1},
}

When resolving a ref of a git repository in a `repository-read`, a
conforming program must return the `commit` (`ref-commit`) of that ref
when that ref has a commit, and must return no commit when that ref has
no commit.

### Returning head commits

@req give-head-commits@r1
@cites {
    conformance#conforming-program@r1,
    #{working-tree@r1, commit@r1, head-commit@r1, repository-read@r1},
}

When resolving the `HEAD` of a `working-tree` in a `repository-read`, a
conforming program must return the `head-commit` of that working tree
when that working tree has a head commit, and must return no commit when
that working tree has no head commit.

### Returning default-branch commits

@req give-default-branch-commits@r1
@cites {
    conformance#conforming-program@r1,
    ontology#{default-branch@r1, parameter@r1},
    #{
        commit@r1, default-branch-name@r1, default-branch-commit@r1,
        repository-read@r1,
    },
}

When resolving the commit of the `default-branch` of a git repository
under a valid binding of the `parameter` `default-branch-name` in a
`repository-read`, a conforming program must return the `commit`
(`default-branch-commit`) of the default branch when the default branch
has a commit, and must return no commit when the default branch has no
commit.

### Test vectors

Test vectors for `refs` live in
[changes.test-vectors.jsonl](changes.test-vectors.jsonl). No group uses
`needs`.

#### Branch name vectors

@schema branch-name-vector@r1
@cites {
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    text#text@r1,
    #{validate-branch-names@r1, branch-name@r1},
}

`branch-name-vector` is a `group-schema` for group `branch-names` and
tests `validate-branch-names`. Each line is a `vector-line` whose
meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input` | string | `text` to validate as a branch name |
| `result` | string | `"valid"` when `input` is a `branch-name`, `"invalid"` otherwise |

@example Sample lines testing
[validate-branch-names](sinter:#validate-branch-names@r1) on invalid and
valid [branch-name](sinter:#branch-name@r1) inputs:

```json
{"form":"#branch-name-vector@r1","group":"branch-names","input":"HEAD","note":"a branch name is not `HEAD`","result":"invalid"}
{"form":"#branch-name-vector@r1","group":"branch-names","input":"refs","note":"the text does not start with `refs/`","result":"valid"}
```

#### Ref commit vectors

@schema ref-commit-vector@r1
@cites {
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    #{
        give-ref-commits@r1, commit@r1, ref-name@r1, ref-commit@r1,
        repository-read@r1,
    },
}

`ref-commit-vector` is a `group-schema` for group `ref-commits` and
tests `give-ref-commits`. Each line is a `vector-line` whose meaning
follows `vector-meaning`. Each vector represents a `repository-read` of
a git repository holding every `commit` (by short commit name) and every
non-commit git object (by short object name) named in `input`, and no
other git object.

| field | type | meaning |
|---|---|---|
| `input.ref` | string | `ref-name` to resolve |
| `input.refs` | object | map from each existing `ref-name` in the repository to a single-member target object: `{"commit": "<name>"}` (a `commit`, by short commit name), `{"ref": "<ref-name>"}` (a symbolic ref), or `{"other": "<name>"}` (a non-commit git object, by short object name); no other ref exists |
| `values.commit` | string (optional) | short commit name of the resolved `commit` (`ref-commit`); absent (`values` is `{}`) when `input.ref` has no commit |

@example Sample lines testing
[give-ref-commits](sinter:#give-ref-commits@r1) on symbolic and dangling
refs under [ref-commit](sinter:#ref-commit@r1):

```json
{"form":"#ref-commit-vector@r1","group":"ref-commits","input":{"ref":"refs/heads/alias","refs":{"refs/heads/alias":{"ref":"refs/heads/main"},"refs/heads/alias2":{"ref":"refs/heads/alias"},"refs/heads/dangling":{"ref":"refs/heads/gone"},"refs/heads/main":{"commit":"c"},"refs/tags/v1":{"other":"t"}}},"note":"a symbolic ref","values":{"commit":"c"}}
{"form":"#ref-commit-vector@r1","group":"ref-commits","input":{"ref":"refs/heads/dangling","refs":{"refs/heads/alias":{"ref":"refs/heads/main"},"refs/heads/alias2":{"ref":"refs/heads/alias"},"refs/heads/dangling":{"ref":"refs/heads/gone"},"refs/heads/main":{"commit":"c"},"refs/tags/v1":{"other":"t"}}},"note":"a symbolic ref that names a ref that does not exist","values":{}}
```

#### Head commit vectors

@schema head-commit-vector@r1
@cites {
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    #{
        give-head-commits@r1, working-tree@r1, commit@r1, ref-name@r1,
        head-commit@r1, repository-read@r1,
    },
}

`head-commit-vector` is a `group-schema` for group `head-commits` and
tests `give-head-commits`. Each line is a `vector-line` whose meaning
follows `vector-meaning`. Each vector represents a `repository-read` of
a `working-tree` in a git repository holding every `commit` named by
short commit name in `input`, and no other commit.

| field | type | meaning |
|---|---|---|
| `input.head` | object | working tree's HEAD, with one member: `{"ref": "<ref-name>"}` (symbolic HEAD) or `{"commit": "<name>"}` (detached HEAD pointing to a `commit` by short commit name) |
| `input.refs` | object | map from each existing `ref-name` in the repository to the short commit name of the `commit` to which that ref points (`{}` when none) |
| `values.commit` | string (optional) | short commit name of the `head-commit`; absent (`values` is `{}`) when the working tree has no head commit |

@example Sample lines testing
[give-head-commits](sinter:#give-head-commits@r1) under
[head-commit](sinter:#head-commit@r1) for an unborn branch and a
non-branch HEAD target:

```json
{"form":"#head-commit-vector@r1","group":"head-commits","input":{"head":{"ref":"refs/heads/main"},"refs":{}},"note":"a new repository: the branch that HEAD names does not exist","values":{}}
{"form":"#head-commit-vector@r1","group":"head-commits","input":{"head":{"ref":"refs/remotes/origin/main"},"refs":{"refs/remotes/origin/main":"e"}},"note":"HEAD can name a ref that is not a branch","values":{"commit":"e"}}
```

#### Default-branch commit vectors

@schema default-branch-commit-vector@r1
@cites {
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    #{
        give-default-branch-commits@r1, default-branch-name@r1,
        branch-name@r1, default-branch-commit@r1, commit@r1,
        repository-read@r1,
    },
}

`default-branch-commit-vector` is a `group-schema` for group
`default-branch-commits` and tests `give-default-branch-commits`. Each
line is a `vector-line` whose meaning follows `vector-meaning`. Each
vector represents a `repository-read` of a git repository holding every
`commit` named by short commit name in `input`, and no other commit.

| field | type | meaning |
|---|---|---|
| `input.binding` | string | valid binding `b` of `default-branch-name` (a `branch-name`) |
| `input.upstream` | string or `{}` (optional) | present when, and only when, the upstream ref of `b` exists: short commit name of its `commit`, or `{}` when that ref has no commit |
| `input.local` | string or `{}` (optional) | present when, and only when, `refs/heads/` followed by `b` exists: short commit name of its `commit`, or `{}` when that ref has no commit |
| `input.remote` | string or `{}` (optional) | present when, and only when, `refs/remotes/origin/` followed by `b` exists: short commit name of its `commit`, or `{}` when that ref has no commit |
| `values.commit` | string (optional) | short commit name of the `default-branch-commit`; absent (`values` is `{}`) when the default branch has no commit |

@example Sample lines testing
[give-default-branch-commits](sinter:#give-default-branch-commits@r1)
under [default-branch-commit](sinter:#default-branch-commit@r1),
including an existing upstream with no commit:

```json
{"form":"#default-branch-commit-vector@r1","group":"default-branch-commits","input":{"binding":"main","local":"l","remote":"r","upstream":"u"},"note":"the upstream comes first","values":{"commit":"u"}}
{"form":"#default-branch-commit-vector@r1","group":"default-branch-commits","input":{"binding":"main","local":"l","upstream":{}},"note":"the upstream exists and has no commit, so the local branch does not count","values":{}}
```

#### Upstream vectors

@schema upstream-vector@r1
@cites {
    gitdoc/git-config,
    gitdoc/git-fetch,
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    text#text@r1,
    #{
        give-default-branch-commits@r1, default-branch-name@r1,
        branch-name@r1, git-configuration@r1, commit@r1, ref-name@r1,
        default-branch-commit@r1, repository-read@r1,
    },
}

`upstream-vector` is a `group-schema` for group `upstreams` and tests
`give-default-branch-commits`. Each line is a `vector-line` whose
meaning follows `vector-meaning`. Each vector represents a
`repository-read` of a git repository holding every `commit` named by
short commit name in `input`, and no other commit.

| field | type | meaning |
|---|---|---|
| `input.binding` | string | valid binding `b` of `default-branch-name` (a `branch-name`) |
| `input.settings` | object | `git-configuration` settings of the repository: each key is a setting name whose section and variable names (`git-config`) contain no uppercase ASCII letter `A` to `Z` (no two keys name the same setting), mapped to an array of its `text` values in order; every `remote.<name>.fetch` value is a fetch refspec (`git-fetch`), `branch.<name>.merge` for `b` has at most one value, and no two `remote.<name>.fetch` values for that remote map that merge ref name to different ref names |
| `input.refs` | object | map from each existing `ref-name` in the repository to the short commit name of the `commit` to which that ref points (`{}` when none) |
| `values.commit` | string (optional) | short commit name of the `default-branch-commit`; absent (`values` is `{}`) when the default branch has no commit |

@example Sample lines testing
[give-default-branch-commits](sinter:#give-default-branch-commits@r1)
with upstream derivation under
[default-branch-commit](sinter:#default-branch-commit@r1):

```json
{"form":"#upstream-vector@r1","group":"upstreams","input":{"binding":"main","refs":{"refs/heads/main":"l"},"settings":{"branch.main.merge":["refs/heads/main"],"branch.main.remote":["up"],"remote.up.fetch":["refs/heads/*:refs/remotes/up/*"],"remote.up.url":["/nowhere"]}},"note":"an upstream that does not exist is not the first ref that exists","values":{"commit":"l"}}
{"form":"#upstream-vector@r1","group":"upstreams","input":{"binding":"main","refs":{"refs/heads/main":"l","refs/remotes/up/main":"u"},"settings":{"branch.main.merge":["refs/heads/main"],"branch.main.remote":["up"],"remote.up.fetch":["refs/heads/*:refs/remotes/up/*"],"remote.up.url":["/nowhere"]}},"note":"an existing upstream comes before the local branch","values":{"commit":"u"}}
```

## Trees

@spec trees@r1

A commit and a working tree each have a tree of files with valid paths
and byte contents. The tree of a commit comes from the entries of its
git tree object. The tree of a working tree comes from the regular files
under its root directory, git's index, and git's ignore patterns. A
working tree also has uncommitted work when its index or its files
differ from its head commit, or when it holds untracked files that are
not ignored.

### Definitions

#### Commit file

@term commit-file@r1
@cites {
    gitdoc/gitglossary,
    gitdoc/gitdatamodel,
    ontology#tree@r1,
    files#path@r1,
    text#{byte-sequence@r1, utf-8-encoding@r1},
    #commit@r1,
}

A git tree object lists entries, as `gitglossary` and `gitdatamodel`
define git tree objects. Each entry has a **name** (a `byte-sequence`),
a **mode**, and a git object. Each entry belongs to one of four kinds
according to the file type that `gitdatamodel` assigns to its mode:

- a **tree entry**, for the type directory (mode `40000`, written
  `040000` in `gitdatamodel`): names a git tree object;
- a **regular-file entry**, for the types regular file and executable
  file (modes `100644` and `100755`), and for mode `100664`: names a
  blob;
- a **symbolic-link entry**, for the type symbolic link (mode `120000`);
- a **submodule entry**, for the type gitlink (mode `160000`).

The **entries** of a git tree object `T`, each with its **byte path** (a
`byte-sequence`), are:

- each entry that `T` lists, with its name as its byte path; and
- for each tree entry `D` among them, each entry of the git tree object
  that `D` names, with the byte path of `D`, then the byte `0x2F`, then
  its byte path in that git tree object.

The files of the `tree` of a `commit`, and their contents, are the same
whether or not the git repository holds the git objects from which they
come. The **files of the tree of the commit** are exactly these: for
each regular-file entry `E` of the git tree object of the commit whose
byte path is the `utf-8-encoding` of a valid `path` `p`, the file whose
valid path is `p` and whose content is the content of the blob that `E`
names. When two entries of the git tree object of a commit share one
byte path, the files of the tree of that commit are not specified.

#### Ignored path

@term ignored-path@r1
@cites {
    gitdoc/git-config,
    gitdoc/gitignore,
    posix/2024,
    files#{file-kind@r1, path@r1},
    text#{character@r1, line@r1, utf-8-text@r1, valid-utf-8@r1},
    #{git-configuration@r1, git-directory@r1, working-tree@r1},
}

The **excludes file** of a `working-tree` is the file that
`core.excludesFile` names in the `git-configuration` of that working
tree, or, when that setting has no value there, the default file that
`git-config` defines for `core.excludesFile` in the environment in which
the program started.

A valid `path` is **ignored** in a `working-tree` when the patterns from
the sources that `gitignore` defines for paths of a working tree—other
than the command line—ignore that valid path under the rules of
`gitignore`, as for a file that git's index does not hold. Among those
sources, the file `info/exclude` of the `git-directory` and the excludes
file are the files that their POSIX.1-2024 pathnames name with symbolic
links (`file-kind`) on those pathnames followed.

For a source that is a regular file (`file-kind`), when its content is
`valid-utf-8` and its `utf-8-text` does not end with a carriage return
(U+000D) and holds no U+0000 (`character`), the patterns of that source
come from the `line`s of that text under the rules of `gitignore`. When
the content of a regular-file source does not meet those conditions, the
patterns of that source are not specified. When whether a valid path is
ignored in the working tree depends under `gitignore` on the patterns of
a regular-file source whose patterns are not specified, whether that
valid path is ignored in the working tree is not specified.

When `core.ignoreCase` in the `git-configuration` of the working tree is
true (under the boolean rules of `git-config`), a pattern also matches
every valid path that differs from a valid path matched by the pattern
only in the case of ASCII letters `A` through `Z`.

#### Working-tree file

@term working-tree-file@r1
@cites {
    ontology#tree@r1,
    files#{
        directory@r1, directory-tree@r1, file-kind@r1, path@r1,
        path-resolution@r1,
    },
    text#{text@r1, utf-8-encoding@r1},
    #{ignored-path@r1, working-tree@r1},
}

For a `working-tree`, the **files of the tree of the working tree**
(`ontology#tree`) are exactly these: for each valid `path` `p` that
meets all three of these conditions and whose last path segment names a
regular file `F` (`file-kind`) in the `directory-tree` rooted at the
root directory of that working tree (`path-resolution`), the file whose
valid path is `p` and whose content is the content of `F`:

1. The first path segment of `p` is neither `.git` nor `.jj`.
2. No `directory` of the path of `p` (`path-resolution`), other than the
   root, holds a directory entry whose entry name is the
   `utf-8-encoding` of the `text` `.git`.
3. Git's index of the working tree holds an entry for the
   `utf-8-encoding` of `p`, or `p` is not ignored in the working tree
   (`ignored-path`).

@example Suppose the root [directory](sinter:files#directory@r1) of a
[working tree](sinter:#working-tree@r1) holds `.git`, `.gitignore` with
the pattern `build/`, a modified tracked
[regular file](sinter:files#file-kind@r1) `a.md`, a
[symbolic link](sinter:files#file-kind@r1) `link` to `docs`, directory
`docs` holding `b.md`, directory `build` holding `out.md`, and submodule
directory `lib` holding `.git` and `c.md`. Git's index holds
`.gitignore`, `a.md`, `docs/b.md`, and `lib`. The files of the
[tree](sinter:ontology#tree@r1) of the working tree have the
[valid paths](sinter:files#path@r1) `.gitignore`, `a.md` (with its
current content on disk rather than the content that git's index
records), and `docs/b.md`. The `.git` entry at the root and every file
under `lib` (which holds a `.git` entry) are excluded, `link` is a
symbolic link rather than a regular file, and `build/out.md` is
[ignored](sinter:#ignored-path@r1) and not in git's index.

#### Uncommitted work

@term uncommitted-work@r1
@cites {
    gitdoc/git-config,
    gitdoc/git-status,
    gitdoc/git-update-index,
    gitdoc/gitattributes,
    gitdoc/gitdatamodel,
    gitdoc/gitignore,
    posix/2024,
    files#{directory@r1, file-kind@r1},
    text#{byte-sequence@r1, valid-utf-8@r1},
    #{
        accessed-repository@r1, commit@r1, commit-file@r1,
        git-configuration@r1, head-commit@r1, ignored-path@r1,
        working-tree@r1,
    },
}

For a `working-tree`, let the **head entries** be the entries
(`commit-file`) of the git tree object of its `head-commit`, other than
tree entries, each keyed by its byte path (`byte-sequence`), or the
empty set when the working tree has no `head-commit` (unborn `HEAD`).
Regular-file modes `100644` and `100664` count as one non-executable
regular-file mode, distinct from executable regular-file mode `100755`,
symbolic-link mode `120000`, and submodule mode `160000`.

This term takes an optional set of **excluded untracked directory
prefixes** (each a non-empty `byte-sequence` without leading or trailing
byte `0x2F`, empty when omitted). The result does not depend on git
settings that hide or filter changes in `git-status` (such as
`status.showUntrackedFiles`, `diff.ignoreSubmodules`, or
`submodule.<name>.ignore`), other than `core.fileMode`, which condition
2 applies.

The working tree has **uncommitted work** (under `git-status`) relative
to those excluded untracked directory prefixes when any of these three
conditions holds for any byte path (whether or not that byte path is
valid UTF-8):

1. **Index differs from `HEAD`:** git's index holds an unmerged entry
   (any stage other than stage 0), or the set of stage-0 entries in
   git's index differs from the head entries in any byte path, entry
   kind, normalized file mode, blob byte content, symbolic-link target
   bytes, or submodule commit.
2. **Working tree differs from index:** for any stage-0 entry in git's
   index at byte path `p` that git's index does not mark `skip-worktree`
   or `assume-unchanged` (`git-update-index`):
   - for a regular-file entry (`100644`, `100664`, or `100755`), the
     entry at `p` in the files of the working tree (`working-tree`) is
     absent, is not a regular file (`file-kind`), differs in whether the
     owner execute permission bit (`S_IXUSR`, `posix/2024`) of the
     regular file is set (`100755`) or clear (`100644` or `100664`)
     while `core.fileMode` in the working tree's `git-configuration` is
     true (`git-config`), or has a check-in converted blob (the blob
     that git would store for that regular file under `gitattributes`
     check-in conversions: end-of-line conversion, `ident`,
     `working-tree-encoding`, and clean filters not configured by an
     accessed repository) differing from the index entry's blob. When
     computing that converted blob requires running a clean filter
     configured by an accessed repository (`accessed-repository`),
     the regular file's byte content counts as matching its index blob
     in this condition (absence, entry kind, owner execute permission
     bit, and condition 1 still apply);
   - for a symbolic-link entry (`120000`), the entry at `p` in the files
     of the working tree is absent, is not a symbolic link
     (`file-kind`), or has target reference bytes (read without
     following the link) differing from the index entry's target bytes;
   - for a submodule entry (`160000`), the entry at `p` in the files of
     the working tree is absent or is not a `directory` (`file-kind`),
     or is a `directory` holding a `.git` entry whose `HEAD` commit
     differs from the index entry's submodule commit or whose own
     working tree has `uncommitted-work` under this definition (with
     empty excluded untracked directory prefixes). A submodule entry
     whose path in the working tree is an empty directory, or a
     directory that holds no `.git` entry, does not differ (the
     submodule is not checked out).
3. **Untracked non-ignored entry:** among the files of the working tree
   (`working-tree`), an entry at byte path `p` is not in git's index,
   is a regular file (`file-kind`), a symbolic link (`file-kind`), or a
   `directory` holding a `.git` entry, is not ignored in the working
   tree, and matches no excluded untracked directory prefix (that is,
   for every prefix `q` in the excluded set, `p` does not equal `q` and
   does not start with `q` followed by byte `0x2F`). An entry under a
   `directory`, other than the root directory, that holds a directory
   entry `.git` or stands at a stage-0 submodule (`160000`) path of
   git's index is not an entry of its own: condition 2 covers a
   tracked submodule at that directory, and an untracked directory that
   holds `.git` counts once as one untracked entry. An entry at byte
   path `p` is ignored when, under the rules of `gitignore` and
   `ignored-path`, the patterns that `ignored-path` names ignore `p`
   (matched as a directory when the entry is a directory) or an ancestor
   directory of `p`. Empty untracked directories, untracked entries of
   other kinds (such as FIFO special files or sockets), and ignored
   untracked entries (including entries under ignored directories) do
   not count as uncommitted work.

@example Suppose a [working tree](sinter:#working-tree@r1) has a
committed regular file `scripts/run.sh` with mode `100644` and an
ignored untracked file `build/out.log`:

- Setting the owner execute permission bit of `scripts/run.sh` while
  `core.fileMode` is true makes the working tree have uncommitted work
  even though the file's bytes stay unchanged.
- Creating an untracked [symbolic link](sinter:files#file-kind@r1) at
  `tools/link` or an untracked regular file with a non-UTF-8 byte path
  makes the working tree have uncommitted work even though neither entry
  belongs to [working-tree-file](sinter:#working-tree-file@r1).
- Keeping only the ignored file `build/out.log` with no index or
  tracked-entry differences leaves the working tree with no uncommitted
  work.

### Returning commit-tree files

@req give-commit-files@r1
@cites {
    conformance#conforming-program@r1,
    ontology#tree@r1,
    files#path@r1,
    #{commit@r1, commit-file@r1, repository-read@r1},
}

When a conforming program returns the valid `path`s or files of the
`tree` of a `commit` (`commit-file`) in a `repository-read`, the program
must return exactly the valid paths of the files of that tree, and for
each file whose content the program returns, the program must return
that file's exact content.

When a conforming program looks up a valid `path` `p` in the `tree` of a
`commit` (`commit-file`) in a `repository-read`, the program must return
the file at `p` with its exact content when that tree holds a file at
`p`, and must return that the tree holds no file at `p` when that tree
holds no file at `p`.

### Returning working-tree files

@req give-working-tree-files@r1
@cites {
    conformance#conforming-program@r1,
    ontology#tree@r1,
    files#path@r1,
    #{working-tree@r1, working-tree-file@r1, repository-read@r1},
}

When a conforming program returns the valid `path`s or files of the
`tree` of a `working-tree` (`working-tree-file`) in a `repository-read`,
the program must return exactly the valid paths of the files of that
tree, and for each file whose content the program returns, the program
must return that file's exact content.

When a conforming program looks up a valid `path` `p` in the `tree` of a
`working-tree` (`working-tree-file`) in a `repository-read`, the program
must return the file at `p` with its exact content when that tree holds
a file at `p`, and must return that the tree holds no file at `p` when
that tree holds no file at `p`.

### Returning uncommitted work

@req give-uncommitted-work@r1
@cites {
    conformance#conforming-program@r1,
    text#byte-sequence@r1,
    #{working-tree@r1, uncommitted-work@r1, repository-read@r1},
}

When a conforming program checks whether a `working-tree` has
`uncommitted-work` relative to an optional set of excluded untracked
directory prefixes (`byte-sequence`, empty when omitted) in a
`repository-read`, the program must return that the working tree has
uncommitted work when `uncommitted-work` holds for that working tree
under those excluded prefixes, and must return that the working tree
has no uncommitted work when `uncommitted-work` does not hold for that
working tree under those excluded prefixes.

### Test vectors

Test vectors for `trees` live in
[changes.test-vectors.jsonl](changes.test-vectors.jsonl). Only groups
`working-tree-files` and `uncommitted-work` use `needs`.

#### Commit-tree file vectors

@schema commit-file-vector@r1
@cites {
    gitdoc/gitdatamodel,
    conformance#{conforming-program@r1, input@r1},
    data-forms#{
        group-schema@r1, hex-text@r1, json-value@r1, vector-line@r1,
        vector-meaning@r1,
    },
    ontology#tree@r1,
    files#path@r1,
    text#{
        byte-sequence@r1, code-point-order@r1, text@r1,
        utf-8-encoding@r1,
    },
    #{
        commit@r1, commit-file@r1, give-commit-files@r1,
        repository-read@r1,
    },
}

`commit-file-vector` is a `group-schema` for group `commit-files` and
tests `give-commit-files`. Each line is a `vector-line` whose meaning
follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.entries[]` | array of objects | entries listed by the commit's git tree object, in listed order, with no two entries sharing a byte path |
| `input.entries[].name` | string or `{"hex": hex-text}` | entry name `byte-sequence`: a JSON string when it is the `utf-8-encoding` of a `text`, and `{"hex": hex-text}` otherwise |
| `input.entries[].mode` | string | entry mode: `"40000"` (written `040000` in `gitdatamodel`) for a tree entry; `"100644"`, `"100664"`, or `"100755"` for a regular-file entry; `"120000"` for a symbolic-link entry; `"160000"` for a submodule entry |
| `input.entries[].entries` | array of objects (tree entries only) | nested entries of the named git tree object in the same form; present on every `"40000"` entry and absent on all other entries |
| `values.paths` | array of strings | valid `path`s of the files of the commit's `tree` (`commit-file`), each once, in `code-point-order` |

Each JSON object (`json-value`) holds only its defined members. The git
repository holds the input `commit` and no other commit, and lacks no
git object that the vector needs (`input`). Each vector represents a
`repository-read`. Each regular-file entry and symbolic-link entry names
a blob, and each submodule entry names a commit of another git
repository; vectors omit those blob contents and commits.

Under `give-commit-files`, a conforming program returning the commit
tree's valid paths or files returns exactly the paths in `values.paths`
(each with the content of its entry's blob when returning contents), and
a conforming program looking up a valid path `p` returns the file at `p`
with its blob content when `p` is in `values.paths` and returns that the
tree holds no file at `p` otherwise.

@example Sample lines testing
[give-commit-files](sinter:#give-commit-files@r1) and
[commit-file](sinter:#commit-file@r1) on mode `100664` and a non-UTF-8
entry name:

```json
{"form":"#commit-file-vector@r1","group":"commit-files","input":{"entries":[{"mode":"100664","name":"old.md"}]},"note":"an old mode of a regular file","values":{"paths":["old.md"]}}
{"form":"#commit-file-vector@r1","group":"commit-files","input":{"entries":[{"mode":"100644","name":{"hex":"636166e92e6d64"}},{"mode":"100644","name":"ok.md"}]},"note":"a name that is not valid UTF-8","values":{"paths":["ok.md"]}}
```

#### Working-tree file vectors

@schema working-tree-file-vector@r1
@cites {
    conformance#conforming-program@r1,
    data-forms#{
        group-schema@r1, json-value@r1, vector-line@r1,
        vector-meaning@r1,
    },
    ontology#tree@r1,
    files#{
        directory@r1, directory-tree@r1, directory-tree-object@r1,
        file-kind@r1, path@r1,
    },
    text#{
        byte-sequence@r1, code-point-order@r1, utf-8-encoding@r1,
        valid-utf-8@r1,
    },
    #{
        commit@r1, git-directory@r1, give-working-tree-files@r1,
        ignored-path@r1, repository-read@r1, working-tree@r1,
        working-tree-file@r1,
    },
}

`working-tree-file-vector` is a `group-schema` for group
`working-tree-files` and tests `give-working-tree-files`. Each line is a
`vector-line` whose meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.directory-tree` | `directory-tree-object` | `directory-tree` rooted at the working tree's root directory; every `.git` `directory` holds `entries: []` and every `.git` regular file holds `content: ""` (the vector check supplies git-repository internals) |
| `input.tracked` | array of strings | valid `path`s `p` for which git's index holds an entry for the `utf-8-encoding` of `p`, each once, in `code-point-order` |
| `input.ignored` | array of strings | valid `path`s of regular files (`file-kind`) in `input.directory-tree` that are ignored in the working tree (`ignored-path`), each once, in `code-point-order`; can overlap `input.tracked` |
| `values.paths` | array of strings | valid `path`s of the files of the working tree's `tree` (`working-tree-file`), each once, in `code-point-order` |
| `needs` | array of strings (optional) | need names from the needs table of this group |

Each JSON object (`json-value`) holds only its defined members. The git
repository holds no `commit`. Each vector represents a `repository-read`
of the `working-tree` while a file system stores the directory tree of
`input.directory-tree` (`directory-tree-object`) for the program's
process, except that the vector check supplies the omitted files and
contents of `.git` entries as needed by the git repository and
establishes the index and ignore state stated by `input.tracked` and
`input.ignored`. When the root directory of `input.directory-tree` holds
no `.git` entry, the `git-directory` sits outside that directory tree.

Under `give-working-tree-files`, a conforming program returning the
working tree's valid paths or files returns exactly the paths in
`values.paths` (each with the content of its regular file when returning
contents), and a conforming program looking up a valid path `p` returns
the file at `p` with its regular file's content when `p` is in
`values.paths` and returns that the tree holds no file at `p` otherwise.

Only these two need names are valid in `needs` for group
`working-tree-files`:

| need | environment condition | when a vector carries this need |
|---|---|---|
| `names-kept` | The file system keeps every entry name of `input.directory-tree` byte for byte without modification (such as Unicode normalization). | An entry name in `input.directory-tree` is `valid-utf-8` and holds a byte (`byte-sequence`) `>= 0x80`. |
| `non-utf-8-names` | The file system keeps every non-UTF-8 entry name of `input.directory-tree` byte for byte. | An entry name in `input.directory-tree` is not `valid-utf-8`. |

@example Sample lines testing
[give-working-tree-files](sinter:#give-working-tree-files@r1),
[working-tree-file](sinter:#working-tree-file@r1), and
[directory-tree-object](sinter:files#directory-tree-object@r1) on a
colocated jj repository and a non-UTF-8 entry name:

```json
{"form":"#working-tree-file-vector@r1","group":"working-tree-files","input":{"directory-tree":{"entries":[{"file":{"entries":[{"file":{"entries":[{"file":{"content":"","type":"regular file"},"name":"store"}],"type":"directory"},"name":"repo"}],"type":"directory"},"name":".jj"},{"file":{"content":"","type":"regular file"},"name":"a.md"}],"type":"directory"},"ignored":[],"tracked":["a.md"]},"note":"a colocated jj repository","values":{"paths":["a.md"]}}
{"form":"#working-tree-file-vector@r1","group":"working-tree-files","input":{"directory-tree":{"entries":[{"file":{"content":"","type":"regular file"},"name":{"hex":"636166e92e6d64"}},{"file":{"content":"","type":"regular file"},"name":"ok.md"}],"type":"directory"},"ignored":[],"tracked":["ok.md"]},"needs":["non-utf-8-names"],"note":"a name that is not valid UTF-8","values":{"paths":["ok.md"]}}
```

#### Ignore-file vectors

@schema ignore-file-vector@r1
@cites {
    gitdoc/git-config,
    conformance#conforming-program@r1,
    data-forms#{
        group-schema@r1, json-value@r1, vector-line@r1,
        vector-meaning@r1,
    },
    ontology#tree@r1,
    files#{directory@r1, file-kind@r1, path@r1},
    text#{
        character@r1, code-point-order@r1, text@r1, utf-8-encoding@r1,
    },
    #{
        commit@r1, git-configuration@r1, git-directory@r1,
        give-working-tree-files@r1, ignored-path@r1, repository-read@r1,
        working-tree@r1, working-tree-file@r1,
    },
}

`ignore-file-vector` is a `group-schema` for group `ignore-files` and
tests `give-working-tree-files`. Each line is a `vector-line` whose
meaning follows `vector-meaning`.

| field | type | meaning |
|---|---|---|
| `input.gitignore` | string | `text` that does not end with U+000D and holds no U+0000 (`character`); its `utf-8-encoding` is the content of the root directory's regular file `.gitignore` |
| `input.names` | array of strings | distinct ASCII-only (`< 128`) path segments (`path`) naming empty regular files (`file-kind`) in the root `directory`, in `code-point-order`; none equals or differs only in ASCII letter case (`A`–`Z`) from `.git`, `.gitignore`, or another element |
| `values.paths` | array of strings | valid `path`s of the files of the working tree's `tree` (`working-tree-file`), each once, in `code-point-order` |

Each JSON object (`json-value`) holds only its defined members. The git
repository holds no `commit`. Each vector represents a `repository-read`
of a `working-tree` whose root `directory` holds the directory entry
`.git` of its `git-directory`, the regular file `.gitignore` with the
`utf-8-encoding` of `input.gitignore` as its content, an empty regular
file for each element of `input.names`, and no other directory entry.
Git's index holds no entry, `core.ignoreCase` in the working tree's
`git-configuration` is not true (`git-config`), and no other
ignore-pattern source (`ignored-path`) holds any pattern.

Under `give-working-tree-files`, a conforming program returning the
working tree's valid paths or files returns exactly the paths in
`values.paths` (each with the content of its regular file when returning
contents), and a conforming program looking up a valid path `p` returns
the file at `p` with its regular file's content when `p` is in
`values.paths` and returns that the tree holds no file at `p` otherwise.

@example Sample lines testing
[give-working-tree-files](sinter:#give-working-tree-files@r1) and
[ignored-path](sinter:#ignored-path@r1) on CRLF endings and a leading
byte order mark in `.gitignore`:

```json
{"form":"#ignore-file-vector@r1","group":"ignore-files","input":{"gitignore":"b.md\r\n","names":["a.md","b.md"]},"note":"a carriage return right before a line feed is in no pattern","values":{"paths":[".gitignore","a.md"]}}
{"form":"#ignore-file-vector@r1","group":"ignore-files","input":{"gitignore":"﻿b.md\n","names":["a.md","b.md"]},"note":"a byte order mark is in no pattern","values":{"paths":[".gitignore","a.md"]}}
```

#### Uncommitted-work vectors

@schema uncommitted-work-vector@r1
@cites {
    gitdoc/git-config,
    gitdoc/git-status,
    gitdoc/gitattributes,
    gitdoc/gitdatamodel,
    posix/2024,
    conformance#conforming-program@r1,
    data-forms#{
        group-schema@r1, hex-text@r1, json-value@r1, vector-line@r1,
        vector-meaning@r1,
    },
    files#{directory@r1, file-kind@r1},
    text#{byte-sequence@r1, text@r1, utf-8-encoding@r1, valid-utf-8@r1},
    #{
        accessed-repository@r1, commit@r1, git-configuration@r1,
        give-uncommitted-work@r1, head-commit@r1, repository-read@r1,
        uncommitted-work@r1, working-tree@r1,
    },
}

`uncommitted-work-vector` is a `group-schema` for group
`uncommitted-work` and tests `give-uncommitted-work`. Each line is a
`vector-line` whose meaning follows `vector-meaning` and represents a
`repository-read` of one `working-tree`. Each JSON object (`json-value`)
holds only its listed members. Each byte payload is either a JSON string
(standing for its `utf-8-encoding` `byte-sequence`) or
`{"hex": "<hex-text>"}`.

| field | type | meaning |
|---|---|---|
| `input.head` | array of objects (optional) | non-tree entries of the `head-commit`'s git tree object; absent when the working tree has no `head-commit` (unborn `HEAD`). Each entry holds `path` (byte payload), `mode` (`"100644"`, `"100664"`, `"100755"`, `"120000"`, or `"160000"`), and `content` (byte payload, regular files only), `target` (byte payload, `"120000"` only), or `commit` (string, `"160000"` only) |
| `input.index` | array of objects | entries in git's index: same shape as `input.head` entries plus optional `stage` integer (`0`, `1`, `2`, or `3`; defaults to `0`, where any stage other than `0` is an unmerged entry) and optional booleans `skip-worktree` and `assume-unchanged` (`false` when absent, stage `0` only) |
| `input.working-tree` | array of objects | entries among the files of the `working-tree` (excluding root `.git` and everything under root `.git` or under any `"submodule"` or `"nested-git"` directory), each with `path` (byte payload) and `kind` from the entry-kind table of this schema, plus the members that its `kind` defines |
| `input.ignored` | array of byte payloads (optional) | byte paths ignored in the working tree (`uncommitted-work`); an element ending with byte `0x2F` (`/`) stands for an ignored directory and ignores every untracked entry under that directory; empty when absent |
| `input.excluded-untracked-prefixes` | array of byte payloads (optional) | caller-supplied excluded untracked directory prefixes (each non-empty without leading or trailing byte `0x2F`); empty when absent |
| `input.file-mode` | boolean (optional) | value of `core.fileMode` in `git-configuration` (`git-config`); `true` when absent |
| `values.uncommitted-work` | boolean | `true` when `uncommitted-work` holds for the working tree under `input.excluded-untracked-prefixes`, `false` otherwise |
| `needs` | array of strings (optional) | need names from the needs table of this group |

The `kind` values of `input.working-tree` entries and their members are:

| `kind` | meaning in terms of `file-kind` and `.git` | extra members |
|---|---|---|
| `"regular"` | regular file whose POSIX owner execute bit (`S_IXUSR`, `posix/2024`) is clear | `content` (raw bytes); optional `converted-content` (byte payload after `gitattributes` check-in conversion, defaults to `content`); optional `repo-filtered` boolean (`false` when absent; when `true`, content comparison requires a clean filter configured by an accessed repository (`accessed-repository`)) |
| `"executable"` | regular file whose POSIX owner execute bit (`S_IXUSR`, `posix/2024`) is set | same as `"regular"` |
| `"symbolic-link"` | symbolic link (`file-kind`) | `target` (byte payload of the link's target reference) |
| `"submodule"` | populated `directory` holding a `.git` entry at a tracked gitlink (`160000`) path of `input.index` | `commit` (string naming its `HEAD` commit); optional `dirty` boolean (`true` when that submodule's own working tree has `uncommitted-work`, `false` when absent) |
| `"nested-git"` | untracked `directory` holding a `.git` entry at a path not in `input.index` | none |
| `"empty-directory"` | `directory` holding no `.git` entry and no non-directory descendant, or any `directory` holding no `.git` entry at a `160000` gitlink path (an uninitialized submodule) | none |
| `"other"` | non-directory entry other than a regular file or symbolic link (such as a FIFO special file or socket) | none |

In `input.working-tree`, no two entries share a byte path, no entry lies
at or under `.git`, no entry lies under a `"submodule"`, `"nested-git"`,
`"empty-directory"`, or non-directory entry, no entry lies under a path
whose stage-0 index entry has mode `"160000"`, `"submodule"` appears
only at a path whose stage-0 index entry has mode `"160000"`, and
`"nested-git"` appears only at a path absent from `input.index`. On a
`"regular"` or `"executable"` entry, `converted-content` and
`repo-filtered: true` do not appear together.

Only this need name is valid in `needs` for group `uncommitted-work`:

| need | environment condition | when a vector carries this need |
|---|---|---|
| `non-utf-8-names` | The file system keeps every non-UTF-8 entry name in the working tree byte for byte. | An entry in `input.working-tree` has a byte path that is not `valid-utf-8`. |

@example Sample lines testing
[give-uncommitted-work](sinter:#give-uncommitted-work@r1) on an
uncommitted owner execute bit change and an untracked
[symbolic link](sinter:files#file-kind@r1):

```json
{"form":"#uncommitted-work-vector@r1","group":"uncommitted-work","input":{"head":[{"content":"#!/bin/sh\n","mode":"100644","path":"scripts/run.sh"}],"index":[{"content":"#!/bin/sh\n","mode":"100644","path":"scripts/run.sh"}],"working-tree":[{"content":"#!/bin/sh\n","kind":"executable","path":"scripts/run.sh"}]},"note":"uncommitted executable mode bit with core.fileMode true counts as uncommitted work","values":{"uncommitted-work":true}}
{"form":"#uncommitted-work-vector@r1","group":"uncommitted-work","input":{"head":[{"content":"a","mode":"100644","path":"a.md"}],"index":[{"content":"a","mode":"100644","path":"a.md"}],"working-tree":[{"content":"a","kind":"regular","path":"a.md"},{"kind":"symbolic-link","path":"tools/link","target":"/etc/passwd"}]},"note":"untracked symbolic link counts as uncommitted work","values":{"uncommitted-work":true}}
```

## Commit graphs and changes

@spec history@r1

Commits in a git repository form a directed graph through their parent
links. Ancestry and merge bases determine the change base of a commit
relative to the default branch. Base comparison chooses the base tree
that a check compares against a checked commit or working tree: by the
change base, by the first parent, or by a provided base commit.

### Definitions

#### Ancestry

@term ancestry@r1
@cites #commit@r1

The **ancestry** of a `commit` `c` is the smallest set of commits that
holds `c` and holds every parent of every commit in that set.

#### Merge base

@term merge-base@r1
@cites #{commit@r1, ancestry@r1}

A **common ancestor** of two commits `a` and `b` is a `commit` in the
`ancestry` of both `a` and `b`. A **merge base** of `a` and `b` is a
common ancestor of `a` and `b` that is in the `ancestry` of no other
common ancestor of `a` and `b`.

#### Change base

@term change-base@r1
@cites {
    ontology#{default-branch@r1, parameter@r1},
    #{
        commit@r1, default-branch-name@r1, default-branch-commit@r1,
        merge-base@r1,
    },
}

Under a valid binding of the `parameter` `default-branch-name`, when the
`default-branch` of a git repository has a `default-branch-commit` `d`,
the **change base** of a `commit` `h` is the unique `merge-base` of `h`
and `d` when `h` and `d` have exactly one merge base. When `h` and `d`
have no merge base or more than one merge base, or when the default
branch has no commit under that binding, `h` has no change base.

@example Consider crossing merges where [commits](sinter:#commit@r1) `b`
and `c` each have parent `a`, commit `m1` has parents `b` and `c`, and
commit `m2` has parents `c` and `b`. The common ancestors of `m1` and
`m2` are `a`, `b`, and `c`. Because `a` belongs to the
[ancestry](sinter:#ancestry@r1) of both `b` and `c`, the
[merge bases](sinter:#merge-base@r1) of `m1` and `m2` are `b` and `c`.
While the [default branch](sinter:#default-branch-commit@r1) points to
`m2`, `m1` has no change base. By contrast, when the default branch
points to `m1`, the change base of `b` is `b`.

#### Base comparison

@term base-comparison@r1
@cites {
    gitdoc/gitglossary, gitdoc/git-config,
    conformance#{input@r1, reject-invalid-inputs@r1},
    text#{text@r1, hex-digit@r1},
    ontology#{tree@r1, default-branch@r1},
    #{
        commit@r1, commit-file@r1, working-tree@r1,
        working-tree-file@r1, head-commit@r1,
        change-base@r1, shallow-commit@r1,
    },
}

The **base comparison** of a check chooses a head `tree` `H` and a base
`tree` `B` from two `input`s of the run: the comparison mode (either
**branch-change mode** or **default-branch mode**) and an optional
provided base commit.

- **Branch-change mode:** For a checked `commit` `h` or a checked
  `working-tree` (with `h` equal to its `head-commit`, when it has one),
  `H` is the tree of that commit (`commit-file`) or working tree
  (`working-tree-file`). When no base commit is provided, `B` is the
  tree (`commit-file`) of the `change-base` of `h`.
- **Default-branch mode:** For a checked `commit` `h` (such as a commit
  of the `default-branch`), `H` is the tree of `h` (`commit-file`). When
  no base commit is provided, `B` is the tree (`commit-file`) of the
  first parent of `h`, or the empty tree with zero files when `h` has no
  parent and is not a `shallow-commit`.

Default-branch mode applies only to a checked `commit`; a check of a
`working-tree` uses branch-change mode.

A provided base commit is a `text` representing a full object name
(`gitglossary`) for the git repository's object format: it is a valid
object name when it holds exactly 40 lowercase `hex-digit` characters in
a git repository whose object format is SHA-1, or exactly 64 lowercase
`hex-digit` characters in a git repository whose object format is
SHA-256 (`extensions.objectFormat` under `git-config`, SHA-1 when
unset). Abbreviated object names are not valid object names here. When a
run provides a base commit, that provided base commit overrides the
mode's default base tree:

- when the provided base commit is a valid object name and the git
  repository holds a `commit` object under that object name, `B` is the
  tree (`commit-file`) of that commit;
- when the provided base commit is a valid object name and the git
  repository holds no git object under that object name, `B` is a part
  that the git repository lacks under `conformance#input`; and
- when the provided base commit is not a valid object name, or when the
  git repository holds a git object under that object name that is not a
  commit object (such as a blob, git tree object, or tag object), that
  provided base commit yields no base tree `B` and is an invalid input
  under `conformance#reject-invalid-inputs`.

When no base commit is provided and either (in branch-change mode) the
working tree has no head commit or `h` has no `change-base`, or (in
default-branch mode) `h` is a `shallow-commit`, `B` is a part that the
git repository lacks under `conformance#input`. Whenever `B` is a part
that the git repository lacks under `conformance#input`, each result of
a check comparing `H` with `B` needs that part (`input`).

### Returning merge bases

@req give-merge-bases@r1
@cites {
    conformance#conforming-program@r1,
    #{commit@r1, merge-base@r1, repository-read@r1},
}

When a conforming program returns the `merge-base`s of two `commit`s of
a git repository in a `repository-read`, the program must return the
merge bases of those two commits with no missing or extra commits.

### Returning change bases

@req give-change-bases@r1
@cites {
    conformance#conforming-program@r1,
    ontology#parameter@r1,
    #{
        commit@r1, default-branch-name@r1, change-base@r1,
        repository-read@r1,
    },
}

When a conforming program returns the `change-base` of a `commit` `h` of
a git repository, or that `h` has no change base, under a valid binding
of the `parameter` `default-branch-name` in a `repository-read`, the
program must return the change base of `h` under that binding when `h`
has a change base, and must return that `h` has no change base when `h`
has no change base.

### Test vectors

@schema change-vector@r1
@cites {
    data-forms#{group-schema@r1, vector-line@r1, vector-meaning@r1},
    ontology#parameter@r1,
    text#code-point-order@r1,
    #{
        give-merge-bases@r1, give-change-bases@r1, commit@r1,
        shallow-commit@r1, default-branch-name@r1,
        default-branch-commit@r1, merge-base@r1, change-base@r1,
        repository-read@r1,
    },
}

`change-vector` is a `group-schema` for group `changes` in
[changes.test-vectors.jsonl](changes.test-vectors.jsonl) and tests
`give-merge-bases` and `give-change-bases`. Each line is a `vector-line`
whose meaning follows `vector-meaning`, with no `needs`, and represents
a `repository-read`.

| field | type | meaning |
|---|---|---|
| `input.commits` | object | commit graph mapping each short commit name to an array of its parents' short commit names in parent order (`[]` for a root commit or a `shallow-commit`); the git repository holds these commits and no others |
| `input.default` | string (optional) | short commit name of the `default-branch-commit` under a valid binding of the `parameter` `default-branch-name`; absent when no `default-branch-commit` exists under that binding |
| `input.last` | string | short commit name of `commit` `h` |
| `values.merge-bases` | array of strings (optional) | present when, and only when, `input.default` is present: short commit names of the `merge-base` commits of `h` and `input.default`, each once, sorted in `code-point-order` (`[]` when none); absent when `input.default` is absent |
| `values.base` | string (optional) | short commit name of the `change-base` of `h` when `h` has one; absent when `h` has no change base (`values` is `{}` when `input.default` is absent) |

@example Sample lines testing
[give-merge-bases](sinter:#give-merge-bases@r1) and
[give-change-bases](sinter:#give-change-bases@r1) with
[merge-base](sinter:#merge-base@r1) and
[change-base](sinter:#change-base@r1):

```json
{"form":"#change-vector@r1","group":"changes","input":{"commits":{"a":[],"b":["a"],"c":["b"],"d":["b"],"e":["d"],"f":["c","e"],"g":["f"]},"default":"g","last":"e"},"note":"the default branch reaches `e`, so its merge base and change base are `e`","values":{"base":"e","merge-bases":["e"]}}
{"form":"#change-vector@r1","group":"changes","input":{"commits":{"a":[],"b":["a"],"c":["a"],"m1":["b","c"],"m2":["c","b"]},"default":"m2","last":"m1"},"note":"merges that cross: two merge bases, so no base","values":{"merge-bases":["b","c"]}}
```
