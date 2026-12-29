#!/usr/bin/env bash
# Tests für den Schutz vor gefährlichen Shell-Befehlen: Skript und Eintrag in die Hook-Einstellungen.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
GUARD=$ROOT/home/.local/share/agent-hooks/block-dangerous-shell.py
FILTER=$ROOT/profiles/shared/agent-hooks.jq
BASE=$(mktemp -d "${TMPDIR:-/tmp}/agent-hooks-test.XXXXXX")
trap 'rm -rf "$BASE"' EXIT
export HOME="$BASE/home"
mkdir -p "$HOME"

fail=0
check() {
    if [ "$2" = "$3" ]; then return; fi
    fail=1
    printf 'FEHLER: %s\n    erwartet: %s\n    erhalten: %s\n' "$1" "$2" "$3" >&2
}
guard() {
    jq -n --arg c "$1" --arg d "$BASE" '{hook_event_name: "PreToolUse", cwd: $d, tool_input: {command: $c}}' | "$GUARD" >/dev/null 2>&1
    echo $?
}

"$GUARD" --pruefen
check "Selbsttest" 0 $?
check "rm -rf außerhalb" 2 "$(guard 'rm -rf /srv/daten')"
check "Force-Push in bash -c" 2 "$(guard "bash -c 'git push --force origin main'")"
check "gewöhnlicher Befehl" 0 "$(guard 'git status && ls -la')"
check "Freigabe mit Kennung" 0 "$(guard 'FM_ALLOW_DANGEROUS=auftrag-123 rm -rf /srv/daten')"
check "Freigabe ohne Kennung" 2 "$(guard 'FM_ALLOW_DANGEROUS=1 rm -rf /srv/daten')"
check "Protokoll" "auftrag-123" "$(jq -r 'select(.ergebnis == "freigegeben").freigabe' "$HOME/.local/state/agent-hooks/protokoll.jsonl")"

echo '{"hooks":{"PreToolUse":[{"matcher":"X","hooks":[{"type":"command","command":"fremd"}]}]}}' >"$BASE/claude.json"
echo '{"hooks":{"beforeShellExecution":[{"command":"fremd"}]}}' >"$BASE/cursor.json"
for art in claude cursor; do
    jq --arg art "$art" -f "$FILTER" "$BASE/$art.json" >"$BASE/$art.1"
    jq --arg art "$art" -f "$FILTER" "$BASE/$art.1" >"$BASE/$art.2"
    check "$art: fremder Eintrag bleibt" 1 "$(grep -c '"fremd"' "$BASE/$art.1")"
    check "$art: zweiter Lauf ändert nichts" "" "$(diff "$BASE/$art.1" "$BASE/$art.2")"
done
warnung=$(sh -c "$(jq -r '.hooks.SessionStart[-1].hooks[0].command' "$BASE/claude.1")" | jq -r .systemMessage)
case "$warnung" in *FEHLT*) ;; *) check "Warnung bei fehlendem Skript" "...FEHLT..." "$warnung" ;; esac

[ "$fail" = 0 ] && echo "agent-hooks: alle Prüfungen bestanden"
exit "$fail"
