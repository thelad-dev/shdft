# Handwerk vor dem Diff: grep ohne Pipe unter pipefail

## Annahme

- `tests/shdftupdate.test.sh` und `profiles/shared/shdftupdate.sh` laufen mit `set -o pipefail`.
- `printf '%s\n' "$text" | grep -q ...` kann dann trotz Treffer scheitern: `grep -q` beendet sich beim ersten Treffer, ein noch ausstehender Schreibvorgang von `printf` bekommt SIGPIPE (141), und die Pipeline gilt als fehlgeschlagen.
- Nachgestellt mit kleiner Ausgabe: 4 von 3000 Laeufen falsch rot; mit grosser Ausgabe 50 von 50. Die Testsuite mit rund 585 Pruefungen war dadurch in zwei Laeufen hintereinander mit 3 und 4 Fehlschlaegen rot, obwohl der gesuchte Text jeweils in der Ausgabe stand.

## Zwei Wege

1. `grep` liest den Text per Here-String (`grep -q -- "$muster" <<<"$text"`). Keine Pipe, also kein SIGPIPE; der Here-String haengt wie `printf '%s\n'` genau einen Zeilenumbruch an.
2. `pipefail` in den Pruefhelfern lokal abschalten.

Ich nehme Weg 1, weil er die Ursache entfernt und `pipefail` fuer alle anderen Pipelines erhalten bleibt. Weg 2 lasse ich, weil er das Verhalten nur an einer Stelle versteckt und bei `assert_lacks` echte Treffer weiter verdecken koennte.

## Ablehnung

- Eine Aenderung an anderen Pruefungen oder an der Logik von `shdftupdate.sh`.
- Ein Test, der nur den Quelltext nach dem neuen Muster durchsucht.

## Nachweis

```bash
bash tests/run.sh   # mehrmals hintereinander: alle Pruefungen gruen, shellcheck ohne Meldung
```

## Grenze

- Nur `tests/shdftupdate.test.sh` (`assert_match`, `assert_lacks`) und `profiles/shared/shdftupdate.sh` Zeile 589.
- Keine anderen Dateien, keine Aenderung am gemeldeten Verhalten.
