#!/usr/bin/env bash
# Builds, signs locally and verifies a release of the app in the current directory.
# Default is a dry run. Only --publish tags, pushes the tag and creates the GitHub release.
# Reads ./k1pp.app.env. Keys come from the scheme in keys.sh, never from GitHub secrets.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEYS="$HERE/keys.sh"
PASS_CMD="${K1_PASS:-pass}"

usage() {
    cat <<'USAGE'
Usage: release.sh [--dry-run | --publish]   (run from inside the app repo, needs k1pp.app.env)
  default / --dry-run  check, build, sign, verify, print the release notes, then stop
  --publish            also create tag vVERSION, push that tag, and run gh release create
An optional EXTRA_APK_GLOBS in k1pp.app.env adds more APKs (an add-on app), checked against the same key.
Steps stop at the first failure: clean git tree, tag not yet existing, key fingerprint,
build, apksigner verify, APK fingerprint equals EXPECTED_SHA256, release notes present.
Copy scripts/app.env.example to k1pp.app.env in the app repo to set it up.
USAGE
}

die() { echo "release.sh: $*" >&2; exit 1; }

PUBLISH=0
case "${1:-}" in
    "") echo "(no option given: running a dry run, see --help)" ;;
    --dry-run) ;;
    --publish) PUBLISH=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 1 ;;
esac
[ "$#" -le 1 ] || { usage >&2; exit 1; }

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || { usage >&2; die "not inside a git repo"; }
cd "$ROOT"
[ -f k1pp.app.env ] || { usage >&2; die "no k1pp.app.env in $ROOT"; }
# shellcheck disable=SC1091
source ./k1pp.app.env
for v in APP NAME REPO GRADLE_DIR GRADLE_TASK APK_GLOB VERSION_FILE EXPECTED_SHA256; do
    [ -n "${!v:-}" ] || die "$v is not set in k1pp.app.env"
done
[[ "$EXPECTED_SHA256" =~ ^[0-9a-f]{64}$ ]] || die "EXPECTED_SHA256 must be 64 lower-case hex characters"

find_apksigner() {
    if [ -n "${APKSIGNER:-}" ]; then echo "$APKSIGNER"; return; fi
    if command -v apksigner >/dev/null 2>&1; then command -v apksigner; return; fi
    local sdk best
    for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Android/Sdk"; do
        [ -n "$sdk" ] || continue
        best="$(find "$sdk/build-tools" -maxdepth 2 -name apksigner 2>/dev/null | sort -V | tail -n1)"
        [ -z "$best" ] || { echo "$best"; return; }
    done
    return 1
}
APKSIGNER_BIN="$(find_apksigner)" || die "apksigner not found (set APKSIGNER or install Android build-tools)"

# 1. clean tree
[ -z "$(git status --porcelain)" ] || die "git tree is not clean, commit or set aside your changes first"

# 2. version
[ -f "$VERSION_FILE" ] || die "VERSION_FILE $VERSION_FILE not found"
VERSION="$(sed -nE 's/.*versionName[[:space:]]*=?[[:space:]]*["'"'"']?([^"'"'"'[:space:]]+).*/\1/p' "$VERSION_FILE" | head -n1)"
CODE="$(sed -nE 's/.*versionCode[[:space:]]*=?[[:space:]]*([0-9]+).*/\1/p' "$VERSION_FILE" | head -n1)"
[ -n "$VERSION" ] || die "could not read versionName from $VERSION_FILE"
[ -n "$CODE" ] || die "could not read versionCode from $VERSION_FILE"
TAG="v$VERSION"

# 3. tag must be new
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    die "tag $TAG already exists, bump the version first"
fi

# 4. key checks (permissions, and the keystore must be the expected key)
"$KEYS" check "$APP" || die "key check failed for $APP"
KEY_FP="$("$KEYS" fingerprint "$APP")" || die "could not read the key fingerprint for $APP (is pass unlocked?)"
[ "$KEY_FP" = "$EXPECTED_SHA256" ] \
    || die "key fingerprint mismatch: keystore has $KEY_FP, k1pp.app.env expects $EXPECTED_SHA256"

command -v "$PASS_CMD" >/dev/null 2>&1 || [ -x "$PASS_CMD" ] || die "the 'pass' command was not found"
PW="$("$PASS_CMD" show "k1-keys/$APP" 2>/dev/null | head -n1)" || true
[ -n "$PW" ] || die "pass gave no password for k1-keys/$APP (locked or missing?)"

# 5. build
echo "Building $NAME $VERSION ($CODE)"
(
    cd "$GRADLE_DIR"
    K1_KEYSTORE="$("$KEYS" path "$APP")" K1_KEYSTORE_PASSWORD="$PW" K1_KEY_ALIAS="$APP" \
        ./gradlew "$GRADLE_TASK" >&2
)
unset PW

# shellcheck disable=SC2086
APK="$(ls -t $APK_GLOB 2>/dev/null | head -n1 || true)"
[ -n "$APK" ] && [ -f "$APK" ] || die "no APK matches $APK_GLOB after the build"

# 6. verify signature
CERTS="$("$APKSIGNER_BIN" verify --print-certs "$APK")" || die "apksigner verify failed for $APK"
APK_FP="$(printf '%s\n' "$CERTS" | sed -nE 's/.*[Ss]igner.*certificate SHA-256 digest: ([0-9a-fA-F]{64}).*/\1/p' | head -n1 | tr 'A-F' 'a-f')"
[ -n "$APK_FP" ] || die "no signer certificate found in apksigner output"
[ "$APK_FP" = "$EXPECTED_SHA256" ] \
    || die "APK signing fingerprint mismatch: APK has $APK_FP, expected $EXPECTED_SHA256, not publishing"
echo "APK $APK is signed with the expected key ($APK_FP)"

# 6b. more APKs of the same release (for example an add-on app), each signed with the same key
EXTRA_APKS=()
if [ -n "${EXTRA_APK_GLOBS:-}" ]; then
    # shellcheck disable=SC2086
    for g in $EXTRA_APK_GLOBS; do
        # shellcheck disable=SC2086
        f="$(ls -t $g 2>/dev/null | head -n1 || true)"
        [ -n "$f" ] && [ -f "$f" ] || die "no APK matches $g after the build"
        CERTS="$("$APKSIGNER_BIN" verify --print-certs "$f")" || die "apksigner verify failed for $f"
        fp="$(printf '%s\n' "$CERTS" | sed -nE 's/.*[Ss]igner.*certificate SHA-256 digest: ([0-9a-fA-F]{64}).*/\1/p' | head -n1 | tr 'A-F' 'a-f')"
        [ "$fp" = "$EXPECTED_SHA256" ] \
            || die "APK signing fingerprint mismatch for $f: has $fp, expected $EXPECTED_SHA256, not publishing"
        echo "APK $f is signed with the expected key ($fp)"
        EXTRA_APKS+=("$f")
    done
fi

# 7. release notes
NOTES="fastlane/metadata/android/en-US/changelogs/$CODE.txt"
[ -f "$NOTES" ] || die "release notes $NOTES not found"
echo "---- release notes for $TAG ----"
cat "$NOTES"
echo "--------------------------------"

if [ "$PUBLISH" -eq 0 ]; then
    echo "dry run finished, nothing tagged, pushed or published. Run with --publish to release $TAG."
    exit 0
fi

# 8. publish
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
ASSETS=()
for f in "$APK" "${EXTRA_APKS[@]}"; do
    cp "$f" "$OUT/"
    (cd "$OUT" && sha256sum "$(basename "$f")" > "$(basename "$f").sha256")
    ASSETS+=("$OUT/$(basename "$f")" "$OUT/$(basename "$f").sha256")
done
git tag -a "$TAG" -m "$NAME $VERSION"
git push origin "$TAG"
gh release create "$TAG" "${ASSETS[@]}" \
    --repo "$REPO" --title "$NAME $VERSION" --notes-file "$NOTES"
echo "published $TAG to $REPO"
