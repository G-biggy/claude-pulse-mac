#!/bin/bash
# Removes what install.sh added for Claude Pulse, and its cache.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CACHE_DIR="$HOME/Library/Caches/claude-pulse"

say() { printf '  %s\n' "$@"; }

PLUGIN_DIR=$(defaults read com.ameba.SwiftBar PluginDirectory 2>/dev/null)
[ -n "$PLUGIN_DIR" ] || PLUGIN_DIR="$HOME/Library/Application Support/SwiftBar/plugins"
LINK="$PLUGIN_DIR/claude-pulse.5m.sh"
FAILED=0

echo ""
if [ -L "$LINK" ]; then
    if rm -f "$LINK"; then
        say "✅ Removed the plugin from SwiftBar: $LINK"
    else
        say "❌ Could not remove: $LINK"
        FAILED=1
    fi
elif [ -e "$LINK" ]; then
    # A real file, not our link: it may be the only copy, so leave it
    say "⚠️  $LINK is a file, not a link made by the installer." \
        "    It was left alone. Move it out of that folder to remove the plugin."
    FAILED=1
else
    say "No plugin found in: $PLUGIN_DIR"
fi

if [ -d "$CACHE_DIR" ]; then
    if rm -rf "$CACHE_DIR"; then
        say "✅ Removed cached usage numbers: $CACHE_DIR"
    else
        say "❌ Could not remove: $CACHE_DIR"
        FAILED=1
    fi
fi
rm -f /tmp/claude-pulse-cache.json 2>/dev/null   # left by v1.7 and earlier

echo ""
say "Your Claude Code login and SwiftBar were not touched."
say "To remove SwiftBar too: brew uninstall --cask swiftbar"
say "You can now delete this folder: $SCRIPT_DIR"
echo ""
exit $FAILED
