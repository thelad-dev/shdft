# Handwerk vor dem Diff: Aenderungen aus dem Prompt-Audit 2026-12-13

## Annahme

- `home/.claude/CLAUDE.md` und `home/.agents/AGENTS.md` im Repo sind die Ziele der Symlinks `~/.claude/CLAUDE.md`, `~/.agents/AGENTS.md` und `~/.pi/agent/AGENTS.md`; keine andere Datei im Repo spiegelt die beiden Passagen (nur der historische Plan `plan-regeln-einkippen-20261017.md` erwaehnt DeepAPI, er bleibt).
- Die umgebenden Zeilen beider Passagen sind englisch; der neue Text bleibt englisch, damit der Block in sich lesbar bleibt und das folgende "Never ignore such a problem" weiter auf die neue Zeile passt.
- Der erste Punkt des DeepAPI-Blocks (Skill-Pfad, vor dem ersten Aufruf lesen) bleibt, weil er nicht im Widerspruch steht und der Skill die Endpunkte nennt.

## Zwei Wege

1. Die fuenf Nutzungszeilen des DeepAPI-Blocks durch zwei Zeilen ersetzen (nur auf Ansage, sonst lokal oder offen ungeprueft, nie fuer die CVE-Wache; auf Ansage die Endpunkte) und die UI-Pruefzeile in `AGENTS.md` durch eine pruefbare Zeile ersetzen.
2. Den DeepAPI-Block ganz streichen und nur auf die Vorrang-Zeile in `AGENTS.md` verweisen.

Ich nehme Weg 1, weil der Auftrag die Endpunkte auf Ansage ausdruecklich beschreibt und die Zeilen zu Guthaben, Zugangsdaten und `source ~/.deepapi/env` bleiben sollen. Weg 2 lasse ich, weil er diese Angaben verliert.

## Ablehnung

- Geaenderte Zeilen zu Guthaben, Zugangsdaten oder `source ~/.deepapi/env`.
- Aenderungen an der DeepAPI-Vorrang-Zeile, an Board gegen Chat, Worker-Laufzeit oder fresh-Review.
- Tabs, Gedankenstriche, Klarnamen oder interne Hostnamen im Text.

## Nachweis

```bash
git diff --stat main   # nur die beiden Regeldateien und dieser Plan
git diff main -- home/.claude/CLAUDE.md | grep '^[-+]' # nur Nutzungszeilen, die drei Zeilen unveraendert
grep -nP '\t|\x{2014}|\x{2013}' home/.claude/CLAUDE.md home/.agents/AGENTS.md  # leer
readlink -f ~/.claude/CLAUDE.md ~/.agents/AGENTS.md ~/.pi/agent/AGENTS.md
bash tests/run.sh
```

## Grenze

- Nur `home/.claude/CLAUDE.md`, `home/.agents/AGENTS.md` und dieser Plan.
- Keine Symlinks, Installer, Skills oder Tests; kein Merge, kein Push auf den Default-Branch.
