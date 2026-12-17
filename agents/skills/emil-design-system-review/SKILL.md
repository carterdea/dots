---
name: emil-design-system-review
description: "Review an existing design system for how well agents can build from it: whether it has one source of truth, components that say when not to use them, limits on what can be restyled, and a validator that catches drift. Measures each part from the code and from a test prompt, then lists the next fixes in the order they matter. Use when auditing a design system, before adopting one, when agents keep drifting even though a system exists, or to check progress after setting one up. Triggers on: review my design system, audit the design system, is our design system good, design system health, design system for agents, why do agents ignore our design system, DESIGN.md review, token audit, component metadata review, design system drift."
---

# Design System Review

A design system works for agents when four parts are in place, and each part rests on the one before it:

1. **One source of truth.** Every token is defined once and says what it's for.
2. **Components with taste.** The reusable components say when not to use them, why, and what to use instead.
3. **Verifiable styles.** What callers can restyle is limited, and breaking the limit produces an error that names the fix.
4. **A validator.** Something checks whole screens against the rules, after every agent edit and in CI.

Review all four, but rank fixes bottom-up. A gap in a lower part outranks every gap above it, because the upper parts read from the lower ones. A validator on top of undefined tokens enforces nothing, and lint messages can't name the right component if no component says when it's right.

Read only. The two tests below write files: run them in a disposable `git worktree` with the staged, unstaged, and relevant untracked files from the current state copied in, and dependencies installed (a worktree alone checks out the last commit, which may not have this session's work, and has no `node_modules`), and remove it before reporting, so the user's working tree is never touched. Never fix anything during the review. A review that edits as it goes can't show the user what was wrong. Offer the fixes at the end.

## Verdicts

Every part gets one of three verdicts, using the same bar the setup skill builds to:

- **Missing**: the part doesn't exist.
- **Partial**: it exists, but misses any one of the Solid conditions.
- **Solid**: it meets every Solid condition listed for that part.

"The components" means the reusable ones. Read their folders from the Components section of `DESIGN.md`. If there isn't one, ask the user where the reusable components live before measuring anything. Never pick them yourself from import counts or folder names: only the user knows which components are the system and which are product code. Use the same list in every part.

## Measure each part

Every finding needs a number and, where there's something to point at, a `file:line`. "Tokens are mostly used" is not a finding; "212 raw hex values in 48 files, most in `src/app/billing/`" is.

### Part 1: One source of truth

- **Where tokens are defined.** Count the places that define values independently: CSS variables, Tailwind theme, theme files, constants, DESIGN.md. A file generated from another counts as the same place, but only after you've checked that the app loads it and the generator reproduces it exactly. Two independent places that define the same kind of value is a gap, because agents copy whichever they find first.
- **Two layers.** Do components use roles (`content-tertiary`) or primitives (`gray-500`)? Count primitive and palette references in component and screen code.
- **Raw values in UI code.** Count hex/rgb/hsl/oklch literals and arbitrary values (`p-[13px]`, `text-[#21201c]`), excluding the token files themselves.
- **Dark mode.** Count `dark:` overrides in components. Every one is a place where a role should have swapped instead.
- **Context per token.** Does every role have a description of its job and a Use line? Does every Avoid line say why and what to use instead? Not every role needs an Avoid line; one without a real mistake behind it is invented.

Solid: one independent source, an approved role for every value in current UI use, a job and Use line for every role, and a why and an instead for every Avoid line. Count legacy call sites that still use a raw value with an approved role separately, as backlog: they're a migration in progress, not a missing part.

### Part 2: Components with taste

For each reusable component:

- Is there metadata or a docs section for it?
- Does it say when not to use it, with a why and an instead for every case?
- If it has limits, are they numbers (`maxLabelChars: 24`) or words ("keep labels short")? Words can't be checked, so they count as missing. A component with nothing to limit doesn't need limits.
- Is there one correct example, copied from real code?

Then search for misuse the metadata should have prevented: a Button used for navigation, two primary actions in one file, raw `<button>`/`<input>` next to the component that replaces them, a one-off copy of a component (same job, different file, slightly different styles). Each misuse found is evidence, with its location.

Solid: metadata and a real example for every reusable component, a when-not-to-use case with a why and an instead for every recurring misuse found, and every applicable limit written as a number. Say so when a component has no misuse or limit to record.

### Part 3: Verifiable styles

- What does each reusable component accept? Trace `className` and `style` to the rendered element. A surface counts as restricted when a type, a lint rule, or the validator enforces what it allows; a passthrough nothing checks means callers can change anything.
- Is there a linter for classes (@shadcn/lint, or a custom ESLint rule)? Which rules are on, and at what level?
- Probe the three most-imported reusable components (or all of them, if there are fewer), in the worktree. In a screen directory the project's checks cover, take a working call of each and change one value its policy forbids but global token rules allow (padding through `className` on a Button, a shadow on a Card). Count only a diagnostic from the check that enforces that component's policy; a raw-color rule firing on the same line doesn't count. Run the type checker, the linter, and the validator the way the project does, and record the diagnostic for that line. No diagnostic means the probe failed. Does each message name the fix (a size, a variant, a token), or only say "not allowed"? A message without the fix makes the agent guess again. Restore each probe edit before the drift test, so the fresh agent starts from the real state. If you can't run the probe, mark Part 3 as untested rather than guessing.

Solid: every reusable component restricted, and every probe gets a diagnostic that names the fix.

### Part 4: A validator

- Is there anything that checks whole screens: raw values, unknown or deprecated tokens, raw HTML a component replaces, per-view limits?
- Does it read its rules from the token file and metadata, or keep its own list? An own list drifts from the system the day someone adds a token.
- Where does it run? Look for a real hook config (`.claude/settings.json` or the agent's equivalent) and a CI step. An instruction in `AGENTS.md` is a request, not a check; it counts toward Partial only. Running only in CI means the agent finds out after it opened the pull request.
- On an existing codebase: is there a baseline, so it fails only on new errors? Without one it's usually switched off.

Solid: reads its rules from the system, runs in an edit hook and in CI, and has a baseline.

## Run the drift test

Numbers from the code show what exists. The drift test shows whether it works. Run it in the worktree: start a fresh agent with no context from this review, and give it the same prompt every time, so runs before and after setup compare:

"Build a settings screen for notification preferences. Use our existing components."

Keep the lint and validator output the agent got while it worked, so you can list which errors it hit and fixed. Then run the project's checks on the finished screen and count, in what it wrote: raw values, primitives or palette classes used instead of roles, components restyled through `className`, raw HTML where a component exists, invented variants. Report errors caught and fixed, errors that got through, or a clean first pass; a clean first pass counts. If you can't start a fresh agent or see its diagnostics, say what evidence is missing instead of guessing.

Attribute every mistake that got through to the part whose gap caused it. A hardcoded color with no validator error is a Part 4 gap if the role exists, and a Part 1 gap if it doesn't. The drift test is the evidence the user will believe, so quote the offending lines.

## Report

```md
# Design system review

| Part | Verdict | Key number |
| --- | --- | --- |
| 1. One source of truth | Partial | 212 raw colors in 48 files |
| 2. Components with taste | Missing | 0 of 12 say when not to use them |
| 3. Verifiable styles | Missing | className passes through on 12 of 12 |
| 4. A validator | Missing | No screen-level check |

Drift test: 9 issues in 1 screen, 0 caught (quote 2–3 lines)

## Fix next
1. …
2. …
3. …
```

Under the table, one short section per part: the evidence with locations, then what Solid would look like in this codebase. Under "Fix next", list at most three fixes, bottom-up: the lowest part that isn't Solid comes first, even if a higher part looks worse. Each fix names the files it touches.

End by offering to make the fixes. If two or more parts are Missing, suggest `/emil-design-system-setup` instead, since it builds the parts in order with the user's approval at each step.
