---
name: fix-pr
description: Review an open pull request, fix every finding from the review, its comments (peers and bots) and its checks, push, and rewrite its description.
disable-model-invocation: true
argument-hint: "[<PR URL or number>, default the current branch's PR]"
---

# Fix PR

One open pull request comes out with every finding closed in its **ledger**, the branch pushed, and a description that
says what the PR does now. It sits between `/deliver`, which opens the PR, and `/merge`, which lands it.

The ledger is one row per finding: its source (link), what it asks, and how it closed: **fixed** (commit SHA),
**declined** (the reason, checked against the code), or **asked** (the question put to the user). Nothing leaves the
ledger open.

The repo's conventions are the ones [`deliver`](../deliver/SKILL.md) §0 reads: its tracker convention and its
instructions. Read them first.

## 1. Read the pull request

```sh
gh pr view <pr> --json number,url,title,body,state,isDraft,baseRefName,headRefName,mergeable
```

Stop and say why when it is not `OPEN`. The task is the one the head branch is named after, or the task link in the
body, read as the tracker convention says: it is the spec for step 2.

Work in the current checkout when it is on the head branch with a clean tree. Otherwise open a worktree on
`origin/<headRefName>` the way `deliver` §3 does, at the repo's worktree location under the name `pr-<number>`.

**Done when** the session sits on the head branch, level with `origin/<headRefName>`, and you can name the task or say
there is none.

## 2. Fill the ledger

Four sources, all of them, every run:

- **Comments.** `~/.claude/skills/fix-pr/pr-comments.sh <number>` prints every review thread, review body and
  conversation comment. Read each one whatever its author: a bot can carry a real finding, and a CI summary can too.
  Unresolved threads, outdated ones included, and every comment that asks for something become rows. A resolved
  thread or a comment that asks nothing does not.
- **Review.** Run `/code-review` with `origin/<baseRefName>` as the fixed point and the task as the spec. Each finding
  is a row.
- **Checks.** `gh pr checks <number>`: each failing check is a row, with its run URL and the failing step's log
  (`gh run view <run> --log-failed`).
- **Conflicts.** `mergeable` at `CONFLICTING` is a row.

Two sources raising the same thing make one row that cites both.

**Done when** every thread, review body and comment from the script is either a row or one you can say asks nothing,
and every `/code-review` finding and failing check has a row.

## 3. Close every row

Check each claim against the code before acting on it: a reviewer, bot or human, can be wrong or out of date. Then:

- **Fixed**: the smallest change that answers it, committed in the repo's convention, as in `git log`. Related rows can
  share a commit.
- **Declined**: the claim does not hold, or the fix would go against a documented rule. The reason cites the code or
  the rule.
- **Asked**: the answer is a product or design call the code cannot settle. Put the questions to the user together,
  once, and close the rows on their answers.

A failing test, and a finding that calls for a new test, follow the repo's rules on tests before anything changes. A
conflict is rebased onto `origin/<baseRefName>` with `resolving-merge-conflicts`.

**Done when** every row is fixed, declined or asked-and-answered, and `git status --porcelain` is empty.

## 4. Gate and push

Run the gate the way `deliver` §5 does, read by its exit status. When it fails, the failure is a new row: close it and
gate again.

Push. A rebase in step 3 pushes with `--force-with-lease`.

**Done when** the gate exits 0 on the tip you pushed and `git rev-parse HEAD` equals `origin/<headRefName>`.

## 5. Answer the threads

On each review thread that has a row, reply in the thread's language with the row's outcome: the commit SHA and one
line for fixed, the reason for declined. Resolve a fixed thread when a bot opened it; a person's thread stays open for
them to resolve. A conversation comment that had rows gets one reply listing them.

```sh
gh api graphql -f query='mutation($t:ID!,$b:String!){addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$t,body:$b}){comment{url}}}' -f t=<thread id> -f b=<reply>
gh api graphql -f query='mutation($t:ID!){resolveReviewThread(input:{threadId:$t}){thread{isResolved}}}' -f t=<thread id>
gh pr comment <number> --body-file -
```

**Done when** every thread with a row has your reply, and every bot thread you fixed shows `isResolved: true`.

## 6. Rewrite the description

Rewrite the body for a reviewer reading the PR as it stands now, never as a log of review rounds: first the task link
the tracker convention asks for, when there is a task, then why the change exists and what it changes. Keep what still
holds from the old body. Update the title too when the scope moved. Send it with `gh pr edit <number> --body-file -`.

**Done when** `gh pr view <number> --json body` shows the new body.

## 7. Report

When step 1 opened a worktree, clean it up the way `deliver` §8 does.

Then report: the PR's URL, the ledger as a table (source, finding, outcome), and the questions still waiting on
someone else, if any.
