# Handwerk vor dem Diff: Statuszeile schonend, neuestes Board

Ziel: Die Statuszeile zeigt das neueste statt des ältesten noch offenen Lavish-Boards, und ein Aufruf liest seine Werte mit einem einzigen `jq` statt mit rund einem Dutzend. Die übrige Ausgabe bleibt gleich.

## Annahme

- "Neueste" zählt wie bisher "älteste" nach Anlage der Datei (Geburtszeit, sonst Änderungszeit), nicht nach letzter Änderung.
- Kein Wert im Sitzungs-JSON enthält einen Zeilenumbruch; ein Wert je Zeile genügt als Trennung.
- bash 3.2 (macOS) muss weiter reichen, also kein `mapfile`.

## Zwei Wege

1. Auftragsweg: ein `jq`-Aufruf gibt alle Werte zeilenweise aus, eine Folge von `read` übernimmt sie. Der Rückfall auf `quota.json` bekommt ebenso einen einzigen Aufruf.
2. Anderer Weg: die ganze Zeile zwischenspeichern und nur alle paar Sekunden neu bauen.

Ich nehme Weg 1. Weg 2 bräuchte einen Zwischenspeicher je Sitzung samt Ablauf, und der Countdown stünde zwischendurch.

## Ablehnung

- `eval` über `jq @sh`: unnötig, `read` genügt.
- Weitere Umbauten an `date`, `stat` und `find` im selben Diff: nicht gefragt, nur im Bericht beziffern.

## Nachweis

`bash tests/run.sh`; dazu alte und neue Fassung mit denselben Eingaben bei fester Uhr Byte für Byte vergleichen und Prozesse und Zeit je Aufruf messen.

## Grenze

Nur `home/.local/bin/fm-board-link`, `home/.claude/statusline.sh`, der Kommentar in `home/.local/bin/board`, ein Satz in `home/.agents/AGENTS.md` und `tests/board-link.test.sh`. `refreshInterval`, Sperren, Guthaben- und CPU/RAM-Feld bleiben unverändert.
