# Handwerk vor dem Diff: drei lokal gefuehrte Regeln ins Repo

## Annahme

- `home/.agents/AGENTS.md` ist das Ziel der Symlinks `~/.agents/AGENTS.md`, `~/AGENTS.md` und `~/.pi/agent/AGENTS.md`; die drei Regeln stehen bisher nur als nicht committete Aenderung im lokalen Klon und blockieren dort den Fast-Forward von `shdftupdate`.
- Das Repo ist oeffentlich. Die feste Eroeffnungsformel fuer Nachrichten nach extern und der Name des Skills, der sie vorgibt, bleiben deshalb lokal und unversioniert; im Repo steht nur der Verweis auf `~/.agents/vorstellungszeile.txt` und die Pflicht, den lokalen Vorstellungs-Skill zu benutzen.
- Regel 1 (Transferordner) und Regel 2 (Ablage der Berichte) werden wortgleich uebernommen.

## Zwei Wege

1. Regel 3 nennt weder Skillnamen noch Formel: der Skill wird ueber seine Beschreibung gefunden (sie nennt die Formel), die Formel steht in Zeile 1 der lokalen Datei, und beide muessen uebereinstimmen.
2. Regel 3 wortgleich aus der lokalen Datei uebernehmen, mit Skillnamen und Formel im Text.

Ich nehme Weg 1, weil Weg 2 einen Namen in ein oeffentliches Repo bringt, den das Repo bisher bewusst nicht enthaelt. Weg 1 behaelt dabei die Rueckfallregel aus der bisherigen Fassung (fehlt etwas, wird nicht gesendet, sondern nachgefragt) und ergaenzt den Fall, dass Datei und Skill verschiedene Formeln nennen.

## Ablehnung

- Ein Name, eine Mailadresse, ein interner Hostname oder eine IP im Regeltext oder in diesem Plan.
- Aenderungen an anderen Zeilen von `AGENTS.md`, an `home/.pi/agent/models.json` oder an `settings.json`.
- Eine Regel, die auf einen Skill verweist, ohne zu sagen, was gilt, wenn er auf einem Rechner fehlt.
- Tabs oder Gedankenstriche.

## Nachweis

```bash
git diff --stat origin/main            # nur home/.agents/AGENTS.md und dieser Plan
git diff origin/main | grep '^+' | grep -n -i -E '192\.168|apikey|@'            # leer
git diff origin/main | grep -nP '\t|\x{2014}|\x{2013}'                         # leer
bash tests/run.sh
```

Dazu eine lokale Pruefung des Diffs auf Namen; ihr Suchmuster steht bewusst nicht in diesem Plan.

## Grenze

- Nur `home/.agents/AGENTS.md` (drei Stellen) und dieser Plan.
- `shdftupdate.sh`, Tests, Pi- und Claude-Einstellungen bleiben unveraendert.
- Die lokale Datei `~/.agents/vorstellungszeile.txt` und der lokale Skill liegen ausserhalb des Repos und sind nicht Teil dieses Diffs.
