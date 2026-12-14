---
name: claude-review
description: Get a second opinion on code changes from Claude Code CLI. Use before PRs or when you want an independent review from a different AI model. Trigger when the user asks for a code review, second opinion, or says "claude review".
---

# Claude Code Review

Get an independent code review from Anthropic's Claude CLI as a second opinion.

## Model selection

Pass `--model` with an alias — aliases always resolve to the latest version of each model, so never pin dated model IDs:

- `opus` — Claude Opus. Default for every review.
- `sonnet` — Claude Sonnet. Faster and cheaper; only when the user asks for it.
- `fable` — Claude Fable, Anthropic's most capable model. Premium tier, 2x Opus per-token pricing. See Reviewing with Fable below.

If the user names a model ("use fable", "review with sonnet"), use that. Otherwise always pass `--model opus` — never omit `--model`, or the CLI falls back to the account's configured default. Never downgrade to `sonnet` or upgrade to `fable` on your own initiative — both are opt-in.

Non-interactive calls use print mode: `claude -p --model <alias> "<prompt>"` with the diff piped via stdin.

## Reviewing with Fable

Only reach for Fable when the user asks for it by name, asks for "the deepest review" or "the best model", or the diff is genuinely high-stakes: security-sensitive code, auth, payments, concurrency, migrations, or a large refactor. For everything else Opus is the right call.

### Set effort explicitly

Fable accepts `--effort low|medium|high|xhigh|max`. Effort controls how deep it thinks and how many tokens it spends:

```bash
claude -p --model fable --effort high "<prompt>"
```

- `high` — the default for a Fable review.
- `xhigh` — the hardest diffs, or where a deeper pass has caught more on this kind of change before.
- `max` — only when correctness beats cost: security audits, release-blocking diffs, anything the user calls critical.
- Do not pass `--effort` for Sonnet or Opus reviews unless the user asks; the CLI default is already right.

### Give it time

A single Fable review of a real diff can take many minutes. Give the Bash call a long timeout, and run it in the background for anything past a few hundred lines rather than letting the call get killed mid-review.

### Other Fable specifics

- Thinking is always on and cannot be disabled. The raw chain of thought is never returned, so asking it to "show your reasoning" gets you a summary at best — ask for conclusions and evidence instead.
- Fable can decline a request outright (safety classifier refusal) instead of returning a review. If that happens, rerun on `opus` and tell the user; do not keep rephrasing the prompt.
- If the CLI errors that the model is unavailable, the account lacks Fable access. Fall back to `opus` and say so explicitly in the output.

## Process

### 1. Determine the diff

Detect whether you're on a feature branch or main and select the right diff:

```bash
BRANCH=$(git branch --show-current)
if [ "$BRANCH" = "main" ] || [ "$BRANCH" = "master" ]; then
  # On main — review working tree (staged + unstaged) changes
  DIFF_CMD="git diff && git diff --cached"
else
  # Feature branch — review full branch diff against main
  DIFF_CMD="git diff main...HEAD"
fi
```

If the diff is empty, tell the user there are no changes to review and stop.

### 2. Call Claude CLI

Set the model per the Model selection section, then pipe the whole diff into Claude's non-interactive print mode in one call. Every model has a 1M-token context window, so don't split the diff by file; splitting loses the cross-file reasoning. For `fable`, add the effort flag from Reviewing with Fable. Append any user-supplied focus ("focus on the auth changes") to the prompt; don't pad it with extra scaffolding.

```bash
MODEL=opus  # sonnet or fable only when the user asks
eval "$DIFF_CMD" | claude -p --model "$MODEL" "Review this diff as a senior engineer who owns this codebase. Find real defects: correctness bugs, security holes, data-loss or concurrency risks, broken error handling, missing test coverage on the paths that matter. Judge the design too — wrong abstraction, misplaced responsibility, complexity that will not survive the next change.

Cite file and line for every finding, rate it critical/warning/suggestion, and show the fix. Skip praise and skip style nits already handled by linters. End with a one-line ready-to-merge verdict."
```

### 3. Present findings

Return Claude's findings verbatim. Do not editorialize or filter the results — the point is to get a raw second opinion from a different model.
