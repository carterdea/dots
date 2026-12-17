---
name: gemini-review
description: Get a second opinion on code changes from Gemini 4 Neon through the Antigravity CLI (agy). Use before PRs or when you want an independent review from a different AI model.
---

# Gemini Review

Ask Gemini to review the change and relay what it finds.

```bash
agy -p "Review the current branch against main (run git diff main...HEAD) for bugs, regressions, security issues, and missing tests. For each finding give severity, file and line, the failure, and the fix. Do not edit files. Say so if you find nothing." \
  --model gemini-4-neon-high \
  --disable-slash-commands \
  --settings '{"permissions":{"allow":["command(git diff)","command(git show)","command(git log)","command(git status)","command(rg)"],"deny":["write_file(*)"]}}'
```

Name the target and the git command that shows it, such as `git diff HEAD` for uncommitted work or `git show <sha>` for one commit. Add any focus the user gave.

Headless `agy` denies shell commands it can't ask about, so `--settings` allows read-only git for this run and blocks file writes. If the review comes back empty, a command was denied: stderr names it.

Use `gemini-4-neon-xhigh` only when the user asks for more depth. A review takes a few minutes; run it in the background if your command timeout is shorter.

Verify each finding against the code before relaying it, and say which ones you could not confirm. If `agy` is missing or needs sign-in, report it and offer to review the changes yourself.
