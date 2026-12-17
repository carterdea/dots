---
name: gemini-review
description: Get a second opinion on code changes from Gemini 4 Neon through the Antigravity CLI (agy). Use before PRs or when you want an independent review from a different AI model.
---

# Gemini Review

Get an independent code review from Gemini 4 Neon by running the Antigravity CLI headlessly.

## Workflow

1. Identify the review target: uncommitted changes, branch against a base, a commit, a PR checkout, or specific files. If the diff is empty, say there is nothing to review and stop.
2. Write the review prompt, naming the target on its first line.
3. Run `agy -p` from the repository root with the model pinned and the permissions below.
4. Check `status`, then verify each finding against the code before presenting it.

`agy` has no built-in review command or target selector, so the prompt must tell Gemini which git command shows the change. Headless runs deny any shell command not allowed in advance, so the run passes read-only git commands as `--settings` for this session only and denies file writes. Without that allowance Gemini cannot run `git diff` and returns an empty response.

```bash
PROMPT=$(cat <<'EOF'
Review the current branch against main (run `git diff main...HEAD`) for bugs, regressions, missing tests, security issues, and requirement mismatches.

Prioritize findings over summary. For each finding include:
- severity
- file and line reference
- concrete failure mode
- suggested fix direction

Do not edit files. If there are no substantive findings, say so and name any residual test gaps.
EOF
)

SETTINGS='{"permissions":{"allow":["command(git diff)","command(git show)","command(git log)","command(git status)","command(git blame)","command(git ls-files)","command(rg)"],"deny":["write_file(*)"]}}'

RESULT=$(agy -p "$PROMPT" \
  --model gemini-4-neon-high \
  --output-format json \
  --print-timeout 20m \
  --disable-slash-commands \
  --settings "$SETTINGS")

jq -r '.status, (.error // empty)' <<<"$RESULT"
jq -r '.response' <<<"$RESULT"
```

Name the target with the git command that shows it:

| Target | First line of the prompt |
| --- | --- |
| Uncommitted | Review the uncommitted changes (run `git diff HEAD` and `git status --short` for untracked files) |
| Branch | Review the current branch against <base> (run `git diff <base>...HEAD`) |
| Commit | Review commit <sha> (run `git show <sha>`) |
| Files | Review <files> as they stand |

If the user asked for a focus (security, tests, architecture, performance), narrow the first line after the target, for example "Review the uncommitted changes (...) for security issues". Never send the bare focus word, or the review drifts across the whole repo. Add context that helps: requirements, risky areas, expected behavior, relevant tests.

A one-commit review takes about three minutes; a large branch can take much longer. Run it in the background when the shell's command timeout is shorter than `--print-timeout`.

## Model

Default to `gemini-4-neon-high`. Use `gemini-4-neon-xhigh` only when the user asks for more depth. Check any other slug with `agy models` first. An unknown slug exits 1 with `"status": "ERROR"` instead of falling back to another model, so a `SUCCESS` result ran on the requested model.

## Reporting back

- `status` other than `SUCCESS`: report `.error` and stop. `authentication required` means the user must run `agy` interactively once to sign in.
- `SUCCESS` with an empty `response`: a needed command was denied. The stderr notice names it. Add that read-only command to the allow list and rerun; never use `--dangerously-skip-permissions`.
- Otherwise, verify each finding against the cited code, separate confirmed issues from unverified Gemini suggestions, and name the target Gemini reviewed. If it found nothing, say so.
- Run `git status --short` afterwards; if the review changed files, tell the user rather than keeping or reverting them silently.
- If `agy` is not installed, say so and offer to review the changes directly.
