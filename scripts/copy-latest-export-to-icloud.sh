#!/bin/bash
#
# Copy the newest video export out of ~/Documents/tiktok-agents into iCloud Drive.
#
# Run this on the Mac where those folders actually live.
#
# Usage:
#   ./copy-latest-export-to-icloud.sh [options]
#
# Options:
#   -s, --source DIR   Source directory (default: ~/Documents/tiktok-agents)
#   -d, --dest DIR     Destination directory (default: iCloud Drive root)
#   -n, --dry-run      Show what would be copied, copy nothing
#   -f, --force        Overwrite an existing file at the destination
#   -h, --help         Show this help
#
# Exits non-zero if the source is missing, no video is found, or the copy fails.

set -uo pipefail

SOURCE_DIR="$HOME/Documents/tiktok-agents"
DEST_DIR="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
DRY_RUN=0
FORCE=0

# Extensions we consider a "video export". Matched case-insensitively.
VIDEO_EXTENSIONS="mp4 mov m4v avi mkv webm"

die() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}

usage() {
    cat <<EOF
Copy the newest video export out of ~/Documents/tiktok-agents into iCloud Drive.

Usage: $(basename "$0") [options]

  -s, --source DIR   Source directory (default: ~/Documents/tiktok-agents)
  -d, --dest DIR     Destination directory (default: iCloud Drive root)
  -n, --dry-run      Show what would be copied, copy nothing
  -f, --force        Overwrite an existing file at the destination
  -h, --help         Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -s|--source)
            [ $# -ge 2 ] || die "$1 requires a directory"
            SOURCE_DIR="$2"; shift 2 ;;
        -d|--dest)
            [ $# -ge 2 ] || die "$1 requires a directory"
            DEST_DIR="$2"; shift 2 ;;
        -n|--dry-run) DRY_RUN=1; shift ;;
        -f|--force)   FORCE=1;   shift ;;
        -h|--help)    usage; exit 0 ;;
        *) die "unknown option: $1 (try --help)" ;;
    esac
done

[ -d "$SOURCE_DIR" ] || die "source directory not found: $SOURCE_DIR"

# Build the case-insensitive -iname filter for find.
find_args=()
first=1
for ext in $VIDEO_EXTENSIONS; do
    if [ $first -eq 1 ]; then
        find_args+=( -iname "*.${ext}" )
        first=0
    else
        find_args+=( -o -iname "*.${ext}" )
    fi
done

# mtime of a file, as a Unix timestamp. Tries GNU stat then BSD stat (macOS),
# validating that the result is actually a number: GNU's -f flag means
# "filesystem status" and exits 0 while printing something quite different.
file_mtime() {
    local m
    m="$(stat -c '%Y' "$1" 2>/dev/null)"
    case "$m" in
        ''|*[!0-9]*) ;;
        *) printf '%s\n' "$m"; return 0 ;;
    esac
    m="$(stat -f '%m' "$1" 2>/dev/null)"
    case "$m" in
        ''|*[!0-9]*) return 1 ;;
        *) printf '%s\n' "$m"; return 0 ;;
    esac
}

# Walk the tree and keep the single newest match. A NUL-delimited read keeps
# spaces and newlines in filenames intact.
newest_file=""
newest_mtime=0
while IFS= read -r -d '' candidate; do
    # Skip macOS resource forks and Finder cruft.
    case "$(basename "$candidate")" in
        ._*|.DS_Store) continue ;;
    esac
    mtime="$(file_mtime "$candidate")"
    [ -n "$mtime" ] || continue
    if [ "$mtime" -gt "$newest_mtime" ]; then
        newest_mtime="$mtime"
        newest_file="$candidate"
    fi
done < <(find "$SOURCE_DIR" -type f \( "${find_args[@]}" \) -print0 2>/dev/null)

[ -n "$newest_file" ] || die "no video files found under $SOURCE_DIR"

filename="$(basename "$newest_file")"

printf 'newest export: %s\n' "$newest_file"
printf 'modified:      %s\n' "$(date -r "$newest_mtime" 2>/dev/null || date -d "@$newest_mtime" 2>/dev/null)"

if [ ! -d "$DEST_DIR" ]; then
    die "destination not found: $DEST_DIR
iCloud Drive may be disabled, or the folder lives elsewhere. Pass --dest to point at it."
fi

target="$DEST_DIR/$filename"

# Never clobber silently. Same name at the destination means either an
# identical file (nothing to do) or a different one (pick a free name).
if [ -e "$target" ] && [ $FORCE -eq 0 ]; then
    if cmp -s "$newest_file" "$target"; then
        printf 'already in iCloud Drive, unchanged: %s\n' "$filename"
        exit 0
    fi
    stem="${filename%.*}"
    ext="${filename##*.}"
    [ "$stem" = "$filename" ] && ext=""
    n=1
    while :; do
        if [ -n "$ext" ]; then
            candidate_name="${stem}-${n}.${ext}"
        else
            candidate_name="${stem}-${n}"
        fi
        [ -e "$DEST_DIR/$candidate_name" ] || break
        n=$((n + 1))
    done
    printf 'note: %s already exists with different contents; using %s\n' "$filename" "$candidate_name"
    filename="$candidate_name"
    target="$DEST_DIR/$filename"
fi

if [ $DRY_RUN -eq 1 ]; then
    printf 'dry run: would copy to %s\n' "$target"
    exit 0
fi

cp -p "$newest_file" "$target" || die "copy failed"

printf 'copied to:     %s\n' "$target"
printf '\n%s\n' "$filename"
