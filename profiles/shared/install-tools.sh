#!/usr/bin/env bash
# Installiert die Werkzeuge für den aktuellen Benutzer (ohne root): nvm mit Node 24, Claude Code, Pi und quota-axi,
# dazu Links nach ~/.local/bin für Shells, die nvm nicht laden. Was schon da ist, bleibt, wie es ist.
# nvm schreibt nichts in ~/.bashrc: das Laden steht schon im Block shdft-profile.
set -euo pipefail

usage() {
    cat <<'HILFE'
Aufruf: install-tools.sh [--dry-run]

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
    echo "Bitte als normaler Benutzer starten, nicht mit sudo: die Werkzeuge gehören ins eigene Home." >&2
    exit 1
fi

# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/schritte.sh"

NVM_VERSION=v0.40.3
NODE_VERSION=24
BIN="$HOME/.local/bin"
export NVM_DIR="$HOME/.nvm"
export PATH="$BIN:$PATH"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

report() { printf '  %-12s %s\n' "$1" "$2"; }

fremd() { # Shell URL: Installer des Herstellers laden und ohne Terminal ausführen, dann stellt er keine Rückfragen
    local pid rc=0
    curl -fsSL --retry 3 --retry-delay 2 -o "$work/installer" "$2"
    setsid "$1" "$work/installer" </dev/null &
    pid=$!
    # Strg+C erreicht ihn dort nicht, deshalb hier beenden.
    trap 'kill -- "-$pid" 2>/dev/null; exit 130' INT TERM
    wait "$pid" || rc=$?
    trap - INT TERM
    return "$rc"
}

node_bin() { # Ordner von Node $NODE_VERSION, leer ohne
    [ -s "$NVM_DIR/nvm.sh" ] || return 0
    (
        set +eu
        # shellcheck disable=SC1091
        . "$NVM_DIR/nvm.sh" --no-use
        node=$(nvm which "$NODE_VERSION" 2>/dev/null) && [ -x "$node" ] && dirname "$node"
        true
    )
}

nvm_node() {
    if [ ! -s "$NVM_DIR/nvm.sh" ]; then
        mkdir -p "$NVM_DIR"
        PROFILE=/dev/null fremd bash "https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh"
    fi
    (
        set +eu
        # shellcheck disable=SC1091
        . "$NVM_DIR/nvm.sh" --no-use
        nvm install "$NODE_VERSION"
    )
}

claude_code() { fremd bash https://claude.ai/install.sh; }
pi_agent() { fremd sh https://pi.dev/install.sh; }
quota() { npm install -g --no-fund --no-audit quota-axi </dev/null; }

werkzeug() { # Name Programm Funktion
    if [ -x "$2" ]; then
        report "unverändert" "$1"
    elif [ "$DRY_RUN" = 1 ]; then
        report "würde" "$1 installieren"
    else
        report "installiere" "$1"
        schritt "$1" "$3"
    fi
}

links() {
    local b target
    for b in node npm npx quota-axi; do
        target="$NODE_BIN/$b"
        [ -e "$target" ] || continue
        if [ "$(readlink "$BIN/$b" 2>/dev/null)" = "$target" ]; then
            report "unverändert" ".local/bin/$b"
        elif [ -e "$BIN/$b" ] && [[ "$(readlink "$BIN/$b")" != "$NVM_DIR"/* ]]; then
            report "übersprungen" ".local/bin/$b ist etwas Eigenes und bleibt"
        elif [ "$DRY_RUN" = 1 ]; then
            report "würde" ".local/bin/$b -> $target verlinken"
        else
            mkdir -p "$BIN"
            ln -sfn "$target" "$BIN/$b"
            report "verlinkt" ".local/bin/$b -> $target"
        fi
    done
}

echo "Werkzeuge:"
NODE_BIN=$(node_bin)
werkzeug "nvm mit Node $NODE_VERSION" "${NODE_BIN:-/nicht-da}/node" nvm_node
werkzeug "Claude Code" "$BIN/claude" claude_code
NODE_BIN=$(node_bin)
if [ -n "$NODE_BIN" ] || [ "$DRY_RUN" = 1 ]; then
    PATH="${NODE_BIN:-/nicht-da}:$PATH"
    pi=$(command -v pi || true)
    [[ "$pi" != /mnt/* ]] || pi="" # unter WSL steht auch ein Pi aus Windows im PATH
    werkzeug "Pi" "$pi" pi_agent
    werkzeug "quota-axi" "${NODE_BIN:-/nicht-da}/quota-axi" quota
    if [ -n "$NODE_BIN" ]; then links; else report "würde" "node, npm, npx und quota-axi nach .local/bin verlinken"; fi
else
    gescheitert "Pi (Node fehlt)"
    gescheitert "quota-axi (Node fehlt)"
fi
abschluss
