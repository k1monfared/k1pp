#!/usr/bin/env bash
# Tiny helpers shared by the tests. Source this file, do not run it.
set -euo pipefail

K1PP_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export K1PP_ROOT
SCRATCH_BASE="${K1_TEST_TMP:-${TMPDIR:-/tmp}}"
mkdir -p "$SCRATCH_BASE"
FAILED=0
PASSED=0

# Run function $1 in a subshell with a fresh temp dir in $T.
run_test() {
    local name="$1" out rc
    T="$(mktemp -d "$SCRATCH_BASE/k1pp-test.XXXXXX")"
    export T
    # Not inside an if or || list, so set -e stays active in the test body.
    set +e
    ( set -e; "$name" ) > "$T.out" 2>&1
    rc=$?
    set -e
    out="$(cat "$T.out")"; rm -f "$T.out"
    if [ "$rc" -eq 0 ]; then
        PASSED=$((PASSED + 1)); echo "  ok   $name"
    else
        FAILED=$((FAILED + 1)); echo "  FAIL $name"; printf '%s\n' "$out" | while IFS= read -r line; do echo "       $line"; done
    fi
    rm -rf "$T"
}

assert_eq() { [ "$1" = "$2" ] || { echo "expected '$2' got '$1'"; return 1; }; }
assert_file() { [ -e "$1" ] || { echo "missing file $1"; return 1; }; }
assert_contains() { case "$1" in *"$2"*) ;; *) echo "'$1' lacks '$2'"; return 1;; esac; }

finish() {
    echo "$PASSED passed, $FAILED failed"
    [ "$FAILED" -eq 0 ]
}
