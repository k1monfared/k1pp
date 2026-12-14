#!/usr/bin/env bash
# Checks that the Compose and the views versions of About and Support say what tokens/support.json says.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

JSON="$K1PP_ROOT/tokens/support.json"
FILES=("$K1PP_ROOT/android/compose/K1Settings.kt" "$K1PP_ROOT/android/views/K1Settings.java")

every_link_name_blurb_and_url_is_in_both() {
    local f field value
    for f in "${FILES[@]}"; do
        for field in name blurb url; do
            while IFS= read -r value; do
                grep -qF -- "\"$value\"" "$f" || { echo "$f is missing $field: $value"; return 1; }
            done < <(python3 -c 'import json,sys; [print(l[sys.argv[2]]) for l in json.load(open(sys.argv[1]))["support"]["links"]]' "$JSON" "$field")
        done
    done
}

the_intro_and_labels_are_in_both() {
    local f
    for f in "${FILES[@]}"; do
        python3 - "$JSON" "$f" <<'PY'
import json, re, sys
data = json.load(open(sys.argv[1]))
# Join string literals that a long sentence was split across, "a " + "b" becomes "a b".
code = re.sub(r'"\s*\+\s*"', '', open(sys.argv[2]).read())
intro = data["support"]["intro"].split("}", 1)[1].strip()
for want in [intro, data["about"]["source"], data["about"]["issues"], "About", "Support "]:
    if '"' + want not in code and want not in code:
        sys.exit("%s is missing: %s" % (sys.argv[2], want))
PY
    done
}

the_links_are_https() {
    python3 -c 'import json,sys; sys.exit(0 if all(l["url"].startswith("https://") for l in json.load(open(sys.argv[1]))["support"]["links"]) else 1)' "$JSON" \
        || { echo "a support link is not https"; return 1; }
}

for t in every_link_name_blurb_and_url_is_in_both the_intro_and_labels_are_in_both the_links_are_https; do run_test "$t"; done
finish
