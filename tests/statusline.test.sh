#!/usr/bin/env bash
# Tests für Countdowns und Restkontingent in home/.claude/statusline.sh: temporäres HOME, feste Uhr, ohne Netzwerk.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
STATUS=$ROOT/home/.claude/statusline.sh

unset XDG_CACHE_HOME CLAUDE_CONFIG_DIR COLUMNS
BASE=$(mktemp -d "${TMPDIR:-/tmp}/statusline-test.XXXXXX")
trap 'rm -rf "$BASE"' EXIT

PASS=0
FAIL=0
assert_eq() {
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); else
        FAIL=$((FAIL + 1))
        printf 'FEHLER: %s\n    erwartet: %s\n    erhalten: %s\n' "$1" "$2" "$3" >&2
    fi
}

export HOME="$BASE/home"
mkdir -p "$HOME" "$BASE/bin"
# Feste Uhr; die Hintergrundabrufe laufen ins Leere.
# shellcheck disable=SC2016  # $FAKE_NOW wird erst im Ersatzskript aufgelöst
printf '#!/bin/sh\necho "$FAKE_NOW"\n' >"$BASE/bin/date"
for c in quota-axi fm-board-link curl; do printf '#!/bin/sh\nexit 1\n' >"$BASE/bin/$c"; done
chmod +x "$BASE/bin/"*
export PATH="$BASE/bin:$PATH"

FRIST=1798185540
AKTION=1799020800

# line <Uhrzeit> <Spalten> <Woche verbraucht> <5h verbraucht>; ohne CPU/RAM und Auffüllung
line() {
    printf '{"model":{"display_name":"M"},"rate_limits":{"seven_day":{"used_percentage":%s,"resets_at":%s},"five_hour":{"used_percentage":%s,"resets_at":%s}}}' \
        "$3" "$(($1 + 93784))" "$4" "$(($1 + 3723))" |
        FAKE_NOW=$1 COLUMNS=$2 bash "$STATUS" | sed 's/|CPU .*//; s/^ *//'
}
quota='M|Woche 16% frei|Reset 01d 02:03:04|5h 66% frei|01:02:03'

assert_eq "vor beiden Fristen" "$quota|Frist 1d 16:10|2x 11d 08:11" "$(line $((FRIST - 144600)) 200 84 34)"
assert_eq "letzte Sekunde der Frist" "$quota|Frist 0d 00:00|2x 9d 16:01" "$(line $((FRIST - 1)) 200 84 34)"
assert_eq "zwischen den Fristen" "$quota|2x 9d 16:01" "$(line "$FRIST" 200 84 34)"
assert_eq "nach beiden Fristen" "$quota" "$(line "$AKTION" 200 84 34)"
assert_eq "Zeitzone des Rechners egal" "$quota|2x 9d 16:01" "$(TZ=America/New_York line "$FRIST" 200 84 34)"
assert_eq "unbekannte Breite: Countdowns bleiben" "$quota|2x 9d 16:01" "$(line "$FRIST" 0 84 34)"

# Breite: 55 Zeichen Kontingent, 15 Frist, 13 Aktion, 4 Rand
t=$((FRIST - 144600))
assert_eq "genau passend" "$quota|Frist 1d 16:10|2x 11d 08:11" "$(line "$t" $((${#quota} + 32)) 84 34)"
assert_eq "eine Spalte zu wenig: 2x entfällt" "$quota|Frist 1d 16:10" "$(line "$t" $((${#quota} + 31)) 84 34)"
assert_eq "schmal: nur das Kontingent bleibt" "$quota" "$(line "$t" 40 84 34)"

assert_eq "Rundung und Überlauf" "M|Woche 0% frei|Reset 01d 02:03:04|5h 95% frei|01:02:03" "$(line "$AKTION" 200 103 5.4)"
assert_eq "ohne rate_limits" "M|2x 9d 16:01" \
    "$(printf '{"model":{"display_name":"M"}}' | FAKE_NOW=$FRIST COLUMNS=200 bash "$STATUS" | sed 's/|CPU .*//; s/^ *//')"

printf 'statusline: %d bestanden, %d fehlgeschlagen\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
