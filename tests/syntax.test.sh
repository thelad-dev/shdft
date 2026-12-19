#!/usr/bin/env bash
# Prüft, dass alle Shell-Skripte des Repos syntaktisch gültig sind (bash -n).
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
fail=0
count=0

while IFS= read -r f; do
    count=$((count + 1))
    if err=$(bash -n "$f" 2>&1); then
        echo "ok   $f"
    else
        echo "FAIL $f: $err"
        fail=$((fail + 1))
    fi
done < <(cd "$ROOT" && git ls-files '*.sh' | sed "s|^|$ROOT/|")

echo "$((count - fail))/$count Skripte syntaktisch gültig"
[ "$count" -gt 0 ] && [ "$fail" -eq 0 ]
