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

@test "re-running install does not back up unchanged generated agents" {
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/bun"
    chmod +x "$BATS_TEST_TMPDIR/bin/bun"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" "$INSTALL_SCRIPT" --codex
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" "$INSTALL_SCRIPT" --codex
    ! compgen -G "$HOME/.dotfiles-backup-*"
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

@test "codex and antigravity load each dots skill once" {
    export HOME="$BATS_TEST_TMPDIR/home"
    shims="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$HOME/.codex/skills/emil-color" "$HOME/.gemini/config/skills" "$shims"
    printf '#!/bin/sh\n' > "$shims/bun"
    chmod +x "$shims/bun"
    echo stale > "$HOME/.codex/skills/emil-color/SKILL.md"
    ln -s "$DOTFILES_DIR/agents/skills/dogfood" "$HOME/.codex/skills/dogfood"
    ln -s "$DOTFILES_DIR/agents/skills/emil-color" "$HOME/.gemini/config/skills/emil-color"
    ln -s /elsewhere/omarchy "$HOME/.codex/skills/omarchy"

    PATH="$shims:$PATH" "$INSTALL_SCRIPT" --codex --antigravity

    [ -L "$HOME/.agents/skills/emil-color" ]
    [ ! -e "$HOME/.agents/skills/skill-creator" ]
    [ ! -e "$HOME/.agents/skills/codex-review" ]
    [ ! -e "$HOME/.codex/skills/emil-color" ]
    [ ! -L "$HOME/.codex/skills/dogfood" ]
    [ -L "$HOME/.codex/skills/omarchy" ]
    grep -qx stale "$HOME"/.dotfiles-backup-*/emil-color/SKILL.md
    [ ! -L "$HOME/.gemini/config/skills/emil-color" ]
    [ -L "$HOME/.gemini/config/skills/codex-review" ]
    [ -L "$HOME/.gemini/config/skills/skill-creator" ]
    [ ! -e "$HOME/.gemini/config/skills/gemini-review" ]
}
