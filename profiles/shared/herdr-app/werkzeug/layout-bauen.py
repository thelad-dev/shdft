#!/usr/bin/env python3
"""Baut aus einem vorhandenen Layout (main oder einer Kopie davon) das eigene.

Aufruf: layout-bauen.py <ausgangslayout.json> <ziel.json> <titel>

Alles, was hier nicht genannt ist, bleibt wie im Ausgangslayout.
"""
import json
import sys

quelle, ziel, titel = sys.argv[1:4]
wurzel = json.load(open(quelle))


def finde(knoten, kennung):
    if knoten.get("id") == kennung:
        return knoten
    for kind in knoten.get("children", []):
        if treffer := finde(kind, kennung):
            return treffer
    return None


# WezTerm: Grape, Hack Nerd Font 11 pt (= 14.67 px bei 96 dpi), Unschärfe, rahmenlos.
wurzel.update({
    "title": titel,
    "theme": "grape",
    "font": "Hack Nerd Font",
    "font_size": 14.67,
    "font_weight": 400,
    "titlebar": "none",
    "window_blur": True,
    "terminal_opacity": 0,
})
# Die Grundfläche des Fensters trägt die Deckkraft. Jede weitere Fläche in
# derselben Farbe würde sie aufaddieren, deshalb fallen sie weg.
for kennung in ("root", "sheet"):
    finde(wurzel, kennung).pop("background", None)
finde(wurzel, "sheet").pop("corners", None)  # wirkungslos mit Unschärfe

haupt = finde(wurzel, "main")
haupt.pop("background", None)
rahmen = haupt["content"]["pane"]
rahmen["background"] = "#00000000"
rahmen["border"] = {"width": 1, "color": "border"}
rahmen["veil"] = 0.2  # wie inactive_pane_hsb.brightness = 0.8, der Vorgabe von WezTerm

# Statuszeile unten: vorhandene Zeile, rechts daneben Rechnername und Uhr.
arbeit = finde(wurzel, "work")
arbeit["children"] = [k for k in arbeit["children"] if k["id"] != "status"]
arbeit["children"].append({
    "id": "status",
    "type": "row",
    "size": {"px": 32},
    "resizable": False,
    "children": [
        {"id": "status-app", "type": "block", "content": {"mod": "workspace-status"}},
        {"id": "status-lad", "type": "block", "size": {"px": 420}, "content": {"mod": "lad-status"}},
    ],
})

with open(ziel, "w") as f:
    json.dump(wurzel, f, indent=2, ensure_ascii=False)
    f.write("\n")
