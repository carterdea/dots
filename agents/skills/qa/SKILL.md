---
name: qa
description: Verify completed work in the browser using QA notes from a plan file
user-invocable: true
---

# QA

Verify completed work in the browser using QA notes from a plan file.

## Usage

/qa docs/my_feature_PLAN.md --url http://localhost:3000
/qa docs/my_feature_PLAN.md
/qa

## Browser Tool Selection

Prefer the current product's available built-in browser for interactive browsing and preview QA. In ChatGPT/Codex desktop use `@Browser`; in Claude Cowork use its built-in browser. Claude Code/CLI sessions may instead expose Claude in Chrome; use only browser tools actually available in the session. Keep repo-required Playwright/e2e checks, viewport coverage, screenshots, console/network checks, and accessibility evidence. Use `agent-browser` for reproducible CLI automation, recording, targeted diagnostics, or when no supported native route can meet the task; read its local skill when using it. Report missing capabilities rather than silently skipping checks.

Use the chosen tool's supported navigation and screenshot APIs. The CLI examples below apply only when that CLI is selected; an installed CLI does not override an available native browser.

## Steps

1. Find the plan (file path or conversation history). Scan for unchecked `- [ ] QA:` items. If none, stop.

2. Detect the dev server URL (`--url`, or check common ports and project config). If nothing's running, ask.

3. List the QA items grouped by phase and confirm before starting.

4. Open the dev-server URL with the selected native browser, or launch the selected CLI (see Browser Tool Selection above):

   **agent-browser:**
   ```bash
   agent-browser --session qa-<plan-slug> open <dev-server-url>
   agent-browser --session qa-<plan-slug> snapshot -i
   ```

   Pass `--session qa-<plan-slug>` on every agent-browser command in this run, not just the first. The default session is shared with every other agent on the machine, and an exported `AGENT_BROWSER_SESSION` does not survive between shell calls.

   **Playwright CLI (fallback):**
   ```bash
   playwright-cli open <dev-server-url> --headed
   ```

   If auth is needed, check for cached state:
   - agent-browser: `agent-browser --session qa-<plan-slug> state load .playwright/.auth/qa-state.json`
   - playwright-cli: `playwright-cli state-load .playwright/.auth/qa-state.json`

   If no cached state exists, ask the user for credentials, log in via CLI commands, then persist state.

   If neither CLI tool can complete auth (MFA, CAPTCHA, OAuth), fall back to Chrome MCP and have the user log in manually.

5. For each `- [ ] QA:` item:
   - Read the instruction and relevant source code
   - Navigate and interact using the selected browser tool
   - Take a snapshot to inspect page state (`agent-browser --session qa-<plan-slug> snapshot -i` or equivalent; `snapshot -i --delta` after same-page interactions)
   - Screenshot the result and save to `qa/screenshots/` (the baseline gitignores that subdir)
   - With agent-browser, on each page the item touches, run `agent-browser --session qa-<plan-slug> a11y --tags wcag2a,wcag2aa` (scope with `--selector` to the changed area when possible) and add a `> A11Y:` note for any violation the change introduced. To tell, run the same audit against the base branch or production and only note violations missing there. A11y notes don't fail the item unless the item is about accessibility. On the Playwright fallback, skip this and note `> A11Y: skipped, agent-browser unavailable` once in the summary
   - Pass: check it off `- [x] QA:`
   - Fail: leave unchecked, add a `> FAIL:` annotation describing what went wrong
   - Continue to next item regardless of pass/fail

6. Close only the task-owned browser session when finished (`agent-browser --session qa-<plan-slug> close` when using that CLI).

7. Summarize: passed, failed, skipped. If all passed, suggest opening a PR. If any failed, suggest re-running `/execute-plan` to fix them.

## Rules

- Only verify -- never fix code
- Update the plan file after each item, not in batches
- Never store credentials in the plan file or reports
- Add `.playwright/.auth/` to `.gitignore` when creating auth state
- Prefer `snapshot` over `screenshot` for page inspection -- snapshots are token-efficient and provide element references for subsequent commands
