# Handwerk vor dem Diff: Statuszeile mit Countdowns und Restkontingent

Ziel: Die Statuszeile zeigt zwei befristete Countdowns (Reset-Frist 25.12.2026 08:59 MEZ, Ende der 2x-Aktion 04.01.2027 01:00 MEZ) und das verbleibende statt des verbrauchten Kontingents für Woche und Fünf-Stunden-Fenster.

## Annahme

- `rate_limits` im Sitzungs-JSON liefert den Verbrauch in Prozent; der Rest ist 100 minus gerundeter Verbrauch, nie unter 0.
- Mit offenem Board bleiben bei 179 Spalten nur rund 30 Zeichen übrig, die Countdowns müssen also kurz sein.

## Zwei Wege

1. `home/.claude/statusline.sh` erweitern: läuft schon jede Sekunde in jeder Sitzung und liest das Kontingent lokal.
2. Ein eigener Mod (Plugin mit eigener Leiste): zweite Anzeige, eigene Installation und eigener Rückbau für zwei Werte, die nach wenigen Tagen verschwinden.

Ich nehme Weg 1.

## Ablehnung

- Eine Prozentzahl ohne das Wort "frei": sie sähe aus wie der frühere Verbrauchswert.
- Fristen über `date -d` oder die Zeitzone des Rechners: feste Epoch-Werte genügen und laufen auch unter macOS.
- Neue Prozesse je Sekunde: die Uhrzeit wird einmal gelesen und für alle Countdowns benutzt.

## Nachweis

`bash tests/run.sh`, mit fester Uhr vor, zwischen und nach beiden Fristen, ohne `rate_limits` und bei schmaler Breite; dazu ein Lauf in einer echten Sitzung.

## Grenze

Nur `home/.claude/statusline.sh`, ein Satz in `README.md` und die Tests. Guthaben-, Board- und CPU/RAM-Feld, der Rückfall auf quota-axi und `settings.json` bleiben unverändert.
