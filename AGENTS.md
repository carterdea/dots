# AGENTS.md

Personal dotfiles and shared agent skills for macOS.

## Structure

- `install.sh` — symlinks dotfiles and agent configs; use `--dry-run` to preview; `--sync` schedules nightly repos-sync (launchd on macOS, cron on Linux)
- `bootstrap.sh` — fresh macOS setup (Xcode CLI tools, Homebrew, oh-my-zsh, tools)
- `shell/` — zsh/bash configs
- `bin/` — scripts symlinked into `~/.local/bin` (ci-lock: machine-wide flock queues with separate lanes — heavy for test suites (two slots, never two from one repo), check for typecheck/lint, fast for staged lint; lefthook-ci-lock: LEFTHOOK_BIN shim routing pre-push through the heavy lane and pre-commit through the fast lane, so commits never wait behind pushes); repos-sync: fast-forwards each `~/Sites` repo's default branch, skipping anything with local work, and re-runs install.sh when dots moved; fleet: runs a command on every host in `~/.config/fleet/hosts` over ssh
- `git/` — gitconfig with local override pattern (`~/.gitconfig.local`)
- `config/` — ripgrep, gh, ghostty
- `ssh/` — SSH config
- `agents/` — shared agent instructions and skills
  - `AGENTS.md` — installed to Claude, Codex, OpenCode, pi, Antigravity, and other agent configs via symlink
  - `skills/` — shared user-invocable skills (Agent Skills standard: `SKILL.md` + frontmatter), compatible with Claude Code, Codex CLI, OpenCode, Cursor, and pi
  - `subagents/` — subagent definitions
- `.opencode/` — OpenCode config examples

## Install

```bash
./install.sh --all          # everything (claude, codex, opencode, cursor, pi, antigravity)
./install.sh --claude       # just Claude Code config
./install.sh --codex        # just Codex config
./install.sh --opencode     # just OpenCode config
./install.sh --pi           # just pi coding agent config
./install.sh --antigravity  # just Antigravity config and skills (~/.gemini)
./install.sh --all --dry-run # preview
```

## Testing changes

- Use `--dry-run` before real installs
- After Claude install, verify: `ls -la ~/.claude/CLAUDE.md`
- After Codex install, verify: `ls -la ~/.codex/AGENTS.md`
- After OpenCode install, verify: `ls -la ~/.config/opencode/AGENTS.md`
- Shell changes need `exec zsh` or a new terminal; `source ~/.zshrc` skips `.zshenv`
