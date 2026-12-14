#!/usr/bin/env bash
# Tests for scripts/sync.sh against a temp kit repo and a temp app repo.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

# Build a small kit git repo in $T/kit with the real sync.sh, and an empty app in $T/app.
setup() {
    KIT="$T/kit"; APP="$T/app"
    mkdir -p "$KIT/scripts" "$KIT/tokens" "$KIT/web" "$KIT/spec" "$KIT/playbook" "$APP"
    cp "$K1PP_ROOT/scripts/sync.sh" "$KIT/scripts/sync.sh"
    echo '{"accent":"#123456"}' > "$KIT/tokens/colors.json"
    echo 'body{}' > "$KIT/web/k1.css"
    echo 'settings' > "$KIT/spec/settings.log"
    echo 'play' > "$KIT/playbook/playbook.log"
    git -C "$KIT" init -q -b master
    git -C "$KIT" add -A
    git -C "$KIT" -c user.name=t -c user.email=t@t commit -qm init
    SYNC="$KIT/scripts/sync.sh"
}

kit_commit() {
    git -C "$KIT" add -A
    git -C "$KIT" -c user.name=t -c user.email=t@t commit -qm change
}

copies_folders_and_writes_version() {
    setup
    "$SYNC" "$APP" >/dev/null
    assert_file "$APP/k1pp/tokens/colors.json"
    assert_file "$APP/k1pp/web/k1.css"
    assert_file "$APP/k1pp/spec/settings.log"
    assert_file "$APP/k1pp/playbook/playbook.log"
    assert_eq "$(cat "$APP/k1pp/VERSION")" "$(git -C "$KIT" rev-parse --short HEAD)"
    [ ! -e "$APP/k1pp/scripts" ] || { echo "scripts must not be copied"; return 1; }
}

check_passes_when_equal() {
    setup
    "$SYNC" "$APP" >/dev/null
    "$SYNC" "$APP" --check >/dev/null
}

check_fails_when_different() {
    setup
    "$SYNC" "$APP" >/dev/null
    echo 'newer' > "$KIT/spec/new.log"; kit_commit
    if "$SYNC" "$APP" --check >/dev/null 2>&1; then echo "check passed on a stale copy"; return 1; fi
    # check must not copy anything
    [ ! -e "$APP/k1pp/spec/new.log" ] || { echo "check copied files"; return 1; }
}

refuses_local_edits_without_force() {
    setup
    "$SYNC" "$APP" >/dev/null
    echo 'local edit' >> "$APP/k1pp/spec/settings.log"
    echo 'newer' > "$KIT/spec/new.log"; kit_commit
    if out="$("$SYNC" "$APP" 2>&1)"; then echo "sync overwrote local edits"; return 1; fi
    assert_contains "$out" "local edit"
    assert_contains "$out" "--force"
    grep -q 'local edit' "$APP/k1pp/spec/settings.log" || { echo "edit was lost"; return 1; }
}

force_overwrites_local_edits() {
    setup
    "$SYNC" "$APP" >/dev/null
    echo 'local edit' >> "$APP/k1pp/spec/settings.log"
    echo 'junk' > "$APP/k1pp/spec/stray.log"
    echo 'newer' > "$KIT/spec/new.log"; kit_commit
    "$SYNC" "$APP" --force >/dev/null
    ! grep -q 'local edit' "$APP/k1pp/spec/settings.log" || { echo "edit survived force"; return 1; }
    [ ! -e "$APP/k1pp/spec/stray.log" ] || { echo "stray file survived"; return 1; }
    assert_file "$APP/k1pp/spec/new.log"
    "$SYNC" "$APP" --check >/dev/null
}

resync_after_kit_change_without_edits() {
    setup
    "$SYNC" "$APP" >/dev/null
    echo 'newer' > "$KIT/spec/new.log"; kit_commit
    "$SYNC" "$APP" >/dev/null
    assert_file "$APP/k1pp/spec/new.log"
    assert_eq "$(cat "$APP/k1pp/VERSION")" "$(git -C "$KIT" rev-parse --short HEAD)"
}

web_to_also_copies_web_files_for_pages() {
    setup
    "$SYNC" "$APP" --web-to docs/k1 >/dev/null
    assert_file "$APP/docs/k1/k1.css"
    assert_file "$APP/k1pp/web/k1.css"
    "$SYNC" "$APP" --web-to docs/k1 --check >/dev/null
}

web_to_check_fails_when_page_copy_differs() {
    setup
    "$SYNC" "$APP" --web-to docs/k1 >/dev/null
    echo 'edited' >> "$APP/docs/k1/k1.css"
    if "$SYNC" "$APP" --web-to docs/k1 --check >/dev/null 2>&1; then echo "check missed a changed page copy"; return 1; fi
}

web_to_refuses_path_outside_the_app() {
    setup
    if "$SYNC" "$APP" --web-to ../elsewhere >/dev/null 2>&1; then echo "accepted a path outside the app"; return 1; fi
}

usage_on_no_arguments() {
    setup
    out="$("$SYNC" 2>&1)" && { echo "expected non-zero"; return 1; }
    assert_contains "$out" "Usage"
}

for t in copies_folders_and_writes_version check_passes_when_equal check_fails_when_different \
    refuses_local_edits_without_force force_overwrites_local_edits \
    resync_after_kit_change_without_edits usage_on_no_arguments \
    web_to_also_copies_web_files_for_pages web_to_check_fails_when_page_copy_differs \
    web_to_refuses_path_outside_the_app; do
    run_test "$t"
done
finish
