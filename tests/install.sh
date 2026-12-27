#!/bin/bash
# Runs install.sh and uninstall.sh in a throwaway HOME. Nothing on this Mac is
# changed: defaults, brew, open, pgrep and security are stand-ins.
# Usage: tests/install.sh
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pulse-install.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/brew" "$WORK/SwiftBar.app"

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$1"; chmod +x "$1"; }
stub "$WORK/bin/defaults" '[ "$1" = read ] && { cat "$HOME/plugin-dir" 2>/dev/null; exit; }; printf "%s" "$4" > "$HOME/plugin-dir"'
stub "$WORK/bin/open" 'exit 0'
stub "$WORK/bin/pgrep" 'exit 1'
stub "$WORK/bin/security" 'exit ${NO_LOGIN:-0}'
stub "$WORK/brew/brew" 'echo "brew $*"; exit 1'

FAILED=0
fresh() { CASE=$1; export HOME="$WORK/$RANDOM$RANDOM" SWIFTBAR_APP="$WORK/SwiftBar.app"; mkdir -p "$HOME"; DIR="$HOME/Library/Application Support/SwiftBar/plugins"; LINK="$DIR/claude-pulse.5m.sh"; unset NO_LOGIN; }
run() { OUT=$(PATH="$WORK/bin:${EXTRA:+$EXTRA:}/usr/bin:/bin" "$ROOT/$1" 2>&1); CODE=$?; }
check() { local what=$1; shift; "$@" || { FAILED=$((FAILED+1)); echo "FAIL [$CASE] $what"; printf '%s\n' "$OUT" | sed 's/^/    /'; }; }
has() { check "expected: $1" grep -qF -- "$1" <<< "$OUT"; }

fresh "install, twice"
run install.sh; run install.sh
check "exit 0" [ $CODE = 0 ]
check "linked to this copy" [ "$(readlink "$LINK")" = "$ROOT/claude-pulse.5m.sh" ]
has "Installed."
check "no raw escape codes" bash -c '! grep -qE "\\\\[uU][0-9a-fA-F]{4}" <<< "$1"' _ "$OUT"

fresh "uninstall"
run install.sh
mkdir -p "$HOME/Library/Caches/claude-pulse"; : > "$HOME/Library/Caches/claude-pulse/usage.json"
run uninstall.sh
check "exit 0" [ $CODE = 0 ]
check "link gone" [ ! -L "$LINK" ]
check "cache gone" [ ! -e "$HOME/Library/Caches/claude-pulse" ]
check "script kept" [ -f "$ROOT/claude-pulse.5m.sh" ]
run uninstall.sh; check "second run is fine" [ $CODE = 0 ]; has "No plugin found"

fresh "someone's own file is not overwritten or deleted"
mkdir -p "$DIR"; echo mine > "$LINK"
run install.sh; check "install stops" [ $CODE != 0 ]; has "not overwritten"
run uninstall.sh; check "uninstall says so" [ $CODE != 0 ]; has "left alone"
check "file intact" [ "$(cat "$LINK")" = mine ]

fresh "SwiftBar missing, no Homebrew"
export SWIFTBAR_APP="$WORK/none.app"; run install.sh
check "stops" [ $CODE != 0 ]; has "https://brew.sh"; check "nothing linked" [ ! -e "$LINK" ]

fresh "Homebrew fails"
export SWIFTBAR_APP="$WORK/none.app"; EXTRA="$WORK/brew" run install.sh
check "stops" [ $CODE != 0 ]; has "could not install SwiftBar"

fresh "not signed in"
export NO_LOGIN=1; run install.sh
check "still installs" [ $CODE = 0 ]; has "No Claude Code login found"

for f in install.sh uninstall.sh claude-pulse.5m.sh; do
    CASE="executable in git"; OUT=""
    check "$f" bash -c 'git -C "$1" ls-files -s "$2" | grep -q "^100755"' _ "$ROOT" "$f"
done

if [ "$FAILED" = 0 ]; then echo "All tests passed"; else echo "$FAILED failed"; exit 1; fi
