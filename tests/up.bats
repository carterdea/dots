#!/usr/bin/env bats

setup() {
    DIR="$( cd "$( dirname "$BATS_TEST_FILENAME" )" && pwd )"
    DOTS="$(dirname "$DIR")"
    UP="$DOTS/bin/up"
    LOG="$BATS_TEST_TMPDIR/calls"
    SHIMS="$BATS_TEST_TMPDIR/bin"
    export REPOS_SYNC_ROOT="$BATS_TEST_TMPDIR/Sites"
    export REPOS_SYNC_DOTS_DIR="$BATS_TEST_TMPDIR/no-dots"
    mkdir -p "$SHIMS" "$REPOS_SYNC_ROOT"
    for tool in brew tailscale omarchy-update uv bun gh claude; do
        printf '#!/bin/sh\necho "%s $*" >> "%s"\n' "$tool" "$LOG" > "$SHIMS/$tool"
        chmod +x "$SHIMS/$tool"
    done
}

os() {
    printf '#!/bin/sh\necho %s\n' "$1" > "$SHIMS/uname"
    chmod +x "$SHIMS/uname"
}

@test "on macOS installs the Brewfile, upgrades brew, then global tools" {
    os Darwin
    run env PATH="$SHIMS:/usr/bin:/bin" "$UP"
    [ "$status" -eq 0 ]
    grep -qx "brew bundle --file $DOTS/Brewfile" "$LOG"
    grep -qx "brew upgrade" "$LOG"
    grep -qx "bun update -g" "$LOG"
    ! grep -q omarchy-update "$LOG"
}

@test "on Omarchy runs omarchy-update unattended and keeps going after a failure" {
    os Linux
    printf '#!/bin/sh\nexit 1\n' > "$SHIMS/omarchy-update"
    run env PATH="$SHIMS:/usr/bin:/bin" "$UP"
    [ "$status" -eq 1 ]
    [[ "$output" == *"failed: omarchy-update -y"* ]]
    grep -qx "uv tool upgrade --all" "$LOG"
    ! grep -q "^brew" "$LOG"
}
