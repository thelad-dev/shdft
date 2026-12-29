// Statuszeile rechts: Rechnername und Uhr, wie tab_bar_right im alten Herdr.
// Dazu drei Dinge, die WezTerm oder das alte Herdr von selbst taten:
//  - Tableiste ausblenden, solange der Space nur einen Tab hat. Die Schalter
//    für das Seitenpanel, die dort sitzen, stehen dann hier.
//  - Fenster ohne Fokus abdunkeln: Schema "<name>" gegen "<name>-inaktiv" tauschen.
//  - Den zuletzt benutzten Space merken (shared "lad.previous-space"), den der
//    Mod tmux-prefix mit Strg+B, Umschalt+L aufruft.
import { View, div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { checking, exec, layout, run, setShared, settings, shared, spaces, theme, themes, window } from "herdr";

const INACTIVE = "-inaktiv";
const PANELS = { files: "Dateien", changes: "Änderungen", board: "Board" };

function findNode(node, id) {
  if (node?.id === id) return node;
  for (const child of node?.children ?? []) {
    const found = findNode(child, id);
    if (found) return found;
  }
  return null;
}

const clock = () => {
  const now = new Date();
  return [now.getHours(), now.getMinutes()].map((n) => String(n).padStart(2, "0")).join(":");
};

export default class LadStatus extends View {
  init(_props, cx) {
    this.time = clock();
    this.host = "";
    if (checking()) return;
    cx.spawn(async (cx) => {
      this.host = (await exec("uname", ["-n"])).stdout.trim();
      cx.notify();
    });
    // Jede Sekunde nachsehen, aber nur beim Minutenwechsel neu zeichnen.
    cx.timer.every(1000, (cx) => {
      const time = clock();
      if (time === this.time) return;
      this.time = time;
      cx.notify();
    });
  }

  rememberSpace(space) {
    if (!space || space.id === this.space) return;
    if (this.space) setShared("lad.previous-space", this.space);
    this.space = space.id;
  }

  syncTabBar(space, bar) {
    if (!space || !bar) return;
    const hide = space.tabs.length < 2;
    if (hide !== Boolean(bar.hidden)) run(hide ? "layout.hide" : "layout.show", { id: "tabs" });
  }

  syncDim() {
    const win = window();
    const { theme: now, dark } = settings();
    // Im hellen Systemschema zeigt die App die helle Hälfte; ein dunkles Schema griffe nicht.
    if (!win || !dark || typeof now !== "string") return;
    const base = now.endsWith(INACTIVE) ? now.slice(0, -INACTIVE.length) : now;
    const want = win.active ? base : base + INACTIVE;
    if (want === now) this.asked = null;
    else if (want !== this.asked && themes().some((t) => t.name === want)) {
      this.asked = want; // nur einmal bitten, nicht bei jedem Zeichnen
      run("app.theme", { name: want });
    }
  }

  panelButton(t, root, id) {
    const panel = findNode(root, "panel");
    const on = !panel.hidden && findNode(root, "panel-body").active === id;
    return div().id(`panel-${id}`).px(6).py(2).rounded(5).cursor_pointer()
      .text_color(on ? t.foreground : t.dim).hover((s) => s.bg(t.hover).text_color(t.foreground))
      .on_click(() => {
        if (on) return run("layout.hide", { id: "panel" });
        run("layout.select", { stack: "panel-body", child: id });
        run("layout.show", { id: "panel" });
      })
      .child(PANELS[id]);
  }

  render() {
    const t = theme();
    const root = layout();
    const space = spaces().find((s) => s.active);
    const bar = findNode(root, "tabs");
    if (!checking()) {
      this.rememberSpace(space);
      this.syncTabBar(space, bar);
      this.syncDim();
    }
    const panels = bar?.hidden ? (findNode(root, "panel-body")?.children ?? []).filter((c) => PANELS[c.id]) : [];
    return h_flex().size_full().px(14).gap(6).items_center().justify_end().border_t(1).border_color(t.border)
      .text_size(11.8).text_color(t.muted)
      .children(panels.map((c) => this.panelButton(t, root, c.id)))
      .child(div().pl(8).child(space?.machine ?? this.host))
      .child(div().text_color(t.dim).child("·"))
      .child(this.time);
  }
}
