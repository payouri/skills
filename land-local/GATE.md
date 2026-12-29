# The gate, read from the repo

`land-local` never assumes a runtime, a layout or a command. Everything below is something to **find** in the
repo, and when the repo says nothing, the answer is the full gate.

## Where the gate is written

Read **all** of the repo's agent instructions first, even once one of them has named a gate, because
a later one can narrow or replace it:

- `AGENTS.md` and `CLAUDE.md`, at the root and in each folder the diff touches, with the files they
  import (`@file`) or link to for testing;
- `CLAUDE.local.md`, `AGENTS.local.md` and the like. Git ignores them, so a worktree does not have
  them: read them in the primary checkout, the first entry of `git worktree list`;
- `.claude/rules/` when it exists.

Where two disagree, the local file wins over the shared one, and the nearer folder over the root.
Only when none of them names a gate, go on to `CONTRIBUTING.md`, the README's development section,
then the task runner (`package.json` scripts, `Makefile`, `justfile`, `Taskfile.yml`,
`pyproject.toml`, `Cargo.toml` aliases). A script named `check` or `test` never overrides what the
instructions say to run. Look for five things:

- **The full gate**: the one command the repo runs before calling work done, often named `check`,
  `ci`, `verify` or `test`. When the docs name one, use it as written, setup steps included (a PATH, a
  wrapper script, an install in a fresh worktree). Some repos name a scoped command as their gate and
  leave the whole suite to CI. That command **is** then the full gate, wherever these skills say
  "full gate" or "full test suite": its exit 0 makes a `greenSha`, running it is rung 3, and the
  whole suite runs only if the user asks for it.
- **When and how often to run it**: which checks go with which moment (while building, once at the
  end, on a landing), and what the repo says not to run. Follow it as closely as the command itself.
- **The layer rule**: which extra layer goes with which kind of change, such as "end-to-end when the
  UI or the CLI changes" or "integration when the server changes". Apply it to the files in
  `<base>..HEAD`.
- **A scoped mechanism and its limits**: a documented way to run only the tests a diff reaches, and
  what it fails to follow.
- **A licence to land scoped**: instructions, local ones included (`CLAUDE.local.md` and the like),
  saying a landing may run the scoped mechanism, such as "gate one commit onto a branch with
  `--base=HEAD~1`", and what pays the full gate instead. Use the command and range they give, as
  written. A mechanism existing is not a licence: without one, rung 2 needs **fullGateOwed**.

## Recognising a scoped mechanism

Use this table to recognise a mechanism the docs describe. A mechanism you have to guess at does not
count as documented.

| Runtime | Typical mechanism |
| --- | --- |
| Bun | `bun test --changed=<sha>` |
| Jest | `jest --findRelatedTests <files>` or `--changedSince=<sha>` |
| Vitest | `vitest run --changed <sha>` |
| Nx / Turborepo | `nx affected -t test --base=<sha>`, `turbo run test --filter=...[<sha>]` |
| Cargo | `cargo test -p <crate>` for each crate the diff touches |
| pytest | `pytest --testmon`, or the test files beside the changed modules |

Pass the base's tip as the reference, so the scope is exactly what this branch adds.

## What a scoped mechanism leaves out

Run these whole, beside the scoped tests, because they judge the repo as one piece and are usually
cheap: lint, format, typecheck, and any static check the gate chains before its tests.

## Diffs that force the full gate

The full gate here is still the one found above, so a repo whose gate is a scoped command runs that.

Escalate from rung 2 to rung 3 when the diff touches any of:

- a file the docs name as beyond the mechanism's reach, such as a shared package whose importers the
  mechanism does not follow into other packages;
- the dependency manifest or lockfile;
- build, compiler, linter or test-runner configuration;
- test setup: preloads, fixtures, global helpers, anything every test loads;
- CI or the gate script itself.

When you cannot tell whether a path is shared, treat it as shared. Do not reconstruct a dependency
graph to argue for the cheaper rung.

A mechanism the docs say widens itself on these diffs (running every suite when a config or the
lockfile changes) already escalates: run it as licensed rather than swapping in the full gate.
