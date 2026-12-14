#!/usr/bin/env bash
# End to end dry run on a throwaway app: keys.sh create, sync.sh, release.sh without --publish.
# Uses fakes for pass, gradlew, apksigner and gh, and a temp keys dir. Touches no real key.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
SCRIPTS="$K1PP_ROOT/scripts"
REAL_GIT="$(command -v git)"

full_dry_run_on_throwaway_app() {
    export K1_KEYS_DIR="$T/keys"
    export K1_CALLS="$T/calls.log"; : > "$K1_CALLS"
    mkdir -p "$T/bin"
    cat > "$T/bin/pass" <<'FAKE'
#!/usr/bin/env bash
case "$1" in show|generate) echo "throwaway-e2e-password" ;; *) exit 1 ;; esac
FAKE
    cat > "$T/bin/gh" <<'FAKE'
#!/usr/bin/env bash
echo "gh $*" >> "$K1_CALLS"
FAKE
    cat > "$T/bin/apksigner" <<'FAKE'
#!/usr/bin/env bash
echo "apksigner $*" >> "$K1_CALLS"
echo "Signer #1 certificate SHA-256 digest: $FAKE_DIGEST"
FAKE
    cat > "$T/bin/git" <<FAKE
#!/usr/bin/env bash
if [ "\$1" = push ]; then echo "git \$*" >> "\$K1_CALLS"; exit 0; fi
exec "$REAL_GIT" "\$@"
FAKE
    chmod +x "$T/bin/"*
    export K1_PASS="$T/bin/pass"
    export PATH="$T/bin:$PATH"

    # 1. key
    "$SCRIPTS/keys.sh" create e2eapp >/dev/null
    FP="$("$SCRIPTS/keys.sh" fingerprint e2eapp)"
    export FAKE_DIGEST="$FP"

    # 2. tiny app repo with a fake gradle build
    APP="$T/app"
    mkdir -p "$APP/app" "$APP/fastlane/metadata/android/en-US/changelogs"
    printf 'versionCode 1\nversionName "0.1.0"\n' > "$APP/app/build.gradle"
    echo 'First throwaway release.' > "$APP/fastlane/metadata/android/en-US/changelogs/1.txt"
    printf 'build/\n' > "$APP/.gitignore"
    cat > "$APP/gradlew" <<'FAKE'
#!/usr/bin/env bash
mkdir -p app/build/outputs/apk/release
echo "apk for ${K1_KEY_ALIAS:-?}" > app/build/outputs/apk/release/e2e-release.apk
FAKE
    chmod +x "$APP/gradlew"
    cat > "$APP/k1pp.app.env" <<EOF
APP=e2eapp
NAME=E2E
REPO=k1monfared/e2eapp
GRADLE_DIR=.
GRADLE_TASK=assembleRelease
APK_GLOB='app/build/outputs/apk/release/*.apk'
VERSION_FILE=app/build.gradle
EXPECTED_SHA256=$FP
EOF

    # 3. sync the committed kit into the app
    "$SCRIPTS/sync.sh" "$APP" >/dev/null
    assert_file "$APP/k1pp/playbook/playbook.log"
    "$SCRIPTS/sync.sh" "$APP" --check >/dev/null

    # 4. commit and run the dry run
    "$REAL_GIT" -C "$APP" init -q -b master
    "$REAL_GIT" -C "$APP" add -A
    "$REAL_GIT" -C "$APP" -c user.name=t -c user.email=t@t commit -qm init
    out="$(cd "$APP" && "$SCRIPTS/release.sh" 2>&1)"
    assert_contains "$out" "First throwaway release."
    assert_contains "$out" "dry run finished"
    ! grep -q '^gh ' "$K1_CALLS" || { echo "gh was called in a dry run"; return 1; }
    ! grep -q '^git push' "$K1_CALLS" || { echo "push in a dry run"; return 1; }
}

run_test full_dry_run_on_throwaway_app
finish
