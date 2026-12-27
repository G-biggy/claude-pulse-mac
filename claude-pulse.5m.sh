#!/bin/bash
# <bitbar.title>Claude Pulse</bitbar.title>
# <bitbar.version>v1.8</bitbar.version>
# <bitbar.author>G + Sage + Forge</bitbar.author>
# <bitbar.author.github>ghayyath</bitbar.author.github>
# <bitbar.desc>Shows Claude subscription usage (Session, Weekly, and per-model limits like Fable) in menu bar</bitbar.desc>
# <bitbar.dependencies>jq</bitbar.dependencies>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>

# ─── Config ───────────────────────────────────────────────────────
# Private to this account: the cache is never kept in a shared folder.
CACHE_DIR="$HOME/Library/Caches/claude-pulse"
CACHE_FILE="$CACHE_DIR/usage.json"
BACKOFF_FILE="$CACHE_DIR/backoff"      # "<retry at, epoch> <rate limits in a row>"
CACHE_MAX_AGE=60
BACKOFF_BASE=600                       # doubles each time, up to BACKOFF_MAX
BACKOFF_MAX=3600
API_URL="https://api.anthropic.com/api/oauth/usage"
API_BETA="oauth-2025-04-20"
KEYCHAIN_SERVICE="Claude Code-credentials"
CREDS_FILE="$HOME/.claude/.credentials.json"
# Read-only: Claude Code owns its login. This script never refreshes the
# token or writes to the Keychain; a stale token means "open Claude Code".

# ─── Colors (matches Android widget) ─────────────────────────────
BRAND="#6ee7b7"      # Brand green — bars + percentages
YELLOW="#FF9800"     # 50-74%
ORANGE="#FF5722"     # 75-89%
RED="#F44336"        # 90-100%
WHITE="#FFFFFF"      # Header text
LABEL="#B3B3B3"     # Row labels (70% white, like Android #B3FFFFFF)
DIM="#808080"        # Reset times (50% white)
FAINT="#666666"      # Timestamps

# ─── Helpers ─────────────────────────────────────────────────────

get_color() {
    local pct=$1
    if [ "$pct" -lt 50 ] 2>/dev/null; then
        echo "$BRAND"
    elif [ "$pct" -lt 75 ] 2>/dev/null; then
        echo "$YELLOW"
    elif [ "$pct" -lt 90 ] 2>/dev/null; then
        echo "$ORANGE"
    else
        echo "$RED"
    fi
}

make_bar() {
    local pct=$1
    local width=15
    [ "$pct" -gt 100 ] && pct=100
    local filled=$(( pct * width / 100 ))
    # Ensure at least 1 filled block when usage > 0
    if [ "$pct" -gt 0 ] 2>/dev/null && [ "$filled" -eq 0 ]; then
        filled=1
    fi
    local empty=$(( width - filled ))
    local bar=""
    for ((i=0; i<filled; i++)); do bar+="█"; done
    for ((i=0; i<empty; i++)); do bar+="░"; done
    echo -n "$bar"
}

# Prints the epoch of an ISO 8601 timestamp, or nothing if it can't be read.
# The value is passed as an argument so it is never run as code.
to_epoch() {
    [ -z "$1" ] || [ "$1" = "null" ] && return
    python3 -I -c '
import sys
from datetime import datetime
try: print(int(datetime.fromisoformat(sys.argv[1].replace("Z", "+00:00")).timestamp()))
except Exception: pass
' "$1" 2>/dev/null
}

format_age() {
    local age=$1
    if [ "$age" -lt 60 ]; then
        echo "${age}s ago"
    elif [ "$age" -lt 3600 ]; then
        echo "$(( age / 60 ))m ago"
    elif [ "$age" -lt 86400 ]; then
        echo "$(( age / 3600 ))h ago"
    else
        echo "$(( age / 86400 ))d ago"
    fi
}

format_remaining() {
    local diff=$1
    local days=$(( diff / 86400 ))
    local hours=$(( (diff % 86400) / 3600 ))
    local mins=$(( (diff % 3600) / 60 ))

    if [ "$days" -gt 0 ]; then
        echo "${days}d ${hours}h"
    elif [ "$hours" -gt 0 ]; then
        echo "${hours}h ${mins}m"
    else
        echo "${mins}m"
    fi
}

# Reads a usage reply on stdin. Prefers the generic `limits` array (session,
# weekly, and per-model scoped limits like Fable), falling back to the legacy
# five_hour/seven_day fields. One TSV row per limit: label, percent, resets_at.
# A percentage that is missing or not a number is "?", never 0. Prints nothing
# if no percentage at all can be read.
parse_limits() {
    jq -r '
        def pct: if type == "number" and . >= 0 then round else "?" end;
        def clean: tostring | gsub("[|\\t\\r\\n]"; " ");
        [ if (.limits | type) == "array" and (.limits | length) > 0 then
              .limits[] | [
                  (if .kind == "session" then "Session"
                   elif .kind == "weekly_all" then "Weekly"
                   else (.scope.model.display_name // .scope.surface.display_name // .kind // "Limit") end | clean),
                  (.percent | pct),
                  (.resets_at // "null" | clean)
              ]
          else
              ([ "Session", .five_hour.utilization, .five_hour.resets_at ],
               [ "Weekly", .seven_day.utilization, .seven_day.resets_at ],
               (if .seven_day_sonnet then [ "Sonnet", .seven_day_sonnet.utilization, .seven_day_sonnet.resets_at ] else empty end))
              | [ .[0], (.[1] | pct), (.[2] // "null" | clean) ]
          end ]
        | if any(.[]; .[1] != "?") then .[] | @tsv else empty end' 2>/dev/null
}

error_state() {
    local msg="$1"
    local detail="$2"
    echo "◉ ⚠ | size=13"
    printf '%s\n' "---"
    printf "%s | size=12 color=%s\n" "$msg" "$RED"
    if [ -n "$detail" ]; then
        printf "%s | size=11 color=%s\n" "$detail" "$DIM"
    fi
    printf '%s\n' "---"
    printf "Refresh | refresh=true\n"
    printf "Open Usage Page | href=https://claude.ai/settings/usage\n"
    exit 0
}

# ─── Check Dependencies ──────────────────────────────────────────

if ! command -v jq &>/dev/null; then
    error_state "jq not installed" "Run: brew install jq"
fi

# ─── Get OAuth Token ─────────────────────────────────────────────

TOKEN=""
SUB_TYPE=""

CREDS_JSON=$(security find-generic-password -s "$KEYCHAIN_SERVICE" -w 2>/dev/null || echo "")

if [ -z "$CREDS_JSON" ]; then
    if [ -f "$CREDS_FILE" ]; then
        CREDS_JSON=$(cat "$CREDS_FILE" 2>/dev/null || echo "")
    fi
fi

if [ -z "$CREDS_JSON" ]; then
    error_state "No Claude Code credentials" "Run 'claude' in terminal to log in"
fi

TOKEN=$(echo "$CREDS_JSON" | jq -r '.claudeAiOauth.accessToken // empty' 2>/dev/null)
SUB_TYPE=$(echo "$CREDS_JSON" | jq -r '.claudeAiOauth.subscriptionType // "unknown"' 2>/dev/null)
RATE_TIER=$(echo "$CREDS_JSON" | jq -r '.claudeAiOauth.rateLimitTier // ""' 2>/dev/null)
EXPIRES_AT=$(echo "$CREDS_JSON" | jq -r '.claudeAiOauth.expiresAt // 0' 2>/dev/null)

if [ -z "$TOKEN" ]; then
    error_state "Invalid credentials" "OAuth token not found in Keychain"
fi

NOW=$(date +%s)
TOKEN_STALE=false
if [ "$EXPIRES_AT" -gt 0 ] 2>/dev/null && [ "$EXPIRES_AT" -lt $(( NOW * 1000 )) ] 2>/dev/null; then
    # Expired token: Claude Code refreshes it next time it runs. Show the
    # last known numbers meanwhile instead of touching its login.
    TOKEN_STALE=true
fi

# ─── Fetch Usage Data (with cache) ───────────────────────────────
# Only a fresh, readable reply is ever written to the cache, so the file's
# modification time is always the age of the numbers inside it.

umask 077
mkdir -p "$CACHE_DIR" 2>/dev/null && chmod 700 "$CACHE_DIR" 2>/dev/null

CACHED_ROWS=""
CACHE_AGE=0
if [ -f "$CACHE_FILE" ]; then
    CACHED_ROWS=$(parse_limits < "$CACHE_FILE")
    CACHE_AGE=$(( NOW - $(stat -f "%m" "$CACHE_FILE" 2>/dev/null || echo 0) ))
    [ "$CACHE_AGE" -lt 0 ] && CACHE_AGE=0
fi

RETRY_AT=0
RATE_LIMITS=0
if [ -f "$BACKOFF_FILE" ]; then
    read -r RETRY_AT RATE_LIMITS < "$BACKOFF_FILE" 2>/dev/null
    [[ "$RETRY_AT" =~ ^[0-9]+$ ]] || RETRY_AT=0
    [[ "$RATE_LIMITS" =~ ^[0-9]+$ ]] || RATE_LIMITS=0
fi

# Show the last known numbers, marked as old, or explain why there are none.
# Args: short reason, detail for when nothing is cached.
use_old() {
    if [ -z "$CACHED_ROWS" ]; then
        error_state "$1" "$2"
    fi
    LIMIT_ROWS=$CACHED_ROWS
    STALE=true
    STALE_REASON=$1
}

retry_note() {
    echo "Trying again after $(date -r "$RETRY_AT" "+%-I:%M %p")"
}

LIMIT_ROWS=""
STALE=false
STALE_REASON=""
AGE=0

if [ "$TOKEN_STALE" = true ]; then
    use_old "Token expired" "Open Claude Code to refresh"
    AGE=$CACHE_AGE
elif [ -n "$CACHED_ROWS" ] && [ "$CACHE_AGE" -lt "$CACHE_MAX_AGE" ]; then
    LIMIT_ROWS=$CACHED_ROWS
    AGE=$CACHE_AGE
elif [ "$RETRY_AT" -gt "$NOW" ]; then
    use_old "Rate limited" "$(retry_note)"
    AGE=$CACHE_AGE
else
    HEADERS=$(mktemp "$CACHE_DIR/headers.XXXXXX" 2>/dev/null || echo /dev/null)
    # The token goes in on stdin so it never appears in the process list.
    RESPONSE=$(printf 'Authorization: Bearer %s\n' "$TOKEN" | curl -s --max-time 10 "$API_URL" \
        -H @- \
        -H "anthropic-beta: $API_BETA" \
        -H "Content-Type: application/json" \
        -H "Accept: application/json" \
        -D "$HEADERS" \
        -w '\n%{http_code}' \
        2>/dev/null)
    HTTP_CODE=${RESPONSE##*$'\n'}
    BODY=${RESPONSE%$'\n'*}
    RETRY_AFTER=$(sed -n 's/^[Rr]etry-[Aa]fter: *\([0-9][0-9]*\).*$/\1/p' "$HEADERS" 2>/dev/null | tail -1)
    [ "$HEADERS" != /dev/null ] && rm -f "$HEADERS"

    ERROR_TYPE=$(echo "$BODY" | jq -r '.error.type // empty' 2>/dev/null)
    ERROR_MSG=$(echo "$BODY" | jq -r '.error.message // empty' 2>/dev/null | tr '|\n' '  ')

    if [ "$HTTP_CODE" = 429 ] || [ "$ERROR_TYPE" = "rate_limit_error" ]; then
        RATE_LIMITS=$(( 10#$RATE_LIMITS + 1 ))
        WAIT=$BACKOFF_BASE
        for ((i=1; i<RATE_LIMITS && WAIT<BACKOFF_MAX; i++)); do WAIT=$(( WAIT * 2 )); done
        [ "$WAIT" -gt "$BACKOFF_MAX" ] && WAIT=$BACKOFF_MAX
        # Anthropic may ask for longer than that
        if [ -n "$RETRY_AFTER" ] && [ "$(( 10#$RETRY_AFTER ))" -gt "$WAIT" ]; then
            WAIT=$(( 10#$RETRY_AFTER ))
        fi
        RETRY_AT=$(( NOW + WAIT ))
        echo "$RETRY_AT $RATE_LIMITS" > "$BACKOFF_FILE" 2>/dev/null
        use_old "Rate limited" "$(retry_note)"
        AGE=$CACHE_AGE
    elif [ "$HTTP_CODE" = 401 ] || [ "$ERROR_TYPE" = "authentication_error" ]; then
        TOKEN_STALE=true
        use_old "Token expired" "Open Claude Code to refresh"
        AGE=$CACHE_AGE
    elif [ -z "$HTTP_CODE" ] || [ "$HTTP_CODE" = 000 ]; then
        use_old "Cannot reach Anthropic" "Check your internet connection"
        AGE=$CACHE_AGE
    elif [ -n "$ERROR_TYPE$ERROR_MSG" ] || [ "$HTTP_CODE" != 200 ]; then
        use_old "API error" "${ERROR_MSG:-HTTP $HTTP_CODE}"
        AGE=$CACHE_AGE
    else
        LIMIT_ROWS=$(echo "$BODY" | parse_limits)
        if [ -z "$LIMIT_ROWS" ]; then
            use_old "Unexpected API response" "No usage limits found"
            AGE=$CACHE_AGE
        else
            rm -f "$BACKOFF_FILE"
            if TMP_CACHE=$(mktemp "$CACHE_DIR/usage.XXXXXX" 2>/dev/null); then
                echo "$BODY" > "$TMP_CACHE" && mv -f "$TMP_CACHE" "$CACHE_FILE"
            fi
        fi
    fi
fi

# An old number whose window has since reset is wrong, so don't show it at all.
if [ "$STALE" = true ]; then
    CHECKED=""
    while IFS=$'\t' read -r label pct reset; do
        epoch=$(to_epoch "$reset")
        if [ -n "$epoch" ] && [ "$epoch" -le "$NOW" ]; then
            pct="?"
            reset="passed"
        fi
        CHECKED+="$label"$'\t'"$pct"$'\t'"$reset"$'\n'
    done <<< "$LIMIT_ROWS"
    LIMIT_ROWS=${CHECKED%$'\n'}
fi

# Reset label: "2h 56m · 11:29 AM" (same day) or "1d 13h · Sun 10:59 PM"
reset_label() {
    local reset_ts="$1"
    [ -z "$reset_ts" ] || [ "$reset_ts" = "null" ] && return
    local epoch
    epoch=$(to_epoch "$reset_ts")
    if [ -z "$epoch" ]; then
        echo "?"
        return
    fi
    local diff=$(( epoch - NOW ))
    if [ "$diff" -le 0 ]; then
        echo "now"
        return
    fi
    local clock
    if [ "$(date -r "$epoch" +%F)" = "$(date +%F)" ]; then
        clock=$(date -r "$epoch" "+%-I:%M %p")
    else
        clock=$(date -r "$epoch" "+%a %-I:%M %p")
    fi
    echo "$(format_remaining "$diff") · $clock"
}

# ─── Build Display ───────────────────────────────────────────────

# Menu bar: session % as primary; append the worst other limit if ≥75%
SESSION_PCT="?"
WORST_OTHER=0
while IFS=$'\t' read -r label pct reset; do
    if [ "$label" = "Session" ]; then
        SESSION_PCT=$pct
    elif [ "$pct" -gt "$WORST_OTHER" ] 2>/dev/null; then
        WORST_OTHER=$pct
    fi
done <<< "$LIMIT_ROWS"

if [ "$SESSION_PCT" = "?" ]; then
    MENU_TEXT="◉ ?"
    MENU_COLOR=$DIM
else
    MENU_TEXT="◉ ${SESSION_PCT}%"
    MENU_COLOR=$(get_color "$SESSION_PCT")
fi
if [ "$WORST_OTHER" -ge 75 ] 2>/dev/null; then
    MENU_TEXT="${MENU_TEXT}·${WORST_OTHER}%"
    if [ "$SESSION_PCT" = "?" ] || [ "$SESSION_PCT" -lt "$WORST_OTHER" ]; then
        MENU_COLOR=$(get_color "$WORST_OTHER")
    fi
fi
# Old numbers are grey and flagged, so they can't pass as live
if [ "$STALE" = true ]; then
    MENU_TEXT="$MENU_TEXT ⚠"
    MENU_COLOR=$DIM
fi

# Updated timestamp
if [ "$AGE" -gt 0 ]; then
    UPDATED=$(format_age "$AGE")
else
    UPDATED="just now"
fi

# ─── Render (matches Android widget layout) ────────────────────

# Menu bar icon
printf '%s | color=%s size=13\n' "$MENU_TEXT" "$MENU_COLOR"
printf '%s\n' "---"

# Header row: CLAUDE PULSE + updated time (like Android header)
# Map plan display name from subscriptionType + rateLimitTier
case "$RATE_TIER" in
    *max_20x*) SUB_LABEL="Max 20x" ;;
    *max_5x*)  SUB_LABEL="Max 5x" ;;
    *)
        case "$SUB_TYPE" in
            pro)  SUB_LABEL="Pro" ;;
            free) SUB_LABEL="Free" ;;
            max)  SUB_LABEL="Max" ;;
            *)    SUB_LABEL="$SUB_TYPE" ;;
        esac
    ;;
esac
printf 'CLAUDE PULSE · %s | size=12 color=%s\n' "$SUB_LABEL" "$WHITE"
printf 'Updated %s | size=10 color=%s\n' "$UPDATED" "$FAINT"
if [ "$TOKEN_STALE" = true ]; then
    printf 'Token expired · open Claude Code to refresh | size=10 color=%s\n' "$YELLOW"
elif [ "$STALE_REASON" = "Rate limited" ]; then
    printf 'Old numbers · rate limited. %s | size=10 color=%s\n' "$(retry_note)" "$YELLOW"
elif [ "$STALE" = true ]; then
    printf 'Old numbers · %s | size=10 color=%s\n' "$STALE_REASON" "$YELLOW"
fi

# One row per limit: label + bar + percentage, then reset line
while IFS=$'\t' read -r label pct reset; do
    printf '%s\n' "---"
    if [ "$pct" = "?" ]; then
        color=$DIM
        bar=$(make_bar 0)
        shown="   ?"
    else
        color=$(get_color "$pct")
        bar=$(make_bar "$pct")
        shown=$(printf "%3s%%" "$pct")
    fi
    [ "$STALE" = true ] && color=$DIM
    printf '%-8.8s %s  %s | font=Menlo size=12 color=%s trim=false\n' \
        "$label" "$bar" "$shown" "$color"
    if [ "$reset" = "passed" ]; then
        note="Reset since last update"
    else
        when=$(reset_label "$reset")
        if [ "$pct" = "?" ]; then
            note="Couldn't read this limit"
        elif [ -n "$when" ]; then
            note="Resets in $when"
        else
            note="No active window"
        fi
    fi
    printf '         %s | font=Menlo size=10 color=%s trim=false\n' "$note" "$DIM"
done <<< "$LIMIT_ROWS"

printf '%s\n' "---"
printf 'Refresh Now | refresh=true\n'
printf 'Open Usage Page | href=https://claude.ai/settings/usage\n'
