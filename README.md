# Claude

## scripts/copy-latest-export-to-icloud.sh

Copies the newest video export from `~/Documents/tiktok-agents` into iCloud Drive.
Run it on the Mac where those folders live:

```bash
./scripts/copy-latest-export-to-icloud.sh            # copy the newest export
./scripts/copy-latest-export-to-icloud.sh --dry-run  # show what it would copy
./scripts/copy-latest-export-to-icloud.sh --help     # all options
```

It searches the source tree recursively for `.mp4`, `.mov`, `.m4v`, `.avi`,
`.mkv`, and `.webm` files, picks the most recently modified one, and prints the
resulting filename as its last line. An existing file of the same name at the
destination is never overwritten unless you pass `--force`: an identical file is
left alone, and a differing one gets a `-1` suffix. Use `--source` / `--dest` if
your folders are somewhere else.

## scripts/telegram-send-new-exports.sh

Watches the Video Editor agent's output folder and sends each new export to
Telegram. Run it on the Mac, alongside the bot:

```bash
export TELEGRAM_BOT_TOKEN='123456:ABC...'   # from @BotFather
./scripts/telegram-send-new-exports.sh --whoami   # prints your chat id
export TELEGRAM_CHAT_ID='987654321'
./scripts/telegram-send-new-exports.sh            # watch and send
```

The editing agent needs no new permissions and never sees the bot token. It
keeps writing exports exactly where it already writes them; this separate
process — run by you, holding the credentials — does the sending.

`--latest` sends the newest export right now and exits. `--once` scans a single
time. `--dry-run` reports without sending. On first run the script records the
existing files without sending them, so starting the watcher doesn't dump your
back catalogue into the chat; `--send-backlog` overrides that.
