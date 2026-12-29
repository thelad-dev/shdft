#!/usr/bin/env bash
# Installiert herdr-core und auf Rechnern mit Bildschirm herdr-app für den aktuellen Benutzer (ohne root).
# Feste Versionen, die Prüfsummen stehen hier und kommen aus den Manifesten des Herstellers.
# Ein vorhandener Core und eine vorhandene App bleiben, wie sie sind: Die App aktualisiert sich selbst.
# Layout, Mods und Themes werden kopiert (Abweichendes vorher nach ~/.shdft-backup/<Zeitstempel>/ gesichert),
# Tasten in keys.json ergänzt. Eigene Layouts, Mods und Tasten auf dem Rechner bleiben.
# Mehrfach ausführbar: ein zweiter Lauf meldet jeden Schritt als unverändert.
set -euo pipefail

usage() {
    cat <<'HILFE'
Aufruf: install-herdr.sh [--dry-run] [--app | --no-app] [--config ORDNER]

  --dry-run        nur anzeigen, was geschehen würde; lädt nichts herunter
  --app            App auch ohne erkannte Desktop-Sitzung installieren
  --no-app         nur den Core installieren
  --config ORDNER  Einstellungen der App in diesen Ordner schreiben, auch mit --no-app
                   (für WSL: .config/herdr-app im Windows-Profil)
  -h, --help       diese Hilfe
HILFE
}

DRY_RUN=0
APP=auto
CONFIG=""
while [ $# -gt 0 ]; do
    case "$1" in
    -n | --dry-run) DRY_RUN=1 ;;
    --app) APP=1 ;;
    --no-app) APP=0 ;;
    --config)
        [ $# -ge 2 ] || { echo "Fehler: --config braucht einen Ordner." >&2; exit 2; }
        CONFIG=$2
        shift
        ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        echo "Unbekannte Option: $1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
done

if [ "$(id -u)" = 0 ]; then
    echo "Bitte als normaler Benutzer starten, nicht mit sudo: Core und App gehören ins eigene Home." >&2
    exit 1
fi

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
# shellcheck disable=SC1091
. "$HERE/schritte.sh"
SRC="$HERE/herdr-app"
BIN="$HOME/.local/bin"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
UNIT=herdr-core.service
BACKUP="$HOME/.shdft-backup/$(date +%Y%m%d-%H%M%S)"

RELEASES=https://releases.herdr.dev
CORE_VERSION=0.1.23
APP_VERSION=0.1.21
ARCH=$(uname -m)
case "$ARCH" in
x86_64 | amd64)
    ARCH=x86_64
    CORE_SHA256=c2779a183d8dae5183e08a3492b7fcb24e95d5da26386428365a884a9c02066d
    APP_SHA256=bcd5055b2309268cdd9e7fa4b6ddfa3e3abc5c6ffb133dcbe61cea44a4a51d35
    ;;
aarch64 | arm64)
    ARCH=aarch64
    CORE_SHA256=7ea2d4a3ed1d5b8b93331f72666aabf6e219dc73c1791a84ab4ff4a6ef93483d
    APP_SHA256=cf5f607729cbd2a67142ceeadfb0806cef07c7367e4e87dc3800e53efb8bbfa2
    ;;
*)
    echo "  übersprungen  Herdr: für $ARCH gibt es keine Fassung"
    exit 0
    ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

report() { printf '  %-12s %s\n' "$1" "$2"; }
short() { printf '%s' "${1/#"$HOME"\//}"; }

need() {
    command -v "$1" >/dev/null 2>&1 || {
        echo "Fehler: $1 fehlt." >&2
        exit 1
    }
}

fetch() { # Produkt Version Prüfsumme: lädt das Archiv, prüft es und entpackt es nach $work/<Produkt>
    local name=herdr-$1 version=$2 want=$3 got
    need curl
    need tar
    need sha256sum
    curl -fsSL --retry 3 --retry-delay 2 -o "$work/$1.tar.gz" "$RELEASES/$1/$version/$name-linux-$ARCH.tar.gz"
    got=$(sha256sum "$work/$1.tar.gz" | cut -d' ' -f1)
    if [ "$got" != "$want" ]; then
        echo "Fehler: Prüfsumme von $name $version stimmt nicht: erwartet $want, erhalten $got" >&2
        exit 1
    fi
    mkdir -p "$work/$1"
    tar -xzf "$work/$1.tar.gz" -C "$work/$1"
}

put() { # Quelle Ziel: abweichendes Ziel vorher sichern, dann in einem Zug ersetzen
    local src=$1 dest=$2 saved
    if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
        report "unverändert" "$(short "$dest")"
        return
    fi
    if [ "$DRY_RUN" = 1 ]; then
        report "würde" "$(short "$dest") schreiben"
        return
    fi
    if [ -e "$dest" ] || [ -L "$dest" ]; then
        saved="$BACKUP/${dest#"$HOME"/}"
        mkdir -p "$(dirname "$saved")"
        cp -P -p "$dest" "$saved"
        report "gesichert" "$(short "$dest") -> $(short "$saved")"
    fi
    mkdir -p "$(dirname "$dest")"
    cp "$src" "$dest.shdft-neu"
    mv -f "$dest.shdft-neu" "$dest"
    report "geschrieben" "$(short "$dest")"
}

has_display() {
    compgen -G '/usr/share/xsessions/*.desktop' >/dev/null || compgen -G '/usr/share/wayland-sessions/*.desktop' >/dev/null
}

install_core() {
    if [ -e "$BIN/herdr-core" ] || command -v herdr-core >/dev/null 2>&1; then
        report "unverändert" "herdr-core ist da"
    elif [ "$DRY_RUN" = 1 ]; then
        report "würde" "herdr-core $CORE_VERSION installieren"
    else
        fetch core "$CORE_VERSION" "$CORE_SHA256"
        mkdir -p "$BIN"
        # Erst daneben, damit ein Abbruch keine halbe Datei als vorhandenen Core hinterlässt.
        install -m 755 "$work/core/herdr-core" "$BIN/herdr-core.shdft-neu"
        mv -f "$BIN/herdr-core.shdft-neu" "$BIN/herdr-core"
        report "installiert" "herdr-core $CORE_VERSION"
    fi
    # Manche Fenstermanager bringen ein eigenes hc mit, das bleibt.
    if [ "$DRY_RUN" = 0 ] && [ -e "$BIN/herdr-core" ] && [ ! -e "$BIN/hc" ] && ! command -v hc >/dev/null 2>&1; then
        ln -sfn herdr-core "$BIN/hc"
        report "verlinkt" ".local/bin/hc -> herdr-core"
    fi
}

install_unit() {
    if [ ! -e "$BIN/herdr-core" ] && [ "$DRY_RUN" = 0 ]; then
        report "übersprungen" "$UNIT: herdr-core liegt nicht in .local/bin"
        return
    fi
    put "$HERE/$UNIT" "$HOME/.config/systemd/user/$UNIT"
    if ! systemctl --user show-environment >/dev/null 2>&1; then
        report "übersprungen" "$UNIT einschalten: keine systemd-Benutzersitzung. Später: systemctl --user enable --now $UNIT"
    elif systemctl --user is-enabled --quiet "$UNIT" 2>/dev/null && systemctl --user is-active --quiet "$UNIT"; then
        [ "$DRY_RUN" = 1 ] || systemctl --user daemon-reload
        report "unverändert" "$UNIT eingeschaltet"
    elif [ "$DRY_RUN" = 1 ]; then
        report "würde" "$UNIT einschalten und starten"
    else
        systemctl --user daemon-reload
        systemctl --user enable --now --quiet "$UNIT"
        report "gestartet" "$UNIT"
    fi
}

install_app() {
    if [ -e "$BIN/herdr-app" ] || command -v herdr-app >/dev/null 2>&1; then
        report "unverändert" "herdr-app ist da"
        return
    fi
    if [ "$DRY_RUN" = 1 ]; then
        report "würde" "herdr-app $APP_VERSION installieren"
        return
    fi
    fetch app "$APP_VERSION" "$APP_SHA256"
    # Dieselben Orte wie beim Installer des Herstellers, damit die Selbstaktualisierung der App passt.
    mkdir -p "$BIN" "$DATA/applications" "$DATA/icons/hicolor/scalable/apps"
    rm -rf "$DATA/herdr-app.new"
    mv "$work/app/herdr-app" "$DATA/herdr-app.new"
    rm -rf "$DATA/herdr-app"
    mv "$DATA/herdr-app.new" "$DATA/herdr-app"
    cp "$DATA/herdr-app/herdr-app.svg" "$DATA/icons/hicolor/scalable/apps/herdr-app.svg"
    cat >"$DATA/applications/herdr-app.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Herdr
Comment=Terminals and coding agents that keep running
Exec=$BIN/herdr-app
Icon=herdr-app
Terminal=false
Categories=Development;
StartupWMClass=herdr-app
DESKTOP
    # Der Link kommt zuletzt: Fehlt er nach einem Abbruch, holt der nächste Lauf alles nach.
    ln -sfn "$DATA/herdr-app/herdr-app" "$BIN/herdr-app"
    report "installiert" "herdr-app $APP_VERSION"
}

# Die App merkt sich ihr Layout in shared.json. Steht dort keines oder beim ersten Mal ihre Vorgabe main, startet
# sie mit thelad; jede andere und jede spätere Wahl bleibt. Läuft die App, schreibt sie die Datei selbst.
use_layout() { # Ordner, thelad war schon da (1 oder 0)
    local dir=$1 before=$2 state="$1/shared.json" base="$1/shared.json" now=""
    if [ -e "$state" ]; then
        now=$(jq -r '.layout // empty' "$state" 2>/dev/null) || return 0 # kaputt: die App legt sie selbst neu an
    else
        base="$work/leer.json"
        echo '{}' >"$base"
    fi
    if [ "$now" = thelad ]; then
        report "unverändert" "Layout thelad gewählt"
    elif [ -n "$now" ] && { [ "$now" != main ] || [ "$before" = 1 ]; }; then
        report "unverändert" "Layout $now gewählt (umschalten, wenn die App läuft: herdr-app do layout.switch --name thelad)"
    elif [ "$DRY_RUN" = 1 ]; then
        report "würde" "Layout thelad wählen"
    elif [ -S "$dir/herdr-app.sock" ] && timeout 10 "$BIN/herdr-app" "do" layout.switch --name thelad >/dev/null 2>&1; then
        report "gesetzt" "Layout thelad gewählt"
    else
        jq '.layout = "thelad"' "$base" >"$work/shared.json"
        put "$work/shared.json" "$state"
    fi
}

install_config() { # Ordner
    local dir=$1 file had_layout=0 keys="$1/keys.json" base="$1/keys.json"
    if [ "$DRY_RUN" = 1 ] && ! command -v jq >/dev/null 2>&1; then
        report "würde" "Layout, Mods, Themes und Tasten nach $(short "$dir") (jq kommt vorher mit install-sudo.sh)"
        return
    fi
    need jq
    # Ohne keys.json legt die App beim ersten Start ihre Standardtasten an. Eine Datei nur mit den Zusätzen
    # würde sie verdrängen, deshalb kommen die Standardtasten hier als Grundlage dazu.
    [ -e "$keys" ] || base="$SRC/keys-standard.json"
    if ! jq -e 'type == "object"' "$base" >/dev/null 2>&1; then
        echo "Fehler: $base ist kein gültiges JSON-Objekt, bitte von Hand prüfen." >&2
        exit 1
    fi
    jq -s '.[0] * .[1]' "$base" "$SRC/keys-zusatz.json" >"$work/keys.json"
    if [ -e "$keys" ] && [ "$(jq -S . "$keys")" = "$(jq -S . "$work/keys.json")" ]; then
        report "unverändert" "$(short "$keys")"
    else
        put "$work/keys.json" "$keys"
    fi

    # Das Layout zuletzt: Liegt es da, ist auch alles andere da, was es braucht.
    [ ! -e "$dir/layouts/thelad.json" ] || had_layout=1
    while IFS= read -r file; do
        put "$SRC/$file" "$dir/$file"
    done < <(cd "$SRC" && { find mods themes -type f | sort; find layouts -type f | sort; })
    if [ "$APP" = 1 ]; then
        use_layout "$dir" "$had_layout"
    else
        echo "  Layout anzeigen, wenn die App läuft: herdr-app do layout.switch --name thelad"
    fi
}

if [ "$APP" = auto ]; then
    APP=0
    if has_display; then APP=1; fi
    [ "$APP" = 1 ] || report "übersprungen" "herdr-app: keine Desktop-Sitzung gefunden (erzwingen mit --app)"
fi

schritt "herdr-core" install_core
schritt "$UNIT" install_unit
if [ "$APP" = 1 ]; then
    schritt "herdr-app" install_app
    [ -n "$CONFIG" ] || CONFIG="$HOME/.config/herdr-app"
fi
if [ -n "$CONFIG" ]; then
    schritt "Einstellungen von herdr-app" install_config "$CONFIG"
fi
abschluss
