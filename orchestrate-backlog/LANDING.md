# Landing mode

The default endpoint is **park**: each issue ends as one commit on its own branch. Landing — rebase
onto trunk, fast-forward trunk to the branch tip — is reached two ways, and the rules below hold for
both:

- **In-run**, when the user asks up front ("_when a task is done, rebase it over trunk and fast-forward
  trunk_"). That replaces the endpoint, so say once that it overrides [SKILL.md](SKILL.md)'s park rule,
  then build it into the script. Landing happens inside each lane, and **must be serialized**.
- **Post-run**, when [SKILL.md](SKILL.md) §6 asks and the user says land. The fleet is finished, so
  there is no pool to race: walk the branches one at a time, one sub-agent each, in the order they were
  produced. Skip the mutex — sequence is the lock. Everything else applies unchanged.

## Each landing is `/land-local`, driven by the fleet

The landing sequence itself — rebase onto trunk's current tip, re-run the gate on the rebased tip,
`--ff-only`, close, dispose — is the sibling [`land-local`](../land-local/SKILL.md) skill. The landing sub-agent
runs it in its **caller-driven mode** (its "When a caller
drives it" section) with:

- **branch** `afk/issue-<n>`, **worktree** the landing worktree below;
- **base** trunk, local: earlier landings in this run put it ahead of `origin`;
- **checkout** the primary checkout, where trunk is checked out;
- **close** the issue on land. That is what releases its dependents: [SKILL.md](SKILL.md)'s
  starvation rule leaves every dependent at `blocked_by > 0` until the blocker closes;
- **greenSha** when the task's reviewer returned a `gateGreenSha`, the commit its full gate went
  green on, so an unchanged tree lands without a second gate. Never **fullGateOwed**: the base is trunk and nothing
  in this run gates it after this landing, so a changed tree gets the full gate unless the repo's
  instructions license a scoped landing (`/land-local` §4, rung 2), and then the repo names what pays it.

This file adds only what the fleet needs around it: the lock, the landing worktree, and the resolver.
Map `/land-local`'s outcomes back: `landed` is `landed=true`; `red`, `residue`, `targetBroken`, and an
unresolvable conflict are `landed=false` with HITL naming the reason, the issue left open and
assigned, exactly as in park mode.

## Serialize landing (in-run only)

Two lanes fast-forwarding trunk concurrently is a lost-update race. Put the whole landing — the
`/land-local` call, and the resolver when it needs one — behind a mutex, so exactly one task is integrating
at any moment. Lanes still implement and review concurrently; only integration is single-file.

A promise chain is enough, and it survives a stage that throws:

```js
let landLock = Promise.resolve()
function withLandLock(fn) {
  const run = landLock.then(fn, fn)
  landLock = run.then(
    () => {},
    () => {}
  )
  return run
}
```

Tell the landing agent it holds an exclusive lock and is the only agent allowed to touch trunk right
now. Without that, an agent that finds trunk unexpectedly moved starts inventing recovery.

## Land from a landing worktree

The reviewer already disposed of the issue's own worktree, and the primary checkout holds trunk. So
the landing agent first creates one for the branch — `git worktree add ../.afk-worktrees/land-<n>
afk/issue-<n>` — and hands it to `/land-local` as the worktree. A conflicted rebase then stops there, never
in the checkout the fast-forward runs from, and `/land-local`'s dispose step removes it. On any outcome
other than `landed`, remove it yourself once no rebase is in progress; the branch keeps the work.

## A conflict goes to a resolver, not to HITL

In caller-driven mode `/land-local` stops at a conflict with the rebase in progress and returns `conflict`
with the conflicted paths and the pre-rebase SHA. A dedicated resolver agent then takes the landing
worktree: Opus at `medium` effort, running the sibling
[`resolving-merge-conflicts`](../resolving-merge-conflicts/SKILL.md) skill. The landing agent never
edits a conflicted file: it has not read either side's intent, and a wrong guess there reaches trunk
unseen.

That skill assumes the operation must finish. Landing can escalate, so the resolver judges each hunk
first. The conflict is **unresolvable** when any hunk meets one of these:

- the two intents are incompatible and the stated goal (land issue #n on top of what trunk already
  holds, undoing none of it) cannot break the tie, because either choice drops behaviour an issue
  explicitly requires;
- carrying both intents needs new behaviour, beyond the mechanical glue the skill allows;
- the repo's checks cannot go green on the resolved tree without inventing behaviour;
- the hunk is security-sensitive or destructive code, where a wrong resolution would be silent.

Unresolvable: the resolver runs `git rebase --abort` and reports the hunk and the criterion it met;
the task is `landed=false` with HITL. Otherwise it carries the skill to its end and returns the
trade-offs, and a fresh `/land-local` call **resumes at its §4 with the pre-rebase SHA**, so a red gate
still resets the branch to where the fleet left it rather than to the resolved tree.

A resolver prompt, adapted from `orchestrate-implementation`'s. `GATE_RULE` is the constant from
[REFERENCE.md](REFERENCE.md)'s script:

```js
const resolvePrompt = ({ number, title, worktreePath, conflictPaths }) =>
  `A rebase of afk/issue-${number} onto trunk stopped on a conflict in the worktree ${worktreePath}. ` +
  `Conflicted paths: ${(conflictPaths ?? []).join(', ') || 'see git status'}. Resolve it with the ` +
  `resolving-merge-conflicts skill — invoke it; if it is not invocable in this session, read its SKILL.md ` +
  `and follow it exactly. Work ONLY in ${worktreePath}; never touch trunk or the primary checkout.\n\n` +
  `The stated goal, for the skill's tie-breaker: land issue #${number} "${title}" on top of trunk without ` +
  `undoing anything already there. The trunk side is work already landed — its commits reference the ` +
  `issues they came from; read those issues as that side's intent.\n\n` +
  `The skill assumes the operation must finish. Here escalation exists, so JUDGE each hunk first. The ` +
  `conflict is UNRESOLVABLE when any hunk meets one of these: the two intents are incompatible and the ` +
  `stated goal cannot break the tie; carrying both needs new behaviour beyond mechanical glue; the ` +
  `repo's checks cannot go green without inventing behaviour; the hunk is security-sensitive or ` +
  `destructive code. If unresolvable: git -C ${worktreePath} rebase --abort, and return ` +
  `verdict="unresolvable" naming the hunk and the criterion. Otherwise finish the skill — checks green, ` +
  `GIT_EDITOR=true git rebase --continue, still ONE commit with the trade-off notes in its message — and ` +
  `return verdict="resolved" with the trade-offs and the checks that ran.\n\n${GATE_RULE}`
// call with { schema: RESOLVE_SCHEMA, model: 'opus', effort: 'medium' }
// RESOLVE_SCHEMA: { verdict: 'resolved' | 'unresolvable', tradeoffs, checks, reason }
```

## What doesn't change

Everything else in [SKILL.md](SKILL.md) holds. The reviewer still never integrates — landing is a
separate stage after review, and a reviewer that rebases has raced the lock. Residue still becomes a
`chore(wip)` commit rather than being discarded, so `/land-local` never meets any. The Sweep still runs.
A landed branch is deleted by `/land-local`'s dispose step (`branch -d`, which refuses anything unmerged);
a branch that did not land survives the run with its work on it.

The report's **Branches ready to land** section becomes **Landed on trunk** — one line per issue with
its commit SHA, the resulting trunk SHA, and every conflict the resolver settled with its
trade-offs, so the human can check each dropped intent. Say plainly how far ahead of `origin` trunk
now sits, since nothing was pushed.
