---
name: land
description: Land a finished branch on trunk — rebase onto the current trunk, re-run the gate, fast-forward trunk to the branch tip, close the issue, and dispose of the branch and its worktree. Use when the user says land it, asks to rebase and fast-forward trunk to the branch tip, or asks to close the issue and clean up the branch and worktree.
argument-hint: "[branch or worktree, default the current one]"
---

# Land

One finished branch becomes one fast-forward on trunk, and everything it used goes away. Landing is
the endpoint: after it, the branch, the worktree, and the issue have no reason to exist.

Nothing here touches the remote until the last step asks. Trunk is local until the human says
otherwise, and a local trunk is cheap to reset if they dislike a landing.

For the fleet version of this act — many branches landing in one run, behind a mutex — see
[orchestrate-backlog/LANDING.md](../orchestrate-backlog/LANDING.md). The rules below are the same
rules; that file adds only what concurrency demands.

## 1. Name the landing

Establish, and say back in one line: the **branch**, the **trunk** it lands on (`main` unless the
repo says otherwise), the **primary checkout** to fast-forward from, and the **issue** it closes.

`git worktree list` gives you the branch/worktree pairs and the primary checkout — it is the first
entry. Find the issue from the branch name, the commit messages, or the user; if the work closes no
issue, say so rather than guessing at one.

Read the repo's git conventions (`docs/agents/git-conventions.md` or the equivalent your repo
documents) before touching anything, and follow them where they contradict the defaults here.

**Done when** all four are named and the user has not corrected you.

## 2. Leave no residue

Landing carries committed work only. If the worktree is dirty, the uncommitted changes are
**residue**: commit them onto the branch as part of the work, or, when they are genuinely scratch,
show the user what you are about to drop and let them decide.

**Done when** `git status --porcelain` in the worktree is empty.

## 3. Rebase onto the current trunk

Record the branch's tip first — it is the only way back if the gate goes red:

```sh
git rev-parse HEAD          # keep this SHA
git fetch origin
git rebase origin/<trunk>
```

Rebase onto trunk's **current** tip, never a recorded base — trunk moved while this branch was
being built. Hand conflicts to `/resolving-merge-conflicts` — [Matt Pocock's skill](https://github.com/mattpocock/skills/blob/main/skills/engineering/resolving-merge-conflicts/SKILL.md),
which traces each hunk back to the intent that produced it and always finishes the rebase rather
than aborting it. If it is not installed, resolve to the same standard: preserve both intents where
they fit, and invent no new behaviour.

**Done when** the branch sits directly on `origin/<trunk>`, the rebase is no longer in progress, and
you still hold the pre-rebase SHA.

## 4. Re-run the gate

Run the repo's full validation gate — the one its docs name, typecheck plus lint plus tests — on the
**rebased** tip. This is the point of the exercise: a rebase onto work that landed meanwhile breaks
code that passed in isolation, and only a post-rebase run catches it.

If the gate goes **red** and a genuine fix attempt does not clear it, put the branch back where you
found it — `git reset --hard <pre-rebase SHA>` — and stop. Say what failed. `--abort` is no longer
available here: the rebase finished, so the failure is in the rebased code, not in the rebase. A red
trunk costs the human far more than an unlanded branch.

**Done when** the gate is green on the rebased tip, or the branch is back at its pre-rebase SHA and
you have stopped.

## 5. Fast-forward trunk

```sh
git -C <primary> merge --ff-only <branch>
```

It must be a fast-forward — you just rebased, so a refusal means trunk moved underneath you. Fetch
and redo step 3. Never substitute a merge commit, a reset, or `-D` force to make it go through.

**Done when** trunk's tip is the branch's tip.

## 6. Close on land, and only on land

Close the issue now, with a comment naming the commit that landed it. Before the fast-forward, open
is the truth; after it, open is a lie — and anything blocked by this issue stays blocked until it
closes.

An issue whose branch did not land stays open.

**Done when** the issue is closed and its comment names the landed commit, or you have said there
was no issue.

## 7. Dispose

```sh
git -C <primary> worktree remove <worktree>
git -C <primary> branch -d <branch>
git -C <primary> worktree prune
```

Run these from the primary checkout — a worktree cannot remove itself, and if the session is
standing in the one being disposed, move out first. `branch -d` is deliberate: it refuses a branch
that is not merged, which is the safety net for a landing that only looked like it worked. If it
refuses, the landing did not happen — go back to step 5 rather than reaching for `-D`.

**Done when** the worktree directory is gone and the branch is deleted, or you have reported which
resisted and why.

## 8. Offer the push

Report in one line: the issue that closed, the commit now on trunk, and how far ahead of `origin`
trunk sits. Then ask whether to push. The remote is the human's; they say when.

**Done when** the user has answered, and you have pushed only if they said so.
