# UI work

How [implement](SKILL.md) builds a **visible change**: the layer a user sees, on top of the logic §1
already built test-first. Take the [craft path](#the-craft-path) when this session can invoke
impeccable, and the [design-context path](#the-design-context-path) when it can't: impeccable's
`SKILL.md` is a template that only invocation fills in.

## The craft path

Run `/impeccable craft` with the spec as the feature to build. It runs as written: its Step 1 decides
whether the spec is already a confirmed brief, needs a compact shape or needs the full interview, and
its Step 5 is the [visual check](#visual-check).

When its setup runs `teach` or `document`, the `PRODUCT.md` or `DESIGN.md` it writes is project
context, not feature work: commit it alone, as a `docs` commit in the repo's convention, ahead of the
feature's commit.

### When a caller drives it

Nobody answers craft's gates, so:

- **The spec is the confirmed brief.** Skip `shape`, as craft's Step 1 allows.
- **A missing or placeholder `PRODUCT.md` is a gap to report.** Build from the spec, `DESIGN.md` and
  the existing components, and leave `teach` to a person.
- **Its "ask when uncertain" means decide and report**, as §1's caller rule says.
- **Its Step 6 presentation goes into your summary** — the key states, any deviation from the brief,
  the limits left — in place of its closing question.

## The design-context path

Find `PRODUCT.md` and `DESIGN.md`, case-insensitive, in the project root, then `.agents/context/`,
then `docs/` — the order impeccable's loader uses. What they say binds the visible layer: users, tone,
anti-references, tokens, components. Build it from the project's existing components and patterns,
consistent with the screens around it, then run the [visual check](#visual-check).

## Visual check

On the craft path, craft's Step 5 is this check. On the design-context path, look at the visible
change in a browser at mobile and desktop widths, against `DESIGN.md` when there is one and the
screens around it, and fix what doesn't match. On both:

- **Isolated when a caller drives it.** Other tasks run beside you in their own worktrees: start your
  own dev server on a free port, use your own browser page, and stop the server before you report.
- **Best effort.** When the check can't run — no browser tool, the app won't boot in the worktree, it
  needs a login or data you don't have — skip it, carry on to §2, and report why.
