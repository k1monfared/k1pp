#!/usr/bin/env bash
# Key helper for the K1 app family. One key per app at KEYS_DIR/APP/release.jks,
# password in pass at k1-keys/APP, key alias equal to APP.
# Never prints a password or key contents.
set -euo pipefail

KEYS_DIR="${K1_KEYS_DIR:-$HOME/.config/k1-keys}"
PASS_CMD="${K1_PASS:-pass}"

usage() {
    cat <<'USAGE'
Usage: keys.sh COMMAND ARGS
  path APP                       print the keystore path
  create APP                     make a 4096-bit RSA key, password generated in pass (k1-keys/APP)
  fingerprint APP                print the certificate SHA-256, lower-case hex, no colons
  check APP                      verify the keystore exists and only the owner can use it
  adopt APP FILE EXPECTED_SHA256 copy an existing keystore in, only if its fingerprint matches
  pin APP ENVFILE                write the key's fingerprint into EXPECTED_SHA256 of k1pp.app.env, once. Never changes a real pin
  backup DEST                    rsync the key folder to DEST with private modes
Environment: K1_KEYS_DIR (default ~/.config/k1-keys), K1_PASS (default pass)
USAGE
}

die() { echo "keys.sh: $*" >&2; exit 1; }

valid_app() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "bad app name '$1'"; }

ks_path() { valid_app "$1"; echo "$KEYS_DIR/$1/release.jks"; }

# Refuse a keystore or folder that group or others can touch.
check_perms() {
    local ks dir
    ks="$(ks_path "$1")"; dir="$(dirname "$ks")"
    [ -f "$ks" ] || die "no keystore at $ks"
    for f in "$KEYS_DIR" "$dir" "$ks"; do
        local m
        m="$(stat -c %a "$f")"
        # last two octal digits are group and other
        [ "${m: -2}" = "00" ] || die "unsafe permissions $m on $f (fix with chmod, folders 700, key 600)"
    done
}

# Read the password into the environment variable K1_STOREPASS. Never to stdout.
load_password() {
    command -v "$PASS_CMD" >/dev/null 2>&1 || [ -x "$PASS_CMD" ] \
        || die "the 'pass' command ($PASS_CMD) was not found, install pass or set K1_PASS"
    local pw
    pw="$("$PASS_CMD" show "k1-keys/$1" 2>/dev/null | head -n1)" \
        || die "pass could not give k1-keys/$1 (is the store locked or the entry missing?)"
    [ -n "$pw" ] || die "pass returned an empty password for k1-keys/$1 (locked or missing entry)"
    K1_STOREPASS="$pw"
    export K1_STOREPASS
}

cert_fingerprint() { # keystore alias, password in K1_STOREPASS
    # keytool prints its errors on stdout, so hash only after it has succeeded.
    local cert
    cert="$(mktemp)"
    if ! keytool -exportcert -keystore "$1" -alias "$2" -storepass:env K1_STOREPASS > "$cert" 2>/dev/null; then
        rm -f "$cert"
        echo "keys.sh: keytool could not read alias '$2' from $1: the password is wrong or the alias is missing" >&2
        return 1
    fi
    sha256sum < "$cert" | cut -d' ' -f1
    rm -f "$cert"
}

cmd_create() {
    local app="$1" ks dir
    ks="$(ks_path "$app")"; dir="$(dirname "$ks")"
    [ ! -e "$ks" ] || die "$ks already exists, refusing to overwrite a key"
    umask 077
    mkdir -p "$KEYS_DIR" "$dir"
    chmod 700 "$KEYS_DIR" "$dir"
    command -v "$PASS_CMD" >/dev/null 2>&1 || [ -x "$PASS_CMD" ] \
        || die "the 'pass' command ($PASS_CMD) was not found, install pass or set K1_PASS"
    "$PASS_CMD" generate "k1-keys/$app" 32 >/dev/null \
        || die "pass could not generate k1-keys/$app"
    load_password "$app"
    keytool -genkeypair -storetype PKCS12 -keystore "$ks" -alias "$app" \
        -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=$app" \
        -storepass:env K1_STOREPASS -keypass:env K1_STOREPASS >/dev/null 2>&1 \
        || die "keytool failed"
    chmod 600 "$ks"
    echo "created $ks"
}

cmd_fingerprint() {
    check_perms "$1"
    load_password "$1"
    cert_fingerprint "$(ks_path "$1")" "$1"
}

cmd_pin() {
    local app="$1" file="$2" fp current
    [ -f "$file" ] || die "no such file: $file"
    fp="$(cmd_fingerprint "$app")" || exit 1
    current="$(sed -n 's/^EXPECTED_SHA256=//p' "$file" | head -n1)"
    [ -n "$current" ] || die "$file has no EXPECTED_SHA256 line"
    if [ "$current" = "$fp" ]; then echo "$file already pins this key"; return 0; fi
    [[ "$current" =~ ^0{64}$ ]] || die "$file already pins a different key ($current), refusing to change a pin"
    local tmp; tmp="$(mktemp)"
    sed "s/^EXPECTED_SHA256=.*/EXPECTED_SHA256=$fp/" "$file" > "$tmp" && cat "$tmp" > "$file"
    rm -f "$tmp"
    echo "pinned $fp in $file"
}

cmd_adopt() {
    local app="$1" src="$2" want="$3" ks dir got
    ks="$(ks_path "$app")"; dir="$(dirname "$ks")"
    [ -f "$src" ] || die "no file at $src"
    [[ "$want" =~ ^[0-9a-f]{64}$ ]] || die "expected fingerprint must be 64 lower-case hex characters"
    [ ! -e "$ks" ] || die "$ks already exists, refusing to overwrite a key"
    load_password "$app"
    got="$(cert_fingerprint "$src" "$app")" || true
    [ -n "$got" ] || die "could not read alias '$app' from $src with the password in pass"
    [ "$got" = "$want" ] || die "fingerprint mismatch, the keystore has $got but $want was expected, nothing copied"
    umask 077
    mkdir -p "$KEYS_DIR" "$dir"
    chmod 700 "$KEYS_DIR" "$dir"
    cp "$src" "$ks"
    chmod 600 "$ks"
    echo "adopted into $ks"
}

cmd_backup() {
    local dest="$1"
    [ -d "$KEYS_DIR" ] || die "no key folder at $KEYS_DIR"
    umask 077
    mkdir -p "$dest"
    rsync -a --chmod=D700,F600 "$KEYS_DIR/" "$dest/"
    echo "backed up to $dest"
}

[ "$#" -ge 1 ] || { usage >&2; exit 1; }
cmd="$1"; shift
case "$cmd" in
    path) [ "$#" -eq 1 ] || { usage >&2; exit 1; }; ks_path "$1" ;;
    create) [ "$#" -eq 1 ] || { usage >&2; exit 1; }; cmd_create "$1" ;;
    fingerprint) [ "$#" -eq 1 ] || { usage >&2; exit 1; }; cmd_fingerprint "$1" ;;
    check) [ "$#" -eq 1 ] || { usage >&2; exit 1; }; check_perms "$1" ;;
    adopt) [ "$#" -eq 3 ] || { usage >&2; exit 1; }; cmd_adopt "$1" "$2" "$3" ;;
    pin) [ "$#" -eq 2 ] || { usage >&2; exit 1; }; cmd_pin "$1" "$2" ;;
    backup) [ "$#" -eq 1 ] || { usage >&2; exit 1; }; cmd_backup "$1" ;;
    -h|--help|help) usage ;;
    *) usage >&2; exit 1 ;;
esac
