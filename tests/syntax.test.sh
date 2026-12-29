#!/usr/bin/env bash
# Prüft, dass alle Shell-Skripte des Repos syntaktisch gültig sind (bash -n).
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
fail=0
count=0

shebang='^#!.*[/[:space:]](ba)?sh([[:space:]]|$)'

while IFS= read -r f; do
    if [[ $f != *.sh ]]; then
        IFS= read -r first < "$f"
        [[ $first =~ $shebang ]] || continue
    fi
    count=$((count + 1))
    if err=$(bash -n "$f" 2>&1); then
        echo "ok   $f"
    else
        echo "FAIL $f: $err"
        fail=$((fail + 1))
    fi
done < <(cd "$ROOT" && git ls-files | sed "s|^|$ROOT/|")

echo "$((count - fail))/$count Skripte syntaktisch gültig"
[ "$count" -gt 0 ] && [ "$fail" -eq 0 ]
