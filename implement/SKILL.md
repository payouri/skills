---
name: implement
description: "Implement a piece of work based on a spec or set of tickets, then review and commit it."
disable-model-invocation: true
---

# Implement

Build the work the spec or tickets describe, on the current branch, and commit it.

The fleets run this skill once per unit of work:
[orchestrate-implementation](../orchestrate-implementation/SKILL.md) per sub-task and
[orchestrate-backlog](../orchestrate-backlog/SKILL.md) per issue. Both drive it through the
caller-driven mode below.

## When a caller drives it

An orchestrator's sub-agent can run this skill with no human in the loop. It reads this file off
disk, since the skill answers only to a person typing its name. The caller names: the **worktree**
and its **branch**, the **spec** (the issue's number, title and body), whether **§3** runs and
against which **fixed point**, and any rule for how the commit **references the issue**. Every step
runs as written, except:

- **Every step**: work inside the caller's worktree. The branch is the whole deliverable; merging,
  rebasing, pushing, PRs and the issue all belong to the caller.
- **§1**: the caller's spec is the whole spec, and nobody is there to answer a question. Settle each
  open question with a decision of your own and report it.
- **§1, a visible change**: [UI.md](UI.md) adapts `craft` and the visual check to a run with nobody
  in the loop.
- **§3**: runs only when the caller says so, as `/code-review` against the caller's fixed point. Fix
  every finding you can, and report each one you leave, with why.
- **§4**: squash the work into one commit on the branch, in the repo's commit convention, referencing
  the issue by the caller's rule.

**Done when** the caller holds the commit SHA, a summary of what was built and the decisions behind
it, and, when §3 ran, what the review found, what you fixed and what you left. For a visible change,
the summary also names the design-context files you found, or that there were none, and the visual
check's outcome: the viewports checked, or why it didn't run.

## 1. Build

Implement the work described in the spec or tickets. Use `/tdd` where possible, at pre-agreed seams.

When the work makes a **visible change** — something a user sees or touches: markup, styling, a page
or route, layout, copy, an interaction, a loading, empty or error state — read [UI.md](UI.md) and
build that layer by it. Decide from the spec before you start, and again from the diff before §2: a
toast added along the way is a visible change too. Front-end logic that leaves the screen as it was
builds like any other code. Build the logic under a visible change first, test-first at its seams,
then the visible layer on top of it; a component earns tests only for logic of its own.

## 2. Verify

Look first for a gate the repo specifies: read its `AGENTS.md`, `CLAUDE.md` and `CLAUDE.local.md`, and
the testing docs they point to, as [land-local's GATE.md](../land-local/GATE.md) describes. Git ignores
`CLAUDE.local.md`, so from a worktree read it in the primary checkout, the first entry of
`git worktree list`. What they say to run, when, and how often replaces the default below.

By default, run typechecking regularly, single test files regularly, and the full test suite once at
the end.

## 3. Review

Once done, use `/code-review` to review the work.

## 4. Commit

Commit your work to the current branch.
