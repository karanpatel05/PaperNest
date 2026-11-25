#!/usr/bin/env bash
# Lists build caches whose checkout no longer exists. With --delete, it also
# removes them.
#
# scripts/env.sh gives every checkout its own scratch folder,
# build-<hash of the checkout path>, under ~/Library/Caches/PaperNest. When a
# throwaway copy made for verification is deleted, its 1-2.5 GB folder stays
# behind. Nothing can reuse it, because the hash names a path that is gone.
# Xcode derived-data folders made there with -derivedDataPath also record
# the project they were built from.
#
# A folder is removed only when all of these hold:
# - it is a direct child of the cache root;
# - it records the checkout it was built from, in SwiftPM's manifest.pif or
#   in Xcode's info.plist (WorkspacePath), and that checkout no longer exists;
# - nothing in it changed in the last PRUNE_MIN_AGE minutes (default 60), so
#   a build that is still running is left alone.
# Nothing else is ever touched: checkouts, test results, logs, or folders
# that record no checkout.
#
# Usage: scripts/prune-caches.sh            # list only
#        scripts/prune-caches.sh --delete   # remove what it lists
# PAPERNEST_CACHE_ROOT overrides the cache root.
set -euo pipefail

ROOT="${PAPERNEST_CACHE_ROOT:-$HOME/Library/Caches/PaperNest}"
MIN_AGE="${PRUNE_MIN_AGE:-60}"
DELETE=0
case "${1:-}" in
    "") ;;
    --delete) DELETE=1 ;;
    *) echo "usage: $0 [--delete]" >&2; exit 2 ;;
esac

case "$ROOT" in
    /*) ;;
    *) echo "cache root must be an absolute path: $ROOT" >&2; exit 2 ;;
esac
if [ ! -d "$ROOT" ]; then
    echo "No cache folder at $ROOT; nothing to prune."
    exit 0
fi
case "$MIN_AGE" in
    ''|*[!0-9]*) echo "PRUNE_MIN_AGE must be a whole number of minutes: $MIN_AGE" >&2; exit 2 ;;
esac

# The checkout a folder was built from, or nothing if it records none.
recorded_checkout() {
    local dir="$1" plist workspace
    if [ -f "$dir/manifest.pif" ]; then
        # The root package's manifest; dependencies' manifests live inside $dir.
        # `|| true`: under pipefail a manifest with no match must not end the script.
        { grep -aoE '"/[^"]*/Package\.swift"' "$dir/manifest.pif" || true; } \
            | tr -d '"' | { grep -vF "$dir/" || true; } | sed -n '1s#/Package\.swift$##p'
        return 0
    fi
    for plist in "$dir/info.plist" "$dir/xcodeproj/info.plist"; do
        [ -f "$plist" ] || continue
        workspace="$(plutil -extract WorkspacePath raw -o - "$plist" 2>/dev/null || true)"
        if [ -n "$workspace" ]; then
            dirname "$workspace"
            return 0
        fi
    done
}

total_kb=0
count=0
for dir in "$ROOT"/*/; do
    dir="${dir%/}"
    [ -d "$dir" ] || continue
    [ -L "$dir" ] && continue
    name="${dir##*/}"

    checkout="$(recorded_checkout "$dir")"
    [ -n "$checkout" ] || continue
    [ -e "$checkout" ] && continue

    if [ -n "$(find "$dir" -mmin "-$MIN_AGE" -print -quit 2>/dev/null || true)" ]; then
        echo "busy     $name (changed in the last $MIN_AGE min; built from $checkout)"
        continue
    fi

    kb="$(du -sk "$dir" | cut -f1)"
    size="$(du -sh "$dir" | cut -f1 | tr -d ' ')"
    total_kb=$((total_kb + kb))
    count=$((count + 1))
    if [ "$DELETE" -eq 1 ]; then
        rm -rf -- "$dir"
        echo "removed  $size  $name (built from $checkout, gone)"
    else
        echo "orphan   $size  $name (built from $checkout, gone)"
    fi
done

total="$(awk "BEGIN { kb = $total_kb; if (kb >= 1048576) printf \"%.1f GB\", kb / 1048576; else printf \"%.0f MB\", kb / 1024 }")"
folders="folders"
[ "$count" -eq 1 ] && folders="folder"
if [ "$count" -eq 0 ]; then
    echo "No orphaned build caches in $ROOT."
elif [ "$DELETE" -eq 1 ]; then
    echo "Removed $count $folders, $total."
else
    echo "$count orphaned $folders, $total. Run with --delete to remove them."
fi
