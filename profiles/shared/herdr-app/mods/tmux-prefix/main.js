import { View, div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { closeOverlay, focused, hc, nextCommand, notify, openOverlay, panes, props, run, shared, spaces, theme } from "herdr";

// Angepasste Fassung des offiziellen Mods tmux-prefix (herdrdev/herdr-layout-examples,
// Apache-2.0). Geändert: die Belegung unten (aus der config.toml des alten Herdr samt
// dessen Vorgaben), Aktionen als Funktion, der Größenmodus und deutsche Texte.
const REPEAT_MS = 500;

const activeSpace = () => spaces().find((s) => s.active);

// Strg+B, Umschalt+L: zurück zum zuletzt benutzten Space (gemerkt vom Mod lad-status).
function previousSpace() {
  const id = shared("lad.previous-space");
  if (spaces().some((s) => s.id === id)) run("space.select", { id });
  else notify({ title: "Kein zuletzt benutzter Space" });
}

function nextPane() {
  const tab = focused()?.tab;
  const own = panes().filter((p) => p.tab === tab);
  if (own.length > 1) run("pane.focus", { pane: own[(own.findIndex((p) => p.focused) + 1) % own.length].pane });
}

// Verlauf des Terminals in $EDITOR, in einem neuen Tab auf demselben Rechner.
function editScrollback() {
  const id = focused()?.terminal?.split("/").pop();
  if (!id) return;
  const script = 'f=$(mktemp) && hc read "$1" --lines 100000 > "$f" && ${EDITOR:-vi} "$f"; rm -f "$f"';
  run("tab.new", { name: "Verlauf", argv: ["sh", "-c", script, "sh", id] });
}

const newWorktree = () => openOverlay({ mod: "worktree", kind: "dialog", props: { space: activeSpace()?.id, action: "new" } });

const RESIZE = { a: "left", s: "down", w: "up", d: "right", left: "left", down: "down", up: "up", right: "right" };

// [Taste, Beschriftung, Befehl oder Funktion, Argumente, wiederholbar]
const BINDINGS = [
  ["t", "Neuer Tab", "tab.new"],
  ["q", "Tab schließen", "tab.close"],
  ["n", "Nächster Tab", "tab.next"],
  ["p", "Voriger Tab", "tab.prev"],
  ["T", "Tab umbenennen", "tab.rename"],
  ["a", "Bereich links", "pane.go", { direction: "left" }],
  ["s", "Bereich unten", "pane.go", { direction: "down" }],
  ["w", "Bereich oben", "pane.go", { direction: "up" }],
  ["d", "Bereich rechts", "pane.go", { direction: "right" }],
  ["tab", "Nächster Bereich", nextPane],
  ["+", "Nebeneinander teilen", "pane.split", { direction: "right" }],
  ["-", "Übereinander teilen", "pane.split", { direction: "down" }],
  ["z", "Bereich vergrößern", "pane.zoom"],
  ["r", "Größe ändern (a s w d, Esc beendet)", "resize"],
  ["x", "Bereich schließen", "pane.close"],
  ["P", "Bereich umbenennen", "pane.rename"],
  ["y", "Verlauf im Editor öffnen", editScrollback],
  ["space", "Space, Tab oder Agent wählen", "mod.open", { name: "picker" }],
  ["g", "Gehe zu", "mod.open", { name: "picker" }],
  ["L", "Zuletzt benutzter Space", previousSpace],
  ["N", "Neuer Space", "space.new"],
  ["G", "Neuer Worktree", newWorktree],
  ["W", "Space umbenennen", "space.rename"],
  ["D", "Space schließen", "space.close"],
  ["b", "Seitenleiste", "layout.toggle", { id: "sidebar" }],
  [".", "Maschinen verwalten", "app.settings", { section: "machines" }],
  [",", "Einstellungen", "app.settings"],
  ["backspace", "Fenster schließen, alles läuft weiter", "window.close"],
  ...Array.from({ length: 9 }, (_, i) => [String(i + 1), `Tab ${i + 1}`, "tab.select", { index: i + 1 }]),
];

function forwardKey(e, key) {
  if (["enter", "tab", "backspace", "left", "right", "up", "down", "space"].includes(e.key)) return e.key;
  if (key === " ") return "space";
  if (/^[A-Z]$/.test(key)) return `shift+${key.toLowerCase()}`;
  if (key.length === 1 && "abcdefghijklmnopqrstuvwxyz0123456789`\\[],=-.';/".includes(key)) return key === "\\" ? "backslash" : key;
  return null;
}

export default class TmuxPrefix extends View {
  init(_props, cx) {
    this.handle = cx.focus_handle();
    this.handle.focus();
    this.repeat = false;
    this.generation = 0;
    // The mod-specific key binding beats the global opener while we're open.
    cx.spawn(async (cx) => {
      for (;;) {
        await nextCommand();
        this.sendPrefix(cx);
      }
    });
  }

  dismiss() {
    closeOverlay(props().overlay);
  }

  send(key, cx) {
    this.generation++;
    const terminal = focused()?.terminal;
    if (!terminal) return this.dismiss();
    // hc starts its subprocess at the call, before closing cancels this view's tasks.
    const pending = hc(["keys", terminal, key]);
    cx.spawn(async () => {
      const result = await pending;
      if (result.code !== 0) console.log(`tmux-prefix: ${result.stderr}`);
    });
    this.dismiss();
  }

  sendPrefix(cx) {
    this.send("ctrl+b", cx);
  }

  key(e, cx) {
    cx.stop_propagation();
    const m = e.modifiers;
    if (e.key === "escape") return this.dismiss();
    if (m.control && e.key === "b") return this.sendPrefix(cx);
    if (this.resizing) {
      const direction = RESIZE[e.key];
      return direction ? run("pane.resize", { direction }) : this.dismiss();
    }
    const plain = !m.control && !m.alt && !m.platform;
    const named = ["space", "tab", "backspace"].includes(e.key);
    const key = plain && !named ? (e.key_char ?? (m.shift && e.key.length === 1 ? e.key.toUpperCase() : e.key)) : e.key;
    if (plain && key === "?") return; // die Liste steht schon da
    const binding = plain && BINDINGS.find((b) => b[0] === key);
    if (!binding) {
      const forwarded = this.repeat && plain && forwardKey(e, key);
      if (forwarded) return this.send(forwarded, cx);
      return this.dismiss();
    }
    const [, , command, args = {}, repeatable = false] = binding;
    if (command === "resize") {
      this.resizing = true;
      cx.notify();
      return;
    }
    if (!repeatable) this.dismiss();
    if (typeof command === "function") command();
    else run(command, args);
    if (repeatable) {
      this.repeat = true;
      const generation = ++this.generation;
      cx.timer.after(REPEAT_MS, () => {
        if (this.generation === generation) this.dismiss();
      });
      cx.notify();
    }
  }

  render() {
    const t = theme();
    const rows = BINDINGS.filter(([key]) => !/^\d$/.test(key));
    const half = Math.ceil(rows.length / 2);
    const column = (part) => v_flex().flex_1().children(part.map(([key, label]) =>
      h_flex().h(20).flex_none().items_center().child(div().w(72).text_color(t.accent).child(key)).child(label)));
    return v_flex().id("tmux-prefix").track_focus(this.handle)
      .on_key_down((e, cx) => this.key(e, cx))
      .p(14).gap(8).bg(t.popover).text_color(t.foreground).text_size(12)
      .child(h_flex().justify_between().child(div().font_semibold().child(this.resizing ? "Größe ändern · a s w d oder Pfeile" : "Strg+B · Taste?"))
        .child(div().text_color(t.muted).child("Esc Abbruch · Strg+B an das Programm")))
      .child(h_flex().items_start().gap(16).child(column(rows.slice(0, half))).child(column(rows.slice(half))))
      .child(div().text_color(t.muted).child("1-9 Tab direkt wählen"));
  }
}
