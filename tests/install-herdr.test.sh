#!/usr/bin/env bash
# Tests für profiles/shared/install-herdr.sh mit Wegwerf-Home und ohne Netz: curl ist eine Attrappe.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
SCRIPT=$ROOT/profiles/shared/install-herdr.sh
SRC=$ROOT/profiles/shared/herdr-app
BASE=$(mktemp -d "${TMPDIR:-/tmp}/install-herdr-test.XXXXXX")
trap 'rm -rf "$BASE"' EXIT
unset XDG_DATA_HOME XDG_CONFIG_HOME

fail=0
check() {
    if [ "$2" = "$3" ]; then return; fi
    fail=1
    printf 'FEHLER: %s\n    erwartet: %s\n    erhalten: %s\n' "$1" "$2" "$3" >&2
}
neu() { # frisches Home, auf Wunsch mit schon vorhandenen Programmen
    H=$BASE/$1
    mkdir -p "$H/.local/bin"
    shift
    local p
    for p in "$@"; do
        printf '#!/bin/sh\n' >"$H/.local/bin/$p"
        chmod +x "$H/.local/bin/$p"
    done
}
lauf() { OUT=$(env HOME="$H" PATH="$BASE/bin:/usr/bin:/bin" "$SCRIPT" "$@" 2>&1) && RC=0 || RC=$?; }
stand() { find "$H" -type f -exec sha256sum {} + | sort; }

# Die Attrappe liefert ein falsches Archiv und merkt sich den Aufruf; systemctl hat keine Sitzung.
mkdir -p "$BASE/bin"
cat >"$BASE/bin/curl" <<ATTRAPPE
#!/bin/sh
echo "\$*" >>"$BASE/curl.log"
while [ \$# -gt 0 ]; do [ "\$1" = -o ] && echo falsch >"\$2"; shift; done
ATTRAPPE
printf '#!/bin/sh\nexit 1\n' >"$BASE/bin/systemctl"
chmod +x "$BASE/bin/curl" "$BASE/bin/systemctl"

neu trocken
lauf --dry-run --app
check "Trockenlauf: Exit" 0 "$RC"
check "Trockenlauf: schreibt nichts" "" "$(find "$H" -type f)"
check "Trockenlauf: lädt nichts" no "$([ -e "$BASE/curl.log" ] && echo yes || echo no)"

neu falsch
lauf --no-app
check "falsche Prüfsumme: Exit" 1 "$RC"
check "falsche Prüfsumme: nichts installiert" "" "$(find "$H" -type f)"
case "$OUT" in *"Prüfsumme von herdr-core"*) ;; *) check "falsche Prüfsumme: Meldung" "Prüfsumme von herdr-core ..." "$OUT" ;; esac

neu nur-core herdr-core
lauf --no-app
check "nur Core: Exit" 0 "$RC"
check "nur Core: keine Einstellungen der App" no "$([ -e "$H/.config/herdr-app" ] && echo yes || echo no)"
check "nur Core: Dienst liegt da" yes "$([ -f "$H/.config/systemd/user/herdr-core.service" ] && echo yes || echo no)"

neu frisch herdr-core herdr-app
lauf --app
check "frisch: Exit" 0 "$RC"
check "frisch: Standardtasten und Zusätze" "$(jq -S -s '.[0] * .[1]' "$SRC/keys-standard.json" "$SRC/keys-zusatz.json")" "$(jq -S . "$H/.config/herdr-app/keys.json")"
check "frisch: Layout, Mods und Themes vollständig" "" "$(for d in layouts mods themes; do diff -r "$SRC/$d" "$H/.config/herdr-app/$d"; done)"
vorher=$(stand)
lauf --app
check "zweiter Lauf ändert nichts" "$vorher" "$(stand)"

neu vorhanden herdr-core herdr-app
app=$H/.config/herdr-app
mkdir -p "$app/layouts" "$app/mods/eigener"
echo mein-layout >"$app/layouts/eigenes.json"
echo mein-mod >"$app/mods/eigener/main.js"
echo alte-fassung >"$app/layouts/thelad.json"
echo '{"global":{"f2":"meins"}}' >"$app/keys.json"
lauf --app
check "vorhanden: Exit" 0 "$RC"
check "vorhanden: eigenes Layout bleibt" mein-layout "$(cat "$app/layouts/eigenes.json")"
check "vorhanden: eigener Mod bleibt" mein-mod "$(cat "$app/mods/eigener/main.js")"
check "vorhanden: eigene Taste bleibt, keine Standardtasten dazu" '{"f2":"meins"}' "$(jq -c .global "$app/keys.json")"
check "vorhanden: Zusatz ergänzt" "mod.open:tmux-prefix" "$(jq -r '."layout:thelad"."ctrl-b"' "$app/keys.json")"
check "vorhanden: frühere Fassung gesichert" alte-fassung "$(cat "$H"/.shdft-backup/*/.config/herdr-app/layouts/thelad.json)"

# Layout: beim ersten Mal thelad, eine spätere Wahl und alles Übrige in shared.json bleibt.
layout() { jq -r .layout "$app/shared.json"; }
neu layout herdr-core herdr-app
app=$H/.config/herdr-app
lauf --app
check "Layout: frisch thelad" thelad "$(layout)"
echo '{"layout":"board","lad":1}' >"$app/shared.json"
lauf --app
check "Layout: spätere Wahl bleibt" '{"layout":"board","lad":1}' "$(cat "$app/shared.json")"
neu layout-hersteller herdr-core herdr-app
app=$H/.config/herdr-app
mkdir -p "$app"
echo '{"layout":"main","win98.mute":true}' >"$app/shared.json"
lauf --app --dry-run
check "Layout: Trockenlauf ändert nichts" main "$(layout)"
lauf --app
check "Layout: App vom Hersteller lief schon, thelad kommt dazu" thelad "$(layout)"
neu layout-eigenes herdr-core herdr-app
app=$H/.config/herdr-app
mkdir -p "$app"
echo '{"layout":"meins"}' >"$app/shared.json"
lauf --app
check "Layout: selbst gewähltes bleibt schon beim ersten Lauf" meins "$(layout)"
neu layout-abbruch herdr-core herdr-app
app=$H/.config/herdr-app
mkdir -p "$app"
echo '{"layout":"main","win98.mute":true}' >"$app/shared.json"
echo kaputt >"$app/keys.json"
lauf --app
check "Layout: kaputte keys.json, Exit" 1 "$RC"
rm "$app/keys.json"
lauf --app
check "Layout: nach einem Fehlschlag trotzdem thelad" thelad "$(layout)"
check "Layout: übrige Werte bleiben" true "$(jq '."win98.mute"' "$app/shared.json")"

# Leerzeichen im Pfad, toter Link hc, Link statt Datei am Ziel.
neu "mit leer" herdr-core herdr-app
ln -s weg "$H/.local/bin/hc"
mkdir -p "$H/.config/herdr-app/layouts"
echo fremd >"$H/fremd.json"
ln -s "$H/fremd.json" "$H/.config/herdr-app/layouts/thelad.json"
lauf --app
check "Leerzeichen: Exit" 0 "$RC"
check "toter Link hc: ersetzt" herdr-core "$(readlink "$H/.local/bin/hc")"
check "Link am Ziel: Zieldatei des Links bleibt" fremd "$(cat "$H/fremd.json")"
check "Link am Ziel: Layout liegt als Datei da" "" "$(diff "$SRC/layouts/thelad.json" "$H/.config/herdr-app/layouts/thelad.json"; find "$H/.config/herdr-app" -type l)"

# Mit systemd-Sitzung: einmal einschalten, danach nur noch prüfen.
cat >"$BASE/bin/systemctl" <<ATTRAPPE
#!/bin/sh
echo "\$*" >>"$BASE/systemctl.log"
case "\$*" in *is-enabled*) [ -e "$BASE/ein" ] ;; *enable*) : >"$BASE/ein" ;; esac
ATTRAPPE
neu dienst herdr-core
lauf --no-app
lauf --no-app
check "Dienst: genau einmal eingeschaltet" 1 "$(grep -c 'enable --now --quiet herdr-core.service' "$BASE/systemctl.log")"

# enable gelingt, der Start scheitert: App und Einstellungen kommen trotzdem, der nächste Lauf versucht es wieder.
cat >"$BASE/bin/systemctl" <<'ATTRAPPE'
#!/bin/sh
case "$*" in *is-active* | *"enable --now"*) exit 1 ;; esac
ATTRAPPE
neu dienst-kaputt herdr-core herdr-app
lauf --app
check "Dienst startet nicht: Exit" 1 "$RC"
check "Dienst startet nicht: Einstellungen trotzdem da" ja "$([ -f "$H/.config/herdr-app/layouts/thelad.json" ] && echo ja)"
lauf --app
check "Dienst startet nicht: zweiter Lauf meldet es wieder" 1 "$RC"
printf '#!/bin/sh\nexit 1\n' >"$BASE/bin/systemctl"

neu windows herdr-core
lauf --no-app --config "$BASE/windows/.config/herdr-app"
check "Windows-Profil: Exit" 0 "$RC"
check "Windows-Profil: Layout liegt dort" yes "$([ -f "$BASE/windows/.config/herdr-app/layouts/thelad.json" ] && echo yes || echo no)"

# Dieselbe Fassung der App in beiden Installern.
check "gleiche App-Version unter Linux und Windows" "$(sed -n 's/^APP_VERSION=//p' "$SCRIPT")" \
    "$(sed -n "s/^ *\$version = '\(.*\)'.*/\1/p" "$ROOT/profiles/windows-wsl/install.ps1")"

[ "$fail" = 0 ] && echo "install-herdr: alle Prüfungen bestanden"
exit "$fail"
