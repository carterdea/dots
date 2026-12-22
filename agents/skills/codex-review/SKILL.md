---
name: codex-review
description: Get an adversarial second opinion on code changes from the OpenAI Codex CLI, then fix what holds up. Use before PRs or when you want an independent review from a different AI model.
---

# Codex Review

Have Codex attack the change, then fix what holds up.

```bash
codex review "Adversarially review this PR: the current branch against main (git diff main...HEAD). Try to break it. Check correctness, regressions, security, missing tests, and whether its performance claims hold up. Then list any missing improvements that would make it better, however small. Read the surrounding code as needed. For each finding give severity, file and line, the problem, and the fix. Do not edit files. Say so if you find nothing."
```

Name the target in the prompt: swap in the uncommitted changes, including untracked files, or `git show <sha>` for one commit. Don't add `--base`, `--uncommitted`, or `--commit`; Codex rejects them alongside a prompt. Add any focus the user gave.

Restate the PR description's claims in the prompt in your own words, performance ones especially; the reviewer can't check what it can't see.

Codex uses the model in `~/.codex/config.toml`. A review can take several minutes; run it in the background if your command timeout is shorter.

## Handle the findings

Verify each finding against the code, then fix every confirmed one that makes sense to handle now, improvements included. Don't stop to ask which ones to address. Don't skip or defer one because it is small or will take a while; the codebase should be as good as it can be. Run the checks that cover what you changed.

Report what you fixed, what you rejected or could not confirm and why, and any finding you left because it needs a product decision or a risky, hard-to-undo change. If the user asked for findings only, or the PR is someone else's, report the findings without editing.

If `codex` is missing or fails, report the error and offer to review the changes yourself.
