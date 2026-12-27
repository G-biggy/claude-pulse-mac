#!/bin/bash
# Links Claude Pulse into SwiftBar. Safe to run again.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$SCRIPT_DIR/claude-pulse.5m.sh"
KEYCHAIN_SERVICE="Claude Code-credentials"

say()  { printf '  %s\n' "$@"; }
fail() { echo ""; say "❌ $1"; shift; [ $# -gt 0 ] && say "$@"; echo ""; exit 1; }

has_swiftbar() {
    local app
    for app in ${SWIFTBAR_APP:-"/Applications/SwiftBar.app" "$HOME/Applications/SwiftBar.app"}; do
        [ -d "$app" ] && return 0
    done
    return 1
}

# Args: what is missing, then the brew arguments that install it
brew_install() {
    local name=$1; shift
    command -v brew &>/dev/null || fail "$name is missing, and so is Homebrew, which installs it." \
        "Get Homebrew from https://brew.sh, then run ./install.sh again."
    say "📦 Installing $name with Homebrew..."
    brew install "$@" || fail "Homebrew could not install $name." \
        "Its message is above. Fix that, then run ./install.sh again."
    say "✅ $name installed"
}

echo ""
say "Claude Pulse: Claude usage in your menu bar"
say "This installs jq and SwiftBar if missing, then links the plugin into SwiftBar."
echo ""

[ "$(uname)" = "Darwin" ] || fail "Claude Pulse only runs on macOS."
[ -f "$PLUGIN" ] || fail "claude-pulse.5m.sh is not next to this installer." \
    "Download the whole project and run ./install.sh from inside it."

if command -v jq &>/dev/null; then
    say "✅ jq found"
else
    brew_install jq jq
fi

if has_swiftbar; then
    say "✅ SwiftBar found"
else
    brew_install SwiftBar --cask swiftbar
fi

if python3 -I -c 'pass' &>/dev/null; then
    say "✅ python3 found"
else
    say "⚠️  python3 is not working, so reset times will show as '?'." \
        "    To get it, run: xcode-select --install"
fi

# ─── Link the plugin ─────────────────────────────────────────────

PLUGIN_DIR=$(defaults read com.ameba.SwiftBar PluginDirectory 2>/dev/null)
if [ -z "$PLUGIN_DIR" ]; then
    PLUGIN_DIR="$HOME/Library/Application Support/SwiftBar/plugins"
    defaults write com.ameba.SwiftBar PluginDirectory "$PLUGIN_DIR" \
        || fail "Could not tell SwiftBar where its plugins folder is." \
            "Open SwiftBar, choose a plugins folder, then run ./install.sh again."
fi
mkdir -p "$PLUGIN_DIR" || fail "Could not create the plugins folder: $PLUGIN_DIR"
say "📁 SwiftBar plugins folder: $PLUGIN_DIR"

chmod +x "$PLUGIN" 2>/dev/null
LINK="$PLUGIN_DIR/claude-pulse.5m.sh"
if [ ! -L "$LINK" ] && [ "$LINK" -ef "$PLUGIN" ]; then
    say "✅ This folder is the plugins folder, so there is nothing to link"
else
    if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
        fail "There is already a copy of the plugin at: $LINK" \
            "It was not overwritten. Move it out of that folder, then run ./install.sh again."
    fi
    ln -sfn "$PLUGIN" "$LINK" || fail "Could not link the plugin into: $PLUGIN_DIR"
    say "✅ Plugin linked. Keep this folder: SwiftBar runs the script from here."
fi

# ─── Check the Claude Code login (read only) ─────────────────────

if security find-generic-password -s "$KEYCHAIN_SERVICE" &>/dev/null; then
    say "✅ Claude Code login found (the plugin only reads it)"
    say "   If macOS asks whether 'security' may read it, allow it."
elif [ -f "$HOME/.claude/.credentials.json" ]; then
    say "✅ Claude Code login found (file)"
else
    say "⚠️  No Claude Code login found. Run 'claude' and sign in." \
        "    The menu bar shows ⚠ until you do."
fi

# ─── Start SwiftBar ──────────────────────────────────────────────

if pgrep -x "SwiftBar" >/dev/null; then
    say "✅ SwiftBar is running"
    RESTART_HINT="quit SwiftBar, open it again, and"
else
    open -a SwiftBar || fail "The plugin is linked, but SwiftBar did not open." \
        "Open it from Applications."
    say "✅ SwiftBar started"
    RESTART_HINT=""
fi

echo ""
say "Installed. Look for ◉ in your menu bar."
say "Not there? ${RESTART_HINT:+$RESTART_HINT }check System Settings > Menu Bar allows SwiftBar."
say "More in README.md under Troubleshooting."
echo ""
