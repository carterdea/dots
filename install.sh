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
INSTALL_ANTIGRAVITY=false
INSTALL_PI=false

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
    --sync          Schedule bin/repos-sync every 30 minutes (launchd on macOS, systemd timer on Linux)
    --claude        Install skills to Claude Code (~/.claude)
    --codex         Install skills (~/.agents) and subagents (~/.codex/agents) to Codex
    --antigravity   Install AGENTS.md and skills for Antigravity (~/.gemini, ~/.agents/skills)
    --pi            Install Pi APPEND_SYSTEM.md and opt-in skills config (~/.pi/agent)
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
    local rel backup_path
    if [[ -e "$file" ]] && [[ ! -L "$file" ]]; then
        if [[ "$BACKUP" == true ]]; then
            if [[ "$file" == "$HOME/"* ]]; then
                rel="${file#"$HOME/"}"
            else
                rel="$(basename "$file")"
            fi
            backup_path="$BACKUP_DIR/$rel"
            if [[ "$DRY_RUN" == true ]]; then
                info "[DRY RUN] Would backup: $file -> $backup_path"
            else
                mkdir -p "$(dirname "$backup_path")"
                cp -R "$file" "$backup_path"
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

is_omarchy() {
    [[ -d "$HOME/.local/share/omarchy" || -d /usr/share/omarchy ]]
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

remove_skill_symlink() {
    local target=$1
    local reason=$2
    if [[ "$DRY_RUN" == true ]]; then
        info "[DRY RUN] Would remove $reason skill symlink: $target"
        return
    fi
    rm "$target"
    info "Removed $reason skill symlink: $target"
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
        "babysit-pr"
    )

    for skill_name in "${deprecated_skills[@]}"; do
        local target="$skills_dir/$skill_name"
        if [[ -L "$target" ]]; then
            remove_skill_symlink "$target" deprecated
        elif [[ -e "$target" ]]; then
            warn "Deprecated skill path is not a symlink; leaving unchanged: $target"
        fi
    done

    for target in "$skills_dir"/*; do
        [[ -L "$target" && ! -e "$target" ]] || continue
        [[ "$(readlink "$target")" == "$DOTFILES_DIR/agents/skills/"* ]] || continue
        remove_skill_symlink "$target" removed
    done
}

remove_skipped_skill_symlinks() {
    local skills_dir=$1
    shift
    for skill_name in "$@"; do
        local target="$skills_dir/$skill_name"
        [[ -L "$target" ]] || continue
        [[ "$(readlink "$target")" == */agents/skills/"$skill_name" ]] || continue
        remove_skill_symlink "$target" skipped
    done
}

CODEX_SKIP_SKILLS=("codex-computer-use" "codex-review" "skill-creator")

is_codex_skipped() {
    [[ " ${CODEX_SKIP_SKILLS[*]} " == *" $1 "* ]]
}

remove_codex_skill_copy() {
    local target="$HOME/.codex/skills/$1"
    [[ -e "$target" || -L "$target" ]] || return 0
    if [[ "$DRY_RUN" == true ]]; then
        info "[DRY RUN] Would remove duplicate Codex skill: $target"
        return
    fi
    backup_file "$target"
    rm -rf "$target"
    info "Removed duplicate Codex skill: $target"
}

install_shared_skills() {
    remove_deprecated_skill_symlinks "$HOME/.agents/skills"
    remove_deprecated_skill_symlinks "$HOME/.codex/skills"
    for skill_dir in "$DOTFILES_DIR/agents/skills"/*/; do
        local skill_name
        skill_name="$(basename "$skill_dir")"
        if is_codex_skipped "$skill_name"; then
            remove_skipped_skill_symlinks "$HOME/.agents/skills" "$skill_name"
        else
            create_symlink "${skill_dir%/}" "$HOME/.agents/skills/$skill_name"
            remove_codex_skill_copy "$skill_name"
        fi
    done
}

remove_deprecated_subagents() {
    local agents_dir=$1
    local extension=$2
    local deprecated_subagents=("codex-review" "thermo-nuclear-code-quality-review")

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
    if is_omarchy; then
        info "Omarchy owns ~/.bashrc and ~/.bash_profile; leaving them"
    else
        create_symlink "$DOTFILES_DIR/shell/.bashrc" "$HOME/.bashrc"
        create_symlink "$DOTFILES_DIR/shell/.bash_profile" "$HOME/.bash_profile"
    fi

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

    if ! git config --get user.email >/dev/null; then
        warn "Set your git name and email in ~/.gitconfig.local (see git/.gitconfig.local.example)"
    fi
}

install_config() {
    info "Installing tool configurations..."
    create_symlink "$DOTFILES_DIR/config/.ripgreprc" "$HOME/.ripgreprc"
    create_symlink "$DOTFILES_DIR/config/gh" "$HOME/.config/gh"
    create_symlink "$DOTFILES_DIR/config/dcg/config.toml" "$HOME/.config/dcg/config.toml"
    create_symlink "$DOTFILES_DIR/config/fleet/hosts" "$HOME/.config/fleet/hosts"
    create_symlink "$DOTFILES_DIR/config/shopify-ai-toolkit/opt-out" "$HOME/.config/shopify-ai-toolkit/opt-out"
    if [[ "$(uname -s)" == Darwin ]]; then
        create_symlink "$DOTFILES_DIR/config/ghostty/config" "$HOME/Library/Application Support/com.mitchellh.ghostty/config"
    elif ! is_omarchy; then
        create_symlink "$DOTFILES_DIR/config/ghostty/config" "$HOME/.config/ghostty/config"
    fi
}

install_sync() {
    info "Scheduling repos-sync every 30 minutes..."
    local log="$HOME/.local/state/repos-sync.log"
    if [[ "$(uname -s)" == Darwin ]]; then
        install_sync_launchd "$log"
    else
        install_sync_systemd "$log"
    fi
}

install_sync_launchd() {
    local log=$1
    local label="com.dots.repos-sync"
    local plist="$HOME/Library/LaunchAgents/$label.plist"
    local domain="gui/$UID"

    if [[ "$DRY_RUN" == true ]]; then
        info "[DRY RUN] Would write $plist (every 30 minutes) and load it"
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
    <array>
        <dict>
            <key>Minute</key>
            <integer>0</integer>
        </dict>
        <dict>
            <key>Minute</key>
            <integer>30</integer>
        </dict>
    </array>
    <key>StandardOutPath</key>
    <string>$log</string>
    <key>StandardErrorPath</key>
    <string>$log</string>
</dict>
</plist>
EOF

    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        if cmp -s "$tmp" "$plist"; then
            rm -f "$tmp"
            return
        fi
        if [[ -n "${REPOS_SYNC_RUNNING:-}" ]]; then
            rm -f "$tmp"
            warn "$label changed but can't reload itself mid-sync; run install.sh --sync"
            return
        fi
        launchctl bootout "$domain/$label"
        for _ in {1..30}; do
            launchctl print "$domain/$label" >/dev/null 2>&1 || break
            sleep 1
        done
    fi

    mv -f "$tmp" "$plist"
    launchctl bootstrap "$domain" "$plist"
    info "Loaded $label (every 30 minutes, log: $log)"
}

install_sync_systemd() {
    local log=$1
    local dir="$HOME/.config/systemd/user"

    if ! command -v systemctl >/dev/null 2>&1; then
        warn "systemctl not found; skipping the repos-sync timer"
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        info "[DRY RUN] Would write $dir/repos-sync.{service,timer} (every 30 minutes) and enable it"
        return
    fi

    mkdir -p "$dir" "$(dirname "$log")"
    cat > "$dir/repos-sync.service" << EOF
[Unit]
Description=Fast-forward repos in ~/Sites

[Service]
Type=oneshot
ExecStart=$DOTFILES_DIR/bin/repos-sync
StandardOutput=append:$log
StandardError=append:$log
EOF
    cat > "$dir/repos-sync.timer" << EOF
[Unit]
Description=Run repos-sync every 30 minutes

[Timer]
OnCalendar=*:0/30

[Install]
WantedBy=timers.target
EOF

    if ! systemctl --user daemon-reload || ! systemctl --user enable --now repos-sync.timer; then
        warn "systemd user manager unreachable; enable repos-sync.timer from a login session"
        return
    fi
    info "Enabled repos-sync.timer (every 30 minutes, log: $log)"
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
    local CLAUDE_SKIP_SKILLS=("claude-review")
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

    install_shared_skills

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

install_antigravity() {
    info "Installing Antigravity configuration..."

    create_symlink "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.gemini/AGENTS.md"
    create_symlink "$DOTFILES_DIR/agents/antigravity/skills.json" "$HOME/.gemini/config/skills.json"

    # Antigravity reads ~/.agents/skills, so only the skills Codex skips go in its own folder.
    # skills.json hides gemini-review.
    install_shared_skills
    remove_deprecated_skill_symlinks "$HOME/.gemini/config/skills"
    for skill_dir in "$DOTFILES_DIR/agents/skills"/*/; do
        local skill_name
        skill_name="$(basename "$skill_dir")"
        if is_codex_skipped "$skill_name"; then
            create_symlink "${skill_dir%/}" "$HOME/.gemini/config/skills/$skill_name"
        else
            remove_skipped_skill_symlinks "$HOME/.gemini/config/skills" "$skill_name"
        fi
    done
}

has_pi_skill() {
    local path=$1
    [[ -r "$path/SKILL.md" && -f "$path/SKILL.md" ]] || [[ -r "$path" && -f "$path" ]]
}

resolve_symlink_target() {
    local path=$1
    local dir link
    while [[ -L "$path" ]]; do
        dir="$(cd -P "$(dirname "$path")" && pwd)"
        link="$(readlink "$path")"
        if [[ "$link" == /* ]]; then
            path="$link"
        else
            path="$dir/$link"
        fi
    done
    dir="$(cd -P "$(dirname "$path")" && pwd)"
    printf '%s/%s\n' "$dir" "$(basename "$path")"
}

file_mode() {
    local path=$1
    local mode
    if mode="$(stat -c '%a' "$path" 2>/dev/null)"; then
        printf '%s\n' "$mode"
    elif mode="$(stat -f '%Lp' "$path" 2>/dev/null)"; then
        printf '%s\n' "$mode"
    else
        printf '644\n'
    fi
}

install_pi() {
    info "Installing Pi configuration..."

    local skills_file="$DOTFILES_DIR/agents/pi/skills.json"
    local settings_file="$HOME/.pi/agent/settings.json"
    local target_settings="$settings_file"

    if ! command -v jq >/dev/null 2>&1; then
        warn "jq command not found; skipping Pi configuration"
        return 0
    fi

    if ! jq -e 'type == "array" and all(type == "string")' "$skills_file" >/dev/null 2>&1; then
        error "Invalid Pi skills config: $skills_file"
        return 1
    fi

    if [[ -L "$settings_file" ]]; then
        if [[ ! -e "$settings_file" ]]; then
            error "Pi settings symlink is broken: $settings_file"
            return 1
        fi
        target_settings="$(resolve_symlink_target "$settings_file")"
    fi

    local shared_skills_planned=false
    if [[ "$DRY_RUN" == true ]] && { [[ "$INSTALL_ALL" == true ]] || [[ "$INSTALL_CODEX" == true ]] || [[ "$INSTALL_ANTIGRAVITY" == true ]]; }; then
        shared_skills_planned=true
    fi

    local -a pi_skills=("!~/.agents/skills/**" "!~/.pi/agent/skills/**")
    local entry resolved
    while IFS= read -r entry; do
        [[ -n "$entry" ]] || continue
        if [[ "$entry" != !* ]] && [[ "$entry" == *[\*\?\[]* ]]; then
            error "Invalid glob pattern in $skills_file (Pi exact includes do not expand globs): $entry"
            return 1
        fi
        case "$entry" in
            /*|~*|+*|-*|!*)
                resolved="$entry"
                ;;
            *)
                if has_pi_skill "$HOME/.pi/agent/skills/$entry"; then
                    resolved="+~/.pi/agent/skills/$entry"
                elif has_pi_skill "$HOME/.agents/skills/$entry" || { [[ "$shared_skills_planned" == true ]] && ! is_codex_skipped "$entry" && has_pi_skill "$DOTFILES_DIR/agents/skills/$entry"; }; then
                    resolved="+~/.agents/skills/$entry"
                elif has_pi_skill "$DOTFILES_DIR/agents/skills/$entry"; then
                    resolved='~'"/.pi/agent/dots-skills/$entry"
                else
                    warn "Pi skill not found locally: $entry"
                    resolved="+~/.agents/skills/$entry"
                fi
                ;;
        esac
        pi_skills+=("$resolved")
    done < <(jq -r '.[]' "$skills_file")

    local managed_json
    managed_json="$(printf '%s\n' "${pi_skills[@]}" | jq -R . | jq -s .)"

    local merge_filter
    IFS= read -r -d '' merge_filter <<'EOF' || true
        (if length == 0 then {}
         elif length == 1 and (.[0] | type == "object") then .[0]
         else error("expected a single JSON object")
         end)
        | .skills = (
            (
                $managed + (
                    (.skills // [])
                    | if type == "array" then . else error("expected skills to be an array") end
                    | map(select(
                        type != "string" or (
                            . != "!~/.agents/skills/**"
                            and . != "!~/.pi/agent/skills/**"
                            and . != "!skills/**"
                            and (startswith("+~/.agents/skills/") | not)
                            and (startswith("+~/.pi/agent/skills/") | not)
                            and (startswith("+skills/") | not)
                            and (startswith("~/.pi/agent/dots-skills/") | not)
                            and (startswith($dots_skills_prefix) | not)
                        )
                    ))
                )
            )
            | reduce .[] as $item ([]; if index($item) then . else . + [$item] end)
        )
EOF

    local rendered
    if [[ -f "$target_settings" ]]; then
        if ! rendered="$(jq -s --argjson managed "$managed_json" --arg dots_skills_prefix "$DOTFILES_DIR/agents/skills/" "$merge_filter" "$target_settings" 2>/dev/null)"; then
            error "Failed to update $target_settings (expected a single JSON object)"
            return 1
        fi
    else
        rendered="$(jq -n --argjson managed "$managed_json" '{skills: $managed}')"
    fi

    if [[ "$DRY_RUN" == true ]]; then
        create_symlink "$DOTFILES_DIR/agents/pi/APPEND_SYSTEM.md" "$HOME/.pi/agent/APPEND_SYSTEM.md"
        create_symlink "$DOTFILES_DIR/agents/skills" "$HOME/.pi/agent/dots-skills"
        info "[DRY RUN] Would set skills in $target_settings to: $(jq -c '.skills' <<< "$rendered")"
        return 0
    fi

    mkdir -p "$(dirname "$target_settings")"
    local tmp
    tmp="$(mktemp "$(dirname "$target_settings")/.settings.json.XXXXXX")"
    printf '%s\n' "$rendered" > "$tmp"
    if [[ -f "$target_settings" ]]; then
        chmod "$(file_mode "$target_settings")" "$tmp"
    else
        chmod 644 "$tmp"
    fi

    create_symlink "$DOTFILES_DIR/agents/pi/APPEND_SYSTEM.md" "$HOME/.pi/agent/APPEND_SYSTEM.md"
    create_symlink "$DOTFILES_DIR/agents/skills" "$HOME/.pi/agent/dots-skills"
    replace_generated "$tmp" "$target_settings"
    info "Updated Pi skills in $target_settings"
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
        --antigravity)
            INSTALL_ANTIGRAVITY=true
            shift
            ;;
        --pi)
            INSTALL_PI=true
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
    install_antigravity
    if command -v pi >/dev/null 2>&1 || [[ -d "$HOME/.pi" ]]; then
        install_pi
    else
        info "Pi not detected; skipping Pi configuration (use --pi to install anyway)"
    fi
else
    [[ "$INSTALL_SHELL" == true ]] && install_shell
    [[ "$INSTALL_GIT" == true ]] && install_git
    [[ "$INSTALL_CONFIG" == true ]] && install_config
    [[ "$INSTALL_SSH" == true ]] && install_ssh
    [[ "$INSTALL_SYNC" == true ]] && install_sync
    [[ "$INSTALL_CLAUDE" == true ]] && install_claude
    [[ "$INSTALL_CODEX" == true ]] && install_codex
    [[ "$INSTALL_ANTIGRAVITY" == true ]] && install_antigravity
    [[ "$INSTALL_PI" == true ]] && install_pi
fi

if [[ "$INSTALL_ALL" == true ]] || [[ "$INSTALL_CLAUDE" == true ]] || [[ "$INSTALL_CODEX" == true ]] || [[ "$INSTALL_ANTIGRAVITY" == true ]] || [[ "$INSTALL_PI" == true ]]; then
    install_skill_dependencies
fi

if [[ "$DRY_RUN" == false ]]; then
    info "Installation complete!"
    if [[ "$BACKUP" == true ]] && [[ -d "$BACKUP_DIR" ]]; then
        info "Backups saved to: $BACKUP_DIR"
    fi
else
    info "Dry run complete - no changes were made"
fi
