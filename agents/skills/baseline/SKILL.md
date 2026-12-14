---
name: baseline
description: Quality floor installer for TS/JS, Python, and Ruby repos.
disable-model-invocation: true
---

# Baseline

Install a light-touch quality floor on a repo. Detect the stack, add the missing standard tools, wire local hooks and CI, install Portless, and give future agents an `AGENTS.md` that says what the project is for and how to check it.

Safe to re-run: skip what is already configured and report it.

## Principles

- **Light-touch:** if a config already exists, log `already configured: <path>` and do not merge, diff, overwrite, or modernize it.
- **Honest debt:** install the guardrails; do not fix the issues they surface. Report failing checks and counts so the repo's real debt is visible.
- **One agent file:** `AGENTS.md`, never `CLAUDE.md`. It describes purpose, goals, and the stack at a high level, links to detailed docs, and leaves code style to the tools.
- **Project manager wins:** use the existing lockfile/package manager. Do not rewrite lockfiles or migrate managers.
- **Quiet checks:** install `scripts/run_silent.sh` so success is compact and failure is diagnostic.

## References

Read only the reference branch the detected repo needs:

- TS/JS, Python, Ruby tool choices, framework detection, linter/typecheck/fallow/lefthook details: [`references/stacks.md`](references/stacks.md)
- `run_silent.sh`, AGENTS.md, Portless, and produced files: [`references/backpressure-portless.md`](references/backpressure-portless.md)
- GitHub Actions and monorepo layout: [`references/github-actions-monorepos.md`](references/github-actions-monorepos.md)

## Steps

### 1. Detect the repo

Detect stacks by marker files:

- `package.json` -> TS / JS
- `pyproject.toml` or `requirements.txt` -> Python
- `Gemfile` -> Ruby

Detect framework and package-manager details using [`references/stacks.md`](references/stacks.md). In mixed repos, handle each workspace with its own stack rules and keep hooks at the repo root.

Completion criterion: every detected stack/workspace has a package manager, framework guess, and existing-tool inventory.

### 2. Install missing toolchain pieces

For each detected stack, install only the missing baseline tools:

- TS / JS: Biome, fallow, lefthook.
- Python: Ruff, basedpyright or pyright, lefthook.
- Ruby: Rubocop plus framework gems, lefthook.
- All stacks: global Portless, only if missing.

Use the exact commands, skip rules, and per-framework presets in [`references/stacks.md`](references/stacks.md). Before installing or pinning dependency versions, check the current version through the appropriate docs/search path; do not assume latest.

Completion criterion: each missing tool is installed or explicitly reported as skipped/already configured.

### 3. Wire hooks

Create one root `lefthook.yml` if no lefthook config exists. Use fast staged checks on commit and full checks on push:

- Pre-commit: formatter/linter staged-file fixes where the tool supports it, plus the TypeScript typecheck (tsrs).
- Pre-push: dead-code scan, full test suite when present, and typecheck for stacks without a fast checker (Python).

For monorepos, scope hook globs and commands per workspace using [`references/github-actions-monorepos.md`](references/github-actions-monorepos.md).

Completion criterion: `lefthook.yml` exists or was skipped because an existing hook config already owns the repo.

### 4. Add quiet checks and AGENTS.md

Copy this skill's `scripts/run_silent.sh` into the repo at `scripts/run_silent.sh` if missing and make it executable.

Reconcile `AGENTS.md` using [`references/backpressure-portless.md`](references/backpressure-portless.md). Retire `CLAUDE.md` first:

- `CLAUDE.md` is a symlink: `git rm` it.
- `CLAUDE.md` is a real file and `AGENTS.md` is missing or a symlink: `git rm` any `AGENTS.md` symlink, then `git mv CLAUDE.md AGENTS.md`.
- Both are real files: merge all of `CLAUDE.md` into `AGENTS.md`, then `git rm CLAUDE.md`. Keep every instruction, file each one under the matching `AGENTS.md` section, write duplicates once, and drop `@AGENTS.md` import lines. Where the two contradict, keep the `AGENTS.md` wording and report the conflict as an open question.

Then:

- `AGENTS.md` exists: keep it; append only a `## Working here` commands table if it names no check or dev command.
- Neither exists: write `AGENTS.md` from `resources/agents-md.template.md`, drafted from the README and code. Drop any section the repo cannot answer and report it as an open question.

Append `.gitignore` entries for `test-results/`, `/qa/screenshots/`, and `/qa/reports/` if absent.

Completion criterion: the wrapper exists, QA artifacts are ignored, and `AGENTS.md` lists the repo's check and dev commands, and no `CLAUDE.md` remains.

### 5. Install Portless

If `portless` is not on `PATH`, install it globally. Gate `portless trust` so it only runs in an interactive, non-CI shell. Use [`references/backpressure-portless.md`](references/backpressure-portless.md) for the exact commands and caveats.

Completion criterion: Portless is available or the install failure is reported with the command that failed.

### 6. Add CI

If the remote is GitHub and `.github/workflows/` has no workflow files, write `.github/workflows/ci.yml` from the matching resource template. Detect the default branch and substitute it into the workflow.

If any workflow already exists, log `GitHub Actions already configured, skipping.` Do not merge or overwrite.

Use [`references/github-actions-monorepos.md`](references/github-actions-monorepos.md) for package-manager substitutions, cache rules, detected-test inclusion, and monorepo job shape.

Completion criterion: CI is created from the matching template or explicitly skipped because workflows already exist or the remote is not GitHub.

### 7. Verify

Run the hook commands for each detected stack using the package manager or runner that installed `lefthook`:

```bash
# TS/JS examples
bunx lefthook run pre-commit
bunx lefthook run pre-push
pnpm exec lefthook run pre-commit
pnpm exec lefthook run pre-push
npx lefthook run pre-commit
npx lefthook run pre-push
yarn lefthook run pre-commit
yarn lefthook run pre-push

# Python examples
uv run lefthook run pre-commit
uv run lefthook run pre-push
poetry run lefthook run pre-commit
poetry run lefthook run pre-push
lefthook run pre-commit
lefthook run pre-push

# Ruby
bundle exec lefthook run pre-commit
bundle exec lefthook run pre-push
```

This step is the one sanctioned exception to the global rule against running `lefthook run pre-push` by hand: baseline just wired these hooks, and nothing has run them yet.

Do not verify with `bunx` or `uv run` when the repo was installed through another manager and that manager provides the matching `exec`/`run` path.

If checks fail, separate setup failures from inherited project debt. Do not fix the debt during baseline.

Completion criterion: report tools installed, tools skipped, hooks wired, CI status, verification results, and any AGENTS.md sections left for the user to answer.
