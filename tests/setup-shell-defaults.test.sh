#!/usr/bin/env bash
# Tests für setup-shell-defaults.sh: Hilfe, Fehlerfall, --status und --uninstall in einem temporären HOME.
# Die Einrichtung selbst (Paketinstallation, chsh) wird bewusst nicht ausgeführt.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
SETUP=$ROOT/setup-shell-defaults.sh

BASE=$(mktemp -d "${TMPDIR:-/tmp}/setup-defaults-test.XXXXXX")
trap 'rm -rf "$BASE"' EXIT
export HOME="$BASE/home"
mkdir -p "$HOME"
unset MSYSTEM

PASS=0
FAIL=0
assert_eq() {
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); else
        FAIL=$((FAIL + 1))
        printf 'FEHLER: %s\n    erwartet: %s\n    erhalten: %s\n' "$1" "$2" "$3" >&2
    fi
}
assert_has() {
    if grep -qF -- "$2" <<<"$3"; then PASS=$((PASS + 1)); else
        FAIL=$((FAIL + 1))
        printf 'FEHLER: %s\n    fehlt: %s\n' "$1" "$2" >&2
    fi
}

out=$(bash "$SETUP" --help 2>&1); rc=$?
assert_eq "--help: Exitcode" 0 "$rc"
assert_has "--help: Verwendung" "Verwendung:" "$out"

out=$(bash "$SETUP" --bogus 2>&1); rc=$?
assert_eq "unbekannte Option: Exitcode" 1 "$rc"
assert_has "unbekannte Option: Meldung" "Unbekannte Option: --bogus" "$out"
assert_has "unbekannte Option: Hilfe" "Verwendung:" "$out"

out=$(bash "$SETUP" --status 2>&1); rc=$?
assert_eq "--status ohne Block: Exitcode" 0 "$rc"
assert_has "--status ohne Block: bashrc fehlt" "[ -- ] $HOME/.bashrc (shdft-Block)" "$out"
assert_has "--status ohne Block: inputrc fehlt" "[ -- ] $HOME/.inputrc (TAB-Completion)" "$out"

printf '%s\n' "export KEEP=1" "# BEGIN shdft" "export SHDFT=1" "# END shdft" "export AFTER=1" >"$HOME/.bashrc"
printf '%s\n' "# BEGIN shdft" "set completion-ignore-case on" "# END shdft" >"$HOME/.inputrc"

out=$(bash "$SETUP" --check 2>&1); rc=$?
assert_eq "--check mit Block: Exitcode" 0 "$rc"
assert_has "--check mit Block: bashrc ok" "[ok]   $HOME/.bashrc (shdft-Block)" "$out"
assert_has "--check mit Block: inputrc ok" "[ok]   $HOME/.inputrc (TAB-Completion)" "$out"

out=$(bash "$SETUP" --uninstall 2>&1); rc=$?
assert_eq "--uninstall: Exitcode" 0 "$rc"
assert_has "--uninstall: meldet bashrc" "entfernt: $HOME/.bashrc" "$out"
assert_eq "--uninstall: übrige Zeilen bleiben" "export KEEP=1
export AFTER=1" "$(cat "$HOME/.bashrc")"
assert_eq "--uninstall: inputrc leer" "" "$(cat "$HOME/.inputrc")"

out=$(bash "$SETUP" --uninstall 2>&1); rc=$?
assert_eq "--uninstall zweimal: Exitcode" 0 "$rc"
if grep -qF "entfernt:" <<<"$out"; then FAIL=$((FAIL + 1)); echo "FEHLER: zweiter --uninstall meldet Entfernung" >&2; else PASS=$((PASS + 1)); fi

printf '%d/%d Prüfungen bestanden\n' "$PASS" $((PASS + FAIL))
[ "$FAIL" = 0 ]
