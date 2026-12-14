#!/usr/bin/env bash
# Checks that every color in tokens/colors.json also appears in web/k1.css, so the two never drift.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

css_has_every_token_color() {
    local colors missing=""
    colors="$(grep -oE '#[0-9a-fA-F]{6}' "$K1PP_ROOT/tokens/colors.json" | sort -u)"
    for c in $colors; do
        grep -qi -- "$c" "$K1PP_ROOT/web/k1.css" || missing="$missing $c"
    done
    # The signal colors belong to the app pages, not to the shared css, so they are allowed to be missing.
    for s in $(grep -A3 '"signal"' "$K1PP_ROOT/tokens/colors.json" | grep -oE '#[0-9a-fA-F]{6}'); do
        missing="${missing//$s/}"
    done
    [ -z "${missing// /}" ] || { echo "colors in tokens but not in k1.css:$missing"; return 1; }
}

css_has_no_stray_hex_colors() {
    local c
    for c in $(grep -oE '#[0-9a-fA-F]{6}' "$K1PP_ROOT/web/k1.css" | sort -u); do
        grep -qi -- "$c" "$K1PP_ROOT/tokens/colors.json" || { echo "k1.css uses $c which is not a token"; return 1; }
    done
}

for t in css_has_every_token_color css_has_no_stray_hex_colors; do run_test "$t"; done
finish
