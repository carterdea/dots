---
name: claude-review
description: Get a second opinion on code changes from the Claude Code CLI. Use before PRs or when you want an independent review from a different AI model.
---

# Claude Review

Pipe the diff into Claude Code and relay what it finds.

```bash
git diff main...HEAD | claude -p --model opus "Review this diff for bugs, regressions, security issues, and missing tests. Read the surrounding code as needed. For each finding give severity, file and line, the failure, and the fix. Do not edit files. Say so if you find nothing."
```

Use `git diff HEAD` for uncommitted work or `git show <sha>` for one commit. Add any focus the user gave to the prompt.

Use `opus` unless the user asks for `fable` or `sonnet`. A review can take several minutes; run it in the background if your command timeout is shorter.

Verify each finding against the code before relaying it, and say which ones you could not confirm. If `claude` is missing or fails, report the error and offer to review the changes yourself.
