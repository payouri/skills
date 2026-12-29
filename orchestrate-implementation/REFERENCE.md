# Workflow script templates

Two scripts, run in that order with act 2 — `adversarial-code-review` — between them:

- **Workflow A — build**: discover → claim → implement → review → serial integrate, looped until dry.
- **Workflow B — repair**: triage → fix → serial integrate → discrepancy check → the same three for
  the gaps → epic comment.

Both integrate through the same **serial integration with a resolver**: each unit lands through
`/land-local` in its caller-driven mode, rebasing in its own worktree; a conflict goes to an Opus resolver
running `resolving-merge-conflicts`, and only an unresolvable verdict stalls the unit.

Contents: Shared preamble · Workflow A — build · Act 2 — the review, between the workflows ·
Workflow B — repair · Resuming after a partial failure · Notes on the design choices.

Both are written against the GitHub-native-sub-issues convention described in
`docs/agents/issue-tracker.md`; if the target repo's tracker file describes something else (checklist
fallback, a different CLI), change the prose inside the `agent()` prompts — the control flow stays
the same.

## Shared preamble

Both scripts open with the same normalizer, guards, and `tryAgent`. It is reproduced in each script
below rather than referenced, because a Workflow script must be self-contained.

`args` for both:

```json
{
  "epic": 42,
  "repo": "owner/repo",
  "repoPath": "/abs/path/to/this/runs/worktree",
  "featureBranch": "feature/epic-42",
  "baseBranch": "trunk",
  "baseSha": "9f2c1ab",
  "maxParallel": 4,
  "retryAfterMs": 60000,
  "landedStatus": "validated"
}
```

`landedStatus` is read by Workflow A only: the tracker status a sub-task moves to once it lands on
the feature branch, resolved in step 0. Leave it out when the tracker has no status between open and
closed, and each landed sub-task is closed instead.

`maxParallel` is the lane count: how many implementers or reviewers (Workflow A), or fixers (Workflow
B), are in flight at once, clamped to 1–8, default 4. Lower it when a previous run hit overload.

`repoPath` is **this run's own worktree**, created in step 0, where `featureBranch` is checked out and
stays checked out — the only place the integrator runs `git merge`, and never the primary clone,
whose HEAD belongs to the user and to any other orchestration sharing the repo. Workflow B
additionally takes `findings`. Add `retryAfterMs` when a previous run surfaced a `Retry-After`
header; it becomes the backoff floor.

**`baseBranch` is a name; `baseSha` is the fixed point.** The base branch is whatever this repo
integrates into — `trunk`, `main`, a release branch, a parent feature branch — resolved in step 0, and
used only to create the feature branch and to name things in prompts. Every *measurement* uses
`baseSha`, the SHA of `featureBranch` captured before the first sub-task landed. Two different failures
are closed by that split: a hardcoded `trunk` is simply wrong in a repo that calls it something else,
and *any* branch name as a fixed point silently re-scopes the review if the base moves mid-run —
someone lands on `main` while act 1 is building, and a `main...HEAD` diff quietly starts including or
excluding work the epic never touched. A SHA cannot drift.

> **Known issue — `args` may arrive JSON-stringified.** Observed repeatedly across separate projects
> and invocations (with and without `resumeFromRunId`): the object passed as `args` reaches the script
> as a _string_ holding its JSON. `args` is the only `Workflow` input with no declared type, so nothing
> enforces object-ness. The scripts normalize for this (parse-if-string, below) and hard-fail if the
> result is still incomplete — but if you see it recur, **skip `args` entirely and inline the config as
> literals** in the script instead:
>
> ```js
> const cfg = {
>   epic: 42, repo: 'owner/repo', repoPath: '/abs/path',
>   featureBranch: 'feature/epic-42', baseBranch: 'trunk', baseSha: '9f2c1ab', maxParallel: 4,
> }
> ```
>
> then destructure from `cfg` rather than `input`. Workflow persists a script per invocation and you
> iterate via `scriptPath` anyway, so a per-epic literal costs nothing in reusability. Keep the guard
> when you do this, but understand what it becomes: checked against literals it can no longer catch a
> transport failure — only a typo, which is still worth catching for the protected-branch case.

---

## Workflow A — build

```js
export const meta = {
  name: 'orchestrate-implementation-build',
  description: 'Claim, implement, review, and land open sub-tasks of an epic in parallel worktrees',
  phases: [
    { title: 'Discover' },
    { title: 'Claim' },
    { title: 'Implement' },
    { title: 'Review' },
    { title: 'Integrate' },
    { title: 'Resolve', model: 'opus' },
    { title: 'Final gate' },
  ],
}

const DISCOVERY_SCHEMA = {
  type: 'object',
  properties: {
    epicFound: { type: 'boolean' },
    subtasks: {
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
  required: ['epicFound', 'subtasks'],
}

const CLAIM_SCHEMA = {
  type: 'object',
  properties: {
    ok: { type: 'boolean' },
    worktreePath: { type: 'string' },
    branch: { type: 'string' },
    baseSha: { type: 'string', description: 'the commit the new branch was cut from' },
    reason: { type: 'string' },
  },
  required: ['ok'],
}

const IMPLEMENT_SCHEMA = {
  type: 'object',
  properties: {
    worktreePath: { type: 'string' },
    branch: { type: 'string' },
    status: { type: 'string', enum: ['committed', 'incomplete'] },
    commitSha: { type: 'string' },
    summary: { type: 'string', description: 'what was built and the key decisions — becomes the issue-close comment' },
    gateGreenSha: { type: 'string', description: "the commit the repo's full gate last ran green on; omit if it never did" },
  },
  required: ['worktreePath', 'branch', 'status', 'summary'],
}

const REVIEW_SCHEMA = {
  type: 'object',
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          axis: { type: 'string', enum: ['standards', 'spec', 'residue'] },
          location: { type: 'string' },
          claim: { type: 'string', description: 'the defect, with the rule or acceptance criterion it breaks' },
          fix: { type: 'string' },
        },
        required: ['axis', 'location', 'claim'],
      },
    },
  },
  required: ['findings'],
}

const REVIEW_FIX_SCHEMA = {
  ...IMPLEMENT_SCHEMA,
  properties: {
    ...IMPLEMENT_SCHEMA.properties,
    outcome: { type: 'string', description: 'per finding: fixed, or left with why' },
  },
  required: [...IMPLEMENT_SCHEMA.required, 'outcome'],
}

// The full gate on the assembled branch, after the last landing. Read-only.
const FINAL_GATE_SCHEMA = {
  type: 'object',
  properties: {
    status: { type: 'string', enum: ['green', 'red'] },
    sha: { type: 'string' },
    layers: { type: 'array', items: { type: 'string' } },
    reason: { type: 'string', description: 'on red: what failed' },
  },
  required: ['status', 'sha'],
}

// One /land-local call per unit, in its caller-driven mode. "conflict" leaves the rebase IN PROGRESS for the resolver.
const INTEGRATE_SCHEMA = {
  type: 'object',
  properties: {
    status: { type: 'string', enum: ['landed', 'conflict', 'targetBroken', 'red', 'residue', 'failed'] },
    commitSha: { type: 'string' },
    conflictPaths: { type: 'array', items: { type: 'string' } },
    preRebaseSha: { type: 'string', description: 'on conflict: the branch tip before the rebase, to resume with' },
    gate: { type: 'string', enum: ['none', 'scoped', 'full'], description: "on landed: the rung /land-local's §4 ran" },
    owedLayers: { type: 'array', items: { type: 'string' }, description: 'on landed: extra layers it left to the final gate' },
    reason: { type: 'string' },
  },
  required: ['status'],
}

const RESOLVE_SCHEMA = {
  type: 'object',
  properties: {
    verdict: { type: 'string', enum: ['resolved', 'unresolvable'] },
    tradeoffs: { type: 'string', description: 'each dropped intent and why, or "none"' },
    checks: { type: 'string', description: 'the checks that ran green on the resolved tree' },
    reason: { type: 'string', description: 'when unresolvable: the hunk, and which criterion it met' },
  },
  required: ['verdict'],
}

// `args` can arrive JSON-stringified instead of as an object (observed in practice — `args` is the
// one Workflow input with no declared type, so nothing enforces object-ness). On a string, EVERY
// property read yields undefined, which then interpolates into prompts as the literal text
// "undefined" — silent, not a TypeError. Normalize first, then fail fast on whatever's still missing.
let input
try {
  input = typeof args === 'string' ? JSON.parse(args) : args
} catch {
  throw new Error(
    `orchestrate-implementation got an args string it could not parse: ${String(args).slice(0, 200)}`
  )
}
const { epic, repo, repoPath, featureBranch, baseBranch, baseSha, maxParallel, retryAfterMs, landedStatus } = input ?? {}
const LANES = Math.max(1, Math.min(8, maxParallel || 4))
// The base branch may be called anything, so the protected set is "the usual names, plus whatever
// this repo actually integrates into". featureBranch must be neither.
const PROTECTED_BRANCHES = ['trunk', 'main', 'master', baseBranch].filter(Boolean)

// Said to every agent that runs checks. A worktree has no CLAUDE.local.md, and "full gate" alone sends an
// agent to the widest script in package.json even when the repo's instructions say to run less.
const GATE_RULE =
  `The repo decides what its gate is. Before running any check, read ~/.claude/skills/land-local/GATE.md and ` +
  `find the gate as it says: AGENTS.md and CLAUDE.md, then CLAUDE.local.md in the primary checkout (the first ` +
  `entry of git worktree list), since git ignores it and your worktree does not have it. Run what they specify, ` +
  `when and as often as they say. If they name a scoped command as the gate, "the full gate" means that command, ` +
  `and you do not run the whole suite.`

if (!epic || !repo || !repoPath || !featureBranch || !baseSha) {
  throw new Error(
    `orchestrate-implementation requires epic, repo, repoPath, featureBranch, baseSha — got ` +
      `${JSON.stringify(args)} (typeof ${typeof args}). Fix the Workflow call's args and retry; never let ` +
      `the fleet run against undefined targets.`
  )
}
if (PROTECTED_BRANCHES.includes(featureBranch)) {
  throw new Error(
    `featureBranch ("${featureBranch}") is a protected branch — sub-tasks must never land directly on it.`
  )
}
// Sub-task worktrees are siblings of the run's worktree. Agents handed "${repoPath}/../x" resolve the
// ".." themselves and sometimes land one level too high, so they get the literal absolute path.
const worktreeParent = repoPath.replace(/\/+$/, '').replace(/\/[^/]*$/, '')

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

// Bounded-concurrency pool: LANES lanes pull from one shared index, so at most LANES units are in
// flight and a lane refills the moment its unit finishes. pipeline() would instead run up to
// Workflow's own ~16 cap. A throw inside `run` is contained to that item as { error }.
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

// The resolver: a dedicated Opus agent that runs resolving-merge-conflicts on a rebase the integrator
// left stopped. `intent` names the replayed side for the skill's tie-breaker.
const resolvePrompt = ({ worktreePath, branch, intent, conflictPaths }) =>
  `A rebase of ${branch} onto ${featureBranch} stopped on a conflict in the worktree ${worktreePath}. ` +
  `Conflicted paths: ${(conflictPaths ?? []).join(', ') || 'see git status'}. Resolve it with the ` +
  `resolving-merge-conflicts skill — invoke it; if it is not invocable in this session, read its SKILL.md ` +
  `and follow it exactly. Work ONLY in ${worktreePath}; never touch ${repoPath} or ${featureBranch}.\n\n` +
  `The stated goal, for the skill's tie-breaker: land ${intent} on top of ${featureBranch} without ` +
  `undoing anything already landed there. The ${featureBranch} side is work this run already ` +
  `integrated — its commits reference the issues they close; read those issues as that side's intent. ` +
  `The replayed side is ${intent}.\n\n` +
  `The skill assumes the operation must finish. Here escalation exists, so JUDGE each hunk first. The ` +
  `conflict is UNRESOLVABLE when any hunk meets one of these:\n` +
  `- the two intents are incompatible and the stated goal cannot break the tie, because either choice ` +
  `drops behaviour an issue explicitly requires;\n` +
  `- carrying both intents needs new behaviour, beyond the mechanical glue the skill allows;\n` +
  `- the repo's checks cannot go green on the resolved tree without inventing behaviour;\n` +
  `- the hunk is security-sensitive or destructive code, where a wrong resolution would be silent.\n` +
  `If unresolvable: git -C ${worktreePath} rebase --abort, and return verdict="unresolvable" naming the ` +
  `hunk and the criterion it met. Otherwise carry the skill through to its end — every hunk resolved, ` +
  `checks green, GIT_EDITOR=true git rebase --continue, the branch still ONE commit with the trade-off ` +
  `notes in its message — and return verdict="resolved" with the trade-offs and the checks that ran.\n\n${GATE_RULE}`

// What every agent that commits to a sub-task branch is told about its exit, and the check on it. An
// agent can return a tidy result with nothing committed, so its status is not taken alone: the SHA must
// also differ from the commit the branch was cut from. That is claim.baseSha, not the run's baseSha,
// which is only right until the first round lands.
const EXIT_STATUS =
  `Return status="committed" only when the branch holds your work as ONE commit and git status ` +
  `--porcelain is empty. Otherwise return status="incomplete" and say in the summary what is left.`
const sameSha = (a, b) => Boolean(a && b) && (a.startsWith(b) || b.startsWith(a))
const uncommitted = (r, cutFrom) =>
  r?.status !== 'committed' || !r.commitSha || sameSha(r.commitSha, cutFrom) || sameSha(r.commitSha, baseSha)

const landed = []
const hitl = []
const failed = []
const resolved = []
let round = 0
const MAX_ROUNDS = 20

while (round < MAX_ROUNDS) {
  round++
  phase('Discover')
  const discovery = await tryAgent(
    `Repo ${repo}. First confirm epic #${epic} exists and is open (gh issue view ${epic}). If it ` +
      `does not exist, or you cannot confirm it, set epicFound=false and return an empty subtasks array — do ` +
      `NOT substitute a similar-looking issue from a different epic. If confirmed, read ` +
      `docs/agents/issue-tracker.md if it exists and follow its child-discovery and blocking conventions ` +
      `(e.g. its "frontier query" recipe) exactly. If it doesn't exist, use plain gh: children of epic ` +
      `#${epic} are issues linked via gh's native sub-issue API, or failing that issues whose body ` +
      `contains "Part of #${epic}"; an issue is blocked if it has an open native issue dependency (gh api ` +
      `.../issues/<n> — check issue_dependencies_summary.blocked_by > 0) or an open issue referenced in a ` +
      `"Blocked by:" line in its body. ` +
      (landedStatus
        ? `A child whose status is "${landedStatus}" has already landed on ${featureBranch}: it counts as ` +
          `done, both as a candidate and as a blocker. `
        : '') +
      `Return only children that are open, unblocked, and unassigned (an ` +
      `assignee means another round's pipeline already has it in flight — skip it, don't re-claim it). For ` +
      `each, estimate complexity from its title/body alone — "standard" if it touches a core public API, ` +
      `unsafe code, an ADR-covered area, or a wide file footprint; "simple" otherwise. Do not rely on labels ` +
      `for this estimate. Return the frontier only, not the whole epic.`,
    { schema: DISCOVERY_SCHEMA, label: `discover:round-${round}` }
  )

  if (!discovery) {
    log(`Round ${round}: discovery agent died even after retries — stopping the loop, keeping what already landed.`)
    break
  }

  if (!discovery.epicFound) {
    throw new Error(`Discover could not confirm epic #${epic} exists in ${repo} — stopping before claiming anything.`)
  }

  if (!discovery.subtasks.length) {
    log(round === 1 ? 'No open, unblocked sub-tasks found.' : 'No more eligible sub-tasks — fleet is dry.')
    break
  }

  // claim → implement → finish if nothing was committed, LANES at a time.
  log(`Round ${round}: ${discovery.subtasks.length} sub-task(s), ${LANES} lane(s) in flight at a time.`)
  const built = await pool(discovery.subtasks, LANES, async (task) => {
    const claim = await tryAgent(
      `Claim GitHub issue #${task.number} in ${repo}: gh issue edit ${task.number} --add-assignee @me. ` +
        `Then confirm branch "${featureBranch}" actually exists locally (git -C ${repoPath} rev-parse ` +
        `--verify ${featureBranch}). If it does not exist, set ok=false with a reason and stop there — do ` +
        `NOT fall back to ${PROTECTED_BRANCHES.join('/')}, or any invented branch name, no matter how ` +
        `plausible it looks. If it exists, create a git worktree for this sub-task at exactly ${worktreeParent}/wt-subtask-${task.number} ` +
        `on new branch subtask-${task.number} based on ${featureBranch}, set ok=true, and return the ` +
        `worktree path, the branch name, and baseSha (git rev-parse HEAD in the new worktree).\n\n` +
        `If that path already exists on disk, a previous run died there. You are authorized to clear it, ` +
        `but ONLY when both hold: it is NOT registered in "git worktree list", AND it holds nothing but ` +
        `regenerable build output (node_modules, .vite, dist, target, build caches). Check with ` +
        `"find <path> -type f | head -50" before you touch it. Anything that could be source or ` +
        `uncommitted work — any tracked file type, any .git — is an escalation rather than a cleanup: ` +
        `set ok=false naming what you found, and let a human look. Keep the path derived from the issue ` +
        `number whatever happens; a second location for one sub-task is how two worktrees end up ` +
        `half-implementing it.`,
      { phase: 'Claim', schema: CLAIM_SCHEMA, label: `claim:${task.number}` }
    )
    // Null-check every stage: `agent()` returns null on a dead subagent, and `claim.ok` on a null
    // would be a TypeError. A throw here is contained — pool() turns it into { error } for this item —
    // so this degrades one sub-task, not the fleet.
    if (!claim) {
      throw new Error(`claim agent for #${task.number} died after retries — nothing claimed, no worktree created`)
    }
    if (!claim.ok) {
      throw new Error(`claim failed for #${task.number}: ${claim.reason ?? 'unknown reason'} — skipping implement`)
    }
    const impl = await tryAgent(
      `Implement ONE sub-task with the implement skill, in its caller-driven mode (its "When a caller ` +
        `drives it" section). It answers only to a person typing its name, so read ` +
        `~/.claude/skills/implement/SKILL.md and follow it exactly.\n\n` +
        `- worktree: ${claim.worktreePath}\n- branch: ${claim.branch}\n` +
        `- spec: sub-task #${task.number}: ${task.title}\n\n${task.body}\n\n` +
        `- §3 review: OFF. A separate reviewer agent handles it.\n\n` +
        `Do NOT invoke /adversarial-code-review — ` +
        `the whole feature branch is red-teamed once, later, by a fleet that did not write any of it. ` +
        `Do NOT merge anything, do NOT touch ${featureBranch}, and do NOT close or comment on the issue — ` +
        `a serial integrator does all of that after you finish. ` +
        `Return what the skill's "Done when" names: the commit SHA and the summary. ${EXIT_STATUS} Also ` +
        `return gateGreenSha: the commit the repo's full gate (the one its docs run before calling work ` +
        `done) last exited 0 on, read from its exit status, never from piped output. Omit it if it never did. ${GATE_RULE}`,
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
          `${claim.branch}) is left in place, possibly dirty, and the issue stays assigned`
      )
    }
    if (!uncommitted(impl, claim.baseSha)) return { ...impl, cutFrom: claim.baseSha }

    log(`#${task.number}: the implementer returned with nothing committed — handing its worktree to a finisher.`)
    const finished = await tryAgent(
      `Finish ONE sub-task whose implementer stopped before committing. Its work is an unreviewed draft ` +
        `in the worktree: read every hunk against the spec, keep what is right, rework the rest, and do ` +
        `what is missing. Read ~/.claude/skills/implement/SKILL.md and follow its caller-driven mode from ` +
        `where the work stands.\n\n` +
        `- worktree: ${claim.worktreePath}\n- branch: ${claim.branch}\n` +
        `- spec: sub-task #${task.number}: ${task.title}\n\n${task.body}\n\n` +
        `- §3 review: OFF. A separate reviewer agent handles it.\n\n` +
        `Do NOT merge anything, do NOT touch ${featureBranch}, and do NOT close or comment on the issue. ` +
        `${EXIT_STATUS} Return gateGreenSha, the commit the repo's full gate last exited 0 on, or omit it ` +
        `if it never did. ${GATE_RULE}\n\nThe implementer's report:\n${impl.summary}`,
      { phase: 'Implement', schema: IMPLEMENT_SCHEMA, label: `finish:${task.number}`, model: 'opus', effort: 'medium' }
    )
    if (uncommitted(finished, claim.baseSha)) {
      throw new Error(
        `nothing committed for #${task.number}, even after a finisher — its work is uncommitted in ` +
          `${claim.worktreePath} (branch ${claim.branch}), and the issue stays assigned`
      )
    }
    return { ...finished, cutFrom: claim.baseSha, model: 'opus' }
  })

  // Barrier is REQUIRED here: integration is serial by design, so it needs the full set of finished
  // branches before it can order them. Pair with the UNFILTERED index — pool() returns one slot per
  // input item, so filtering before pairing shifts every later result onto the wrong sub-task.
  const ready = []
  built.forEach((impl, i) => {
    const task = discovery.subtasks[i]
    if (!impl || impl.error) {
      failed.push({ number: task.number, title: task.title, reason: impl?.error ?? 'claim or implement died — see the log' })
      return
    }
    ready.push({ ...task, ...impl })
  })

  if (!ready.length) {
    log(`Round ${round}: nothing implemented successfully — skipping integration.`)
    continue
  }

  // Independent review, spawned from HERE because an agent() has no Agent tool: an implementer told to
  // run /code-review can only review its own diff inline. `review` is set to the bad outcome before each
  // call, so a reviewer or fixer that dies leaves a record instead of a silence.
  phase('Review')
  await pool(ready, LANES, async (r) => {
    r.review = 'Did NOT run: the reviewer agent died.'
    const review = await tryAgent(
      `Review ONE sub-task's diff. You did not write it: git -C ${r.worktreePath} diff ` +
        `${featureBranch}...${r.branch}. Read ~/.claude/skills/code-review/SKILL.md and apply both its axes ` +
        `yourself, one after the other, since you cannot spawn its sub-agents: Standards (the repo's ` +
        `documented standards, plus the skill's smell baseline) and Spec (each acceptance criterion ` +
        `below, checked in the code and its tests). Change nothing. Report only defects worth a change, ` +
        `each at a path:line; an empty list is a good answer. If git status --porcelain is not empty in ` +
        `that worktree, report the leftover files as a "residue" finding.\n\n` +
        `Sub-task #${r.number}: ${r.title}\n\n${r.body}`,
      { phase: 'Review', schema: REVIEW_SCHEMA, label: `review:${r.number}`, model: 'opus', effort: 'medium' }
    )
    if (!review) return
    if (!review.findings.length) {
      r.review = 'No findings.'
      return
    }
    const list = review.findings
      .map((f) => `- [${f.axis}] ${f.location}: ${f.claim}${f.fix ? ` Suggested fix: ${f.fix}` : ''}`)
      .join('\n')
    r.review = `Found, and NOT fixed because no fix was committed:\n${list}`
    const fix = await tryAgent(
      `An independent reviewer raised the findings below on sub-task #${r.number} (${r.title}) of ${repo}. ` +
        `Work only in ${r.worktreePath}, on branch ${r.branch}. Confirm each one in the code first. Fix the ` +
        `real ones, with a test where the repo tests that area, and leave a wrong one alone, saying why. ` +
        `Then run the repo's full gate and amend, so the branch stays ONE commit. If no finding is real, ` +
        `change nothing and return the commit as it stands.\n\n` +
        `Do NOT merge anything, do NOT touch ${featureBranch}, and do NOT close or comment on the issue. ` +
        `${EXIT_STATUS} Return the summary below, updated for what you changed, and gateGreenSha, the ` +
        `commit the full gate last exited 0 on, or omit it if it never did. ${GATE_RULE}\n\n` +
        `Findings:\n${list}\n\nSub-task:\n${r.body}\n\nSummary so far:\n${r.summary}`,
      { phase: 'Review', schema: REVIEW_FIX_SCHEMA, label: `review-fix:${r.number}`, model: 'sonnet' }
    )
    if (uncommitted(fix, r.cutFrom)) return
    r.commitSha = fix.commitSha
    r.summary = fix.summary
    r.gateGreenSha = fix.gateGreenSha ?? r.gateGreenSha
    r.review = `Found:\n${list}\n\nOutcome: ${fix.outcome}`
  })

  // Serial integration, one agent per sub-task. The rebase runs in the sub-task's OWN worktree, so a
  // conflict stops there and the run's worktree never holds a half-finished rebase. Nothing in this
  // loop may dereference an unchecked value: it runs outside pool()'s containment, so a TypeError
  // aborts the whole run — including work already merged.
  phase('Integrate')
  const integratePrompt = (r, resumeSha) =>
    `Land ONE sub-task branch onto ${featureBranch} with the land-local skill, in its caller-driven mode ` +
    `(its "When a caller drives it" section): read ~/.claude/skills/land-local/SKILL.md and follow it ` +
    `exactly. You are the only agent writing to ${featureBranch} right now.\n\n` +
    `First, before the skill: if the worktree has uncommitted changes, or the branch has no commit beyond ` +
    `${featureBranch}, return status="failed" saying which. Land nothing, close nothing, remove nothing.\n\n` +
    `- branch: ${r.branch}\n- worktree: ${r.worktreePath}\n- base: ${featureBranch} (local; rebase onto ` +
    `it, never onto origin)\n- checkout: ${repoPath} — where ${featureBranch} is checked out. It is not ` +
    `the primary clone; fast-forward HERE and nowhere else.\n- issue: #${r.number} — ` +
    (landedStatus
      ? `on land, move it to status "${landedStatus}" (the skill's §6: the caller names the status), ` +
        `per docs/agents/issue-tracker.md; do NOT close it — "${landedStatus}" says it is validated on ` +
        `${featureBranch} but not yet on trunk. `
      : `CLOSE it on land, even though the base is not trunk: this tracker has no status between open ` +
        `and closed, and it unblocks dependents on close. `) +
    `Comment first with the commit link, and the summary and review below.\n\n` +
    (resumeSha
      ? `A resolver already finished this branch's conflicted rebase. RESUME at the skill's §4 with ` +
        `pre-rebase SHA ${resumeSha}.\n\n`
      : r.gateGreenSha
        ? `- greenSha: ${r.gateGreenSha} — the last green full gate on this work.\n`
        : '') +
    `- fullGateOwed: true — this run gates ${featureBranch} in full, every layer included, once all ` +
    `sub-tasks have landed.\n\n` +
    `The ONLY valid base is the exact branch "${featureBranch}" — never ${PROTECTED_BRANCHES.join('/')}, ` +
    `never an invented fallback, never a "git checkout" to make HEAD match. Map the skill's outcome to ` +
    `status: landed (with the base's new tip as commitSha, the gate rung, and owedLayers), conflict (with ` +
    `conflictPaths and preRebaseSha — leave the rebase in progress for the resolver), targetBroken, red, ` +
    `or residue (with what failed as reason). Never push and never open a PR.\n\nsummary: ${r.summary}\nindependent review: ${r.review}`
  const stall = (r, reason) =>
    tryAgent(
      `Sub-task #${r.number} in ${repo} did not land on ${featureBranch}: ${reason}\n\n` +
        `If git -C ${r.worktreePath} status shows a rebase in progress, run git -C ${r.worktreePath} rebase ` +
        `--abort first. Then comment on issue #${r.number} saying it did not land, naming the branch ` +
        `${r.branch}, the worktree ${r.worktreePath} its work is sitting in, and the reason above. Leave the ` +
        `issue OPEN and assigned — the comment is what tells a later reader it is stalled, not in progress.`,
      { phase: 'Integrate', label: `stall:${r.number}`, model: 'haiku' }
    )

  for (const [i, r] of ready.entries()) {
    const first = await tryAgent(integratePrompt(r), {
      phase: 'Integrate', schema: INTEGRATE_SCHEMA, label: `integrate:${r.number}`, model: 'sonnet',
    })
    let outcome = first
    let resolution = null
    if (first?.status === 'conflict') {
      resolution = await tryAgent(
        resolvePrompt({ ...r, intent: `sub-task #${r.number} "${r.title}"`, conflictPaths: first.conflictPaths }),
        { phase: 'Resolve', schema: RESOLVE_SCHEMA, label: `resolve:${r.number}`, model: 'opus', effort: 'medium' }
      )
      outcome =
        resolution?.verdict === 'resolved'
          ? await tryAgent(integratePrompt(r, first.preRebaseSha), {
              phase: 'Integrate', schema: INTEGRATE_SCHEMA, label: `integrate:${r.number}:resolved`, model: 'sonnet',
            })
          : { status: 'unresolvable', reason: resolution?.reason ?? 'the resolver agent died before a verdict' }
    }

    if (outcome?.status === 'landed') {
      landed.push({
        number: r.number,
        title: r.title,
        summary: r.summary,
        commitSha: outcome.commitSha,
        review: r.review,
        model: r.model ?? (r.estimatedComplexity === 'simple' ? 'haiku' : 'sonnet'),
        gate: outcome.gate ?? 'full',
        owedLayers: outcome.owedLayers ?? [],
      })
      if (resolution) resolved.push({ number: r.number, title: r.title, tradeoffs: resolution.tradeoffs ?? 'none' })
      continue
    }
    if (outcome?.status === 'targetBroken') {
      // The merge target itself is wrong: stop the round, and name every sub-task it strands.
      for (const s of ready.slice(i)) {
        hitl.push({ number: s.number, title: s.title, reason: `${featureBranch} missing or not checked out at ${repoPath} — nothing merged` })
      }
      break
    }
    const reason =
      outcome?.status === 'unresolvable'
        ? `conflict judged unresolvable — ${outcome.reason}`
        : `integration ${outcome ? `${outcome.status}: ${outcome.reason ?? 'no reason given'}` : 'agent died'} — commit ${r.commitSha} is safe on branch ${r.branch}`
    await stall(r, reason)
    hitl.push({ number: r.number, title: r.title, reason })
  }
}

if (round === MAX_ROUNDS) log(`Hit the ${MAX_ROUNDS}-round safety cap — some sub-tasks may remain undiscovered.`)

// The full gate every integrator was told it owed (fullGateOwed): once, on the assembled branch, with
// every extra layer the repo's docs attach to the epic's diff. Scoped landings borrowed against it.
let finalGate = { status: 'skipped', reason: 'nothing landed' }
if (landed.length) {
  phase('Final gate')
  const owed = [...new Set(landed.flatMap((l) => l.owedLayers ?? []))]
  finalGate =
    (await tryAgent(
      `Run the full validation gate of the repo at ${repoPath}, on the tip of ${featureBranch} as it ` +
        `stands. ${GATE_RULE} Find the repo's rule for extra layers there too, then run ` +
        `the full gate plus every layer that rule attaches to the ` +
        `files in git diff ${baseSha}...HEAD` +
        (owed.length ? `, at least these, which earlier landings deferred: ${owed.join(', ')}` : '') +
        `. Read each run's exit status, never piped output. Change nothing: no fix, no commit, no checkout, ` +
        `no reset. Return status green or red, the SHA you gated, the layers you ran, and on red what failed.`,
      { phase: 'Final gate', schema: FINAL_GATE_SCHEMA, label: 'final-gate', model: 'sonnet' }
    )) ?? { status: 'died', reason: 'the final-gate agent died after retries' }
  if (finalGate.status !== 'green') log(`Final gate on ${featureBranch}: ${finalGate.status} — ${finalGate.reason ?? ''}`)
}

return { landed, hitl, failed, resolved, finalGate, roundsUsed: round }
```

---

## Act 2 — the review, between the workflows

Not a script, and not a `/` call. It is `adversarial-code-review` in its caller-driven mode, with
the inputs [SKILL.md](SKILL.md) § 2 lists. The one piece this skill owns is the Spec rulebook.

The Spec rulebook string, from the epic's body fetched fresh from the tracker:

```
The spec for this branch is epic #<epic>. Each sub-issue's own acceptance criteria were already
checked against its diff by an independent reviewer, so attack the gap between the EPIC's
criteria and the diff — an epic AC that no code satisfies is a Spec defect even when every
sub-issue closed. Sub-issue #<c> went unreviewed: check its own criteria too.

## Epic #<epic>: <title>
<body and acceptance criteria>

Sub-issues #<a>, #<b> did NOT land and are tracked separately as escalations. An epic criterion
unmet only because one of them stalled is not a Spec defect — do not report it.
```

Drop the unreviewed sentence when no `landed[].review` says the review did not run.

Fetch the epic from the tracker; never substitute act 1's `summary` or `review` fields. They are
the authors' account of their own work, agree with the code by construction, and are exactly what
the lens exists to check.

Pass its full flat list to Workflow B as `findings`. Workflow B repairs the `CONFIRMED` and
`PLAUSIBLE` ones and tallies the rest.

---

## Workflow B — repair

`args` is the shared preamble's object plus `findings` and `build`:

```json
{
  "findings": [
    {
      "lens": "Bugs",
      "id": "off-by-one-cursor",
      "claim": "…",
      "location": "src/cursor.rs:88",
      "hunk": "…",
      "failureScenario": "…",
      "severity": "blocker",
      "fix": "…",
      "verdict": "CONFIRMED",
      "verdictReason": "…"
    }
  ],
  "build": { "landed": [], "hitl": [], "failed": [], "finalGate": { "status": "green", "sha": "…" }, "roundsUsed": 2 }
}
```

**Pass every finding act 2 produced — `REFUTED` and `UNJUDGED` included, not just the repairable
ones.** The script filters for what to fix; it needs the rest to compute the per-lens tally the epic
comment reports. A tally that omits the refuted claims reads as though the review found less than it
did, which is the opposite of what the audit trail is for.

**`build` is Workflow A's return value, verbatim.** Act 3 writes the merge-readiness comment on the
epic, and a merger's blockers include act 1's — a sub-task that never landed because its rebase
conflicted matters more to them than a minor smell act 3 already fixed. The orchestrator is the only
thing holding both halves, so it hands act 1's result to act 3 rather than each act reporting its own
fragment. Pass `{}` if act 1 was skipped.

```js
export const meta = {
  name: 'orchestrate-implementation-repair',
  description: 'Fix every non-refuted review finding, check the branch against the epic, fix the gaps, then report to the epic',
  phases: [
    { title: 'Triage' },
    { title: 'Fix' },
    { title: 'Integrate fixes' },
    { title: 'Resolve', model: 'opus' },
    { title: 'Discrepancy check' },
    { title: 'Triage gaps' },
    { title: 'Fix gaps' },
    { title: 'Integrate gap fixes' },
    { title: 'Report to epic' },
  ],
}

const TRIAGE_SCHEMA = {
  type: 'object',
  properties: {
    groups: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          key: { type: 'string', description: 'echo back the group key you were given' },
          tier: { type: 'string', enum: ['trivial', 'moderate', 'intricate'] },
          reason: { type: 'string' },
        },
        required: ['key', 'tier'],
      },
    },
  },
  required: ['groups'],
}

const FIX_SCHEMA = {
  type: 'object',
  properties: {
    branch: { type: 'string' },
    worktreePath: { type: 'string' },
    commitSha: { type: 'string' },
    gateGreenSha: { type: 'string', description: "the commit the repo's full gate last ran green on; omit if it never did" },
    fixed: { type: 'array', items: { type: 'string' }, description: 'item ids actually fixed' },
    skipped: {
      type: 'array',
      items: {
        type: 'object',
        properties: { id: { type: 'string' }, reason: { type: 'string' } },
        required: ['id', 'reason'],
      },
    },
    hitl: {
      type: 'object',
      properties: { triggered: { type: 'boolean' }, reason: { type: 'string' } },
      required: ['triggered'],
    },
  },
  required: ['branch', 'fixed', 'skipped', 'hitl'],
}

// One /land-local call per fix branch, in its caller-driven mode. "conflict" leaves the rebase IN PROGRESS for the resolver.
const INTEGRATE_SCHEMA = {
  type: 'object',
  properties: {
    status: { type: 'string', enum: ['landed', 'empty', 'conflict', 'targetBroken', 'red', 'residue', 'failed'] },
    commitSha: { type: 'string' },
    conflictPaths: { type: 'array', items: { type: 'string' } },
    preRebaseSha: { type: 'string', description: 'on conflict: the branch tip before the rebase, to resume with' },
    gate: { type: 'string', enum: ['none', 'scoped', 'full'], description: "on landed: the rung /land-local's §4 ran" },
    owedLayers: { type: 'array', items: { type: 'string' }, description: 'on landed: extra layers it left to the final gate' },
    reason: { type: 'string' },
  },
  required: ['status'],
}

const RESOLVE_SCHEMA = {
  type: 'object',
  properties: {
    verdict: { type: 'string', enum: ['resolved', 'unresolvable'] },
    tradeoffs: { type: 'string', description: 'each dropped intent and why, or "none"' },
    checks: { type: 'string', description: 'the checks that ran green on the resolved tree' },
    reason: { type: 'string', description: 'when unresolvable: the hunk, and which criterion it met' },
  },
  required: ['verdict'],
}

const DISCREPANCY_SCHEMA = {
  type: 'object',
  properties: {
    summary: { type: 'string', description: 'one paragraph: does what landed deliver the epic?' },
    items: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string', description: 'short kebab-case slug, unique in this list' },
          kind: { type: 'string', enum: ['undelivered', 'unasked', 'intent-missed'] },
          scope: { type: 'string', enum: ['gap', 'new-work'] },
          claim: { type: 'string', description: 'the epic says X; the branch does Y' },
          location: { type: 'string', description: 'path:line where the fix belongs, or "n/a"' },
          fix: { type: 'string', description: 'for a gap: the smallest change that closes it' },
          reason: { type: 'string', description: 'why this scope' },
        },
        required: ['id', 'kind', 'scope', 'claim', 'location'],
      },
    },
  },
  required: ['summary', 'items'],
}

let input
try {
  input = typeof args === 'string' ? JSON.parse(args) : args
} catch {
  throw new Error(`orchestrate-implementation repair got an args string it could not parse: ${String(args).slice(0, 200)}`)
}
const { epic, repo, repoPath, featureBranch, baseBranch, baseSha, findings, build, maxParallel, retryAfterMs } = input ?? {}
const LANES = Math.max(1, Math.min(8, maxParallel || 4))
const PROTECTED_BRANCHES = ['trunk', 'main', 'master', baseBranch].filter(Boolean)

// Said to every agent that runs checks. A worktree has no CLAUDE.local.md, and "full gate" alone sends an
// agent to the widest script in package.json even when the repo's instructions say to run less.
const GATE_RULE =
  `The repo decides what its gate is. Before running any check, read ~/.claude/skills/land-local/GATE.md and ` +
  `find the gate as it says: AGENTS.md and CLAUDE.md, then CLAUDE.local.md in the primary checkout (the first ` +
  `entry of git worktree list), since git ignores it and your worktree does not have it. Run what they specify, ` +
  `when and as often as they say. If they name a scoped command as the gate, "the full gate" means that command, ` +
  `and you do not run the whole suite.`

if (!epic || !repo || !repoPath || !featureBranch || !baseSha || !Array.isArray(findings)) {
  throw new Error(
    `repair requires epic, repo, repoPath, featureBranch, baseSha, findings[] — got ${JSON.stringify(args)} (typeof ${typeof args}).`
  )
}
if (PROTECTED_BRANCHES.includes(featureBranch)) {
  throw new Error(`featureBranch ("${featureBranch}") is a protected branch — fixes must never land directly on it.`)
}
// Fix worktrees are siblings of the run's worktree, handed over as a literal absolute path: see Workflow A.
const worktreeParent = repoPath.replace(/\/+$/, '').replace(/\/[^/]*$/, '')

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

// Bounded-concurrency pool — see Workflow A. At most LANES fixers are in flight at once.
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

// The resolver — identical to Workflow A's.
const resolvePrompt = ({ worktreePath, branch, intent, conflictPaths }) =>
  `A rebase of ${branch} onto ${featureBranch} stopped on a conflict in the worktree ${worktreePath}. ` +
  `Conflicted paths: ${(conflictPaths ?? []).join(', ') || 'see git status'}. Resolve it with the ` +
  `resolving-merge-conflicts skill — invoke it; if it is not invocable in this session, read its SKILL.md ` +
  `and follow it exactly. Work ONLY in ${worktreePath}; never touch ${repoPath} or ${featureBranch}.\n\n` +
  `The stated goal, for the skill's tie-breaker: land ${intent} on top of ${featureBranch} without ` +
  `undoing anything already landed there. The ${featureBranch} side is work this run already ` +
  `integrated — its commits reference the issues they close; read those issues as that side's intent. ` +
  `The replayed side is ${intent}.\n\n` +
  `The skill assumes the operation must finish. Here escalation exists, so JUDGE each hunk first. The ` +
  `conflict is UNRESOLVABLE when any hunk meets one of these:\n` +
  `- the two intents are incompatible and the stated goal cannot break the tie, because either choice ` +
  `drops behaviour an issue explicitly requires;\n` +
  `- carrying both intents needs new behaviour, beyond the mechanical glue the skill allows;\n` +
  `- the repo's checks cannot go green on the resolved tree without inventing behaviour;\n` +
  `- the hunk is security-sensitive or destructive code, where a wrong resolution would be silent.\n` +
  `If unresolvable: git -C ${worktreePath} rebase --abort, and return verdict="unresolvable" naming the ` +
  `hunk and the criterion it met. Otherwise carry the skill through to its end — every hunk resolved, ` +
  `checks green, GIT_EDITOR=true git rebase --continue, the branch still ONE commit with the trade-off ` +
  `notes in its message — and return verdict="resolved" with the trade-offs and the checks that ran.\n\n${GATE_RULE}`

// Only CONFIRMED and PLAUSIBLE are repaired. REFUTED is dead. UNJUDGED means the refuter died before
// verdicting it — nothing has vetted the claim, so it is reported to the human, never handed to a
// fixer who would take it on faith.
const repairable = findings.filter((f) => f?.verdict === 'CONFIRMED' || f?.verdict === 'PLAUSIBLE')
const unjudged = findings.filter((f) => f?.verdict === 'UNJUDGED')
if (unjudged.length) log(`${unjudged.length} UNJUDGED finding(s) reported, not fixed — their refuter never verdicted them.`)

const renderItems = (items) =>
  items
    .map(
      (f) =>
        `- id: ${f.id} · lens: ${f.lens} · verdict: ${f.verdict} · severity: ${f.severity}\n` +
        `  claim: ${f.claim}\n  at: ${f.location}\n  fails when: ${f.failureScenario}\n` +
        `  suggested fix: ${f.fix}\n  reviewer said: ${f.verdictReason ?? ''}`
    )
    .join('\n')

const TIER_MODEL = { trivial: 'haiku', moderate: 'sonnet', intricate: 'opus' }

// One repair round: group by file → triage fix complexity → fix across LANES → integrate serially,
// with the resolver on every conflict. Run twice: on the review's findings, then on the epic's gaps.
async function repairRound(items, cfg) {
  const out = { fixed: [], skipped: [], hitl: [], failed: [], resolved: [] }

  // Group by file. Two fixers editing the same file in different worktrees produce two commits that
  // conflict at integration time, so the file is the unit of concurrency, not the item.
  const byFile = new Map()
  for (const f of items) {
    const file = String(f.location ?? 'unknown').split(':')[0]
    if (!byFile.has(file)) byFile.set(file, [])
    byFile.get(file).push(f)
  }
  const groups = [...byFile.entries()].map(([file, list], i) => ({
    key: `${cfg.tag}${i}`,
    file,
    slug: `${cfg.tag}-${i}-${file.replace(/[^a-zA-Z0-9]+/g, '-').slice(-40).replace(/^-+/, '')}`,
    items: list,
  }))
  if (!groups.length) return out

  phase(cfg.phases.triage)
  const triage =
    (await tryAgent(
      `Assign a model tier to each group of items below, by how hard the FIX is — not by how severe the ` +
        `defect is. A blocker fixed by flipping one comparison is "trivial". A minor smell whose fix ` +
        `reshapes an interface, touches concurrency or unsafe code, or requires judgement about intent is ` +
        `"intricate". A fix spanning a few functions within the existing design — a missing guard, a ` +
        `new test, a call site updated to match — is "moderate". A fix that fits none of these is ` +
        `"intricate". Read the cited code in ${repoPath} (branch ` +
        `${featureBranch}) before deciding — a suggested fix that looks small in prose is often not.\n\n` +
        groups.map((g) => `## group ${g.key} — file ${g.file}\n${renderItems(g.items)}`).join('\n\n') +
        `\n\nReturn one row per group key above, inventing no keys.`,
      { phase: cfg.phases.triage, schema: TRIAGE_SCHEMA, label: `triage:${cfg.tag}`, model: 'sonnet' }
    )) ?? { groups: [] }
  // A dead triage agent must not silently downgrade every fix to the cheapest model. Default to the
  // most capable tier instead: over-spending on a fix is recoverable, a botched fix is not.
  const tierFor = (key) => TIER_MODEL[(triage.groups ?? []).find((g) => g?.key === key)?.tier] ?? 'opus'

  const fixes = await pool(groups, LANES, (g) =>
    tryAgent(
      `${cfg.intro}\n\n` +
        `Create a worktree at exactly ${worktreeParent}/wt-${g.slug} on new branch ${g.slug} based on ` +
        `${featureBranch}, and work only there. Do NOT touch ${featureBranch} itself and do NOT merge ` +
        `anything — a serial integrator lands your branch afterwards. If that worktree path already ` +
        `exists on disk, a previous run died there: you may clear it ONLY when it is absent from ` +
        `"git worktree list" AND holds nothing but regenerable build output (node_modules, .vite, dist, ` +
        `target). Check with "find <path> -type f | head -50" first; anything that could be source or ` +
        `uncommitted work is an escalation — set hitl.triggered=true naming what you found. Keep the ` +
        `path as given rather than relocating around the collision.\n\n` +
        `Items, all in ${g.file}:\n${renderItems(g.items)}\n\n` +
        `${cfg.method} If a fix needs an irreversible or high-blast-radius action, or would require ` +
        `redesigning something the epic did not ask you to redesign, skip it and set hitl.triggered=true.\n\n` +
        `When done, squash to ONE commit on ${g.slug}, run the repo's gate, ` +
        `and return the SHA, the ids you fixed, and the ids you skipped with reasons. If what you ran was ` +
        `the repo's full gate and it exited 0, return that commit as gateGreenSha; read the exit status, ` +
        `never piped output. ${GATE_RULE}`,
      { phase: cfg.phases.fix, schema: FIX_SCHEMA, label: `fix:${g.slug}`, model: tierFor(g.key) }
    )
  )

  // Unfiltered index again: pool() returns one slot per group.
  const ready = []
  fixes.forEach((r, i) => {
    const g = groups[i]
    if (!r || r.error) {
      out.failed.push({ key: g.key, file: g.file, ids: g.items.map((f) => f.id), reason: r?.error ?? 'fix agent died after retries' })
      return
    }
    ready.push({ ...g, ...r, model: tierFor(g.key) })
    ;(r.skipped ?? []).forEach((s) => out.skipped.push({ ...s, file: g.file }))
    if (r.hitl?.triggered) out.hitl.push({ key: g.key, file: g.file, reason: r.hitl.reason })
  })

  phase(cfg.phases.integrate)
  const integratePrompt = (r, resumeSha) =>
    `Land ONE fix branch onto ${featureBranch} with the land-local skill, in its caller-driven mode (its ` +
    `"When a caller drives it" section): read ~/.claude/skills/land-local/SKILL.md and follow it exactly. ` +
    `You are the only agent writing to ${featureBranch} right now. The ` +
    `branch claims to fix: ${(r.fixed ?? []).join(', ') || 'nothing'}.\n\n` +
    `- branch: ${r.branch}\n- worktree: ${r.worktreePath}\n- base: ${featureBranch} (local; rebase onto ` +
    `it, never onto origin)\n- checkout: ${repoPath} — where ${featureBranch} is checked out. It is not ` +
    `the primary clone; fast-forward HERE and nowhere else.\n- issue: none.\n\n` +
    `First, before the skill: if the fixed list is empty and the branch's commit is unchanged from ` +
    `${featureBranch}, remove the worktree (git worktree remove ${r.worktreePath} --force), delete the ` +
    `branch, and return status="empty".\n\n` +
    (resumeSha
      ? `A resolver already finished this branch's conflicted rebase. RESUME at the skill's §4 with ` +
        `pre-rebase SHA ${resumeSha}.\n\n`
      : r.gateGreenSha
        ? `- greenSha: ${r.gateGreenSha} — the fixer's last green full gate. No fullGateOwed: nothing ` +
          `in this run gates ${featureBranch} after the repair, so a rebase that changed the tree runs the ` +
          `full gate, unless the repo's instructions license a scoped landing (the skill's §4, rung 2).\n\n`
        : '') +
    `The ONLY valid base is the exact branch "${featureBranch}" — never ${PROTECTED_BRANCHES.join('/')}, ` +
    `never an invented fallback, never a "git checkout" to make HEAD match. Map the skill's outcome to ` +
    `status: landed (with the base's new tip as commitSha), conflict (with conflictPaths and preRebaseSha ` +
    `— leave the rebase in progress for the resolver), targetBroken, red, or residue (with what failed ` +
    `as reason). Never push and never open a PR.`
  const opts = (r, suffix = '') => ({
    phase: cfg.phases.integrate, schema: INTEGRATE_SCHEMA, label: `integrate:${r.slug}${suffix}`, model: 'sonnet',
  })

  for (const [i, r] of ready.entries()) {
    const first = await tryAgent(integratePrompt(r), opts(r))
    let outcome = first
    let resolution = null
    if (first?.status === 'conflict') {
      resolution = await tryAgent(
        resolvePrompt({ ...r, intent: `the fix for ${(r.fixed ?? []).join(', ')} in ${r.file}`, conflictPaths: first.conflictPaths }),
        { phase: 'Resolve', schema: RESOLVE_SCHEMA, label: `resolve:${r.slug}`, model: 'opus', effort: 'medium' }
      )
      outcome =
        resolution?.verdict === 'resolved'
          ? await tryAgent(integratePrompt(r, first.preRebaseSha), opts(r, ':resolved'))
          : { status: 'unresolvable', reason: resolution?.reason ?? 'the resolver agent died before a verdict' }
    }

    if (outcome?.status === 'landed') {
      out.fixed.push({ key: r.key, file: r.file, ids: r.fixed, commitSha: outcome.commitSha, model: r.model })
      if (resolution) out.resolved.push({ file: r.file, ids: r.fixed, tradeoffs: resolution.tradeoffs ?? 'none' })
      continue
    }
    if (outcome?.status === 'empty') continue // the fixer changed nothing worth landing; its skips are recorded
    if (outcome?.status === 'targetBroken') {
      for (const s of ready.slice(i)) {
        out.hitl.push({ key: s.key, file: s.file, reason: `${featureBranch} missing or not checked out at ${repoPath} — nothing merged` })
      }
      break
    }
    if (outcome?.status === 'unresolvable') {
      out.hitl.push({ key: r.key, file: r.file, reason: `conflict judged unresolvable — ${outcome.reason}; work is on ${r.branch} in ${r.worktreePath}` })
      continue
    }
    out.failed.push({
      key: r.key,
      file: r.file,
      ids: r.fixed,
      reason: `integration ${outcome ? `${outcome.status}: ${outcome.reason ?? 'no reason given'}` : 'agent died'} — the fix commit ${r.commitSha} is safe on branch ${r.branch}; land it by hand`,
    })
  }
  return out
}

// ---- Round 1: the review's findings ------------------------------------------------------------
if (!repairable.length) log('No CONFIRMED or PLAUSIBLE findings — skipping straight to the discrepancy check.')
const review = await repairRound(repairable, {
  tag: 'fix',
  phases: { triage: 'Triage', fix: 'Fix', integrate: 'Integrate fixes' },
  intro:
    `Fix the review findings below. They were raised by a red-team fleet that attacked ${featureBranch} ` +
    `and then tried to refute its own claims; everything here survived refutation. You did not write ` +
    `this code and you did not raise these findings.`,
  method:
    `For each: reproduce the failure from the code before changing anything. Make the smallest change ` +
    `that removes the defect and add or extend a test that would have caught it, unless the repo has no ` +
    `test for that area at all. A PLAUSIBLE finding turns on context the refuter could not settle — if ` +
    `reading the code shows it is not in fact a defect, skip it with a reason rather than changing ` +
    `working code.`,
})

// Act 1's results, needed by BOTH the discrepancy check (to know what was attempted) and the epic
// comment below. Declared here rather than beside the comment: `const` is not hoisted, and reading
// these from the prompt above would be a TDZ ReferenceError, not an undefined.
const buildLanded = build?.landed ?? []
const buildHitl = build?.hitl ?? []
const buildFailed = build?.failed ?? []
const buildResolved = build?.resolved ?? []
const buildGate = build?.finalGate
const gateBlocker = buildLanded.length > 0 && buildGate?.status !== 'green'

// ---- Discrepancy check -------------------------------------------------------------------------
phase('Discrepancy check')
const discrepancies = await tryAgent(
  `Judge epic #${epic} in ${repo} against what actually landed on ${featureBranch}.\n\n` +
    `THE EPIC IS THE STANDARD. Read its title, body, and acceptance criteria, and answer one question: ` +
    `does what landed deliver what the epic asked for? Your altitude is the whole branch. Each ` +
    `sub-issue's ACs were checked against its diff by an independent reviewer, and a Spec lens ` +
    `already checked each epic AC line by line — do not re-report either. What only you can see is the ` +
    `decomposition gap: an epic requirement no sub-issue ever covered is invisible to anyone reading ` +
    `sub-issues, because it is missing from all of them. That is the single most valuable thing you ` +
    `can find — a fleet can close every sub-issue perfectly and still not build what was asked for.\n\n` +
    `Read the sub-issues below as EVIDENCE of what was attempted and how the epic was decomposed — ` +
    `never as the standard, and never as a substitute for reading the diff. Do not rely on the ` +
    `implementers' summary comments for what was delivered: those describe what an author believed it ` +
    `built, and agree with the code by construction.\n\n` +
    `Landed: ${buildLanded.map((l) => `#${l.number}`).join(', ') || 'none'}.\n` +
    `Did NOT land, already tracked as escalations: ${buildHitl.map((h) => `#${h.number}`).join(', ') || 'none'} — ` +
    `where an epic criterion is unmet only because one of these stalled, say so in the summary in one ` +
    `line and do not list it as an item; the merger already knows.\n\n` +
    `What landed is exactly git -C ${repoPath} diff ${baseSha}...HEAD and git -C ${repoPath} log ` +
    `${baseSha}..HEAD — use that pinned SHA, not a branch name, so nothing landed on ` +
    `${baseBranch ?? 'the base branch'} by anyone else during the run can leak into or out of your view.\n\n` +
    `List each discrepancy as an item: "undelivered" (the epic specified it, the branch lacks it — ` +
    `including anything no sub-issue was ever filed for), "unasked" (delivered, never asked for), or ` +
    `"intent-missed" (satisfies the epic's wording, misses its intent). Scope each one:\n` +
    `- "gap": one fixer can close it inside the design that landed — a missing branch of existing logic, ` +
    `a small missing piece, wording met but intent missed at one site. Give its location and the fix.\n` +
    `- "new-work": closing it needs a new feature, a new sub-issue, or a design or product decision. ` +
    `Every "unasked" item is new-work: removing delivered scope is the merger's call.`,
  { schema: DISCREPANCY_SCHEMA, label: 'discrepancy-check' }
)

// A dead discrepancy agent must not take the report down with it — every fix has already merged by
// now, and the epic comment below is the only durable record of this run.
const discrepancySummary =
  discrepancies?.summary ?? 'UNKNOWN — the discrepancy-check agent died; re-run it manually.'
const discrepancyItems = (discrepancies?.items ?? []).filter(Boolean)
const gapItems = discrepancyItems.filter((d) => d.scope === 'gap')
const newWork = discrepancyItems.filter((d) => d.scope !== 'gap')

// ---- Round 2: the epic's gaps ------------------------------------------------------------------
// new-work never reaches a fixer: it goes to the epic comment as HITL.
const gaps = await repairRound(
  gapItems.map((d) => ({
    id: d.id, lens: 'Discrepancy', verdict: d.kind, severity: 'gap', claim: d.claim,
    location: d.location, failureScenario: `the branch does not deliver epic #${epic} here`,
    fix: d.fix ?? '', verdictReason: d.reason ?? '',
  })),
  {
    tag: 'gap',
    phases: { triage: 'Triage gaps', fix: 'Fix gaps', integrate: 'Integrate gap fixes' },
    intro:
      `Close the gaps below between epic #${epic} and what landed on ${featureBranch}. A discrepancy ` +
      `check judged the whole branch against the epic and scoped each of these as a gap one fixer can ` +
      `close inside the design that landed. You did not write this code.`,
    method:
      `For each: confirm the gap from the epic and the code before changing anything. Make the smallest ` +
      `change that makes the branch deliver what the epic asked for, with a test where the repo tests ` +
      `that area. If closing it turns out to need a new feature, a design decision, or scope the epic ` +
      `leaves open, skip it with a reason and set hitl.triggered=true — that is new work for a human.`,
  }
)

// ---- Merge-readiness comment on the epic -------------------------------------------------------
// Composed HERE, in code, from values the run actually produced. The agent posts it; it does not
// author it. A summarizer handed the raw results would be free to round "3 findings unfixed" down to
// "minor issues remain" — and this comment is what someone reads instead of re-deriving the state of
// a branch they did not build.
phase('Report to epic')

const tally = {}
for (const f of findings) {
  const lens = f?.lens ?? 'unknown'
  tally[lens] ??= { CONFIRMED: 0, PLAUSIBLE: 0, REFUTED: 0, UNJUDGED: 0 }
  if (tally[lens][f?.verdict] !== undefined) tally[lens][f.verdict]++
}
const tallyLine =
  Object.entries(tally)
    .map(([lens, t]) => `${lens} ${t.CONFIRMED}C / ${t.PLAUSIBLE}P / ${t.REFUTED}R${t.UNJUDGED ? ` / ${t.UNJUDGED}U` : ''}`)
    .join(' · ') || 'no findings'

// "Unresolved" is every repairable item whose id no landed fix commit claims — skipped by the
// fixer, dropped with its group's agent, or lost at integration. Deriving it from what actually
// landed (rather than trusting each fixer's self-report) is what keeps a failed integration from
// being reported as a fix.
const fixedIds = new Set(review.fixed.flatMap((f) => f.ids ?? []))
const gapFixedIds = new Set(gaps.fixed.flatMap((f) => f.ids ?? []))
const SEVERITY_ORDER = { blocker: 0, major: 1, minor: 2 }
const unresolved = repairable
  .filter((f) => !fixedIds.has(f.id))
  .sort((a, b) => (SEVERITY_ORDER[a.severity] ?? 3) - (SEVERITY_ORDER[b.severity] ?? 3))
const unfixedGaps = gapItems.filter((d) => !gapFixedIds.has(d.id))
const fixHitl = [...review.hitl, ...gaps.hitl]
const fixFailed = [...review.failed, ...gaps.failed]
const resolvedConflicts = [
  ...buildResolved.map((c) => `- #${c.number} ${c.title} — ${c.tradeoffs}`),
  ...[...review.resolved, ...gaps.resolved].map((c) => `- fix \`${c.file}\` (${(c.ids ?? []).join(', ')}) — ${c.tradeoffs}`),
]

const md = []
md.push(`## Agent run — \`${featureBranch}\``)
md.push(
  `Branch is **local and unpushed**; nothing has been merged into \`${baseBranch ?? 'the base branch'}\`. ` +
    `Everything below is measured against the pinned base \`${baseSha}\`.`
)

const needsAttention =
  unresolved.length + unjudged.length + newWork.length + unfixedGaps.length +
  buildHitl.length + buildFailed.length + fixHitl.length + fixFailed.length + (gateBlocker ? 1 : 0)
md.push(
  needsAttention
    ? `### ⚠️ Before you merge — ${needsAttention} item(s)`
    : `### ✅ Nothing outstanding from the fleet`
)
// EVERY unresolved finding, not just the blockers — a survived major that no fix landed is exactly
// what a merger needs and exactly what a blockers-only list drops on the floor. Severity orders the
// list; it does not gate membership.
if (gateBlocker) {
  md.push(
    `**The full gate did not go green on \`${featureBranch}\` after act 1** ` +
      `(${buildGate?.status ?? 'never ran'}${buildGate?.sha ? ` at \`${buildGate.sha}\`` : ''}): ` +
      `${buildGate?.reason ?? 'no reason recorded'}. Some sub-tasks landed on a scoped gate that borrowed against it.`
  )
}
if (unresolved.length) {
  md.push(`**Non-refuted findings still unfixed:**`)
  md.push(unresolved.map((f) => `- **${f.severity}** \`${f.location}\` [${f.lens}/${f.verdict}] ${f.claim}`).join('\n'))
}
if (unjudged.length) {
  md.push(`**Findings no refuter ever judged** — unvetted, deliberately not auto-fixed:`)
  md.push(unjudged.map((f) => `- \`${f.location}\` [${f.lens}] ${f.claim}`).join('\n'))
}
if (newWork.length) {
  md.push(`**Epic discrepancies that need a human** — new work, deliberately not auto-fixed:`)
  md.push(newWork.map((d) => `- [${d.kind}] ${d.claim}${d.reason ? ` — ${d.reason}` : ''}`).join('\n'))
}
if (unfixedGaps.length) {
  md.push(`**Epic gaps no fix landed for:**`)
  md.push(unfixedGaps.map((d) => `- \`${d.location}\` [${d.kind}] ${d.claim}`).join('\n'))
}
if (buildHitl.length) {
  md.push(`**Sub-tasks that did not land** (left open and assigned):`)
  md.push(buildHitl.map((h) => `- #${h.number} ${h.title} — ${h.reason}`).join('\n'))
}
if (buildFailed.length) {
  md.push(`**Sub-tasks never finished** (work may survive in their worktrees):`)
  md.push(buildFailed.map((h) => `- #${h.number} ${h.title} — ${h.reason}`).join('\n'))
}
if (fixHitl.length || fixFailed.length) {
  md.push(`**Fixes that did not land:**`)
  md.push([...fixHitl, ...fixFailed].map((h) => `- \`${h.file}\` — ${h.reason}`).join('\n'))
}

md.push(`### Landed`)
md.push(
  buildLanded.length
    ? buildLanded.map((l) => `- #${l.number} ${l.title} — \`${l.commitSha ?? '?'}\` (${l.model ?? '?'})`).join('\n')
    : '_nothing_'
)
if (resolvedConflicts.length) {
  md.push(`**Conflicts the resolver settled** — check each trade-off:`)
  md.push(resolvedConflicts.join('\n'))
}

md.push(`### Review — ${tallyLine}`)
md.push(
  `All five lenses attacked \`${baseSha}...HEAD\`, then a fresh refuter per lens tried to kill every ` +
    `claim. Only non-refuted findings were fixed. ` +
    (review.fixed.length
      ? `Fixed and landed: ${review.fixed.map((f) => `\`${f.file}\` (${(f.ids ?? []).join(', ')})`).join(', ')}.`
      : `No fixes landed.`)
)
const allSkipped = [...review.skipped, ...gaps.skipped]
if (allSkipped.length) {
  md.push(`Deliberately skipped by a fixer:`)
  md.push(allSkipped.map((s) => `- \`${s.file}\` ${s.id} — ${s.reason}`).join('\n'))
}

md.push(`### Does this deliver the epic?`)
md.push(discrepancySummary)
if (gaps.fixed.length) {
  md.push(`Gaps closed: ${gaps.fixed.map((f) => `\`${f.file}\` (${(f.ids ?? []).join(', ')})`).join(', ')}.`)
}
md.push(`<sub>Posted by orchestrate-implementation. The epic stays open — merging is a human step.</sub>`)

const body = md.join('\n\n')

const reported = await tryAgent(
  `Post this comment verbatim on issue #${epic} in ${repo}, using a heredoc or a file so the markdown ` +
    `survives intact: gh issue comment ${epic} --repo ${repo} --body-file <file>.\n\n` +
    `Post it EXACTLY as written. Do not summarize it, do not soften it, do not reorder it, do not add ` +
    `or drop items — it was composed from what the run actually produced, and every number in it is ` +
    `load-bearing for whoever decides whether this branch is mergeable. You may not close the epic, ` +
    `change its labels, or comment anywhere else.\n\n` +
    `--- BEGIN COMMENT ---\n${body}\n--- END COMMENT ---`,
  {
    schema: {
      type: 'object',
      properties: { posted: { type: 'boolean' }, commentUrl: { type: 'string' }, reason: { type: 'string' } },
      required: ['posted'],
    },
    label: `report:epic-${epic}`,
    model: 'haiku',
  }
)

if (!reported?.posted) {
  log(`Could not comment on epic #${epic} — the report body is returned in epicComment for manual posting.`)
}

return {
  fixed: review.fixed,
  skipped: allSkipped,
  unjudged: unjudged.map((f) => ({ id: f.id, lens: f.lens, claim: f.claim, location: f.location })),
  unresolved: unresolved.map((f) => ({ id: f.id, lens: f.lens, claim: f.claim, location: f.location, severity: f.severity })),
  hitl: fixHitl,
  failed: fixFailed,
  tally,
  discrepancies: { summary: discrepancySummary, gapsFixed: gaps.fixed, gapsUnfixed: unfixedGaps, newWork },
  resolvedConflicts,
  epicComment: { posted: Boolean(reported?.posted), url: reported?.commentUrl, reason: reported?.reason, body },
}
```

## Resuming after a partial failure

A fleet-wide API failure kills every in-flight agent at once, so the usual shape of a bad run is "all
implementations committed, integration dead" (Workflow A) or "all fixes committed, integration dead"
(Workflow B). Those commits are durable and survive on their branches — recover, don't restart:

1. **Read `journal.jsonl` in the run's transcript dir first.** It records each agent's actual return
   value, so it tells you which stages really completed. Don't infer it from the error, and don't
   assume a cached result is non-empty.
2. **Check every worktree's state** — `git -C <wt> status --porcelain` and `git -C <wt> log --oneline -1`.
   A fixer killed mid-edit leaves uncommitted changes; that partial work must be redone against the
   base, never committed on trust.
3. **Check the feature branch too.** Integration is serial, so a mid-round death leaves a prefix of
   branches merged and the rest not. A resolver killed mid-conflict leaves a **rebase in progress** in
   that unit's worktree (`git -C <wt> status` names it): `git rebase --abort` there before resuming, so
   the resolver starts from the conflict rather than from half a resolution. `git -C <repoPath> log --oneline` against the round's branch list
   tells you exactly where it stopped.
4. **Edit the persisted script, then resume**: `Workflow({ scriptPath, resumeFromRunId })`. The longest
   unchanged prefix of `agent()` calls replays from cache, so successful implementations cost nothing.
5. **Keep surviving prompts byte-identical.** The cache keys on `(prompt, opts)` in call order — reword
   a prompt and that call plus everything after it re-runs live. Wrapping `agent()` is safe; changing
   the string it receives is not.
6. **If the failure was rate/overload-driven, pass `retryAfterMs`** from whatever the provider asked
   for, and consider fewer sub-tasks per round.
7. **A stale worktree path outlives the worktree.** `git worktree remove --force` unregisters it, but
   build tooling can rewrite `node_modules`/`.vite`/`dist` into the path afterwards, and
   `git worktree add` refuses a non-empty directory — so a clean `git worktree list` is not evidence
   the directory is gone. `find <path> -type f` before the next run claims that sub-task.
8. **Restarting fresh rather than resuming? Seed what already landed** into `landed` with real SHAs.
   Landed issues never come back from Discover, but their commits are still on the branch and still
   inside act 2's diff.

Acts are separately resumable: if act 2's review completed and Workflow B died, re-run Workflow B
alone with the same `findings` — act 1's work is already on the branch. Round-1 fixes that already
landed are on the branch too, so resuming via `resumeFromRunId` beats a fresh re-run, which would
hand the same findings to fixers again.

## Notes on the design choices baked into these templates

- **Review runs at two grains, and the expensive one runs once.** The first design put an Opus
  reviewer on each sub-task's diff; the next removed per-sub-task review entirely. Both priced
  review wrong. A per-sub-task review cannot see the other sub-tasks, so the one class of defect a
  parallel fleet reliably produces — the interaction between two independently-correct changes —
  needs the assembled branch, and `adversarial-code-review` there is the costly five-lens attack +
  refute pass, so it runs exactly once. But the sub-issue's own ACs and the repo's standards are
  cheapest to check on one small diff, before anything is built on top of it, so each sub-task gets
  one reviewer and, when it finds something, one fixer. It also takes sub-issue AC coverage off the
  Spec lens, which is why that lens reads the epic alone.
- **The script spawns the reviewer, because an implementer cannot.** A third design left
  `/code-review` to the implementer, inside `/implement`. But an agent started by `agent()` has no
  `Agent` tool, not even a deferred one (seen on Claude Code 2.1.358), and `/code-review` works by
  spawning two. Every implementer of a live run therefore reviewed its own code inline, and only the
  text of its `review` field said so. A skill that fans out can't run inside `agent()`: make its
  fan-out a stage of the script, or tell the agent to do the axes itself, as the reviewer is told here.
- **A result is not a commit.** An implementer once returned the base SHA and a summary of unfinished
  work, with 35 files uncommitted; an integrator given that branch has nothing to land and an issue it
  is told to close. So the script checks each `status` and SHA, a finisher gets one try at the draft,
  and what is still uncommitted goes to `failed`. The integrator refuses a dirty worktree or an empty
  branch as well, since the script only sees what agents report.
- **The fixed point is a pinned SHA, not a branch name.** `trunk` was hardcoded in an earlier draft,
  which is wrong in any repo that names its integration branch something else — but resolving the name
  correctly is only half the fix. A branch name is a moving reference: if anyone lands on the base
  while act 1 is building, `<base>...HEAD` re-scopes underneath the run, and the review either audits
  code the epic never wrote or skips code it did. So step 0 captures `git rev-parse <featureBranch>`
  *before the first sub-task lands* and every measurement — act 2's diff, act 3's discrepancy check —
  uses that SHA. `baseBranch` survives only as a name: for creating the branch, and for the protected
  set the integrator must refuse to merge into. Know what the pin does *not* buy: it fixes the base
  against drift, and cannot stop a foreign commit landing on the feature branch itself. That needs its
  own check — act 2 compares `baseSha..HEAD` against act 1's `landed` SHAs and reports the difference
  rather than halting on it, since an unreviewed branch is worse than an annotated one.
- **The run owns its checkout; it does not borrow the primary clone.** An earlier draft had the
  feature branch checked out in the primary repo for the whole run, which silently assumed exclusive
  ownership of a HEAD that belongs to the user and to any other orchestration in the same repo. Two
  runs **racing** one HEAD is not a rare interleaving: observed in practice, a concurrent epic's
  integrator merged its sub-task onto *this* epic's branch and then committed a second one there,
  while this run's next merge would have landed on *its* branch — each run writing to whichever
  branch the other last checked out, discovered only by reading the reflog afterwards. Detection is
  the wrong instrument here, because the window between checking HEAD and merging is exactly where
  the race lives. A dedicated worktree removes the shared resource instead, which is why `repoPath`
  is a worktree the run creates and why the preflight in step 0 only *reports* concurrent runs — once
  the checkout isn't shared, another run is a curiosity rather than a threat.
- **The refute stage is why fixes can be automated.** A per-sub-task reviewer that also fixed what it
  found was its own judge — nothing tested whether the finding was real before the code changed.
  `adversarial-code-review` runs a fresh refuter per lens that never sees the attacker's reasoning, so
  by the time a finding reaches a fixer it has already survived a hostile second reading. `REFUTED`
  never reaches a fixer; `UNJUDGED` never does either, because a dropped verdict is not a survived one.
- **Fixers are tiered by fix complexity, not defect severity.** These are independent axes: a blocker
  can be a one-character fix and a minor smell can require reshaping an interface. Tiering on severity
  would systematically over-spend on the first and under-spend on the second. When the triage agent
  dies, the tier defaults to `opus` — over-spending on a fix is recoverable; a botched fix on a branch
  nobody will review again is not.
- **Integration is serial, and conflicts go to a resolver rather than straight to HITL.** Only one
  agent writes to the feature branch, one unit at a time, in the run's own worktree. Concurrent
  `--ff-only` merges against a moving ref produce lost updates and conflicts that are artifacts of the
  schedule rather than the code. An earlier draft aborted every conflict to HITL, which stalls a unit
  whose conflict is as mechanical as two sub-tasks each adding an import. The integrator still never resolves
  anything: it is a Sonnet agent that has not read either side's intent, and in that seat a wrong guess
  is invisible. It stops with the rebase in progress, in the unit's **own** worktree, so the run's
  worktree never holds a half-finished rebase. A dedicated Opus resolver then runs
  `resolving-merge-conflicts`, which decides each hunk from both sides' primary sources and records
  every trade-off in the commit. That skill assumes the operation must finish; this one can escalate,
  so the resolver prompt adds the **unresolvable** criteria: a tie the stated goal cannot break, a
  resolution needing new behaviour, checks that cannot go green, or a hunk in security-sensitive code.
  Resolved trade-offs surface in the epic comment, so a dropped intent is something the merger reads,
  not something they discover.
- **Each landing is `/land-local`, driven by the integrator.** The landing sequence (rebase onto the base's
  current tip, re-run the gate, fast-forward, close, dispose) lives in one skill, and both this skill
  and `orchestrate-backlog` call it rather than restating it. Its caller-driven mode is what makes
  that safe here: the caller names the checkout to fast-forward from, because the feature branch lives
  in the run's worktree rather than the primary clone. The base is local, because the feature branch
  exists nowhere else. The issue leaves the open set on land even though the base is not trunk,
  because Discover unblocks dependents once it does. It moves to the tracker's landed status when
  there is one (`validated` before `released`), so the tracker says what is true: validated on the
  feature branch, not shipped. Only a tracker with nothing between open and closed gets a close. A
  conflict comes back unresolved, so the resolver split survives. It also closed a gap: an earlier
  integrator fast-forwarded without re-running the gate, so a rebase that broke code between two
  sub-tasks could land without the gate ever running on it.
- **Grouping fixes by file is the concurrency unit.** Two fixers editing the same file in different
  worktrees produce two commits that conflict at integration, and the second one costs a resolver
  run for no reason but scheduling. Grouping by file makes those conflicts impossible by
  construction; only genuinely cross-file fixes can still collide, and those go to the resolver.
- **Worktree lifecycle is scoped to one unit of work** (one sub-task, or one fix group), removed once
  its branch lands. This is why the claim/fix stages create worktrees explicitly with `git worktree
  add` rather than via `agent()`'s `opts.isolation: 'worktree'` — that option gives each *call* its own
  fresh worktree, which would hand a later stage a different checkout than the earlier one used.
- **A lane pool, not `pipeline()`,** for claim/implement and for fixes. `pipeline()` runs every item
  concurrently up to Workflow's own cap (`min(16, cores-2)`), so a wide epic would put 16
  implementers in flight at once, the load that provokes the fleet-wide overloads described below. The pool
  keeps per-item stage chaining (claim → implement runs in sequence *within* a lane) while bounding
  the lanes to `maxParallel`. The barrier before integration is the exception that proves the rule:
  serial integration genuinely needs the full set before it can order it.
- **The outer `while` loop re-runs discovery** because landing one sub-task can unblock another (a
  dependency edge closes). The `MAX_ROUNDS` cap is a backstop, not a design target — it's logged when
  hit rather than silently truncating, since the caller needs to know coverage may be partial.
- **Blocking is a filter at Discover time, not a scheduler.** The Discover prompt must resolve
  children-of-epic and blocked-by exactly the way `docs/agents/issue-tracker.md` documents (or the
  plain-`gh` fallback) — don't leave it to the sub-agent to guess the convention. The same Discover
  call also excludes already-*assigned* issues, which is what keeps a sub-task claimed in an earlier,
  still-in-flight round from being re-claimed by a later round's pipeline — assignment doubles as the
  concurrency guard, dependency status doubles as the ordering guard.
- **The three spec checks sit at different altitudes, and must not be given the same input.** Each
  sub-task's reviewer grades its diff against its own sub-issue's ACs. The Spec lens gets the
  **epic** and asks, per epic AC, whether code satisfies it at `path:line`. The discrepancy check gets
  the epic too, but judges its *intent* over the whole branch. An earlier draft fed the Spec lens a
  composite of epic plus every sub-issue; with sub-issue ACs already covered per sub-task, that only
  graded each AC twice. An intermediate draft made the discrepancy check composite as well, which
  turned it into a coarser copy of the Spec lens and gave up the one failure only it can catch: an
  epic requirement *no sub-issue was ever filed for*. That gap is invisible to anything reading
  sub-issue ACs precisely because it is absent from all of them, and it is the characteristic way a
  parallel fleet fails: every child closes green, the parent is still not built. So the discrepancy
  check reads sub-issues as evidence of what was attempted and how the epic was decomposed, never as
  the criteria it grades against.
- **Discrepancies are scoped, and only gaps get fixed.** The discrepancy check sorts each item into
  `gap` (closable by one fixer inside the design that landed) or `new-work` (a missing feature, a
  design or product decision, any delivered-but-unasked scope). The last fix round takes the gaps
  through the same triage, lanes, and integration as the findings. `new-work` goes to the epic comment:
  a fixer handed a missing feature would be doing unreviewed implementation after the only review
  already ran.
- **The epic gets a comment; the script writes it, an agent only posts it.** An earlier draft never
  wrote to the epic at all — it read the epic three times and wrote to it zero times, so a whole run
  (sub-tasks landed, five lenses attacked, fixes applied, spec gaps found) existed only in the
  orchestrator's terminal while the epic showed children silently closing. The comment closes that,
  and two details in how it's built are load-bearing. First, the body is composed in JS from the run's
  actual values and the agent is instructed to post it verbatim: a summarizer handed the raw results
  would be free to render "one CONFIRMED blocker, no fix landed" as "minor issues remain", and this
  comment is what someone reads *instead of* re-deriving the state of a branch they did not build.
  Second, "unresolved" is derived from `fixed` — the ids that actually landed on the branch — not from
  each fixer's self-reported success, so a fix lost at integration cannot be reported as applied.
  It lists every unresolved non-refuted finding, not just the blockers: severity orders the list, it
  does not gate membership, because a survived `major` nobody fixed is exactly what a merger needs and
  exactly what a blockers-only list drops. It posts even on a clean run (silence can't distinguish
  "clean" from "never got there") and it never closes the epic — that happens when a human merges.
- **Issues leave the open set at land time, not after review.** A finding raised in act 2 becomes a
  fix commit on the feature branch, never a reopened sub-task: the sub-task's contract was "this
  change, on this branch", and it met it. Keeping issues open through a branch-wide review window
  would leave every one of them assigned-and-open for the length of the slowest lens.
- **Every external input fails loud, not silent.** `args` is checked before a single agent spawns; the
  epic's existence is checked before Discover returns anything; the feature branch's existence is
  checked before Claim creates a worktree, and re-checked by the integrator before every merge. This is
  deliberate, not defensive boilerplate: a first run of this template hit exactly the failure mode
  these checks close — `args` arrived **JSON-stringified rather than as an object** (confirmed from the
  persisted run record: `args` was a `str` holding `'{"epic": 109, ...}'`). The keys were all correct;
  the container wasn't. On a string primitive every property read returns `undefined` rather than
  throwing, so every prompt silently interpolated the literal text `"undefined"`, and six review agents
  responded to an unresolvable merge target by defaulting to `trunk` — exactly the branch the skill's
  rules forbid touching — while a seventh, faced with the same broken input, correctly refused trunk
  but landed on an orphaned branch instead. A missing or malformed `args` field, or a merge target that
  isn't verifiably the real `featureBranch`, must stop the fleet (or that one unit of work) outright —
  never "good enough, proceed."
- **A dead agent must degrade one unit of work, never the fleet.** `agent()` returns `null` rather than
  throwing when a subagent dies on a terminal API error, and a provider-side **529 overload kills every
  in-flight agent simultaneously** — observed on this template's first real run, where four
  implementations were already committed and all four reviewers died at once. Inside `pipeline()` a
  throw is contained (the item drops to `null` and skips its remaining stages), which is why each stage
  null-checks its input and throws a descriptive error. What is *not* contained is anything after the
  pipeline: on that run a null result reached a property read in the result handler and the resulting
  `TypeError` aborted a workflow whose work was sitting safely on disk. So: null-check every stage, and
  let nothing outside `pipeline()` — result handler, integrator rows, or final discrepancy read —
  dereference an unchecked value.
- **A dead or silent integrator is reported, not assumed.** Integration is one agent call per unit,
  and anything other than `status: "landed"` (a null, `failed`, an unresolvable conflict) becomes a
  HITL or failure entry naming the commit and branch still holding the work. A `targetBroken` stops
  the loop and names every unit it stranded, because every later merge would hit the same wrong HEAD.
- **Back off; don't hammer.** `tryAgent` re-spawns a dead call up to three times with escalating waits
  from a 60s floor. A 529 means the provider is overloaded, so an immediate retry adds to the very load
  that caused the failure — and since the whole fleet dies together, every lane would retry in lockstep.
  The script can't read a `Retry-After` header (it never sees the HTTP response), so when the
  orchestrator observed one it passes `retryAfterMs` and that becomes the floor. Retries reuse a
  byte-identical prompt so `resumeFromRunId` still matches the cache.
- **Read `args` through the normalizer, never directly.** Each script destructures its fields once at
  the top and interpolates those bindings; `args` itself is referenced only in the error message.
  `args` is the sole `Workflow` input with no declared type in its schema, so nothing upstream
  guarantees it arrives as an object — a stringified value is a live possibility on any run, not a
  one-off. If you add a new field, destructure it up there too rather than reaching for `args.newField`
  mid-script, or you reintroduce the silent-`undefined` hole for that one field.

