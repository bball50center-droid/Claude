#!/bin/bash
#
# One-time setup: make finished video exports arrive on your phone via Telegram,
# automatically, forever. Run this once on the Mac.
#
# It asks you two questions, checks the answers actually work by sending a test
# message, then installs a background service that starts itself whenever the
# Mac logs in and restarts itself if it ever stops.
#
#   ./install-telegram-sender.sh              # set it up
#   ./install-telegram-sender.sh --uninstall  # remove it

set -uo pipefail

LABEL="com.tiktok-agents.telegram-sender"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
CONFIG_DIR="$HOME/.config/tiktok-agents"
CONFIG_FILE="$CONFIG_DIR/config"
LOG_DIR="$HOME/Library/Logs/tiktok-agents"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SENDER="$SCRIPT_DIR/telegram-send-new-exports.sh"
DEFAULT_WATCH_DIR="$HOME/Documents/tiktok-agents/media"

bold()  { printf '\033[1m%s\033[0m\n' "$1"; }
ok()    { printf '  ✅ %s\n' "$1"; }
warn()  { printf '  ⚠️  %s\n' "$1"; }
fail()  { printf '  ❌ %s\n' "$1" >&2; }
die()   { fail "$1"; exit 1; }

uninstall() {
    bold "Removing the Telegram sender..."
    if [ -f "$PLIST" ]; then
        launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null \
            || launchctl unload "$PLIST" 2>/dev/null
        rm -f "$PLIST"
        ok "background service removed"
    else
        ok "no background service was installed"
    fi
    printf '\nYour saved token is still at %s\n' "$CONFIG_FILE"
    printf 'Delete it yourself if you want it gone:\n  rm %s\n' "$CONFIG_FILE"
    exit 0
}

[ "${1:-}" = "--uninstall" ] && uninstall
[ $# -eq 0 ] || die "unknown option: $1 (use --uninstall, or no options to set up)"

[ "$(uname)" = "Darwin" ] || die "This installer is for macOS. You are on $(uname)."
[ -x "$SENDER" ] || die "cannot find telegram-send-new-exports.sh next to this script"

printf '\n'
bold "Setting up automatic video delivery to Telegram"
printf '\nTwo questions, then it runs by itself from now on.\n\n'

# ---------------------------------------------------------------- token
bold "STEP 1 of 2 — your bot token"
cat <<'EOF'

  On your phone, open Telegram and message @BotFather:
    1. Send:  /mybots
    2. Tap your "Video Editor" bot
    3. Tap "API Token"
    4. Copy the long line it shows you

  It looks like:  123456789:AAF-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxx

EOF
printf 'Paste the token here: '
read -r TOKEN
TOKEN="$(printf '%s' "$TOKEN" | tr -d '[:space:]')"
[ -n "$TOKEN" ] || die "no token entered"

printf '\n  Checking that token...\n'
API="https://api.telegram.org/bot${TOKEN}"
me="$(curl -sS --max-time 30 "${API}/getMe" 2>&1)"
case "$me" in
    *'"ok":true'*)
        botname="$(printf '%s' "$me" | tr ',' '\n' | grep '"username"' | head -1 | sed 's/.*"username":"\([^"]*\)".*/\1/')"
        ok "token works — connected to @${botname:-your bot}" ;;
    *'"ok":false'*) die "Telegram rejected that token. Check you copied all of it." ;;
    *) die "Could not reach Telegram: $me" ;;
esac

# ---------------------------------------------------------------- chat id
printf '\n'
bold "STEP 2 of 2 — your Telegram ID"
cat <<'EOF'

  This is the number that tells the bot who to send videos to.

    1. In Telegram, search for:  @userinfobot
    2. Tap it, then tap START
    3. It replies instantly with "Id: 123456789"
    4. Copy just that number

EOF
printf 'Paste your ID here: '
read -r CHAT_ID
CHAT_ID="$(printf '%s' "$CHAT_ID" | tr -d '[:space:]')"
[ -n "$CHAT_ID" ] || die "no ID entered"
case "$CHAT_ID" in
    ''|*[!0-9-]*) die "that does not look like a numeric ID: $CHAT_ID" ;;
esac

printf '\n  Sending you a test message...\n'
resp="$(curl -sS --max-time 30 \
    -F chat_id="$CHAT_ID" \
    -F text="✅ Setup worked. Your finished videos will arrive here automatically from now on." \
    "${API}/sendMessage" 2>&1)"
case "$resp" in
    *'"ok":true'*) ok "test message sent — check Telegram, you should see it now" ;;
    *'chat not found'*) die "Chat not found. Make sure you have messaged your bot at least once, and that the ID is yours." ;;
    *) die "Could not send the test message: $resp" ;;
esac

# ---------------------------------------------------------------- watch folder
printf '\n'
WATCH_DIR="$DEFAULT_WATCH_DIR"
if [ -d "$WATCH_DIR" ]; then
    ok "found your videos folder: $WATCH_DIR"
else
    warn "expected videos folder not found: $WATCH_DIR"
    printf '\n  Type the full path to the folder your editor saves videos into,\n'
    printf '  or press Enter to use the default anyway: '
    read -r typed
    [ -n "$typed" ] && WATCH_DIR="$typed"
fi

# ---------------------------------------------------------------- save config
umask 077
mkdir -p "$CONFIG_DIR" "$LOG_DIR" || die "could not create $CONFIG_DIR"
cat > "$CONFIG_FILE" <<EOF
# Written by install-telegram-sender.sh
# This file holds a secret. Keep it private.
TELEGRAM_BOT_TOKEN=$TOKEN
TELEGRAM_CHAT_ID=$CHAT_ID
WATCH_DIR=$WATCH_DIR
EOF
chmod 600 "$CONFIG_FILE"
ok "settings saved to $CONFIG_FILE (readable only by you)"

# ---------------------------------------------------------------- service
mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${SENDER}</string>
        <string>--interval</string>
        <string>30</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>${LOG_DIR}/sender.log</string>
    <key>StandardErrorPath</key>
    <string>${LOG_DIR}/sender.log</string>
</dict>
</plist>
EOF

# Replace any previous copy, then start it.
launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null \
    || launchctl unload "$PLIST" 2>/dev/null
if launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null \
    || launchctl load "$PLIST" 2>/dev/null; then
    ok "background service installed and started"
else
    die "could not start the background service. See $LOG_DIR/sender.log"
fi

sleep 2
if launchctl list 2>/dev/null | grep -q "$LABEL"; then
    ok "confirmed running"
else
    warn "service installed but not showing as running yet — check $LOG_DIR/sender.log"
fi

# ---------------------------------------------------------------- done
printf '\n'
bold "All set."
cat <<EOF

  From now on, every video your editor finishes arrives in Telegram
  within about 30 seconds. You do not need to run anything, and it
  restarts itself when the Mac reboots.

  Watching:  $WATCH_DIR
  Log file:  $LOG_DIR/sender.log

  To get the most recent video right now:
    $SENDER --latest

  To turn all of this off later:
    $0 --uninstall

  One thing to check: the Mac has to be awake to send. In System Settings
  → Energy (or Battery), set it to never sleep, or videos will queue up
  until it wakes.

EOF
