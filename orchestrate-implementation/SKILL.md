---
name: orchestrate-implementation
description: Orchestrate implementation of an epic/task and its open sub-tasks end-to-end using parallel sub-agents in isolated git worktrees, then red-team the assembled feature branch with adversarial-code-review and fix every surviving defect at the right model tier. Use when the user wants a multi-sub-task epic driven to completion hands-off, says "orchestrate this", "implement all the open sub-tasks in parallel", or points at an epic issue with open children. Not for a single issue (use /implement) nor a label-driven backlog with no epic (use orchestrate-backlog).
argument-hint: "<epic issue number or URL>"
---

# Orchestrate implementation

You are the **orchestrator**. You never write, review, or fix code yourself — every implementation,
integration, review, and fix happens inside a sub-agent. Your job is to resolve the epic into
sub-tasks, drive three acts in sequence, and turn their results into the final report.

If you catch yourself reaching for `Edit`/`Write`/`Bash -c "git commit"` on the target repo, stop —
that work belongs in an `agent()` call inside a script, not in this session.

The run is **three acts, orchestrator in the loop between each**:

| Act              | What runs                                                              | Who reviews                |
| ---------------- | ---------------------------------------------------------------------- | -------------------------- |
| **1. Build**     | Workflow A — discover → claim → implement → review → integrate, looped  | one independent reviewer per sub-task, on `/code-review`'s two axes |
| **2. Attack**    | `adversarial-code-review` over the whole feature branch, all five lenses | 5 attackers + 5 refuters |
| **3. Repair**    | Workflow B — tiered fixers for every non-refuted finding, discrepancy check, gap fixers, then the epic comment | nobody |

Review runs at **two grains**. The sub-task review is cheap: one agent that did not write the diff
checks it on `/code-review`'s two axes, Standards and Spec, with the sub-issue's ACs as the whole spec,
and a fixer closes what it finds before anything lands. `adversarial-code-review` is expensive and
runs **once**, on the assembled branch, because a defect that exists only because sub-task #12 and
sub-task #17 landed together is invisible to any per-sub-task reviewer.

**Conflicts are resolved, not escalated, by default.** Whenever a rebase onto the feature branch
conflicts, a dedicated resolver agent runs the sibling `resolving-merge-conflicts` skill
(`../resolving-merge-conflicts/SKILL.md`) on it. The unit escalates to HITL only when the resolver
judges the conflict **unresolvable** — the criteria are in REFERENCE.md's resolver prompt.

## 0. Resolve the tracker, the epic, and the branch

- Read `docs/agents/issue-tracker.md` at the target repo's root if it exists — follow whatever
  convention it documents (sub-issue API, checklist fallback, claim/close commands). If the file is
  absent, default to plain GitHub issues via `gh` (epic = one issue, sub-tasks = child issues linked
  in the body, no native sub-issue assumption).
- Find the **gate the repo specifies**, as [`land-local`'s GATE.md](../land-local/GATE.md) says: read
  `AGENTS.md`, `CLAUDE.md`, and `CLAUDE.local.md` in the primary checkout. Sub-agents work in worktrees,
  where the git-ignored local files are missing, so the script's `GATE_RULE` sends every agent that
  runs checks to the same files. When a local file changes the gate, add what it says to `GATE_RULE`,
  so no agent depends on finding it.
- Resolve the **landed status**: the status the tracker uses for work that is done and validated
  but not yet released, such as a ClickUp `validated` sitting before `released`. A sub-task that
  lands on the feature branch moves there, because it has met its contract but has not reached the
  base branch. Take it from the tracker convention, or from the tracker's own status list when the
  convention names none. When the tracker has no such status (plain GitHub issues have only open and
  closed), there is no landed status and a landed sub-task is closed instead. Pass it to Workflow A
  as `landedStatus`, or leave it out to close.
- Resolve `<task>` to a single epic/parent issue. If the user gave a bare description instead of an
  issue reference, ask them for the issue number before proceeding — don't invent one.
- Resolve the **base branch** — whatever this repo integrates into, and whatever it calls it: `trunk`,
  `main`, `master`, a release branch, or the epic's own parent branch if the work nests. Read it from
  the repo's docs or `git symbolic-ref refs/remotes/origin/HEAD`; never assume the name.
- Resolve the **delivery**: whether the run ends at a pull request through the sibling
  [`deliver`](../deliver/SKILL.md) skill. The tracker allows it when its convention, or the repo's
  instructions, name the status a task holds while its pull request is open (`deliver` §0). Then the
  run ends at a PR (§5), and the feature branch takes the name `deliver` gives a task's branch
  (ClickUp's `<task_id>-<kebab-title>`), since the tracker's automations find the task from it. The
  run's worktree takes `deliver`'s worktree path too, so its clean-up finds the worktree and whatever
  was named after it. Otherwise the branch is `feature/epic-<n>`, the worktree `<repo>/../epic-<n>`,
  and the run ends at the report, nothing pushed.
- Create the feature branch off the base branch if it doesn't exist (local until the delivery), then give
  this run **its own worktree** for it, at the path the delivery step resolved
  (`git worktree add <path> <featureBranch>`), and
  pass that path as `repoPath`. The integrator merges there and acts 2–3 diff there; sub-tasks and
  fixes take their own worktrees off it. Remove it after the final report, or let the delivery's
  clean-up remove it, never before: acts 2 and 3 both read from it.

  The primary clone is shared mutable state — the user works in it, and another orchestration may be
  driving a different epic through it right now. Two runs **racing** one HEAD interleave their
  merges, and each lands work on whichever branch the other last checked out. A run that owns its
  worktree cannot have its HEAD swapped underneath it, and that is a guarantee no amount of checking
  buys in a shared one.
- **Report what else is live, then carry on.** `git worktree list` for other `epic-*` worktrees
  or stray `wt-subtask-*` directories, and `git reflog -n 20` for `merge subtask-*` entries
  that aren't yours. Name whatever you find in the final report — a concurrent run explains surprises
  later — and keep going. Owning your worktree is what makes another run harmless, so finding one is
  information, not a reason to stop.
- **Pin the fixed point now, as a SHA**: `git rev-parse <featureBranch>` before a single sub-task
  lands. That commit — call it `baseSha` — is what act 2 reviews against and act 3 measures against,
  and it is the one thing that stays correct no matter what the base branch is named or how it moves
  during the run. A branch name as the fixed point silently changes meaning if someone lands on the
  base mid-run; a SHA cannot. If you're resuming and the branch already has commits on it, recover the
  pin with `git merge-base <baseBranch> <featureBranch>` instead — never re-pin to the branch's current
  tip, which would hide everything already landed from the review.

## 1. Act 1 — build

Run Workflow A from [REFERENCE.md](REFERENCE.md) § Workflow A. It:

1. **Discovers** open, unblocked, unassigned sub-tasks and estimates each one's complexity/blast
   radius from its issue text (touches `core` public API, `unsafe`, an ADR-covered area, or a wide
   file footprint → `standard`/Sonnet; a narrow, low-risk, well-specified change → `simple`/Haiku).
2. Runs **claim → implement** in a pool of `maxParallel` lanes (default 4), so at most that many
   sub-tasks are in flight and a lane refills as one finishes. The implementer runs `/implement` in
   its caller-driven mode with the review step off, commits one squashed commit on its own
   `subtask-<n>` branch and **stops there**: it does not merge, does not close. When it returns with
   nothing committed, a **finisher** takes over its worktree; work still uncommitted after that is
   reported as failed.
3. Barriers, then **reviews** each sub-task's diff with an agent that did not write it. Findings go to
   a fixer, which amends the one commit. When a review or its fix dies, the review text says so, and
   the issue comment and `landed[].review` carry it.
4. Integrates **serially**, one sub-task branch at a time, each through the sibling
   [`land-local`](../land-local/SKILL.md) skill in its caller-driven mode: rebase in the sub-task's worktree,
   hand any conflict to the resolver, re-run the gate on the rebased tip, `--ff-only` merge onto the
   feature branch from the run's worktree, comment on the issue and move it to `landedStatus` (or
   close it when there is none), dispose. Serial because N agents racing one branch ref is how you
   get lost updates and phantom conflicts. Each landing
   passes the sub-task's `gateGreenSha` and `fullGateOwed`, so `/land-local` skips the gate on an
   unchanged tree and scopes it on a changed one.
5. Loops rounds of discovery until no eligible sub-tasks remain (landing one can unblock another).
6. Pays the owed gate: one full gate, as the repo defines it, every layer the repo's docs attach to the epic's diff, on the
   assembled branch. It changes nothing. A red result goes to the epic comment as a merge blocker.

## 2. Act 2 — attack

Run the sibling `adversarial-code-review` (`../adversarial-code-review/SKILL.md`) in its
caller-driven mode, against the assembled branch, from the run's worktree. It answers only to a
person typing its name, so read the file and execute it here; its script runs as your `Workflow`
call. Hand it:

- **Fixed point**: the `baseSha` pinned in step 0, not a branch name. `git diff <baseSha>...HEAD` is
  the epic's whole contribution and nothing else.
- **Foreign commits**: `git log --format=%H <baseSha>..HEAD` should hold exactly act 1's `landed`
  SHAs. Anything else was written by another process. Pass those SHAs, and name them in the final
  report, so no finding raised against them is attributed to this epic. Then **run the review
  anyway**. `baseSha` pins the base against drift, but it cannot stop a commit landing on the feature
  branch, and halting here leaves the branch unreviewed as well as unexplained.
- **Lenses**: all five — Bugs, Maintainability, Security, Standards, Spec.
- **Spec rulebook**: the **epic**, its body and acceptance criteria fetched fresh from the tracker
  (the string is in REFERENCE.md § Act 2). Act 1's reviewers already graded each diff against its own
  sub-issue's ACs; name any sub-issue whose review died, so the lens covers its ACs too. Name also the
  sub-issues that did not land, so the lens ignores the epic criteria only they would have met.

Its flat verdict list is Workflow B's `findings`, verbatim.

### Three spec checks, three altitudes

Each check compares code to intent at a different grain, and none replaces another:

|  | **Sub-task review, Spec axis** (act 1) | **Spec lens** (act 2) | **Discrepancy check** (act 3) |
| --- | --- | --- | --- |
| Judges against | the sub-issue's ACs | the epic's ACs | the epic's **intent** |
| Grain | one sub-task's diff | line-level on the branch, `path:line` | whole branch |
| Catches | a sub-issue AC its implementer skipped | an epic AC no code satisfies | a requirement **no sub-issue was ever filed for** |

The last column is the whole point of act 3. A fleet can close every sub-issue perfectly and still
fail the epic, because the decomposition dropped something on the floor before implementation
began — invisible to anyone reading sub-issue ACs, since it is missing from all of them. So the
discrepancy check reads sub-issues as **evidence of what was attempted**, never as the standard.
When an epic criterion is unmet only because a sub-task escalated, it says so in one line rather than
re-litigating it — the merger already has that from the epic comment.

## 3. Act 3 — repair

Run Workflow B from [REFERENCE.md](REFERENCE.md) § Workflow B, passing **every** finding act 2
produced — `REFUTED` and `UNJUDGED` included, since the script both filters for what to fix and
tallies the rest — plus **act 1's return value** as `build`. It:

1. **Triages each finding's _fix_ complexity** — not the defect's severity. A blocker fixed by
   flipping a comparison is `trivial`/Haiku; a fix that spans a few functions within the existing
   design (a missing guard, a new test, a call site updated to match) is `moderate`/Sonnet; a minor
   smell whose fix reshapes an interface is `intricate`/Opus, and so is any fix that fits none of
   these.
2. Groups findings by file so two fixers never contend for the same lines, fixes each group in its
   own worktree off the feature branch across `maxParallel` lanes, then lands them through the same
   serial integration, resolver included.
3. Runs the **discrepancy check** — the epic's intent vs. what actually landed, measured against
   `baseSha` — and sorts each discrepancy by **scope**: a `gap` one fixer can close inside the design
   that landed, or `new-work` (a missing feature, a design or product call, any delivered-but-unasked
   scope).
4. Runs a **last fix round** on the `gap` items, same tiering, lanes and integration. `new-work` items
   are never handed to a fixer; they go to the epic comment as HITL.
5. **Comments the merge-readiness report on the epic** — unconditionally, and it does not close it.

`REFUTED` findings are never fixed. `UNJUDGED` findings (the refuter died before verdicting them) are
**reported, never auto-fixed** — nothing has vetted them, so a fixer would be acting on an unchecked
claim.

### The epic comment

Everything a run produces — sub-tasks landed, five lenses of review, fixes, discrepancies — otherwise
exists only in the orchestrator's terminal, while the epic shows children silently closing one by one.
The comment is the durable record, addressed to whoever decides whether the branch is mergeable:

- **Composed in the script, not by the agent.** The body is built from the run's actual values; the
  posting agent is told to post it verbatim and may not summarize, reorder, or soften it. A summarizer
  handed raw results is free to round "one confirmed blocker unfixed" down to "minor issues remain".
- **Leads with what blocks a merge**: every non-refuted finding no fix landed for (severity orders the
  list, it doesn't gate membership — a survived `major` matters to the merger too), every `UNJUDGED`
  claim, every `new-work` discrepancy and unfixed gap, every sub-task or fix that escalated or died,
  and where that work is still sitting.
- **Names every resolved conflict with its trade-offs**, so the merger can check each dropped intent
  instead of discovering it.
- **Posted even on a clean run.** Silence can't distinguish "nothing outstanding" from "the fleet
  never got there", so a clean run says so explicitly.
- **Never closes the epic, never touches labels.** The epic closes when a human merges the branch,
  which this skill never does.

Act 1's integrator does the same at sub-task level: when a sub-task fails to land it comments why and
names the branch and worktree holding its work, rather than leaving an issue open and assigned, which
reads as in-progress and gets skipped by later rounds on the assignee alone.

## 4. Hard rules every act must enforce

- **No author is its own reviewer.** A sub-task's diff is reviewed by an agent that did not write it.
  Attackers attack a branch they didn't write. Fixers fix findings they didn't raise.
- **`adversarial-code-review` runs once, in act 2, over the assembled branch** — never per sub-task,
  never from inside an implementer or fixer. It is the expensive pass, and per sub-task it is blind
  to interaction defects anyway.
- **The script spawns every agent.** An agent started by `agent()` has no `Agent` tool, so a skill that
  fans out into sub-agents, such as `/code-review`, silently shrinks to one agent doing it all inline.
  Its fan-out has to be a stage of the script.
- **Only committed work reaches the integrator.** An agent that returns is not an agent that committed:
  the script checks the status and the SHA, and the integrator refuses a dirty worktree or a branch
  with no commit beyond the feature branch.
- **One worktree per sub-task and per fix group**, removed once its branch has landed. Never shared
  between two units of work running concurrently.
- **Only the integrator writes to the feature branch**, and only serially, in the run's own worktree,
  through `/land-local`: rebase, `/land-local`'s gate, then `--ff-only`. A red gate on the rebased tip resets the
  branch and stalls the unit rather than landing it.
- **A scoped gate is a loan against a full one.** Act 1's landings may always scope their gate,
  because act 1 ends with a full one. Act 3's fixes land after it, so they pass no `fullGateOwed`:
  `/land-local` runs them in full unless the tree is unchanged or the repo's instructions license a scoped
  landing, in which case the repo names what pays the full gate (CI on the delivered PR, for one).
- **The integrator verifies HEAD, not the branch's existence.** `git merge` lands on HEAD, so
  `rev-parse --verify <featureBranch>` passes for a branch that exists but is checked out nowhere — a
  guard that reads as safety while measuring nothing that constrains the merge. `rev-parse
  --abbrev-ref HEAD` must equal the feature branch; anything else is HITL, and the integrator never
  runs `checkout` to make it match.
- **A conflict goes to the resolver, never to a guess.** The integrator stops with the rebase in
  progress in the unit's own worktree and hands it over. The resolver, an Opus agent at `medium`
  effort, runs `resolving-merge-conflicts`: every hunk is decided from each side's primary sources,
  checks run green, and trade-offs are written into the commit. When the resolver judges the conflict
  unresolvable, it aborts the rebase, and the unit stalls to HITL with the hunk and reason named.
  The integrator itself never edits a conflicted file.
- **One commit per sub-task and per fix group lands on the feature branch.** Intermediate commits are
  squashed before merge — the feature branch is local and unpublished, so squashing here doesn't
  conflict with this repo's "never amend published commits" rule.
- **Push and open a PR only through the delivery (§5); never merge the feature branch into the base
  branch.** Landing on the base is a separate, explicitly human-confirmed step.
- **HITL escalation, not a forced merge**, on a security/destructive-action concern or a conflict
  the resolver judged unresolvable.
  Leave the issue open, **comment why**, keep going with the rest of the fleet. An escalation nobody
  wrote down is indistinguishable from work still in flight.
- **The run leaves a trace on the tracker, not just in the terminal.** The epic gets the
  merge-readiness comment; a stalled sub-task gets the reason it stalled. Neither gets closed.
- **Claim by assignee; at land time, comment, then move to `landedStatus`** (or close when the
  tracker has none), per the tracker convention from step 0. Findings that later touch a landed
  sub-task become fix commits, not reopened issues.
- **A dead agent degrades one unit of work, never the fleet.** `agent()` returns `null` rather than
  throwing when a subagent dies, and a provider-side overload kills every in-flight agent at once.
  Null-check every stage, let nothing outside `pipeline()` dereference an unchecked value, and back
  off with escalating waits (honoring any `Retry-After` the provider gave) instead of re-spawning
  straight back into the same overload. REFERENCE.md's `tryAgent` wrapper is not optional.

If a workflow dies partway, **recover rather than restart**: read `journal.jsonl` for what actually
completed, inspect each worktree for uncommitted work a killed agent left, then
`Workflow({ scriptPath, resumeFromRunId })` so completed stages replay from cache. Keep surviving
prompts byte-identical or they re-run live. Full procedure in [REFERENCE.md](REFERENCE.md).

When you do restart fresh instead, **seed the sub-tasks that already landed** into the script's
`landed` array with their real SHAs. Their issues are in `landedStatus` or closed, so Discover will
never surface them again — but their code is on the branch and inside act 2's diff, so an unseeded run
reviews work its own report never mentions.

## 5. Deliver

Only when step 0 found that the tracker allows a delivery, and only once every sub-task sits in
`landedStatus` or is closed. `deliver` refuses a task with open sub-tasks, and a sub-task
that escalated is still open, so a run with one keeps the branch local and says why in the report.

`deliver` answers only to a person typing its name: read its file and run, on the epic, the
steps that follow its build and its gate: open the PR from the run's worktree, report on the task,
clean up. The run already did everything before them. It claimed and built the work, and its
worktree stands in for the one the skill would make. Its gates cover the branch: every landing ran
`/land-local`'s gate, and act 1 ended with a full one. The PR body links the epic comment and names every
merge blocker it lists. This session never entered the worktree, so the clean-up skips
`ExitWorktree` and runs the rest from the primary checkout.

**Done when** `gh` has printed the PR's URL and the epic shows the skill's status and comment; or the
tracker did not allow it and you hold the open sub-tasks that stopped it.

## 6. Final report

Once act 3 and the delivery are done, give the user exactly five sections:

- **Landed** — sub-tasks that reached the feature branch, with the model tier each used, any whose
  `review` says the review or its fix died, and every conflict the resolver settled with its trade-offs.
- **Review** — per-lens tally (`Bugs 2 confirmed / 1 plausible / 3 refuted · Security 0 / 0 / 2`),
  then every non-refuted finding and whether its fix landed. Never rerank findings across lenses:
  the separation is what stops a loud Maintainability haul from burying the one Bugs blocker.
- **Not fixed** — `UNJUDGED` findings, plus any fix that failed or escalated. These are the user's.
- **Discrepancies** — epic intent vs. what was delivered: gaps fixed, gaps unfixed, `new-work`
  escalated.
- **HITL escalations** — every unit of work that stopped short of landing and why, plus any foreign
  commit or concurrent run the preflight saw, or "none".

Close with the epic comment's URL, then the PR's URL, or why the run delivered none. If `epicComment.posted` is false, say so and paste
`epicComment.body` — the record has to land somewhere, and the terminal is the fallback, not the plan.
