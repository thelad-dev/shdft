#!/usr/bin/env bash
# Richtet einen Linux-Rechner mit einem Aufruf vollständig ein, siehe README, Schnellstart Linux:
#
#   curl -fsSL https://raw.githubusercontent.com/thelad-dev/shdft/main/install.sh | bash
#
# Ohne Klon holt es das Repo nach ~/shdft und macht mit der Fassung von dort weiter. Die Arbeit tun die Installer
# unter profiles/. Mehrfach ausführbar: nach einem Abbruch einfach noch einmal starten.
set -euo pipefail

usage() {
    cat <<'EOF'
Aufruf: install.sh [--dry-run] [--yes]

  --dry-run   nur anzeigen, was geschehen würde; ändert nichts
  --yes       ohne Rückfrage beginnen (das sudo-Passwort wird trotzdem verlangt)
  -h, --help  diese Hilfe

Umgebung: SHDFT_REPO (Ordner des Klons, Standard ~/shdft), SHDFT_REF (Zweig, Standard main)
EOF
}

URL=https://github.com/thelad-dev/shdft
REF=${SHDFT_REF:-main}
DRY_RUN=0
YES=0
# Ordner des Klons, in dem dieses Skript liegt. Hier oben bestimmt: über eine Pipe gestartet gibt es keine Datei,
# und in einer Funktion hieße BASH_SOURCE dann "main", also der Ordner, in dem man gerade steht.
ROOT=""
if [ -f "${BASH_SOURCE[0]:-}" ]; then ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P); fi

plan() { # Ordner des Klons
    cat <<EOF
shdft richtet diesen Rechner ein:
  1. Mit sudo: Pakete, Link für claude, Dienste ohne Anmeldung (linger), Tailscale
  2. Claude- und Pi-Einstellungen, Schutz-Hook, Prompt und Aliase, Hack Nerd Font
  3. Herdr: Core (hc) mit Dienst, mit Bildschirm auch die App samt Layout, Mods, Themes und Tasten
  4. Node 24 (nvm), Claude Code, Pi, quota-axi
  5. ssh-sync mit geprüfter Signatur
Das Repo liegt in $1 und muss dort bleiben: Einstellungen sind Links dorthin.
Vorhandene Dateien werden vor dem Ändern nach ~/.shdft-backup gesichert.

EOF
}

fragen() {
    [ "$YES" = 0 ] || return 0
    # Vom Terminal lesen, denn über eine Pipe ist die Standardeingabe das Skript selbst.
    if ! { : </dev/tty; } 2>/dev/null; then
        echo "Kein Terminal für die Rückfrage. Ohne Rückfrage: --yes" >&2
        exit 2
    fi
    local antwort
    while read -r -s -t 0.05 -n 4096 _; do :; done </dev/tty
    read -r -p "Loslegen? [j/N] " antwort </dev/tty
    case "$antwort" in
    j | J | ja | Ja | y | Y) ;;
    *)
        echo "Abgebrochen, nichts geändert."
        exit 1
        ;;
    esac
}

sudo_holen() {
    if ! sudo -n true 2>/dev/null && ! sudo -v; then
        echo "Ohne sudo geht es nicht weiter. Nichts geändert." >&2
        exit 1
    fi
}

git_installieren() {
    if command -v pacman >/dev/null 2>&1; then
        sudo pacman -S --needed --noconfirm git || sudo pacman -Syu --needed --noconfirm git
    elif command -v apt-get >/dev/null 2>&1; then
        sudo apt-get update && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y git
    elif command -v dnf >/dev/null 2>&1; then
        sudo dnf install -y git
    elif command -v zypper >/dev/null 2>&1; then
        sudo zypper install -y git
    fi
}

klonen() { # Ziel: erst daneben, damit ein Abbruch keinen halben Klon am Ziel hinterlässt
    local neu
    mkdir -p "$(dirname "$1")"
    neu=$(mktemp -d "$(dirname "$1")/.shdft-klon.XXXXXX")
    if ! git clone --quiet --branch "$REF" "$URL.git" "$neu"; then
        rmdir "$neu" 2>/dev/null || true
        echo "Fehlgeschlagen: Repo holen. Verbindung prüfen und noch einmal starten." >&2
        exit 1
    fi
    chmod 755 "$neu"
    mv -T "$neu" "$1"
}

# Ohne Klon gestartet: Repo holen und dessen install.sh ausführen.
holen() {
    local ziel="${SHDFT_REPO:-}" vorschau rc=0
    trap 'exit 130' INT
    # git soll nie nach einem Passwort oder Hostschlüssel fragen.
    export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}"
    if [ -z "$ziel" ]; then
        ziel="$HOME/shdft"
        [ -e "$ziel" ] || [ ! -d "$HOME/workspaces/shdft/.git" ] || ziel="$HOME/workspaces/shdft"
    fi
    if [ "$DRY_RUN" = 1 ]; then
        if [ -x "$ziel/install.sh" ]; then exec "$ziel/install.sh" --dry-run; fi
        vorschau=$(mktemp -d)
        curl -fsSL "https://codeload.github.com/thelad-dev/shdft/tar.gz/$REF" | tar -xz -C "$vorschau" --strip-components=1
        echo "Vorschau aus einem Wegwerf-Ordner. Beim echten Lauf kommt das Repo nach $ziel."
        "$vorschau/install.sh" --dry-run || rc=$?
        rm -rf "$vorschau"
        exit "$rc"
    fi

    plan "$ziel"
    fragen
    sudo_holen
    if ! command -v git >/dev/null 2>&1; then
        echo "git fehlt und wird installiert."
        git_installieren </dev/null || true
        command -v git >/dev/null 2>&1 || {
            echo "Fehlgeschlagen: git installieren. Danach noch einmal starten." >&2
            exit 1
        }
    fi
    if [ ! -e "$ziel" ]; then
        klonen "$ziel"
    elif git -C "$ziel" rev-parse --git-dir >/dev/null 2>&1; then
        git -C "$ziel" pull --quiet --ff-only ||
            echo "Hinweis: $ziel ließ sich nicht aktualisieren, es geht mit dem vorhandenen Stand weiter." >&2
    fi
    if [ ! -x "$ziel/install.sh" ]; then
        echo "Fehlgeschlagen: $ziel gibt es schon, ist aber kein aktueller Klon von shdft." >&2
        echo "Bitte umbenennen oder mit SHDFT_REPO einen anderen Ordner nennen." >&2
        exit 1
    fi
    exec "$ziel/install.sh" --yes
}

aufraeumen() {
    rm -f "$SHDFT_FEHLER"
    [ -z "$WACH" ] || kill "$WACH" 2>/dev/null || true
}

# Ohne eigene Anmeldesitzung (etwa nach su) fehlt der Weg zu den Benutzerdiensten, die linger gerade gestartet hat.
benutzerdienste_finden() {
    local ordner i
    [ -z "${XDG_RUNTIME_DIR:-}" ] || return 0
    ordner="/run/user/$(id -u)"
    for ((i = 0; i < 10; i++)); do
        if [ -S "$ordner/systemd/private" ]; then
            export XDG_RUNTIME_DIR="$ordner"
            return
        fi
        sleep 1
    done
}

einrichten() {
    local rc=0 sudo_arg=(--yes) arg=()
    WACH=""
    # shellcheck disable=SC1091
    . "$ROOT/profiles/shared/schritte.sh"
    # Fremde Installer sollen ~/.local/bin im PATH sehen, obwohl die Shell-Blöcke erst in neuen Terminals gelten.
    export PATH="$HOME/.local/bin:$PATH"

    if [ "$DRY_RUN" = 1 ]; then
        sudo_arg=(--dry-run)
        arg=(--dry-run)
        plan "$ROOT"
    else
        if [ "$YES" = 0 ]; then plan "$ROOT"; fi
        fragen
        sudo_holen
    fi
    SHDFT_FEHLER=$(mktemp)
    export SHDFT_FEHLER
    trap aufraeumen EXIT
    trap 'echo; echo "Abgebrochen. Einfach noch einmal starten: $ROOT/install.sh" >&2; exit 130' INT TERM
    if [ "$DRY_RUN" = 0 ]; then
        # Das Passwort nur einmal: die Freigabe bis zum Ende auffrischen.
        while kill -0 $$ 2>/dev/null; do
            sudo -n -v 2>/dev/null || true
            sleep 50
        done >/dev/null 2>&1 &
        WACH=$!
    fi

    schritt "Systemteil" "$ROOT/profiles/linux/install-sudo.sh" "${sudo_arg[@]}"
    [ "$DRY_RUN" = 1 ] || benutzerdienste_finden
    echo
    schritt "Konfiguration" "$ROOT/profiles/linux/install.sh" "${arg[@]}"
    echo
    schritt "Werkzeuge" "$ROOT/profiles/shared/install-tools.sh" "${arg[@]}"
    echo
    echo "ssh-sync:"
    schritt "ssh-sync" "$ROOT/profiles/shared/install-ssh-sync.sh" "${arg[@]}"

    echo
    if [ -s "$SHDFT_FEHLER" ]; then
        rc=1
        echo "Nicht alles hat geklappt. Gescheitert (Meldung jeweils weiter oben):"
        sed 's/^/  - /' "$SHDFT_FEHLER"
        echo "Noch einmal starten genügt, Erledigtes bleibt: $ROOT/install.sh"
        echo
    fi
    if [ "$DRY_RUN" = 1 ]; then
        echo "Trockenlauf beendet, nichts geändert."
        exit "$rc"
    fi
    [ "$rc" = 1 ] || echo "Fertig."
    cat <<'EOF'
Jetzt ein neues Terminal öffnen. Einmalig von Hand anmelden:
  sudo tailscale up
  claude
  pi
EOF
    if [ ! -e "$HOME/.config/ssh-sync/config.json" ]; then
        cat <<'EOF'
ssh-sync einrichten (die config.json zeigt das Portal beim Anlegen des Geräts):
  mkdir -p ~/.config/ssh-sync
  nano ~/.config/ssh-sync/config.json
  ssh-sync unlock
  systemctl --user enable --now ssh-sync
EOF
    fi
    if ! systemctl --user is-enabled --quiet herdr-core.service 2>/dev/null; then
        echo "Herdr-Dienst einschalten, das ging gerade nicht: systemctl --user enable --now herdr-core.service"
    fi
    if [ -e "$HOME/.config/herdr-app/shared.json" ] &&
        ! jq -e '.layout == "thelad"' "$HOME/.config/herdr-app/shared.json" >/dev/null 2>&1; then
        echo "Layout umschalten, wenn die App läuft: herdr-app do layout.switch --name thelad"
    fi
    exit "$rc"
}

# Alles in Funktionen: Bricht der Download mittendrin ab, wird nichts ausgeführt.
main() {
    local a
    for a in "$@"; do
        case "$a" in
        -n | --dry-run) DRY_RUN=1 ;;
        -y | --yes) YES=1 ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "Unbekannte Option: $a" >&2
            usage >&2
            exit 2
            ;;
        esac
    done
    if [ "$(id -u)" = 0 ]; then
        echo "Bitte als normaler Benutzer starten, nicht mit sudo." >&2
        exit 1
    fi
    if [ "$(uname -s)" != Linux ] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then
        echo "Dieses Skript ist für Linux ohne WSL. Für Windows/WSL: $URL#schnellstart-windowswsl" >&2
        exit 1
    fi
    if [ -n "$ROOT" ] && [ -x "$ROOT/profiles/linux/install.sh" ]; then einrichten; else holen; fi
}

main "$@"
