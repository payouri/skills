---
name: reconcile
description: Reconcile a GitHub or ClickUp issue against the code and the tracker — a verdict with evidence per claim, then fix the body or close it.
disable-model-invocation: true
---

# Reconcile

Reconcile one issue against reality: test every claim it makes, then land a verdict that **changes the issue**.

Takes one issue URL as argument. No URL in the argument or the conversation → ask for one.

## Tracker

- `github.com/<owner>/<repo>/issues/<n>` — read with `gh issue view <n> --repo <owner>/<repo> --comments`; write with `gh issue edit` / `gh issue close --reason`.
- `app.clickup.com/t/<id>` — read and write with the ClickUp MCP tools. If that connector is unauthorized, say so and stop.

## 1. Read the whole thing

Body, comments, status and labels, assignee, linked PRs and issues, parent and sub-tasks. When the issue points at this repo, also read what has landed since it was filed (`git log --since='<created date>' --oneline`).

Completion: you can state the ask in one sentence, and you have listed every link the issue leans on.

## 2. Enumerate the claims

Rewrite the issue as a numbered list of falsifiable claims. Kinds:

- **code claim** — "X does Y", "X is missing", "X is called Z"
- **behaviour claim** — the repro steps and the symptom
- **reference claim** — this file, function, endpoint, config key, or ticket exists and is named this
- **premise claim** — the reason the work is worth doing: a dependency, a deadline, a feature it serves, a user who asked

Acceptance criteria are claims too — each one asserts "this is not yet true".

Completion: every sentence of the body that asserts something appears in the list.

## 3. Test each claim — evidence or nothing

Read the code, run the repro, grep for the renamed symbol, open the linked PR. Search the tracker for work that already covers this, by domain concept rather than by the issue's wording.

Each claim gets one verdict, and each verdict cites its evidence:

- **holds** — cite `file:line`, command output, or a commit
- **drifted** — true when filed, false now; cite what changed (commit, PR, rename)
- **false** — never true; cite what you found instead
- **unverifiable** — it rests on something out of reach (prod data, a third party, a product decision); name what is missing

Completion: every numbered claim carries a verdict and a citation. An unverifiable claim is a finding that steers the verdict toward *needs human*, not a blank to skip.

## 4. Land the verdict

Pick one for the issue as a whole:

- **live** — the ask stands and the body still describes it. Leave it; report why it survived.
- **drifted** — the ask stands, the body lies: stale paths, renamed symbols, a repro that no longer reproduces, work partly landed. Rewrite the body.
- **done** — the code already does it. Close as completed, citing the commit or PR that did it.
- **superseded** — another issue or PR covers it. Close as not planned, linking the survivor.
- **won't do** — the premise is gone: the feature was cut, the dependency died, the path was abandoned. Close as not planned, naming the dead premise.
- **needs human** — the verdict hinges on an unverifiable claim or a product call. Comment with what you established and the one precise question that unblocks it.

## 5. Report, then write

Report to the user: the verdict, one line per claim (number, verdict, citation), and the exact write you propose — the body diff, the close reason, the comment text. Wait for the go-ahead, then apply it. Nothing reaches the tracker before then.

An edited body keeps the reporter's voice and their original ask; correct what drifted and end with a short note of what you changed — `Updated 2026-09-22: paths corrected after abc1234; original repro no longer reproduces.`
