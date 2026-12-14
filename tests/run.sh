#!/usr/bin/env bash
# Runs every tests/*_test.sh and exits non-zero if any fails.
set -euo pipefail
cd "$(dirname "$0")"
count=0
failed=0
for t in ./*_test.sh; do
    [ -e "$t" ] || continue
    count=$((count + 1))
    echo "== $t"
    bash "$t" || failed=$((failed + 1))
done
echo "$count tests"
[ "$failed" -eq 0 ] || { echo "$failed test files failed"; exit 1; }
