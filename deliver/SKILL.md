---
name: deliver
description: Deliver one tracker task as an open pull request, from a fresh worktree, moving and commenting the task, then clean up.
disable-model-invocation: true
argument-hint: "<task URL or id>"
---

# Deliver

A **delivery** turns one tracker task into one open pull request. The task shows where the work is at every step, and
nothing stays on disk afterwards. It ends at the PR: landing is the repo's own path, whatever its instructions name.

## 0. Read the repo's conventions

Everything specific to a repo comes from the repo. Read:

- the **tracker convention**, `docs/agents/issue-tracker.md` or the file the repo's instructions name. It says how to
  read, move, assign and comment on a task, in which language, and how a branch and a pull request link to it. Without
  one, the tracker is GitHub issues through `gh`.
- the repo's **instructions** (`CLAUDE.md`, `AGENTS.md`, local ones such as `CLAUDE.local.md`), for the base branch,
  where worktrees go and what a fresh one needs, the rules on tests, the gate, and anything a worktree owns.

From them, resolve the **delivery statuses**: the one for work under way, the one a task holds while its pull request is
open, and the ones that mean done. A tracker with no statuses, such as GitHub issues, moves nothing and relies on the
assignee and comments.

**Done when** you can name the tracker, the delivery statuses or their absence, the base branch, the worktree path and
the gate.

## 1. Read the task

Read the task as the tracker convention says, comments included. When the repo has a skill that checks a task is ready
to start (such as `init-task`), run it, unless a branch named after the task is already on origin: that is a resumed
delivery, checked the first time. A blocker it reports stops the delivery. Ask the user for each missing piece, and go
on once they have supplied or waived it.

Stop as well, and say why, when the tracker convention marks the task as not ready, it already has a done status, or
it has open sub-tasks: one delivery is one PR, so point to `/orchestrate-implementation` instead.

**Done when** the task is ready, or every missing piece is supplied or waived and no blocker remains, and you can say in
one line what the PR will deliver; or you have stopped.

## 2. Take the task

Move it to the status for work under way. When nobody is assigned, assign the user, with the id the tracker convention
gives them, and ask for it when it gives none.

**Done when** the tracker shows both.

## 3. Open the worktree

Name the branch the way the tracker convention links a branch to its task (ClickUp's `<task_id>-<kebab-title>`), since
the tracker's automations find the task from it. Put the worktree where the repo's instructions put worktrees,
`.claude/worktrees/<task_id>` when they say nothing.

```sh
git fetch origin
git worktree add <path> -b <branch> origin/<base>        # new delivery
git worktree add <path> -b <branch> origin/<branch>      # branch already pushed (review fixes)
```

When `git worktree list` already shows the worktree, skip the `add` and reuse it. Prepare it the way the repo's
instructions prepare a fresh worktree (installing or linking dependencies, generating clients), then switch the session
into it with `EnterWorktree` and its `path`.

**Done when** the session's working directory is the worktree, on the branch, ready to build.

## 4. Build

Read `~/.claude/skills/implement/SKILL.md` and run its §1 to §4 in the worktree, with the task as the spec. Where the
repo's rules on tests say otherwise (who writes a test, which tests run while building), they win.

**Done when** the work is committed on the branch, `git status --porcelain` is empty, every test the repo's rules put
to the user is written or declined, and every `/code-review` finding is fixed or reported with why.

## 5. Gate the branch

The wide check, once, on the branch's tip, over `origin/<base>...<branch>`. Find the gate as
`~/.claude/skills/land-local/GATE.md` says, and run it the way the repo's instructions run a branch's final check.
When they leave the full suites to CI on the pull request, leave them there.

A gate measures the checkout it runs in, so the branch must be checked out, with a clean tree:

- In a session already in the delivery's worktree (after step 4), run it there.
- Otherwise, find the worktree that holds the branch in `git worktree list`. When none does, add one at step 3's path,
  which step 8 removes, and run the gate inside it.

Read the exit status, never the output: `<gate> > "$log" 2>&1; echo "exit=$?"`. On a non-zero exit, read the end of
the log, fix what failed in that checkout, commit, and run the gate again.

**Done when** the gate prints `exit=0` in a checkout whose `git status --porcelain` is empty and whose `HEAD` is
`<branch>`'s tip, the commit you are about to push.

## 6. Open the pull request

Push with `-u`. When a pull request already exists for the branch, the push is the update: go to step 7.

- **Title**: the repo's commit convention, as in `git log`.
- **Body**: first the link to the task the tracker convention asks for, then why the change exists and what it changes,
  for a reviewer who has not read the task.

**Done when** `gh` has printed the pull request's URL.

## 7. Report on the task

Move the task to the status it holds while its pull request is open. Comment in the tracker's language: the pull
request's link, what it delivers, and what the reviewer or tester should know (decisions you took, anything left
undone).

**Done when** the tracker shows the status and the comment.

## 8. Clean up

A session that entered the worktree leaves it with `ExitWorktree` (`action: "keep"`: a worktree entered by path is
never removed by the tool). Then, from the primary checkout:

```sh
git worktree remove <path>
[ "$(git rev-parse <branch>)" = "$(git rev-parse origin/<branch>)" ] && git branch -D <branch>
```

The branch goes only when origin holds the same commit. Then remove whatever the repo's instructions say a worktree
owns, such as its own database or volumes.

**Done when** `git worktree list` has no entry for the task, the local branch is gone, and nothing the worktree owned
remains, or you have said which one resisted and why.

Then report in a few lines: the pull request's URL, the task as a markdown link with its status, and what the clean-up
removed.
