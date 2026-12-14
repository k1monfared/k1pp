#!/usr/bin/env bash
# Tests for scripts/fdroid-pin.sh with a throwaway key and a fake pass.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
PIN="$K1PP_ROOT/scripts/fdroid-pin.sh"
KEYS="$K1PP_ROOT/scripts/keys.sh"
PW=throwaway-test-password

setup() {
    export K1_KEYS_DIR="$T/keys"
    mkdir -p "$T/bin" "$K1_KEYS_DIR/demo"
    chmod 700 "$K1_KEYS_DIR" "$K1_KEYS_DIR/demo"
    printf '#!/usr/bin/env bash\n[ "$1" = show ] && echo "%s"\nexit 0\n' "$PW" > "$T/bin/pass"
    chmod +x "$T/bin/pass"
    export K1_PASS="$T/bin/pass"
    PW="$PW" keytool -genkeypair -storetype PKCS12 -keystore "$K1_KEYS_DIR/demo/release.jks" -alias demo \
        -keyalg RSA -keysize 2048 -validity 100 -dname "CN=demo" -storepass:env PW -keypass:env PW >/dev/null 2>&1
    chmod 600 "$K1_KEYS_DIR/demo/release.jks"
    printf 'AutoName: Demo\n\nBuilds:\n  - versionName: 1.0\n\nAutoUpdateMode: Version\nCurrentVersion: 1.0\n' > "$T/demo.yml"
}

adds_the_pin_above_autoupdatemode() {
    setup
    "$PIN" "$T/demo.yml" demo >/dev/null
    fp="$("$KEYS" fingerprint demo)"
    assert_eq "$(sed -n 's/^AllowedAPKSigningKeys: //p' "$T/demo.yml")" "$fp"
    before="$(grep -n '^AllowedAPKSigningKeys' "$T/demo.yml" | cut -d: -f1)"
    after="$(grep -n '^AutoUpdateMode' "$T/demo.yml" | cut -d: -f1)"
    [ "$before" -lt "$after" ] || { echo "pin is not above AutoUpdateMode"; return 1; }
}

pinning_twice_is_fine() {
    setup
    "$PIN" "$T/demo.yml" demo >/dev/null
    "$PIN" "$T/demo.yml" demo >/dev/null
    assert_eq "$(grep -c '^AllowedAPKSigningKeys' "$T/demo.yml")" 1
}

refuses_to_change_a_different_pin() {
    setup
    sed -i "s/^AutoUpdateMode/AllowedAPKSigningKeys: $(printf 'a%.0s' {1..64})\nAutoUpdateMode/" "$T/demo.yml"
    before="$(cat "$T/demo.yml")"
    if out="$("$PIN" "$T/demo.yml" demo 2>&1)"; then echo "changed an existing pin"; return 1; fi
    assert_contains "$out" "refusing"
    [ "$(cat "$T/demo.yml")" = "$before" ] || { echo "file was changed"; return 1; }
}

for t in adds_the_pin_above_autoupdatemode pinning_twice_is_fine refuses_to_change_a_different_pin; do run_test "$t"; done
finish
