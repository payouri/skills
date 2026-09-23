# Variant Switcher

How to mount N variants on one route and let the user flip between them live. Adapted from the prototype UI switcher. Framework-agnostic — translate the pseudo-code to the project's stack.

## Where to mount — prefer the real page

A variant is far easier to judge when it's **butting up against the rest of the app** — real header, real sidebar, real data, real density. An isolated route is a vacuum where every variant looks fine.

- **Preferred — existing page.** The route already exists. Render variants on the *same* route, gated by `?variant=`. All existing data fetching, params, and auth stay; only the rendered subtree swaps. Use this whenever there's a plausible page to host the variants — including for a new section/card/step that would *naturally live inside* an existing page.
- **Last resort — new throwaway route.** Only when the thing genuinely has no existing home (an entirely new top-level surface). Follow the project's routing convention; don't invent a new top-level structure. Put `variant` in the path/filename so it's obviously a prototype. Same `?variant=` pattern. Before choosing this, sanity-check that there's really no existing page to embed in.

## Wire the route

Keep all existing data fetching above the switcher; only the rendered subtree changes per variant.

```tsx
// pseudo-code — adapt to the project's framework/router
const variant = searchParams.get('variant') ?? 'A';
return (
  <>
    {variant === 'A' && <VariantA {...data} />}
    {variant === 'B' && <VariantB {...data} />}
    {variant === 'C' && <VariantC {...data} />}
    <VariantSwitcher variants={['A', 'B', 'C']} current={variant} />
  </>
);
```

## The floating bar

A small fixed-position bar, bottom-center, with three pieces:

- **Left arrow** — previous variant (wraps around).
- **Variant label** — the current key plus the variant's name if it has one, e.g. `B — Sidebar-led`.
- **Right arrow** — next variant (wraps around).

Behaviour:

- Clicking an arrow updates the URL search param via the framework's router (`router.replace` on Next, `navigate` on React Router, etc.) so the variant is **shareable and reload-stable**.
- Keyboard: `←` / `→` also cycle. **Do not** intercept arrow keys while an `<input>`, `<textarea>`, or `[contenteditable]` is focused.
- Visually distinct from the page (high-contrast pill, subtle shadow) so it's obviously *not* part of the design being evaluated.
- **Hidden in production** — gate on `process.env.NODE_ENV !== 'production'` (or the project's equivalent) so a stray merge can't ship the bar.

Put the switcher in one shared component so both mounting styles reuse it. Locate it wherever shared UI lives in the project.

## Code-sharing rule

Variants must be free to *disagree about structure*. A shared `<Header>` or shared data props are fine; a shared `<Layout>` defeats the point — each variant should be able to throw out the layout entirely. If two variants are sharing so much that they can only differ cosmetically, they aren't real variants.

## Read-only

Wire variants to read-only data or stubs. The question is "what should this look like", not "does the backend work". If a variant needs to mutate, point it at a stub.

## Teardown

After a winner is picked and folded in (see SKILL.md step 7): delete the losing variant components and the switcher. For a throwaway route, promote the winner to a real route and delete the throwaway one. Don't leave variants or the bar lying around — they rot fast and confuse the next reader.
