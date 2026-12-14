#!/usr/bin/env bash
# Copies the kit (tokens, web, spec, playbook) from the committed kit HEAD into
# APP_REPO_DIR/k1pp/ and writes k1pp/VERSION with the kit's short commit.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FOLDERS=(tokens web spec playbook)

usage() {
    cat <<'USAGE'
Usage: sync.sh APP_REPO_DIR [--check] [--force]
  --check  copy nothing, exit 1 if the app's k1pp/ differs from the kit
  --force  overwrite even when k1pp/ has local edits
USAGE
}

die() { echo "sync.sh: $*" >&2; exit 1; }

[ "$#" -ge 1 ] || { usage >&2; exit 1; }
APP="$1"; shift
CHECK=0; FORCE=0
for a in "$@"; do
    case "$a" in
        --check) CHECK=1 ;;
        --force) FORCE=1 ;;
        *) usage >&2; exit 1 ;;
    esac
done
[ -d "$APP" ] || die "no such folder: $APP"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Export the folders of kit commit $1 into $2, plus a VERSION file.
export_kit() {
    local rev="$1" dest="$2" paths=() f
    mkdir -p "$dest"
    for f in "${FOLDERS[@]}"; do
        git -C "$KIT" cat-file -e "$rev:$f" 2>/dev/null && paths+=("$f")
    done
    [ "${#paths[@]}" -gt 0 ] && git -C "$KIT" archive "$rev" "${paths[@]}" | tar -x -C "$dest"
    git -C "$KIT" rev-parse --short "$rev" > "$dest/VERSION"
}

export_kit HEAD "$TMP/new"
DEST="$APP/k1pp"

if [ "$CHECK" -eq 1 ]; then
    [ -d "$DEST" ] || { echo "no $DEST yet, run sync.sh without --check"; exit 1; }
    if diff -r "$TMP/new" "$DEST"; then
        echo "k1pp in $APP is up to date"
        exit 0
    fi
    echo "k1pp in $APP differs from the kit" >&2
    exit 1
fi

if [ -d "$DEST" ] && [ "$FORCE" -eq 0 ]; then
    last="$(cat "$DEST/VERSION" 2>/dev/null || true)"
    if [ -n "$last" ] && git -C "$KIT" cat-file -e "$last^{commit}" 2>/dev/null; then
        export_kit "$last" "$TMP/old"
        if ! diff -r "$TMP/old" "$DEST" > "$TMP/edits.diff"; then
            echo "sync.sh: local edit(s) found in $DEST compared to the last synced kit ($last):" >&2
            cat "$TMP/edits.diff" >&2
            die "refusing to overwrite, use --force to discard them"
        fi
    else
        die "$DEST exists but its VERSION ('${last:-missing}') is not a known kit commit, so local edits cannot be ruled out, use --force to overwrite"
    fi
fi

mkdir -p "$DEST"
rsync -ac --delete "$TMP/new/" "$DEST/"
echo "synced kit $(cat "$DEST/VERSION") into $DEST"
