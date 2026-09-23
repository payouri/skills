---
name: ui-grill
description: Grill the user relentlessly about a frontend or UI need until every design decision is crisp, then produce a confirmed design brief. Use when the user wants to shape a UI feature under interrogation, stress-test a frontend plan before building it, or uses 'grill' language about a UI/frontend surface. Do NOT use this for direct implementation or one-shot polish of existing UI — use impeccable's craft/shape flow for that; reach for this skill when the interrogation itself, not the output, is the point. Does not write code and does not require impeccable to be installed.
argument-hint: "[feature or UI need]"
license: GPL-3.0
---

Interview the user relentlessly about a frontend or UI need until every answer is crisp, then produce a design brief they confirm before any code is written. Fuses `grilling`'s interrogation discipline with `impeccable shape`'s UI-discovery structure. Self-contained: works whether or not `grilling` or `impeccable` are installed.

**Attribution**: the Design Direction questions and anti-pattern defaults below are adapted from Anthropic's frontend-design skill (Apache 2.0), via the `impeccable` skill.

**Crisp** is the bar the whole skill runs on. A vague color strategy, a "modern and clean" reference, a mushy scene sentence — none of these are crisp. Don't accept them as answers; push back and ask again.

## Setup

Check the project root for `PRODUCT.md` and `DESIGN.md` (case-insensitive). If either exists, read it and skip any question it already answers directly — say out loud which questions you're skipping and why. If neither exists, proceed straight to discovery.

## Phase 1: Discovery interview

**No design decisions and no code during this phase.**

Cover the six categories below. Batch questions that don't depend on each other into one round; serialize anything that depends on a prior answer (the scene sentence depends on knowing who the user is and where, from Purpose & Context, so it can't be asked in the same breath). One round per category is the default; add a second only if the first leaves a material gap.

For every question, give your own recommended answer and ask the user to confirm or override it — assert-then-confirm, not an open-ended menu, whenever context already makes one option obvious. Use the harness's structured question tool when one exists; otherwise ask directly in chat and wait for a reply before continuing.

### Purpose & Context
- What is this feature for, what problem does it solve?
- Who specifically uses it — role, context, frequency, not "users"?
- What does success look like?
- What's the user's state of mind on arrival — rushed, exploring, anxious, focused?

### Content & Data
- What content or data does it show or collect, at what realistic range (min / typical / max)?
- What are the edge cases — empty, error, first-time, power user?
- What's dynamic, and how often does it change?
- What real visual assets are involved — images, illustrations, icons, diagrams?

### Design Direction — grill hardest here
Force a decision on each front. Refuse adjectives ("modern", "clean", "premium") as answers on their own; push for the concrete thing underneath.

- **Color strategy** — Restrained (tinted neutrals + one accent ≤10%) / Committed (one saturated color carries 30–60% of the surface) / Full palette (3–4 named roles) / Drenched (the surface is the color). Which, and why does this surface earn it?
- **Theme, via scene sentence** — one sentence of physical context: who, where, what ambient light, what mood. It must be concrete enough to force dark vs light on its own; if it doesn't, add detail until it does.
- **Named anchor references** — 2–3 specific products, brands, or objects. Not adjectives.
- **Category-reflex check** — would someone guess this theme and palette from the category alone ("fintech → navy and gold", "healthcare → white and teal")? If yes, it isn't crisp yet: rework the scene sentence or color strategy until the answer stops being obvious from the domain.

### Scope
- Fidelity: sketch / mid-fi / high-fi / production-ready?
- Breadth: one screen / a flow / a whole surface?
- Interactivity: static visual / interactive prototype / shipped-quality component?
- Time intent: quick exploration, or polish until it ships?

### Constraints
- Technical — framework, performance budget, browser support?
- Content — localization, dynamic text length, user-generated content?
- Mobile / responsive requirements?
- Accessibility beyond WCAG AA?

### Anti-Goals
- What should this NOT be? What's the biggest risk of getting it wrong?
- Name these defaults once, then ask if any should be allowed for a specific reason: no side-stripe borders as accents, no gradient text, no glassmorphism as decoration, no hero-metric template (big number + label + gradient accent), no identical repeated card grids, no modal as first instinct.

## Phase 1.5: Visual direction probe (capability-gated)

After discovery, before the brief: if this harness has native image generation, the work is net-new or directionally ambiguous, and fidelity is mid-fi or higher — generate 2–4 distinct visual-direction probes, differing in hierarchy, density, typographic voice, or color strategy, not palette tweaks. Ask which direction feels closest and what should carry forward; revise the brief inputs if a probe reveals a mismatch.

If this harness lacks native image generation, say so in one line and move on. Don't ask the user to install anything to get it.

## Phase 2: Design brief

Choose the shape:

- **Compact** (3–5 bullets) — discovery was crisp and scope/direction were clear from the start. End with a specific confirm-or-override question.
- **Full** — the task is genuinely ambiguous, multi-screen, or was requested as a standalone shaping step. Sections: Feature Summary · Primary User Action · Design Direction (color strategy + scene sentence + anchor references) · Scope · Layout Strategy · Key States (default, empty, loading, error, success, edge cases) · Interaction Model · Content Requirements · Open Questions (assert a default for each rather than listing an unresolved question).

If `impeccable` is available in this environment, note that `impeccable craft` can build directly from this brief; otherwise note the brief is ready for direct implementation.

**Present the brief and stop.** Wait for explicit confirmation before any implementation happens, even when the brief looks obviously right. If the user disagrees, go back to the relevant discovery question — don't patch the brief in isolation.
