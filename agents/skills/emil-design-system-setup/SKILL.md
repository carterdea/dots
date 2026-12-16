---
name: emil-design-system-setup
description: "Set up a design system agents can build from, on a new project or an existing codebase: a DESIGN.md as the one source of truth, metadata next to every reusable component, lint rules that limit what can be restyled, and a validator that runs after every agent edit and in CI. On an existing codebase it starts from the code that's already there; on a new one, from a few questions before the first screen. Use when setting up a design system, when there is no DESIGN.md yet, when tokens or components exist but nothing stops anyone from ignoring them, or when agents keep drifting from the look of the product. Triggers on: set up a design system, create a design system, design system from scratch, new project design system, start a design system, systemize, design tokens, semantic tokens, component metadata, whenNotToUse, @shadcn/lint, design system linter, design system validator, ds:validate, every screen looks slightly different, one-off components."
---

# Design System Setup

Four parts, in this order: one source of truth, components with taste, verifiable styles, a validator. Each part reads from the one before it. Metadata points at tokens, lint rules point at metadata, the validator reads both. Never start a part before the previous one is done. A validator built on top of tokens that aren't decided yet only enforces the mess.

The agent does the counting and the user does the judgment. Each step below separates the two. Never name a role, merge two values, or write an "Avoid" or `whenNotToUse` line without the user approving it. Those lines carry their taste, and a guessed one looks exactly like a decided one.

## Where to start

Start on a clean working tree, so every file this skill writes shows up in `git status`. Use the files below to locate each part, check each against that part's requirements below, and resume at the first unmet requirement:

1. `DESIGN.md`, and a generated theme that matches it
2. the reusable component folders listed in `DESIGN.md`, and a `*.meta.ts` file for every component in them
3. @shadcn/lint rules in the lint config, or narrowed component props
4. `scripts/ds-validate.ts`, its baseline, the hook, and the CI step

Check the files, not the git log. Commit messages are lost to squashes and rebases, and a part can exist and still be broken.

At the end of each part, offer a commit with only that part's files, so the user can stop and pick up later.

If there's no UI code to count yet (a fresh scaffold, or a handful of starter files), the project is new. Follow the **New project** notes in each part. They replace counting with questions, and since nothing exists yet, every check starts strict with no baseline. Say which path you're on before starting.

## Part 1: One source of truth

### Count

Read the code before proposing anything. List every raw value used in UI code, with how often it appears and two example files:

- colors (hex, rgb, hsl, oklch, Tailwind palette classes like `bg-gray-100`)
- font sizes, weights, line heights, letter spacing
- radii, spacing values, shadows, durations and easings

Also list where values are already defined: CSS variables, Tailwind theme, theme files. If tokens already exist, they are the starting point. Map raw values onto them instead of proposing a parallel set. Keep the old names working by listing them in `DESIGN.md` as deprecated aliases of the new roles, so the generated output still defines them.

### New project

There is nothing to count, so ask instead, in one message:

- What the product is, and who uses it.
- One or two products whose look is close to what they want.
- The accent color, if they have one.
- Light, dark, or both.
- How dense the screens are: a data-heavy tool or a calm consumer app.

Then propose the smallest set that covers the first screens, as one table per kind of value with the job of each token:

- primitives: one neutral scale and the accent
- roles: `surface` (page, raised, sunken), `content` (primary, secondary, tertiary), `border` (default, strong), `accent`, `danger`
- 5 type sizes, 3 radii, 2 shadows, 2 durations, and the default Tailwind spacing scale

Add a token only when the user names a job no existing token does, the same test as merging, in reverse. Every token is one more choice an agent can get wrong. Adding one later is a line in `DESIGN.md`; removing one means editing every call site that used it.

Check every `content` role against every surface it sits on and report the contrast ratios; body text needs 4.5:1. Then name the roles as below, with descriptions and Use lines from the jobs the user approved, and skip the merge step. Write no Avoid lines yet: there's no real mistake to prevent. Tell the user they come from the first screens, the first time an agent picks the wrong role.

### Propose merges, then ask

Proximity shortlists a merge. The job decides it.

```
Two values differ by…
 ├── colors: ≤ 0.02 apart in both OKLCH lightness and chroma, and hue within 10°
 │   (skip the hue check when both chromas are below 0.02, every gray qualifies)
 │     → shortlist
 ├── sizes and radii: ≤ 1px → shortlist
 └── anything more → keep both
```

For each shortlisted group, check where each value is used. If they're used for the same job, propose merging into the most-used value, since that's the one the product already looks like. If they do different jobs (a border and disabled text), keep both, even when they look the same today: they need to change independently.

Show all proposals as one sorted table per kind of value (values, counts, where they're used, kept value), not one question per pair. Thirty-one grays as thirty questions is a review nobody finishes. Wait for approval.

### Name roles, then ask

Primitives get scale names with no meaning (`sand.1000`). Roles get names that say the job (`content-tertiary`, `surface-sunken`). Components only ever use roles, because a primitive says nothing about the job and the agent picks it by color alone. Dark mode is the same roles pointing at different primitives, never `dark:` overrides in components, because a `dark:` override is a second definition the validator can't see.

For every role, draft a description and a Use line from how the value is used in the code today. Draft an Avoid line only where the code shows a real mistake to prevent, and make it name why and what to use instead:

```md
- **content-tertiary**: Field labels, step counters and metadata.
  - Use: Labels above inputs, "Step 2 of 4", timestamps.
  - Avoid: Anything longer than one line. It's too light for reading, use `content-secondary`.
```

Without the instead, an agent avoiding `content-tertiary` doesn't know to go up to `content-secondary`; it picks at random. Without a real mistake behind it, an Avoid line is invented taste. Mark every line as a draft for the user to confirm.

### Write DESIGN.md and the theme

Use Google's DESIGN.md format (https://github.com/google-labs-code/design.md/blob/main/docs/spec.md): YAML front matter with the primitives and role mappings per mode, then prose with one bullet per token. Keep the prose under 150 lines. If it grows past that, the system has too many tokens; go back to merging.

Write `scripts/ds-theme.ts` (same runner as the validator). It reads the front matter and writes one file marked as generated at the top. On Tailwind v4, that's an `@theme` block using the namespace for each kind of token (`--color-<role>`, `--spacing-*`, `--radius-*`), so classes like `text-content-primary` exist. Run the project's type check and build after wiring it in. Wire that file into the app's active theme. Remove an old token file only once nothing imports it. If code imports tokens from a JS or TS module, have `ds-theme.ts` generate that module from `DESIGN.md` too, marked as generated, so the old imports still resolve. The validator (Part 4) runs the same generation in memory and fails when the file differs, so the two can't drift apart. That mismatch always fails; it never goes in the baseline. Adding a token means editing `DESIGN.md` and running the script.

Don't rewrite components to use the new roles in this part. That's what the baselines are for (Parts 3 and 4).

On a new project, offer `/emil-kitchen-sink` here. With only tokens it shows the colors, type, shape and one sample screen, and a color is cheapest to change before any component uses it. It's optional; if they decline, go on to Part 2.

## Part 2: Components with taste

### Ask where the components live

Ask the user which folders hold the reusable components (`components/ui`, a `packages/ui` workspace). Never pick them yourself from import counts or folder names: a heavily imported file can be one page's section, and a new primitive may only have two imports so far. Only the user knows which components are the system and which are product code.

List the components you found in those folders and confirm the list before writing anything. Record the folders in a short Components section in `DESIGN.md`, so the validator and the review read the same list.

Write metadata for every component on the list, most-imported first, and show each draft as you go. The most-imported ones are where agents copy from, so they get the user's attention while it's fresh.

### New project

There are no components to ask about yet. Ask which screens they'll build first, and whether to start from a library (shadcn/ui, a package they already own) or from scratch. Propose only the components those screens need, and confirm the list. More components means more for agents to choose between, and a component nobody uses yet has no call sites to learn from. Put them in `components/ui` unless the user names another folder, style them with Part 1 roles only, and record the folder in `DESIGN.md`.

Draft `whenNotToUse` cases only for choices between two components on the list (a Button or a Link, a Dialog or a Popover), with the other one as the instead. Those are the choices an agent faces on the first screen. Every other case waits for real misuse. Set limits with the user (how long a Button label can be, how many primary Buttons per view), and write the `example` as the canonical call, since there are no call sites to copy yet.

### Draft from real misuse

Search call sites for each component and collect the misuse that's already in the codebase: a Button used for navigation, two primary buttons in one file, padding passed in through `className`, a raw `<button>` next to the component. Each one becomes a draft `whenNotToUse` entry. Real misuse beats invented cases, because it's the exact mistake agents will copy next.

Write the file next to the component as `<name>.meta.ts`:

```ts
export const buttonMeta = {
  component: "Button",
  whenNotToUse: [
    {
      when: "Navigating to another page",
      why: "Buttons announce an action; navigation should be a link so it can open in a new tab.",
      instead: "<Link>",
    },
  ],
  limits: {
    maxLabelChars: 24,
    maxPerView: { prop: "variant", value: "primary", max: 1 },
  },
  aliases: ["CTA", "action"],
  replaces: ["button"],
  example: '<Button variant="primary">Save changes</Button>',
} satisfies ComponentMeta;
```

Every `whenNotToUse` entry has all three fields. `limits` are numbers, never words: "short labels" can't be checked, `maxLabelChars: 24` can. `limits` only takes the kinds `ComponentMeta` defines (`maxLabelChars`, `maxPerView`), because those are the kinds the validator checks. A new kind of limit means a validator change, so add one only when the user asks for it. `example` is copied from a real call site that follows the rules. Define `ComponentMeta` once in a shared types file so every meta file is checked against the same shape. Give it optional `allowedClasses` and `allowedStyles` fields for the components the validator checks directly (Part 3).

Show the user each draft. Keep a `whenNotToUse` entry only if they'd leave the same review comment on the next screen; a one-off that was fine where it was is not a rule.

## Part 3: Verifiable styles

Decide per component what callers may change. Start strict: layout only (margin, width, flex). Loosen a component only when the user names a real screen that needs it. Loosening is a one-line change later. Tightening means fixing every call site that relied on the freedom.

```
Is the project on Tailwind v4 and Node 20.19+, with ESLint 9.30+ or Oxlint 1.80+,
and does its lint command actually check the UI markup today?
(Vue and Svelte templates are only checked by ESLint.)
 ├── Yes → @shadcn/lint
 └── No  → narrow the props with types, and the validator takes over the class checks (Part 4)
```

On a new project the user is still choosing the stack, so recommend one the linter supports: Tailwind v4 with ESLint 9.30+ or Oxlint 1.80+.

### With @shadcn/lint

Follow https://github.com/shadcn-ui/lint/blob/main/SETUP.md to install and register the plugin, and only that: it tells the agent not to enable rules, because choosing them is the user's call. This step is where they choose. Show them this config and enable it once they approve:

```js
"shadcn/no-restyle": ["error", {
  allow: ["layout"],
  contracts: [
    // one per component the user has loosened, e.g.
    // { pattern: "^CardContent$", allow: ["layout", "spacing"] },
  ],
}],
"shadcn/no-raw-colors": "error",
"shadcn/no-arbitrary-values": "error",
```

Turn `no-restyle` and `no-arbitrary-values` off inside the component directory, so components can style themselves.

Check that the linter recognizes imports of each reusable component: in a temporary file in a screen directory the lint command covers (the rules are off in the component directory), add a call with a class its approved contract forbids. It should get a `shadcn/no-restyle` diagnostic on that line; a different rule firing doesn't count. Delete the file before recording what's already broken below. If one isn't flagged, give it `allowedClasses` in its metadata and let the validator check it. `no-restyle` only checks classes, so also list each component's accepted style keys as `allowedStyles` in its metadata, which the validator checks. Then narrow the forwarded `style` prop to match (`style?: Pick<React.CSSProperties, "margin" | "width">`), but only after moving the call sites that would break, and run the type checker after.

Keep the built-in messages. They already name the component's sizes and variants, and where spacing can go instead. Add one `settings.shadcn.note`, which is appended to every finding: `"See DESIGN.md and the component's .meta.ts for what to use instead."` Write a custom `message` only to add something the built-in text can't know, and when you do, keep the fallbacks (`{{sizes|none defined}}`, `{{around}}`): a custom message replaces the built-in one, and an empty placeholder prints "Use a size: ."

### Without @shadcn/lint

Write the classes and style keys each reusable component accepts into its metadata as `allowedClasses` and `allowedStyles`; the validator checks every call site against them and names the approved alternative. Narrow the prop types too (`style?: Pick<React.CSSProperties, "margin" | "width">`), but only after moving the call sites that would break to an approved variant or a layout wrapper, and run the type checker after. A type error has no baseline, and types alone can't name the fix. Never drop `className` instead of listing what it accepts: the type error that leaves only says the prop doesn't exist, while the validator's error names the fix.

### Record what's already broken

On a new project, skip this step. Run lint once after enabling the rules: it should pass with nothing to record. Anything it flags is in code you just wrote, so fix it instead of suppressing it.

Enabling these rules on an existing codebase fails everywhere on day one, and a check that fails on day one gets switched off. So after approval, enable the three rules and capture their current findings in the same step, for these three rules only, so unrelated lint errors don't get swept in. With ESLint, run the verified ESLint CLI with the project's config and file scope, adding `--suppress-rule shadcn/no-restyle --suppress-rule shadcn/no-raw-colors --suppress-rule shadcn/no-arbitrary-values` and commit `eslint-suppressions.json`. When old findings get fixed, run a full lint pass with `--prune-suppressions` and commit the smaller file. Oxlint has no suppressions file, so in its config set the three rules to `"warn"`, which keeps the plain lint command passing (if that command uses `--deny-warnings` or a finite `--max-warnings`, keep the three rules out of it and enable them only in the config the validator runs), and have the validator run Oxlint once with JSON output and warnings enabled (no `--quiet`), treat these three rules' findings as errors, apply the project's existing warning limits to everything else, and apply its own baseline (Part 4). Existing lint rules keep their current behavior, and a linter that fails to run or load its config always fails. From then on, new findings fail. ESLint counts suppressions per file and rule, so a new violation that replaces an old one in the same file can slip through until the count is pruned; the validator's baseline doesn't have that gap.

## Part 4: A validator

Lint checks one component call at a time. The validator checks the rules that need the whole system: things only `DESIGN.md` and the metadata know.

### Write it from the data

Write `scripts/ds-validate.ts`, run with the TS runner the project already uses (`tsx` if there is none). It must not contain its own list of tokens or rules. It reads them from `DESIGN.md` and every `*.meta.ts`, so adding a token or changing a limit never means editing the validator. It reports:

- raw colors, with a suggested role only when the match is unambiguous: an exact match, or the one role within the Part 1 merge threshold ("#21201c matches content-primary: use text-content-primary")
- tokens that aren't in `DESIGN.md`, or are marked deprecated there
- raw HTML elements listed in a component's `replaces`, at call sites only: the `<button>` inside `Button` itself is not a violation
- broken `limits`: `maxLabelChars` on literal string children, `maxPerView` counted per file
- a generated theme that differs from what `DESIGN.md` would generate
- classes or style keys outside a component's `allowedClasses` and `allowedStyles`, wherever the metadata lists them
- without @shadcn/lint only: Tailwind palette classes and arbitrary values

When the linter and the validator report the same issue at the same location, print one diagnostic, so one mistake never produces two errors. Where the linter can't check a component the approved policy covers, the validator fills that gap. It never re-adds a check the user turned off: the component-directory exemptions and the rules they declined stay off.

Every report says what's wrong, then why and the fix when the system supplies them (quoted from `DESIGN.md` or the meta file's `why` and `instead`). When it doesn't, give the next action the rule supports: shorten the label to 24 characters, keep one primary Button in the file, run `scripts/ds-theme.ts`. When several roles match a color, list them and say to choose by job; never pick one. Print `file:line rule message`, and exit 1 on any error not in the baseline.

### Baseline

Run it once on the whole codebase and write every current error to `ds-baseline.json`. Key each entry by file, rule, and the offending source text, with a count; never by line number. A line-keyed baseline breaks the first time someone adds an import at the top of a legacy file, and the agent gets hundreds of old errors back as new. A second instance of the same text in the same file still fails, because the count went up.

On every successful local run, lower each entry's count to the number still present and delete entries that reach zero. In `--hook` mode, only touch the edited file's entries, since no other file was checked. In CI, never write the baseline: compare against the committed one and fail on new findings, and also when the baseline holds more than what's present, so the smaller baseline gets committed in the same pull request as the fix and a fixed error can't come back unnoticed.

Tell the user the baseline count and the three rules with the most entries. It's the migration backlog. Agents work it down in batches later, one folder at a time.

On a new project, fix every error the first run reports and commit an empty baseline (`{}`), so the hook and CI run the same code path as on any other project. From then on, every error is new.

### Run it in two places

After every agent edit. For Claude Code, add a hook to `.claude/settings.json`, merged into any hooks already there:

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Edit|MultiEdit|Write",
        "hooks": [
          { "type": "command", "command": "cd \"$CLAUDE_PROJECT_DIR\" && npx tsx scripts/ds-validate.ts --hook" }
        ]
      }
    ]
  }
}
```

Use the project's runner in place of `npx tsx`. The `cd` runs the runner, the linter's config lookup, and the suppressions file from the project root, even after the agent changed directory. In `--hook` mode:

- read the edited path from the hook's JSON on stdin (`tool_input.file_path`), make it relative to the project root so it matches the baseline keys
- exit 0 straight away for files that aren't UI code (`.md`, `.json`, config)
- validate that file, and also run the project's linter on it, so restyle and raw-color errors come back in the same turn (with ESLint, pass `--prune-suppressions`, so fixing a legacy finding lowers the file's count instead of erroring)
- on new errors, print them to stderr and exit 2, which is what sends them back to the agent so it fixes them before moving on

The hook only fires on the agent's editing tools. For every other agent the project uses, wire the same command into its post-edit hook if it has one. If one has no hook, add the command to `AGENTS.md` and tell the user Part 4 stays Partial for that agent, since an instruction is a request, not a check.

In CI, on every pull request, run the whole codebase. With ESLint: lint against its suppressions, then the validator. With Oxlint: the validator is the lint entry point, in CI and in the hook. It runs Oxlint once, applies its baseline to the three shadcn rules only, and keeps failures from every other rule and from linter or config errors.

## Hand off

Tell the user, in this order:

1. What each part created, with file paths.
2. Each baseline count (`eslint-suppressions.json` and `ds-baseline.json`, or only `ds-baseline.json` with Oxlint) and the three rules with the most entries. On a new project, say the baseline is empty.
3. The result of the drift test. Run it in a disposable `git worktree` with the staged, unstaged, and relevant untracked files from the current state copied in, and dependencies installed (a worktree alone checks out the last commit, which may not have this session's work, and has no `node_modules`), so the test can't touch the real working tree. Start a fresh agent there, with no context from this session, and give it the same prompt every time, so runs before and after setup compare: "Build a settings screen for notification preferences. Use our existing components." Keep the lint and validator output the agent got while it worked, so you can list which errors it hit and fixed. Then run the project's checks on the finished screen and read it for drift the checks missed. Report errors caught and fixed, errors that got through, or a clean first pass; a clean first pass counts. Remove the worktree afterwards. If you can't start a fresh agent or see its diagnostics, say what evidence is missing instead of guessing.
4. Offer `/emil-kitchen-sink`, or an update if they ran it after Part 1. It renders every token and component on one page, so they can judge the system by eye before building on it. It's optional, so ask before building it.
