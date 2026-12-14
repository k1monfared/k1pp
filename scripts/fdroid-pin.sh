#!/usr/bin/env bash
# Adds AllowedAPKSigningKeys to an F-Droid recipe from the app's release key, once.
# Usage: fdroid-pin.sh RECIPE.yml APP
# F-Droid needs this line for any recipe that has Binaries (a reproducible build check against the
# signed GitHub release). It refuses to change a pin that is already there.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ "$#" -eq 2 ] || { echo "Usage: fdroid-pin.sh RECIPE.yml APP" >&2; exit 1; }
recipe="$1"; app="$2"
[ -f "$recipe" ] || { echo "fdroid-pin.sh: no such file: $recipe" >&2; exit 1; }
fp="$("$HERE/keys.sh" fingerprint "$app")" || exit 1
if grep -q '^AllowedAPKSigningKeys:' "$recipe"; then
    current="$(sed -n 's/^AllowedAPKSigningKeys:[[:space:]]*//p' "$recipe" | head -n1)"
    [ "$current" = "$fp" ] && { echo "$recipe already pins this key"; exit 0; }
    echo "fdroid-pin.sh: $recipe already pins a different key ($current), refusing to change it" >&2
    exit 1
fi
# The line goes above AutoUpdateMode, where F-Droid recipes keep it.
if ! grep -q '^AutoUpdateMode:' "$recipe"; then
    echo "fdroid-pin.sh: no AutoUpdateMode line to put the pin before" >&2
    exit 1
fi
tmp="$(mktemp)"
awk -v fp="$fp" '/^AutoUpdateMode:/ && !done { print "AllowedAPKSigningKeys: " fp; print ""; done=1 } { print }' "$recipe" > "$tmp"
cat "$tmp" > "$recipe"
rm -f "$tmp"
echo "pinned $fp in $recipe"
