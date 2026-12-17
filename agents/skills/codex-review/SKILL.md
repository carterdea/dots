---
name: codex-review
description: Get a second opinion on code changes from the OpenAI Codex CLI. Use before PRs or when you want an independent review from a different AI model.
---

# Codex Review

Run Codex's built-in review on the change and relay what it finds.

```bash
codex review --base main        # current branch against main
codex review --uncommitted      # staged, unstaged, and untracked changes
codex review --commit <sha>     # one commit
```

To steer the focus, pass instructions instead of a selector; Codex rejects both together. Name the target in them: `codex review "Review the uncommitted changes for security issues."`

Codex uses the model in `~/.codex/config.toml`. A review can take several minutes; run it in the background if your command timeout is shorter.

Verify each finding against the code before relaying it, and say which ones you could not confirm. If `codex` is missing or fails, report the error and offer to review the changes yourself.
