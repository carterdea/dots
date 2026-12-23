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

@test "install.sh --sync enables a nightly systemd user timer on Linux" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME" "$shims"
    printf '#!/bin/sh\necho Linux\n' > "$shims/uname"
    printf '#!/bin/sh\necho "$*" >> "%s"\n' "$BATS_TEST_TMPDIR/systemctl.log" > "$shims/systemctl"
    chmod +x "$shims/uname" "$shims/systemctl"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --sync

    units="$HOME/.config/systemd/user"
    grep -qx "ExecStart=$DOTFILES_DIR/bin/repos-sync" "$units/repos-sync.service"
    grep -qx 'OnCalendar=\*-\*-\* 03:00:00' "$units/repos-sync.timer"
    grep -qx -- '--user enable --now repos-sync.timer' "$BATS_TEST_TMPDIR/systemctl.log"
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
    grep -qx stale "$HOME"/.dotfiles-backup-*/emil-color/SKILL.md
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

@test "install.sh --pi merges opt-in skills into existing settings, preserves other keys, and is idempotent" {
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
  "theme": "omarchy-system"
}
EOF
    printf '{"providers":{"ollama":{}}}\n' > "$HOME/.pi/agent/models.json"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup

    [ -L "$HOME/.pi/agent/APPEND_SYSTEM.md" ]
    [ "$(readlink "$HOME/.pi/agent/APPEND_SYSTEM.md")" = "$DOTFILES_DIR/agents/pi/APPEND_SYSTEM.md" ]
    [ "$(jq -r '.theme' "$HOME/.pi/agent/settings.json")" = "omarchy-system" ]
    [ "$(jq -r '.collapseChangelog' "$HOME/.pi/agent/settings.json")" = "true" ]
    [ "$(jq -r '.quietStartup' "$HOME/.pi/agent/settings.json")" = "true" ]
    [ "$(jq -c '.skills' "$HOME/.pi/agent/settings.json")" = '["!~/.agents/skills/**","!skills/**","+~/.agents/skills/security-audit"]' ]
    [ "$(cat "$HOME/.pi/agent/models.json")" = '{"providers":{"ollama":{}}}' ]

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi
    ! compgen -G "$HOME/.dotfiles-backup-*"
}

@test "install.sh --pi creates settings.json when absent and resolves pi-local skills via +skills/" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.pi/agent/skills/security-audit" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --pi --no-backup

    [ -f "$HOME/.pi/agent/settings.json" ]
    [ "$(jq -c '.skills' "$HOME/.pi/agent/settings.json")" = '["!~/.agents/skills/**","!skills/**","+skills/security-audit"]' ]
}
