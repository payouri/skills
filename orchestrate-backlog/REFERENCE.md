# Workflow script template

Adapt this before calling `Workflow`. It's written against the plain-`gh` convention in
`docs/agents/issue-tracker.md` plus the label table in `docs/agents/triage-labels.md`; if the target
repo documents something else, change the prose inside the `agent()` prompts — the control flow
(discover → 4-lane pool → loop) stays the same.

Pass `args: { repo: "<owner>/<repo>", readyLabel: "ready-for-agent", epicLabel: "epic", maxParallel: 4 }`.
Add `retryAfterMs: <ms>` when a previous run surfaced a `Retry-After` header — it becomes the backoff floor.

> **Known issue — `args` may arrive JSON-stringified.** Observed repeatedly across separate projects
> and invocations: the object passed as `args` reaches the script as a *string* holding its JSON.
> `args` is the only `Workflow` input with no declared type, so nothing enforces object-ness, and on a
> string primitive every property read yields `undefined` — which then interpolates into prompts as the
> literal text `"undefined"`, silently, with no TypeError. The script normalizes for this
> (parse-if-string, below) and hard-fails on anything still missing. If you see it recur, **skip
> `args` entirely and inline the config as literals**:
>
> ```js
> const cfg = { repo: 'your-name/your-repo', readyLabel: 'ready-for-agent', epicLabel: 'epic', maxParallel: 4 }
> ```
>
> then destructure from `cfg` rather than `input`. Workflow persists a script per invocation and you
> iterate via `scriptPath` anyway, so a per-run literal costs nothing in reusability.

```js
export const meta = {
  name: 'orchestrate-backlog',
  description: 'Claim, implement, and review every ready-for-agent issue in parallel worktrees; one branch per issue, nothing merged',
  phases: [
    { title: 'Discover' },
    { title: 'Claim' },
    { title: 'Implement' },
    { title: 'Review & Fix', model: 'opus' },
    { title: 'Sweep' },
  ],
}

const DISCOVERY_SCHEMA = {
  type: 'object',
  properties: {
    labelResolved: { type: 'boolean' },
    tasks: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          number: { type: 'integer' },
          title: { type: 'string' },
          body: { type: 'string' },
          estimatedComplexity: { type: 'string', enum: ['simple', 'standard'] },
          complexityReason: { type: 'string' },
        },
        required: ['number', 'title', 'body', 'estimatedComplexity'],
      },
    },
  },
  required: ['labelResolved', 'tasks'],
}

const CLAIM_SCHEMA = {
  type: 'object',
  properties: {
    ok: { type: 'boolean' },
    worktreePath: { type: 'string' },
    branch: { type: 'string' },
    baseSha: { type: 'string' },
    reason: { type: 'string' },
  },
  required: ['ok'],
}

const IMPLEMENT_SCHEMA = {
  type: 'object',
  properties: {
    worktreePath: { type: 'string' },
    branch: { type: 'string' },
    commitSha: { type: 'string' },
    handoff: { type: 'string' },
  },
  required: ['worktreePath', 'branch', 'commitSha', 'handoff'],
}

const REVIEW_SCHEMA = {
  type: 'object',
  properties: {
    committed: { type: 'boolean' },
    branch: { type: 'string' },
    commitSha: { type: 'string' },
    gateGreenSha: { type: 'string', description: "the commit the repo's full gate last ran green on; omit if it never did" },
    summary: { type: 'string' },
    discrepancies: { type: 'string' },
    worktreeRemoved: { type: 'boolean' },
    residualCommit: { type: 'string' },
    hitl: {
      type: 'object',
      properties: { triggered: { type: 'boolean' }, reason: { type: 'string' } },
      required: ['triggered'],
    },
  },
  required: ['committed', 'hitl'],
}

// Read args through this normalizer, never directly — see the note above. If you add a field,
// destructure it here too rather than reaching for `args.newField` mid-script.
let input
try {
  input = typeof args === 'string' ? JSON.parse(args) : args
} catch {
  throw new Error(`orchestrate-backlog got an args string it could not parse: ${String(args).slice(0, 200)}`)
}
const { repo, readyLabel, epicLabel, maxParallel, retryAfterMs } = input ?? {}
if (!repo || !readyLabel || !epicLabel) {
  throw new Error(
    `orchestrate-backlog requires repo, readyLabel, epicLabel — got ${JSON.stringify(args)} ` +
      `(typeof ${typeof args}). Fix the Workflow call's args and retry; never let the fleet run against ` +
      `undefined targets.`
  )
}
const LANES = Math.max(1, Math.min(8, maxParallel || 4))
const PROTECTED_BRANCHES = ['trunk', 'main', 'master']

// Said to every agent that runs checks. A worktree has no CLAUDE.local.md, and "full gate" alone sends an
// agent to the widest script in package.json even when the repo's instructions say to run less.
const GATE_RULE =
  `The repo decides what its gate is. Before running any check, read ~/.claude/skills/land-local/GATE.md and ` +
  `find the gate as it says: AGENTS.md and CLAUDE.md, then CLAUDE.local.md in the primary checkout (the first ` +
  `entry of git worktree list), since git ignores it and your worktree does not have it. Run what they specify, ` +
  `when and as often as they say. If they name a scoped command as the gate, "the full gate" means that command, ` +
  `and you do not run the whole suite.`

// `agent()` returns null — it does NOT throw — when a subagent dies on a terminal API error after its
// own internal retries. A provider-side 529 overload takes out every in-flight agent at once, so this
// is a fleet-wide event, not a per-task fluke: re-spawning immediately just hands the overloaded server
// more of the same load. Back off, escalating, and give it room.
//
// The script cannot see the HTTP response, so a `Retry-After` header is invisible here. When the
// orchestrator DID observe one (in a failed run's error output), it passes the value as
// `retryAfterMs` and that becomes the floor. Otherwise the floor is a conservative 60s.
// Re-spawn with a byte-identical prompt/opts so a later `resumeFromRunId` still matches the cache.
const pause = typeof setTimeout === 'function' ? (ms) => new Promise((r) => setTimeout(r, ms)) : async () => {}
const BACKOFF_FLOOR_MS = Math.max(30_000, retryAfterMs || 60_000)
async function tryAgent(prompt, opts, attempts = 3) {
  for (let i = 1; i <= attempts; i++) {
    const result = await agent(prompt, opts)
    if (result) return result
    if (i === attempts) break
    const waitMs = BACKOFF_FLOOR_MS * 2 ** (i - 1)
    log(`${opts.label}: agent returned null (attempt ${i}/${attempts}) — backing off ${Math.round(waitMs / 1000)}s`)
    await pause(waitMs)
  }
  log(`${opts.label}: agent dead after ${attempts} attempts`)
  return null
}

// Bounded-concurrency pool: LANES lanes pull from one shared index, so at most LANES tasks are in
// flight and a lane refills the moment its task finishes. pipeline()/parallel() would instead run up
// to Workflow's own ~16 cap, which is what the 4-task limit exists to prevent.
async function pool(items, limit, run) {
  const results = new Array(items.length)
  let next = 0
  await Promise.all(
    Array.from({ length: Math.min(limit, items.length) }, async () => {
      for (let i = next++; i < items.length; i = next++) {
        try {
          results[i] = await run(items[i], i)
        } catch (err) {
          results[i] = { error: String(err) }
        }
      }
    })
  )
  return results
}

const done = []
const hitl = []
const failed = []
// Every worktree the fleet creates is registered here the moment its claim succeeds, so the final
// Sweep can reconcile reality against intent. Cleanup delegated to the reviewer alone is cleanup that
// silently doesn't happen when the reviewer dies — which is exactly what the first real run hit.
const worktrees = []
// Issues this run has delivered on a branch. They stay OPEN by design, so the tracker keeps reporting
// them as live blockers — Discover is handed this list each round and told to treat them as satisfied.
// Without it the round loop can only ever re-find round 1's frontier. See SKILL.md's starvation rule.
const delivered = []
let round = 0
const MAX_ROUNDS = 20

while (round < MAX_ROUNDS) {
  round++
  phase('Discover')
  const discovery = await tryAgent(
    `Repo ${repo}. Read docs/agents/issue-tracker.md and docs/agents/triage-labels.md if they exist and ` +
      `follow their conventions exactly, including the real label strings. Find the frontier of ` +
      `AFK-ready work: open issues labelled "${readyLabel}", NOT labelled "${epicLabel}", with no ` +
      `assignee, and not blocked. An assignee means an earlier round already has it in flight — skip it, ` +
      `never re-claim it. Blocked means an open native issue dependency (gh api .../issues/<n> — check ` +
      `issue_dependencies_summary.blocked_by > 0) or an open issue referenced in a "Blocked by:" line in ` +
      `the body — EXCEPT for these issues, already delivered on a branch by this run, which you must treat ` +
      `as satisfied blockers even though they are still open: ` +
      `${delivered.length ? delivered.map((n) => `#${n}`).join(', ') : '(none yet)'}. Nothing is ever closed ` +
      `here, so a blocker's state never changes; without that exception a dependent issue can never be ` +
      `discovered and part of the backlog is dropped in silence. ` +
      `If you cannot confirm the "${readyLabel}" label actually exists in this repo (gh label list), ` +
      `set labelResolved=false and return an empty tasks array — do NOT substitute a similar-looking label ` +
      `or fall back to listing all open issues. For each task, estimate complexity from its title/body alone: ` +
      `"standard" if it touches a core public API, unsafe code, an ADR-covered area, or a wide file footprint; ` +
      `"simple" otherwise. Do not use labels for that estimate. Return the frontier only.`,
    { schema: DISCOVERY_SCHEMA, label: `discover:round-${round}` }
  )

  if (!discovery) {
    log(`Round ${round}: discovery agent died even after retries — stopping the loop, keeping what already landed.`)
    break
  }

  if (!discovery.labelResolved) {
    throw new Error(
      `Discover could not confirm the "${readyLabel}" label exists in ${repo} — stopping before claiming anything.`
    )
  }

  if (!discovery.tasks.length) {
    log(round === 1 ? `No open, unblocked, unassigned "${readyLabel}" issues found.` : 'Frontier is dry — fleet done.')
    break
  }

  log(`Round ${round}: ${discovery.tasks.length} task(s), ${LANES} lane(s) in flight at a time.`)

  const results = await pool(discovery.tasks, LANES, async (task) => {
    const claim = await tryAgent(
      `Claim GitHub issue #${task.number} in ${repo}: gh issue edit ${task.number} --add-assignee @me. ` +
        `Then create an isolated worktree for it: git worktree add ../.afk-worktrees/issue-${task.number} -b ` +
        `afk/issue-${task.number} trunk — branched off the current tip of trunk, NOT off any other branch ` +
        `and NOT off another issue's branch. If trunk cannot be verified (git rev-parse --verify trunk), or ` +
        `the worktree path or branch name already exists, set ok=false with a reason and stop — do not invent ` +
        `an alternative name or reuse someone else's checkout. On success return ok=true with the worktree ` +
        `path, branch name, and the base SHA you branched from.`,
      { phase: 'Claim', schema: CLAIM_SCHEMA, label: `claim:${task.number}` }
    )
    // Null-check EVERY stage inside the lane. A null that escapes to the result handler below is
    // dereferenced outside this try/catch and takes down the whole workflow — see the incident note.
    if (!claim) throw new Error(`claim agent for #${task.number} died after retries — nothing claimed, no worktree created`)
    if (!claim.ok) throw new Error(`claim failed for #${task.number}: ${claim.reason ?? 'unknown reason'}`)
    if (PROTECTED_BRANCHES.includes(claim.branch)) {
      throw new Error(`claim for #${task.number} returned protected branch "${claim.branch}" — refusing to implement on it`)
    }
    worktrees.push({ number: task.number, path: claim.worktreePath, branch: claim.branch, baseSha: claim.baseSha })

    const impl = await tryAgent(
      `Implement ONE issue with the implement skill, in its caller-driven mode (its "When a caller ` +
        `drives it" section). It answers only to a person typing its name, so read ` +
        `~/.claude/skills/implement/SKILL.md and follow it exactly.\n\n` +
        `- worktree: ${claim.worktreePath}\n- branch: ${claim.branch}\n` +
        `- spec: issue #${task.number}: ${task.title}\n\n${task.body}\n\n` +
        `- §3 review: OFF. A separate reviewer agent handles it.\n` +
        `- issue reference: "Refs #${task.number}" (see below).\n\n` +
        `Never touch the primary checkout or another worktree. Integration is a human step. If /handoff ` +
        `is not invocable as a skill in this session, read its SKILL.md and follow it directly rather ` +
        `than improvising.\n\n` +
        `The worktree may ALREADY hold uncommitted changes and a residual commit, from an earlier ` +
        `implementer that was killed mid-run and whose work was preserved so nothing was lost. Do not ` +
        `trust it and do not assume it is finished: read the diff against ${claim.baseSha} first, keep what ` +
        `is right, and redo what is not.\n\n` +
        `When done, squash your work into one commit on ${claim.branch} following the repo's ` +
        `conventional-commit convention. Reference the issue as "Refs #${task.number}" — NOT ` +
        `"Closes"/"Fixes"/"Resolves", which would close the issue the moment this reaches the default ` +
        `branch and this fleet leaves integration to a human. Then invoke /handoff to write a handoff ` +
        `document (what you built, key decisions, where the diff is). Return the handoff text and the ` +
        `commit SHA.\n\n${GATE_RULE}`,
      {
        phase: 'Implement',
        schema: IMPLEMENT_SCHEMA,
        label: `implement:${task.number}`,
        model: task.estimatedComplexity === 'simple' ? 'haiku' : 'sonnet',
      }
    )

    if (!impl) {
      throw new Error(
        `implement agent for #${task.number} died after retries — worktree ${claim.worktreePath} (branch ` +
          `${claim.branch}) is left in place, possibly dirty, and the issue stays assigned. Inspect it before rerunning.`
      )
    }

    const review = await tryAgent(
      `Reviewing issue #${task.number} in ${repo}. Use the SAME worktree the implementer used — do not ` +
        `create a new one: ${impl.worktreePath}, branch ${impl.branch}. You did not write this code. Read the ` +
        `handoff below, then review the diff against the base commit ${claim.baseSha} as ` +
        `~/.claude/skills/code-review/SKILL.md describes, applying both its axes yourself, one after the ` +
        `other, since you cannot spawn its sub-agents: Standards, then Spec (where you compare the issue's ` +
        `acceptance criteria to what was actually delivered). Fix any findings yourself; the implementer ` +
        `gets no second pass. Report what the Spec axis found in the discrepancies field: specified-but-undelivered, delivered-but-unspecified, or ` +
        `diverging from intent, or "none".\n\n` +
        `The worktree may already hold uncommitted changes from an earlier reviewer that was killed mid-fix. ` +
        `Do not trust or blindly commit them: review the full diff against ${claim.baseSha} as if you were ` +
        `first to see it, and re-run the repo's validation gate before reporting success. Read its exit ` +
        `status, never piped output, and return the commit it exited 0 on as gateGreenSha (a later ` +
        `landing skips its own gate when the tree is unchanged). ${GATE_RULE}\n\n` +
        `ABSOLUTE CONSTRAINTS — the whole point of this fleet:\n` +
        `- Do NOT merge, rebase onto trunk, fast-forward, cherry-pick, push, or open a PR. Nothing leaves ` +
        `${impl.branch}. If you feel the urge to integrate, that is the human's job, not yours.\n` +
        `- Do NOT close issue #${task.number} and do NOT unassign it. Comment on it with the branch name, ` +
        `the final commit SHA, and a short summary, then leave it open and assigned — that is the ` +
        `"awaiting human merge" state.\n` +
        `- If a fix would need an irreversible or high-blast-radius action, or a conflict you cannot resolve ` +
        `after a genuine attempt, STOP fixing and report hitl.triggered=true with why. Stopping does not exempt ` +
        `you from the exit state below — you still commit what exists and still dispose of the worktree. The ` +
        `branch preserves everything a human needs; a stranded checkout does not.\n\n` +
        `EXIT STATE — when you are done, the branch is the ONLY artifact left. No exceptions, including HITL:\n` +
        `1. Squash your reviewed work into one tidy commit on ${impl.branch}.\n` +
        `2. Leave NOTHING uncommitted. Run git status --porcelain in the worktree; if anything remains — ` +
        `including untracked files — commit it onto ${impl.branch} as a separate, clearly-marked commit ` +
        `("chore(wip): unreviewed residue from #${task.number}") rather than discarding it, and set ` +
        `residualCommit to that SHA so the report can flag it as unreviewed. Never lose work to make the ` +
        `worktree look clean.\n` +
        `3. Dispose of the worktree: git worktree remove ${impl.worktreePath} && git worktree prune. Run this ` +
        `from the primary checkout, not from inside the worktree. Never pass --force — a refusal means step 2 ` +
        `is incomplete, so go back and commit what is left, then remove again. Force would delete the very work ` +
        `step 2 exists to preserve.\n` +
        `4. Confirm: git worktree list must no longer show ${impl.worktreePath}, and ${impl.branch} must still ` +
        `exist with your commit on it. Report worktreeRemoved accordingly — report it honestly as false if ` +
        `removal genuinely failed, so the Sweep phase can finish the job.\n\n` +
        `Handoff:\n${impl.handoff}`,
      { phase: 'Review & Fix', schema: REVIEW_SCHEMA, label: `review:${task.number}`, model: 'opus', effort: 'medium' }
    )

    if (!review) {
      throw new Error(
        `review agent for #${task.number} died after retries — the implementer's commit ${impl.commitSha} is ` +
          `safe on branch ${impl.branch}, but it is UNREVIEWED and worktree ${impl.worktreePath} is still live.`
      )
    }
    return { task, review }
  })

  results.forEach((r, i) => {
    const task = discovery.tasks[i]
    // Nothing in here may dereference an unchecked value: this handler runs outside the pool's
    // per-lane try/catch, so a TypeError here aborts the entire run — including work already committed.
    if (!r || r.error || !r.review) {
      failed.push({ number: task.number, title: task.title, reason: r?.error ?? 'agent returned null' })
      return
    }
    const { review } = r
    if (review.committed) {
      done.push({
        number: task.number,
        title: task.title,
        branch: review.branch ?? `afk/issue-${task.number}`,
        commitSha: review.commitSha,
        gateGreenSha: review.gateGreenSha,
        summary: review.summary,
        discrepancies: review.discrepancies,
        residualCommit: review.residualCommit,
        worktreeRemoved: review.worktreeRemoved !== false,
      })
      // Feeds the next round's Discover so this issue stops counting as a live blocker.
      delivered.push(task.number)
    }
    if (review.hitl?.triggered) {
      hitl.push({ number: task.number, title: task.title, reason: review.hitl.reason })
    }
  })
}

if (round === MAX_ROUNDS) log(`Hit the ${MAX_ROUNDS}-round safety cap — some issues may remain unprocessed.`)

// The fleet's exit invariant is "branches, no worktrees". The reviewers are asked to hold it, but an
// agent that dies mid-review never runs its cleanup — so verify it here rather than trusting it, and
// repair what's broken. This phase always runs, even when every lane failed.
phase('Sweep')
const sweep = worktrees.length
  ? await tryAgent(
      `Final cleanup for the fleet. These worktrees were created during this run:\n` +
        worktrees.map((w) => `- #${w.number}: ${w.path} on branch ${w.branch} (based on ${w.baseSha})`).join('\n') +
        `\n\nRun git worktree list from the primary checkout and reconcile against THAT LIST ONLY. Other ` +
        `worktrees this fleet did not create are common and may be long-lived — anything present in ` +
        `pre-flight's snapshot is somebody else's, so leave it completely alone. For each FLEET worktree ` +
        `that STILL EXISTS:\n` +
        `1. Inspect it: git -C <path> status --porcelain and git -C <path> log --oneline <base>..HEAD.\n` +
        `2. If anything is uncommitted or untracked, commit it onto that worktree's own branch as ` +
        `"chore(wip): unrecovered work from #<n>". Losing work is never an acceptable way to clean up, and ` +
        `the branch is where it belongs.\n` +
        `3. Remove the worktree: git worktree remove <path>. Never pass --force — if it refuses, step 2 is ` +
        `incomplete; go finish it and retry. Only if a path is already gone from disk but still listed should ` +
        `you use git worktree prune.\n` +
        `4. Never delete a branch, never merge, never push, never touch trunk or the primary checkout's ` +
        `working tree.\n\n` +
        `Finish with git worktree list and report exactly what remains. remainingPaths must list any worktree ` +
        `you could not dispose of, with the reason — report honestly rather than claiming a clean sweep.`,
      {
        schema: {
          type: 'object',
          properties: {
            swept: { type: 'array', items: { type: 'string' } },
            recoveredCommits: { type: 'array', items: { type: 'string' } },
            remainingPaths: { type: 'array', items: { type: 'string' } },
            notes: { type: 'string' },
          },
          required: ['swept', 'remainingPaths'],
        },
        label: 'sweep:worktrees',
      }
    )
  : { swept: [], remainingPaths: [], notes: 'no worktrees were created' }

const remaining = sweep?.remainingPaths ?? worktrees.map((w) => w.path)
if (!sweep) {
  log('Sweep agent died — worktrees may still be live. Run `git worktree list` and clean up by hand.')
} else if (remaining.length) {
  log(`Sweep could not dispose of ${remaining.length} worktree(s): ${remaining.join(', ')}`)
} else {
  log(`Sweep clean — ${worktrees.length} worktree(s) disposed, branches intact.`)
}

return {
  done,
  hitl,
  failed,
  roundsUsed: round,
  lanes: LANES,
  branches: worktrees.map((w) => ({ number: w.number, branch: w.branch })),
  sweep: { swept: sweep?.swept ?? [], recovered: sweep?.recoveredCommits ?? [], remaining, notes: sweep?.notes },
}
```

## Classify the failure before recovering

Three failures look identical from the outside — the run ends early and something is `null` — and they
want three different responses. Read `journal.jsonl` first and count.

| Shape                                                                    | Cause        | Response                            |
| ------------------------------------------------------------------------ | ------------ | ----------------------------------- |
| Many agents dead at once, mid-run, provider errors in the transcripts    | **overload** | resume with `retryAfterMs`          |
| One agent dead, the fleet carried on, other lanes finished after it      | **stall**    | resume if it died late, else reset  |
| The whole run gone, nothing after a point                               | **crash**    | recover residue first, then decide  |

**There is no wall-clock deadline — stop reaching for one.** The runtime's documented limits are 16
concurrent agents, 1000 agents per run, and the prompt-cache stagger. Duration is not among them, and
this project's own history bears that out: runs of 111 and 133 minutes completed normally, spawning
fresh agents at +84 and +125 minutes. An earlier version of this file blamed a "~1h cutoff" on two
consecutive runs that ended at ~58 minutes; measured from their transcripts they ran 58 and **68**
minutes, and across eleven runs the agents that never returned died at +1, +7, +12, +36, +56, +58 and
+125 minutes. That is not a deadline. It is noise, and it is uniform.

**What actually kills a lone agent is a stall.** `CLAUDE_ASYNC_AGENT_STALL_TIMEOUT_MS` defaults to
600000 — ten minutes — and its timer resets on every streaming progress event. An agent that emits
nothing for that long is aborted, marked failed, and its partial result surfaces to the parent; the
siblings never notice. That is precisely the shape this table's middle row describes, and it explains
why the abort arrives as a bare `AbortError` with no provider error behind it. Related but larger
knobs, in case a run is dying against them instead: `API_TIMEOUT_MS` (10 min per request) and
`API_FORCE_IDLE_TIMEOUT` (a 5-minute body-idle abort on non-direct providers).

**Whether to resume turns on start order, not on cause.** See the next section — replay stops at the
first unfinished agent and discards everything spawned after it. A stalled reviewer in the run's last
lane is worth resuming; a claim agent that died at +1 minute of a 30-minute run is not, because
resuming re-runs the fourteen agents that succeeded after it.

**When you reset instead, reset all three holds.** An issue abandoned mid-implement blocks its own
re-claim three ways: still **assigned** so Discover skips it, holding an **empty branch** so a
re-claim fails on the existing name, and holding a **live worktree** so the path is taken too.
Unassign, delete the zero-commit branch, let the Sweep or a manual `git worktree remove` take the
checkout, and comment on the issue that it was aborted before any code was written. The next run then
discovers it normally.

## Resuming after a partial failure

A fleet-wide API failure kills every in-flight agent at once, so the usual shape of a bad run is
"all implementations committed, all reviews dead." The commits are the durable artifact and they
survive — recover, don't restart:

1. **Read `journal.jsonl` in the run's transcript dir first.** It records each agent's actual return
   value, so it tells you which stages really completed. Don't infer it from the error, and don't
   assume a cached result is non-empty.
2. **Check every worktree's state** — `git -C <wt> status --porcelain` and `git -C <wt> log --oneline -1`.
   Both halves of the fleet can die dirty, and the two cases need opposite handling:
   - A **killed reviewer** leaves uncommitted fixes on top of a committed implementation. That partial
     work must be re-reviewed, never committed on trust; the review prompt already tells the resumed
     reviewer so.
   - A **killed implementer** leaves residue and an _empty branch_ — nothing committed at all. The
     implement call is about to re-run live into that dirty tree, and you cannot fix it by editing the
     implement prompt at resume time: that changes the key for the sibling lane's completed implement
     call too, re-running twenty minutes of finished work. So commit the residue as
     `chore(wip): recovered from a killed implementer` on its own branch before resuming. The re-run
     then starts from a clean tree with the prior progress on the branch, and squashes over it. The
     implement prompt tells it to distrust what it finds.
3. **Price the resume before you run it.** Two documented rules govern replay, and the second is the
   one that decides whether resuming is worth anything at all:
   - an agent still running when the run stopped is not saved, so it starts over;
   - **replay follows the order agents started, and cached results stop at the first agent that
     didn't finish — every agent started after that one re-runs, even though it completed.**

   A fleet is a fan-out, which is the worst case for that rule: lanes start their claims within
   seconds of each other, so an agent that dies early sits near the front of the start order and
   takes the whole run down with it on replay. Read `journal.jsonl` and find where the dead agent
   falls in start order first. Late — the last reviewer, the Sweep — resume and pay almost nothing.
   Early — a round-1 claim or implement — a "resume" re-runs the entire fleet live at full cost, and
   you are better off resetting that one issue and starting a fresh run, which at least rediscovers
   the frontier and skips the work already parked on branches.
4. **Edit the persisted script, then resume**: `Workflow({ scriptPath, resumeFromRunId })`. Keep
   surviving prompts byte-identical — the cache keys on `(prompt, opts)` in call order, so rewording
   a prompt invalidates that call and everything after it on top of the start-order rule above.
   Adding a wrapper around `agent()` is safe; changing the string it receives is not.
5. **Resume is same-session only.** Exiting Claude Code with a run in flight means the next session
   starts it fresh — there is no cache to come back to. If the session is ending, the branches are the
   only thing that carries the work forward, which is the whole reason every exit path commits.
6. **If the failure was rate/overload-driven, pass `retryAfterMs`** from whatever the provider asked
   for before resuming, and consider dropping `maxParallel` for the retry — four Opus reviewers
   starting within seconds of each other is itself part of the load.

## Notes on the design choices baked into this template

- **Nothing merges, so there is no shared branch and no ordering problem.** Each issue branches off
  the same trunk tip and stays there. That removes the whole class of races the epic-scoped sibling
  has to serialize around (two reviewers fast-forwarding the same feature branch), at the cost of
  handing the user N branches to integrate. Those branches may conflict with each other — the fleet
  cannot know, because no one ever tries the merge. Say so in the report rather than implying the
  branches are independently landable.
- **The constraint has to be stated in the reviewer prompt, not just the schema.** An Opus agent that
  has just fixed review findings will reach for `rebase`/`--ff-only` on its own, because that is what
  every other workflow in this repo asks for. The prohibition is spelled out as an explicit list, with
  the reason, because a bare "don't merge" reads as an oversight to be helpfully corrected.
- **The reviewer's effort is pinned, not inherited — `medium` is the default.** `opts.effort` defaults to
  the session's reasoning effort when omitted, which means the same script reviews at a different depth
  depending on whoever launched it: a fleet run is then not reproducible, and the one stage whose
  judgment the whole design leans on is the stage whose depth is least under the script's control.
  `model: 'opus'` is already pinned for exactly that reason; leaving `effort` floating undoes half of it.
  So state it. `medium` is the right default because the reviewer is mostly *driving a defined
  procedure* — `/code-review`'s two axes, one after the other — rather than reasoning
  open-endedly from scratch, and Opus at `medium` clears that bar comfortably.
  It is a **floor, not a ceiling**: raise it to `'xhigh'` or `'max'` for a backlog whose issues are
  security-sensitive, concurrency-heavy, or touching a core public API, where the adversarial read is
  the actual product. Raise it deliberately, though — and note that changing `effort` changes an
  `agent()` call's cache key, so adding it to a run you intend to `resumeFromRunId` re-runs every review
  live instead of replaying it.

- **The reviewer applies both axes itself.** `/code-review` spawns one sub-agent per axis, but an agent
  started by `agent()` has no `Agent` tool (seen on Claude Code 2.1.358), so the prompt says so rather
  than leave the reviewer to discover it. The review stays independent, since the reviewer did not
  write the diff; only the separation between the two axes is lost.
- **A hand-rolled pool, not `pipeline()`.** `pipeline()` runs every item concurrently up to
  Workflow's own cap (`min(16, cores-2)`), which would put 16 issues in flight — the opposite of a
  4-task limit. The pool keeps per-item stage chaining (claim → implement → review runs sequentially
  *within* a lane, exactly as a pipeline would) while bounding how many lanes exist. `Promise.all` over
  lane functions is fine here.
- **What the script runtime actually gives you, probed rather than assumed.** `Date.now()`,
  `new Date()` and `Math.random()` are rejected **twice** — a static scan refuses the script before it
  starts if the text merely contains them, and a runtime stub throws if you route around the scan via
  `globalThis.Date`. `performance` and `process` do not exist. `setTimeout` exists; **`setInterval`
  does not**, so the `pause` helper above is the only timing primitive, and a retry loop must not
  reach for an interval. `budget.spent()` works even when no `+Nk` budget was set (`budget.total` is
  `null` and `remaining()` is `Infinity`), which makes token spend the one always-available measure of
  how far a run has got. Elapsed wall clock *is* recoverable if you ever need it — awaiting `setTimeout`
  in a loop and counting ticks measures real time, verified accurate over a 2s probe — but with no
  duration limit to race there is nothing for a fleet to spend it on. Don't add a clock or a static
  task budget to beat a deadline that doesn't exist; `MAX_ROUNDS` and the dry-frontier check are the
  run's real termination conditions.
- **Agent count scales with the backlog.** Three agents per issue plus one discovery agent per round:
  a 6-issue run is ~19 agents, above the default "keep it under 15" guideline. That's inherent to
  draining a backlog, not an accident — mention the expected count when the frontier is large, and
  let the user cut it with a smaller `maxParallel` or a narrower label if they'd rather not.
- **Errors are captured per lane, not fatal — but only inside the lane.** A lane's `try/catch` turns a
  failed claim or a dead agent into a `failed` entry so the other lanes keep working. The result
  handler that runs *after* the pool has no such protection, and that asymmetry caused the first real
  incident with this template: a provider-side **529 overload killed five agents simultaneously** (all
  four Opus reviewers plus one claim) at the point where all four implementations were already
  committed. Because `agent()` returns `null` instead of throwing, the null review sailed out of the
  lane, and `review.committed` in the `forEach` threw a `TypeError` that aborted the whole run — losing
  the report for work that was sitting safely on disk. Hence two rules, both load-bearing: **null-check
  every stage inside the lane**, and **let nothing in the result handler dereference an unchecked
  value**. A dead agent must degrade one lane, never the fleet.
- **Back off; don't hammer.** `tryAgent` re-spawns a dead call up to three times with escalating waits
  from a 60s floor. A 529 means the provider is overloaded, so an immediate retry adds to the very load
  that caused the failure — and since the whole fleet dies together, every lane would retry in lockstep.
  The script can't read a `Retry-After` header (it never sees the HTTP response), so when the
  orchestrator observed one, it passes `retryAfterMs` and that becomes the floor. Retries reuse a
  byte-identical prompt so `resumeFromRunId` still matches the cache.
- **`park` and `land` are the two endpoints, and one word each is the point.** The prohibition list in
  the reviewer prompt ("do NOT merge, rebase, fast-forward, cherry-pick, push, or open a PR") stays,
  because a bare positive instruction gets helpfully corrected: an Opus agent that has just fixed review
  findings reaches for `--ff-only` on its own, since that is what every other workflow in a repo rewards.
  Naming the ban with its reason is a guardrail. But it belongs in the _prompt_, once — SKILL.md says
  `park` and moves on, and [LANDING.md](LANDING.md) holds the other endpoint. Restating the ban at
  three sites is how the rule got long enough to look negotiable.
- **An unclosed blocker starves its dependents, and the round loop hides it.** Discover filters on
  `blocked_by > 0` and nothing is ever closed, so a blocker's state never changes and its dependents can
  never enter the frontier. Left unhandled, the loop re-finds round 1's frontier, hits its dry-frontier
  branch, and reports "fleet done" over a backlog it silently dropped — observed live: a nine-issue
  label yielded a five-issue frontier, and the missing four only surfaced after their blockers were
  closed by hand. Hence the `delivered` array threaded into the Discover prompt each round.
- **`Refs`, not `Closes`.** Two reviewers in separate lanes independently noticed the implementer's
  `Closes #<n>` trailer and rewrote it, because that trailer closes the issue the moment it reaches the
  default branch. The same discovery twice is a rule missing from the implement prompt, not diligence
  to be admired.
- **Assignment is the concurrency guard; the label is the queue.** Discover excludes assigned issues,
  so an issue claimed in round 1 can't be re-claimed in round 2, and a human adding the label
  mid-run gets picked up by the next round. Dependency status is the ordering guard. Neither is a
  scheduler — both are filters at Discover time.
- **Worktree removed, branch kept, issue open.** These three are one decision: the commit is the
  durable artifact, so the checkout is disposable, the branch is not, and the issue can't be closed
  because nothing has landed. Removing a worktree requires it to be clean, which is exactly the check
  that no work is being discarded — hence the explicit ban on `--force`, which would silently throw
  away a reviewer's uncommitted fix.
- **"Branches, no worktrees" is an invariant, not an instruction.** Every exit path commits to the
  branch and disposes of the checkout — including HITL, where earlier versions of this template left
  the worktree "in place for a human". That was the wrong trade: a branch carries everything a human
  needs to resume, a stranded checkout carries the same content plus a cleanup chore, and the first
  real run ended with four live worktrees and one holding uncommitted review fixes. The two halves
  are what make it safe to always dispose: **nothing is discarded** (leftovers become a marked
  `chore(wip)` commit on the branch, surfaced in the report as unreviewed) and **nothing is forced**
  (a `remove` refusal means the commit step is incomplete, so the fix is to finish committing, never
  to force past it).
- **The Sweep phase verifies rather than trusts.** Cleanup delegated to the reviewer is cleanup that
  doesn't happen when the reviewer dies — precisely the observed failure. So every claim registers its
  worktree in `worktrees`, and a final deterministic phase reconciles that list against
  `git worktree list`, recovering any uncommitted work onto its branch before disposing. It runs even
  when every lane failed, since that's exactly when the most is left behind. It is also the one stage
  that must never delete a branch: the branches are the deliverable.
- **Every external input fails loud.** `args` is validated before a single agent spawns; the label's
  existence is confirmed before Discover returns anything; the claim stage refuses a protected branch
  and refuses to reuse an existing worktree. This is not defensive boilerplate — the sibling skill's
  first run hit exactly this, with `args` arriving JSON-stringified and six review agents responding
  to an unresolvable branch name by defaulting to `trunk`. A malformed input must stop the fleet, never
  be treated as "good enough, proceed".
