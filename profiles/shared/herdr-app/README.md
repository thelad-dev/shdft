# Dateien für herdr-app

`install-herdr.sh` kopiert `layouts/`, `mods/` und `themes/` nach `~/.config/herdr-app/` und mischt `keys-zusatz.json` in die dortige `keys.json`. Kopien statt Links, weil die App in diesem Ordner selbst schreibt.

| Pfad | Zweck |
|---|---|
| `layouts/thelad.json` | Layout auf Grundlage des mitgelieferten `main` |
| `mods/tmux-prefix/` | Strg+B-Tasten |
| `mods/lad-status/` | Rechnername, Uhr, Tableiste bei einem Tab ausblenden, Fenster ohne Fokus abdunkeln, letzter Space |
| `themes/` | Grape und Dracula, je mit einer Fassung `-inaktiv` für das Fenster ohne Fokus |
| `keys-zusatz.json` | meine Tasten, nur im Layout `thelad` wirksam |
| `keys-standard.json` | Standardtasten von herdr-app 0.1.21, Grundlage für einen Rechner ohne `keys.json` |
| `werkzeug/` | erzeugt Themes und Layout neu, etwa nach einem App-Update |

## Herkunft und Lizenz

`layouts/thelad.json` und `keys-standard.json` stammen aus [herdr-app](https://github.com/herdrdev/herdr-app), `mods/tmux-prefix/` aus [herdr-layout-examples](https://github.com/herdrdev/herdr-layout-examples). Beide stehen unter Apache-2.0 (`LICENSE` hier und im Mod-Ordner). Layout und Mod habe ich geändert, `keys-standard.json` nicht. Die Farbwerte der Themes kommen aus WezTerm, die Flächen von Dracula aus Herdr 0.9.5. Alles andere steht unter der MIT-Lizenz des Repos.
