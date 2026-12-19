# Dotfiles

Personal dotfiles for macOS development environment.

## What's Included

- **Shell**: Zsh and Bash configurations with oh-my-zsh
- **Git**: Git configuration with Kaleidoscope integration and useful aliases
- **SSH**: macOS keychain integration
- **Terminal**: Ghostty terminal emulator configuration
- **Tools**: Ripgrep, GitHub CLI
- **AI**: Claude Code global configuration

## Prerequisites

For a fresh macOS machine, you only need:

- **macOS** (any recent version)
- **Internet connection**
- **Terminal** access

The bootstrap script will automatically install everything else, including:
- Xcode Command Line Tools
- Homebrew
- oh-my-zsh
- Git
- Essential development tools (bat, fd, ripgrep, zoxide, gh, tig)
- Bun (JavaScript runtime)
- Claude Code (AI coding assistant)

### Optional Applications

These are referenced in configs but not required:

- [Cursor](https://cursor.sh/) - Code editor
- [Sublime Text](https://www.sublimetext.com/) - Text editor
- [Kaleidoscope](https://kaleidoscope.app/) - Git diff/merge tool
- [Ghostty](https://ghostty.org/) - Terminal emulator

## Quick Start (Fresh macOS Install)

For a completely fresh macOS machine:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/carterdea/dots/main/bootstrap.sh)
```

This will:
1. Install Xcode Command Line Tools
2. Install Homebrew
3. Install oh-my-zsh
4. Clone this repository
5. Install essential tools (bat, fd, ripgrep, zoxide, gh, tig)
6. Install Bun
7. Install Claude Code
8. Run the dotfiles installer

## Manual Installation

Clone this repository:

```bash
git clone https://github.com/carterdea/dots.git ~/dots
cd ~/dots
```

### Install Everything

```bash
./install.sh --all
```

### Install Specific Components

```bash
# Shell configurations only
./install.sh --shell

# Git and shell
./install.sh --git --shell

# Preview without making changes
./install.sh --all --dry-run
```

### Available Flags

- `--all` - Install all configurations (includes Claude Code)
- `--shell` - Install shell configs (.zshrc, .bashrc, etc.)
- `--git` - Install git configurations
- `--config` - Install tool configs (ripgrep, gh, ghostty)
- `--ssh` - Install SSH config
- `--sync` - Schedule nightly `repos-sync` at 03:00 (launchd on macOS, systemd timer on Linux)
- `--claude` - Install skills to Claude Code (~/.claude)
- `--codex` / `--openai` - Install skills to Codex (~/.agents)
- `--antigravity` - Install AGENTS.md and skills for Antigravity (~/.gemini, ~/.agents/skills)
- `--no-backup` - Skip backing up existing files
- `--dry-run` - Preview changes without applying them

## Post-Installation

### Git Configuration

If git doesn't already know your name and email, the installer warns. Put them in `~/.gitconfig.local`:

```ini
[user]
    name = Your Name
    email = your.email@example.com
```

### AI Assistant Configuration

If you installed Codex, edit `~/.codex/config.toml` with your API keys:

```bash
cursor ~/.codex/config.toml
```

Replace the placeholder values:
- `ghp_YOUR_GITHUB_PAT_HERE` → Your GitHub PAT from https://github.com/settings/tokens
- `ctx7sk-YOUR_CONTEXT7_KEY_HERE` → Your Context7 key from https://context7.com

### Shell Reload

```bash
# Reload zsh. Use exec rather than `source ~/.zshrc`, which skips .zshenv
# and so leaves exports like LEFTHOOK_BIN unset in the current shell.
exec zsh

# Or open a new terminal
```

## Keeping Machines in Sync

`repos-sync` fast-forwards the default branch of every repo in `~/Sites` to origin. It skips any repo with uncommitted changes on that branch, local commits, or the branch checked out in another worktree, and never stashes, merges, or resets. If `dots` moved, it re-runs `install.sh --all` (override with `REPOS_SYNC_INSTALL_ARGS`).

`install.sh --sync` (part of `--all`) runs it nightly: launchd on macOS, a systemd user timer on Linux. Logs go to `~/.local/state/repos-sync.log`. Over ssh on macOS, `repos-sync` starts that launchd job instead of syncing in the ssh session, because only the login session can unlock the keychain and ssh agent that private repos need. It waits for the job and prints its log.

`up` runs `repos-sync`, then upgrades the machine: on macOS `brew bundle` from the Brewfile and `brew upgrade`; on Omarchy `omarchy-update -y`; everywhere `uv tool`, `bun -g`, `gh` extensions, and `claude`. It keeps going past a failed step and exits non-zero at the end. It is manual on purpose; upgrades can break things.

`fleet` runs a command in a login shell on every host in `config/fleet/hosts` (linked to `~/.config/fleet/hosts`). The host it runs on executes locally; the rest go over ssh.

```bash
fleet repos-sync      # sync every host now
fleet up              # upgrade every host
fleet 'brew bundle'   # or any other command
```

Each host needs SSH from every other host with no prompt, and `gh auth login` once so night fetches can authenticate. Omarchy's updater needs passwordless sudo.

- macOS: turn on Remote Login and add each other host's public key to `~/.ssh/authorized_keys`. The key ssh offers must work unattended: no passphrase, or already loaded in the agent.
- Linux: `tailscale set --ssh`, and the tailnet policy's `ssh` rule needs `"action": "accept"`. With `"check"`, each connection waits for a browser login and `fleet` hangs until it times out.

On Omarchy, install leaves `~/.bashrc`, `~/.bash_profile`, and the ghostty config alone; Omarchy owns them.

## Brewfile

Install all packages from the Brewfile:

```bash
brew bundle install --file=~/dots/Brewfile
```

Generate a new Brewfile from your current setup:

```bash
brew bundle dump --file=~/dots/Brewfile --force
```

## Testing

Validate the install scripts and config sources before committing:

```bash
./tests/run_tests.sh
```

This runs `shellcheck` on `install.sh`/`bootstrap.sh` and the bats suites
(`install.bats`, `source_files.bats`), which assert the installer is executable
and every file it symlinks actually exists. Pair with `./install.sh --all --dry-run`
to preview symlink changes without touching your home directory.

## Structure

```
dots/
├── bootstrap.sh            # Fresh macOS setup script
├── install.sh              # Installation script
├── Brewfile                # Homebrew package list
├── AGENTS.md               # Repo-specific agent instructions
├── README.md               # This file
├── tests/                  # bats + shellcheck suite (run_tests.sh)
├── shell/                  # Shell configurations
│   ├── .zshrc
│   ├── .zprofile
│   ├── .bashrc
│   └── .bash_profile
├── git/                    # Git configurations
│   ├── .gitconfig
│   ├── .gitconfig.local.example
│   └── ignore
├── config/                 # Tool configurations
│   ├── .ripgreprc
│   ├── gh/
│   │   └── config.yml
│   └── ghostty/
│       └── config
├── ssh/                    # SSH configuration
│   └── config
└── agents/                 # Shared agent config (Claude, Codex, Antigravity)
    ├── AGENTS.md           # Global instructions
    ├── subagents/          # Subagent definitions (14 agents)
    └── skills/             # Skills (88 skills)
```

## AI Assistant Configuration

Your dotfiles include skills that work across Claude Code, Codex, and Antigravity.

Each agent loads each skill once. Claude reads `~/.claude/skills`. Codex and Antigravity share `~/.agents/skills`; Antigravity's own `~/.gemini/config/skills` holds only the skills Codex skips, and `agents/antigravity/skills.json` hides `gemini-review` from it. Codex also reads `~/.codex/skills`, so install removes any copy of a dots skill found there, backing up real folders first. Codex skips `skill-creator` because it ships its own.

Some shared skills include a `package.json` for local validation helpers. Any agent install target (`--claude`, `--codex`, `--antigravity`, or `--all`) runs `bun install` in those skill directories so their scripts work through the symlinks.

### Available Skills

**Development Workflow:**
- `/app-store-preflight-compliance` - Pre-submission App Store compliance scanner workflow
- `/design-doc` - Technical design documents
- `/execute-plan` - Work through a plan file task-by-task
- `/qa` - Browser-based QA against a plan file
- `/de-slop` - Remove AI artifacts and clean AI-shaped code before PRs
- `/make-tests` - Generate tests for current changes
- `/dogfood` - Exploratory test web app, structured bug report
- `/merge-conflicts` - Rebase onto main, resolve conflicts, force-push

**GitHub Workflow:**
- `/gh-review-pr` - Thorough PR review
- `/gh-address-pr-comments` - Watch PR comments and fix valid review feedback
- `/gh-fix-ci` - Fix first failing CI check
- `/clean-worktrees` - Audit and clean agent worktrees and gone branches safely
- `/clean-docker` - Remove Docker containers, images and anonymous volumes left by deleted or merged checkouts
- `/catch-up` - Catch up on an old thread: drop the work if it is no longer needed, or rebase it and summarize where it stands. Vendored from [t3dotgg/tstack](https://github.com/t3dotgg/tstack/tree/main/skills/catch-up)
- `/modernize` - Rebase an old PR and decide whether it should be modernized, reworked, or closed. Vendored from [t3dotgg/tstack](https://github.com/t3dotgg/tstack/tree/main/skills/modernize)
- `/takeover` - Take over another PR, branch, or agent thread and finish it while keeping the original authors' credit. Vendored from [t3dotgg/tstack](https://github.com/t3dotgg/tstack/tree/main/skills/takeover)
- `/trello-delivery` - Ship a Trello ticket end to end as a reviewable PR (non-Shopify web apps). Requires the `trello-cli` binary from [Scale-Flow/trello-cli](https://github.com/Scale-Flow/trello-cli)

**Code Quality and Review:**
- `/rams` - Accessibility and visual design review
- `/codex-review` - Second opinion via the OpenAI Codex CLI
- `/claude-review` - Second opinion via Claude Code CLI
- `/gemini-review` - Second opinion via Gemini 4 Neon through the Antigravity CLI
- `/code-simplifier` - Simplify recently modified code
- `/database-schema-designer` - Design robust SQL and NoSQL schemas
- `/baseline` - Install quality baseline (linter, hooks, dead-code scan)
- `/quality-python` - Python structure, typing, error handling, IO, and tests
- `/quality-react` - React structure, state ownership, effects, accessibility, and tests
- `/quality-ruby` - Ruby/Rails structure, ActiveRecord, errors, and RSpec quality
- `/quality-typescript` - Stronger TypeScript domain types, strictness, and test boundaries
- `/react-doctor` - Catch React issues after changes
- `/react-router` - React Router patterns and mode-specific guidance
- `/vercel-react-best-practices` - React/Next.js performance patterns
- `/nestjs-best-practices` - NestJS architecture and API patterns
- `/security-audit` - Multi-phase security audit with isolated hunters, adversarial validation, and schema-checked findings. Vendored from [cloudflare/security-audit-skill](https://github.com/cloudflare/security-audit-skill)
- `/audit-ai-frontend` - Triage AI-looking UI (generic aesthetics, weak copy, a11y gaps)
- `/improve` - Senior codebase survey and improvement plan
- `/improve-codebase-architecture` - Find deepening opportunities toward deep modules
- `/refactor-campaigns` - Refactor orchestration-heavy code toward smaller modules
- `/thermo-nuclear-code-quality-review` - Extremely strict maintainability review

**Planning and Thinking:**
- `/grill-me` - Stress-test plan via relentless interview
- `/zoom-out` - Higher-level perspective on a section of code
- `/prove-it-bug-fix` - Failing reproduction test before fix

**Frontend and Design:**
- `/emil-design-eng` - Emil Kowalski's broad design engineering skill, for tasks wider than any focused `emil-*` skill. From [emilkowalski/skills](https://github.com/emilkowalski/skills/tree/main/skills/emil-design-eng)
- `/interface-details` - Crafted UI micro-interactions and details
- `/stageshow` - Product UI illustrations and animated cursor demos. Vendored from [benjitaylor/skills](https://github.com/benjitaylor/skills/tree/main/stageshow)
- `/no-ui-flash` - Prevent wrong-state flashes in SPA/SSR auth and state gates
- `/shopify-liquid-patterns` - Liquid code patterns
- `/vertical-feature-architect` - Add net-new product workflows across a stack

**Emil Kowalski UI Skills:**
The `emil-*` skills come from Emil Kowalski's paid [AI for UI](https://aiforui.dev/) course, copied from its installer output (2026-12-10). `emil-design-eng`, `animation-performance`, and `write-swift` come from his public [emilkowalski/skills](https://github.com/emilkowalski/skills), and `prototype` is a local adaptation; each keeps a `PROVENANCE.md`. Start with `/emil-ask-emil` to pick one.

- Build something new: `/prototype` or `/emil-get-creative` to find a direction, `/emil-pick-ui-library` before adding a dependency, then `/emil-animate`, `/emil-choreograph`, `/emil-gestures`, `/emil-component-design`, `/emil-forms-and-inputs`, `/emil-ask-sonner`, or `/emil-build-a-tool`
- Visual foundations: `/emil-design-foundations`, `/emil-typography`, `/emil-color`, `/emil-surfaces`, `/emil-interaction-details`, `/emil-ui-polish`
- Design systems: `/emil-design-system-setup`, `/emil-design-system-review`, `/emil-kitchen-sink`
- Before shipping: `/emil-ui-review`, `/emil-break-ui`, `/emil-interrupt-ui`, `/emil-fix-layout-shift`, `/emil-review-animations`, `/emil-touch-and-accessibility`, `/emil-performance`, `/animation-performance`, `/emil-prep-for-prod`
- Fix an existing app: `/emil-improve-animations`, `/emil-find-animation-opportunities`, `/emil-remove-animations`, `/emil-unslop-design`, `/emil-unslop-writing`
- Build for mobile: `/emil-mobile-native`, `/emil-animate-expo`, `/write-swift`
- References: `/emil-apple-design`, `/emil-animation-vocabulary`, `/emil-design-vocabulary`, `/emil-engineering-vocabulary`, `/emil-ask-lapse`
- Thinking and output: `/emil-product-thinking`, `/emil-borrow-a-brain`, `/emil-package-my-work`, `/emil-writing-skills`
- End of session: `/emil-learn-taste` turns your design corrections into `DESIGN.md` rules

**Shopify:**
- `/shopify-app-store-review` - Shopify App Store review requirements
- `/shopify-baseline` - Shopify theme/app quality baseline
- `/shopify-dev-theme` - Dev theme from current branch
- `/shopify-payments-apps` - Shopify payments app APIs and validation
- `/shopify-polaris-admin-extensions` - Polaris Admin UI extension code and validation
- `/shopify-polaris-app-home` - Polaris app home code and validation
- `/shopify-storefront-graphql` - Storefront GraphQL queries, mutations, and validation
- `/shopify-theme-pull` - Pull merchant content from live theme
- `/shopify-trello-delivery` - Ship Shopify Trello tickets through PR, preview theme, screenshots, and Trello handoff. Requires the `trello-cli` binary from [Scale-Flow/trello-cli](https://github.com/Scale-Flow/trello-cli)
- `/shopify-trello-qa` - Verify finished Shopify Trello ticket work
- `/shopify-use-shopify-cli` - Shopify CLI operational workflows

**Writing:**
- `/humanize-ai-text` - Humanize AI-shaped writing, audit LLM residue, and triage citations
- `/smart-brevity` - Smart Brevity rewriting
- `/write-better-error-messages` - Product error message review and rewrite
- `/writing-great-skills` - Reference for writing and editing skills

**Browser Automation:**

**External Tools:**
- `/reverse-engineer-anything` - Reverse engineer binaries, Electron/JS apps, .NET, firmware, and websites via the REA MCP. Vendored from [morluto/rea](https://github.com/morluto/rea); needs `npx rea-agents setup` for the MCP server
- `/trello-cli` - Drive Trello (boards, lists, cards, comments, checklists, labels) through the `trello-cli`. Requires the binary from [Scale-Flow/trello-cli](https://github.com/Scale-Flow/trello-cli)

**Meta:**
- `/skill-creator` - Create, edit, evaluate, benchmark skills
- `/self-improve` - Codex session-driven self-improvement
- `/teach` - Teach a skill or concept with workspace-local lessons
- `/wizard` - Generate interactive bash wizards

### Installation Options

```bash
# Install to Claude Code only
./install.sh --claude

# Install to Codex
./install.sh --codex

# Install to Antigravity
./install.sh --antigravity

# Install to all (Claude, Codex, Antigravity)
./install.sh --all
```

## Features

### Shell

- Clean, organized zsh configuration
- oh-my-zsh with useful plugins (git, docker, z, colorize)
- History configuration (10k lines, deduplication, sharing)
- asdf version manager, NVM, Bun, Rust support
- Useful aliases

### Git

- Default branch: `main`
- Auto-setup remote on push
- Kaleidoscope for diffs and merges
- Useful aliases (`st`, `co`, `br`, `lg`)
- Better diff output with color-moved

### Global Gitignore

Automatically ignores common files:
- macOS files (`.DS_Store`)
- IDE configs (`.vscode/`, `.idea/`)
- Environment files (`.env*`)
- Build outputs (`dist/`, `__pycache__/`)
- Dependencies (`node_modules/`)

## Uninstallation

The install script creates backups in `~/.dotfiles-backup-TIMESTAMP/`. To restore:

```bash
# Find your backup
ls -la ~ | grep dotfiles-backup

# Restore from backup
cp -r ~/.dotfiles-backup-TIMESTAMP/.zshrc ~/.zshrc
```

## Credits

Inspired by [jxnl/dots](https://github.com/jxnl/dots) & [brendon-codes/dotfiles](https://github.com/brendon-codes/dotfiles)
