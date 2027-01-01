# AGENTS.md

Personal dotfiles and shared agent skills for macOS.

## Structure

- `install.sh` — symlinks dotfiles and agent configs; use `--dry-run` to preview; `--sync` schedules repos-sync every 30 minutes (launchd on macOS, systemd timer on Linux)
- `bootstrap.sh` — fresh macOS setup (Xcode CLI tools, Homebrew, oh-my-zsh, tools)
- `shell/` — zsh/bash configs
- `bin/` — scripts symlinked into `~/.local/bin` (ci-lock: machine-wide flock queues with separate lanes — heavy for test suites (two slots, never two from one repo), check for typecheck/lint, fast for staged lint; `ci-lock --release` gives a queued command's slot back while it keeps running, which eval-gateway calls so evals never hold the queue; lefthook-ci-lock: LEFTHOOK_BIN shim routing pre-push through the heavy lane and pre-commit through the fast lane, so commits never wait behind pushes; a repository whose last three pre-pushes passed in under 60s pushes through the check lane instead, falls back to heavy if the check lane times out, and one slow run sends it back; a queue timeout exits 75); repos-sync: fast-forwards each `~/Sites` repo's default branch, skipping anything with local work, and re-runs install.sh when dots moved; fleet: runs a command in a login shell on every host in `config/fleet/hosts` (locally for the current host, ssh for the rest); up: repos-sync plus package and tool upgrades (brew on macOS, omarchy-update on Omarchy)
- `git/` — gitconfig with local override pattern (`~/.gitconfig.local`)
- `config/` — ripgrep, gh, ghostty
- `ssh/` — SSH config
- `agents/` — shared agent instructions and skills
  - `AGENTS.md` — installed to Claude, Codex, and Antigravity via symlink
  - `pi/skills.json` — opt-in skill list merged into `~/.pi/agent/settings.json` by `--pi`
  - `pi/APPEND_SYSTEM.md` — Pi-only system prompt addendum symlinked to `~/.pi/agent/APPEND_SYSTEM.md` by `--pi`
  - `skills/` — shared user-invocable skills (Agent Skills standard: `SKILL.md` + frontmatter), compatible with Claude Code, Codex CLI, and Antigravity
  - `subagents/` — subagent definitions

## Install

```bash
./install.sh --all          # everything (claude, codex, antigravity; plus pi when detected)
./install.sh --claude       # just Claude Code config
./install.sh --codex        # just Codex config
./install.sh --antigravity  # just Antigravity config and skills (~/.gemini, ~/.agents/skills)
./install.sh --pi           # just Pi opt-in skills (~/.pi/agent/settings.json)
./install.sh --all --dry-run # preview
```

## Testing changes

- Use `--dry-run` before real installs
- After Claude install, verify: `ls -la ~/.claude/CLAUDE.md`
- After Codex install, verify: `ls -la ~/.codex/AGENTS.md`
- Shell changes need `exec zsh` or a new terminal; `source ~/.zshrc` skips `.zshenv`
