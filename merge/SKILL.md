---
name: merge
description: Merge a green pull request with gh, tear down what its branch owns, resolve the error-tracker issues it fixes, close its task and clean up; with no PR, sweep merged worktrees and close the tasks production has shipped.
disable-model-invocation: true
argument-hint: "[<PR URL or number>] [squash|rebase] [<closing status>]"
---

# Merge

A **merge** closes what `/deliver` opened: one green pull request goes onto its base through `gh`, the error-tracker
issues it fixes resolve, its task says so and closes, and nothing of the delivery stays on disk or deployed.

Arguments, in any order: the PR, the **method** (`squash` or `rebase`, chosen in step 1 when absent) and the **closing
status** (chosen in step 6 when absent). With no PR, run the [sweep](#sweep) instead.

## 0. Read the repo's conventions

Read what [`deliver`](../deliver/SKILL.md) §0 reads, the tracker convention and the repo's instructions, and resolve
from them:

- the **closing statuses**: the one for a task merged but not shipped yet, and the one for a task in production. A
  tracker with no statuses closes the task, or leaves that to the PR's closing keywords.
- the **shipped check**: how to tell whether a commit has reached production, such as a tag every release moves.
  Without one, every merge counts as not shipped yet.
- what the **branch owns** beyond its code, which the merge's branch deletion would orphan: a preview environment, and
  how to tear it down.
- the **error tracker**, if any: where a fixed issue is linked (the task, the PR body, a closed issue), its
  organization, and how to resolve an issue.
- any merge path the repo forbids, such as a landing workflow or a status that dispatches one.

**Done when** each one is resolved or stated absent.

## 1. Read the pull request

```sh
gh pr view <pr> --json number,url,title,state,isDraft,baseRefName,headRefName,headRefOid,mergeable,commits,body,closingIssuesReferences
```

The task is the one the head branch is named after, or the task link in the body. Confirm it in the tracker: a branch
that only looks like a task's is no task. With no task, everything but step 6 still runs.

The **error-tracker issues** are the ones the task, the PR body or an issue the PR closes (`closingIssuesReferences`,
read with `gh issue view <n> --json body,comments`) links to, in the repo's error tracker. Keep each one once.

With no method given, choose **rebase** when every commit stands alone: its subject follows the repo's commit
convention, and it fixes nothing another commit of the PR introduced. Review fixes, `fixup!`, `wip` or a single
commit → **squash**.

Stop and say why when the PR is a draft, targets anything but the repo's base branch, or is `CONFLICTING`. A PR already
`MERGED` is a resumed merge: skip to step 5.

**Done when** you can state the PR number, its head branch and `headRefOid`, the method and why, the task (name and
status) or that there is none, and the error-tracker issues or that there are none.

## 2. Wait for green

```sh
gh pr checks <pr>
```

Every check must pass. Pending checks: follow them in the background with `gh pr checks <pr> --watch --fail-fast`
(`run_in_background`) and come back when it exits. A failing check stops the merge: name it, give its run URL, and
leave the fix to the user. A failing test is triaged per the repo's rules on tests.

**Done when** `gh pr checks` lists every check as `pass`, or you have stopped on a failure.

## 3. Tear down what the branch owns

Skip this step when step 0 found nothing. Otherwise check whether the branch still has it, the way the repo's
instructions say (a deploy run newer than the last teardown, say), and tear it down before the merge deletes the branch
a teardown may need. Wait for the teardown in the background (`run_in_background`).

A failed teardown stops the merge: give its URL and ask whether to merge anyway.

**Done when** the branch owned nothing, or its teardown ended in success.

## 4. Merge

```sh
gh pr merge <pr> --squash    # or --rebase
```

Leave out `--delete-branch`: the host deletes the remote branch on merge when the repo is set to, and gh's local half
fails when the branch is checked out in a worktree. Step 7 removes the local one.

**Done when** `gh pr view <pr> --json state,mergeCommit` shows `MERGED`, and you have the commit the base took.

## 5. Resolve the error-tracker issues

Skip this step when step 1 found none. An issue already resolved or ignored is left as it is. Resolve the others the
way the repo's instructions say: in the next release when the merged commit is not shipped yet, which is every fresh
merge, so that a later release seeing it again reopens it as a regression; resolved outright when it is already
shipped (a resumed merge, or the sweep). Give the PR, the method and the short SHA as the reason, in the tracker's
language. A call that fails does not stop the merge: say which issue and why, and carry on.

**Done when** every issue found in step 1 is resolved, was already resolved or ignored, or is named with the error
that kept it open.

## 6. Close the task

Read the task's comments first. The one `/deliver` left when it opened the PR already says what the PR delivers; this
comment adds what has changed since, in the tracker's language: the PR merged (method, short SHA, link), what the
review fixed after that first comment, one line per teardown and resolved issue, and what is still open (a task this
one waits on, a manual check after the release). Drop a part that has nothing to say.

Then move the task to the closing status: the argument when one was given, else the shipped status when the merged
commit passes the shipped check and the merged one when it does not, which is every fresh merge. A task already in the
shipped status keeps it.

**Done when** the tracker shows the comment and the closing status.

## 7. Clean up

Work from the primary checkout (`ExitWorktree` with `action: "keep"` first if the session is in a worktree). The
worktree is the one `git worktree list --porcelain` shows on the head branch.

```sh
git fetch --prune origin
git -C <primary checkout> pull --ff-only                           # only when it is on the base and clean
git worktree remove <worktree>                                     # never --force: a dirty worktree is reported
[ "$(git rev-parse <branch>)" = "<headRefOid>" ] && git branch -D <branch>
git ls-remote --exit-code --heads origin <branch> && git push origin --delete <branch>
```

`-D` is needed because a squash leaves the branch unmerged in git's eyes; it runs only when the local tip is the
commit the host merged, so no local work is lost. Then remove whatever the repo's instructions say a worktree owns,
such as its own database or volumes; one still in use means that worktree's processes still run, which you report
rather than stop.

**Done when** no worktree is on the branch, the branch exists neither locally nor on origin, nothing the worktree owned
remains, and the primary checkout's base is at the merged commit; or you have said which one resisted and why.

Then report in a few lines: the commit the base took, the task as a markdown link with its status, the issues
resolved if any, what was torn down if anything, and what the clean-up removed.

## Sweep

With no PR, find what merges left behind, on disk and in the tracker. Read the repo's conventions first, as step 0
does.

**On disk.** The candidates are every worktree but the primary checkout, and every local branch whose upstream is gone
(`git branch -vv`, `: gone]`). For each one's branch:

```sh
gh pr list --head <branch> --state merged --json number,url,headRefOid,mergeCommit
```

A branch with a merged PR is swept: step 5 on the issues step 1 would find, step 6 only when its task has not reached
the shipped status, then step 7. What it owned is left to the repo's own reaping: the merge already deleted the ref a
teardown needs. A branch with no merged PR is left alone, even at the base's tip with nothing committed: another
session may be working in it.

**In the tracker.** Shipping moves nothing on its own, so tasks in the merged status wait here for the release that
took them. Skip this part when the tracker has no merged status or the repo no shipped check. List the user's tasks in
the merged status, and find each one's PR among the merged ones whose head branch is named after it. A task whose
merged commit now passes the shipped check moves to the shipped status, with a one-line comment giving the date of
the first release that shipped it, as the repo's instructions date a release. A task with no merged PR, or not shipped
yet, stays.

**Done when** every candidate branch is swept or left alone, and every task in the merged status is moved or kept,
each for a stated reason. Report them as one table: branch or task, PR, outcome.
