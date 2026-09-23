# Design Laws

Condensed from the impeccable design system, self-contained so this skill works without `/impeccable` installed. If `/impeccable` *is* installed, its `reference/` files (`color-and-contrast.md`, `typography.md`, `spatial-design.md`, `motion-design.md`, `brand.md`, `product.md`) go deeper — consult them for the winner's production pass.

Every variant obeys these laws. The winner additionally clears the Production bar at the end.

## Setup

**Context.** Look for PRODUCT.md and DESIGN.md (case-insensitive) at the project root, then `.agents/context/`, then `docs/`.

- **PRODUCT.md** — users, brand, tone, anti-references, strategic principles. The strongest anti-slop signal: anti-references tell you what *not* to look like.
- **DESIGN.md** — colors, type, elevation, components. Use it as the shared substrate the variants build on.

If PRODUCT.md is missing or placeholder, don't invent a brand — ask the user for users + tone + 2-3 anti-references in one short round, then proceed.

**Register.** Every surface is **brand** (design IS the product — marketing, landing, campaign, portfolio) or **product** (design SERVES the product — app UI, dashboard, admin, tool). Priority: cue in the task → surface in focus → PRODUCT.md `register`. Brand tolerates louder color strategies and more expressive type; product leans restrained and legible. The laws below apply to both.

## Color

- Use **OKLCH**. Reduce chroma as lightness nears 0 or 100 — high chroma at the extremes looks garish.
- Never `#000` or `#fff`. Tint every neutral toward the brand hue (chroma 0.005–0.01).
- Pick a **color strategy** per variant before picking colors — this is a great axis to make variants diverge on:
  - **Restrained** — tinted neutrals + one accent ≤10%. Product default.
  - **Committed** — one saturated color carries 30–60% of the surface.
  - **Full palette** — 3–4 named roles, each used deliberately.
  - **Drenched** — the surface IS the color.
- The "one accent ≤10%" rule is **Restrained only**. Don't collapse every variant to Restrained by reflex — that erases the divergence.

## Theme

Dark vs. light is never a default. Before choosing, write one sentence of physical scene: who uses this, where, under what ambient light, in what mood. If the sentence doesn't force the answer, add detail until it does. "SRE glancing at incident severity on a 27-inch monitor at 2am in a dim room" forces dark; "observability dashboard" forces nothing.

## Typography

- Body line length 65–75ch.
- Hierarchy through scale + weight contrast (≥1.25 ratio between steps). No flat scales.

## Layout & spacing

- Vary spacing for rhythm. Identical padding everywhere is monotony.
- Cards are the lazy answer — use them only when truly the best affordance. Nested cards are always wrong.
- Don't wrap everything in a container. Most things don't need one.

## Motion

- Don't animate CSS layout properties.
- Ease out with exponential curves (ease-out-quart / quint / expo). No bounce, no elastic.

## Absolute bans

Match-and-refuse. About to write one of these? Rewrite the element with different structure.

- **Side-stripe borders** — colored `border-left`/`border-right` >1px as an accent. Use full borders, background tints, leading numbers/icons, or nothing.
- **Gradient text** — `background-clip: text` over a gradient. Use one solid color; emphasis via weight or size.
- **Glassmorphism as default** — decorative blur/glass. Rare and purposeful, or nothing.
- **The hero-metric template** — big number, small label, supporting stats, gradient accent. SaaS cliché.
- **Identical card grids** — same-sized icon + heading + text cards, repeated endlessly.
- **Modal as first thought** — exhaust inline / progressive alternatives first.

## Copy

- Every word earns its place. No restated headings, no intros repeating the title.
- **No em dashes** in UI copy (and not `--`). Use commas, colons, semicolons, periods, parentheses.

## The AI-slop test

If someone could look at the interface and say "AI made that" without doubt, it failed. Run two altitudes:

- **First-order** — could you guess theme + palette from the *category* alone ("observability → dark blue", "fintech → navy + gold", "crypto → neon on black")? That's the first training-data reflex. Rework the scene sentence and color strategy.
- **Second-order** — could you guess the aesthetic from *category + anti-references* ("AI tool that's not SaaS-cream → editorial-typographic")? That's the trap one tier deeper. Rework until neither answer is obvious.

For a variant set, the slop test has an extra edge: if all N variants would draw the same category guess, they aren't diverging enough — they're N flavors of one reflex.

## Production bar (winner only)

Apply when folding the chosen direction into the real code:

- **Real content** — no placeholder copy/images, dead links, fake controls, or unused scaffold.
- **Semantic first** — real headings, landmarks, labels, form associations, button/link semantics, accessible names, state announcements.
- **All states** — default, hover, focus-visible, active, disabled, loading, error, success, empty, overflow, long/short text, first-run.
- **Deliberate spacing & type** — no default gaps or accidental misalignment; clear hierarchy, readable measure, no overflow at any width.
- **Responsive** — composes (not just shrinks) across mobile / tablet / desktop.
- **Finished interaction** — keyboard paths, touch targets, feedback timing, no hover-only functionality.
- **Coherent icons** — the project's established set; don't mix libraries.
- **Premium, restrained motion** — purposeful, reduced-motion respected, no layout-property animation.
- **Technically clean** — production build passes, no console errors, no avoidable layout shift, no broken asset paths, no needless deps.
- **Respect the build pipeline** — edit source and run the project's build; never write to `dist/`/`build/`/`.next/` directly.
