---
name: land-local
description: Land a finished branch onto its base branch — rebase onto the base's current tip, re-run the gate, fast-forward the base to the branch tip, close the issue, and dispose of the branch and its worktree. Use when the user wants a branch landed locally with nothing pushed, asks to rebase and fast-forward a local base branch to the branch tip, or asks to close the issue and clean up the branch and worktree after landing.
argument-hint: "[branch or worktree, default the current one] [base branch, default the repo's default branch]"
---

# Land

One finished branch becomes one fast-forward on its **base**, and everything it used goes away.
Landing is the endpoint: after it, the branch, the worktree, and the issue have no reason to exist.

The base is usually trunk — `main`, the repo's default branch — and that is the default here. It can
also be an epic's feature branch, when the thing landing is one sub-task of many. Same sequence
either way; the two places the distinction bites are called out where they bite.

Nothing here touches the remote until the last step asks. The base stays local until the human says
otherwise, and a local base is cheap to reset if they dislike a landing.

The fleets call this skill for every landing: [orchestrate-backlog](../orchestrate-backlog/LANDING.md)
onto trunk, behind a mutex, and [orchestrate-implementation](../orchestrate-implementation/SKILL.md)
onto an epic's feature branch. Both drive it through the caller-driven mode below and keep the
conflict resolver on their side.

## When a caller drives it

An orchestrator's sub-agent can run this skill with no human in the loop. The caller then names:
the **branch**, its **worktree**, the **base**, the **checkout** where the base is checked out (the
one to fast-forward from, which may not be the primary), whether to **close** the issue or move it
to a **status** it names (and the comment to leave), or that there is no issue. It may also pass
**greenSha**, a commit its implementer saw a green full gate on, and **fullGateOwed**, a promise to
run the full gate itself on the assembled base later. Wherever a step says `<primary>`, use the checkout.
Every step runs as written, except:

- **§1**: take the four names from the caller and say nothing back. Before any git write, verify the
  checkout: `git -C <checkout> rev-parse --abbrev-ref HEAD` must print exactly the base. Anything else
  stops the landing as `targetBroken` — never `checkout` to make it match, never substitute a
  similar-looking branch.
- **§2**: residue stops the landing as `residue`, naming the files. Nobody is there to decide what
  to drop, so drop nothing.
- **§3**: rebase onto the **local** base. The caller owns it, and it may be ahead of `origin` with
  work landed earlier in the same run. On a conflict, **stop with the rebase in progress**: neither
  resolve it nor abort it. Return `conflict` with the conflicted paths and the pre-rebase SHA. The
  caller decides who resolves it, and re-invokes with that SHA to resume at §4 once the rebase has
  finished.
- **§4**: a red gate returns `red` with what failed, after the reset. A green one goes back with
  `landed` as the rung that ran (`none`, `scoped` or `full`) and any layer it left to the caller.
- **§6**: close, move to the named status, or comment, exactly as the caller said. A caller that
  closes or moves the issue on a non-trunk base does so on purpose (its tracker unblocks dependents
  once the issue leaves the open set).
- **§8**: never push and never ask. Return `landed` with the base's new tip.

**Done when** the caller has one outcome: `landed`, `conflict`, `red`, `residue`, or `targetBroken`,
each with the SHA and paths that go with it, and `landed` with its gate rung.

## 1. Name the landing

Establish, and say back in one line: the **branch**, the **base** it lands on, the **primary
checkout** to fast-forward from, and the **issue** it closes.

Take the base from the invocation if it was given. Otherwise it is the repo's default branch:

```sh
git symbolic-ref --short refs/remotes/origin/HEAD   # e.g. origin/main
```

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

## 3. Rebase onto the base's current tip

Record the branch's tip first — it is the only way back if the gate goes red:

```sh
git rev-parse HEAD          # keep this SHA
git fetch origin
git rebase <base>
```

Rebase onto `origin/<base>` when the base tracks the remote, and onto the local `<base>` when it
does not — an epic's feature branch often exists only locally, and rebasing onto a remote ref that
lags it lands stale work.

Use the base's **current** tip, never a recorded base: it moved while this branch was being built.
Hand conflicts to [`/resolving-merge-conflicts`](../resolving-merge-conflicts/SKILL.md),
which traces each hunk back to the intent that produced it and always finishes the rebase rather
than aborting it. If it is not installed, resolve to the same standard: preserve both intents where
they fit, and invent no new behaviour.

**Done when** the branch sits directly on the base's current tip, the rebase is no longer in
progress, and you still hold the pre-rebase SHA.

## 4. Re-run the gate

The gate is there to catch what the rebase broke: a rebase onto work that landed meanwhile can break
code that passed in isolation. Run as much of the repo's gate as the rebase could have broken, on the
**rebased** tip.

**The repo says what its gate is.** Before choosing a command, read its agent instructions as
[GATE.md](GATE.md) lists them: `AGENTS.md`, `CLAUDE.md`, and `CLAUDE.local.md` in the primary checkout.
A gate they specify replaces the defaults below. When it is a scoped command, that command is what
"full gate" means in this skill.

**Read the exit status, never the output.** Send each run to a log and read its status in the same
command, then read the log's tail:

```sh
<gate command> > "$log" 2>&1; echo "exit=$?"
```

A pipe into `tail` or `grep` reports the status of the last command in the pipe, and a second run to
recover the first one's status doubles the cost of the gate.

**Pick the lowest rung that fits**, and say which one and why:

1. **None.** Someone vouches for a green full gate on a commit, through the caller's **greenSha** or
   the user naming one, and its tree is the tree you are about to land:
   `git rev-parse HEAD^{tree}` equals `git rev-parse <greenSha>^{tree}`. Same tree, same result, even
   when the commit was squashed or rebased since. A resumed landing never takes this rung, nor does
   your own memory of an earlier run.
2. **Scoped.** The repo documents a way to run only what a diff touches, and something licenses
   using it for this landing: either a full gate is **owed** on this base before it reaches trunk
   (the caller passed **fullGateOwed**, or the user said so), or the repo's instructions allow a
   landing to run a scoped gate. Run that mechanism, plus every check it cannot scope, on the range
   the instructions give, `<base>..HEAD` when they give none, per [GATE.md](GATE.md). Under the
   repo's licence, report who it says pays the full gate (CI on the pushed commit, a wide check on
   the branch's final tip).
3. **Full.** The gate the repo names as its own, plus every extra layer its docs attach to what the diff touches
   (end-to-end, integration). This is the default: it applies whenever rung 1 or 2 does not clearly
   fit, and [GATE.md](GATE.md) lists the diffs that force it even when rung 2 is licensed. Report
   every layer rung 2 leaves out as owed.

If the gate goes **red** and a genuine fix attempt does not clear it, put the branch back where you
found it — `git reset --hard <pre-rebase SHA>` — and stop. Say what failed. `--abort` is no longer
available here: the rebase finished, so the failure is in the rebased code, not in the rebase. A red
base costs the human far more than an unlanded branch, and reddening trunk costs most of all.

**Done when** you have named the rung and its reason, and hold one exit status per check it ran, all
green on the rebased tip; or the branch is back at its pre-rebase SHA and you have stopped.

## 5. Fast-forward the base

```sh
git -C <primary> merge --ff-only <branch>
```

It must be a fast-forward — you just rebased, so a refusal means the base moved underneath you.
Fetch and redo step 3. Never substitute a merge commit, a reset, or `-D` force to make it go
through.

**Done when** the base's tip is the branch's tip.

## 6. Close on land, and only on land

**When the base is trunk**, close the issue now, with a comment naming the commit that landed it.
Before the fast-forward, open is the truth; after it, open is a lie — and anything blocked by this
issue stays blocked until it closes.

**When the base is anything else**, the work has not reached trunk yet, so the issue stays open.
Comment with the commit and the base it landed on, and say in your report that closing waits on that
base landing in turn.

An issue whose branch did not land stays open either way.

**Done when** the issue is closed, or deliberately left open with a comment recording where the work
went, or you have said there was no issue.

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

Report in one line: the issue that closed or is waiting, the commit now on the base, and how far
ahead of `origin` the base sits. Then ask whether to push. The remote is the human's; they say when.

**Done when** the user has answered, and you have pushed only if they said so.
