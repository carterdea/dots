typeset -U path
path=(
  /opt/homebrew/bin
  /opt/homebrew/sbin
  "$HOME/.bun/bin"
  $path
)
export PATH

[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

# Serialize heavy lefthook pre-push checks machine-wide.
# Only once the shim exists: these dotfiles are symlinked, so a pull can land
# this line before install.sh has created it, and lefthook fails every push
# when LEFTHOOK_BIN points at something missing.
if [ -x "$HOME/.local/bin/lefthook-ci-lock" ]; then
  export LEFTHOOK_BIN="$HOME/.local/bin/lefthook-ci-lock"
fi

# Agent sessions often end without `agent-browser close`, leaving the daemon
# and its Chrome running for days. Let idle daemons shut themselves down.
export AGENT_BROWSER_IDLE_TIMEOUT_MS="${AGENT_BROWSER_IDLE_TIMEOUT_MS:-600000}"

SYSTEM_CHROME=""
for _chrome_candidate in \
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  "/opt/google/chrome/chrome" \
  "/usr/bin/google-chrome-stable" \
  "/usr/bin/google-chrome"; do
  if [ -x "$_chrome_candidate" ]; then
    SYSTEM_CHROME="$_chrome_candidate"
    break
  fi
done
unset _chrome_candidate
if [ -n "$SYSTEM_CHROME" ]; then
    export AGENT_BROWSER_EXECUTABLE_PATH="$SYSTEM_CHROME"
    export PUPPETEER_EXECUTABLE_PATH="$SYSTEM_CHROME"
    export PUPPETEER_SKIP_DOWNLOAD="true"
    export PUPPETEER_SKIP_CHROMIUM_DOWNLOAD="true"
    export PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD="1"
    export PLAYWRIGHT_CHROMIUM_DOWNLOAD_HOST="http://127.0.0.1:9/bundled-chromium-disabled-use-installed-google-chrome"
fi
unset SYSTEM_CHROME
