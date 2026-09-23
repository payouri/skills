# Fold-In

Turn the winning direction into real production code. This is the back half of `craft-variants`: a variant was picked (or a mix), and now it stops being an exploration and becomes the actual feature.

The variants were written **crafted-not-complete** — design laws and real content, but prototype scaffolding underneath (stub data, a `?variant=` route, `VariantB` names, no full state coverage). Fold-in is not a file move. It's a deliberate rewrite into the project's real conventions, plus the production-bar pass, plus a feedback loop until the user signs off.

**Don't promote prototype code as-is.** If you find yourself renaming `VariantB.tsx` to `Settings.tsx` and calling it done, stop — you've skipped the work.

## A. Lock the target

Before touching code, write down exactly what won, in one place (top-of-PR notes, a comment, or out loud to the user):

- **A single variant** — name it.
- **A mix** — e.g. "B's header + C's sidebar + A's empty state." This is the common and most valuable outcome. Resolve it now into one coherent spec: the source variants assumed different layouts, so the pieces won't compose for free. Name the conflicts (does C's sidebar fit B's header height? does A's empty state match the new layout's grid?) and decide each before implementing. A mix is a small design task, not a copy-paste.

If anything about the winner is still fuzzy, ask one clarifying round before building. Don't guess at a composition.

## B. Promote into real code

Rewrite the winner into how the project actually builds things:

- **Location.** Move it from the prototype scratch area to where real components/routes live. Follow the project's structure, don't invent one.
- **Real data.** Replace stubs and read-only props with the actual data layer — queries, loaders, mutations, types. Wire the real flows the prototype faked.
- **Reuse existing patterns.** Fold into the project's components, hooks, utilities, and types rather than carrying the variant's standalone versions. A variant was free to throw out the shared layout; the real implementation should rejoin it where it makes sense.
- **One component, not three.** The other variants and the switcher are about to be deleted — build the winner as if they never existed.

## C. Name things properly

The single most common way this phase ships broken: leaving prototype nomenclature in production. Purge it.

- **No `Variant`, `A`/`B`/`C`, or `prototype` tokens** anywhere that survives — component names, file names, props, CSS classes/`data-*`, test ids, route segments, comments.
- **Name by role and domain**, not by the exploration. The thing isn't `VariantB` — it's `SettingsSidebar`, `BillingPanel`, `usePlanSelection`. The name should tell the next reader what it *is*, with zero memory of the bake-off.
- **Match the project's conventions** — casing, file suffixes, folder grouping, how it names similar existing things. Read a neighbor file first.
- **Rename, don't alias.** Don't `export { VariantB as Settings }`. Rename at the source so the prototype name is gone, not hidden.

## D. Production-bar pass

Now apply the full **§Production bar** from [DESIGN-LAWS.md](DESIGN-LAWS.md) — this is where crafted-not-complete becomes complete:

- All states: default, hover, focus-visible, active, disabled, loading, error, success, empty, overflow, long/short text, first-run.
- Semantic markup, accessible names, keyboard paths, focus management.
- Responsive: composes across mobile / tablet / desktop, not just shrinks.
- Restrained, purposeful motion; reduced-motion respected.
- Real content, no dead controls or placeholder copy.
- Clean build, no console errors, no broken asset paths, no needless deps; edit source and run the project's build.

The variant only had to look right in its happy path. The feature has to survive every state.

## E. Feedback loop until sign-off

Fold-in is iterative, not one-shot. The feedback here is *refinement of the chosen direction* — different from the variant-selection feedback that picked it.

1. Get it running and look at it in the browser (read screenshots back; a screenshot you didn't look at doesn't count).
2. Show the user the real implementation in its primary state plus the key states (empty, error, responsive).
3. Take feedback — "spacing's too tight here," "this error copy is wrong," "the empty state should nudge toward X." Apply in tight loops and re-show.
4. Repeat until the user signs off. Don't declare done on the user's behalf; the sign-off is theirs.

Keep iterations small and visible. Surface what changed each pass rather than silently editing.

## F. Tear down the scaffold

Once the winner is real and signed off, remove every trace of the exploration:

- Delete the losing variant components and the switcher component/bar.
- Remove the `?variant=` handling; for a throwaway route, promote the winner to its real route and delete the throwaway one.
- Delete stub/mock data the variants used.
- Grep for leftover references (`Variant`, `variant=`, the switcher import, the prototype route) and confirm none survive. A stray switcher import that compiles is exactly what ships the bar to users.

## G. Capture and ship

- **Record the decision** durably: which direction won, the mix if any, and *why* — commit message, ADR, issue, or `NOTES.md`. The decision is the one artifact worth keeping from the whole exploration; the variant code was always disposable.
- Commit / open a PR per the project's normal flow. Branch first if on the default branch. Commit only when the user asks.
