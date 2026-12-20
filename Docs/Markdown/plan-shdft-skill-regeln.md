# Handwerk vor dem Diff: Skill-Regeln und Statuszeile nachziehen

## Annahme

- Der lokale Arbeitsstand (vier Regelzeilen in `home/.agents/AGENTS.md`, Statuszeilen-Erweiterung in `home/.claude/statusline.sh`) soll unverändert ins Repo, ohne Umformulierung.
- `home/.claude/settings.json` ist ein Whitelist-Key-Merge, Hooks gehören laut README nicht ins Repo.

## Zwei Wege

1. Auftragsweg: Patch 1:1 übernehmen, Hook und settings-Eintrag weglassen, weil das Repo keine Hooks verwaltet.
2. Nicht aus dem Auftrag: den Hook trotzdem unter `home/.claude/hooks/` versionieren und `hooks` in settings.json eintragen.

Ich nehme Weg 1. Weg 2 widerspricht der README-Zeile "Keine `permissions`- und `hooks`-Blöcke in Claude-Settings" und dem Whitelist-Merge des Updaters.

## Ablehnung

- Ein Hook im Repo, den der Updater nie einträgt.
- Eine Statuszeile, die ohne Hook leer bleibt, aber Fehler wirft: sie prüft die State-Datei und bleibt dann stumm.
- `home/.pi/agent/models.json` im Diff.

## Nachweis

```bash
bash tests/run.sh
bash -n home/.claude/statusline.sh
git diff --stat origin/main
```

## Grenze

Nur `home/.agents/AGENTS.md`, `home/.claude/statusline.sh` und diese Plandatei. Keine Hooks, keine settings.json, keine models.json, kein Installer.
