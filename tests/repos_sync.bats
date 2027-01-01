#!/usr/bin/env bats

setup() {
    DIR="$( cd "$( dirname "$BATS_TEST_FILENAME" )" && pwd )"
    REPOS_SYNC="$(dirname "$DIR")/bin/repos-sync"
    unset GIT_DIR GIT_COMMON_DIR GIT_WORK_TREE GIT_INDEX_FILE
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
    export REPOS_SYNC_ROOT="$BATS_TEST_TMPDIR/Sites"
    export REPOS_SYNC_DOTS_DIR="$BATS_TEST_TMPDIR/no-dots"
    ORIGIN="$BATS_TEST_TMPDIR/origin.git"
    SEED="$BATS_TEST_TMPDIR/seed"

    git init -q --bare -b main "$ORIGIN"
    git clone -q "$ORIGIN" "$SEED"
    commit "$SEED" base
    git -C "$SEED" push -q origin main
    mkdir -p "$REPOS_SYNC_ROOT"
    git clone -q "$ORIGIN" "$REPOS_SYNC_ROOT/app"
    APP="$REPOS_SYNC_ROOT/app"
}

commit() {
    echo "$2" > "$1/$2"
    git -C "$1" add "$2"
    git -C "$1" commit -qm "$2"
}

push_upstream_commit() {
    commit "$SEED" upstream
    git -C "$SEED" push -q origin main
}

@test "over ssh on macOS, runs the launchd job in the login session and prints its new log lines" {
    export HOME="$BATS_TEST_TMPDIR/home" SSH_CONNECTION="10.0.0.1 22 10.0.0.2 22"
    bin="$HOME/.local/bin"
    mkdir -p "$bin" "$HOME/.local/state"
    echo "app: last night" > "$HOME/.local/state/repos-sync.log"
    printf '#!/bin/sh\necho Darwin\n' > "$bin/uname"
    cat > "$bin/launchctl" << 'EOF'
#!/bin/sh
case "$1" in
    kickstart) echo "$2" > "$HOME/kicked"; echo "app: updated main" >> "$HOME/.local/state/repos-sync.log" ;;
    list) [ $# -eq 2 ] || printf -- '-\t3\tcom.dots.repos-sync\n' ;;
esac
EOF
    chmod +x "$bin/uname" "$bin/launchctl"
    run "$REPOS_SYNC"
    [ "$status" -eq 3 ]
    [ "$output" = "app: updated main" ]
    [ "$(cat "$HOME/kicked")" = "gui/$(id -u)/com.dots.repos-sync" ]
}

@test "waits for a running sync and trims an oversized log" {
    export HOME="$BATS_TEST_TMPDIR/home" REPOS_SYNC_ROOT="$BATS_TEST_TMPDIR/empty"
    state="$HOME/.local/state"
    mkdir -p "$state" "$REPOS_SYNC_ROOT"
    head -c 1000001 /dev/zero > "$state/repos-sync.log"
    if command -v lockf >/dev/null 2>&1; then lock=(lockf -k); else lock=(flock); fi
    "${lock[@]}" "$state/repos-sync.lock" sh -c 'touch "$1/held"; sleep 1; touch "$1/released"' _ "$state" &
    until [ -e "$state/held" ]; do sleep 0.05; done
    run "$REPOS_SYNC"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ -e "$state/released" ]
    [ ! -s "$state/repos-sync.log" ]
}

@test "succeeds when the root has no repos" {
    export REPOS_SYNC_ROOT="$BATS_TEST_TMPDIR/empty"
    mkdir "$REPOS_SYNC_ROOT"
    run "$REPOS_SYNC"
    [ "$status" -eq 0 ]
}

@test "fast-forwards a clean checkout of main" {
    push_upstream_commit
    run "$REPOS_SYNC"
    [ "$status" -eq 0 ]
    [ "$output" = "app: updated main" ]
    [ -f "$APP/upstream" ]
}

@test "updates main without touching a feature branch checkout" {
    git -C "$APP" switch -qc feature
    echo wip > "$APP/base"
    push_upstream_commit
    run "$REPOS_SYNC"
    [ "$output" = "app: updated main" ]
    [ "$(git -C "$APP" rev-parse main)" = "$(git -C "$SEED" rev-parse HEAD)" ]
    [ "$(git -C "$APP" branch --show-current)" = feature ]
    [ "$(cat "$APP/base")" = wip ]
}

@test "skips main with uncommitted changes" {
    echo wip > "$APP/base"
    push_upstream_commit
    run "$REPOS_SYNC"
    [ "$output" = "app: skipped: uncommitted changes on main" ]
    [ ! -f "$APP/upstream" ]
    [ "$(cat "$APP/base")" = wip ]
}

@test "skips main with local commits" {
    commit "$APP" local
    push_upstream_commit
    run "$REPOS_SYNC"
    [ "$output" = "app: skipped: local main has commits not on origin" ]
    [ -f "$APP/local" ]
}

@test "skips main checked out in another worktree" {
    git -C "$APP" switch -qc feature
    git -C "$APP" worktree add -q "$BATS_TEST_TMPDIR/main-wt" main
    push_upstream_commit
    run "$REPOS_SYNC"
    [ "$output" = "app: skipped: main is checked out in another worktree" ]
}

@test "stays quiet when up to date and fails when a fetch fails" {
    run "$REPOS_SYNC"
    [ "$status" -eq 0 ]
    [ -z "$output" ]

    git -C "$APP" remote set-url origin "$BATS_TEST_TMPDIR/missing.git"
    run "$REPOS_SYNC"
    [ "$status" -ne 0 ]
    [ "$output" = "app: fetch failed" ]
}

@test "runs the dots install script when dots moved" {
    printf '#!/bin/sh\necho "$@" > "%s"\n' "$BATS_TEST_TMPDIR/installed" > "$SEED/install.sh"
    chmod +x "$SEED/install.sh"
    git -C "$SEED" add install.sh
    git -C "$SEED" commit -qm install
    git -C "$SEED" push -q origin main
    run env REPOS_SYNC_DOTS_DIR="$APP" "$REPOS_SYNC"
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/installed")" = "--all" ]
}

@test "skips main when a fast-forward would overwrite an ignored file" {
    echo local.conf > "$APP/.gitignore"
    echo mine > "$APP/local.conf"
    echo upstream > "$SEED/local.conf"
    git -C "$SEED" add local.conf
    git -C "$SEED" commit -qm conf
    git -C "$SEED" push -q origin main
    run "$REPOS_SYNC"
    [ "$output" = "app: skipped: fast-forward of main would overwrite local files" ]
    [ "$(cat "$APP/local.conf")" = mine ]
}
