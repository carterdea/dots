---
name: gemini-review
description: Get an adversarial second opinion on code changes from Gemini 4 Neon through the Antigravity CLI (agy), then fix what holds up. Use before PRs or when you want an independent review from a different AI model.
---

# Gemini Review

Have Gemini attack the change, then fix what holds up.

```bash
agy -p "Adversarially review this PR: the current branch against main (run git diff main...HEAD). Try to break it. Check correctness, regressions, security, missing tests, and whether its performance claims hold up. Then list any missing improvements that would make it better, however small. Read the surrounding code as needed. For each finding give severity, file and line, the problem, and the fix. Do not edit files. Say so if you find nothing." \
  --model gemini-4-neon-high \
  --disable-slash-commands \
  --settings '{"permissions":{"allow":["command(git diff)","command(git show)","command(git log)","command(git status)","command(rg)"],"deny":["write_file(*)"]}}'
```

Name the target and the git command that shows it, such as `git diff HEAD` for uncommitted work or `git show <sha>` for one commit. Add any focus the user gave.

Restate the PR description's claims in the prompt in your own words, performance ones especially; the reviewer can't check what it can't see.

Headless `agy` denies shell commands it can't ask about, so `--settings` allows read-only git for this run and blocks file writes. If the review comes back empty, a command was denied: stderr names it.

Use `gemini-4-neon-xhigh` only when the user asks for more depth. A review takes a few minutes; run it in the background if your command timeout is shorter.

## Handle the findings

Verify each finding against the code, then fix every confirmed one that makes sense to handle now, improvements included. Don't stop to ask which ones to address. Don't skip or defer one because it is small or will take a while; the codebase should be as good as it can be. Run the checks that cover what you changed.

Report what you fixed, what you rejected or could not confirm and why, and any finding you left because it needs a product decision or a risky, hard-to-undo change. If the user asked for findings only, or the PR is someone else's, report the findings without editing.

If `agy` is missing or needs sign-in, report it and offer to review the changes yourself.
