---
name: prototype
description: Build several genuinely different, fully working versions of one piece of UI and put them behind a picker so Carter can flip through them live and pick one. Use before any non-trivial UI, layout, interaction, or copy change, when asked for design options or variants, or with "riff <variant>" or "keep <variant>".
---

# Prototype

Divergence first, then a pick, then integration. Never edit production components until Carter picks.

Adapted from Emil Kowalski's `prototype` skill. See [PROVENANCE.md](PROVENANCE.md).

## Rules

1. **Isolated surface.** Variants live only in the prototype surface. Nothing in production imports from it, and it is never committed.
2. **Diverge on a named axis.** Layout, density, interaction model, motion, information hierarchy, personality. If two variants differ only in color or copy, they are one variant; replace one. Sharing the project's tokens is not convergence.
3. **Every variant works.** Real interactions, real motion, product-shaped content with plausible names and numbers. No lorem ipsum, no dead buttons.
4. **Every variant meets the craft bar.** `emil-design-eng` for interaction and motion, plus the standing constraints in AGENTS.md: information-dense, no decorative chrome, minimal copy, no em dashes, the client's brand rather than an invented palette, no continuously repainting animation.
5. **The picker is chrome, not a contestant.** Build it from [PICKER.md](PICKER.md) verbatim. It never takes the project's look.

## Workflow

### 1. Scope

One piece per run. If the request spans several ("the dashboard"), take the highest-leverage piece, say why, and list the rest as follow-up runs. Restate the brief in one sentence: what it is, where it lives, what it must do.

### 2. Recon

Read the ground the variants stand on: framework, styling system, motion library, tokens (color, radius, spacing, type, easing), the product's personality, and where the piece renders (background, neighbors, viewport sizes). Every variant should look like it could ship in this product tomorrow.

With no project, use a plain light document: system font, neutral grays, one accent.

### 3. Directions

Default 3, at most 5. Before writing code, list each variant's name and axis. Names describe the direction ("Quiet", "Inline", "Dense"), never "Option A". Picker order gives each one a number too, so Carter can answer "2" or "Inline".

Done when every variant has a name and an axis and no two share an axis position.

### 4. Harness

- **Project with a dev server:** an isolated route (`/prototypes/<slug>` or the framework's equivalent), one file per variant plus a small harness. Reuse a running server (`portless list`) before starting one.
- **No dev server:** one self-contained HTML file with inline CSS and an inline classic script, no external scripts or stylesheets.

Render one variant at a time, full size, in realistic context: a toast over a page, a card among siblings, a button inside its form. No side-by-side thumbnails. Variant switches are instant; only the picker highlight moves.

### 5. Verify and hand off

Open the harness in the built-in browser. Flip through every variant, exercise every interaction, check desktop and mobile widths, and confirm a clean console. Fix anything off before showing it.

Then present the set and stop:

| # | Variant | Axis | Wins when | Costs |
| --- | --- | --- | --- | --- |
| 1 | Quiet | Borders over shadows, minimal motion | Daily-use tool surface | Least memorable |

Do not pre-pick in the table. If asked for a favorite, answer from the product's personality and how often the piece is used. If two variants converged while building, cut one and say so.

End with where it runs (URL or file path) and the keys: `1`-`N` or arrows to switch, `R` to replay. When a local path is useless (Carter is away, asks for a link, or the session is remote), publish the standalone file with the harness's publishing (the Artifact tool in Claude Code) and never claim it is hosted before that succeeds. A dev-server route has no standalone file: report its URL and say a hosted link is not available for it.

### 6. Promote

On a pick, integrate that variant in its real location using the project's conventions and tokens, run the project's narrow checks, then delete the prototype surface unless Carter asks to keep it. Confirm nothing imports from it.

## Invocations

| Input | Behavior |
| --- | --- |
| `<description>` | Scope, recon, 3 variants, picker, stop |
| `<description> x5` | Same with that many variants, capped at 5 |
| `riff <variant>` | Keep the harness; new set diverging around that direction |
| `keep <variant>` | Promote it and delete the prototype surface |
| `keep <variant>, leave the picker` | Promote it and keep the surface |
