#!/usr/bin/env bash
# Tests für die Rückfrage und die Fehlerbehandlung in profiles/*/install-sudo.sh, ohne root.
# Die Funktion step wird einzeln in einem Pseudoterminal ausgeführt.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
BASE=$(mktemp -d "${TMPDIR:-/tmp}/install-sudo-test.XXXXXX")
trap 'rm -rf "$BASE"' EXIT

fail=0
check() {
    if [ "$2" = "$3" ]; then return; fi
    fail=1
    printf 'FEHLER: %s\n    erwartet: %s\n    erhalten: %s\n' "$1" "$2" "$3" >&2
}

# Tippt etwas, bevor das Skript fragt, und antwortet erst auf die sichtbare Frage.
cat >"$BASE/tippen.py" <<'PY'
import os, pty, select, sys, time
vorab, skript = sys.argv[1].encode().decode("unicode_escape").encode(), sys.argv[2]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", skript])
os.write(fd, vorab)
aus, beantwortet, ende = b"", False, time.time() + 20
while time.time() < ende:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            teil = os.read(fd, 4096)
        except OSError:
            break
        if not teil:
            break
        aus += teil
    if not beantwortet and "[j/N]".encode() in aus:
        time.sleep(0.3)
        os.write(fd, b"j\n")
        beantwortet = True
sys.stdout.buffer.write(aus)
PY

for profil in linux windows-wsl; do
    {
        echo 'set -euo pipefail'
        # shellcheck disable=SC2016
        echo 'DRY_RUN=0; YES=0; FEHLER=(); gescheitert() { FEHLER+=("$1"); }'
        echo 'sleep 0.5'
        sed -n '/^step() {/,/^}/p' "$ROOT/profiles/$profil/install-sudo.sh"
        echo 'step "Probe" "" "echo GELAUFEN"'
    } >"$BASE/$profil.sh"
    for vorab in '\n' './install.sh --dry-run\n\n' 'rest ohne enter'; do
        aus=$(python3 "$BASE/tippen.py" "$vorab" "$BASE/$profil.sh")
        check "$profil: vorab getippt ($vorab), j zählt" 1 "$(grep -c '^GELAUFEN' <<<"$aus")"
    done
    # Antworten aus einer Pipe sind Absicht und bleiben.
    check "$profil: Antwort aus einer Pipe" 1 "$(echo j | bash "$BASE/$profil.sh" | grep -c '^GELAUFEN')"
done

# Ein gescheiterter Schritt hält die übrigen nicht auf, das Skript endet mit 1 und nennt ihn.
mkdir -p "$BASE/bin" "$BASE/home"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s"\ncase "$*" in *pacman*|*apt-get*|*dnf*|*zypper*) exit 1 ;; esac\n' "$BASE/sudo.log" >"$BASE/bin/sudo"
printf '#!/bin/sh\nexit 1\n' >"$BASE/bin/pacman"
printf '#!/bin/sh\nexit 1\n' >"$BASE/bin/dpkg-query"
printf '#!/bin/sh\necho init\n' >"$BASE/bin/ps"
chmod +x "$BASE"/bin/*
aus=$(env HOME="$BASE/home" PATH="$BASE/bin:/usr/bin:/bin" "$ROOT/profiles/linux/install-sudo.sh" --yes 2>&1)
check "Fehlschlag: Exit" 1 "$?"
check "Fehlschlag: benannt" 1 "$(sed -n '/^Fehlgeschlagen:/,$p' <<<"$aus" | grep -c '^  - Pakete')"
check "Fehlschlag: nächster Schritt läuft trotzdem" 1 "$(grep -c "ln -sfn $BASE/home/.local/bin/claude" "$BASE/sudo.log")"
check "Arch: nie nur die Paketliste auffrischen" 0 "$(grep -c 'pacman -Sy ' "$BASE/sudo.log")"

# Strg+C im Paketwerkzeug: pacman räumt auf und endet selbst, danach darf nichts mehr folgen.
: >"$BASE/sudo.log"
printf '#!/bin/bash\necho "$*" >>"%s"\ncase "$*" in *pacman*) trap "exit 130" INT; sleep 5 & wait ;; esac\n' "$BASE/sudo.log" >"$BASE/bin/sudo"
cat >"$BASE/strgc.py" <<'PY'
import os, pty, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
time.sleep(2)
os.write(fd, b"\x03")
try:
    while os.read(fd, 4096):
        pass
except OSError:
    pass
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) & 255)
PY
env HOME="$BASE/home" PATH="$BASE/bin:/usr/bin:/bin" python3 "$BASE/strgc.py" "$ROOT/profiles/linux/install-sudo.sh" --yes
check "Strg+C: Exit" 130 "$?"
check "Strg+C: kein Vollupdate, kein weiterer Schritt" 1 "$(wc -l <"$BASE/sudo.log")"

[ "$fail" = 0 ] && echo "install-sudo: alle Prüfungen bestanden"
exit "$fail"
