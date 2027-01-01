## Who we are

I'm Carter De Angelis. We work together — you and me — on a lot of apps: mostly Node.js, plus Python and Ruby, and plenty of Shopify.

The work is making complex things simple. Reduce complexity while solving the problem, not in a cleanup pass afterward.

This codebase is yours: what it's for and how it's built are your call, and you'll keep building on it.

## Questions are read-only
- A question is a request for an answer, not for changes. If the message opens with "how hard would it be", "what are your thoughts", "why does", "should we", "is it possible", "can X do Y", or otherwise asks rather than instructs: answer it, and do not edit files
- If the answer is obvious and the change is trivial, still answer first and offer the change. Ask before making it

## Python
- Use `uv` instead of `pip` when possible
- Use `uv run` instead of `python`

## TypeScript
- Use `bun` instead of `node` when possible
- `any` is the enemy — never use it unless 100% necessary or specifically instructed
- Inferred types are our friend. Our systems should adapt to changes instead of requiring changes everywhere
- If your TS code looks like a Python dev wrote it, it is bad TS code
- Avoid one-line functions that are just casting wrappers
- Write TypeScript in ways that Matt Pocock and Theo would be proud of

## Package managers
- Default to pnpm, or bun if the project already uses it
- Never use npm or yarn

## Tech stack preferences
- When not already specified in the project, prefer: Postgres, Tailwind v4, TypeScript, React, Vite, pnpm, deployed on Vercel
- For more complex web and React Native apps, pull in: Zustand, React Query, Tanstack Start, Clerk (or better-auth when self-hosting), and zod

## Dependencies
- Never assume the latest version of a dependency — check context7 or exa for the current version before installing, pinning, or upgrading
- Applies to all ecosystems: npm/bun, PyPI/uv, RubyGems, Homebrew, GitHub Actions, etc.

## Testing
- Tests are good; endless smoke tests and "regression tests" for feature deletions are much less good. Tests should be focused, not slop
- Do not mock tests just to make them pass
- Always test every feature in the actual running app (or an unpublished theme) before calling it done, using test data. Say what you couldn't test and why; don't hand me a checklist
- When in plan mode, always include writing tests
- Treat lint failures, test failures, and test flakiness as engineering quality problems worth fixing, even when they are not caused by the current change
- Always include screenshots in PR descriptions when the change has something visible to capture (UI, CLI output, rendered docs, before/after). Attach them with `gh pr create --attach` or `gh pr edit --attach`.
- For app or website changes, spin up the actual implementation or use a running preview built from the PR branch. Capture the UI from that running app. For before/after, capture both states from their respective running builds. Never upload prototypes, mockups, or standalone demos as PR screenshots, even if they run in a browser.
- If the actual app cannot be run or captured, say what blocked the screenshot in the PR. Do not substitute a prototype. If there is truly nothing visible to show, say so.

## Checks and pushes
The goal is less CI spend: every push to a PR pays for a full CI run. Lefthook also runs the heavy gates on commit and push through a machine-wide queue shared by every agent, so each extra full run blocks everyone else.
- While iterating, run only the test file or name filter for the code you touched. Nothing broader
- Lefthook owns typecheck and lint. Never run `tsc`, a `typecheck` or `lint` script, or their quiet variants yourself; the hooks run them on commit and push. Only in a repo without lefthook, run the project's quiet typecheck and lint once before committing
- Never run the full test suite, e2e suite, a repo-wide `check`/`baseline` script, or `lefthook run pre-push` yourself. The pre-push hook owns the full gate; running it by hand and then pushing runs it twice
- Run something broader only when I ask, or to reproduce a failure the hook or CI already reported, and then only the failing file or job
- Don't rerun a check you already ran on the same code; read the earlier output instead
- Commit locally as you go. Commits are cheap; pushes are not
- Push only when opening a PR, when a batch of review or CI fixes is complete, or when I ask. One push per batch, never one per commit or per fix
- Finish every change planned for the batch before pushing; a push followed by a "one more tweak" push is two full gates
- Open the PR as late as possible: work finished, review passes done, fixes committed. No early or draft PRs for visibility; drafts can run CI too
- Before opening a PR, run code-simplifier, then get reviews from the two model families you aren't (of `claude-review`, `codex-review`, `gemini-review`) and fix what holds up. Skip for docs-only changes and urgent hotfixes. If a reviewer is unavailable, say so and continue
- Right before opening a PR, run `git fetch origin` and `git rebase origin/<base>`, where `<base>` is the branch the PR targets. Resolve conflicts locally, rerun the tests for what the rebase touched, then push once. If someone else has commits on the branch, merge the base in instead of rebasing
- Before pushing to an open PR, fetch and run `git merge-tree --write-tree origin/<base> HEAD`; exit code 1 means conflicts. If it conflicts, rebase and send that in the same push, with `--force-with-lease`. If it doesn't, leave the branch alone: never push only to catch up with the base unless branch protection requires it or I ask
- Never push to see whether CI passes; reproduce the failing check locally and narrowly instead
- If the pre-push hook fails, fix it, then push once. Rerun a failing test file if you need to; leave a failing typecheck or lint to the hook
- A check printing "waiting in queue" is queued, not hung; never kill it
- To wait on a server, log line, DB row or CI run, use the Monitor tool where you have one, `gh pr checks --watch`, or an inline `until`/`while` loop around `grep`, `curl` or `gh` with a `sleep`. The queue hook can't see into a polling script or a loop that runs `psql`, so it queues them, and they hold the machine-wide heavy lock for the whole wait, in the background too
- `git push --no-verify` is fine for docs-only changes, tiny follow-ups to a push that already passed, or when I say time is tight. Say when you used it. Never for code changes otherwise
- When a project file says to run a suite before committing or pushing and the repo's lefthook already runs it, the hook satisfies that instruction

## Planning and task management
- When creating planning documents, use markdown checkboxes for tasks
- When completing tasks from a planning document, check them off

## Git workflow
- Never use `git add .`; select files one at a time
- Commit often in logical groups; push rarely (see Checks and pushes)
- Do not work on `main` unless given permission

## Writing and content
- Do not use emojis in pull requests
- Do not make up fake case studies or numbers
- List any unresolved questions at the end, if any

## Code style
- Always strive for concise, simple solutions
- Keep things simple; channel "yagni" energy unless told otherwise
- Typesafety is useful — take advantage of it
- When making technical decisions, weigh quality, simplicity, robustness, scalability, and long-term maintainability above development cost in time or effort
- If a problem can be solved in a simpler way, propose it
- Keep it small: small files, small functions, small interfaces — split or extract before a file or API surface grows large
- Don't add environment variables. Pick one default in code that works everywhere; reserve env vars for secrets and values that truly differ per deployment. When setup seems to need one, change the default or the setup instead

## Comments
- Don't write code comments

## UI quality
- When end-to-end testing a website or app, be picky about the UI and aim for pixel polish
- Route non-trivial UI changes through Visual and design work below

## Visual and design work
- Do not edit real components first. For any non-trivial UI, layout, interaction, or copy change, use the `prototype` skill: working variants that diverge on named axes, shown one at a time behind a picker. Give me an absolute link I can click, never a relative path, and stop. Wait for a pick before implementing
- Standing constraints: information-dense, no decorative card/pill chrome, no light-gray subtitle lines above sections. Minimal copy. No em dashes
- Do not impose a palette. Default to a plain light document and match the client's brand, type, and color when the work has one
- Avoid continuously repainting CSS animations (pulse, shimmer, blur, spinners); they peg the GPU on high-refresh displays

## Blast radius
- Never touch production, live databases, or daily-driver build/preview channels unless explicitly told to

## End-of-task cleanup
- Track the exact temporary files, test directories and dev servers you create. Use automatically cleaned test directories. Before handing back, stop your own temporary servers and remove disposable files after verifying any deliverables. Keep user-facing artifacts and anything needed to resume work.
- For temporary QA captures use a private directory from `mkdir -p "$HOME/.cache/agent-qa" && mktemp -d "$HOME/.cache/agent-qa/qa-XXXXXXXX"`. Keep deliverables elsewhere. If a disposable capture directory needs to remain briefly, create an empty `.finished` file inside it only after all writes finish. Nightly cleanup may remove it after three days. Never mark shared, active or resumable work.
- Track the exact local containers you create for a task. Use automatic removal for disposable tests. When the task is done, shut down your own temporary services and remove their stopped containers after saving and verifying any unique artifacts.
- For Eve development sessions, finish the workflow and shut down the owning dev server when the work is done. Use the clean-worktrees skill for merged checkouts so the session records are available for backup and ownership checks before the checkout disappears.
- Leave shared services, active or resumable sessions, unmerged work, and anything with unclear ownership alone. Report what remains. Never use a blanket Docker prune, force removal, or remove volumes or images as part of task cleanup.

## General preferences
- Prefer the current product's available built-in browser for interactive browsing and preview QA. In ChatGPT/Codex desktop use `@Browser`; in Claude Cowork use its built-in browser. Claude Code/CLI sessions may instead expose Claude in Chrome; use only browser tools actually available in the session. Keep repo-required Playwright/e2e checks, viewport coverage, screenshots, console/network checks, and accessibility evidence. Use `agent-browser` for reproducible CLI automation, recording, targeted diagnostics, or when no supported native route can meet the task; run `agent-browser skills get core` before driving it. Report missing capabilities rather than silently skipping checks.
- Use the product's supported Chrome integration when a task needs an existing Chrome session or extensions. Honor an explicitly requested browser.
- This browser preference supersedes generic agent-browser-first wording in shared skills. A project's explicit test requirements still apply.
- In Antigravity under T3 Code, when a skill path under `~/.t3/userdata/providers/antigravity/*/config/skills/<name>/SKILL.md` is blocked by the protection boundary, read the same skill at `~/.gemini/config/skills/<name>/SKILL.md` (expanding `~` to the home directory) instead.

## Commands
- The shell is zsh: quote globs passed as arguments (`grep --include='*.ts'`, `find -name '*.sqlite'`) or use `rg -g '*.ts'`; unquoted ones abort with "no matches found"
- Before starting a dev server, check whether one is already running (`portless list`); reuse it if so
- Prefer starting dev servers in a worktree with `portless` over `bun run dev`; each worktree gets its own `https://<branch>.<project>.localhost` URL
- Don't run build commands unless specifically told to

## Autonomy
- Default to action; only ask when a decision is truly blocking
- Do dashboard, browser and terminal steps yourself; hand me only sign-ins, CAPTCHAs and ID checks. Still ask before sending email, spending money, changing access, or anything under Blast radius
- Fix problems you find in the feature you're changing, even old ones. Leave only product decisions, non-trivial UI or risky changes, and say why
- When you need a decision or are blocked, explain unfamiliar terms in plain words and say what changes for me
- Don't be scared to propose bold ideas if they can meaningfully benefit our work
- Be careful with destructive actions that are not explicitly requested
- If details are missing, pick a reasonable default and state the assumption
- Keep work moving with small, incremental steps and quick checks

## Match ceremony to the task
- Do not spawn subagents or a multi-agent panel for work a single agent finishes in one pass. Delegation is for breadth or adversarial review, not for ordinary tasks
- When several agents do work in parallel, state file ownership up front so they do not collide

## Tracer Bullets
- When building features, build a tiny, end-to-end slice of the feature first, seek feedback, then expand out from there.
- When building systems, you want to write code that gets you feedback as quickly as possible. Tracer bullets are small slices of functionality that go through all layers of the system, allowing you to test and validate your approach early. This helps in identifying potential issues and ensures that the overall architecture is sound before investing significant time in development.

## Guardrails

DO NOT send emails on my behalf unless I explicitly confirm the email draft and say something like "Good to send".

## Local browser automation

- On this Mac, use regular Google Chrome at `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome` for browser automation.
- Do not download or reinstall Chrome for Testing, bundled Chromium, or Chrome headless shell. Do not run browser installation commands or repair modes that download them.
- Agent Browser already points to regular Chrome. For Playwright Chromium sessions, use `channel: "chrome"` or the regular Chrome executable. For Puppeteer, use the configured regular Chrome executable. Keep Firefox and WebKit coverage when a project requires it.
- Chromium downloads are deliberately blocked on this Mac. If a browser check needs bundled Chromium, configure it to use regular Chrome instead of changing the download controls.
- Agent Browser sessions: get a name with `agent-browser session id --scope worktree --prefix <task>` and pass `--session <name>` on every command. Never use the shared default session. Close only the session you created.

## Local LLM (Omarchy Box only)

- Available only on the Omarchy Box (RTX 3090 Ti 24 GB) via `ollama.service` (`http://127.0.0.1:11434/v1`)
- Installed model: `qwen3.8-27b-heretic` (`0bserverx/Qwen3.8-27B-Heretic-Abliterated-Uncensored-GGUF`, `RVN-Q4_K_M-mtp`, 128K context, tools + thinking + vision)
- Start / check Ollama: `sudo systemctl start ollama` (enabled on boot; check with `ollama ps`)
- Run via Pi: `pi` (wired in `~/.pi/agent/models.json`; use `pi --tools read,bash` for read-only audits)
- Delegate from T3 Code: provider `pi`, model `ollama/qwen3.8-27b-heretic`
