#!/usr/bin/env bash

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Dotfiles directory
DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_DIR="$HOME/.dotfiles-backup-$(date +%Y%m%d-%H%M%S)"

# Flags
DRY_RUN=false
BACKUP=true
INSTALL_ALL=false
INSTALL_SHELL=false
INSTALL_GIT=false
INSTALL_CONFIG=false
INSTALL_SSH=false
INSTALL_SYNC=false
INSTALL_CLAUDE=false
INSTALL_CODEX=false
INSTALL_OPENCODE=false
INSTALL_CURSOR=false
INSTALL_CURSOR_PROJECT=false
INSTALL_PI=false
INSTALL_ANTIGRAVITY=false
INSTALL_PI_PACKAGES=false

# Helper functions
info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_usage() {
    cat << EOF
Usage: ./install.sh [OPTIONS]

Install dotfiles with symlinks.

OPTIONS:
    --all           Install all dotfiles
    --shell         Install shell configurations (.zshrc, .bashrc, etc.)
    --git           Install git configurations
    --config        Install tool configs (ripgrep, gh, ghostty)
    --ssh           Install SSH config
    --sync          Schedule nightly bin/repos-sync (launchd on macOS, cron on Linux)
    --claude        Install skills to Claude Code (~/.claude)
    --codex         Install skills (~/.agents) and subagents (~/.codex/agents) to Codex
    --opencode      Install config to OpenCode (~/.config/opencode)
    --cursor        Install skills to Cursor global (~/.cursor)
    --cursor-project Install skills to Cursor project (.cursor)
    --pi            Install skills and packages to pi coding agent (~/.pi/agent)
    --antigravity   Install AGENTS.md and skills to Antigravity (~/.gemini)
    --pi-packages   Install pi packages listed in agents/pi-packages.txt
    --no-backup     Skip backing up existing files
    --dry-run       Show what would be done without making changes
    -h, --help      Show this help message

EXAMPLES:
    ./install.sh --all                  # Install everything
    ./install.sh --shell --git          # Install only shell and git configs
    ./install.sh --all --dry-run        # Preview what would be installed

EOF
}

backup_file() {
    local file=$1
    local backup_path
    if [[ -e "$file" ]] && [[ ! -L "$file" ]]; then
        if [[ "$BACKUP" == true ]]; then
            mkdir -p "$BACKUP_DIR"
            backup_path="$BACKUP_DIR/$(basename "$file")"
            if [[ "$DRY_RUN" == true ]]; then
                info "[DRY RUN] Would backup: $file -> $backup_path"
            else
                cp -r "$file" "$backup_path"
                info "Backed up: $file -> $backup_path"
            fi
        fi
    fi
}

replace_generated() {
    local tmp=$1
    local dest=$2
    if cmp -s "$tmp" "$dest"; then
        rm -f "$tmp"
        return
    fi
    backup_file "$dest"
    mv -f "$tmp" "$dest"
}

create_symlink() {
    local source=$1
    local target=$2

    if [[ "$DRY_RUN" == true ]]; then
        info "[DRY RUN] Would symlink: $target -> $source"
        return
    fi

    # Create parent directory if needed
    mkdir -p "$(dirname "$target")"

    # Remove existing file/symlink
    if [[ -L "$target" ]]; then
        rm "$target"
    elif [[ -e "$target" ]]; then
        backup_file "$target"
        rm -rf "$target"
    fi

    # Create symlink
    ln -s "$source" "$target"
    info "Linked: $target -> $source"
}

remove_deprecated_skill_symlinks() {
    local skills_dir=$1
    local deprecated_skills=(
        "audit-ai-code"
        "audit-ai-writing"
        "clean-coder"
        "clean-gone"
        "emil-design-engineering"
        "design-rules"
        "web-animation-design"
        "code-review-prompt"
        "garry-tan-code-review"
        "iterate-forever"
        "loop-on-ci"
        "new-skill"
        "pair-programming"
        "subagent-orchestrator"
        "agent-browser"
        "agentcore"
        "asana-cli"
        "bro"
        "derive-client"
        "electron"
        "handoff"
        "html-communication"
        "protected-vercel-deployments"
        "simple-html-artifact"
        "slack"
        "vercel-sandbox"
        "ultragoal"
        "animate"
        "animate-expo"
        "animation-vocabulary"
        "apple-design"
        "ask-emil"
        "ask-sonner"
        "break-ui"
        "choreograph"
        "find-animation-opportunities"
        "gestures"
        "improve-animations"
        "learn-taste"
        "mobile-native"
        "pick-ui-library"
        "remove-animations"
        "review-animations"
        "gh-commit"
    )

    for skill_name in "${deprecated_skills[@]}"; do
        local target="$skills_dir/$skill_name"
        if [[ -L "$target" ]]; then
            if [[ "$DRY_RUN" == true ]]; then
                info "[DRY RUN] Would remove deprecated skill symlink: $target"
            else
                rm "$target"
                info "Removed deprecated skill symlink: $target"
            fi
        elif [[ -e "$target" ]]; then
            warn "Deprecated skill path is not a symlink; leaving unchanged: $target"
        fi
    done
}

remove_skipped_skill_symlinks() {
    local skills_dir=$1
    shift
    for skill_name in "$@"; do
        local target="$skills_dir/$skill_name"
        [[ -L "$target" ]] || continue
        [[ "$(readlink "$target")" == */agents/skills/"$skill_name" ]] || continue
        if [[ "$DRY_RUN" == true ]]; then
            info "[DRY RUN] Would remove skipped skill symlink: $target"
        else
            rm "$target"
            info "Removed skipped skill symlink: $target"
        fi
    done
}

remove_deprecated_subagents() {
    local agents_dir=$1
    local extension=$2
    local deprecated_subagents=("codex-review")

    for subagent_name in "${deprecated_subagents[@]}"; do
        local target="$agents_dir/$subagent_name.$extension"
        [[ -e "$target" || -L "$target" ]] || continue
        if [[ "$DRY_RUN" == true ]]; then
            info "[DRY RUN] Would remove deprecated subagent: $target"
        else
            backup_file "$target"
            rm "$target"
            info "Removed deprecated subagent: $target"
        fi
    done
}

install_skill_dependencies() {
    if [[ ! -d "$DOTFILES_DIR/agents/skills" ]]; then
        return
    fi

    local found=false
    for package_file in "$DOTFILES_DIR/agents/skills"/*/package.json; do
        [[ -f "$package_file" ]] || continue
        found=true
        local skill_dir
        skill_dir="$(dirname "$package_file")"

        if [[ "$DRY_RUN" == true ]]; then
            info "[DRY RUN] Would install skill dependencies: $skill_dir"
        elif command -v bun >/dev/null 2>&1; then
            info "Installing skill dependencies: $skill_dir"
            (cd "$skill_dir" && bun install)
        else
            warn "bun command not found; skipping skill dependencies for $skill_dir"
        fi
    done

    if [[ "$found" == true ]] && [[ "$DRY_RUN" == false ]] && ! command -v bun >/dev/null 2>&1; then
        warn "Some skills require JavaScript dependencies. Install Bun, then run ./install.sh for your agent again."
    fi
}

install_shell() {
    info "Installing shell configurations..."
    create_symlink "$DOTFILES_DIR/shell/.zshenv" "$HOME/.zshenv"
    create_symlink "$DOTFILES_DIR/shell/.zshrc" "$HOME/.zshrc"
    create_symlink "$DOTFILES_DIR/shell/.zprofile" "$HOME/.zprofile"
    create_symlink "$DOTFILES_DIR/shell/.bashrc" "$HOME/.bashrc"
    create_symlink "$DOTFILES_DIR/shell/.bash_profile" "$HOME/.bash_profile"

    info "Installing bin scripts..."
    local script
    for script in "$DOTFILES_DIR"/bin/*; do
        create_symlink "$script" "$HOME/.local/bin/$(basename "$script")"
    done
}

install_git() {
    info "Installing git configurations..."
    create_symlink "$DOTFILES_DIR/git/.gitconfig" "$HOME/.gitconfig"
    create_symlink "$DOTFILES_DIR/git/ignore" "$HOME/.config/git/ignore"

    # Create local gitconfig if it doesn't exist
    if [[ ! -f "$HOME/.gitconfig.local" ]]; then
        if [[ "$DRY_RUN" == false ]]; then
            cp "$DOTFILES_DIR/git/.gitconfig.local.example" "$HOME/.gitconfig.local"
            warn "Created ~/.gitconfig.local - please edit with your name and email"
        else
            info "[DRY RUN] Would create ~/.gitconfig.local from example"
        fi
    fi
}

install_config() {
    info "Installing tool configurations..."
    create_symlink "$DOTFILES_DIR/config/.ripgreprc" "$HOME/.ripgreprc"
    create_symlink "$DOTFILES_DIR/config/gh" "$HOME/.config/gh"
    create_symlink "$DOTFILES_DIR/config/dcg/config.toml" "$HOME/.config/dcg/config.toml"
    if [[ "$(uname -s)" == Darwin ]]; then
        create_symlink "$DOTFILES_DIR/config/ghostty/config" "$HOME/Library/Application Support/com.mitchellh.ghostty/config"
    else
        create_symlink "$DOTFILES_DIR/config/ghostty/config" "$HOME/.config/ghostty/config"
    fi
}

install_sync() {
    info "Scheduling nightly repos-sync..."
    local log="$HOME/.local/state/repos-sync.log"
    if [[ "$(uname -s)" == Darwin ]]; then
        install_sync_launchd "$log"
    else
        install_sync_cron "$log"
    fi
}

install_sync_launchd() {
    local log=$1
    local label="com.dots.repos-sync"
    local plist="$HOME/Library/LaunchAgents/$label.plist"
    local domain
    domain="gui/$(id -u)"

    if [[ "$DRY_RUN" == true ]]; then
        info "[DRY RUN] Would write $plist (daily 03:00) and load it"
        return
    fi

    mkdir -p "$(dirname "$plist")" "$(dirname "$log")"
    local tmp
    tmp="$(mktemp "$plist.XXXXXX")"
    cat > "$tmp" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DOTFILES_DIR/bin/repos-sync</string>
    </array>
    <key>StartCalendarInterval</key>
    <dict>
        <key>Hour</key>
        <integer>3</integer>
        <key>Minute</key>
        <integer>0</integer>
    </dict>
    <key>StandardOutPath</key>
    <string>$log</string>
    <key>StandardErrorPath</key>
    <string>$log</string>
</dict>
</plist>
EOF

    local changed=true
    cmp -s "$tmp" "$plist" && changed=false
    mv -f "$tmp" "$plist"

    if ! launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootstrap "$domain" "$plist"
        info "Loaded $label (daily 03:00, log: $log)"
    elif [[ "$changed" == true && -z "${REPOS_SYNC_RUNNING:-}" ]]; then
        launchctl bootout "$domain/$label"
        launchctl bootstrap "$domain" "$plist"
        info "Reloaded $label"
    fi
}

install_sync_cron() {
    local log=$1
    local job="$DOTFILES_DIR/bin/repos-sync"
    local line="0 3 * * * \"$job\" >> \"$log\" 2>&1"

    if ! command -v crontab >/dev/null 2>&1; then
        warn "crontab not found; skipping nightly repos-sync"
        return
    fi

    local current
    current="$(crontab -l 2>/dev/null || true)"
    if grep -qxF "$line" <<< "$current"; then
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        info "[DRY RUN] Would add cron job: $line"
        return
    fi

    mkdir -p "$(dirname "$log")"
    { grep -vF "/bin/repos-sync\"" <<< "$current" || true; echo "$line"; } | grep -v '^$' | crontab -
    info "Added cron job: $line"
}

install_ssh() {
    info "Installing SSH configuration..."
    create_symlink "$DOTFILES_DIR/ssh/config" "$HOME/.ssh/config"
}

install_claude() {
    info "Installing Claude Code configuration..."

    # Install global AGENTS.md as CLAUDE.md
    create_symlink "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.claude/CLAUDE.md"

    # Install settings.json
    create_symlink "$DOTFILES_DIR/.claude/settings.json" "$HOME/.claude/settings.json"

    # Install statusline command script
    create_symlink "$DOTFILES_DIR/.claude/statusline-command.sh" "$HOME/.claude/statusline-command.sh"

    # Make statusline script executable
    if [[ "$DRY_RUN" == false ]]; then
        chmod +x "$DOTFILES_DIR/.claude/statusline-command.sh"
    fi

    # Install hooks (settings.json points SessionStart at ~/.claude/hooks/*)
    if [[ -d "$DOTFILES_DIR/.claude/hooks" ]]; then
        for hook in "$DOTFILES_DIR/.claude/hooks"/*.sh; do
            if [[ -f "$hook" ]]; then
                [[ "$DRY_RUN" == false ]] && chmod +x "$hook"
                create_symlink "$hook" "$HOME/.claude/hooks/$(basename "$hook")"
            fi
        done
    fi

    # Create settings.local.json if it doesn't exist
    if [[ ! -f "$HOME/.claude/settings.local.json" ]]; then
        if [[ "$DRY_RUN" == false ]]; then
            cp "$DOTFILES_DIR/.claude/settings.local.json.example" "$HOME/.claude/settings.local.json"
            info "Created ~/.claude/settings.local.json from example"
        else
            info "[DRY RUN] Would create ~/.claude/settings.local.json from example"
        fi
    fi

    # Install subagents
    remove_deprecated_subagents "$HOME/.claude/agents" "md"
    if [[ -d "$DOTFILES_DIR/agents/subagents" ]]; then
        for subagent in "$DOTFILES_DIR/agents/subagents"/*.md; do
            if [[ -f "$subagent" ]]; then
                create_symlink "$subagent" "$HOME/.claude/agents/$(basename "$subagent")"
            fi
        done
    fi

    # Install skills (skip skills meant for other agents)
    local CLAUDE_SKIP_SKILLS=("claude-review" "self-improve")
    remove_deprecated_skill_symlinks "$HOME/.claude/skills"
    if [[ -d "$DOTFILES_DIR/agents/skills" ]]; then
        for skill_dir in "$DOTFILES_DIR/agents/skills"/*; do
            local skill_name
            skill_name="$(basename "$skill_dir")"
            if [[ -d "$skill_dir" ]] && [[ "$skill_name" != ".gitkeep" ]] && [[ " ${CLAUDE_SKIP_SKILLS[*]} " != *" $skill_name "* ]]; then
                create_symlink "$skill_dir" "$HOME/.claude/skills/$skill_name"
            fi
        done
    fi
}

install_codex() {
    info "Installing Codex (OpenAI) configuration..."

    # Install global AGENTS.md
    create_symlink "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.codex/AGENTS.md"

    # Create config.toml from example if it doesn't exist
    if [[ ! -f "$HOME/.codex/config.toml" ]]; then
        if [[ "$DRY_RUN" == false ]]; then
            cp "$DOTFILES_DIR/.codex/config.toml.example" "$HOME/.codex/config.toml"
            info "Created ~/.codex/config.toml from example - edit to add your API keys"
        else
            info "[DRY RUN] Would create ~/.codex/config.toml from example"
        fi
    fi

    # Install skills (skip skills meant for other agents)
    # Antigravity also reads ~/.agents/skills; install_antigravity hides gemini-review there
    local CODEX_SKIP_SKILLS=("codex-computer-use" "codex-review")
    remove_deprecated_skill_symlinks "$HOME/.agents/skills"
    if [[ -d "$DOTFILES_DIR/agents/skills" ]]; then
        for skill_dir in "$DOTFILES_DIR/agents/skills"/*; do
            local skill_name
            skill_name="$(basename "$skill_dir")"
            if [[ -d "$skill_dir" ]] && [[ "$skill_name" != ".gitkeep" ]] && [[ " ${CODEX_SKIP_SKILLS[*]} " != *" $skill_name "* ]]; then
                create_symlink "$skill_dir" "$HOME/.agents/skills/$skill_name"
            fi
        done
    fi
    remove_skipped_skill_symlinks "$HOME/.agents/skills" "${CODEX_SKIP_SKILLS[@]}"

    remove_deprecated_subagents "$HOME/.codex/agents" "toml"
    install_codex_agents
}

# Translate Claude subagent markdown (YAML frontmatter + body) into Codex's
# native subagent format: per-agent TOML files in ~/.codex/agents/.
# - name/description -> top-level basic strings
# - markdown body    -> developer_instructions as a TOML literal ''' block
# - model            -> omitted so the agent inherits the parent Codex session
# - tools            -> dropped (Codex scopes via sandbox_mode/mcp_servers, not an allowlist)
# Docs: https://developers.openai.com/codex/subagents
install_codex_agents() {
    if [[ ! -d "$DOTFILES_DIR/agents/subagents" ]]; then
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        for src in "$DOTFILES_DIR/agents/subagents"/*.md; do
            [[ -f "$src" ]] || continue
            info "[DRY RUN] Would translate + install Codex agent: ~/.codex/agents/$(basename "${src%.md}").toml"
        done
        return
    fi

    mkdir -p "$HOME/.codex/agents"
    local count=0
    for src in "$DOTFILES_DIR/agents/subagents"/*.md; do
        [[ -f "$src" ]] || continue
        local name dest tmp
        name="$(basename "${src%.md}")"
        dest="$HOME/.codex/agents/$name.toml"
        # Write to a temp file in the same dir, then atomically replace. This
        # avoids following a symlinked $dest (which redirection would do,
        # clobbering the link target outside this dir with no backup) and
        # prevents leaving a half-written file if awk fails mid-stream.
        tmp="$(mktemp "$HOME/.codex/agents/.$name.XXXXXX")"
        awk -v fallback="$name" -v q="'''" '
            BEGIN { fm = 0; n = 0; nm = ""; desc = "" }
            /^---[[:space:]]*$/ { fm++; next }
            fm == 1 && /^name:[[:space:]]*/ { nm = $0; sub(/^name:[[:space:]]*/, "", nm); next }
            fm == 1 && /^description:[[:space:]]*/ { desc = $0; sub(/^description:[[:space:]]*/, "", desc); next }
            fm == 1 { next }
            fm >= 2 { body[++n] = $0 }
            END {
                if (nm == "") nm = fallback
                sub(/^"/, "", nm); sub(/"$/, "", nm)
                sub(/^"/, "", desc); sub(/"$/, "", desc)
                gsub(/"/, "\\\"", nm)
                gsub(/"/, "\\\"", desc)
                printf("name = \"%s\"\n", nm)
                printf("description = \"%s\"\n", desc)
                printf("developer_instructions = %s\n", q)
                started = 0; m = 0
                for (i = 1; i <= n; i++) {
                    if (!started && body[i] ~ /^[[:space:]]*$/) continue
                    started = 1
                    out[++m] = body[i]
                }
                while (m > 0 && out[m] ~ /^[[:space:]]*$/) m--
                for (i = 1; i <= m; i++) print out[i]
                printf("%s\n", q)
            }
        ' "$src" > "$tmp"
        replace_generated "$tmp" "$dest"
        count=$((count + 1))
    done
    info "Translated $count Claude subagent(s) -> ~/.codex/agents/"
}

install_opencode() {
    info "Installing OpenCode configuration..."

    # Install global instructions file
    create_symlink "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.config/opencode/AGENTS.md"

    # Create config from example if it doesn't exist
    if [[ ! -f "$HOME/.config/opencode/opencode.json" ]]; then
        if [[ "$DRY_RUN" == false ]]; then
            cp "$DOTFILES_DIR/.opencode/opencode.json.example" "$HOME/.config/opencode/opencode.json"
            info "Created ~/.config/opencode/opencode.json from example"
        else
            info "[DRY RUN] Would create ~/.config/opencode/opencode.json from example"
        fi
    else
        warn "Existing ~/.config/opencode/opencode.json left unchanged; ensure it includes ~/.config/opencode/AGENTS.md in instructions"
    fi

    # Install skills (skip skills meant for other agents)
    local OPENCODE_SKIP_SKILLS=("self-improve" "codex-computer-use")
    remove_deprecated_skill_symlinks "$HOME/.config/opencode/skills"
    if [[ -d "$DOTFILES_DIR/agents/skills" ]]; then
        for skill_dir in "$DOTFILES_DIR/agents/skills"/*; do
            local skill_name
            skill_name="$(basename "$skill_dir")"
            if [[ -d "$skill_dir" ]] && [[ "$skill_name" != ".gitkeep" ]] && [[ " ${OPENCODE_SKIP_SKILLS[*]} " != *" $skill_name "* ]]; then
                create_symlink "$skill_dir" "$HOME/.config/opencode/skills/$skill_name"
            fi
        done
    fi
}

install_cursor() {
    info "Installing Cursor (global) configuration..."

    # Install skills (skip skills meant for other agents)
    local CURSOR_SKIP_SKILLS=("self-improve" "codex-computer-use")
    remove_deprecated_skill_symlinks "$HOME/.cursor/skills"
    if [[ -d "$DOTFILES_DIR/agents/skills" ]]; then
        for skill_dir in "$DOTFILES_DIR/agents/skills"/*; do
            local skill_name
            skill_name="$(basename "$skill_dir")"
            if [[ -d "$skill_dir" ]] && [[ "$skill_name" != ".gitkeep" ]] && [[ " ${CURSOR_SKIP_SKILLS[*]} " != *" $skill_name "* ]]; then
                create_symlink "$skill_dir" "$HOME/.cursor/skills/$skill_name"
            fi
        done
    fi
}

install_antigravity() {
    info "Installing Antigravity configuration..."

    create_symlink "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.gemini/AGENTS.md"
    create_symlink "$DOTFILES_DIR/agents/antigravity/skills.json" "$HOME/.gemini/config/skills.json"

    # skills.json hides gemini-review from the copy --codex puts in ~/.agents/skills
    local ANTIGRAVITY_SKIP_SKILLS=("gemini-review")
    remove_deprecated_skill_symlinks "$HOME/.gemini/config/skills"
    for skill_dir in "$DOTFILES_DIR/agents/skills"/*; do
        local skill_name
        skill_name="$(basename "$skill_dir")"
        if [[ -d "$skill_dir" ]] && [[ " ${ANTIGRAVITY_SKIP_SKILLS[*]} " != *" $skill_name "* ]]; then
            create_symlink "$skill_dir" "$HOME/.gemini/config/skills/$skill_name"
        fi
    done
}

install_pi() {
    info "Installing pi coding agent configuration..."

    # Install global AGENTS.md
    create_symlink "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.pi/agent/AGENTS.md"

    # Install skills (skip skills meant for other agents)
    local PI_SKIP_SKILLS=("codex-computer-use")
    remove_deprecated_skill_symlinks "$HOME/.pi/agent/skills"
    if [[ -d "$DOTFILES_DIR/agents/skills" ]]; then
        for skill_dir in "$DOTFILES_DIR/agents/skills"/*; do
            local skill_name
            skill_name="$(basename "$skill_dir")"
            if [[ -d "$skill_dir" ]] && [[ "$skill_name" != ".gitkeep" ]] && [[ " ${PI_SKIP_SKILLS[*]} " != *" $skill_name "* ]]; then
                create_symlink "$skill_dir" "$HOME/.pi/agent/skills/$skill_name"
            fi
        done
    fi

    install_pi_packages
    install_pi_agents
}

install_pi_packages() {
    local packages_file="$DOTFILES_DIR/agents/pi-packages.txt"

    if [[ ! -f "$packages_file" ]]; then
        return
    fi

    info "Installing pi packages..."

    if [[ "$DRY_RUN" == false ]] && ! command -v pi >/dev/null 2>&1; then
        warn "pi command not found; skipping pi package installation"
        return
    fi

    while IFS= read -r package || [[ -n "$package" ]]; do
        [[ -n "$package" ]] || continue
        [[ "$package" != \#* ]] || continue

        if [[ "$DRY_RUN" == true ]]; then
            info "[DRY RUN] Would install pi package: $package"
        else
            pi install "$package"
        fi
    done < "$packages_file"
}

# Translate Claude subagent frontmatter (tools: Bash,Read,Grep,Glob; model: sonnet)
# into pi-compatible form (tools: bash,read,grep,find; model: dropped to inherit session).
# Pi subagent extension (badlogic/pi-mono examples) loads from ~/.pi/agent/agents/.
install_pi_agents() {
    if [[ ! -d "$DOTFILES_DIR/agents/subagents" ]]; then
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        for src in "$DOTFILES_DIR/agents/subagents"/*.md; do
            [[ -f "$src" ]] || continue
            info "[DRY RUN] Would translate + install pi agent: ~/.pi/agent/agents/$(basename "$src")"
        done
        return
    fi

    mkdir -p "$HOME/.pi/agent/agents"
    local count=0
    for src in "$DOTFILES_DIR/agents/subagents"/*.md; do
        [[ -f "$src" ]] || continue
        local name dest tmp
        name="$(basename "$src")"
        dest="$HOME/.pi/agent/agents/$name"
        # Same atomic-replace rationale as install_codex_agents: don't follow a
        # symlinked $dest, and don't leave a half-written file if awk fails.
        tmp="$(mktemp "$HOME/.pi/agent/agents/.$name.XXXXXX")"
        awk '
            BEGIN { fm_count = 0 }
            /^---$/ { fm_count++; print; next }
            fm_count == 1 && /^tools:/ {
                gsub(/Bash/, "bash"); gsub(/Read/, "read"); gsub(/Grep/, "grep");
                gsub(/Glob/, "find"); gsub(/Edit/, "edit"); gsub(/Write/, "write");
                print; next
            }
            fm_count == 1 && /^model:/ { next }
            { print }
        ' "$src" > "$tmp"
        replace_generated "$tmp" "$dest"
        count=$((count + 1))
    done
    info "Translated $count Claude subagent(s) -> ~/.pi/agent/agents/"
    warn "Subagent host extension required. Install via:"
    warn "  git clone https://github.com/badlogic/pi-mono ~/code/pi-mono"
    warn "  mkdir -p ~/.pi/agent/extensions/subagent"
    warn "  ln -sf ~/code/pi-mono/packages/coding-agent/examples/extensions/subagent/index.ts ~/.pi/agent/extensions/subagent/index.ts"
    warn "  ln -sf ~/code/pi-mono/packages/coding-agent/examples/extensions/subagent/agents.ts ~/.pi/agent/extensions/subagent/agents.ts"
}

install_cursor_project() {
    info "Installing Cursor (project) configuration..."

    # Install skills (skip skills meant for other agents)
    local CURSOR_PROJECT_SKIP_SKILLS=("self-improve" "codex-computer-use")
    remove_deprecated_skill_symlinks ".cursor/skills"
    if [[ -d "$DOTFILES_DIR/agents/skills" ]]; then
        for skill_dir in "$DOTFILES_DIR/agents/skills"/*; do
            local skill_name
            skill_name="$(basename "$skill_dir")"
            if [[ -d "$skill_dir" ]] && [[ "$skill_name" != ".gitkeep" ]] && [[ " ${CURSOR_PROJECT_SKIP_SKILLS[*]} " != *" $skill_name "* ]]; then
                create_symlink "$skill_dir" ".cursor/skills/$skill_name"
            fi
        done
    fi
}
# Parse arguments
if [[ $# -eq 0 ]]; then
    print_usage
    exit 1
fi

while [[ $# -gt 0 ]]; do
    case $1 in
        --all)
            INSTALL_ALL=true
            shift
            ;;
        --shell)
            INSTALL_SHELL=true
            shift
            ;;
        --git)
            INSTALL_GIT=true
            shift
            ;;
        --config)
            INSTALL_CONFIG=true
            shift
            ;;
        --ssh)
            INSTALL_SSH=true
            shift
            ;;
        --sync)
            INSTALL_SYNC=true
            shift
            ;;
        --claude)
            INSTALL_CLAUDE=true
            shift
            ;;
        --codex|--openai)
            INSTALL_CODEX=true
            shift
            ;;
        --opencode)
            INSTALL_OPENCODE=true
            shift
            ;;
        --cursor)
            INSTALL_CURSOR=true
            shift
            ;;
        --cursor-project)
            INSTALL_CURSOR_PROJECT=true
            shift
            ;;
        --pi)
            INSTALL_PI=true
            shift
            ;;
        --antigravity)
            INSTALL_ANTIGRAVITY=true
            shift
            ;;
        --pi-packages)
            INSTALL_PI_PACKAGES=true
            shift
            ;;
        --no-backup)
            BACKUP=false
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -h|--help)
            print_usage
            exit 0
            ;;
        *)
            error "Unknown option: $1"
            print_usage
            exit 1
            ;;
    esac
done

# Main installation
info "Starting dotfiles installation..."
if [[ "$DRY_RUN" == true ]]; then
    warn "Running in DRY RUN mode - no changes will be made"
fi

if [[ "$INSTALL_ALL" == true ]]; then
    install_shell
    install_git
    install_config
    install_ssh
    install_sync
    install_claude
    install_codex
    install_opencode
    install_cursor
    install_pi
    install_antigravity
else
    [[ "$INSTALL_SHELL" == true ]] && install_shell
    [[ "$INSTALL_GIT" == true ]] && install_git
    [[ "$INSTALL_CONFIG" == true ]] && install_config
    [[ "$INSTALL_SSH" == true ]] && install_ssh
    [[ "$INSTALL_SYNC" == true ]] && install_sync
    [[ "$INSTALL_CLAUDE" == true ]] && install_claude
    [[ "$INSTALL_CODEX" == true ]] && install_codex
    [[ "$INSTALL_OPENCODE" == true ]] && install_opencode
    [[ "$INSTALL_CURSOR" == true ]] && install_cursor
    [[ "$INSTALL_CURSOR_PROJECT" == true ]] && install_cursor_project
    [[ "$INSTALL_PI" == true ]] && install_pi
    [[ "$INSTALL_PI_PACKAGES" == true && "$INSTALL_PI" == false ]] && install_pi_packages
    [[ "$INSTALL_ANTIGRAVITY" == true ]] && install_antigravity
fi

if [[ "$INSTALL_ALL" == true ]] || [[ "$INSTALL_CLAUDE" == true ]] || [[ "$INSTALL_CODEX" == true ]] || [[ "$INSTALL_OPENCODE" == true ]] || [[ "$INSTALL_CURSOR" == true ]] || [[ "$INSTALL_CURSOR_PROJECT" == true ]] || [[ "$INSTALL_PI" == true ]] || [[ "$INSTALL_ANTIGRAVITY" == true ]]; then
    install_skill_dependencies
fi

if [[ "$DRY_RUN" == false ]]; then
    info "Installation complete!"
    if [[ "$BACKUP" == true ]] && [[ -d "$BACKUP_DIR" ]]; then
        info "Backups saved to: $BACKUP_DIR"
    fi
    warn "Don't forget to edit ~/.gitconfig.local with your name and email!"
else
    info "Dry run complete - no changes were made"
fi
