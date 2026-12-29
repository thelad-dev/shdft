#!/usr/bin/env python3
"""Baut die Farbschemata für herdr-app.

Aufruf: themes-bauen.py <zielordner>

Grape: Werte aus WezTerm (Schema "Grape", config/src/scheme_data.rs).
Dracula: Grundfarben aus WezTerm "Dracula (Official)", Flächen aus dem Schema
"dracula" von Herdr 0.9.5 (src/app/state.rs).

Zu jedem Schema entsteht eine Fassung "-inaktiv" für das Fenster ohne Fokus:
Text mit Sättigung x 0.5 und Helligkeit x 0.65, Deckkraft 0.82 statt 0.92,
wie im window-focus-changed der wezterm.lua.
"""
import colorsys
import json
import pathlib
import sys

DECKKRAFT, DECKKRAFT_INAKTIV = 0.92, 0.82
SAETTIGUNG, HELLIGKEIT = 0.5, 0.65

SCHEMATA = {
    "grape": {
        "background": "#171423",
        "foreground": "#9f9fa1",
        "selection": "#493d70",
        "cursor": "#a288f7",
        "ansi": [
            "#2d283f", "#ed2261", "#1fa91b", "#8ddc20", "#487df4", "#8d35c9", "#3bdeed", "#9e9ea0",
            "#59516a", "#f0729a", "#53aa5e", "#b2dc87", "#a9bcec", "#ad81c2", "#9de3eb", "#a288f7",
        ],
        "colors": {},
    },
    "dracula": {
        "background": "#282a36",
        "foreground": "#f8f8f2",
        "selection": "#44475a",
        "cursor": "#f8f8f2",
        "ansi": [
            "#21222c", "#ff5555", "#50fa7b", "#f1fa8c", "#bd93f9", "#ff79c6", "#8be9fd", "#f8f8f2",
            "#6272a4", "#ff6e6e", "#69ff94", "#ffffa5", "#d6acff", "#ff92df", "#a4ffff", "#ffffff",
        ],
        "colors": {"foreground": "#f8f8f2", "muted": "#d2d2dc", "dim": "#828cb4", "accent": "#bd93f9"},
    },
}


def mit_alpha(farbe, deckkraft):
    return f"{farbe}{round(deckkraft * 255):02x}"


def gedimmt(farbe):
    r, g, b = (int(farbe[i:i + 2], 16) / 255 for i in (1, 3, 5))
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    return "#" + "".join(f"{round(x * 255):02x}" for x in colorsys.hsv_to_rgb(h, s * SAETTIGUNG, v * HELLIGKEIT))


def schema(werte, inaktiv):
    f = gedimmt if inaktiv else (lambda x: x)
    farben = {name: f(wert) for name, wert in werte["colors"].items()}
    if inaktiv:
        farben.setdefault("foreground", f("#eeeeef"))
    # Eine einzige Fläche trägt die Deckkraft, die Leisten darüber sind durchsichtig.
    farben["background"] = mit_alpha(werte["background"], DECKKRAFT_INAKTIV if inaktiv else DECKKRAFT)
    farben["chrome"] = farben["canvas"] = "#00000000"
    return {
        "background": werte["background"],
        "foreground": f(werte["foreground"]),
        "selection": werte["selection"],
        "cursor": f(werte["cursor"]),
        "ansi": [f(x) for x in werte["ansi"]],
        "colors": farben,
    }


ziel = pathlib.Path(sys.argv[1])
for name, werte in SCHEMATA.items():
    for inaktiv in (False, True):
        datei = ziel / f"{name}{'-inaktiv' if inaktiv else ''}.json"
        datei.write_text(json.dumps(schema(werte, inaktiv), indent=2) + "\n")
        print(datei)
