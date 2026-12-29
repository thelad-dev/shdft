#!/usr/bin/env bash
# Tests für install.sh im Wurzelordner, profiles/linux/install.sh und profiles/shared/install-tools.sh mit
# Wegwerf-Home, ohne Netz und ohne root: curl, sudo und die Paketwerkzeuge sind Attrappen.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
BASE=$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX")
trap 'rm -rf "$BASE"' EXIT
unset XDG_DATA_HOME XDG_CONFIG_HOME SHDFT_REPO SHDFT_REF NVM_DIR SHDFT_FEHLER

fail=0
check() {
    if [ "$2" = "$3" ]; then return; fi
    fail=1
    printf 'FEHLER: %s\n    erwartet: %s\n    erhalten: %s\n' "$1" "$2" "$3" >&2
}
neu() {
    H=$BASE/$1
    mkdir -p "$H"
    printf '[[ $- != *i* ]] && return\n' >"$H/.bashrc"
    printf '[[ -f ~/.bashrc ]] && . ~/.bashrc\n' >"$H/.bash_profile"
}
lauf() { OUT=$(env HOME="$H" PATH="$BASE/bin:/usr/bin:/bin" setsid -w "$@" 2>&1 </dev/null) && RC=0 || RC=$?; }
stand() { (cd "$H" && find . \( -type f -o -type l \) -printf '%p %l ' -type f -exec sha256sum {} \; -o -type l -printf '%p %l\n' | sort); }
hat() { grep -qF -- "$1" <<<"$OUT" && echo ja || echo nein; }

# curl liefert Attrappen der Hersteller-Installer; NETZ=aus lässt jeden Abruf scheitern.
mkdir -p "$BASE/bin"
cat >"$BASE/bin/curl" <<'ATTRAPPE'
#!/bin/bash
ziel="" url="${!#}"
while [ $# -gt 0 ]; do [ "$1" = -o ] && ziel=$2; shift; done
[ "${NETZ:-}" != aus ] || exit 6
case "$url" in
*nvm-sh*) cat >"$ziel" <<'NVM'
[ "${PROFILE:-}" = /dev/null ] || echo 'nvm-Zeile' >>~/.bashrc
cat >"$NVM_DIR/nvm.sh" <<'SH'
nvm() {
    d=$NVM_DIR/versions/node/v24.0.0/bin
    case $1 in
    which) [ -x $d/node ] && echo $d/node ;;
    install) mkdir -p $d; for p in node npx; do printf '#!/bin/sh\n' >$d/$p; done
        printf '#!/bin/sh\nd=$(dirname "$0")\nprintf "#!/bin/sh\\n" >$d/quota-axi; chmod +x $d/quota-axi\n' >$d/npm; chmod +x $d/* ;;
    esac
}
SH
NVM
    ;;
*claude.ai*) echo 'mkdir -p ~/.local/bin; printf "#!/bin/sh\n" >~/.local/bin/claude; chmod +x ~/.local/bin/claude' >"$ziel" ;;
*/ssh-sync/*manifest.json) printf '{"version":"1","assets":[{"filename":"ssh-sync-linux-amd64","sha256":"0"}]}' >"$ziel" ;;
*cosign*|*sigstore*) echo falsch >"$ziel" ;;
*pi.dev*) echo 'if ( : <>/dev/tty ) 2>/dev/null; then echo "FRAGE AM TERMINAL"; exit 1; fi; printf "#!/bin/sh\n" >~/.local/bin/pi; chmod +x ~/.local/bin/pi' >"$ziel" ;;
*) exit 22 ;;
esac
ATTRAPPE
for p in sudo pacman systemctl; do printf '#!/bin/sh\nexit 0\n' >"$BASE/bin/$p"; done
printf '#!/bin/sh\necho init\n' >"$BASE/bin/ps"
printf '#!/bin/sh\necho "install ok installed"\n' >"$BASE/bin/dpkg-query"
printf '#!/bin/sh\nexit 1\n' >"$BASE/bin/fc-list"
chmod +x "$BASE"/bin/*

neu trocken
vorher=$(stand)
lauf "$ROOT/install.sh" --dry-run
check "Trockenlauf: Exit" 0 "$RC"
check "Trockenlauf: schreibt nichts" "$vorher" "$(stand)"

lauf "$ROOT/install.sh"
check "ohne Terminal und ohne --yes: Exit" 2 "$RC"
check "ohne Terminal und ohne --yes: schreibt nichts" "$vorher" "$(stand)"

# Schrift, Herdr und ssh-sync scheitern (Download oder Prüfsumme), alles andere läuft trotzdem.
neu teils
lauf "$ROOT/install.sh" --yes
check "Teilfehler: Exit" 1 "$RC"
check "Teilfehler: genau Schrift, Herdr und ssh-sync genannt" "  - Hack Nerd Font
  - herdr-core
  - ssh-sync" "$(sed -n '/^Nicht alles hat geklappt/,/^Noch einmal/p' <<<"$OUT" | grep '^  - ')"
check "Teilfehler: Werkzeuge sind da" "claude node npm npx pi quota-axi" "$(cd "$H/.local/bin" && echo claude node npm npx pi quota-axi | xargs -n1 ls | paste -sd' ')"
check "ssh-sync: falsches cosign wird nicht ausgeführt, nichts installiert" ja-nein "$(hat 'Prüfsumme von cosign')-$([ -e "$H/.local/bin/ssh-sync" ] && echo ja || echo nein)"
check "Pi-Installer hat kein Terminal" nein "$(hat 'FRAGE AM TERMINAL')"
check "nvm schreibt nichts in .bashrc" 0 "$(grep -c nvm-Zeile "$H/.bashrc")"
check "nvm wird einmal geladen" 1 "$(grep -c 'nvm\.sh' "$H/.bashrc")"
check "Login-Shell ohne Terminal findet claude" "$H/.local/bin/claude" "$(env -i HOME="$H" PATH=/usr/bin:/bin bash -lc 'command -v claude')"
vorher=$(stand)
lauf "$ROOT/install.sh" --yes
check "Wiederholung ändert nichts" "$vorher" "$(stand)"
lauf "$ROOT/profiles/linux/install.sh" --uninstall
check "Rückbau entfernt den Block aus .bash_profile" 0 "$(grep -c shdft-profile "$H/.bash_profile")"

# Vorhandenes ssh-sync samt Dienst bleibt.
neu ssh-sync-da
mkdir -p "$H/.local/bin" "$H/.config/systemd/user"
echo eigenes >"$H/.local/bin/ssh-sync"
echo eigener >"$H/.config/systemd/user/ssh-sync.service"
vorher=$(stand)
lauf "$ROOT/profiles/shared/install-ssh-sync.sh"
check "ssh-sync vorhanden: Exit" 0 "$RC"
check "ssh-sync vorhanden: bleibt" "$vorher" "$(stand)"

# Über eine Pipe gestartet zählt nicht der Ordner, in dem man steht, auch wenn er ein (alter) Klon ist.
neu alter-klon
mkdir -p "$H/alt/profiles/linux"
printf '#!/bin/sh\necho ALTER KLON\n' >"$H/alt/profiles/linux/install.sh"
chmod +x "$H/alt/profiles/linux/install.sh"
lauf bash -c "cd '$H/alt' && bash <'$ROOT/install.sh'"
check "Pipe in altem Klon: fragt ganz normal nach" ja "$(hat 'Kein Terminal für die Rückfrage')"

# Eigene Links bleiben, Links von shdft folgen einer neuen Node-Fassung.
neu eigene-links
mkdir -p "$H/.local/bin"
ln -s /usr/bin/true "$H/.local/bin/node"
ln -s "$H/.nvm/versions/node/v24.0.1/bin/npm" "$H/.local/bin/npm"
lauf "$ROOT/profiles/shared/install-tools.sh"
check "eigener Link bleibt" /usr/bin/true "$(readlink "$H/.local/bin/node")"
check "alter nvm-Link wird erneuert" "$H/.nvm/versions/node/v24.0.0/bin/npm" "$(readlink "$H/.local/bin/npm")"

neu ohne-netz
lauf env NETZ=aus "$ROOT/profiles/shared/install-tools.sh"
check "ohne Netz: Exit" 1 "$RC"
check "ohne Netz: Folgeschritt mit Grund genannt" ja "$(hat 'Pi (Node fehlt)')"

# Über eine Pipe gestartet, ohne Klon daneben: Frage kommt vom Terminal, vorab Getipptes zählt nicht.
cat >"$BASE/tippen.py" <<'PY'
import os, pty, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", "-c", "sleep 0.5; cat \"$0\" | bash", sys.argv[1]])
os.write(fd, b"j\n")
aus = b""
while True:
    try:
        teil = os.read(fd, 4096)
    except OSError:
        break
    if not teil:
        break
    aus += teil
    if b"[j/N]" in aus and b"n\r" not in aus.split(b"[j/N]")[1]:
        time.sleep(0.3)
        os.write(fd, b"n\n")
print(aus.decode())
PY
neu pipe
OUT=$(env HOME="$H" PATH="$BASE/bin:/usr/bin:/bin" timeout 20 python3 "$BASE/tippen.py" "$ROOT/install.sh")
check "Pipe: fragt am Terminal, n bricht ab" ja "$(hat 'Abgebrochen, nichts geändert.')"
check "Pipe: kein Klon angelegt" nein "$([ -e "$H/shdft" ] && echo ja || echo nein)"

[ "$fail" = 0 ] && echo "install: alle Prüfungen bestanden"
exit "$fail"
