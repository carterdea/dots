---
name: prototype
description: Build several genuinely different, fully working versions of one piece of UI and put them behind a picker so Carter can flip through them live and pick one. Use before any non-trivial UI, layout, interaction, or copy change, when asked for design options or variants, when unsure which approach to take, or with "riff", "tune", "mix", or "keep" followed by a variant name.
---

# Prototype

Divergence first, then a pick, then integration. Never edit production components until Carter picks. If the decision is already made, build the one thing instead.

Adapted from Emil Kowalski's `prototype` skill. See [PROVENANCE.md](PROVENANCE.md).

## Rules

1. **Throwaway surface.** Variants live only in the prototype surface. Nothing in production imports from it, it is never committed, and it is deleted on `keep`.
2. **Real materials, worst content.** The project's fonts and tokens, plus its real components when the harness is a route. Fill every variant with the content that breaks it: the longest real name, two-line titles, forty rows, the empty state. No lorem ipsum.
3. **Diverge on a named axis.** Layout, density, interaction model, motion, information hierarchy, personality. If two variants differ only in color or copy, they are one variant; replace one. Sharing the project's tokens is not convergence.
4. **Every variant works.** Real interactions, real motion, real states. No dead buttons.
5. **Every variant meets the craft bar.** Check each one against `emil-ui-review` and the AGENTS.md standing constraints: information-dense, no decorative chrome, minimal copy, no em dashes, the client's brand rather than an invented palette, no continuously repainting animation.
6. **The picker is chrome, not a contestant.** Build it from [PICKER.md](PICKER.md) verbatim. It never takes the project's look.

## Workflow

### 1. Scope

One piece per run. If the request spans several ("the dashboard"), take the highest-leverage piece, say why, and list the rest as follow-up runs. Restate the brief in one sentence: what it is, where it lives, what it must do.

### 2. Recon

Read the ground the variants stand on: framework, styling system, motion library, tokens (color, radius, spacing, type, easing), existing components the piece would use, the product's personality, and where the piece renders (background, neighbors, viewport sizes). If the piece already exists, the current version is variant 1, unchanged; in an HTML harness, rebuild it faithfully and say it is a copy.

With no project, use a plain light document: system font, neutral grays, one accent.

### 3. Loadout

Before writing variant code, load the craft skills the brief touches and apply them to every variant equally: `emil-design-foundations` always; `emil-typography` for text-led pieces; `emil-color` for palette or theme; `emil-surfaces` for cards, modals, and anything that stacks; `emil-animate` for motion; `emil-forms-and-inputs` for inputs and buttons. Run `emil-ui-polish` and `emil-touch-and-accessibility` before Carter sees the picker.

### 4. Directions

Default 3, at most 5. Before writing code, list each variant's name and axis. Names describe the direction ("Quiet", "Inline", "Dense"), never "Option A". Picker order gives each one a number too, so Carter can answer "2" or "Inline".

Done when every variant has a name and an axis and no two share an axis position.

### 5. Harness

Never start a server for a prototype. Pick the surface by two checks: is this checkout's dev server already running (its own `portless list` entry, not another worktree's), and does the piece use reusable components the app already has?

- **Both:** a throwaway route on that running server (`/prototypes/<slug>` or the framework's equivalent), one file per variant plus a small harness, importing the real components. Say which components made the route worth it.
- **Otherwise:** one self-contained file at `.prototypes/<slug>.html` in the project root, ignored globally by git. If the piece would use reusable components but no server is running, name them in the hand-off so Carter can start one and rerun it on real components. Load Tailwind 4 with `<script src="https://cdn.jsdelivr.net/npm/@tailwindcss/browser@4"></script>`, put the project's tokens in a `<style type="text/tailwindcss">` `@theme` block, and keep motion in CSS or the Web Animations API. Nothing else external.

Render one variant at a time, full size, in realistic context: a toast over a page, a card among siblings, a button inside its form. No side-by-side thumbnails. Variant switches are instant; only the picker highlight moves.

When the brief has numbers in it (duration, easing, spring, blur, radius, offset), add the panel from [CONTROLS.md](CONTROLS.md).

### 6. Verify and hand off

Open a route harness in the built-in browser. Open an HTML harness with `agent-browser` instead: the built-in browser blocks the Tailwind script on local files, and regular Chrome does not. Flip through every variant, exercise every interaction, check desktop and mobile widths, and confirm a clean console. Fix anything off before showing it.

Then present the set and stop:

| # | Variant | Axis | Wins when | Costs |
| --- | --- | --- | --- | --- |
| 1 | Quiet | Borders over shadows, minimal motion | Daily-use tool surface | Least memorable |

Do not pre-pick in the table. If asked for a favorite, answer from the product's personality and how often the piece is used. If two variants converged while building, cut one and say so.

End with a clickable absolute link (the route's full URL, or a URL-encoded `file://` link to the full path), open that same link in Carter's browser, and give the keys: `1`-`N` or arrows to switch, `R` to replay. If Carter's reply names parts of more than one variant ("Quiet, but with Dense's header"), run [MIX.md](MIX.md) instead of asking for a description.

Before asking for a pick in a later turn or from another session, check the link still opens. If the file is gone, rebuild it first.

### 7. Promote

On a pick, first write the decision in the reply: the direction, the final values, and each rejected option with why. Then integrate that variant in its real location using the project's conventions and tokens, run the project's narrow checks, and delete the prototype surface unless Carter asks to keep it. Confirm nothing imports from it.

```md
Dropdown entrance, decided from .prototypes/dropdown.html
- Direction: scale + fade, not slide
- scale from 0.95, opacity 0 to 1, 180ms enter, 140ms exit, cubic-bezier(0.32, 0.72, 0, 1)
- Rejected: slide-down felt heavy at 200ms and jittery below it
```

## Invocations

| Input | Behavior |
| --- | --- |
| `<description>` | Scope, recon, loadout, 3 variants, picker, stop |
| `<description> x5` | Same with that many variants, capped at 5 |
| `riff <variant>` | Keep the harness; new set diverging around that direction |
| `tune <variant>` | Keep one variant and put its numbers on the [CONTROLS.md](CONTROLS.md) panel |
| `mix <variant>` | Keep that variant as the base and pick parts of the others with [MIX.md](MIX.md) |
| `keep <variant>` | Write the decision, promote it, delete the prototype surface |
| `keep <variant>, leave the picker` | Same, but keep the surface |
