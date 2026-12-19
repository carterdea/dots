#!/usr/bin/env bats

setup() {
    DIR="$( cd "$( dirname "$BATS_TEST_FILENAME" )" && pwd )"
    FLEET="$(dirname "$DIR")/bin/fleet"
    export FLEET_HOSTS_FILE="$BATS_TEST_TMPDIR/hosts"
    mkdir "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/ssh" <<'SH'
#!/bin/sh
for arg; do host=$prev; prev=$arg; done
[ "$host" = down ] && { echo "connect failed"; exit 255; }
HOST=$host sh -c "$arg"
SH
    chmod +x "$BATS_TEST_TMPDIR/bin/ssh"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    export SHELL=/bin/sh
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir "$HOME"
}

@test "runs the command for the local host without ssh" {
    local_host="$(uname -n | cut -d. -f1 | tr '[:upper:]' '[:lower:]')"
    printf '%s@%s\n' "$(id -un)" "$local_host" > "$FLEET_HOSTS_FILE"
    printf '#!/bin/sh\nexit 99\n' > "$BATS_TEST_TMPDIR/bin/ssh"
    run "$FLEET" 'echo local'
    [ "$status" -eq 0 ]
    [ "$output" = "== $(id -un)@$local_host"$'\n'"local" ]
}

@test "uses ssh for this machine under another user" {
    local_host="$(uname -n | cut -d. -f1 | tr '[:upper:]' '[:lower:]')"
    printf 'someone-else@%s\n' "$local_host" > "$FLEET_HOSTS_FILE"
    run "$FLEET" 'echo "via $HOST"'
    [ "$status" -eq 0 ]
    [ "$output" = "== someone-else@$local_host"$'\n'"via someone-else@$local_host" ]
}

@test "runs the command on every host in file order" {
    printf 'mini\n# comment\n\nlinux\n' > "$FLEET_HOSTS_FILE"
    run "$FLEET" 'echo "hi from $HOST"'
    [ "$status" -eq 0 ]
    [ "$output" = $'== mini\nhi from mini\n== linux\nhi from linux' ]
}

@test "reports an unreachable host and exits non-zero" {
    printf 'mini\ndown\n' > "$FLEET_HOSTS_FILE"
    run "$FLEET" true
    [ "$status" -eq 1 ]
    [[ "$output" == *"== down (exit 255)"$'\n'"connect failed"* ]]
}
