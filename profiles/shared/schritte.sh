# shellcheck shell=bash
# Fehlerliste der Installer, wird mit "." eingebunden: Ein gescheiterter Schritt hält die übrigen nicht auf,
# sein Name steht am Ende da. Läuft ein Installer unter ../../install.sh, sammelt SHDFT_FEHLER (eine Datei)
# die Namen für dessen Zusammenfassung.
FEHLER=()

gescheitert() {
    FEHLER+=("$1")
    [ -z "${SHDFT_FEHLER:-}" ] || printf '%s\n' "$1" >>"$SHDFT_FEHLER"
}

gemeldet() { [ -z "${SHDFT_FEHLER:-}" ] || wc -l <"$SHDFT_FEHLER"; }

schritt() { # Name Befehl...: nicht in einer Bedingung aufrufen, dort gilt set -e im Befehl nicht
    local name=$1 davor rc
    shift
    davor=$(gemeldet)
    set +e
    (
        set -e
        "$@"
    )
    rc=$?
    set -e
    [ "$rc" != 130 ] || exit 130 # Strg+C beendet alles, nicht nur diesen Schritt
    if [ "$rc" != 0 ] && [ "$(gemeldet)" = "$davor" ]; then gescheitert "$name"; fi
}

abschluss() {
    [ ${#FEHLER[@]} -gt 0 ] || return 0
    {
        echo
        echo "Fehlgeschlagen:"
        printf '  - %s\n' "${FEHLER[@]}"
    } >&2
    exit 1
}
