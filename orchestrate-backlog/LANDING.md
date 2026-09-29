# Landing mode

The default endpoint is **park**: each issue ends as one commit on its own branch. Landing — rebase
onto trunk, fast-forward trunk to the branch tip — is reached two ways, and the rules below hold for
both:

- **In-run**, when the user asks up front ("_when a task is done, rebase it over trunk and fast-forward
  trunk_"). That replaces the endpoint, so say once that it overrides [SKILL.md](SKILL.md)'s park rule,
  then build it into the script. Landing happens inside each lane, and **must be serialized**.
- **Post-run**, when [SKILL.md](SKILL.md) §5 asks and the user says land. The fleet is finished, so
  there is no pool to race: walk the branches one at a time, one sub-agent each, in the order they were
  produced. Skip the mutex — sequence is the lock. Everything else applies unchanged.

Landing one branch by hand is [`land`](../land/SKILL.md) — same sequence, same rules, no fleet
around it. This file is that act plus what concurrency demands.

Three rules make either path safe. Each is the fix for a specific way landing corrupts trunk.

## Serialize landing (in-run only)

Two lanes fast-forwarding trunk concurrently is a lost-update race. Put the whole sequence — rebase →
validate → `--ff-only` → comment → close → dispose — behind a mutex, so exactly one task is
integrating at any moment. Lanes still implement and review concurrently; only integration is
single-file.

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

## Rebase onto current trunk, then re-validate

A task's claim-time base is stale by the time it lands, because earlier tasks in the same run already
moved trunk. So rebase onto trunk's **current** tip, not the recorded base, and expect conflicts
between tasks that touch the same surface.

Rebase in a **landing worktree** for the branch (`git worktree add ../.afk-worktrees/land-<n>
afk/issue-<n>`): the reviewer already disposed of the issue's own worktree, and the primary checkout
holds trunk. A conflicted rebase then stops there, never in the checkout the fast-forward runs from.
Dispose of the landing worktree once the branch has landed or the rebase is aborted.

**A conflict goes to a resolver, not to HITL.** The landing agent stops with the rebase in progress,
neither resolving nor aborting it, and reports the conflicted paths. A dedicated resolver agent then
takes the worktree: Opus at `medium` effort, running the sibling
[`resolving-merge-conflicts`](../resolving-merge-conflicts/SKILL.md) skill. In-run, the resolver runs
inside the land lock, since trunk must not move while it works. The landing agent never edits a
conflicted file: it has not read either side's intent, and a wrong guess there reaches trunk unseen.

That skill assumes the operation must finish. Landing can escalate, so the resolver judges each hunk
first. The conflict is **unresolvable** when any hunk meets one of these:

- the two intents are incompatible and the stated goal (land issue #n on top of what trunk already
  holds, undoing none of it) cannot break the tie, because either choice drops behaviour an issue
  explicitly requires;
- carrying both intents needs new behaviour, beyond the mechanical glue the skill allows;
- the repo's checks cannot go green on the resolved tree without inventing behaviour;
- the hunk is security-sensitive or destructive code, where a wrong resolution would be silent.

Unresolvable: `git rebase --abort`, report the hunk and the criterion it met. Otherwise the resolver
carries the skill to its end (checks green, `GIT_EDITOR=true git rebase --continue`, still one commit,
trade-off notes in its message) and returns the trade-offs. The landing agent then resumes from the
gate below.

A resolver prompt, adapted from `orchestrate-implementation`'s:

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
  `return verdict="resolved" with the trade-offs and the checks that ran.`
// call with { schema: RESOLVE_SCHEMA, model: 'opus', effort: 'medium' }
// RESOLVE_SCHEMA: { verdict: 'resolved' | 'unresolvable', tradeoffs, checks, reason }
```

Then re-run the repo's full validation gate **after** the rebase. This is the point of the exercise: a
rebase onto another lane's work breaks code that passed in isolation, and only a post-rebase gate
catches it. If the gate still fails after a genuine fix attempt, or the resolver judged the conflict
unresolvable, the branch is left intact (abort any rebase still in progress), report `landed=false`
with HITL naming the reason, and land nothing. A red trunk costs the human more than an unlanded
branch.

Fast-forward from the primary checkout: `git -C <primary> merge --ff-only <branch>`. It must be a
fast-forward — you just rebased, so a refusal means something moved underneath you. Re-check trunk and
redo the rebase rather than substituting a merge commit or a reset. Never push: the remote stays the
human's, and a local trunk is cheap to reset if they dislike a landing.

## Close on land, and only on land

Once the work is on trunk, open is a lie. Closing is also what releases the dependents that
[SKILL.md](SKILL.md)'s starvation rule warns about — landing without closing leaves every dependent
issue at `blocked_by > 0` forever, so the round loop never discovers them and the run reports a dry
frontier over work it dropped.

Gate it on the fast-forward actually happening. A task that reported `landed=false` for any reason
stays open and assigned, exactly as in park mode.

## What doesn't change

Everything else in [SKILL.md](SKILL.md) holds. The reviewer still never integrates — landing is a
separate stage after review, and a reviewer that rebases has raced the lock. Residue still becomes a
`chore(wip)` commit rather than being discarded. The Sweep still runs. Branches still survive the run:
after landing they're merged into trunk, which is what makes `git branch -d` safe to offer in the
final report.

The report's **Branches ready to land** section becomes **Landed on trunk** — one line per issue with
its commit SHA, the resulting trunk SHA, and every conflict the resolver settled with its
trade-offs, so the human can check each dropped intent. Say plainly how far ahead
of `origin` trunk now sits, since nothing was pushed.
