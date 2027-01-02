#!/usr/bin/env bats

# Tests for install.sh

setup() {
    # Get the directory containing this test file
    DIR="$( cd "$( dirname "$BATS_TEST_FILENAME" )" && pwd )"
    DOTFILES_DIR="$(dirname "$DIR")"
    INSTALL_SCRIPT="$DOTFILES_DIR/install.sh"
}

@test "install.sh exists and is executable" {
    [ -f "$INSTALL_SCRIPT" ]
    [ -x "$INSTALL_SCRIPT" ]
}

@test "install.sh --help exits successfully" {
    run "$INSTALL_SCRIPT" --help
    [ "$status" -eq 0 ]
}

@test "install.sh --dry-run exits successfully" {
    run "$INSTALL_SCRIPT" --dry-run --all
    [ "$status" -eq 0 ]
}

@test "install.sh --dry-run --shell shows shell files" {
    run "$INSTALL_SCRIPT" --dry-run --shell
    [ "$status" -eq 0 ]
    [[ "$output" == *".zshrc"* ]]
}

@test "install.sh --dry-run --claude shows claude config" {
    run "$INSTALL_SCRIPT" --dry-run --claude
    [ "$status" -eq 0 ]
    [[ "$output" == *".claude"* ]]
}

@test "install.sh --dry-run --codex shows codex config" {
    run "$INSTALL_SCRIPT" --dry-run --codex
    [ "$status" -eq 0 ]
    [[ "$output" == *".codex"* ]]
}

@test "install.sh --dry-run --pi shows pi settings without changing them" {
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME/.pi/agent"
    printf '{"theme":"omarchy-system"}\n' > "$HOME/.pi/agent/settings.json"

    run "$INSTALL_SCRIPT" --dry-run --pi
    [ "$status" -eq 0 ]
    [[ "$output" == *".pi/agent/APPEND_SYSTEM.md"* ]]
    [[ "$output" == *".pi/agent/settings.json"* ]]
    [ ! -e "$HOME/.pi/agent/APPEND_SYSTEM.md" ]
    [ "$(cat "$HOME/.pi/agent/settings.json")" = '{"theme":"omarchy-system"}' ]
}

@test "re-running install does not back up unchanged generated agents" {
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/bun"
    chmod +x "$BATS_TEST_TMPDIR/bin/bun"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" "$INSTALL_SCRIPT" --codex
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" "$INSTALL_SCRIPT" --codex
    ! compgen -G "$HOME/.dotfiles-backup-*"
}

@test "install keeps the git identity a machine already has" {
    export HOME="$BATS_TEST_TMPDIR/home"
    unset XDG_CONFIG_HOME GIT_CONFIG_GLOBAL GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
    mkdir -p "$HOME/.config/git"
    printf '[user]\n\tname = Real Name\n\temail = real@example.org\n' > "$HOME/.config/git/config"

    "$INSTALL_SCRIPT" --git

    [ "$(git config user.email)" = real@example.org ]
    [ "$(git config user.name)" = "Real Name" ]
}

@test "install.sh --sync enables a half-hourly systemd user timer on Linux" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME" "$shims"
    printf '#!/bin/sh\necho Linux\n' > "$shims/uname"
    printf '#!/bin/sh\necho "$*" >> "%s"\n' "$BATS_TEST_TMPDIR/systemctl.log" > "$shims/systemctl"
    chmod +x "$shims/uname" "$shims/systemctl"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --sync

    units="$HOME/.config/systemd/user"
    grep -qx "ExecStart=$DOTFILES_DIR/bin/repos-sync" "$units/repos-sync.service"
    grep -qx 'OnCalendar=\*:0/30' "$units/repos-sync.timer"
    grep -qx -- '--user enable --now repos-sync.timer' "$BATS_TEST_TMPDIR/systemctl.log"
}

@test "install.sh --sync reloads the launchd job only when its plist changed outside a sync" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    calls="$BATS_TEST_TMPDIR/launchctl.log"
    agents="$HOME/Library/LaunchAgents"
    plist="$agents/com.dots.repos-sync.plist"
    mkdir -p "$agents" "$shims"
    printf '#!/bin/sh\necho Darwin\n' > "$shims/uname"
    printf '#!/bin/sh\ncase "$1" in\n print) [ -e "%s/loaded" ]; exit ;;\n bootout) rm "%s/loaded" ;;\n bootstrap) touch "%s/loaded" ;;\nesac\necho "$1" >> "%s"\n' "$HOME" "$HOME" "$HOME" "$calls" > "$shims/launchctl"
    chmod +x "$shims/uname" "$shims/launchctl"
    export PATH="$shims:$PATH"
    echo old > "$plist"
    touch "$HOME/loaded"

    REPOS_SYNC_RUNNING=1 "$INSTALL_SCRIPT" --sync
    [ "$(cat "$plist")" = old ]
    [ ! -e "$calls" ]

    "$INSTALL_SCRIPT" --sync
    [ "$(grep -c '<key>Minute</key>' "$plist")" -eq 2 ]
    [ "$(paste -sd' ' "$calls")" = "bootout bootstrap" ]

    "$INSTALL_SCRIPT" --sync
    [ "$(paste -sd' ' "$calls")" = "bootout bootstrap" ]
    [ "$(ls "$agents")" = com.dots.repos-sync.plist ]
}

@test "on Omarchy, install leaves the bash and ghostty configs Omarchy owns" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.local/share/omarchy" "$HOME/.config/ghostty" "$shims"
    printf '#!/bin/sh\necho Linux\n' > "$shims/uname"
    chmod +x "$shims/uname"
    echo omarchy > "$HOME/.bashrc"
    echo omarchy > "$HOME/.config/ghostty/config"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --shell --config --no-backup

    [ "$(cat "$HOME/.bashrc")" = omarchy ]
    [ "$(cat "$HOME/.config/ghostty/config")" = omarchy ]
    [ -L "$HOME/.zshrc" ]
    [ -L "$HOME/.local/bin/up" ]
    [ -L "$HOME/.config/fleet/hosts" ]
    [ -f "$HOME/.config/shopify-ai-toolkit/opt-out" ]
}

skill_names() {
    local dir path
    for dir in "$@"; do
        for path in "$dir"/*; do
            if [ -e "$path" ] || [ -L "$path" ]; then
                basename "$path"
            fi
        done
    done
}

@test "codex and antigravity see each skill at most once, and every dots skill reaches one of them" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.codex/skills/emil-color" "$HOME/.codex/skills/.system/skill-creator" "$HOME/.gemini/config/skills" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"
    echo stale > "$HOME/.codex/skills/emil-color/SKILL.md"
    ln -s "$DOTFILES_DIR/agents/skills/dogfood" "$HOME/.codex/skills/dogfood"
    ln -s "$DOTFILES_DIR/agents/skills/emil-color" "$HOME/.gemini/config/skills/emil-color"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --codex --antigravity

    [ -L "$HOME/.gemini/config/skills.json" ]
    grep -q '"path": *"~/.agents/skills"' "$HOME/.gemini/config/skills.json"
    excluded="$(sed -n 's/.*"exclude": *\[\(.*\)\].*/\1/p' "$HOME/.gemini/config/skills.json" | tr -d '" ' | tr ',' '\n')"
    codex="$(skill_names "$HOME/.codex/skills" "$HOME/.codex/skills/.system" "$HOME/.agents/skills")"
    antigravity="$(skill_names "$HOME/.gemini/config/skills"; skill_names "$HOME/.agents/skills" | grep -vxF "$excluded")"

    [ -z "$(sort <<< "$codex" | uniq -d)" ]
    [ -z "$(sort <<< "$antigravity" | uniq -d)" ]
    for skill in "$DOTFILES_DIR"/agents/skills/*/; do
        grep -qxF "$(basename "$skill")" <<< "$codex"$'\n'"$antigravity"
    done
    grep -qx stale "$HOME"/.dotfiles-backup-*/.codex/skills/emil-color/SKILL.md
}

@test "rerunning claude install leaves exactly the current dots skills plus links from other sources" {
    export HOME="$BATS_TEST_TMPDIR/home"
    skills="$HOME/.claude/skills"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$skills" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"
    ln -s "$DOTFILES_DIR/agents/skills/retired-skill" "$skills/retired-skill"
    ln -s /usr/share/omarchy/default/agents/skills/omarchy "$skills/omarchy"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --claude

    expected="$(skill_names "$DOTFILES_DIR/agents/skills" | grep -vx claude-review; echo omarchy)"
    [ "$(skill_names "$skills" | sort)" = "$(sort <<< "$expected")" ]
}

@test "install.sh --pi merges opt-in skills, preserves other keys, custom skills, mode, and is idempotent" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.pi/agent" "$HOME/.agents/skills" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"
    ln -s "$DOTFILES_DIR/agents/skills/security-audit" "$HOME/.agents/skills/security-audit"
    cat > "$HOME/.pi/agent/settings.json" <<'EOF'
{
  "collapseChangelog": true,
  "quietStartup": true,
  "theme": "omarchy-system",
  "skills": [
    "!skills/**",
    "+~/.agents/skills/old-skill",
    "~/my-custom-skills"
  ]
}
EOF
    chmod 644 "$HOME/.pi/agent/settings.json"
    printf '{"providers":{"ollama":{}}}\n' > "$HOME/.pi/agent/models.json"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup

    [ -L "$HOME/.pi/agent/APPEND_SYSTEM.md" ]
    [ "$(readlink "$HOME/.pi/agent/APPEND_SYSTEM.md")" = "$DOTFILES_DIR/agents/pi/APPEND_SYSTEM.md" ]
    [ -L "$HOME/.pi/agent/dots-skills" ]
    [ "$(readlink "$HOME/.pi/agent/dots-skills")" = "$DOTFILES_DIR/agents/skills" ]
    [ "$(jq -r '.theme' "$HOME/.pi/agent/settings.json")" = "omarchy-system" ]
    [ "$(jq -r '.collapseChangelog' "$HOME/.pi/agent/settings.json")" = "true" ]
    [ "$(jq -r '.quietStartup' "$HOME/.pi/agent/settings.json")" = "true" ]
    [ "$(jq -c '.skills' "$HOME/.pi/agent/settings.json")" = '["!~/.agents/skills/**","!~/.pi/agent/skills/**","+~/.agents/skills/security-audit","~/my-custom-skills"]' ]
    [ "$(cat "$HOME/.pi/agent/models.json")" = '{"providers":{"ollama":{}}}' ]
    mode="$(stat -c '%a' "$HOME/.pi/agent/settings.json" 2>/dev/null || stat -f '%Lp' "$HOME/.pi/agent/settings.json")"
    [ "$mode" = "644" ]

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi
    ! compgen -G "$HOME/.dotfiles-backup-*"
}

@test "install.sh --pi resolves valid pi-local skills, ignores empty dirs, and falls back to dots-skills" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.pi/agent/skills/security-audit" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup
    [ "$(jq -c '.skills' "$HOME/.pi/agent/settings.json")" = '["!~/.agents/skills/**","!~/.pi/agent/skills/**","~/.pi/agent/dots-skills/security-audit"]' ]

    printf -- '---\nname: security-audit\ndescription: local\n---\n' > "$HOME/.pi/agent/skills/security-audit/SKILL.md"
    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup
    [ "$(jq -c '.skills' "$HOME/.pi/agent/settings.json")" = '["!~/.agents/skills/**","!~/.pi/agent/skills/**","+~/.pi/agent/skills/security-audit"]' ]
}

@test "install.sh --pi rejects invalid or multi-doc settings.json without modifying APPEND_SYSTEM.md, and initializes empty files" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.pi/agent" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"
    printf 'existing prompt\n' > "$HOME/.pi/agent/APPEND_SYSTEM.md"

    printf '{broken\n' > "$HOME/.pi/agent/settings.json"
    run env PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup
    [ "$status" -ne 0 ]
    [ "$(cat "$HOME/.pi/agent/APPEND_SYSTEM.md")" = "existing prompt" ]
    [ "$(cat "$HOME/.pi/agent/settings.json")" = "{broken" ]
    ! compgen -G "$HOME/.pi/agent/.settings.json.*"

    printf '{}{}\n' > "$HOME/.pi/agent/settings.json"
    run env PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup
    [ "$status" -ne 0 ]
    [ "$(cat "$HOME/.pi/agent/APPEND_SYSTEM.md")" = "existing prompt" ]

    : > "$HOME/.pi/agent/settings.json"
    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup
    [ -L "$HOME/.pi/agent/APPEND_SYSTEM.md" ]
    [ "$(jq -c '.skills' "$HOME/.pi/agent/settings.json")" = '["!~/.agents/skills/**","!~/.pi/agent/skills/**","~/.pi/agent/dots-skills/security-audit"]' ]
}

@test "install.sh --pi preserves symlinked settings.json and rejects broken symlinks" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    managed="$BATS_TEST_TMPDIR/managed-pi-settings.json"
    mkdir -p "$HOME/.pi/agent" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"

    ln -s "$BATS_TEST_TMPDIR/missing.json" "$HOME/.pi/agent/settings.json"
    run env PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup
    [ "$status" -ne 0 ]
    [ ! -e "$HOME/.pi/agent/APPEND_SYSTEM.md" ]

    printf '{"theme":"dark"}\n' > "$managed"
    ln -sf "$managed" "$HOME/.pi/agent/settings.json"
    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup
    [ -L "$HOME/.pi/agent/settings.json" ]
    [ "$(readlink "$HOME/.pi/agent/settings.json")" = "$managed" ]
    [ "$(jq -r '.theme' "$managed")" = "dark" ]
    [ "$(jq -c '.skills' "$managed")" = '["!~/.agents/skills/**","!~/.pi/agent/skills/**","~/.pi/agent/dots-skills/security-audit"]' ]
}

@test "install.sh --claude --pi keeps separate backups for claude and pi settings.json" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.claude" "$HOME/.pi/agent" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"
    printf '{"claudeOnly":true}\n' > "$HOME/.claude/settings.json"
    printf '{"piOnly":true}\n' > "$HOME/.pi/agent/settings.json"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --claude --pi

    grep -q '"claudeOnly":true' "$HOME"/.dotfiles-backup-*/.claude/settings.json
    grep -q '"piOnly":true' "$HOME"/.dotfiles-backup-*/.pi/agent/settings.json
}

@test "install.sh --codex --pi --dry-run predicts the same skills as a real install" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"

    run env PATH="$shims:$PATH" "$INSTALL_SCRIPT" --codex --pi --dry-run
    [ "$status" -eq 0 ]
    predicted="$(sed -n 's/.*Would set skills in .* to: //p' <<< "$output")"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --codex --pi --no-backup
    actual="$(jq -c '.skills' "$HOME/.pi/agent/settings.json")"
    [ "$predicted" = "$actual" ]
}

@test "install.sh --all skips pi when neither pi binary nor ~/.pi exists" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME" "$shims"
    for tool in bash sh basename dirname mkdir rm ln cp mv cmp stat readlink jq sed grep sort uniq tr cat printf mktemp date uname git; do
        tool_path="$(command -v "$tool" || true)"
        if [ -n "$tool_path" ]; then
            ln -sf "$tool_path" "$shims/$tool"
        fi
    done
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"

    run env PATH="$shims" "$INSTALL_SCRIPT" --all --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Pi not detected; skipping Pi configuration"* ]]
    [[ "$output" != *".pi/agent/APPEND_SYSTEM.md"* ]]
}

@test "install.sh --pi leaves files untouched when jq is missing" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.pi/agent" "$shims"
    for tool in bash sh basename dirname mkdir rm ln cp mv cmp stat readlink sed grep sort uniq tr cat printf mktemp date uname git; do
        tool_path="$(command -v "$tool" || true)"
        if [ -n "$tool_path" ]; then
            ln -sf "$tool_path" "$shims/$tool"
        fi
    done
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"
    printf 'keep prompt\n' > "$HOME/.pi/agent/APPEND_SYSTEM.md"
    printf '{"theme":"omarchy-system"}\n' > "$HOME/.pi/agent/settings.json"

    run env PATH="$shims" "$INSTALL_SCRIPT" --pi --no-backup
    [ "$status" -eq 0 ]
    [[ "$output" == *"jq command not found"* ]]
    [ "$(cat "$HOME/.pi/agent/APPEND_SYSTEM.md")" = "keep prompt" ]
    [ "$(cat "$HOME/.pi/agent/settings.json")" = '{"theme":"omarchy-system"}' ]
}
