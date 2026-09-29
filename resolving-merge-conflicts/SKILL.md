---
name: resolving-merge-conflicts
description: Resolves an in-progress git merge or rebase hunk by hunk from each side's primary sources (commits, PRs, issues), runs the repo's checks, and finishes the operation with a commit. Use when git stopped with "CONFLICT (content)", `git status` shows "both modified", conflict markers (`<<<<<<<`) are in the tree, or a rebase is stuck on a commit. Not for a merge that already finished but misbehaves (use diagnosing-bugs), nor for deciding whether to merge at all.
---

# Resolving merge conflicts

A conflict is two **intents** colliding, not two blocks of text. Resolve each hunk by choosing
between intents you have read at their **primary source**, then carry the operation through to a
finished commit. The merge is going to happen: whether it should was decided before this skill ran,
so `--abort` is not a move here.

## 1. Read the state

`git status` names the operation, the conflicted files, and for a rebase which commit of how many
is stopped. Name the merge's **stated goal**: the branch or PR coming in, the rebase target, what
the user asked for. It is the tie-breaker in step 3.

During a rebase the labels swap: `ours` / `HEAD` is the base being rebased onto, `theirs` is the
commit being replayed. Read every hunk with that in mind.

**Done when** you can say in one line: the operation, the two sides, the stated goal, and every
conflicted file.

## 2. Find the primary sources

Go through the history before the diff. For every conflicted hunk, find out why each side exists:

- `git checkout --conflict=zdiff3 <file>` rewrites the markers to show the common ancestor as well,
  so you see what each side *changed* and not only where it ended up.
- `git log --merge -p -- <file>` lists the commits on both sides that touched the file (merge,
  rebase and cherry-pick alike).
- Read each commit message, then its PR (`gh pr list --search <sha> --state all`), then the issue
  the PR closes.

**Done when** every hunk has, for each side, a quoted commit message, PR or issue stating its
intent, or an explicit note that the side has no source beyond its diff.

## 3. Resolve each hunk

- **Compatible intents**: the result carries both behaviours.
- **Incompatible intents**: keep the side matching the stated goal, and write down what was
  dropped and why. The **trade-off** note goes into the commit message in step 5.
- Every behaviour in the result was on one side or the other. The only new lines are the
  mechanical glue that joins them: an updated call site, a merged import list.

Then sweep the code git merged cleanly. When one side renamed, moved or deleted something, search
for uses of it that the other side added: a clean textual merge can still be semantically broken.

**Done when** `git diff --name-only --diff-filter=U` is empty, `git grep -nE '^(<{7}|>{7})'` finds
no markers, and every hunk either carries both intents or has a trade-off note.

## 4. Run the checks

Find the repo's own gate. Look in `AGENTS.md` / `CLAUDE.md`, the `package.json` scripts or
`Makefile`, and the CI workflow, in that order. Run all of it: typecheck, tests, lint and format. A
merge is the easiest place to produce code that satisfies both branches and passes neither's
tests. Fix what the merge broke to the step-3 standard: both intents kept, nothing invented.

**Done when** every check you found has run green on the resolved tree, or you have said the repo
has none.

## 5. Finish the operation

Stage everything and complete it. Use `GIT_EDITOR=true` so git does not stop on an editor.

- **Merge**: `git commit`. Keep git's merge message and append the trade-off notes.
- **Rebase**: `GIT_EDITOR=true git rebase --continue`. Each later stop on a conflict goes back
  through step 1 for that commit.

**Done when** no operation is in progress (`git status` names none), the tree is clean, and a
rebase has replayed every commit. Report each trade-off and the checks that ran.
