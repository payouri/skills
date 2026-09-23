---
name: craft-variants
description: "Generate several radically different, high-craft UI directions on one route, switchable live in the browser, then fold the winner up to production quality. Use when the user wants to explore multiple polished design options before committing, compare UI directions side-by-side, says 'show me a few options', 'craft some variants', 'try a few designs', or 'I want to pick between designs', or wants prototype-style exploration held to a real craft bar. Not for backend logic (no UI), single-direction builds (use /impeccable craft), or rough throwaway sketches (use /prototype)."
argument-hint: "[feature or target] [--n=3]"
user-invocable: true
---

# Craft Variants

Generate **several radically different UI directions** for one feature — each held to a production craft bar, not a sketch — wired onto a single route so the user flips between them live, picks one (or steals bits from each), and folds the winner up to full production quality.

This is the merge of two ideas: **prototype's** "show me a few real options and let me choose in the browser" and **impeccable craft's** "every pixel is a committed, high-craft decision with no AI slop." The variants diverge in structure; the craft bar is constant.

**Core principle:** variants are *crafted, not complete*. Each obeys the design laws, the AI-slop bar, and uses real content — so they are fair to judge against each other and against the surrounding app. Full state coverage, a11y hardening, and responsive polish wait for the winner. Don't harden three designs you're about to throw two of away.

## Flow

### 1. Setup — context and register

Before any design, load project context and identify the register. See [DESIGN-LAWS.md](DESIGN-LAWS.md) §Setup.

- Find PRODUCT.md / DESIGN.md (project root, then `.agents/context/`, then `docs/`). PRODUCT.md gives users, tone, anti-references, principles. DESIGN.md gives colors, type, components. If PRODUCT.md is missing or placeholder, ask the user for the essentials in one short round rather than inventing them.
- **Register:** is this surface **brand** (design IS the product: landing, marketing, campaign) or **product** (design SERVES the product: app UI, dashboard, settings)? Cue in the task wins; else the surface in focus; else PRODUCT.md.

### 2. Diverge-shape — one quick round

Unlike `shape`, the goal here is **not** to converge on one direction — it's to pin the *fixed* constraints so the variants can diverge on everything else. Ask 2-3 questions max, then proceed:

- **Purpose & primary action** — what is this for, what's the one thing the user must do here.
- **Content & realistic data** — what real content/data appears, and its ranges (so variants aren't judged on lorem ipsum).
- **What must stay constant vs. what's open** — e.g. "the data is fixed, the layout is totally open" vs. "keep the existing header, vary the body."

Skip anything PRODUCT.md / DESIGN.md already answers. Don't run a discovery interview to converge on a single look — that defeats the point.

Write the plan in one line: *"Three variants of the settings page, switchable via `?variant=`, on the existing `/settings` route — data fixed, layout open."*

### 3. Generate N variants

Default **3**. Cap at **5** — beyond that they stop being radically different and become noise. Override with `--n=`.

Each variant must:

- Be **structurally different** — different layout, information hierarchy, and primary affordance. Not three card grids in different colors; not palette swaps. If two drafts come out similar, redo one with explicit "do not reuse that structure" guidance.
- Obey the **design laws** and pass the **AI-slop test** — see [DESIGN-LAWS.md](DESIGN-LAWS.md). Every variant picks a deliberate color strategy and a theme justified by a scene sentence. A variant that trips an absolute ban gets rewritten, not shipped as an "option."
- Use **real content** and the project's existing component/styling system and icon set.
- Export a clear named component: `VariantA`, `VariantB`, `VariantC`, each with a one-line name (e.g. `B — Sidebar-led`).

Make the variants genuinely *disagree* about the design — that disagreement is the whole value. Push each to be the best version of its own idea, not a safe middle.

### 4. Wire the switcher

Mount the variants on a single route gated by `?variant=`, with a floating bottom bar to flip between them. Prefer hosting inside the **real existing page** (real header, sidebar, data, density) over an isolated route — a variant in a vacuum hides problems. Full spec: [SWITCHER.md](SWITCHER.md).

### 5. Iterate visually

Look at each variant in the browser like a designer would (connected browser, screenshot tool, or ask the user). If your tool returns a file path, read the PNG back — a screenshot you didn't look at doesn't count.

Per variant, critique honestly against the design laws and the AI-slop test, then patch material defects. Don't invent defects to look diligent. Each variant should be defensible on its own terms before you hand them over.

### 6. Hand over and pick

Surface the URL and the `?variant=` keys. The most useful feedback is usually **"I want the header from B with the sidebar from C"** — that combination is the actual design. Help the user converge on the winner (possibly a mix).

### 7. Fold the winner up

Once a direction wins — or a mix wins — turn it into real production code: lock the target, promote it out of the prototype scaffold, name things properly (no `VariantB` survives), apply the full production bar, iterate on feedback until the user signs off, tear down the losing variants and switcher, and capture the decision. This is its own disciplined phase — follow [FOLD-IN.md](FOLD-IN.md).

## Anti-patterns

- **Variants that differ only in color or copy.** That's a tweak, not a direction.
- **Hardening every variant before a winner is picked.** Wasted work; harden the winner only.
- **An isolated empty route** when a populated real page exists to host them.
- **Shipping the switcher or losing variants** — gate the bar on non-production and delete after.
- **Promoting variant code straight to production** without the §Production bar pass. It was written crafted-not-complete.
