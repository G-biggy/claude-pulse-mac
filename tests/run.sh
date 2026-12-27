#!/bin/bash
# Runs the plugin against made-up replies: no Keychain, no network, throwaway HOME.
# Usage: tests/run.sh
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PLUGIN="$ROOT/claude-pulse.5m.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pulse-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/bin"

cat > "$WORK/bin/security" <<'STUB'
#!/bin/bash
echo "{\"claudeAiOauth\":{\"accessToken\":\"test-token\",\"subscriptionType\":\"max\",\"expiresAt\":${EXPIRES_AT:-0}}}"
STUB
cat > "$WORK/bin/curl" <<'STUB'
#!/bin/bash
echo "$*" >> "$STUB_DIR/calls"
case " $* " in *" @- "*) cat > "$STUB_DIR/stdin" ;; esac
WANT_CODE=
while [ $# -gt 0 ]; do
    [ "$1" = "-D" ] && cat "$STUB_DIR/headers" > "$2"
    [ "$1" = "-w" ] && WANT_CODE=1
    shift
done
cat "$STUB_DIR/body"
[ -n "$WANT_CODE" ] && printf '\n%s' "$(cat "$STUB_DIR/code")"
exit 0
STUB
chmod +x "$WORK/bin/security" "$WORK/bin/curl"

FAILED=0
CASE=""

iso() { date -u -r $(( $(date +%s) + $1 )) "+%Y-%m-%dT%H:%M:%S+00:00"; }
usage() { # session%, weekly%, seconds until session reset
    printf '{"limits":[{"kind":"session","percent":%s,"resets_at":"%s"},{"kind":"weekly_all","percent":%s,"resets_at":"%s"}]}' \
        "$1" "$(iso "${3:-7200}")" "$2" "$(iso 300000)"
}
fresh() { # new, empty HOME for a case
    CASE=$1
    export HOME="$WORK/$RANDOM$RANDOM" STUB_DIR="$WORK/stub"
    CACHE="$HOME/Library/Caches/claude-pulse"
    mkdir -p "$HOME" "$STUB_DIR"
    : > "$STUB_DIR/calls"
    unset EXPIRES_AT
}
reply() { echo "$1" > "$STUB_DIR/code"; printf '%s' "$2" > "$STUB_DIR/body"; printf '%s' "${3:-}" > "$STUB_DIR/headers"; }
run() { OUT=$(PATH="$WORK/bin:$PATH" bash "$PLUGIN" 2>&1); MENU=$(printf '%s\n' "$OUT" | head -1); }
age_cache() { touch -t "$(date -r $(( $(date +%s) - $1 )) +%Y%m%d%H%M.%S)" "$CACHE/usage.json"; }
calls() { wc -l < "$STUB_DIR/calls" | tr -d ' '; }
check() { # description, command...
    local what=$1; shift
    "$@" || { FAILED=$((FAILED+1)); echo "FAIL [$CASE] $what"; printf '%s\n' "$OUT" | sed 's/^/    /'; }
}
has()   { check "expected: $1" grep -qF -- "$1" <<< "$OUT"; }
lacks() { check "unexpected: $1" bash -c '! grep -qF -- "$1" <<< "$2"' _ "$1" "$OUT"; }
menu()  { check "menu should be '$1', got '$MENU'" [ "${MENU%% |*}" = "$1" ]; }
grey()  { check "menu should be grey" grep -qF 'color=#808080' <<< "$MENU"; }

fresh "live numbers"
reply 200 "$(usage 42 10)"; run
menu "◉ 42%"; has "Updated just now"; lacks "⚠"; lacks "Old numbers"
check "token sent on stdin" grep -qF 'Bearer test-token' "$STUB_DIR/stdin"
check "token not in arguments" bash -c '! grep -q test-token "$1"' _ "$STUB_DIR/calls"
check "cache folder is private" [ "$(stat -f %Lp "$CACHE")" = 700 ]
check "cache file is private" [ "$(stat -f %Lp "$CACHE/usage.json")" = 600 ]
check "no temp files left" [ "$(ls "$CACHE")" = usage.json ]

fresh "rate limit never makes old numbers look new"
reply 200 "$(usage 42 10)"; run; age_cache 572400
reply 429 '{"error":{"type":"rate_limit_error","message":"slow down"}}'
run; menu "◉ 42% ⚠"; grey; has "Updated 6d ago"; has "rate limited"
run; menu "◉ 42% ⚠"; has "Updated 6d ago"; lacks "just now"

fresh "rate limit waits longer each time"
reply 200 "$(usage 42 10)"; run; age_cache 120
reply 429 '{}'
run; run; run
check "no calls while waiting" [ "$(calls)" = 2 ]
read -r at n < "$CACHE/backoff"; w=$(( at - $(date +%s) ))
check "first wait ~10m, got ${w}s" [ "$w" -gt 590 -a "$w" -le 600 ]
for want in 1200 2400 3600 3600; do
    echo "0 $n" > "$CACHE/backoff"; run
    read -r at n < "$CACHE/backoff"; w=$(( at - $(date +%s) ))
    check "wait ~${want}s, got ${w}s" [ "$w" -gt $(( want - 10 )) -a "$w" -le "$want" ]
done
echo "0 $n" > "$CACHE/backoff"; reply 200 "$(usage 50 10)"; run
menu "◉ 50%"; check "success clears the wait" [ ! -e "$CACHE/backoff" ]

fresh "Retry-After is honoured"
reply 429 '{}' $'HTTP/2 429\r\nRetry-After: 7200\r\n'; run
menu "◉ ⚠"; has "Rate limited"; has "Trying again after"
read -r at n < "$CACHE/backoff"; w=$(( at - $(date +%s) ))
check "waits 2h, got ${w}s" [ "$w" -gt 7190 -a "$w" -le 7200 ]

fresh "session reset since last update"
reply 200 "$(usage 95 10 -60)"; run; age_cache 7200
reply 000 ''; run
menu "◉ ? ⚠"; grey; lacks "95%"; has "Reset since last update"; has "Cannot reach Anthropic"; has " 10%"

fresh "expired login shows in the menu bar"
reply 200 "$(usage 42 10)"; run
export EXPIRES_AT=1000; run
menu "◉ 42% ⚠"; grey; has "Token expired"; check "no call with an expired token" [ "$(calls)" = 1 ]

for reply_case in "401 {\"error\":{\"type\":\"authentication_error\"}}" "403 {\"error\":{\"message\":\"no\"}}" "500 <html>oops</html>" "503 {}" "000 x"; do
    fresh "failed refresh: ${reply_case%% *}"
    reply 200 "$(usage 42 10)"; run; age_cache 3600
    reply "${reply_case%% *}" "${reply_case#* }"; run
    menu "◉ 42% ⚠"; grey; has "Updated 1h ago"
    check "cache kept" grep -qF '"percent":42' "$CACHE/usage.json"
done

for bad in '{}' '[]' '"hi"' 'not json' '' '{"limits":[{"kind":"session"}]}' '{"limits":[{"kind":"session","percent":"42"}]}' '{"limits":[1]}' '{"five_hour":null,"seven_day":null}'; do
    fresh "unreadable reply: $bad"
    reply 200 "$bad"; run
    menu "◉ ⚠"; lacks "0%"; check "not cached" [ ! -e "$CACHE/usage.json" ]
    reply 200 "$(usage 42 10)"; run; age_cache 3600
    reply 200 "$bad"; run
    menu "◉ 42% ⚠"; has "Updated 1h ago"
done

fresh "one limit unreadable"
reply 200 '{"limits":[{"kind":"session","percent":null},{"kind":"weekly_all","percent":80}]}'; run
menu "◉ ?·80%"; has "Couldn't read this limit"; lacks " 0%"

fresh "session missing"
reply 200 '{"limits":[{"kind":"weekly_all","percent":20}]}'; run
menu "◉ ?"; grey

fresh "legacy reply, real zero"
reply 200 '{"five_hour":{"utilization":0,"resets_at":null},"seven_day":{"utilization":20.4,"resets_at":null}}'; run
menu "◉ 0%"; has " 20%"; has "No active window"

fresh "over 100%"
reply 200 "$(usage 130 10)"; run
menu "◉ 130%"

fresh "cache contents are never run as code"
mkdir -p "$CACHE"
printf '{"limits":[{"kind":"session","percent":5,"resets_at":"%s"}]}' "'+__import__('os').system('touch $WORK/pwned')+'" > "$CACHE/usage.json"
reply 000 ''; age_cache 3600; run
check "injected code did not run" [ ! -e "$WORK/pwned" ]

if [ "$FAILED" = 0 ]; then echo "All tests passed"; else echo "$FAILED failed"; exit 1; fi
