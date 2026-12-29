# skills

A collection of agent skills.

## Available skills

- [orchestrate-implementation](orchestrate-implementation/SKILL.md) — Orchestrate implementation of an epic/task and its open sub-tasks end-to-end using parallel sub-agents in isolated git worktrees, with strict implement/review separation, per-tier model selection, and HITL escalation on risk.
- [orchestrate-backlog](orchestrate-backlog/SKILL.md) — Same fleet machinery aimed at the whole tracker instead of one epic: drains every open `ready-for-agent` issue, 4 tasks in flight at a time, landing each on its own branch without merging, pushing, or closing anything.
- [adversarial-code-review](adversarial-code-review/SKILL.md) — Red-team a diff one lens at a time (Bugs, Maintainability, Security, Standards, Spec), then refute every finding before it reaches you. Ships its own `rulebooks/`.
- [land-local](land-local/SKILL.md) — Land one finished branch onto its base branch (trunk by default, an epic's feature branch on request): rebase onto the base's current tip, re-run the gate, fast-forward the base, close the issue, and dispose of the branch and its worktree. The single-branch version of the act `orchestrate-backlog` performs in bulk.
- [deliver](deliver/SKILL.md) — Deliver one tracker task as an open pull request: read and take the task, build it in a fresh worktree, run the repo's gate, open the PR, move and comment on the task, then clean up. Everything repo-specific (statuses, worktree setup, test rules, gate) comes from the repo's tracker convention and instructions. Both orchestrators end with it when the tracker allows it.
- [fix-pr](fix-pr/SKILL.md) — Close every finding on an open pull request in one ledger: its review threads and comments (peers and bots), a `/code-review`, its failing checks and conflicts. Each is fixed, declined with a reason, or put to the user; then gate, push, answer the threads and rewrite the description.
- [merge](merge/SKILL.md) — Merge a green pull request with `gh`, tear down what its branch owns, resolve the error-tracker issues it fixes, close its task and clean up. With no PR, sweep merged worktrees and close the tasks production has shipped.
- [resolving-merge-conflicts](resolving-merge-conflicts/SKILL.md) — Resolve an in-progress merge or rebase hunk by hunk from each side's primary sources, run the repo's checks, and finish with a commit. Reproduced from [Matt Pocock's skill](https://github.com/mattpocock/skills) (MIT) after it was deprecated upstream.
- [implement](implement/SKILL.md) — Implement a piece of work from a spec or tickets, then review and commit it, with a caller-driven mode the two orchestrators run per unit of work. A visible change goes through `impeccable craft` when that skill is installed (optional, not in this repo), else through the project's `PRODUCT.md`/`DESIGN.md`. Reproduced from [Matt Pocock's skill](https://github.com/mattpocock/skills) (MIT), since upstream answers only to a person typing its name.
- [reconcile](reconcile/SKILL.md) — Reconcile one GitHub or ClickUp issue against the code and the tracker: a verdict with evidence per claim, then a proposed body rewrite or close (done / superseded / won't do) applied on your go-ahead.
- [research-dossier](research-dossier/SKILL.md) — Compile any topic into an evidence-graded dossier (guide, rulebook, sources) filed under one directory of the research repo and summarised in its README.
- [craft-variants](craft-variants/SKILL.md) — Generate several radically different, high-craft UI directions on one route, switchable live in the browser, then fold the winner up to production quality.
- [ui-grill](ui-grill/SKILL.md) — Grill the user relentlessly about a frontend/UI need until every design decision is crisp, then produce a confirmed design brief. Self-contained fusion of `grilling`'s interrogation discipline and `impeccable shape`'s UI-discovery structure.
- [shape-ticket](shape-ticket/SKILL.md) — Take a frontend ticket through `impeccable shape`, rewrite its body with the confirmed brief, and move it to `ready-for-agent`. Needs `impeccable`, which is not in this repo. Written in French.

The two orchestrators are siblings and share their failure-handling design — read both before changing either.

Both orchestrators run `implement` per unit of work in its caller-driven mode; link it with them.

`deliver`, `fix-pr` and `merge` are one task's path from PR to merge, and share the conventions `deliver` §0 reads.

`deliver` runs `implement` to build and reads `land-local`'s `GATE.md` to find the gate; link all three.

`implement` and both orchestrators read that `GATE.md` too, so that a gate the repo specifies in its `AGENTS.md`, `CLAUDE.md` or `CLAUDE.local.md` replaces their defaults. Link `land-local` with them.

`land-local` hands rebase conflicts to `resolving-merge-conflicts`; link both.

`orchestrate-implementation` runs `adversarial-code-review` as its act 2, so linking the orchestrator
without it leaves a fleet that builds and repairs but never reviews. Link both.

## Installing

This repo is the source of truth. Link each skill into your agent's skills directory rather than
copying it, so edits here take effect immediately:

```bash
ln -s "$PWD/orchestrate-implementation" ~/.claude/skills/orchestrate-implementation
ln -s "$PWD/orchestrate-backlog"        ~/.claude/skills/orchestrate-backlog
ln -s "$PWD/adversarial-code-review"    ~/.claude/skills/adversarial-code-review
ln -s "$PWD/research-dossier"           ~/.claude/skills/research-dossier
ln -s "$PWD/implement"                  ~/.claude/skills/implement
ln -s "$PWD/land-local"                 ~/.claude/skills/land-local
ln -s "$PWD/deliver"                    ~/.claude/skills/deliver
ln -s "$PWD/fix-pr"                     ~/.claude/skills/fix-pr
ln -s "$PWD/merge"                      ~/.claude/skills/merge
ln -s "$PWD/reconcile"                  ~/.claude/skills/reconcile
ln -s "$PWD/resolving-merge-conflicts"  ~/.claude/skills/resolving-merge-conflicts
ln -s "$PWD/craft-variants"             ~/.claude/skills/craft-variants
ln -s "$PWD/ui-grill"                   ~/.claude/skills/ui-grill
ln -s "$PWD/shape-ticket"               ~/.claude/skills/shape-ticket
```
