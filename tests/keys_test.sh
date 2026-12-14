#!/usr/bin/env bash
# Tests for scripts/keys.sh. Uses a temp keys dir, a fake pass and a throwaway key.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"
KEYS="$K1PP_ROOT/scripts/keys.sh"
PW=throwaway-test-password

setup_env() {
    export K1_KEYS_DIR="$T/keys"
    mkdir -p "$T/bin"
    cat > "$T/bin/pass" <<FAKE
#!/usr/bin/env bash
echo "\$*" >> "$T/pass.log"
case "\$1" in
    show) echo "$PW" ;;
    generate) echo "$PW" ;;
    *) exit 1 ;;
esac
FAKE
    chmod +x "$T/bin/pass"
    export K1_PASS="$T/bin/pass"
}

# Make a small throwaway keystore at $1 with alias $2.
make_key() {
    PW="$PW" keytool -genkeypair -storetype PKCS12 -keystore "$1" -alias "$2" \
        -keyalg RSA -keysize 2048 -validity 100 -dname "CN=$2" \
        -storepass:env PW -keypass:env PW >/dev/null 2>&1
}

# Install a scheme key for APP quickly, with safe modes.
install_key() {
    mkdir -p "$K1_KEYS_DIR/$1"
    chmod 700 "$K1_KEYS_DIR" "$K1_KEYS_DIR/$1"
    make_key "$K1_KEYS_DIR/$1/release.jks" "$1"
    chmod 600 "$K1_KEYS_DIR/$1/release.jks"
}

mode() { stat -c %a "$1"; }

path_is_under_keys_dir() {
    setup_env
    assert_eq "$("$KEYS" path demo)" "$K1_KEYS_DIR/demo/release.jks"
}

create_makes_key_with_mode_600_and_dir_700() {
    setup_env
    "$KEYS" create demo >/dev/null
    assert_file "$K1_KEYS_DIR/demo/release.jks"
    assert_eq "$(mode "$K1_KEYS_DIR/demo/release.jks")" 600
    assert_eq "$(mode "$K1_KEYS_DIR/demo")" 700
    assert_eq "$(mode "$K1_KEYS_DIR")" 700
    grep -q "generate k1-keys/demo 32" "$T/pass.log"
    # alias equals APP
    PW="$PW" keytool -list -keystore "$K1_KEYS_DIR/demo/release.jks" -alias demo -storepass:env PW >/dev/null
    # a second create must refuse and keep the key
    if "$KEYS" create demo >/dev/null 2>&1; then echo "second create succeeded"; return 1; fi
}

fingerprint_is_64_hex_chars() {
    setup_env
    install_key demo
    fp="$("$KEYS" fingerprint demo)"
    [[ "$fp" =~ ^[0-9a-f]{64}$ ]] || { echo "bad fingerprint '$fp'"; return 1; }
}

adopt_refuses_wrong_fingerprint() {
    setup_env
    make_key "$T/old.jks" demo
    if out="$("$KEYS" adopt demo "$T/old.jks" "$(printf 'a%.0s' {1..64})" 2>&1)"; then
        echo "adopt accepted a wrong fingerprint"; return 1
    fi
    assert_contains "$out" "fingerprint"
    [ ! -e "$K1_KEYS_DIR/demo/release.jks" ] || { echo "key was copied anyway"; return 1; }
}

adopt_says_the_password_is_wrong_not_a_mismatch() {
    setup_env
    make_key "$T/old.jks" demo
    # A keystore whose password differs from the one pass hands out.
    OTHER=some-other-password keytool -genkeypair -storetype PKCS12 -keystore "$T/other.jks" -alias demo \
        -keyalg RSA -keysize 2048 -validity 100 -dname "CN=other" -storepass:env OTHER -keypass:env OTHER >/dev/null 2>&1
    if out="$("$KEYS" adopt demo "$T/other.jks" "$(printf 'a%.0s' {1..64})" 2>&1)"; then
        echo "adopt accepted a keystore it cannot open"; return 1
    fi
    assert_contains "$out" "password is wrong"
    case "$out" in *"fingerprint mismatch"*) echo "reported a mismatch for a wrong password"; return 1 ;; esac
    [ ! -e "$K1_KEYS_DIR/demo/release.jks" ] || { echo "key was copied anyway"; return 1; }
}

adopt_accepts_matching_fingerprint() {
    setup_env
    make_key "$T/old.jks" demo
    want="$(PW="$PW" keytool -exportcert -keystore "$T/old.jks" -alias demo -storepass:env PW | sha256sum | cut -d' ' -f1)"
    "$KEYS" adopt demo "$T/old.jks" "$want" >/dev/null
    assert_file "$K1_KEYS_DIR/demo/release.jks"
    assert_eq "$(mode "$K1_KEYS_DIR/demo/release.jks")" 600
    assert_eq "$(mode "$K1_KEYS_DIR/demo")" 700
    assert_eq "$("$KEYS" fingerprint demo)" "$want"
}

pin_fills_the_placeholder_once() {
    setup_env
    install_key demo
    printf 'APP=demo\nEXPECTED_SHA256=%s\n' "$(printf '0%.0s' {1..64})" > "$T/app.env"
    "$KEYS" pin demo "$T/app.env" >/dev/null
    assert_eq "$(sed -n 's/^EXPECTED_SHA256=//p' "$T/app.env")" "$("$KEYS" fingerprint demo)"
    assert_eq "$(grep -c '^APP=demo' "$T/app.env")" 1
    # Pinned now, so a second pin with a different key must refuse and leave the file alone.
    before="$(cat "$T/app.env")"
    rm -rf "$K1_KEYS_DIR/demo"; install_key demo
    if "$KEYS" pin demo "$T/app.env" >/dev/null 2>&1; then echo "pinned over an existing pin"; return 1; fi
    [ "$(cat "$T/app.env")" = "$before" ] || { echo "an existing pin was changed"; return 1; }
}

pin_accepts_an_existing_pin_that_matches() {
    setup_env
    install_key demo
    printf 'EXPECTED_SHA256=%s\n' "$("$KEYS" fingerprint demo)" > "$T/app.env"
    "$KEYS" pin demo "$T/app.env" >/dev/null
}

refuses_world_readable_keystore() {
    setup_env
    install_key demo
    chmod 644 "$K1_KEYS_DIR/demo/release.jks"
    if out="$("$KEYS" fingerprint demo 2>&1)"; then echo "used a world readable key"; return 1; fi
    assert_contains "$out" "permissions"
    chmod 600 "$K1_KEYS_DIR/demo/release.jks"; chmod 755 "$K1_KEYS_DIR/demo"
    if "$KEYS" check demo >/dev/null 2>&1; then echo "accepted a loose folder"; return 1; fi
}

backup_copies_with_private_modes() {
    setup_env
    install_key demo
    "$KEYS" backup "$T/bk" >/dev/null
    assert_file "$T/bk/demo/release.jks"
    assert_eq "$(mode "$T/bk/demo/release.jks")" 600
    assert_eq "$(mode "$T/bk/demo")" 700
}

usage_on_no_arguments() {
    out="$("$KEYS" 2>&1)" && { echo "expected non-zero"; return 1; }
    assert_contains "$out" "Usage"
}

missing_pass_gives_clear_message() {
    setup_env
    install_key demo
    export K1_PASS="$T/bin/nonexistent-pass"
    if out="$("$KEYS" fingerprint demo 2>&1)"; then echo "worked without pass"; return 1; fi
    assert_contains "$out" "pass"
}

for t in pin_fills_the_placeholder_once pin_accepts_an_existing_pin_that_matches path_is_under_keys_dir create_makes_key_with_mode_600_and_dir_700 \
    fingerprint_is_64_hex_chars adopt_refuses_wrong_fingerprint adopt_says_the_password_is_wrong_not_a_mismatch adopt_accepts_matching_fingerprint \
    refuses_world_readable_keystore backup_copies_with_private_modes usage_on_no_arguments \
    missing_pass_gives_clear_message; do
    run_test "$t"
done
finish
