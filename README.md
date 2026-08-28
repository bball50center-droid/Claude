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
