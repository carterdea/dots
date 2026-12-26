# Aliases
alias python='python3'
alias pip='python -m pip'

# PATH configuration
export PATH="$HOME/.local/bin:$PATH"

# Serialize heavy lefthook pre-push checks machine-wide (mirrors .zshenv).
# Guarded because a pull can land this before install.sh creates the shim.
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

# Rust (Cargo)
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

export PATH="${ASDF_DATA_DIR:-$HOME/.asdf}/shims:$PATH"

# dcg: warn if hook was silently removed from Claude Code settings
if command -v dcg &>/dev/null && command -v jq &>/dev/null; then
  (
    dcg_claude_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    case "$dcg_claude_dir" in
      "~") dcg_claude_dir="$HOME" ;;
      "~/"*) dcg_claude_dir="$HOME/${dcg_claude_dir#"~/"}" ;;
    esac
    case "$dcg_claude_dir" in
      /*) ;;
      *) dcg_claude_dir="$PWD/$dcg_claude_dir" ;;
    esac
    dcg_claude_settings="${dcg_claude_dir%/}/settings.json"
    if { [ -n "${CLAUDE_CONFIG_DIR:-}" ] || [ -f "$dcg_claude_settings" ]; } && \
       { [ ! -f "$dcg_claude_settings" ] || \
         ! jq -e '.hooks.PreToolUse[]? | select(.hooks[]?.command | test("dcg\"?$"))' \
           "$dcg_claude_settings" &>/dev/null; }; then
      printf '\033[1;33m[dcg] Hook missing from %s — run: dcg install\033[0m\n' "$dcg_claude_settings"
    fi
  )
fi


# Added by Antigravity CLI installer
export PATH="$HOME/.local/bin:$PATH"
