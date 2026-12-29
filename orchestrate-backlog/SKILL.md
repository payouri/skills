---
name: orchestrate-backlog
description: Drain the AFK-ready backlog hands-off — every ready-for-agent issue implemented and reviewed by parallel sub-agents in isolated git worktrees, each parked on its own branch, then ask whether to merge. Use when the user points at a tracker rather than a single epic, or asks to drain the backlog.
argument-hint: "[max parallel tasks, default 4]"
---

# Orchestrate backlog

Sibling of [orchestrate-implementation](../orchestrate-implementation/SKILL.md). Same fleet
machinery, different unit of work and a different endpoint:

|             | orchestrate-implementation   | orchestrate-backlog (this skill)                |
| ----------- | ---------------------------- | ----------------------------------------------- |
| Input       | one epic issue               | the whole tracker, filtered by label            |
| Frontier    | open sub-tasks of that epic  | open `ready-for-agent` non-epic issues          |
| Concurrency | Workflow's own cap           | **4 tasks max**, unless the user says otherwise |
| Endpoint    | merged onto a feature branch | **parked**: one branch per issue, delivered as one PR each when the tracker allows it |
| Issue state | commented + closed           | commented, **left open and assigned**           |

You are the **orchestrator**. You never write, edit, or review code yourself — every
implementation, review, and fix happens inside a sub-agent spawned by the `Workflow` tool. Your job
is pre-flight, running the workflow, and turning its result into the final report. If you catch
yourself reaching for `Edit`/`Write`/`git commit` on the target repo, stop: that work belongs in an
`agent()` call inside the script.

## 1. Pre-flight

- Read `docs/agents/issue-tracker.md` and `docs/agents/triage-labels.md` at the target repo's root.
  Follow whatever conventions they document — in particular the **actual label string** for the
  AFK-ready triage role, which may not literally be `ready-for-agent`. If those files are absent,
  default to plain GitHub issues via `gh` and the literal labels `ready-for-agent` / `epic`.
- Find the **gate the repo specifies**, as [`land-local`'s GATE.md](../land-local/GATE.md) says: read
  `AGENTS.md`, `CLAUDE.md`, and `CLAUDE.local.md` in the primary checkout. Sub-agents work in worktrees,
  where the git-ignored local files are missing, so the script's `GATE_RULE` sends every agent that
  runs checks to the same files. When a local file changes the gate, add what it says to `GATE_RULE`,
  so no agent depends on finding it.
- Read `git status --porcelain` in two halves. **Modified or staged tracked files: stop.** That work
  is the human's, a fleet running alongside it makes the result unreadable, and under
  [LANDING.md](LANDING.md) it also makes `merge --ff-only` refuse. **Untracked-only:** say what you
  see and proceed.
- Note the trunk SHA, and check whether `origin/<trunk>` is **ahead** of local trunk. If it is, every
  branch is about to be cut from a stale base and commits the fleet never authored will surface inside
  its diffs — say so before claiming anything.
- Snapshot `git worktree list`. Long-lived worktrees that aren't the fleet's are common, and the
  Sweep reconciles against this snapshot rather than assuming every checkout it finds is its own.
- Size the run — but not to a wall clock. **There is no per-run duration limit.** The documented
  runtime caps are 16 concurrent agents, a 1000-agent backstop, and the prompt-cache stagger; time
  is not among them, and runs of 111 and 133 minutes have completed normally. What actually bites is
  per-agent: `CLAUDE_ASYNC_AGENT_STALL_TIMEOUT_MS` (10 min, resets on each streaming progress event)
  aborts **one** subagent that has gone quiet and lets its siblings run on. Size the run by what a
  stop would cost instead — see the resume economics in [REFERENCE.md](REFERENCE.md) — and tell the
  user a large frontier takes several runs.
- Resolve `maxParallel`: 4 unless the user asked for a different number.
- Resolve the **delivery**: whether the run ends with pull requests through the sibling
  [`deliver`](../deliver/SKILL.md) skill. The tracker allows it when its convention, or the repo's
  instructions, name the status a task holds while its pull request is open (`deliver` §0). Then the
  run ends with §4; otherwise the branches stay parked.
- No branch to create. Each task creates its own; there is no shared integration branch.

## 2. Run the workflow

Use the `Workflow` tool with the script in [REFERENCE.md](REFERENCE.md). It:

1. **Discovers** the frontier — open, unassigned, unblocked, non-`epic` issues carrying the
   AFK-ready label — and estimates each one's complexity from its issue text (`core` public API,
   `unsafe`, an ADR-covered area, or a wide file footprint → `standard`/Sonnet; narrow, low-risk,
   well-specified → `simple`/Haiku).
2. Runs each issue through **claim → implement → review-and-fix** in a hand-rolled lane pool, so at
   most `maxParallel` issues are in flight while lanes refill as tasks finish.
3. Loops rounds of discovery until the frontier is dry, picking up labels a human added mid-run and
   re-evaluating blockers against the issues this run already delivered.

Read REFERENCE.md before invoking — it has the script, the schemas, and the exact rules for the
concurrency pool, worktree lifecycle, model tiering, and HITL triggers. Adapt it to the repo's
tracker conventions rather than copying it verbatim.

If the user asks up front for each task to **land** — rebase onto trunk and fast-forward trunk to it
as it finishes — that is a different endpoint with rules of its own: read [LANDING.md](LANDING.md)
before adapting the script. Landing is also what §6 offers after a parked run; same rules, different
entry point.

## 3. Hard rules the script must enforce

- **Park, don't land.** Each issue ends as one squashed commit on its own `afk/issue-<n>` branch, and
  that branch is the deliverable. No sub-agent integrates — whether anything merges is a decision you
  put to the user in §6, once they can see what's on the branches. Lanes never push: only the
  delivery (§4) does, after the workflow returns.
- **Leave every issue open and assigned.** Comment with the branch, the commit SHA, and a short
  summary. Open-and-assigned _is_ the "done, awaiting human merge" state, and the assignee is what
  keeps a later round from re-claiming it.
- **An unclosed blocker starves its dependents.** Where the tracker models blocking as native issue
  dependencies, `blocked_by` never clears, so Discover must be handed the issues this run already
  delivered and told to treat them as satisfied. Otherwise the round loop only re-finds round 1 and
  reports a dry frontier over a backlog it silently dropped.
- **The implementer's trailer is `Refs #<n>`.** `Closes`/`Fixes`/`Resolves` closes the issue the
  moment it reaches the default branch.
- **Implementer never reviews its own work.** It implements via `/implement` (skipping that skill's
  built-in "now run /code-review" step), writes a handoff via `/handoff`, and stops.
- **Reviewer is a different agent, always on Opus**, starting only from the implementer's handoff.
  It applies `/code-review`'s two axes itself, because an agent started by a script cannot spawn that
  skill's sub-agents. The Spec axis _is_ the per-issue discrepancy check, so there is no separate
  discrepancy stage; it fixes findings itself, and the implementer gets no second pass.
- **At most `maxParallel` (default 4) issues in flight**, via the script's explicit pool.
  `pipeline()`/`parallel()` alone would run up to Workflow's own cap of ~16.
- **One worktree per issue**, reused across implement → review → fix, never shared between two
  concurrent issues — a worktree can only have one branch checked out.
- **The run ends as branches and nothing else.** Every exit path — success _and_ HITL — commits to the
  branch and disposes of the checkout. **Residue** becomes a marked `chore(wip)` commit on the branch,
  reported as unreviewed; a `git worktree remove` refusal means residue is still uncommitted, so go
  commit it. Branches survive the run; they're the deliverable.
- **The Sweep verifies that invariant rather than trusting it.** Every claim registers its worktree;
  the Sweep reconciles those against pre-flight's snapshot, recovers stragglers' residue onto their
  branches, and disposes of what's left. It runs even when every lane failed — that's when the most is
  stranded.
- **HITL escalation, not a workaround**, when an issue hits a security or destructive-action concern,
  or, when landing, a conflict the resolver judged unresolvable (see [LANDING.md](LANDING.md)). Stop
  _fixing_, record why, keep the rest of the fleet going — but still commit and still dispose.
- **A dead agent degrades one lane, never the fleet — and know which death it is.** `agent()` returns
  `null` rather than throwing, so null-check every stage inside the lane and let nothing after the pool
  dereference an unchecked value. An **overload** kills every in-flight agent at once and wants
  escalating backoff, honoring any `Retry-After` the provider gave. A **stall** kills exactly one agent
  — the harness aborts a subagent that emits no streaming progress for 10 minutes — and it strikes at
  any point in a run, not near any particular mark; a retry is right there, and `tryAgent` gives it one.
  REFERENCE.md's `tryAgent` wrapper is not optional.

## 3b. If the run fails partway

Don't restart — recover. `journal.jsonl` in the run's transcript dir records each agent's real return
value, so it tells you which stages actually completed; then inspect each worktree for **residue**.
Both halves of the fleet die dirty in different ways — a killed reviewer leaves fixes atop a committed
implementation, a killed implementer leaves residue and an _empty branch_ — and residue must be
committed to its branch before a resume re-runs live into that tree.

Then decide between resume and reset on **start order**, not on the clock. Replay stops at the first
agent that didn't finish and re-runs everything started after it, even work that completed — so a
resume is cheap only when the dead agent was among the last spawned, and near-worthless when it died
early. An issue abandoned mid-implement is also left assigned, holding an empty branch and a live
worktree, and all three block a re-claim: reset those and let the next run rediscover it.

Procedures for both in [REFERENCE.md](REFERENCE.md).

## 4. Deliver

Only when pre-flight found that the tracker allows a delivery. Each branch whose review finished goes
out as one PR, unless `deliver` refuses its task (a task in pause, already done, or
with open sub-tasks). A branch with a HITL escalation or a `chore(wip)` residue commit stays parked,
because part of its work is unfinished or unreviewed.

Give each branch its own sub-agent, one at a time: a delivery may run the repo's gate, and two gates
at once can exhaust the machine. `deliver` answers only to
a person typing its name, so each one reads its file and runs, for the issue, the steps that follow
its build and its gate: open the PR, report on the task, clean up. Before them it renames the branch
to the name `deliver` gives a task's branch (`git branch -m afk/issue-<n> <task_id>-<kebab-title>`
for ClickUp), since the tracker's automations find the task from it. The review already disposed of
the issue's worktree, so it pushes and opens the PR from the primary checkout (`gh pr create --head
<branch>`). It runs `deliver`'s gate step first only when the reviewer's `gateGreenSha` is not the
branch tip. Its session never entered a worktree, so in the clean-up it skips `ExitWorktree` and runs
the rest from the primary checkout.

**Done when** every eligible branch has a PR URL and its task shows the skill's status and comment,
or its sub-agent said why not and the branch stays parked.

## 5. Final report

Once the workflow and the delivery are done, give the user exactly four sections:

- **Branches ready to land** — one line per issue: `#<n> <title>` → branch, commit SHA, one-line
  summary, and its PR URL when it was delivered (a parked branch says why it was not). This is the
  main deliverable; the user integrates from it. Flag any branch carrying a `chore(wip)` residue
  commit — that part is unreviewed.
- **Spec discrepancies** — per issue, anything the reviewer found specified-but-undelivered or
  delivered-but-unspecified.
- **HITL escalations** — every issue whose review stopped early and why, or "none". Their work is on
  their branch too; say what state it's in.
- **Summary** — issues attempted, models used, rounds run, what ended the run (a dry frontier, the
  round cap, or a failure), and the Sweep result. State plainly whether `git worktree list` is back to
  pre-flight's snapshot; if anything survived, name the paths rather than implying a tidy finish. Name
  any issue the run never reached, and any left aborted-and-reset. If earlier runs left branches now
  fully merged into trunk, say so and offer `git branch -d` — safe by construction, since it refuses
  anything unmerged — rather than letting them accumulate.

## 6. Ask whether to integrate

A delivered branch has left this question: its PR lands through the repo's own path. Ask it about the
branches still parked, and skip it when none are.

The run leaves branches, and a pile of unmerged branches is unfinished business. Don't leave the user
to open that question themselves, and don't answer it for them: after the report, **ask**.

Ask _after_ the four sections, never before — the answer depends on the discrepancies and escalations
they just read, so asking first is asking them to decide blind. Put the merge decision as the question,
with landing all branches, landing a subset, and leaving everything parked as the options. Name what
makes the decision non-obvious: any HITL escalation, any `chore(wip)` residue commit, and the fact
that the branches were each cut from the same trunk tip and never tested against each other, so they
may well conflict.

If they say land, follow [LANDING.md](LANDING.md) — the same rules, entered from here instead of from
the script. Post-run there is no pool to race, so take the branches one at a time, each in its own
sub-agent, running `/land-local` in its caller-driven mode and handing any conflict to the resolver. A
branch whose conflict the resolver judged unresolvable, or whose gate fails after a genuine attempt,
stays parked and is reported, and the remaining branches still get their turn. Never push.

If they say park, say so plainly and stop. Parked is a finished state, not a failure.
