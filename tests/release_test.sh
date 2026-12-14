#!/usr/bin/env bash
# Tests for scripts/release.sh against a stub app repo with fake gradlew, gh, apksigner and git push.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
RELEASE="$K1PP_ROOT/scripts/release.sh"
PW=throwaway-test-password
REAL_GIT="$(command -v git)"

setup() {
    export K1_KEYS_DIR="$T/keys"
    export K1_CALLS="$T/calls.log"; : > "$K1_CALLS"
    mkdir -p "$T/bin" "$K1_KEYS_DIR/demo"
    chmod 700 "$K1_KEYS_DIR" "$K1_KEYS_DIR/demo"
    PW="$PW" keytool -genkeypair -storetype PKCS12 -keystore "$K1_KEYS_DIR/demo/release.jks" -alias demo \
        -keyalg RSA -keysize 2048 -validity 100 -dname "CN=demo" -storepass:env PW -keypass:env PW >/dev/null 2>&1
    chmod 600 "$K1_KEYS_DIR/demo/release.jks"
    FP="$(PW="$PW" keytool -exportcert -keystore "$K1_KEYS_DIR/demo/release.jks" -alias demo -storepass:env PW | sha256sum | cut -d' ' -f1)"
    export FAKE_DIGEST="$FP"

    cat > "$T/bin/pass" <<FAKE
#!/usr/bin/env bash
[ "\$1" = show ] && echo "$PW"
exit 0
FAKE
    cat > "$T/bin/gh" <<'FAKE'
#!/usr/bin/env bash
echo "gh $*" >> "$K1_CALLS"
FAKE
    cat > "$T/bin/apksigner" <<'FAKE'
#!/usr/bin/env bash
echo "apksigner $*" >> "$K1_CALLS"
echo "Signer #1 certificate DN: CN=demo"
case "$*" in
    *addon*) d="${FAKE_DIGEST_ADDON:-$FAKE_DIGEST}" ;;
    *) d="$FAKE_DIGEST" ;;
esac
# Build tools 37 and later print "V2 Signer:" in place of "Signer #1".
if [ -n "${FAKE_SIGNER_V2:-}" ]; then echo "V2 Signer: certificate SHA-256 digest: $d"
else echo "Signer #1 certificate SHA-256 digest: $d"; fi
FAKE
    cat > "$T/bin/git" <<FAKE
#!/usr/bin/env bash
if [ "\$1" = push ]; then echo "git \$*" >> "\$K1_CALLS"; exit 0; fi
exec "$REAL_GIT" "\$@"
FAKE
    chmod +x "$T/bin/"*
    export K1_PASS="$T/bin/pass"
    export PATH="$T/bin:$PATH"

    APP="$T/app"
    mkdir -p "$APP/app" "$APP/fastlane/metadata/android/en-US/changelogs"
    echo 'FAKE APK BYTES' > "$T/prebuilt.apk"
    cat > "$APP/gradlew" <<'FAKE'
#!/usr/bin/env bash
echo "gradlew $*" >> "$K1_CALLS"
echo "build env: keystore=${K1_KEYSTORE:-unset} alias=${K1_KEY_ALIAS:-unset} password=$([ -n "${K1_KEYSTORE_PASSWORD:-}" ] && echo set || echo unset)" >> "$K1_CALLS"
mkdir -p app/build/outputs/apk/release
cp "$PREBUILT" app/build/outputs/apk/release/demo-release.apk
mkdir -p addon/build/outputs/apk/release
cp "$PREBUILT" addon/build/outputs/apk/release/demo-addon-release.apk
FAKE
    chmod +x "$APP/gradlew"
    export PREBUILT="$T/prebuilt.apk"
    printf 'android {\n  versionCode 7\n  versionName "1.2.3"\n}\n' > "$APP/app/build.gradle"
    echo 'Fixes for the demo release.' > "$APP/fastlane/metadata/android/en-US/changelogs/7.txt"
    printf 'build/\n' > "$APP/.gitignore"
    cat > "$APP/k1pp.app.env" <<EOF
APP=demo
NAME=Demo
REPO=k1monfared/demo
GRADLE_DIR=.
GRADLE_TASK=assembleRelease
APK_GLOB='app/build/outputs/apk/release/*.apk'
VERSION_FILE=app/build.gradle
EXPECTED_SHA256=$FP
EOF
    "$REAL_GIT" -C "$APP" init -q -b master
    "$REAL_GIT" -C "$APP" add -A
    "$REAL_GIT" -C "$APP" -c user.name=t -c user.email=t@t commit -qm init
}

run_release() { (cd "$APP" && "$RELEASE" "$@"); }

stops_on_dirty_tree() {
    setup
    echo change >> "$APP/app/build.gradle"
    if out="$(run_release 2>&1)"; then echo "released a dirty tree"; return 1; fi
    assert_contains "$out" "not clean"
    ! grep -q gradlew "$K1_CALLS" || { echo "built despite dirty tree"; return 1; }
}

stops_when_tag_exists() {
    setup
    "$REAL_GIT" -C "$APP" tag v1.2.3
    if out="$(run_release 2>&1)"; then echo "released over an existing tag"; return 1; fi
    assert_contains "$out" "v1.2.3 already exists"
    ! grep -q gradlew "$K1_CALLS" || { echo "built despite tag"; return 1; }
}

stops_on_fingerprint_mismatch() {
    setup
    # The keystore itself differs from EXPECTED_SHA256: stop before building.
    sed -i "s/^EXPECTED_SHA256=.*/EXPECTED_SHA256=$(printf 'b%.0s' {1..64})/" "$APP/k1pp.app.env"
    "$REAL_GIT" -C "$APP" -c user.name=t -c user.email=t@t commit -qam env
    if out="$(run_release --publish 2>&1)"; then echo "released with a wrong key"; return 1; fi
    assert_contains "$out" "fingerprint"
    ! grep -q '^gh ' "$K1_CALLS" || { echo "gh was called"; return 1; }
}

stops_on_apk_signed_with_other_key() {
    setup
    # The keystore matches but the APK carries a different signature.
    FAKE_DIGEST="$(printf 'c%.0s' {1..64})"
    export FAKE_DIGEST
    if out="$(run_release --publish 2>&1)"; then echo "published a wrongly signed APK"; return 1; fi
    assert_contains "$out" "fingerprint"
    ! grep -q '^gh ' "$K1_CALLS" || { echo "gh was called"; return 1; }
    ! grep -q '^git push' "$K1_CALLS" || { echo "pushed"; return 1; }
    [ -z "$("$REAL_GIT" -C "$APP" tag)" ] || { echo "tag was created"; return 1; }
}

dry_run_never_calls_gh() {
    setup
    out="$(run_release 2>&1)"
    assert_contains "$out" "Fixes for the demo release."
    assert_contains "$out" "dry run"
    grep -q 'build env: keystore='"$K1_KEYS_DIR"'/demo/release.jks alias=demo password=set' "$K1_CALLS"
    grep -q '^apksigner verify --print-certs' "$K1_CALLS"
    ! grep -q '^gh ' "$K1_CALLS" || { echo "gh was called"; return 1; }
    ! grep -q '^git push' "$K1_CALLS" || { echo "pushed"; return 1; }
    [ -z "$("$REAL_GIT" -C "$APP" tag)" ] || { echo "dry run made a tag"; return 1; }
    ! grep -q "$PW" <<<"$out" || { echo "password printed"; return 1; }
}

publish_calls_gh_release_create_with_apk() {
    setup
    run_release --publish >/dev/null 2>&1
    grep -q '^git push origin v1.2.3$' "$K1_CALLS" || { echo "no tag push"; cat "$K1_CALLS"; return 1; }
    ! grep -E '^git push' "$K1_CALLS" | grep -qvE 'push origin v1\.2\.3$' || { echo "pushed something else"; return 1; }
    line="$(grep '^gh release create' "$K1_CALLS")"
    assert_contains "$line" "v1.2.3"
    assert_contains "$line" "demo-release.apk"
    assert_contains "$line" ".sha256"
    assert_contains "$line" "k1monfared/demo"
    [ -n "$("$REAL_GIT" -C "$APP" tag)" ] || { echo "no tag"; return 1; }
}

with_addon() {
    echo "EXTRA_APK_GLOBS='addon/build/outputs/apk/release/*.apk'" >> "$APP/k1pp.app.env"
    "$REAL_GIT" -C "$APP" -c user.name=t -c user.email=t@t commit -qam addon
}

publish_attaches_the_extra_apk_too() {
    setup
    with_addon
    run_release --publish >/dev/null 2>&1
    line="$(grep '^gh release create' "$K1_CALLS")"
    assert_contains "$line" "demo-release.apk"
    assert_contains "$line" "demo-addon-release.apk"
    assert_contains "$line" "demo-addon-release.apk.sha256"
}

stops_when_the_extra_apk_has_another_key() {
    setup
    with_addon
    FAKE_DIGEST_ADDON="$(printf 'd%.0s' {1..64})"
    export FAKE_DIGEST_ADDON
    if out="$(run_release --publish 2>&1)"; then echo "published an add-on with the wrong key"; return 1; fi
    assert_contains "$out" "demo-addon-release.apk"
    ! grep -q '^gh ' "$K1_CALLS" || { echo "gh was called"; return 1; }
    [ -z "$("$REAL_GIT" -C "$APP" tag)" ] || { echo "tag was created"; return 1; }
}

stops_when_the_extra_apk_is_missing() {
    setup
    with_addon
    echo "EXTRA_APK_GLOBS='nothing/here/*.apk'" >> "$APP/k1pp.app.env"
    "$REAL_GIT" -C "$APP" -c user.name=t -c user.email=t@t commit -qam missing
    if out="$(run_release --publish 2>&1)"; then echo "published without the extra apk"; return 1; fi
    assert_contains "$out" "nothing/here"
}

reads_the_newer_apksigner_output() {
    setup
    export FAKE_SIGNER_V2=1
    run_release --publish >/dev/null 2>&1 || { echo "refused the newer apksigner format"; return 1; }
    grep -q '^gh release create' "$K1_CALLS" || { echo "nothing published"; return 1; }
}

usage_when_no_app_env() {
    setup
    rm "$APP/k1pp.app.env"
    if out="$(run_release 2>&1)"; then echo "ran without env"; return 1; fi
    assert_contains "$out" "Usage"
}

for t in stops_on_dirty_tree stops_when_tag_exists stops_on_fingerprint_mismatch \
    stops_on_apk_signed_with_other_key dry_run_never_calls_gh \
    publish_calls_gh_release_create_with_apk usage_when_no_app_env \
    reads_the_newer_apksigner_output publish_attaches_the_extra_apk_too stops_when_the_extra_apk_has_another_key stops_when_the_extra_apk_is_missing; do
    run_test "$t"
done
finish
