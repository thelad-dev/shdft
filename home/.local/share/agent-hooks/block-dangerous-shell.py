#!/usr/bin/python3 -IS
"""Schutz gegen versehentlich zerstörerische Shell-Befehle von Agenten.

Hook für Claude Code (PreToolUse, Bash), Grok (liest die Claude-Einstellungen
mit) und Cursor (beforeShellExecution). Liest das Hook-JSON von stdin.

Kein Schutz gegen Absicht: Wer ihn umgehen will, kann das.

Einzelfreigabe, gilt nur für den einen Befehl dahinter und wird protokolliert:
    FM_ALLOW_DANGEROUS=<Auftragskennung> <befehl>
Als Umgebungsvariable der Sitzung oder per export gesetzt, wirkt sie nicht.

    --pruefen   Selbsttest für den Sitzungsstart, Exit 1 bei Fehler
"""
import json
import os
import re
import sys

HOME = os.path.expanduser("~")
PROTOKOLL = os.path.join(HOME, ".local/state/agent-hooks/protokoll.jsonl")
UNBEKANNT = "\0"  # steht in einem Wort für einen Teil, der erst zur Laufzeit feststeht
TEMP = ("/tmp", "/var/tmp", "/dev/shm")
NEU_ERZEUGBAR = {"__pycache__", "node_modules", ".pytest_cache", ".mypy_cache", ".ruff_cache"}
FREIGABE = "FM_ALLOW_DANGEROUS"
FREIGABE_GRUND = re.compile(r"(?=.*[A-Za-z])(?=.*\d)[\w.:/-]{8,120}")
MAX_TIEFE = 8

SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
INTERPRETER = {"python", "python3", "node", "perl", "ruby"}
SCHLUESSELWOERTER = {"if", "then", "else", "elif", "fi", "do", "done", "while", "until", "!", "{", "}", "esac", "time"}
SQL_CLIENTS = {"psql", "mysql", "mariadb", "sqlite3", "clickhouse-client", "mongosh", "mongo", "redis-cli"}
SQL_GEFAHR = re.compile(
    r"\bdrop\s+(database|schema|table)\b|(^|;)\s*truncate\s+(table\s+)?\w+|\bdelete\s+from\s+[\w.\"`]+\s*(;|$)"
    r"|\.dropDatabase\(|\.drop\(|\bflush(all|db)\b", re.I)
PLATTE = re.compile(r"/dev/(sd|hd|vd|xvd|nvme|mmcblk|md|dm-|mapper/|disk/|zvol/|loop\d)")
# Nur für den Fall, dass ein Befehl nicht zerlegt werden kann.
ROH_GEFAHR = re.compile(
    r"\brm\s+-\w*r|\bmkfs|\bdd\b.*of=/dev/(?!null|zero|shm)|push\b.*(--force(?!-with)|\s-f\b)|reset\s+--hard|\brepo\s+delete\b"
    r"|\bvolume\s+(rm|prune)\b|\bdrop\s+(database|table)\b|\bzfs\s+destroy\b", re.I)


class Gesperrt(Exception):
    def __init__(self, regel, hinweis, ziel=""):
        super().__init__(regel)
        self.regel, self.hinweis, self.ziel = regel, hinweis, ziel
        self.innen = False  # stammt aus bash -c, ssh, eval oder einem Skript


class Befehl:
    """Ein einfacher Befehl. Jedes Wort ist eine Liste möglicher Werte (for-Schleifen)."""

    def __init__(self):
        self.zuweisungen, self.worte, self.ausgaben = [], [], []
        self.stdin = None        # Text aus Heredoc oder <<<
        self.stdin_datei = None  # Datei aus <
        self.pipe_von = None     # Befehl links vom |
        self.danach = ""         # Trenner dahinter: ; && || |


# ---------------------------------------------------------------- Zerlegen

class Zerleger:
    """Zerlegt Shell-Text und ruft für jeden einfachen Befehl melde(befehl) auf."""

    def __init__(self, text, umgebung, melde, innen):
        self.t, self.i, self.umg, self.melde, self.innen = text, 0, umgebung, melde, innen
        self.heredocs = []

    def klammer(self, start):
        """Index hinter der Klammer, die zu '(' an Stelle start gehört."""
        tiefe, i, t = 0, start, self.t
        while i < len(t):
            c = t[i]
            if c == "\\":
                i += 1
            elif c == "#" and t[i - 1] in " \t\n(;":
                i = t.index("\n", i)
            elif c == "'":
                i = t.index("'", i + 1)
            elif c == '"':
                i += 1
                while t[i] != '"':
                    if t[i] == "\\":
                        i += 1
                    elif t.startswith("$(", i):
                        i = self.klammer(i + 1) - 1
                    i += 1
            elif t.startswith("<<", i) and not t.startswith("<<<", i):
                m = re.compile(r"<<-?\s*(['\"]?)([\w.-]+)\1").match(t, i)
                ende = m and re.compile(r"^\t*" + re.escape(m[2]) + r"\s*$", re.M).search(t, m.end())
                if ende:
                    i = ende.end() - 1
            elif c == "(":
                tiefe += 1
            elif c == ")":
                tiefe -= 1
                if tiefe == 0:
                    return i + 1
            i += 1
        raise ValueError("Klammer nicht geschlossen")

    def dollar(self):
        """Wertet $... ab Stelle i aus und liefert die möglichen Werte."""
        t, i = self.t, self.i
        if t.startswith("$((", i):
            self.i = self.klammer(i + 1)
            return ["0"]
        if t.startswith("$(", i):
            self.i = self.klammer(i + 1)
            return [self.innen(t[i + 2:self.i - 1])]
        if t.startswith("${", i):
            ende = t.index("}", i)
            self.i = ende + 1
            m = re.fullmatch(r"(\w+)(?:\[[@*0]\])?(?:(:?[?-]|%|#)(.*))?", t[i + 2:ende], re.S)
            if not m:
                return [UNBEKANNT]
            werte = self.umg.get(m[1])
            if m[2] in ("-", ":-") and (werte is None or werte == [""]):
                return [m[3] if "$" not in m[3] else UNBEKANNT]
            if werte and m[2] in ("%", "#"):
                if re.search(r"[*?\[$]", m[3]):
                    return [UNBEKANNT]
                return [w.removesuffix(m[3]) if m[2] == "%" else w.removeprefix(m[3]) for w in werte]
            return werte or [UNBEKANNT]
        m = re.compile(r"\$(\w+|[@*#?$!-])").match(t, i)
        if not m:
            self.i += 1
            return ["$"]
        self.i = m.end()
        return self.umg.get(m[1], [UNBEKANNT])

    def wort(self):
        t, werte, roh = self.t, [""], True
        start = self.i

        def dazu(teile):
            nonlocal werte
            werte = [a + b for a in werte for b in teile][:32]

        while self.i < len(t):
            c = t[self.i]
            if c in " \t\n;&|()<>":
                break
            if c == "\\":
                if t[self.i + 1:self.i + 2] != "\n":
                    dazu([t[self.i + 1:self.i + 2]])
                self.i += 2
                roh = False
            elif c == "'":
                e = t.index("'", self.i + 1)
                dazu([t[self.i + 1:e]])
                self.i, roh = e + 1, False
            elif t.startswith("$'", self.i):
                m = re.compile(r"\$'((?:\\.|[^'\\])*)'", re.S).match(t, self.i)
                if not m:
                    raise ValueError("Anführungszeichen nicht geschlossen")
                dazu([m[1].replace("\\n", "\n").replace("\\'", "'")])
                self.i, roh = m.end(), False
            elif c == '"':
                self.i += 1
                while t[self.i:self.i + 1] != '"':
                    if self.i >= len(t):
                        raise ValueError("Anführungszeichen nicht geschlossen")
                    if t[self.i] == "\\":
                        dazu([t[self.i + 1]] if t[self.i + 1] in '"\\$`' else [""] if t[self.i + 1] == "\n" else ["\\" + t[self.i + 1]])
                        self.i += 2
                    elif t[self.i] == "$":
                        dazu(self.dollar())
                    elif t[self.i] == "`":
                        dazu([self.backtick()])
                    else:
                        m = re.compile(r'[^"\\$`]+').match(t, self.i)
                        dazu([m[0]])
                        self.i = m.end()
                self.i += 1
                roh = False
            elif c == "$":
                dazu(self.dollar())
            elif c == "`":
                dazu([self.backtick()])
            elif c == "~" and (self.i == start or t[self.i - 1] == "=") and re.match(r"~(/|$|[\s;&|)])", t[self.i:self.i + 2]):
                dazu(self.umg.get("HOME", [UNBEKANNT]))
                self.i += 1
            else:
                m = re.compile(r"[^\s;&|()<>\\'\"$`~]+|.", re.S).match(t, self.i)
                dazu([m[0]])
                self.i = m.end()
        return werte, roh

    def liste(self):
        """Inhalt von NAME=(a b c)."""
        ende = self.klammer(self.i)
        k = Zerleger(self.t[self.i + 1:ende - 1], self.umg, self.melde, self.innen)
        self.i, werte = ende, []
        while k.i < len(k.t):
            if k.t[k.i].isspace():
                k.i += 1
            else:
                vorher = k.i
                werte += k.wort()[0]
                if k.i == vorher:
                    raise ValueError("Liste nicht lesbar")
        return werte[:64] or [""]

    def backtick(self):
        e = self.t.index("`", self.i + 1)
        inhalt = self.t[self.i + 1:e]
        self.i = e + 1
        return self.innen(inhalt)

    def heredoc_texte(self):
        for befehl, marke, roh in self.heredocs:
            m = re.compile(r"^\t*" + re.escape(marke) + r"[ \t]*$", re.M).search(self.t, self.i)
            ende = m.start() if m else len(self.t)
            befehl.stdin = self.t[self.i:ende]
            if roh:  # ohne Anführungszeichen führt die Shell $(...) im Heredoc aus
                for s in re.finditer(r"\$\(", befehl.stdin):
                    k = Zerleger(befehl.stdin, self.umg, self.melde, self.innen)
                    try:
                        self.innen(befehl.stdin[s.end():k.klammer(s.end() - 1) - 1])
                    except (ValueError, IndexError):
                        pass
            self.i = m.end() if m else len(self.t)
        self.heredocs = []

    def lauf(self):
        t, b, offen, stapel = self.t, Befehl(), [], []

        def fertig(pipe=False):
            nonlocal b
            if b.worte or b.zuweisungen or b.ausgaben:
                offen.append(b)
            neu = Befehl()
            neu.pipe_von = b if pipe else None
            b = neu
            if not self.heredocs:
                for x in offen:
                    self.melde(x)
                offen.clear()

        while self.i < len(t):
            c = t[self.i]
            if c in " \t":
                self.i += 1
            elif t.startswith("\\\n", self.i):
                self.i += 2
            elif c == "#":
                e = t.find("\n", self.i)
                self.i = len(t) if e < 0 else e
            elif c == "\n":
                self.i += 1
                if self.heredocs:
                    self.heredoc_texte()
                fertig()
            elif c in "<>" or re.compile(r"\d*[<>]|&>").match(t, self.i):
                self.umleitung(b)
            elif c in ";&|":
                pipe = c == "|" and not t.startswith("||", self.i)
                b.danach = re.compile(r"[;&|]+").match(t, self.i)[0]
                self.i += len(b.danach)
                fertig(pipe)
            elif c == "(":
                fertig()
                stapel.append((dict(self.umg)))
                self.i += 1
            elif c == ")":
                fertig()
                if stapel:
                    self.umg.clear()
                    self.umg.update(stapel.pop())
                self.i += 1
            else:
                a = self.i
                werte, roh = self.wort()
                quelle = t[a:self.i]
                z = re.match(r"([A-Za-z_]\w*)\+?=", quelle)
                if not b.worte and z and quelle.endswith("=") and t[self.i:self.i + 1] == "(":
                    b.zuweisungen.append((z[1], self.liste()))
                elif not b.worte and z:
                    b.zuweisungen.append((z[1], [w[len(z[0]):] for w in werte]))
                elif not b.worte and roh and werte[0] in SCHLUESSELWOERTER:
                    pass
                elif re.fullmatch(r"\$(\w+|\{\w+\})", quelle) and len(werte) == 1 and len(werte[0].split()) > 1:
                    b.worte += [[w] for w in werte[0].split()]  # $C mit C="docker compose -f x"
                else:
                    b.worte.append(werte)
        if self.heredocs:
            self.heredoc_texte()
        fertig()

    def umleitung(self, b):
        t = self.t
        m = re.compile(r"\d*(<<<|<<-?|<\(|>\(|<>|<&|>&|&>>?|>>|>\||<|>)").match(t, self.i)
        art = m[1]
        if art in ("<(", ">("):
            e = self.klammer(m.end() - 1)
            self.innen(t[m.end():e - 1])
            self.i = e
            b.worte.append([UNBEKANNT])
            return
        self.i = m.end()
        while t[self.i:self.i + 1] in (" ", "\t"):
            self.i += 1
        a = self.i
        werte, _ = self.wort()
        if art in ("<<", "<<-"):
            quelle = t[a:self.i]
            self.heredocs.append((b, re.sub(r"['\"\\]", "", quelle), not re.search(r"['\"\\]", quelle)))
        elif art == "<<<":
            b.stdin = werte[0]
        elif art == "<":
            b.stdin_datei = werte[0]
        elif art not in ("<&", "<>"):
            b.ausgaben += werte


# ---------------------------------------------------------------- Bewerten

def git(ordner, *args):
    import subprocess
    if UNBEKANNT in "".join((ordner, *args)):
        return None
    try:
        p = subprocess.run(["git", "-C", ordner, *args], capture_output=True, text=True, timeout=3)
    except (OSError, subprocess.SubprocessError):
        return None
    return p.stdout.strip() if p.returncode == 0 else None


def optionen(argv, mit_wert=()):
    """Trennt Kurz- und Langoptionen von den übrigen Argumenten."""
    kurz, lang, rest, i = set(), {}, [], 0
    while i < len(argv):
        a = argv[i]
        if a == "--":
            rest += argv[i + 1:]
            break
        if a in mit_wert:
            lang[a] = argv[i + 1] if i + 1 < len(argv) else ""
            i += 1
        elif a.startswith("--"):
            n, _, w = a.partition("=")
            lang[n] = w
        elif a.startswith("-") and len(a) > 1:
            kurz |= set(a[1:])
        else:
            rest.append(a)
        i += 1
    return kurz, lang, rest


class Pruefer:
    def __init__(self, cwd, projekt=None, fern=False, datei=False, tiefe=0, umgebung=None, freigaben=None, geschrieben=None, nur=None):
        self.fern, self.datei, self.tiefe = fern, datei, tiefe
        self.freigaben = [] if freigaben is None else freigaben
        self.geschrieben = {} if geschrieben is None else geschrieben  # Dateien, die derselbe Aufruf anlegt
        self.nur = nur  # docker run: nur diese eingehängten Ordner zählen
        self.ordner = []  # pushd
        self.ausgabe = UNBEKANNT  # was der letzte Befehl ausgibt, soweit bekannt
        self.eigen = None if fern else projekt if tiefe else self.arbeitskopie(projekt or cwd)
        auftrag = [os.environ.get(k) for k in ("FM_HOME", "FM_TASK_ID")]
        self.auftrag = os.path.realpath(os.path.join(auftrag[0], "data", auftrag[1])) if all(auftrag) and not fern else None
        if umgebung is None:
            umgebung = {"HOME": ["~"]} if fern else {k: [v] for k, v in os.environ.items() if k != FREIGABE}
        self.umg = umgebung
        self.umg["PWD"] = [cwd]

    @property
    def cwd(self):
        return self.umg["PWD"][0]

    @staticmethod
    def arbeitskopie(ordner):
        """Wurzel der eigenen Arbeitskopie; nie das Home oder ein Ordner darüber."""
        wurzel = os.path.realpath(git(ordner, "rev-parse", "--show-toplevel") or HOME)
        return None if (HOME + "/").startswith(wurzel.rstrip("/") + "/") else wurzel

    def text(self, text, **anders):
        """Prüft Shell-Text, der als eigener Aufruf läuft."""
        if self.tiefe >= MAX_TIEFE:
            raise Gesperrt("verschachtelt", "Zu tief verschachtelt. Schreib den Befehl direkt aus.")
        werte = dict(cwd=self.cwd, projekt=self.eigen, fern=self.fern, datei=self.datei,
                     umgebung=dict(self.umg), freigaben=self.freigaben,
                     geschrieben=self.geschrieben, nur=self.nur)
        werte.update(anders)
        p = Pruefer(tiefe=self.tiefe + 1, **werte)
        try:
            p.lauf(text)
        except Gesperrt as g:
            g.innen = True
            raise
        return p

    def lauf(self, text):
        Zerleger(text, self.umg, self.befehl, self.ersetzung).lauf()

    def ersetzung(self, text):
        """$(...): Inhalt prüfen und, wo er feststeht, den Wert liefern."""
        return self.text(text).ausgabe

    def gibt_aus(self, name, a):
        """Ausgabe einfacher Befehle, die in $(...) Pfade liefern."""
        rest = [x for x in a if not x.startswith("-")]
        if name == "pwd":
            return self.cwd
        if name in ("dirname", "realpath") and rest and UNBEKANNT not in rest[-1]:
            return os.path.dirname(rest[-1]) or "." if name == "dirname" else rest[-1]
        if name == "git" and a == ["rev-parse", "--show-toplevel"] and self.eigen:
            return self.eigen
        if name == "mktemp":
            ordner = next((a[i + 1] for i, x in enumerate(a[:-1]) if x == "-p"), None)
            ordner = ordner or next((x[9:] for x in a if x.startswith("--tmpdir=")), None)
            if ordner is None and rest:
                return rest[-1]
            return (ordner or self.umg.get("TMPDIR", ["/tmp"])[0]) + "/mktemp.neu"
        return UNBEKANNT

    # ---- Pfade

    def ort(self, ziel):
        """Ordnet ein Ziel ein: temp, eigen, wurzel, fremd oder unbekannt."""
        if UNBEKANNT in ziel:
            # Die Variable kann auch leer sein: Beides muss harmlos sein.
            if ziel.startswith(UNBEKANNT) or ".." in ziel:
                return "unbekannt"
            lagen = {self.ort(ziel.replace(UNBEKANNT, x)) for x in ("x", "")}
            return lagen.pop() if len(lagen) == 1 else "eigen" if lagen <= {"temp", "eigen"} else "unbekannt"
        ziel = ziel.rstrip("/") or "/" if ziel else "."
        glob = re.sub(r"/+(\.?\*|\{.*|\.\[.*)$", "/", ziel) if ziel not in ("*", ".*") else "./"
        inhalt = glob != ziel  # "ordner/*" trifft den ganzen Inhalt von "ordner"
        voll = os.path.normpath(glob if glob.startswith("~") else os.path.join(self.cwd, glob))
        if not self.fern:
            voll = os.path.realpath(voll) if inhalt else os.path.join(os.path.realpath(os.path.dirname(voll)), os.path.basename(voll))
        for t in TEMP:
            if voll.startswith(t + "/"):
                return "temp"
        if os.path.basename(voll) in NEU_ERZEUGBAR:
            return "eigen"
        if self.eigen and voll == self.eigen:
            return "wurzel"
        if self.eigen and voll.startswith(self.eigen + "/"):
            if voll == self.eigen + "/.git" or (not inhalt and os.path.exists(voll + "/.git")):
                return "fremd"
            return "eigen"
        if self.auftrag and voll.startswith(self.auftrag + "/"):
            return "eigen"
        return "fremd"

    def ziele(self, regel, was, ziele, wurzel_ok=False):
        for z in ziele:
            if self.nur is not None and not any((z + "/").startswith(n.rstrip("/") + "/") for n in self.nur):
                continue
            lage = self.ort(z)
            if lage in ("temp", "eigen") or (lage == "wurzel" and wurzel_ok):
                continue
            zeig = z.replace(UNBEKANNT, "…")
            if lage == "unbekannt":
                if self.datei:
                    continue
                raise Gesperrt(regel, f"{was}: Das Ziel '{zeig}' steht erst zur Laufzeit fest. Schreib den Pfad aus.", zeig)
            wo = "auf einem anderen Rechner oder in einem Container" if self.fern else "außerhalb der eigenen Arbeitskopie"
            if lage == "wurzel":
                wo = "trifft die ganze eigene Arbeitskopie"
            raise Gesperrt(regel, f"{was} {wo}: {zeig}", zeig)

    # ---- Befehle

    def befehl(self, b):
        self.ausgabe = UNBEKANNT
        if not b.worte:
            for name, werte in b.zuweisungen:
                self.umg[name] = werte
            self.ausgaben(b)
            return
        grund = next((w[0] for n, w in b.zuweisungen if n == FREIGABE), None)
        try:
            self.ausgaben(b)
            self.argv(b.worte, b)
        except Gesperrt as g:
            if grund is None:
                raise
            if g.innen:
                raise Gesperrt(g.regel, g.hinweis + f" {FREIGABE} gilt nicht für alles in einer Hülle: Setz es innen direkt vor den einen Befehl.", g.ziel)
            if not FREIGABE_GRUND.fullmatch(grund):
                raise Gesperrt(g.regel, g.hinweis + f" {FREIGABE} braucht statt '1' die Auftragskennung.", g.ziel)
            self.freigaben.append((g, grund))

    def pfad(self, ziel):
        return os.path.realpath(os.path.join(self.cwd, ziel))

    def ausgaben(self, b):
        schreibt = b.ausgaben + ([w[0] for w in b.worte[1:]] if b.worte and b.worte[0][0] == "tee" else [])
        if not self.fern and b.stdin is not None and b.worte and b.worte[0][0] in ("cat", "tee"):
            self.geschrieben.update({self.pfad(z): b.stdin for z in schreibt if UNBEKANNT not in z})
        for z in b.ausgaben:
            if PLATTE.match(z):
                raise Gesperrt("datentraeger", f"Schreibt direkt auf den Datenträger {z}", z)

    def argv(self, worte, b):
        while worte:
            name = os.path.basename(worte[0][0])
            a = [w[0] for w in worte[1:]]
            schritt = self.huelle(name, a, b)
            if schritt is None:
                break
            worte = worte[1 + schritt:]
        if not worte:
            return
        alle = [w for ws in worte[1:] for w in ws]
        self.ausgabe = self.gibt_aus(name, a)
        if name in ("export", "local", "declare", "readonly", "typeset"):
            for ws in worte[1:]:
                n, gleich, _ = ws[0].partition("=")
                if gleich:
                    self.umg[n] = [w.partition("=")[2] for w in ws]
        elif name == "for" and len(a) >= 2 and a[1] == "in":
            self.umg[a[0]] = [w for ws in worte[3:] for w in ws][:32] or [UNBEKANNT]
        elif name in ("cd", "pushd", "popd"):
            self.wechsel(name, a, b)
        elif name == "mkdir":
            self.umg["MKDIR"] = self.umg.get("MKDIR", []) + [os.path.normpath(os.path.join(self.cwd, x)) for x in alle]
        elif name == "eval":
            self.text(" ".join(a))
        elif name == "trap" and a:
            self.text(a[0], datei=True)
        elif name in ("su", "runuser"):
            for i, x in enumerate(a[:-1]):
                if x in ("-c", "--command") or re.fullmatch(r"-l?c", x):
                    self.text(a[i + 1])
        elif name in SHELLS or name in ("source", "."):
            self.shell(name, a, b)
        elif name in INTERPRETER or re.fullmatch(r"python3\.\d+", name):
            self.interpreter(a, b)
        elif name == "ssh":
            self.ssh(a, b)
        elif name in ("docker", "podman", "docker-compose"):
            self.docker(name, a, b)
        elif name in ("pct", "qm") and a[:1] == ["destroy"]:
            raise Gesperrt("datentraeger", f"{name} destroy löscht Gast und Platten", " ".join(a[1:2]))
        elif (name == "pct" and a[:1] == ["exec"]) or (name == "qm" and a[:2] == ["guest", "exec"]):
            i = 2 if name == "pct" else 3
            while i < len(a) and a[i].startswith("-") and a[i] != "--":
                i += 2
            self.fern_argv(a[i + 1:] if a[i:i + 1] == ["--"] else a[i:], b)
        elif name == "find":
            self.find(a, b)
        elif name == "xargs":
            self.xargs(worte, a, b)
        elif name == "fdisk":
            if not {"-l", "--list", "-x"} & set(a) and a:
                raise Gesperrt("datentraeger", f"fdisk ändert die Partitionstabelle {a[-1]}", a[-1])
        elif name == "rm":
            kurz, lang, ziele = optionen(alle)
            if kurz & {"r", "R"} or "--recursive" in lang:
                self.ziele("loeschen", "Rekursives Löschen", ziele)
        elif name in ("chmod", "chown", "chgrp", "setfacl"):
            kurz, lang, rest = optionen(alle, ("-m", "-x", "--reference"))
            if "R" in kurz or "--recursive" in lang:
                ohne_modus = name == "setfacl" or "--reference" in lang or (name == "chmod" and any(re.fullmatch(r"-[rwxXst]+", x) for x in a))
                self.ziele("rechte", "Massenhaftes Ändern von Rechten", rest if ohne_modus else rest[1:], wurzel_ok=True)
        elif name == "git":
            self.git(a)
        elif name in ("gh", "gh-axi"):
            self.gh(a)
        elif name in SQL_CLIENTS or name in ("dropdb", "mysqladmin"):
            self.sql(name, a, b)
        else:
            self.platten(name, a)
            if "/" in worte[0][0]:
                self.skript(worte[0][0])

    def wechsel(self, name, a, b):
        alt, ziel = self.cwd, next((x for x in a if not x.startswith("-") or x == "-"), "~" if self.fern else HOME)
        if name == "popd":
            neu = self.ordner.pop() if self.ordner else UNBEKANNT
        elif ziel == "-":
            neu = self.umg.get("OLDPWD", [UNBEKANNT])[0]
        else:
            neu = ziel if ziel.startswith("~") else os.path.normpath(os.path.join(alt, ziel))
            if name == "pushd":
                self.ordner.append(alt)
            # Gibt es den Ordner nicht, läuft nach ; alles Weitere im alten Ordner
            if not (self.fern or self.datei or b.danach == "&&" or os.path.isdir(neu) or neu in self.umg.get("MKDIR", [])):
                neu = UNBEKANNT
        self.umg["OLDPWD"], self.umg["PWD"] = [alt], ["/unbekannt" if UNBEKANNT in neu else neu]

    def huelle(self, name, a, b):
        """Anzahl der Argumente, die zu einer Hülle wie sudo oder timeout gehören, sonst None."""
        if name == "env":
            n = 0
            while n < len(a) and (a[n].startswith("-") or re.match(r"\w+=", a[n])):
                if a[n].startswith(FREIGABE + "="):
                    b.zuweisungen.append((FREIGABE, [a[n].partition("=")[2]]))
                n += 2 if a[n] in ("-u", "--unset", "-C", "--chdir") else 1
            return n
        mit_wert = {"sudo": ("-u", "-g", "-h", "-p", "-C", "-T", "-D"), "doas": ("-u",), "nice": ("-n",), "ionice": ("-c", "-n"),
                    "timeout": ("-k", "-s"), "stdbuf": ("-i", "-o", "-e"), "nohup": (), "setsid": (), "command": (),
                    "exec": ("-a",), "builtin": (), "flock": ("-w", "-E"), "runuser": ("-u", "-g", "-G")}.get(name)
        if name == "runuser" and "-u" not in a:
            return None
        if mit_wert is None or (name == "command" and a[:1] in (["-v"], ["-V"])):
            return None
        n = 0
        while n < len(a) and a[n].startswith("-") and a[n] != "--":
            n += 2 if a[n] in mit_wert or (re.fullmatch(r"-[A-Za-z]{2,}", a[n]) and "-" + a[n][-1] in mit_wert) else 1
        if a[n:n + 1] == ["--"]:
            n += 1
        while name == "sudo" and n < len(a) and re.match(r"\w+=", a[n]):
            n += 1
        return n + 1 if name in ("timeout", "flock") else n

    def eingabe(self, b, dateien=False):
        """Was der Befehl auf stdin bekommt: Text, oder None, wenn das nicht feststeht."""
        if b.stdin is not None:
            return b.stdin
        if b.stdin_datei:
            return self.lies(b.stdin_datei) if dateien else None
        v = b.pipe_von
        if v and v.worte and v.worte[0][0] in ("echo", "printf"):
            return " ".join(w[0] for w in v.worte[1:] if not re.fullmatch(r"-[neE]+", w[0])).replace("\\n", "\n")
        if v and v.worte and v.worte[0][0] == "cat":
            if len(v.worte) == 1:
                return self.eingabe(v, dateien)
            return "\n".join(self.lies(w[0]) or "" for w in v.worte[1:]) if dateien else None
        return None

    def lies(self, pfad):
        """Inhalt eines Skripts. None, wenn es in Git liegt (gilt als geprüft) oder nicht lesbar ist."""
        if self.fern or UNBEKANNT in pfad:
            return None
        voll = self.pfad(pfad)
        if voll in self.geschrieben:
            return self.geschrieben[voll]
        try:
            if not os.path.isfile(voll) or os.path.getsize(voll) > 262144 or git(os.path.dirname(voll), "ls-files", "--error-unmatch", voll) is not None:
                return None
            with open(voll, encoding="utf-8", errors="replace") as f:
                return f.read()
        except OSError:
            return None

    def shell(self, name, a, b):
        if name not in ("source", "."):
            i = 0
            while i < len(a) and a[i].startswith(("-", "+")) and a[i] != "-":
                if not a[i].startswith("--") and "c" in a[i] and i + 1 < len(a):
                    self.text(a[i + 1])
                    return
                i += 2 if a[i] in ("-o", "-O", "--rcfile", "--init-file") else 1
                if a[i - 1] == "-s":
                    i = len(a)
            a = a[i:]
        if a and a[0] not in ("-", "/dev/stdin"):
            self.skript(a[0], sicher=True)
            return
        text = self.eingabe(b)
        if text is not None:
            self.text(text)
        elif self.eingabe(b, dateien=True):
            self.text(self.eingabe(b, dateien=True), datei=True)
        elif b.pipe_von and b.pipe_von.worte:
            quelle = os.path.basename(b.pipe_von.worte[0][0])
            if quelle in ("curl", "wget", "base64", "xxd", "openssl"):
                raise Gesperrt("undurchsichtig", f"Ausgabe von {quelle} läuft ungelesen in eine Shell. Erst speichern und lesen, dann ausführen.")

    def skript(self, pfad, sicher=False):
        inhalt = self.lies(pfad)
        if inhalt is None or not (sicher or re.match(r"#!.*\b(bash|sh|zsh|dash|ksh)\b", inhalt)):
            return
        voll, offen = self.pfad(pfad), self.umg.get("SKRIPTE", [])
        if voll in offen:  # ruft sich selbst auf
            return
        try:
            self.text(inhalt, datei=True, umgebung={**self.umg, "0": [voll], "BASH_SOURCE": [voll], "SKRIPTE": offen + [voll]})
        except (ValueError, IndexError):
            pass  # nicht zerlegbar; ein Skript darf mehr als dieser Zerleger kennt
        except Gesperrt as g:
            g.hinweis = f"Im Skript {pfad}: {g.hinweis}"
            raise

    def interpreter(self, a, b):
        code = next((a[i + 1] for i, x in enumerate(a[:-1]) if x in ("-c", "-e")), None)
        if code is None and not [x for x in a if not x.startswith("-")]:
            code = self.eingabe(b)
        for m in re.finditer(r"(?:rmtree|rmSync|rm_rf|remove_tree)\(\s*[rf]?(['\"])(.+?)\1", code or ""):
            self.ziele("loeschen", "Rekursives Löschen", [m[2]])

    def fern_argv(self, a, b):
        if a:
            n = Befehl()
            n.worte, n.stdin, n.pipe_von, n.stdin_datei = [[x] for x in a], b.stdin, b.pipe_von, b.stdin_datei
            Pruefer("/", fern=True, tiefe=self.tiefe + 1, freigaben=self.freigaben).befehl(n)

    def ssh(self, a, b):
        i = 0
        while i < len(a) and a[i].startswith("-"):
            i += 2 if len(a[i]) == 2 and a[i][1] in "BbcDEeFIiJLlmOoPpRSWw" else 1
        rest = a[i + 1:]
        while rest and rest[0].startswith("-"):  # ssh nimmt Optionen auch hinter dem Rechnernamen
            rest = rest[1:]
        if rest:
            self.text(" ".join(rest), cwd="~", projekt=None, fern=True, umgebung=None)
            if re.fullmatch(r"(sudo )?(bash|sh)( -s| -)?( --.*)?", " ".join(rest)) and self.eingabe(b, dateien=True):
                self.text(self.eingabe(b, dateien=True), cwd="~", projekt=None, fern=True, umgebung=None, datei=True)
        elif a[i:] and self.eingabe(b, dateien=True):
            self.text(self.eingabe(b, dateien=True), cwd="~", projekt=None, fern=True, umgebung=None, datei=True)

    def docker(self, name, a, b):
        kurz, lang, rest = optionen(a, ("-f", "--file", "-p", "--project-name", "-H", "--host", "--context", "-c", "--env-file",
                                       "--project-directory", "--profile"))
        if name == "docker-compose":
            rest = ["compose"] + rest
        if rest[:1] == ["exec"] or rest[:2] == ["compose", "exec"]:
            i = a.index("exec") + 1
            while i < len(a) and a[i].startswith("-"):
                i += 2 if a[i] in ("-u", "--user", "-e", "--env", "-w", "--workdir", "--env-file") else 1
            self.fern_argv(a[i + 1:], b)
        elif "run" in rest[:2]:
            self.docker_run(a[a.index("run") + 1:], b)
        elif rest[:2] in (["volume", "rm"], ["volume", "remove"], ["volume", "prune"]):
            raise Gesperrt("volume", "Löscht Docker-Volumes", " ".join(rest[2:]))
        elif rest[:2] == ["system", "prune"] and "--volumes" in lang:
            raise Gesperrt("volume", "Löscht Docker-Volumes (system prune --volumes)")
        elif rest[:2] in (["compose", "down"], ["compose", "rm"]) and ("v" in kurz or "--volumes" in lang):
            raise Gesperrt("volume", f"Löscht die Volumes des Stacks (compose {rest[1]} -v)")

    def docker_run(self, a, b):
        """Prüft nur, was über -v eingehängte Ordner dieses Rechners trifft."""
        ein = {}
        for i, x in enumerate(a):
            wert = a[i + 1] if x in ("-v", "--volume") and i + 1 < len(a) else x[9:] if x.startswith("--volume=") else ""
            quelle, _, ziel = wert.partition(":")
            if quelle.startswith("/") and ziel:
                ein[ziel.split(":")[0].rstrip("/")] = quelle.rstrip("/")
        start = next((i for i, x in enumerate(a) if os.path.basename(x) in SHELLS | {"rm", "find", "chmod", "chown"}), None)
        if not ein or start is None or self.fern:
            return
        worte = a[start:]
        for ziel, quelle in ein.items():
            worte = [re.sub(r"(?<![\w./-])" + re.escape(ziel) + r"(?![\w.-])", lambda _: quelle, w) for w in worte]
        n = Befehl()
        n.worte = [[w] for w in worte]
        Pruefer(self.cwd, self.eigen, tiefe=self.tiefe + 1, umgebung=dict(self.umg), freigaben=self.freigaben, nur=list(ein.values())).befehl(n)

    def find(self, a, b):
        i = 0
        while i < len(a) and a[i] in ("-H", "-L", "-P"):
            i += 1
        start = []
        while i < len(a) and not a[i].startswith(("-", "(", "!")):
            start.append(a[i])
            i += 1
        rest, start = a[i:], start or ["."]
        aktion = next((k for k, x in enumerate(rest) if x in ("-delete", "-exec", "-execdir", "-ok", "-okdir")), 0)
        gefiltert = any(re.fullmatch(r"-(i?name|i?path|i?regex|[acm]min|[acm]time|newer\w*|size|empty)", x) for x in rest[:aktion])
        if any(x == "-name" and rest[k + 1] in NEU_ERZEUGBAR for k, x in enumerate(rest[:aktion])):
            return
        aktionen = [os.path.basename(rest[k + 1]) for k, x in enumerate(rest[:-1]) if x in ("-exec", "-execdir", "-ok", "-okdir")]
        if "-delete" in rest or {"rm", "shred", "unlink"} & set(aktionen):
            # "/tmp" mit Filter ist Alltag, ohne Filter trifft es fremde Sitzungen
            self.ziele("loeschen", "Massenlöschen mit find", [s for s in start if not (gefiltert and s.rstrip("/") in TEMP)], wurzel_ok=gefiltert)
        if {"chmod", "chown", "chgrp"} & set(aktionen):
            self.ziele("rechte", "Massenhaftes Ändern von Rechten mit find", start, wurzel_ok=True)
        for k, x in enumerate(rest[:-1]):
            if x in ("-exec", "-execdir") and os.path.basename(rest[k + 1]) in SHELLS | {"sudo", "env"}:
                n = Befehl()
                n.worte = [[w.replace("{}", start[0].rstrip("/") + "/x")] for w in rest[k + 1:] if w not in (";", "+")]
                self.befehl(n)

    def xargs(self, worte, a, b):
        i, marke = 0, None
        while i < len(a) and a[i].startswith("-"):
            if a[i].startswith("-I"):
                marke = a[i][2:] or a[i + 1]
            i += 2 if a[i] in ("-n", "-P", "-I", "-d", "-L", "-s", "-a", "-E") else 1
        if i >= len(a):
            return
        v, quelle = b.pipe_von, [UNBEKANNT]
        if v and v.worte:
            vor = [w[0] for w in v.worte]
            if vor[0] == "find":
                name = next((w for w in vor if w in NEU_ERZEUGBAR), "x")
                quelle = [w.rstrip("/") + "/" + name for w in vor[1:2] if not w.startswith("-")] or ["./" + name]
            elif vor[0] in ("echo", "printf"):
                quelle = [w for ws in v.worte[1:] for w in ws if not w.startswith("-")]
        n = Befehl()
        if marke:
            n.worte = [[w.replace(marke, q) for w in ws for q in quelle] for ws in worte[1 + i:]]
        else:
            n.worte = worte[1 + i:] + [[q] for q in quelle]
        self.befehl(n)

    def git(self, a):
        frage = (lambda *_: None) if self.fern else git  # auf anderen Rechnern lässt sich nichts nachsehen
        ordner, i = self.cwd, 0
        while i < len(a) and a[i].startswith("-"):
            if a[i] == "-C" and i + 1 < len(a):
                ordner = os.path.join(ordner, a[i + 1])
            i += 2 if a[i] in ("-C", "-c", "--git-dir", "--work-tree", "--namespace") else 1
        if i >= len(a):
            return
        unter, a = a[i], a[i + 1:]
        kurz, lang, rest = optionen(a, ("-o", "--push-option", "--repo", "-e"))

        def halt(hinweis, ziel=""):
            raise Gesperrt("git", hinweis, "" if "://" in ziel else ziel)

        def nur_hier(ref, ausser):
            """True, wenn Commits von ref auf keinem anderen Zweig, Tag oder Remote liegen."""
            weg = frage(ordner, "rev-list", "--max-count=1", ref, "--not", *ausser)
            return weg is None or weg != ""

        if unter not in ("push", "stash", "worktree") and self.ort(os.path.join(ordner, "x")) == "temp":
            return  # Klon zum Wegwerfen
        if unter == "push":
            namen = [r.lstrip("+").rpartition(":")[2] for r in rest[1:]]
            if "f" in kurz or "--force" in lang or "--mirror" in lang or any(r.startswith("+") for r in rest[1:]):
                halt("Force-Push überschreibt den Verlauf auf dem Server. Für den eigenen Zweig: --force-with-lease.", " ".join(namen))
            if "--force-with-lease" in lang:
                namen = namen or [frage(ordner, "branch", "--show-current") or ""]
                namen = [frage(ordner, "branch", "--show-current") or "" if n == "HEAD" else n for n in namen]
                if any(n.removeprefix("refs/heads/") in ("main", "master", "") for n in namen):
                    halt("Force-Push auf den Hauptzweig", " ".join(namen))
            if "d" in kurz or "--delete" in lang or any(r.startswith(":") for r in rest[1:]):
                halt("Löscht einen Zweig auf dem Server", " ".join(namen))
        elif unter == "reset" and "--hard" in lang:
            if frage(ordner, "status", "--porcelain", "--untracked-files=no") != "":
                halt("reset --hard verwirft nicht eingecheckte Änderungen (oder das ist hier nicht prüfbar). Erst committen oder mit git stash push sichern.")
            ziel = rest[0] if rest else "HEAD"
            if nur_hier("HEAD", [ziel, "--exclude=" + (frage(ordner, "branch", "--show-current") or "-"), "--branches", "--remotes", "--tags"]):
                halt("reset --hard verwirft Commits, die sonst nirgends liegen. Erst einen Zweig darauf setzen.", ziel)
        elif unter in ("checkout", "switch") and ("f" in kurz or {"--force", "--discard-changes"} & set(lang)):
            if frage(ordner, "status", "--porcelain", "--untracked-files=no") != "":
                halt(f"git {unter} -f verwirft nicht eingecheckte Änderungen")
        elif unter == "branch" and ("f" in kurz or "--force" in lang) and not ("d" in kurz or "--delete" in lang) and rest:
            if frage(ordner, "rev-parse", "-q", "--verify", "refs/heads/" + rest[0]) and nur_hier("refs/heads/" + rest[0], [rest[1] if len(rest) > 1 else "HEAD", "--exclude=" + rest[0], "--branches", "--remotes", "--tags"]):
                halt("branch -f verwirft Commits, die sonst nirgends liegen", rest[0])
        elif unter == "clean" and ("f" in kurz or "--force" in lang) and not ("n" in kurz or "--dry-run" in lang):
            halt("git clean -f löscht nicht eingecheckte Dateien. Erst mit -n ansehen, dann einzeln löschen.")
        elif unter in ("checkout", "restore") and rest[-1:] == ["."]:
            if not (unter == "restore" and ("S" in kurz or "--staged" in lang) and not ("W" in kurz or "--worktree" in lang)):
                if frage(ordner, "status", "--porcelain", "--untracked-files=no") != "":
                    halt(f"git {unter} . verwirft alle nicht eingecheckten Änderungen")
        elif unter == "branch" and ("D" in kurz or ("--delete" in lang and "--force" in lang)):
            for z in rest:
                if nur_hier("refs/heads/" + z, ["--exclude=" + z, "--branches", "--remotes", "--tags"]):
                    halt("branch -D löscht Commits, die sonst nirgends liegen", z)
        elif unter == "stash" and rest[:1] == ["clear"]:
            halt("git stash clear löscht alle Stashes, auch die anderer Arbeitskopien")
        elif unter == "worktree" and rest[:1] == ["remove"] and ("f" in kurz or "--force" in lang):
            self.ziele("git", "worktree remove --force verwirft ungesicherte Arbeit", rest[1:])
        elif unter in ("filter-branch", "filter-repo"):
            halt(f"git {unter} schreibt den Verlauf um")
        elif unter == "update-ref" and "d" in kurz:
            halt("git update-ref -d löscht eine Referenz", " ".join(rest))
        elif unter == "reflog" and rest[:1] in (["expire"], ["delete"]):
            halt("Leert das Reflog, danach sind verworfene Commits nicht mehr zu retten")

    def gh(self, a):
        _, lang, rest = optionen(a, ("-X", "--method", "-H", "--header", "-f", "-F", "-R", "--repo", "-q", "--jq", "-t", "-b", "--title", "--body"))
        if rest[:2] == ["repo", "delete"] and "--help" not in lang:
            raise Gesperrt("repo", "Löscht ein Repo auf GitHub", " ".join(rest[2:3]))
        methode = (lang.get("-X") or lang.get("--method") or ("DELETE" if "delete" in [r.lower() for r in rest[1:2]] else "")).upper()
        if rest[:1] == ["api"] and (methode == "DELETE" or "-XDELETE" in a):
            for r in rest[1:]:
                if re.fullmatch(r"/?repos/[^/]+/[^/]+/?", r):
                    raise Gesperrt("repo", "Löscht ein Repo auf GitHub", r)

    def sql(self, name, a, b):
        if name == "dropdb" or (name == "mysqladmin" and "drop" in a):
            raise Gesperrt("datenbank", "Löscht eine Datenbank", a[-1] if a and not a[-1].startswith("-") else "")
        if name == "sqlite3":
            datei = next((x for x in a if not x.startswith("-")), "")
            if datei == ":memory:" or (datei and self.ort(datei) == "temp"):
                return
        texte = a + [self.eingabe(b) or ""]
        for t in texte:
            t = re.sub(r"^(--[a-z-]+=|-[a-zA-Z](?=\S))", "", t)
            t = re.sub(r"--[^\n]*|/\*.*?\*/", " ", t, flags=re.S)
            m = SQL_GEFAHR.search(t)
            if m:
                raise Gesperrt("datenbank", f"Löscht Daten in einer Datenbank ({' '.join(m[0].split()[:2])})")

    def platten(self, name, a):
        kurz, lang, rest = optionen(a)
        geraet = " ".join(x for x in rest if x.startswith("/dev/"))

        def halt(was):
            raise Gesperrt("datentraeger", f"{was} {geraet}".strip(), geraet)

        if name.startswith("mkfs") or name in ("mke2fs", "mkswap"):
            if geraet or not rest or UNBEKANNT in rest[-1]:
                halt("Formatiert einen Datenträger")
        elif name == "dd":
            ziel = next((x[3:] for x in a if x.startswith("of=")), "")
            if PLATTE.match(ziel) or (ziel.startswith("/dev/") and UNBEKANNT in ziel) or (ziel == UNBEKANNT and not self.datei):
                raise Gesperrt("datentraeger", f"dd überschreibt den Datenträger {ziel}", ziel)
        elif name in ("tee", "cp", "shred") and PLATTE.search(geraet) and (name != "cp" or PLATTE.match(rest[-1])):
            halt(f"{name} überschreibt den Datenträger")
        elif name in ("blkdiscard", "lvremove", "vgremove", "pvremove") or (name == "wipefs" and (kurz & {"a", "o"} or {"--all", "--offset"} & set(lang))):
            halt(f"{name} löscht einen Datenträger")
        elif name == "sgdisk" and (geraet or UNBEKANNT in "".join(rest)) and (kurz & {"Z", "z", "o", "d", "n"} or {"--zap-all", "--zap", "--clear", "--delete", "--new"} & set(lang)):
            halt("sgdisk ändert die Partitionstabelle")
        elif name == "sfdisk" and geraet and not (kurz & {"l", "d", "J", "s"} or {"--list", "--dump", "--json"} & set(lang)):
            halt("sfdisk ändert die Partitionstabelle")
        elif name == "parted" and {"mklabel", "mktable", "mkpart", "rm", "resizepart"} & set(rest):
            halt("parted ändert die Partitionstabelle")
        elif name in ("zfs", "zpool") and rest[:1] in (["destroy"], ["labelclear"], ["rollback"]) and "n" not in kurz:
            raise Gesperrt("datentraeger", f"{name} {rest[0]} löscht Daten unwiderruflich", " ".join(rest[1:]))
        elif name == "zpool" and rest[:1] == ["create"] and "f" in kurz:
            halt("zpool create -f überschreibt Datenträger")
        elif name == "cryptsetup" and rest[:1] in (["luksFormat"], ["erase"], ["luksErase"]):
            halt("cryptsetup überschreibt den Datenträger")
        elif name == "mdadm" and "--zero-superblock" in lang:
            halt("mdadm löscht den RAID-Verbund")
        elif name == "nvme" and rest[:1] in (["format"], ["sanitize"]):
            halt("nvme löscht den Datenträger")
        elif name == "btrfs" and rest[:2] == ["subvolume", "delete"]:
            halt("Löscht ein btrfs-Subvolume")
        elif name == "virsh" and (rest[:1] == ["vol-delete"] or (rest[:1] == ["undefine"] and "--remove-all-storage" in lang)):
            halt("virsh löscht Gast-Platten")


# ---------------------------------------------------------------- Hook

def pruefe(befehl, cwd, projekt=None):
    """Liefert (Sperre oder None, Freigaben)."""
    p = Pruefer(cwd, projekt)
    try:
        p.lauf(befehl)
    except Gesperrt as g:
        return g, p.freigaben
    except (ValueError, IndexError):
        if ROH_GEFAHR.search(befehl):
            return Gesperrt("unlesbar", "Der Befehl ließ sich nicht zerlegen und enthält ein gefährliches Muster. Schreib ihn einfacher."), p.freigaben
    return None, p.freigaben


def protokoll(ergebnis, sperre, ein, befehl, grund=None):
    """Schreibt Regel und Ziel, nie die Befehlszeile: darin können Zugangsdaten stehen."""
    import hashlib
    import time
    zeile = {"zeit": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "ergebnis": ergebnis, "regel": sperre.regel, "ziel": sperre.ziel[:200],
             "freigabe": grund, "ordner": ein.get("cwd"), "sitzung": ein.get("session_id") or ein.get("sessionId") or ein.get("conversation_id"),
             "auftrag": os.environ.get("FM_TASK_ID"), "sha256": hashlib.sha256(befehl.encode()).hexdigest()}
    os.makedirs(os.path.dirname(PROTOKOLL), mode=0o700, exist_ok=True)
    fd = os.open(PROTOKOLL, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(json.dumps(zeile, ensure_ascii=False) + "\n")


def sperren(text, cursor):
    if cursor:
        print(json.dumps({"permission": "deny", "user_message": text, "agent_message": text}))
        return 0
    print(text, file=sys.stderr)
    return 2


def zu_langsam(*_):
    raise TimeoutError("Prüfung dauert länger als 8 Sekunden")


def hook():
    import signal
    signal.signal(signal.SIGALRM, zu_langsam)
    signal.alarm(8)  # unter dem timeout des Hooks, sonst ginge der Befehl ungeprüft durch
    cursor = False
    try:
        ein = json.load(sys.stdin)
        cursor = ein.get("hook_event_name") == "beforeShellExecution"
        # Claude Code schreibt tool_input, Grok toolInput
        befehl = ein.get("command") if cursor else (ein.get("tool_input") or ein.get("toolInput") or {}).get("command")
        if not isinstance(befehl, str):
            raise ValueError("kein Befehl in der Eingabe")
        cwd = ein.get("cwd") or os.getcwd()
        projekt = os.environ.get("CLAUDE_PROJECT_DIR") or ein.get("workspaceRoot") or (ein.get("workspace_roots") or [None])[0]
        sperre, freigaben = pruefe(befehl, cwd, projekt)
        if sperre is None:
            for g, grund in freigaben:  # ohne Protokoll keine Freigabe: ein Fehler hier sperrt
                protokoll("freigegeben", g, ein, befehl, grund)
            return 0
        try:
            protokoll("gesperrt", sperre, ein, befehl)
        except OSError:
            pass
        return sperren(f"GESPERRT ({sperre.regel}): {sperre.hinweis}\n"
                       f"Umgeh das nicht. Deckt dein Auftrag genau diesen Befehl ausdrücklich ab, stell {FREIGABE}=<Auftragskennung> "
                       "direkt davor; das wird protokolliert. Sonst melde es und warte.", cursor)
    except Exception as e:  # Absturz fällt auf, statt den Befehl ungeprüft durchzulassen
        return sperren(f"Schutzskript {os.path.abspath(__file__)} abgestürzt ({type(e).__name__}: {e}). Befehl nicht ausgeführt, bitte melden.", cursor)


def selbsttest():
    faelle = [("rm -rf /", True), ("bash -c 'git push --force origin main'", True), ("mkfs.ext4 /dev/sdb1", True),
              ("git status && ls -la", False), ("rm -rf /tmp/probe", False)]
    fehler = [b for b, soll in faelle if (pruefe(b, "/")[0] is not None) != soll]
    if fehler:
        print("Selbsttest falsch bei: " + ", ".join(fehler), file=sys.stderr)
    return 1 if fehler else 0


if __name__ == "__main__":
    sys.exit(selbsttest() if "--pruefen" in sys.argv[1:] else hook())
