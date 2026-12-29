# Handwerk vor dem Diff: Linux mit einem Aufruf einrichten

Ziel: Auf einem frischen EndeavourOS mit KDE genügt eine Zeile, danach ist alles eingerichtet. Abbrechen und noch einmal starten schadet nie.

## Annahme

- `curl` ist da (EndeavourOS bringt es mit), `git` kann fehlen. Der Benutzer darf `sudo`.
- Der Klon liegt in `~/shdft`. Dort sucht ihn auch `/shdftupdate`. Ein vorhandener Klon unter `~/shdft` oder `~/workspaces/shdft` wird benutzt.
- herdr-app merkt sich das gewählte Layout in `shared.json` unter `layout` (Quelltext 0.1.21, `load_initial_layout`). Steht dort `thelad`, öffnet sie beim ersten Start damit.
- Der Pi-Installer fragt über `/dev/tty` nach. Ohne Terminal nimmt er die Vorgaben.

## Zwei Wege

1. Ein `install.sh` im Wurzelordner, das alles selbst macht.
2. Ein dünnes `install.sh` im Wurzelordner, das holt, einmal fragt, die vorhandenen Installer nacheinander aufruft und zusammenfasst. Der Werkzeug-Block der README wird `profiles/shared/install-tools.sh`.

Ich nehme Weg 2: nichts steht doppelt, und unter WSL ersetzt `install-tools.sh` denselben fehlerhaften Block. Ein Werkzeug wie Ansible lasse ich weg, es müsste auf dem frischen System selbst erst eingerichtet werden.

ssh-sync kommt aus dem signierten GitHub-Release statt aus dem Installer eines Portals: So steht keine Portal-Adresse im Repo, und die Prüfung der Herkunft mit cosign bleibt. Der Portal-Installer als Angabe beim Start wäre ein zweiter Handgriff.

## Ablehnung

- `pacman -Sy <paket>`: Teil-Upgrade. Stattdessen `-S`, und nur wenn das scheitert `-Syu`.
- Ein Fehler, der die übrigen Schritte mitreißt oder in der Ausgabe untergeht.
- Rückfragen fremder Installer mitten im Lauf.
- Ein vom Nutzer gewähltes Layout überschreiben.

## Nachweis

`bash tests/run.sh`. Dazu in Containern mit systemd (Arch, Debian) die Zeile aus der README mit normalem Benutzer und sudo-Passwort: erster Lauf, Abbruch und Wiederholung, dritter Lauf ohne Änderung, `--dry-run` ohne Schreibzugriff, danach Login- und interaktive Shell, Dienst und die App auf einem virtuellen Bildschirm.

## Grenze

Nicht angefasst: der Ablauf unter Windows/WSL (außer der Rückfrage in `install-sudo.sh` und dem Verweis auf die Werkzeuge), die Regeltexte, `/shdftupdate`. Altes Herdr auf einem Rechner wird nicht deinstalliert.
