#!/bin/bash
#
# Watch the Video Editor agent's output folder and send each new export to
# Telegram. Run this on the Mac, alongside the bot.
#
# The editing agent needs no new permissions and never sees the bot token:
# it keeps writing exports where it already writes them, and this separate
# process — run by you, holding the credentials — does the sending.
#
# Setup:
#   export TELEGRAM_BOT_TOKEN='123456:ABC...'   # from @BotFather
#   export TELEGRAM_CHAT_ID='987654321'         # see --whoami below
#   ./telegram-send-new-exports.sh
#
# Usage:
#   ./telegram-send-new-exports.sh [options]
#
# Options:
#   -d, --dir DIR      Folder to watch (default: ~/Documents/tiktok-agents/media)
#   -i, --interval N   Seconds between scans in watch mode (default: 30)
#       --once         Scan once, send anything new, exit
#       --latest       Send the single newest video now, then exit
#       --send-backlog On first run, send existing videos instead of seeding
#       --whoami       Print the chat IDs that have messaged your bot, then exit
#   -n, --dry-run      Report what would be sent, send nothing
#   -h, --help         Show this help
#
# On first run the script records what is already in the folder and sends none
# of it, so starting the watcher doesn't dump your whole back catalogue into the
# chat. Pass --send-backlog if that is what you actually want.

set -uo pipefail

WATCH_DIR="$HOME/Documents/tiktok-agents/media"
STATE_DIR="$HOME/.local/state/tiktok-agents"
INTERVAL=30
MODE="watch"
SEND_BACKLOG=0
DRY_RUN=0

VIDEO_EXTENSIONS="mp4 mov m4v webm"

# Telegram rejects bot uploads over 50 MB.
MAX_BYTES=$((50 * 1024 * 1024))

die() { printf 'error: %s\n' "$1" >&2; exit 1; }
log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$1"; }

usage() {
    cat <<EOF
Send each new video export to Telegram.

Usage: $(basename "$0") [options]

  -d, --dir DIR      Folder to watch (default: ~/Documents/tiktok-agents/media)
  -i, --interval N   Seconds between scans in watch mode (default: 30)
      --once         Scan once, send anything new, exit
      --latest       Send the single newest video now, then exit
      --send-backlog On first run, send existing videos instead of seeding
      --whoami       Print the chat IDs that have messaged your bot, then exit
  -n, --dry-run      Report what would be sent, send nothing
  -h, --help         Show this help

Requires TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID in the environment.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -d|--dir)      [ $# -ge 2 ] || die "$1 requires a directory"; WATCH_DIR="$2"; shift 2 ;;
        -i|--interval) [ $# -ge 2 ] || die "$1 requires a number";    INTERVAL="$2";  shift 2 ;;
        --once)         MODE="once";     shift ;;
        --latest)       MODE="latest";   shift ;;
        --whoami)       MODE="whoami";   shift ;;
        --send-backlog) SEND_BACKLOG=1;  shift ;;
        -n|--dry-run)   DRY_RUN=1;       shift ;;
        -h|--help)      usage; exit 0 ;;
        *) die "unknown option: $1 (try --help)" ;;
    esac
done

case "$INTERVAL" in
    ''|*[!0-9]*) die "--interval takes a whole number of seconds" ;;
esac
[ "$INTERVAL" -ge 1 ] || die "--interval must be at least 1"

# Credentials come from the environment, or from the config file the installer
# writes. A background service has no shell environment, so the file is what
# makes this work unattended.
CONFIG_FILE="${TIKTOK_AGENTS_CONFIG:-$HOME/.config/tiktok-agents/config}"
if [ -r "$CONFIG_FILE" ]; then
    while IFS='=' read -r key value; do
        # Skip blanks and comments; tolerate surrounding quotes on the value.
        case "$key" in ''|\#*) continue ;; esac
        value="${value%\"}"; value="${value#\"}"
        value="${value%\'}"; value="${value#\'}"
        case "$key" in
            TELEGRAM_BOT_TOKEN) : "${TELEGRAM_BOT_TOKEN:=$value}" ;;
            TELEGRAM_CHAT_ID)   : "${TELEGRAM_CHAT_ID:=$value}"   ;;
            WATCH_DIR)          [ "$WATCH_DIR" = "$HOME/Documents/tiktok-agents/media" ] && WATCH_DIR="$value" ;;
        esac
    done < "$CONFIG_FILE"
fi

[ -n "${TELEGRAM_BOT_TOKEN:-}" ] || die "TELEGRAM_BOT_TOKEN is not set.
Run scripts/install-telegram-sender.sh to set this up, or export it yourself."

API="https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}"

# --whoami needs the token but not the chat id: it is how you find the chat id.
if [ "$MODE" = "whoami" ]; then
    printf 'Chat IDs that have recently messaged your bot:\n\n'
    curl -sS "${API}/getUpdates" \
        | tr ',' '\n' \
        | grep -A2 '"chat"' \
        | grep '"id"' \
        | sed 's/[^0-9-]//g' \
        | sort -u \
        | sed 's/^/  /'
    printf '\nIf that is empty, send your bot a message and run this again.\n'
    exit 0
fi

[ -n "${TELEGRAM_CHAT_ID:-}" ] || die "TELEGRAM_CHAT_ID is not set.
Message @userinfobot on Telegram to get your ID, then run
scripts/install-telegram-sender.sh, or export TELEGRAM_CHAT_ID yourself."

[ -d "$WATCH_DIR" ] || die "watch folder not found: $WATCH_DIR"

mkdir -p "$STATE_DIR" || die "cannot create state directory: $STATE_DIR"
# One state file per watched folder, so watching two folders doesn't crosstalk.
STATE_FILE="$STATE_DIR/sent-$(printf '%s' "$WATCH_DIR" | tr -c 'a-zA-Z0-9' '-').txt"

find_args=()
first=1
for ext in $VIDEO_EXTENSIONS; do
    if [ $first -eq 1 ]; then find_args+=( -iname "*.${ext}" ); first=0
    else find_args+=( -o -iname "*.${ext}" ); fi
done

file_size() {
    local n
    n="$(stat -c '%s' "$1" 2>/dev/null)"
    case "$n" in ''|*[!0-9]*) ;; *) printf '%s\n' "$n"; return 0 ;; esac
    n="$(stat -f '%z' "$1" 2>/dev/null)"
    case "$n" in ''|*[!0-9]*) return 1 ;; *) printf '%s\n' "$n"; return 0 ;; esac
}

file_mtime() {
    local m
    m="$(stat -c '%Y' "$1" 2>/dev/null)"
    case "$m" in ''|*[!0-9]*) ;; *) printf '%s\n' "$m"; return 0 ;; esac
    m="$(stat -f '%m' "$1" 2>/dev/null)"
    case "$m" in ''|*[!0-9]*) return 1 ;; *) printf '%s\n' "$m"; return 0 ;; esac
}

# Emit every video in the watch folder, NUL-delimited.
list_videos() {
    find "$WATCH_DIR" -type f \( "${find_args[@]}" \) -print0 2>/dev/null
}

already_sent() {
    [ -f "$STATE_FILE" ] || return 1
    grep -Fqx -- "$1" "$STATE_FILE"
}

mark_sent() { printf '%s\n' "$1" >> "$STATE_FILE"; }

# A file the agent is still writing would upload as a truncated video. Only
# treat it as finished once its size holds steady across two readings.
is_stable() {
    local a b
    a="$(file_size "$1")" || return 1
    sleep 2
    b="$(file_size "$1")" || return 1
    [ "$a" = "$b" ]
}

send_video() {
    local path="$1" name size response
    name="$(basename "$path")"

    size="$(file_size "$path")" || { log "skipping $name (cannot stat)"; return 1; }

    if [ "$size" -gt "$MAX_BYTES" ]; then
        log "skipping $name — $((size / 1024 / 1024)) MB exceeds Telegram's 50 MB bot limit."
        log "  compress first, e.g.: ffmpeg -i \"$path\" -vcodec libx264 -crf 28 \"${path%.*}-small.mp4\""
        return 1
    fi

    if [ $DRY_RUN -eq 1 ]; then
        log "dry run: would send $name ($((size / 1024)) KB)"
        return 0
    fi

    if ! is_stable "$path"; then
        log "$name is still being written, leaving it for the next pass"
        return 1
    fi

    log "sending $name ($((size / 1024)) KB)..."
    response="$(curl -sS --max-time 300 \
        -F chat_id="${TELEGRAM_CHAT_ID}" \
        -F supports_streaming=true \
        -F caption="$name" \
        -F video=@"$path" \
        "${API}/sendVideo" 2>&1)"

    case "$response" in
        *'"ok":true'*)
            log "sent $name"
            return 0 ;;
        *)
            log "FAILED to send $name"
            printf '  %s\n' "$response" >&2
            return 1 ;;
    esac
}

# One pass over the folder. Sends anything not yet recorded as sent.
scan_once() {
    local seeding=0
    if [ ! -f "$STATE_FILE" ] && [ $SEND_BACKLOG -eq 0 ]; then
        seeding=1
        : > "$STATE_FILE"
    fi

    local found=0 sent=0
    while IFS= read -r -d '' video; do
        case "$(basename "$video")" in ._*|.DS_Store) continue ;; esac
        found=$((found + 1))
        already_sent "$video" && continue

        if [ $seeding -eq 1 ]; then
            mark_sent "$video"
            continue
        fi

        if send_video "$video"; then
            [ $DRY_RUN -eq 1 ] || mark_sent "$video"
            sent=$((sent + 1))
        fi
    done < <(list_videos)

    if [ $seeding -eq 1 ]; then
        log "first run: found $found existing video(s), recorded without sending."
        log "only exports created from now on will be sent. (--send-backlog overrides.)"
    fi
    return 0
}

# Send the newest video in the folder, sent before or not.
send_latest() {
    local newest="" newest_mtime=0 mtime
    while IFS= read -r -d '' video; do
        case "$(basename "$video")" in ._*|.DS_Store) continue ;; esac
        mtime="$(file_mtime "$video")" || continue
        if [ "$mtime" -gt "$newest_mtime" ]; then
            newest_mtime="$mtime"
            newest="$video"
        fi
    done < <(list_videos)

    [ -n "$newest" ] || die "no videos found in $WATCH_DIR"
    log "newest export: $newest"
    if send_video "$newest"; then
        [ $DRY_RUN -eq 1 ] || { already_sent "$newest" || mark_sent "$newest"; }
        exit 0
    fi
    exit 1
}

case "$MODE" in
    latest) send_latest ;;
    once)   scan_once; exit 0 ;;
    watch)
        log "watching $WATCH_DIR every ${INTERVAL}s — Ctrl-C to stop"
        while :; do
            scan_once
            sleep "$INTERVAL"
        done ;;
esac
