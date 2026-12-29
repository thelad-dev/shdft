#!/usr/bin/env bash
# Installiert ssh-sync für den aktuellen Benutzer (ohne root) aus dem signierten GitHub-Release und legt den
# Benutzerdienst an, ohne ihn zu starten: Erst braucht das Gerät seine config.json und ssh-sync unlock.
# Herkunft: cosign (feste Version, Prüfsumme hier) prüft, dass der Release-Workflow des Repos das Manifest
# signiert hat; die Prüfsumme des Programms steht im Manifest. Identität und Version von cosign wie in
# docs/release-signing.md und internal/api/cosign_bootstrap.go von ssh-sync.
# Eine vorhandene Installation bleibt, wie sie ist: ssh-sync aktualisiert sich mit "ssh-sync update".
set -euo pipefail

usage() {
    cat <<'HILFE'
Aufruf: install-ssh-sync.sh [--dry-run]

  --dry-run   nur anzeigen, was geschehen würde; lädt nichts herunter
  -h, --help  diese Hilfe
HILFE
}

DRY_RUN=0
for arg in "$@"; do
    case "$arg" in
    -n | --dry-run) DRY_RUN=1 ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        echo "Unbekannte Option: $arg" >&2
        usage >&2
        exit 2
        ;;
    esac
done

if [ "$(id -u)" = 0 ]; then
    echo "Bitte als normaler Benutzer starten, nicht mit sudo: ssh-sync gehört ins eigene Home." >&2
    exit 1
fi

RELEASE=https://github.com/thelad-dev/ssh-sync/releases/latest/download
IDENTITY='^https://github\.com/thelad-dev/ssh-sync/\.github/workflows/release\.yml@refs/tags/v[0-9]+\.[0-9]+\.[0-9]+$'
ISSUER=https://token.actions.githubusercontent.com
COSIGN_VERSION=v3.1.4
BIN="$HOME/.local/bin/ssh-sync"
UNIT="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/ssh-sync.service"

report() { printf '  %-12s %s\n' "$1" "$2"; }

case "$(uname -m)" in
x86_64 | amd64)
    ARCH=amd64
    COSIGN_SHA256=424e2c97d0b45fd7a6b608a87f090f35633f4c23ece5f092d48bba11aaf4bbfa
    ;;
aarch64 | arm64)
    ARCH=arm64
    COSIGN_SHA256=ade83b7aac62e131cacfe96d958948b2150cc9efec46a570a2649b8e27dedad2
    ;;
*)
    report "übersprungen" "ssh-sync: für $(uname -m) gibt es keine Fassung"
    exit 0
    ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

laden() { curl -fsSL --retry 3 --retry-delay 2 -o "$work/$2" "$1/$2"; }

pruefen() { # Datei Prüfsumme
    local got
    got=$(sha256sum "$work/$1" | cut -d' ' -f1)
    if [ -z "$2" ] || [ "$got" != "$2" ]; then
        echo "Fehler: Prüfsumme von $1 stimmt nicht: erwartet ${2:-(keine im Manifest)}, erhalten $got" >&2
        exit 1
    fi
}

installieren() {
    local asset="ssh-sync-linux-$ARCH" cosign="cosign-linux-$ARCH"
    laden "https://github.com/sigstore/cosign/releases/download/$COSIGN_VERSION" "$cosign"
    pruefen "$cosign" "$COSIGN_SHA256"
    chmod 755 "$work/$cosign"
    laden "$RELEASE" manifest.json
    laden "$RELEASE" manifest.json.sigstore.json
    if ! "$work/$cosign" verify-blob --bundle "$work/manifest.json.sigstore.json" \
        --certificate-identity-regexp "$IDENTITY" --certificate-oidc-issuer "$ISSUER" "$work/manifest.json"; then
        echo "Fehler: Die Signatur von ssh-sync stimmt nicht, nichts installiert." >&2
        exit 1
    fi
    laden "$RELEASE" "$asset"
    pruefen "$asset" "$(jq -r --arg name "$asset" '.assets[] | select(.filename == $name) | .sha256' "$work/manifest.json")"
    mkdir -p "$(dirname "$BIN")"
    install -m 755 "$work/$asset" "$BIN.shdft-neu"
    mv -f "$BIN.shdft-neu" "$BIN"
    report "installiert" "ssh-sync $(jq -r .version "$work/manifest.json"), Signatur geprüft"
}

if [ -e "$BIN" ] || command -v ssh-sync >/dev/null 2>&1; then
    report "unverändert" "ssh-sync ist da"
elif [ "$DRY_RUN" = 1 ]; then
    report "würde" "ssh-sync installieren"
else
    installieren
fi

if [ -e "$UNIT" ]; then
    report "unverändert" "ssh-sync.service ist da"
elif [ "$DRY_RUN" = 1 ]; then
    report "würde" "ssh-sync.service anlegen, aber nicht starten"
elif [ -e "$BIN" ]; then
    mkdir -p "$(dirname "$UNIT")"
    cat >"$UNIT" <<'EINHEIT'
[Unit]
Description=ssh-sync Agent
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=%h/.local/bin/ssh-sync daemon
Restart=on-failure
RestartSec=15

[Install]
WantedBy=default.target
EINHEIT
    systemctl --user daemon-reload 2>/dev/null || true
    report "geschrieben" "ssh-sync.service (startet erst nach der Einrichtung)"
fi
