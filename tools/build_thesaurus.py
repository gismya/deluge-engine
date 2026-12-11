#!/usr/bin/env python3
"""Build the Editor thesaurus page from its Markdown source (stdlib only).

    python3 tools/build_thesaurus.py            write docs/thesaurus/index.html
    python3 tools/build_thesaurus.py --check    exit 1 if the page isn't current
    python3 tools/build_thesaurus.py --json     print the parsed entries (what the app could reuse)

The source is docs/editor-thesaurus.md. Its shape, which parse() relies on:

- `## Group` headings, then optional `### Module` headings, then one `#### Name` per entry. A group with no `###`
  before its first entry is its own module. Text between a heading and the first entry below it is that group's or
  module's intro. `## How to read a value` and `## What I couldn't confirm` are prose sections, not modules.
- An entry's first paragraph, when it is only backticked words, is its key line: catalogue keys or file values
  joined by ` · `, a pair written `key` = `value`.
- An intro paragraph that names `docs/thesaurus/index.html` is about the page itself: it stays out of the page.
- Paragraphs or bullets starting `Also called:` give search synonyms, `Try:` a tip, and `Not confirmed:` what the
  entry couldn't confirm in the firmware's code (the page marks and filters those).

The page is one self-contained file: inline CSS, JS and SVG, no network. The diagrams are drawn here, from shapes
the firmware confirms; each caption says where a shape is a sketch.
"""

import argparse
import html
import json
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "docs/editor-thesaurus.md"
OUT = ROOT / "docs/thesaurus/index.html"
CATALOGUE = ROOT / "catalogue/sound-menu.json"

PROSE_GROUPS = {"How to read a value", "What I couldn't confirm"}


# ---------------------------------------------------------------------------------------------------------------
# Parsing


def slug(text):
    s = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return s or "x"


def catalogue_names():
    data = json.loads(CATALOGUE.read_text())
    return {s["name"] for s in data["settings"]}


def _blocks(lines):
    """Paragraphs (joined lines) and bullet lists, in order."""
    out, para, items = [], [], None
    for line in lines + [""]:
        if line.startswith("- "):
            if para:
                out.append(("p", " ".join(para)))
                para = []
            items = items if items is not None else []
            items.append(line[2:].strip())
        elif line.startswith("  ") and items:
            items[-1] += " " + line.strip()
        elif not line.strip():
            if para:
                out.append(("p", " ".join(para)))
                para = []
            if items is not None:
                out.append(("ul", items))
                items = None
        else:
            if items is not None:
                out.append(("ul", items))
                items = None
            para.append(line.strip())
    return out


KEY_LINE = re.compile(r"^(`[^`]+`)(\s*(·|=)\s*`[^`]+`)*$")


def _keys(text):
    """[(key, value or None)] from a key line."""
    out = []
    for part in text.split(" · "):
        codes = re.findall(r"`([^`]+)`", part)
        out.append((codes[0], codes[1] if len(codes) > 1 else None))
    return out


def _entry(name, lines, module, names):
    entry = {"name": name, "keys": [], "also": [], "tips": [], "unconfirmed": [], "body": []}
    blocks = _blocks(lines)
    if blocks and blocks[0][0] == "p" and KEY_LINE.match(blocks[0][1]):
        entry["keys"] = [{"key": k, "value": v} for k, v in _keys(blocks[0][1])]
        blocks = blocks[1:]

    def take(text):
        for prefix, field in (("Also called:", "also"), ("Try:", "tips"), ("Not confirmed:", "unconfirmed")):
            if text.startswith(prefix):
                rest = text[len(prefix):].strip()
                if field == "also":
                    entry["also"] += [w.strip().rstrip(".") for w in rest.split(",") if w.strip()]
                else:
                    entry[field].append(rest)
                return True
        return False

    for kind, content in blocks:
        if kind == "p":
            if not take(content):
                entry["body"].append(("p", content))
        else:
            kept = [item for item in content if not take(item)]
            if kept:
                entry["body"].append(("ul", kept))

    # The id: a catalogue key as it is; else the module and the file value (`sources-velocity`,
    # `lfo-shapes-sah`); else the module and the name.
    first = entry["keys"][0] if entry["keys"] else None
    if first and first["value"] is None and first["key"] in names:
        entry["id"] = first["key"]
    elif first:
        entry["id"] = f"{module['id']}-{slug(first['value'] or first['key'])}"
    else:
        entry["id"] = f"{module['id']}-{slug(name)}"
    return entry


def parse(text=None):
    """The thesaurus as data: {title, intro, prose: {name: blocks}, groups: [{title, id, intro, modules: [...]}]}."""
    text = SOURCE.read_text() if text is None else text
    names = catalogue_names()
    lines = text.splitlines()
    doc = {"title": "", "intro": [], "prose": {}, "groups": []}
    group = module = None
    buf, target = [], ("intro", None)

    def flush():
        nonlocal buf
        kind, obj = target
        if kind == "intro":
            # A paragraph that points at the page itself is for Markdown readers only.
            doc["intro"] = [blk for blk in _blocks(buf) if "docs/thesaurus/index.html" not in str(blk[1])]
        elif kind == "prose":
            doc["prose"][obj] = _blocks(buf)
        elif kind == "group":
            obj["intro"] = _blocks(buf)
        elif kind == "module":
            obj["intro"] = _blocks(buf)
        elif kind == "entry":
            ent, mod = obj
            mod["entries"].append(_entry(ent, buf, mod, names))
        buf = []

    for line in lines:
        if line.startswith("# "):
            doc["title"] = line[2:].strip()
            continue
        m = re.match(r"^(#{2,4}) (.+)$", line)
        if not m:
            buf.append(line)
            continue
        flush()
        level, title = len(m.group(1)), m.group(2).strip()
        if level == 2:
            module = None
            if title in PROSE_GROUPS:
                group = None
                target = ("prose", title)
            else:
                group = {"title": title, "id": slug(title), "intro": [], "modules": []}
                doc["groups"].append(group)
                target = ("group", group)
        elif level == 3:
            module = {"title": title, "id": slug(title), "intro": [], "entries": []}
            group["modules"].append(module)
            target = ("module", module)
        else:
            if module is None:
                module = {"title": group["title"], "id": group["id"], "intro": [], "entries": []}
                group["modules"].append(module)
            target = ("entry", (title, module))
    flush()

    seen = {}
    for g in doc["groups"]:
        for m in g["modules"]:
            for e in m["entries"]:
                if e["id"] in seen:
                    raise ValueError(f"two entries share the id {e['id']}: {seen[e['id']]} and {e['name']}")
                seen[e["id"]] = e["name"]
                e["module"] = m["id"]
    return doc


def entries(doc):
    for g in doc["groups"]:
        for m in g["modules"]:
            for e in m["entries"]:
                yield g, m, e


# ---------------------------------------------------------------------------------------------------------------
# Inline Markdown


def inline(text):
    out = html.escape(text, quote=False)
    out = re.sub(r"`([^`]+)`", r"<code>\1</code>", out)
    out = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", out)
    return out


def blocks_html(blocks):
    parts = []
    for kind, content in blocks:
        if kind == "p":
            parts.append(f"<p>{inline(content)}</p>")
        else:
            parts.append("<ul>" + "".join(f"<li>{inline(i)}</li>" for i in content) + "</ul>")
    return "\n".join(parts)


# ---------------------------------------------------------------------------------------------------------------
# Diagrams: inline SVG, coloured by the page's CSS so they follow light and dark mode.


def _f(x):
    return f"{x:.1f}".rstrip("0").rstrip(".")


def poly(points):
    return "M" + " L".join(f"{_f(x)} {_f(y)}" for x, y in points)


def svg(w, h, title, body):
    return (f'<svg class="dg" role="img" viewBox="0 0 {w} {h}" width="{w}" height="{h}">'
            f"<title>{html.escape(title)}</title>{body}</svg>")


def label(x, y, text, cls="t", anchor="middle"):
    return f'<text class="{cls}" x="{_f(x)}" y="{_f(y)}" text-anchor="{anchor}">{html.escape(text)}</text>'


def axis(x0, y, x1):
    return f'<line class="ax" x1="{_f(x0)}" y1="{_f(y)}" x2="{_f(x1)}" y2="{_f(y)}"/>'


def trace(fn, x0, y0, w, h, n=120, cycles=2.0):
    """fn(phase 0..1) in -1..1, drawn over `cycles` cycles in the box (x0, y0, w, h)."""
    pts = []
    for i in range(n + 1):
        t = min(i / n * cycles, cycles - 1e-9)
        pts.append((x0 + i / n * w, y0 + h / 2 - fn(t % 1.0, t) * h / 2 * 0.9))
    return pts


def panel(fn, title, cycles=2.0, w=300, h=96, cls="ln"):
    body = axis(8, h / 2, w - 8) + f'<path class="{cls}" d="{poly(trace(fn, 8, 6, w - 16, h - 12, cycles=cycles))}"/>'
    return svg(w, h, title, body)


def _rand(seed):
    """A small fixed generator, so random-shaped diagrams come out the same on every build."""
    x = seed
    while True:
        x = (x * 1103515245 + 12345) & 0x7FFFFFFF
        yield x / 0x7FFFFFFF * 2 - 1


SINE = lambda p, t: math.sin(2 * math.pi * p)  # noqa: E731
TRI = lambda p, t: 1 - 4 * abs(p - 0.5)  # noqa: E731
SQUARE = lambda p, t: 1.0 if p < 0.5 else -1.0  # noqa: E731
SAW = lambda p, t: 2 * p - 1  # noqa: E731


def pulse(duty):
    return lambda p, t: 1.0 if p < duty else -1.0


def stepped(values):
    return lambda p, t: values[int(t) % len(values)]


def smooth(values):
    def fn(p, t):
        i = int(t)
        a, b = values[i % len(values)], values[(i + 1) % len(values)]
        k = (1 - math.cos(math.pi * (t - i))) / 2
        return a + (b - a) * k
    return fn


def row(items, gap=16):
    """Several small SVGs side by side, each with a caption under it."""
    cells = "".join(f'<div class="cell">{s}<span>{html.escape(c)}</span></div>' for s, c in items)
    return f'<div class="row">{cells}</div>'


def adsr(stage):
    w, h = 340, 140
    x0, y0, y1 = 14, 22, 112
    a, d, hold, r = 60, 50, 110, 90
    s = 0.55
    pts = [(x0, y1), (x0 + a, y0), (x0 + a + d, y1 - (y1 - y0) * s), (x0 + a + d + hold, y1 - (y1 - y0) * s),
           (x0 + a + d + hold + r, y1)]
    segs = {"attack": 0, "decay": 1, "sustain": 2, "release": 3}
    body = axis(8, y1, w - 8)
    for i in range(4):
        cls = "hi" if segs.get(stage) == i else "ln dim"
        body += f'<path class="{cls}" d="{poly(pts[i:i + 2])}"/>'
    on, off = pts[0][0], pts[3][0]
    body += f'<line class="mk" x1="{on}" y1="{y0 - 10}" x2="{on}" y2="{y1}"/>'
    body += f'<line class="mk" x1="{off}" y1="{y0 - 10}" x2="{off}" y2="{y1}"/>'
    body += label(on + 3, y0 - 12, "note on", "t s", "start") + label(off + 3, y0 - 12, "note off", "t s", "start")
    for i, name in enumerate("ADSR"):
        cx = (pts[i][0] + pts[i + 1][0]) / 2
        body += label(cx, y1 + 18, name, "t b" if segs.get(stage) == i else "t")
    title = f"An envelope: attack, decay, sustain, release{', with the ' + stage + ' stage marked' if stage else ''}"
    return svg(w, h, title, body)


def bode(curves, title, w=340, h=150, legend=True):
    """Magnitude curves on a log-frequency axis: [(label, fn(w) -> |H|, cls)]."""
    x0, x1, top, bot = 12, w - 10, 14, h - 26
    dbmax, dbmin = 18, -36

    def y(db):
        db = max(dbmin, min(dbmax, db))
        return top + (dbmax - db) / (dbmax - dbmin) * (bot - top)

    body = axis(x0, y(0), x1)
    body += f'<line class="mk" x1="{(x0 + x1) / 2}" y1="{top}" x2="{(x0 + x1) / 2}" y2="{bot}"/>'
    body += label((x0 + x1) / 2, bot + 16, "cutoff", "t s") + label(x0, bot + 16, "low", "t s", "start")
    body += label(x1, bot + 16, "high", "t s", "end")
    for i, (name, fn, cls) in enumerate(curves):
        pts = []
        for k in range(81):
            om = 10 ** (-2 + 4 * k / 80)
            mag = abs(fn(om))
            db = 20 * math.log10(max(mag, 1e-6))
            pts.append((x0 + k / 80 * (x1 - x0), y(db)))
        body += f'<path class="{cls}" d="{poly(pts)}"/>'
        if legend and name:
            body += label(x1, top + 4 + i * 14, name, f"t s {cls}", "end")
    return svg(w, h, title, body)


def lp2(q=0.707):
    return lambda om: 1 / complex(1 - om * om, om / q)


def hp2(q=0.707):
    return lambda om: (-om * om) / complex(1 - om * om, om / q)


def bp2(q=1.5):
    return lambda om: complex(0, om / q) / complex(1 - om * om, om / q)


def notch2(q=1.0):
    return lambda om: (1 - om * om) / complex(1 - om * om, om / q)


def lp4(q=0.707):
    return lambda om: lp2(q)(om) * lp2(0.54)(om)


def shifted(fn, k):
    return lambda om: fn(om / k)


def blocks_diagram(boxes, arrows, title, w=340, h=120):
    """boxes: {name: (x, y, w, h, label, cls)}; arrows: [(from, to, label)]."""
    body = ""  # the arrowhead is the sprite's one #ar marker, so a hidden diagram can't take it along
    for name, (x, y, bw, bh, text, cls) in boxes.items():
        body += f'<rect class="bx {cls}" x="{x}" y="{y}" width="{bw}" height="{bh}" rx="8"/>'
        body += label(x + bw / 2, y + bh / 2 + 4, text, "t")
    for a, b, text in arrows:
        ax, ay, aw, ah = boxes[a][:4]
        bx, by, bw, bh = boxes[b][:4]
        if abs((ay + ah / 2) - (by + bh / 2)) < 4 or ax + aw < bx:
            x1, y1, x2, y2 = ax + aw, ay + ah / 2, bx - 2, by + bh / 2
        else:
            x1, y1, x2, y2 = ax + aw / 2, ay + ah, bx + bw / 2, by - 2
        body += f'<path class="aw" d="M{_f(x1)} {_f(y1)} L{_f(x2)} {_f(y2)}" marker-end="url(#ar)"/>'
        if text:
            body += label((x1 + x2) / 2, (y1 + y2) / 2 - 6, text, "t s")
    return svg(w, h, title, body)


def fm(dest):
    if dest == "carriers":
        boxes = {"m2": (10, 12, 92, 30, "Modulator 2", "m"), "m1": (10, 70, 92, 30, "Modulator 1", "m"),
                 "c1": (170, 12, 92, 30, "Carrier 1", "c"), "c2": (170, 70, 92, 30, "Carrier 2", "c"),
                 "out": (290, 41, 44, 30, "out", "o")}
        arrows = [("m2", "c1", ""), ("m2", "c2", ""), ("m1", "c1", ""), ("m1", "c2", ""), ("c1", "out", ""),
                  ("c2", "out", "")]
        title = "FM with modulator 2 going to the carriers: both modulators bend both carriers"
    else:
        boxes = {"m2": (10, 41, 82, 30, "Modulator 2", "m"), "m1": (110, 41, 82, 30, "Modulator 1", "m"),
                 "c1": (214, 12, 80, 30, "Carrier 1", "c"), "c2": (214, 70, 80, 30, "Carrier 2", "c")}
        arrows = [("m2", "m1", ""), ("m1", "c1", ""), ("m1", "c2", "")]
        title = "FM with modulator 2 going to modulator 1: a stack that ends on both carriers"
    return blocks_diagram(boxes, arrows, title, w=340, h=112)


def figure(svg_html, caption):
    return f'<figure class="fig">{svg_html}<figcaption>{html.escape(caption)}</figcaption></figure>'


def _pseudo(seed, n):
    g = _rand(seed)
    return [next(g) for _ in range(n)]


def random_walk(seed, n):
    g, v, out = _rand(seed), 0.0, []
    for _ in range(n):
        v += next(g) * 0.35 - v / 8
        out.append(max(-1, min(1, v)))
    return out


def unison_detune():
    w, h = 340, 120
    x0, x1 = 20, w - 20

    def x(c):
        return x0 + (c + 25) / 50 * (x1 - x0)

    body = ""
    for i, (n, yy) in enumerate(((5, 40), (4, 88))):
        spacing = 50 / (n - 1)
        cents = [-25 + spacing * u for u in range(n)]
        if n % 2:
            cents[(n - 1) // 2] = 0
        body += axis(x0, yy, x1) + label(x0, yy - 12, f"Number {n}", "t s", "start")
        for c in cents:
            body += f'<circle class="dot" cx="{_f(x(c))}" cy="{yy}" r="6"/>'
    body += f'<line class="mk" x1="{_f(x(0))}" y1="22" x2="{_f(x(0))}" y2="100"/>'
    body += label(x(-25), 114, "−25 cents", "t s") + label(x(0), 114, "in tune", "t s") + label(x(25), 114, "+25", "t s")
    return svg(w, h, "Unison copies at Detune 50: five copies keep one in tune, four copies don't", body)


def unison_spread():
    w, h = 340, 140
    n = 5
    spacing = 1 / (n - 1)
    pans = []
    for u in range(n):
        odd = min(u, n - 1 - u) & 1
        pans.append((-1 if odd else 1) * (-0.5 + spacing * u))
    cx, scale = 222, 200
    body = f'<line class="ax" x1="{cx}" y1="10" x2="{cx}" y2="112"/>'
    body += label(cx - scale / 2, 132, "left", "t s") + label(cx, 132, "centre", "t s")
    body += label(cx + scale / 2, 132, "right", "t s")
    names = ["lowest copy", "", "middle copy", "", "highest copy"]
    for u, p in enumerate(pans):
        yy = 18 + u * 22
        body += f'<line class="ax" x1="{cx - scale / 2}" y1="{yy}" x2="{cx + scale / 2}" y2="{yy}"/>'
        body += f'<circle class="dot" cx="{_f(cx + p * scale)}" cy="{yy}" r="6"/>'
        body += label(4, yy + 4, names[u], "t s", "start")
    return svg(w, h, "Unison Spread with five copies: copies alternate left and right in pitch order", body)


def osc_sync():
    w, h = 340, 160
    ratio = 1.65
    body = label(10, 12, "osc 1", "t s", "start")
    top = trace(lambda p, t: SAW(p, t), 10, 18, w - 20, 50, cycles=3)
    body += axis(10, 43, w - 10) + f'<path class="ln dim" d="{poly(top)}"/>'
    body += label(10, 92, "osc 2, synced", "t s", "start")
    synced = trace(lambda p, t: SAW(((t - int(t)) * ratio) % 1, t), 10, 98, w - 20, 50, cycles=3)
    body += axis(10, 123, w - 10) + f'<path class="ln" d="{poly(synced)}"/>'
    for k in range(4):
        xx = 10 + k / 3 * (w - 20)
        body += f'<line class="mk" x1="{_f(xx)}" y1="18" x2="{_f(xx)}" y2="154"/>'
    return svg(w, h, "Oscillator sync: oscillator 2 restarts each time oscillator 1 starts a cycle", body)


def retrigger():
    w, h = 340, 150
    body = ""
    starts = {"on": [0.0, 0.0], "off": [0.0, 0.37]}
    g = _rand(7)
    offs = [abs(next(g)) for _ in range(2)]
    for r, (name, label_text) in enumerate((("on", "Retrigger phase 0"), ("off", "Off"))):
        yy = 14 + r * 70
        body += label(10, yy + 6, label_text, "t s", "start")
        for k in range(2):
            x0 = 10 + k * 168
            ph = 0.0 if name == "on" else offs[k]
            pts = trace(lambda p, t, ph=ph: math.sin(2 * math.pi * (t + ph)), x0, yy + 12, 150, 44, cycles=1.5)
            body += axis(x0, yy + 34, x0 + 150) + f'<path class="ln" d="{poly(pts)}"/>'
            body += f'<line class="mk" x1="{x0}" y1="{yy + 10}" x2="{x0}" y2="{yy + 58}"/>'
        body += label(10 + 75, yy + 70, "note 1", "t s") if r else ""
        body += label(178 + 75, yy + 70, "note 2", "t s") if r else ""
    return svg(w, h, "Retrigger phase: at 0 every note starts its wave at the same point; Off starts each new voice "
                     "at a random point", body)


def arp(patterns, title, rows=6):
    w = 340
    cell_w, cell_h = 22, 9
    blocks = []
    y = 4
    body = ""
    for name, seq in patterns:
        body += label(4, y + 12, name, "t s", "start")
        y += 18
        for i, n in enumerate(seq):
            body += f'<rect class="nt" x="{8 + i * cell_w}" y="{y + (rows - 1 - n) * cell_h}" width="{cell_w - 4}" ' \
                    f'height="{cell_h - 2}" rx="2"/>'
        body += f'<rect class="grid" x="6" y="{y - 2}" width="{len(seq) * cell_w}" height="{rows * cell_h + 2}" rx="4"/>'
        y += rows * cell_h + 10
    blocks.append(body)
    return svg(w, y, title, body)


def rhythm(pattern, steps=12):
    w, h = 340, 70
    body = label(4, 14, f"Rhythm {pattern}", "t s", "start")
    for i in range(steps):
        on = pattern[i % len(pattern)] == "0"
        x = 8 + i * 27
        body += f'<rect class="{"nt" if on else "rest"}" x="{x}" y="24" width="22" height="30" rx="4"/>'
    return svg(w, h, f"The rhythm {pattern} repeated: filled steps play, empty steps rest", body)


def sidechain():
    w, h = 340, 130
    x0, x1, top, bot = 12, w - 12, 24, 104
    pts, alt = [], []
    hit, att, rel = 60, 18, 170
    depth = 0.8

    def y(v):
        return top + (1 - v) * (bot - top)

    for k in range(0, x1 - x0 + 1, 2):
        xx = x0 + k
        if k < hit:
            v = v2 = 1.0
        elif k < hit + att:
            p = (k - hit) / att
            v = v2 = 1 - depth * (p * p)
        elif k < hit + att + rel:
            p = (k - hit - att) / rel
            v = 1 - depth + depth * p
            v2 = 1 - depth + depth * (p ** 2.6)
        else:
            v = v2 = 1.0
        pts.append((xx, y(v)))
        alt.append((xx, y(v2)))
    body = axis(x0, bot, x1)
    body += f'<path class="ln dash" d="{poly(alt)}"/><path class="hi" d="{poly(pts)}"/>'
    body += f'<line class="mk" x1="{x0 + hit}" y1="10" x2="{x0 + hit}" y2="{bot}"/>'
    body += label(x0 + hit + 4, 16, "hit", "t s", "start")
    body += label(x0, 16, "volume", "t s", "start")
    body += label(x0 + hit + att + rel * 0.6, bot - 18, "more Shape", "t s")
    return svg(w, h, "Sidechain ducking: the volume dips after a hit and recovers; Shape bends the recovery", body)


def delay_echoes():
    w, h = 340, 140
    body = ""
    for r, (amt, name) in enumerate(((0.45, "Amount low"), (0.78, "Amount high"))):
        yy = 60 + r * 70
        body += label(4, yy - 44, name, "t s", "start") + axis(8, yy, w - 8)
        level = 1.0
        body += f'<rect class="bar dim" x="12" y="{_f(yy - 40)}" width="10" height="40" rx="2"/>'
        for k in range(1, 12):
            level *= amt
            hh = 40 * level
            body += f'<rect class="bar" x="{12 + k * 28}" y="{_f(yy - hh)}" width="10" height="{_f(hh)}" rx="2"/>'
    return svg(w, h, "Delay echoes: each repeat is the last one times Amount, so a higher Amount gives louder, longer "
                     "echoes", body)


def cable():
    boxes = {"s": (8, 40, 92, 34, "Source", "m"), "a": (124, 40, 92, 34, "Amount ±", "o"),
             "d": (240, 40, 92, 34, "Destination", "c")}
    return blocks_diagram(boxes, [("s", "a", ""), ("a", "d", "")],
                          "A patch cable: a source, through an amount, moves a destination", w=340, h=110)


def polarity():
    w, h = 340, 110
    body = ""
    for r, (name, lo) in enumerate((("Bipolar", -1), ("Unipolar", 0))):
        yy = 30 + r * 46
        body += label(8, yy + 4, name, "t s", "start")
        body += f'<line class="ax" x1="100" y1="{yy}" x2="320" y2="{yy}"/>'
        x_lo, x_hi = 210 + lo * 100, 310
        body += f'<rect class="band" x="{x_lo}" y="{yy - 7}" width="{x_hi - x_lo}" height="14" rx="7"/>'
    body += label(110, 100, "−", "t") + label(210, 100, "0", "t") + label(310, 100, "+", "t")
    return svg(w, h, "Polarity: a bipolar source swings both sides of zero; a unipolar one runs from zero up", body)


def filter_route(kind):
    if kind == "parallel":
        boxes = {"i": (8, 40, 50, 30, "in", "o"), "h": (100, 8, 70, 30, "HPF", "m"), "l": (100, 72, 70, 30, "LPF", "m"),
                 "o": (230, 40, 50, 30, "+", "c")}
        arrows = [("i", "h", ""), ("i", "l", ""), ("h", "o", ""), ("l", "o", "")]
        title = "Filter Route Parallel: both filters hear the input and their outputs add"
    else:
        a, b = ("HPF", "LPF") if kind == "h2l" else ("LPF", "HPF")
        boxes = {"i": (8, 40, 50, 30, "in", "o"), "a": (90, 40, 70, 30, a, "m"), "b": (192, 40, 70, 30, b, "m"),
                 "o": (290, 40, 44, 30, "out", "c")}
        arrows = [("i", "a", ""), ("a", "b", ""), ("b", "o", "")]
        title = f"Filter Route {a} then {b}"
    return blocks_diagram(boxes, arrows, title, w=340, h=110)


def velocity_map(what):
    w, h = 300, 120
    x0, x1, top, bot = 20, w - 12, 12, 96
    body = axis(x0, (top + bot) / 2, x1)
    body += f'<line class="ax" x1="{x0}" y1="{top}" x2="{x0}" y2="{bot}"/>'
    body += f'<path class="ln" d="M{x0} {bot} L{x1} {top}"/>'
    mid = x0 + 64 / 127 * (x1 - x0)
    body += f'<line class="mk" x1="{_f(mid)}" y1="{top}" x2="{_f(mid)}" y2="{bot}"/>'
    body += label(x0, 112, "0", "t s") + label(mid, 112, "64", "t s") + label(x1, 112, "127", "t s")
    body += label(x0 + 4, top + 8, "+", "t s", "start") + label(x0 + 4, bot - 2, "−", "t s", "start")
    return svg(w, h, f"The {what} source: below 64 gives negative values, above 64 positive ones", body)


def glide():
    w, h = 300, 110
    x0, x1, top, bot = 14, w - 12, 18, 92
    pts = [(x0, bot), (x0 + 60, bot)]
    for k in range(0, 161, 4):
        p = k / 160
        pts.append((x0 + 60 + k * 1.3, bot - (bot - top) * (1 - math.exp(-4 * p))))
    pts.append((x1, top))
    body = axis(x0, bot, x1) + f'<path class="ln" d="{poly(pts)}"/>'
    body += label(x0 + 2, bot - 6, "last note", "t s", "start") + label(x1, top - 6, "new note", "t s", "end")
    body += f'<line class="mk" x1="{x0 + 60}" y1="{top - 6}" x2="{x0 + 60}" y2="{bot}"/>'
    return svg(w, h, "Portamento: the pitch slides from the last note to the new one", body)


def per_voice_lfo():
    w, h = 340, 140
    body = ""
    body += label(4, 14, "LFO 1 or 3, per sound", "t s", "start")
    pts = trace(SINE, 10, 20, w - 20, 40, cycles=3.3)
    body += axis(10, 40, w - 10) + f'<path class="ln" d="{poly(pts)}"/>'
    body += label(4, 82, "LFO 2 or 4, per voice", "t s", "start")
    for x0, ww in ((10, 150), (180, 150)):
        pts = trace(lambda p, t: -math.cos(2 * math.pi * p), x0, 88, ww, 40, cycles=1.5)
        body += axis(x0, 108, x0 + ww) + f'<path class="ln" d="{poly(pts)}"/>'
        body += f'<line class="mk" x1="{x0}" y1="20" x2="{x0}" y2="132"/>'
    return svg(w, h, "Per-sound LFOs run on regardless of notes; a per-voice sine LFO starts from the bottom at each note", body)


def ring():
    w, h = 340, 100
    pts = trace(lambda p, t: math.sin(2 * math.pi * t) * math.sin(2 * math.pi * t * 4.3), 10, 6, w - 20, 88, n=480,
                cycles=3)
    env = trace(lambda p, t: math.sin(2 * math.pi * t), 10, 6, w - 20, 88, cycles=3)
    return svg(w, h, "Ring mod: two sines multiplied give a wave whose pitch follows neither input",
               axis(10, 50, w - 10) + f'<path class="ln dim dash" d="{poly(env)}"/><path class="ln" d="{poly(pts)}"/>')


def shaper(fn, title):
    w, h = 300, 100
    pts = trace(lambda p, t: fn(math.sin(2 * math.pi * t)), 10, 6, w - 20, 88, n=360, cycles=2)
    ref = trace(SINE, 10, 6, w - 20, 88, cycles=2)
    return svg(w, h, title, axis(10, 50, w - 10) + f'<path class="ln dim dash" d="{poly(ref)}"/>'
                                                    f'<path class="ln" d="{poly(pts)}"/>')


def fold(x, gain=2.2):
    v = x * gain
    while v > 1 or v < -1:
        v = 2 - v if v > 1 else -2 - v
    return v


def crush(x, steps=4):
    return round(x * steps) / steps


def decimate():
    w, h = 300, 100
    pts = []
    n = 14
    for i in range(n * 2):
        t0 = i / (n * 2) * 2
        v = math.sin(2 * math.pi * t0)
        xa, xb = 10 + i / (n * 2) * (w - 20), 10 + (i + 1) / (n * 2) * (w - 20)
        yy = 50 - v * 40
        pts += [(xa, yy), (xb, yy)]
    ref = trace(SINE, 10, 6, w - 20, 88, cycles=2)
    return svg(w, h, "Decimation holds each sample longer, turning the wave into steps along time",
               axis(10, 50, w - 10) + f'<path class="ln dim dash" d="{poly(ref)}"/><path class="ln" d="{poly(pts)}"/>')


def morph_svf():
    return bode([("Morph 0", lp2(1.2), "ln"), ("Morph 25", bp2(1.2), "hi"), ("Morph 50", hp2(1.2), "ln dash")],
                "SVF Bandpass on the Lpf slot: Morph moves it from low-pass through band-pass to high-pass")


NOTE_UP = [0, 1, 2, 0, 1, 2, 0, 1, 2]
TEXTBOOK = "Textbook filter curves to show the shape, not measured from the firmware."
WAVE_NOTE = "Two cycles of the ideal shape."


def diagrams():
    """{entry id: figure HTML}."""
    waves = {
        "oscillator-types-sine": (panel(SINE, "A sine wave"), WAVE_NOTE),
        "oscillator-types-triangle": (panel(TRI, "A triangle wave"), WAVE_NOTE),
        "oscillator-types-square": (panel(SQUARE, "A square wave"), WAVE_NOTE),
        "oscillator-types-saw": (panel(SAW, "A saw wave"), WAVE_NOTE + " The firmware's saw may run the other way."),
        "lfo-shapes-sine": (panel(SINE, "A sine LFO"), WAVE_NOTE),
        "lfo-shapes-triangle": (panel(TRI, "A triangle LFO"), WAVE_NOTE),
        "lfo-shapes-square": (panel(SQUARE, "A square LFO"), WAVE_NOTE),
        "lfo-shapes-saw": (panel(SAW, "A saw LFO, ramping up then jumping back", cycles=2),
                           "The LFO's value is its phase, so it ramps up and jumps back."),
        "lfo-shapes-sah": (panel(stepped(_pseudo(3, 8)), "Sample and hold: a new random value each cycle", cycles=6),
                           "One possible run: a new random value at the start of each cycle."),
        "lfo-shapes-rwalk": (panel(stepped(random_walk(5, 12)), "Random walk: small random steps", cycles=10),
                                   "One possible run: small steps, pulled back toward zero."),
        "lfo-shapes-warbler": (panel(smooth(_pseudo(11, 12)), "Warble: a smooth random curve", cycles=12),
                              "One possible run: a smooth glide to a new random target, picked twice per Rate cycle."),
    }
    figs = {k: figure(*v) for k, v in waves.items()}

    pw = row([(panel(pulse(0.5), "Square, even", w=104, h=64), "even square"),
              (panel(pulse(0.7), "Narrower pulse", w=104, h=64), "higher"),
              (panel(pulse(0.88), "Thin pulse", w=104, h=64), "higher still")])
    figs["defaultParams.oscAPulseWidth"] = (f'<figure class="fig">{pw}<figcaption>On a Square oscillator, Pulse Width '
                                            "narrows the low part of the wave. The steps aren't drawn to "
                                            "scale.</figcaption></figure>")

    for stage in ("attack", "decay", "sustain", "release"):
        figs[f"defaultParams.envelope1.{stage}"] = figure(
            adsr(stage), "Straight lines for clarity; the firmware's stages are curves.")

    figs["lpfMode"] = figure(bode([("12dB", lp2(), "ln"), ("24dB", lp4(), "hi")],
                                  "A 12 dB and a 24 dB low-pass"), TEXTBOOK)
    figs["filter-modes-12db"] = figs["lpfMode"]
    figs["filter-modes-24db"] = figs["lpfMode"]
    figs["defaultParams.lpfFrequency"] = figure(
        bode([("lower", shifted(lp4(), 0.25), "ln dash"), ("", lp4(), "hi"), ("higher", shifted(lp4(), 4), "ln")],
             "Moving the low-pass cutoff"), TEXTBOOK)
    figs["defaultParams.lpfResonance"] = figure(
        bode([("low", lp4(0.7), "ln dash"), ("medium", lp4(2.0), "ln"), ("high", lp4(6.0), "hi")],
             "Resonance raises a peak at the cutoff"), TEXTBOOK)
    figs["defaultParams.lpfMorph"] = figure(morph_svf(), TEXTBOOK)
    figs["filter-modes-svf-band"] = figure(bode([("", bp2(), "hi")], "A band-pass response", legend=False), TEXTBOOK)
    figs["filter-modes-svf-notch"] = figure(bode([("", notch2(), "hi")], "A notch response", legend=False), TEXTBOOK)
    figs["filter-modes-hpladder"] = figure(bode([("", hp2(), "hi")], "A high-pass response", legend=False), TEXTBOOK)
    figs["filterRoute"] = (f'<figure class="fig"><div class="stack">{filter_route("h2l")}{filter_route("parallel")}'
                           "</div><figcaption>Hpf &gt; Lpf, the default, and Parallel.</figcaption></figure>")

    figs["unison.detune"] = figure(unison_detune(), "Detune 50 spreads the copies from −25 to +25 cents, evenly.")
    figs["unison.spread"] = figure(unison_spread(), "Relative positions only. How far 50 reaches isn't confirmed.")
    figs["osc2.oscillatorSync"] = figure(osc_sync(), "Oscillator 2 restarts at every dashed line, the start of "
                                                     "each oscillator 1 cycle.")
    figs["osc1.retrigPhase"] = figure(retrigger(), "Dashed lines are note-ons.")
    figs["modulator1.retrigPhase"] = figs["osc1.retrigPhase"]
    figs["mode"] = figure(fm("carriers"), "FM's layout, with Destination set to Carriers.")
    figs["modulator2.toModulator1"] = (f'<figure class="fig"><div class="stack">{fm("carriers")}{fm("stack")}</div>'
                                       "<figcaption>Destination Carriers, then Destination Modulator 1."
                                       "</figcaption></figure>")
    figs["synth-modes-fm"] = figure(fm("carriers"), "Both modulators bend both carriers.")
    figs["synth-modes-ringmod"] = figure(ring(), "Dashed: the slower input. The product follows neither input's pitch.")
    figs["defaultParams.modulator1Amount"] = figs["synth-modes-fm"]

    figs["arpeggiator.noteMode"] = figure(
        arp([("Up", [0, 1, 2, 0, 1, 2, 0, 1, 2]), ("Down", [2, 1, 0, 2, 1, 0, 2, 1, 0]),
             ("Up & Down", [0, 1, 2, 2, 1, 0, 0, 1, 2])],
            "Note Mode with a held three-note chord: Up, Down, and Up and Down", rows=3),
        "From the community firmware's arpeggiator docs, with a held C-E-G chord.")
    figs["arpeggiator.octaveMode"] = figure(
        arp([("Up, 2 octaves", [0, 1, 2, 3, 4, 5, 0, 1, 2, 3, 4, 5])],
            "Octave Mode Up over two octaves with a held three-note chord", rows=6),
        "From the community firmware's arpeggiator docs, with a held C-E-G chord.")
    figs["defaultParams.rhythm"] = figure(rhythm("0-00"), "The Rhythm option 0-00 from the catalogue: 0 plays, − rests.")

    sc = sidechain()
    figs["compressor->defaultParams.volume"] = figure(
        sc, "A sketch of one hit. With a positive amount the volume dips, then recovers.")
    figs["defaultParams.compressorShape"] = figure(sc, "A sketch: the dashed curve stays down longer before it "
                                                       "comes back.")
    figs["sources-compressor"] = figs["compressor->defaultParams.volume"]
    figs["defaultParams.delayFeedback"] = figure(delay_echoes(), "Proportions only. The grey bar is the dry note.")

    figs["patching-words-patch-cable"] = figure(cable(), "The amount can be negative, which turns the source upside "
                                                         "down.")
    figs["patching-words-polarity"] = figure(polarity(), "The shaded band is the range the source covers.")
    figs["patching-words-per-sound-and-per-voice"] = figure(per_voice_lfo(), "A sine LFO; dashed lines are note-ons. A per-voice Sine, Triangle or Saw restarts from the bottom, a Square from the top.")
    figs["sources-lfo2"] = figs["patching-words-per-sound-and-per-voice"]
    figs["sources-velocity"] = figure(velocity_map("Velocity"), "Velocity 64 is the middle.")
    figs["sources-note"] = figure(velocity_map("Note").replace("127", "127").replace("Velocity", "Note"),
                                  "MIDI note 64 is the middle.")
    figs["defaultParams.portamento"] = figure(glide(), "A sketch of the slide's shape.")
    figs["defaultParams.waveFold"] = figure(shaper(fold, "Wavefolding a sine"),
                                            "A textbook fold. The firmware uses its own polynomial curve, so the exact "
                                            "shape differs. Dashed: the input.")
    figs["clippingAmount"] = figure(shaper(lambda x: math.tanh(3 * x) / math.tanh(3), "Soft clipping a sine"),
                                    "Soft clipping with a tanh curve, as the firmware's saturation uses. Dashed: the "
                                    "input.")
    figs["defaultParams.bitCrush"] = figure(shaper(crush, "Bitcrushing a sine into a few levels"),
                                            "Fewer levels than any real setting, to make the steps visible. Dashed: "
                                            "the input.")
    figs["defaultParams.sampleRateReduction"] = figure(decimate(), "Exaggerated to make the steps visible. Dashed: the "
                                                                   "input.")
    return figs


# ---------------------------------------------------------------------------------------------------------------
# See also


SEE_ALSO = {
    "defaultParams.carrier1Feedback": ["defaultParams.modulator1Feedback", "defaultParams.modFXFeedback",
                                       "defaultParams.delayFeedback"],
    "defaultParams.modulator1Feedback": ["defaultParams.carrier1Feedback"],
    "defaultParams.modFXFeedback": ["defaultParams.carrier1Feedback", "defaultParams.delayFeedback"],
    "defaultParams.delayFeedback": ["delay.sync", "defaultParams.delayRate", "defaultParams.carrier1Feedback"],
    "osc1.retrigPhase": ["modulator1.retrigPhase", "polyphonic"],
    "modulator1.retrigPhase": ["osc1.retrigPhase"],
    "lfo1->cable.pitch": ["lfo1.type", "patching-words-patch-cable"],
    "compressor->defaultParams.volume": ["sources-compressor", "sidechain.sync", "song.reverb.compressor.volume"],
    "sources-compressor": ["compressor->defaultParams.volume"],
    "song.reverb.compressor.volume": ["compressor->defaultParams.volume"],
    "defaultParams.lpfMorph": ["defaultParams.hpfMorph", "lpfMode", "filter-modes-svf-band"],
    "defaultParams.hpfMorph": ["defaultParams.lpfMorph", "filter-modes-hpladder"],
    "lpfMode": ["defaultParams.lpfMorph", "defaultParams.hpfMorph", "filterRoute"],
    "defaultParams.oscAPulseWidth": ["oscillator-types-square", "oscillator-types-analogsquare"],
    "osc2.oscillatorSync": ["defaultParams.oscBVolume", "osc1.transpose"],
    "mode": ["synth-modes-subtractive", "synth-modes-fm", "synth-modes-ringmod"],
    "unison.num": ["unison.detune", "unison.spread"],
    "unison.detune": ["unison.num", "unison.spread", "osc1.cents"],
    "unison.spread": ["unison.num", "unison.detune"],
    "polyphonic": ["maxVoices", "defaultParams.portamento", "voicePriority"],
    "defaultParams.portamento": ["polyphonic", "defaultParams.glideProbability"],
    "defaultParams.glideProbability": ["defaultParams.portamento"],
    "lfo1.sync": ["defaultParams.lfo1Rate", "patching-words-per-sound-and-per-voice"],
    "defaultParams.lfo1Rate": ["lfo1.sync"],
    "arpeggiator.sync": ["defaultParams.arpeggiatorRate"],
    "defaultParams.arpeggiatorRate": ["arpeggiator.sync"],
    "delay.sync": ["defaultParams.delayRate"],
    "defaultParams.delayRate": ["delay.sync"],
    "defaultParams.rhythm": ["defaultParams.sequenceLength"],
    "defaultParams.sequenceLength": ["defaultParams.rhythm"],
    "defaultParams.volume": ["sources-velocity", "patching-words-destination"],
    "defaultParams.reverbAmount": ["song.reverb.model", "song.reverb.roomSize"],
    "patching-words-polarity": ["sources-aftertouch", "sources-x", "sources-y"],
    "patching-words-patch-cable": ["patching-words-amount", "patching-words-polarity", "patching-words-new-cable"],
    "patching-words-per-sound-and-per-voice": ["lfo1.type", "sources-lfo1", "sources-lfo2"],
    "the-app-s-words-roll": ["the-app-s-words-template", "the-app-s-words-roll-number", "the-app-s-words-area-roll"],
    "the-app-s-words-area-roll": ["the-app-s-words-roll"],
    "the-app-s-words-template": ["the-app-s-words-roll", "the-app-s-words-starting-sound"],
    "the-app-s-words-not-saved": ["song.reverb.roomSize", "clip.bendRange"],
    "the-app-s-words-edited": ["the-app-s-words-send"],
    "arpeggiator.mpeVelocity": ["sources-aftertouch", "sources-y"],
    "defaultParams.noiseVolume": ["mode"],
}


def see_also(doc):
    """{id: [ids]}: the table above, both ways, plus entries of the same name elsewhere (Feedback, Attack, Sync)."""
    ids = {e["id"] for _, _, e in entries(doc)}
    out = {i: [] for i in ids}

    def add(a, b):
        if a != b and b not in out[a]:
            out[a].append(b)

    for a, bs in SEE_ALSO.items():
        for b in bs:
            if a not in ids or b not in ids:
                raise ValueError(f"see-also names an unknown entry: {a} -> {b}")
            add(a, b)
            add(b, a)
    by_name = {}
    for _, _, e in entries(doc):
        by_name.setdefault(e["name"], []).append(e["id"])
    for same in by_name.values():
        for a in same:
            for b in same:
                add(a, b)
    return out


# ---------------------------------------------------------------------------------------------------------------
# The page


CSS = r"""
:root {
  color-scheme: light dark;
  --bg0: light-dark(#f6f6f8, #0d0e10);
  --bg1: light-dark(#ffffff, #131417);
  --bg2: light-dark(#eef0f3, #1b1d21);
  --bg3: light-dark(#e3e6eb, #25282d);
  --line: light-dark(#e1e3e8, #23262b);
  --line-strong: light-dark(#c9ccd3, #33373e);
  --text: light-dark(#16181c, #edeef0);
  --text2: light-dark(#454a53, #a3a7af);
  --text3: light-dark(#5f646d, #8a8f98);
  --accent: light-dark(#5452d6, #8e8cff);
  --accent-soft: light-dark(#5452d61f, #8e8cff24);
  --on-accent: light-dark(#ffffff, #0d0e10);
  --ok: light-dark(#1f8a59, #4cc38a);
  --warn: light-dark(#9a6200, #e5a53a);
  --warn-soft: light-dark(#e5a53a24, #e5a53a1f);
  --radius: 12px;
  --nav-w: 17rem;
  accent-color: var(--accent);
  scrollbar-color: var(--line-strong) transparent;
}
* { box-sizing: border-box; }
html { scroll-padding-top: 6.5rem; }
body {
  margin: 0; background: var(--bg0); color: var(--text);
  font: 16px/1.6 Inter, ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  font-feature-settings: "tnum" 1;
}
a { color: var(--accent); }
code {
  font: 0.86em/1.4 ui-monospace, "SF Mono", Menlo, Consolas, monospace;
  background: var(--bg2); border: 1px solid var(--line); border-radius: 6px; padding: 0.05em 0.35em;
  overflow-wrap: anywhere;
}
:where(a, button, input, summary):focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; border-radius: 6px; }
.skip { position: absolute; left: 1rem; top: -4rem; background: var(--accent); color: var(--on-accent); padding: 0.6rem 1rem; border-radius: 8px; z-index: 10; }
.skip:focus { top: 0.75rem; }
.vh { position: absolute !important; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

header.top {
  position: sticky; top: 0; z-index: 5; background: color-mix(in srgb, var(--bg0) 88%, transparent);
  backdrop-filter: blur(10px); border-bottom: 1px solid var(--line);
}
.top-in { max-width: 82rem; margin: 0 auto; padding: 0.9rem 1.25rem; display: flex; gap: 1rem; align-items: center; flex-wrap: wrap; }
.brand { display: flex; align-items: center; gap: 0.6rem; font-weight: 650; font-size: 1.05rem; margin-right: auto; }
.brand svg { flex: none; }
.search { position: relative; flex: 1 1 22rem; max-width: 36rem; }
.search input {
  width: 100%; min-height: 44px; padding: 0.55rem 2.6rem 0.55rem 2.6rem; font: inherit; color: var(--text);
  background: var(--bg1); border: 1px solid var(--line-strong); border-radius: 999px;
}
.search input::placeholder { color: var(--text3); }
.search .icon { position: absolute; left: 0.95rem; top: 50%; translate: 0 -50%; color: var(--text3); pointer-events: none; }
.search kbd {
  position: absolute; right: 0.8rem; top: 50%; translate: 0 -50%; font: 0.75rem ui-monospace, Menlo, monospace;
  color: var(--text3); border: 1px solid var(--line-strong); border-radius: 5px; padding: 0 0.35rem;
}
.toggle { display: inline-flex; align-items: center; gap: 0.5rem; min-height: 44px; color: var(--text2); font-size: 0.92rem; cursor: pointer; }
.toggle input { width: 1.1rem; height: 1.1rem; }
.toggle .short { display: none; }
.status { width: 100%; color: var(--text3); font-size: 0.85rem; margin: -0.3rem 0 0; }

.layout { max-width: 82rem; margin: 0 auto; padding: 0 1.25rem; display: grid; grid-template-columns: var(--nav-w) minmax(0, 1fr); gap: 2.5rem; }
nav.modules { position: sticky; top: 6.5rem; align-self: start; max-height: calc(100dvh - 7.5rem); overflow: auto; padding: 1.25rem 0 2rem; }
nav.modules h2 { font-size: 0.72rem; letter-spacing: 0.08em; text-transform: uppercase; color: var(--text3); margin: 1.1rem 0 0.35rem 0.6rem; font-weight: 650; }
nav.modules ul { list-style: none; margin: 0; padding: 0; }
nav.modules li { display: flex; align-items: center; }
nav.modules a {
  flex: 1; display: flex; justify-content: space-between; gap: 0.5rem; padding: 0.3rem 0.6rem; min-height: 32px; align-items: center;
  color: var(--text2); text-decoration: none; border-radius: 8px; font-size: 0.93rem;
}
nav.modules a:hover { background: var(--bg2); color: var(--text); }
nav.modules a[aria-current="true"] { color: var(--text); background: var(--bg2); font-weight: 600; box-shadow: inset 3px 0 0 var(--accent); }
nav.modules .count { white-space: nowrap; color: var(--text3); font-size: 0.8rem; font-variant-numeric: tabular-nums; }
nav.modules button.only {
  min-width: 32px; min-height: 32px; border: 0; background: none; color: var(--text3); border-radius: 8px; cursor: pointer; display: grid; place-items: center;
}
nav.modules button.only:hover { background: var(--bg2); color: var(--text); }
nav.modules button.only[aria-pressed="true"] { color: var(--on-accent); background: var(--accent); }
nav.modules .only-gap { min-width: 32px; }
nav.modules .all { margin: 0.25rem 0.6rem 0; }
.navtoggle { display: none; }

main { padding: 1.5rem 0 6rem; min-width: 0; }
.hero h1 { font-size: clamp(1.8rem, 3vw, 2.4rem); line-height: 1.15; letter-spacing: -0.02em; margin: 0.4rem 0 0.8rem; }
.hero p, .prose p, .prose li { color: var(--text2); max-width: 46rem; }
.prose { background: var(--bg1); border: 1px solid var(--line); border-radius: var(--radius); padding: 0.4rem 1.5rem 1rem; margin: 1.5rem 0 2.5rem; }
.prose h2 { font-size: 1.1rem; }
.filterbar { display: none; align-items: center; gap: 0.75rem; flex-wrap: wrap; background: var(--accent-soft); border-radius: var(--radius); padding: 0.6rem 1rem; margin: 0 0 1.5rem; }
.filterbar:not([hidden]) { display: flex; }
.btn { min-height: 36px; padding: 0.35rem 0.9rem; border-radius: 999px; border: 1px solid var(--line-strong); background: var(--bg1); color: var(--text); font: inherit; font-size: 0.9rem; cursor: pointer; }
.btn:hover { border-color: var(--accent); }

section.group > h2 { font-size: 0.78rem; letter-spacing: 0.1em; text-transform: uppercase; color: var(--accent); margin: 3rem 0 0.25rem; }
section.module > h3 { font-size: 1.45rem; letter-spacing: -0.01em; margin: 0.5rem 0 0.5rem; }
.intro p { color: var(--text2); max-width: 46rem; }
.entries { display: grid; grid-template-columns: minmax(0, 1fr); gap: 1rem; margin: 1rem 0 2rem; }
article.entry {
  background: var(--bg1); border: 1px solid var(--line); border-radius: var(--radius); padding: 1.15rem 1.4rem 1.2rem;
  scroll-margin-top: 6.5rem;
}
article.entry:target { border-color: var(--accent); box-shadow: 0 0 0 3px var(--accent-soft); }
.entry-head { display: flex; align-items: start; gap: 0.75rem; }
.entry-head h4 { font-size: 1.18rem; margin: 0; line-height: 1.35; flex: 1; }
.where { color: var(--text3); font-size: 0.82rem; margin-top: 0.1rem; }
.copy { position: relative; flex: none; }
.copy button {
  min-width: 36px; min-height: 36px; border-radius: 10px; border: 1px solid var(--line); background: var(--bg2); color: var(--text2);
  display: grid; place-items: center; cursor: pointer;
}
.copy button:hover { color: var(--text); border-color: var(--line-strong); }
.copy .ok { display: none; }
.copy button[data-copied] .ok { display: block; color: var(--ok); }
.copy button[data-copied] .link { display: none; }
.copy .tip { position: absolute; right: 0; top: calc(100% + 6px); background: var(--text); color: var(--bg0); font-size: 0.78rem; padding: 0.2rem 0.55rem; border-radius: 6px; white-space: nowrap; opacity: 0; transition: opacity 0.15s; pointer-events: none; }
.copy button[data-copied] + .tip, .copy button[data-failed] + .tip { opacity: 1; }
.keys { display: flex; flex-wrap: wrap; gap: 0.35rem; margin: 0.6rem 0 0.2rem; }
.keys code { font-size: 0.78rem; }
.also { color: var(--text3); font-size: 0.88rem; margin: 0.35rem 0 0; }
.also b { font-weight: 600; color: var(--text2); }
.body p { margin: 0.7rem 0; max-width: 46rem; }
.body ul { margin: 0.5rem 0; padding-left: 1.2rem; max-width: 46rem; }
.body li { margin: 0.25rem 0; color: var(--text2); }
.body li::marker { color: var(--text3); }
.try, .unsure { display: flex; gap: 0.6rem; border-radius: 10px; padding: 0.6rem 0.85rem; margin: 0.75rem 0 0; max-width: 46rem; font-size: 0.95rem; }
.try { background: var(--accent-soft); }
.try svg { color: var(--accent); flex: none; margin-top: 0.2rem; }
.unsure { background: var(--warn-soft); border-left: 3px solid var(--warn); }
.unsure svg { color: var(--warn); flex: none; margin-top: 0.2rem; }
.badge { display: inline-flex; align-items: center; gap: 0.3rem; font-size: 0.72rem; font-weight: 650; letter-spacing: 0.02em; color: var(--warn); border: 1px solid currentColor; border-radius: 999px; padding: 0.05rem 0.5rem; margin-left: 0.5rem; vertical-align: 0.15em; white-space: nowrap; }
.seealso { margin: 0.85rem 0 0; font-size: 0.88rem; color: var(--text3); }
.seealso a { text-decoration: none; margin-right: 0.9rem; display: inline-block; }
.seealso a:hover { text-decoration: underline; }
.fig { margin: 1rem 0 0.2rem; padding: 0.9rem 1rem 0.7rem; background: var(--bg0); border: 1px solid var(--line); border-radius: 10px; max-width: 46rem; }
.fig figcaption { color: var(--text3); font-size: 0.82rem; margin-top: 0.4rem; }
.fig .row { display: flex; gap: 1rem; flex-wrap: wrap; }
.fig .cell { display: grid; justify-items: center; gap: 0.1rem; color: var(--text3); font-size: 0.78rem; }
.fig .stack { display: grid; grid-template-columns: minmax(0, 1fr); gap: 0.5rem; }
svg.dg { display: block; max-width: 100%; height: auto; overflow: visible; }
svg.dg .ax { stroke: var(--line-strong); stroke-width: 1; }
svg.dg .mk { stroke: var(--text3); stroke-width: 1; stroke-dasharray: 3 4; }
svg.dg .ln { fill: none; stroke: var(--accent); stroke-width: 2.2; stroke-linejoin: round; stroke-linecap: round; }
svg.dg .hi { fill: none; stroke: var(--warn); stroke-width: 3.2; stroke-linejoin: round; stroke-linecap: round; }
svg.dg .dim { stroke: var(--text3); }
svg.dg .dash { stroke-dasharray: 5 5; }
svg.dg .t { fill: var(--text2); font: 12px Inter, system-ui, sans-serif; }
svg.dg .t.s { font-size: 11px; fill: var(--text3); }
svg.dg .t.b { fill: var(--warn); font-weight: 700; }
svg.dg .t.hi { fill: var(--warn); stroke: none; }
svg.dg .t.ln { fill: var(--accent); stroke: none; }
svg.dg .dot { fill: var(--accent); }
svg.dg .bx { fill: var(--bg1); stroke: var(--line-strong); stroke-width: 1.2; }
svg.dg .bx.m { stroke: var(--accent); }
svg.dg .bx.c { stroke: var(--ok); }
svg.dg .aw { stroke: var(--text2); stroke-width: 1.5; fill: none; }
.arh { fill: var(--text2); }
svg.dg .nt { fill: var(--accent); }
svg.dg .rest { fill: none; stroke: var(--line-strong); stroke-dasharray: 3 3; }
svg.dg .grid { fill: none; stroke: var(--line); }
svg.dg .bar { fill: var(--accent); }
svg.dg .bar.dim { fill: var(--text3); }
svg.dg .band { fill: var(--accent); opacity: 0.55; }
.empty { color: var(--text2); padding: 2rem 0; }
::highlight(hit) { background-color: light-dark(#ffe08a, #6b5512); color: inherit; }
mark { background: light-dark(#ffe08a, #6b5512); color: inherit; border-radius: 3px; }
footer { color: var(--text3); font-size: 0.85rem; padding: 2rem 0; border-top: 1px solid var(--line); margin-top: 3rem; }

@media (max-width: 860px) {
  .layout { grid-template-columns: minmax(0, 1fr); gap: 0; }
  nav.modules { position: static; max-height: none; padding: 0.5rem 0 0; }
  nav.modules .navlist { display: none; }
  nav.modules.open .navlist { display: block; }
  .navtoggle { display: flex; width: 100%; justify-content: space-between; align-items: center; min-height: 44px; padding: 0.5rem 0.9rem; border: 1px solid var(--line); border-radius: var(--radius); background: var(--bg1); color: var(--text); font: inherit; cursor: pointer; }
  article.entry { scroll-margin-top: 8rem; padding: 1rem 1rem 1.1rem; }
  .top-in { padding: 0.7rem 1rem; gap: 0.6rem; }
  .brand { display: none; }
  .toggle .long { display: none; }
  .toggle .short { display: inline; }
  html { scroll-padding-top: 8rem; }
  .search kbd { display: none; }
  .fig { padding: 0.7rem 0.6rem 0.6rem; }
  .search { flex-basis: 100%; }
}
@media (prefers-reduced-motion: reduce) { * { transition: none !important; scroll-behavior: auto !important; } }
@media (forced-colors: active) { svg.dg .ln, svg.dg .hi { stroke: CanvasText; } svg.dg .nt, svg.dg .dot, svg.dg .bar { fill: CanvasText; } }
"""

JS = r"""
(() => {
  const q = document.getElementById('q');
  const onlyUnsure = document.getElementById('unsure');
  const status = document.getElementById('status');
  const bar = document.getElementById('filterbar');
  const barText = document.getElementById('filtertext');
  const cards = [...document.querySelectorAll('article.entry')];
  const modules = [...document.querySelectorAll('section.module')];
  const groups = [...document.querySelectorAll('section.group')];
  const navLinks = [...document.querySelectorAll('nav.modules a[data-module]')];
  const onlyButtons = [...document.querySelectorAll('nav.modules button.only')];
  const empty = document.getElementById('empty');
  let moduleFilter = null;
  const norm = s => s.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '').trim();
  const terms = () => norm(q.value).split(/\s+/).filter(Boolean);
  // A word of one or two letters (Q, PW, fm) matches whole words only; a longer one matches anywhere.
  const pattern = t => {
    const e = t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    return new RegExp(t.length <= 2 ? `(?<![a-z0-9])${e}(?![a-z0-9])` : e, 'g');
  };
  // What a search reads: the name, synonyms and keys, and the card's own text, not the diagrams' labels.
  const plain = c => {
    const out = [];
    const w = document.createTreeWalker(c, NodeFilter.SHOW_TEXT);
    for (let n = w.nextNode(); n; n = w.nextNode()) if (!n.parentElement.closest('svg, .copy')) out.push(n.data);
    return out.join(' ');
  };
  const text = new Map(cards.map(c => [c, norm(c.dataset.s + ' ' + plain(c))]));

  function highlight(ts) {
    if (!('highlights' in CSS)) return;
    CSS.highlights.clear();
    if (!ts.length) return;
    const ranges = [];
    for (const c of cards) {
      if (c.hidden) continue;
      const walker = document.createTreeWalker(c, NodeFilter.SHOW_TEXT);
      for (let n = walker.nextNode(); n; n = walker.nextNode()) {
        if (n.parentElement.closest('svg, .copy')) continue;
        const low = n.data.toLowerCase();
        for (const t of ts) {
          for (const m of low.matchAll(pattern(t))) {
            const r = new Range();
            r.setStart(n, m.index); r.setEnd(n, m.index + m[0].length);
            ranges.push(r);
          }
        }
      }
    }
    CSS.highlights.set('hit', new Highlight(...ranges));
  }

  let announce;
  function apply() {
    const ts = terms();
    let shown = 0;
    const counts = new Map();
    for (const c of cards) {
      const okText = ts.every(t => pattern(t).test(text.get(c)));
      const okUnsure = !onlyUnsure.checked || c.dataset.unsure === '1';
      const okModule = !moduleFilter || c.dataset.module === moduleFilter;
      c.hidden = !(okText && okUnsure && okModule);
      if (okText && okUnsure) counts.set(c.dataset.module, (counts.get(c.dataset.module) || 0) + 1);
      if (!c.hidden) shown++;
    }
    const filtering = ts.length || onlyUnsure.checked;
    for (const m of modules) {
      const own = m.querySelector('article.entry');
      m.hidden = own ? !m.querySelector('article.entry:not([hidden])')
                     : Boolean(filtering || (moduleFilter && moduleFilter !== m.dataset.module));
    }
    for (const g of groups) g.hidden = !g.querySelector('section.module:not([hidden])');
    for (const a of navLinks) {
      const total = a.dataset.total, n = counts.get(a.dataset.module) || 0;
      a.querySelector('.count').textContent = total ? (filtering ? `${n} / ${total}` : total) : '';
      a.parentElement.style.opacity = filtering && !n ? 0.45 : '';
    }
    for (const b of onlyButtons) b.setAttribute('aria-pressed', String(b.dataset.module === moduleFilter));
    const parts = [];
    if (moduleFilter) parts.push(`module: ${document.querySelector(`a[data-module="${moduleFilter}"] .name`).textContent}`);
    if (onlyUnsure.checked) parts.push("only entries I couldn't confirm");
    if (ts.length) parts.push(`matching "${q.value.trim()}"`);
    bar.hidden = !parts.length;
    barText.textContent = `${shown} ${shown === 1 ? 'entry' : 'entries'}, ${parts.join(', ')}`;
    empty.hidden = shown !== 0;
    document.getElementById('intro').hidden = Boolean(parts.length);
    highlight(ts);
    clearTimeout(announce);
    announce = setTimeout(() => { status.textContent = parts.length ? barText.textContent : ''; }, 450);
  }

  q.addEventListener('input', apply);
  onlyUnsure.addEventListener('change', apply);
  document.getElementById('clear').addEventListener('click', () => {
    q.value = ''; onlyUnsure.checked = false; moduleFilter = null; apply(); q.focus();
  });
  for (const b of onlyButtons) b.addEventListener('click', () => {
    moduleFilter = moduleFilter === b.dataset.module ? null : b.dataset.module;
    apply();
    if (moduleFilter) document.getElementById(`m-${moduleFilter}`).scrollIntoView({ block: 'start' });
  });
  document.getElementById('showall').addEventListener('click', () => { moduleFilter = null; apply(); });

  document.addEventListener('keydown', e => {
    const typing = e.target.matches('input[type="search"], input[type="text"], textarea, [contenteditable]');
    if (e.key === '/' && !typing && !e.metaKey && !e.ctrlKey && !e.altKey) { e.preventDefault(); q.focus(); q.select(); }
    else if (e.key === 'Escape' && e.target === q) { if (q.value) { q.value = ''; apply(); } else q.blur(); }
  });

  // A deep link to an entry the filters hide clears them.
  function reveal() {
    const id = decodeURIComponent(location.hash.slice(1));
    const el = id && document.getElementById(id);
    if (el && el.closest('[hidden]')) { q.value = ''; onlyUnsure.checked = false; moduleFilter = null; apply(); el.scrollIntoView(); }
  }
  addEventListener('hashchange', reveal);

  // Copy link.
  const timers = new WeakMap();
  let last = '';
  function report(button, ok) {
    const tip = button.nextElementSibling;
    clearTimeout(timers.get(button));
    button.removeAttribute('data-copied'); button.removeAttribute('data-failed');
    let message = ok ? 'Link copied' : 'Copy failed';
    if (message === last) message += ' ';
    last = message;
    tip.textContent = '';
    button.setAttribute(ok ? 'data-copied' : 'data-failed', '');
    requestAnimationFrame(() => (tip.textContent = message));
    timers.set(button, setTimeout(() => {
      button.removeAttribute('data-copied'); button.removeAttribute('data-failed'); tip.textContent = '';
    }, 2000));
  }
  function legacyCopy(value) {
    const prev = document.activeElement;
    const field = Object.assign(document.createElement('textarea'), { value });
    field.setAttribute('readonly', '');
    field.style.cssText = 'position:fixed;inset-block-start:0;opacity:0';
    document.body.append(field);
    field.select();
    try { return document.execCommand('copy'); } finally { field.remove(); prev?.focus({ preventScroll: true }); }
  }
  document.addEventListener('click', async e => {
    const button = e.target.closest('button[data-link]');
    if (!button) return;
    const url = location.href.split('#')[0] + '#' + encodeURIComponent(button.dataset.link);
    let ok = false;
    try { await navigator.clipboard.writeText(url); ok = true; } catch { ok = legacyCopy(url); }
    report(button, ok);
    history.replaceState(null, '', '#' + encodeURIComponent(button.dataset.link));
  });

  // Phone width: the module list folds into a button.
  const nav = document.querySelector('nav.modules');
  const navToggle = document.querySelector('.navtoggle');
  navToggle.addEventListener('click', () => {
    const open = nav.classList.toggle('open');
    navToggle.setAttribute('aria-expanded', String(open));
  });
  nav.addEventListener('click', e => {
    if (e.target.closest('a') && matchMedia('(max-width: 860px)').matches) {
      nav.classList.remove('open'); navToggle.setAttribute('aria-expanded', 'false');
    }
  });

  // Which module is on screen, for the nav.
  const seen = new Map();
  const io = new IntersectionObserver(items => {
    for (const it of items) seen.set(it.target.id, it.isIntersecting);
    const current = modules.find(m => !m.hidden && seen.get(m.id));
    for (const a of navLinks) a.setAttribute('aria-current', String(current && a.dataset.module === current.dataset.module));
  }, { rootMargin: '-20% 0px -70% 0px' });
  modules.forEach(m => io.observe(m));

  apply();
  reveal();
})();
"""

def _symbol(name, body, stroke="2"):
    return (f'<symbol id="i-{name}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="{stroke}" '
            f'stroke-linecap="round" stroke-linejoin="round">{body}</symbol>')


SPRITE = ('<svg width="0" height="0" style="position:absolute" aria-hidden="true">'
          + _symbol("search", '<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>')
          + _symbol("link", '<path d="M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1"/>'
                            '<path d="M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1"/>')
          + _symbol("ok", '<path d="m5 12 5 5 9-10"/>', "2.4")
          + _symbol("try", '<path d="M9 18h6M10 22h4M12 2a7 7 0 0 0-4 12.7V16h8v-1.3A7 7 0 0 0 12 2z"/>')
          + _symbol("warn", '<path d="M12 3 2 20h20L12 3z"/><path d="M12 10v4M12 17h.01"/>')
          + _symbol("filter", '<path d="M3 5h18l-7 8v6l-4-2v-4L3 5z"/>')
          + '<defs><marker id="ar" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="7" markerHeight="7" '
            'orient="auto-start-reverse"><path class="arh" d="M0 0 L8 4 L0 8 z"/></marker></defs>'
          + "</svg>")


def icon(name, size=16, cls=""):
    c = f' class="{cls}"' if cls else ""
    return f'<svg{c} aria-hidden="true" width="{size}" height="{size}"><use href="#i-{name}"/></svg>'


ICON_SEARCH = icon("search", 18, "icon")
ICON_LINK = icon("link", 17, "link")
ICON_OK = icon("ok", 17, "ok")
ICON_TRY = icon("try")
ICON_WARN = icon("warn")
ICON_FILTER = icon("filter", 15)
LOGO = ('<svg aria-hidden="true" width="28" height="28" viewBox="0 0 28 28"><rect width="28" height="28" rx="8" '
        'fill="var(--accent)"/><path d="M5 14c2.5-7 4.5-7 6 0s3.5 7 6 0 3.5-7 6 0" fill="none" '
        'stroke="var(--on-accent)" stroke-width="2.2" stroke-linecap="round"/></svg>')


def entry_html(group, module, e, figs, links, names):
    unsure = bool(e["unconfirmed"])
    keys = "".join(f"<code>{html.escape(k['key'])}{' = ' + html.escape(k['value']) if k['value'] else ''}</code>"
                   for k in e["keys"])
    search = " ".join([e["name"], *e["also"], *(k["key"] for k in e["keys"]),
                       *(k["value"] or "" for k in e["keys"]), module["title"]])
    where = group["title"] if module["title"] == group["title"] else f"{group['title']} › {module['title']}"
    parts = [f'<article class="entry" id="{html.escape(e["id"])}" data-module="{module["id"]}" '
             f'data-unsure="{1 if unsure else 0}" data-s="{html.escape(search)}" aria-labelledby="h-{html.escape(e["id"])}">',
             '<div class="entry-head"><div style="flex:1">',
             f'<h4 id="h-{html.escape(e["id"])}">{inline(e["name"])}'
             f'{"<span class=badge>" + ICON_WARN + "not confirmed</span>" if unsure else ""}</h4>',
             f'<div class="where">{html.escape(where)}</div></div>',
             f'<span class="copy"><button type="button" data-link="{html.escape(e["id"])}" '
             f'aria-label="Copy a link to {html.escape(e["name"])}">{ICON_LINK}{ICON_OK}</button>'
             '<span class="tip" role="status"></span></span></div>']
    if keys:
        parts.append(f'<div class="keys" aria-label="Catalogue keys">{keys}</div>')
    if e["also"]:
        parts.append(f'<p class="also"><b>Also called</b> {html.escape(", ".join(e["also"]))}</p>')
    parts.append(f'<div class="body">{blocks_html(e["body"])}</div>')
    if e["id"] in figs:
        parts.append(figs[e["id"]])
    for tip in e["tips"]:
        parts.append(f'<p class="try">{ICON_TRY}<span><strong>Try</strong> {inline(tip)}</span></p>')
    for u in e["unconfirmed"]:
        parts.append(f'<p class="unsure">{ICON_WARN}<span><strong>Not confirmed</strong> {inline(u)}</span></p>')
    if links.get(e["id"]):
        anchors = " ".join(f'<a href="#{html.escape(i)}">{html.escape(names[i])}</a>' for i in links[e["id"]])
        parts.append(f'<p class="seealso">See also {anchors}</p>')
    parts.append("</article>")
    return "\n".join(parts)


def module_label(group, module):
    return module["title"] if module["title"] != group["title"] or len(group["modules"]) == 1 else module["title"]


def render(doc):
    figs = diagrams()
    links = see_also(doc)
    names = {}
    for g, m, e in entries(doc):
        names[e["id"]] = e["name"] if m["title"] == g["title"] else f"{e['name']} ({m['title']})"
    # The see-also labels: a bare name when it's unique.
    counts = {}
    for _, _, e in entries(doc):
        counts[e["name"]] = counts.get(e["name"], 0) + 1
    for g, m, e in entries(doc):
        if counts[e["name"]] == 1:
            names[e["id"]] = e["name"]
        else:
            names[e["id"]] = f"{e['name']} · {m['title']}"

    total = sum(1 for _ in entries(doc))
    unsure = sum(1 for _, _, e in entries(doc) if e["unconfirmed"])

    nav = []
    for g in doc["groups"]:
        nav.append(f"<h2>{html.escape(g['title'])}</h2><ul>")
        for m in g["modules"]:
            n = len(m["entries"])
            only = (f'<button type="button" class="only" data-module="{m["id"]}" aria-pressed="false" '
                    f'aria-label="Show only {html.escape(m["title"])}" title="Show only this module">{ICON_FILTER}'
                    "</button>") if n else '<span class="only-gap"></span>'
            nav.append(f'<li><a href="#m-{m["id"]}" data-module="{m["id"]}" data-total="{n or ""}">'
                       f'<span class="name">{html.escape(m["title"])}</span><span class="count">{n or ""}</span></a>'
                       f"{only}</li>")
        nav.append("</ul>")

    body = []
    for g in doc["groups"]:
        body.append(f'<section class="group" id="g-{g["id"]}" aria-labelledby="gh-{g["id"]}">'
                    f'<h2 id="gh-{g["id"]}">{html.escape(g["title"])}</h2>')
        if g["intro"]:
            body.append(f'<div class="intro">{blocks_html(g["intro"])}</div>')
        for m in g["modules"]:
            body.append(f'<section class="module" id="m-{m["id"]}" data-module="{m["id"]}" tabindex="-1" '
                        f'aria-labelledby="mh-{m["id"]}">')
            if m["title"] != g["title"]:
                body.append(f'<h3 id="mh-{m["id"]}">{html.escape(m["title"])}</h3>')
            else:
                body.append(f'<h3 id="mh-{m["id"]}" class="vh">{html.escape(m["title"])}</h3>')
            if m["intro"]:
                body.append(f'<div class="intro">{blocks_html(m["intro"])}</div>')
            body.append('<div class="entries">')
            body.extend(entry_html(g, m, e, figs, links, names) for e in m["entries"])
            body.append("</div></section>")
        body.append("</section>")

    read = doc["prose"].get("How to read a value", [])
    unsure_list = "".join(
        f'<li><a href="#{html.escape(e["id"])}">{html.escape(names[e["id"]])}</a>: {inline(e["unconfirmed"][0])}</li>'
        for _, _, e in entries(doc) if e["unconfirmed"])

    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>{html.escape(doc["title"])} · deluge-engine</title>
<!-- Generated by tools/build_thesaurus.py from docs/editor-thesaurus.md. Don't edit by hand. -->
<style>{CSS}</style>
</head>
<body>
{SPRITE}
<a class="skip" href="#content">Skip to the entries</a>
<header class="top">
  <div class="top-in">
    <div class="brand">{LOGO}<span>Editor thesaurus</span></div>
    <div class="search" role="search">
      <label class="vh" for="q">Search the thesaurus</label>
      {ICON_SEARCH}
      <input id="q" type="search" autocomplete="off" spellcheck="false" placeholder="Search: cutoff, glide, Q, a key…" aria-describedby="searchhint">
      <kbd aria-hidden="true">/</kbd>
      <span id="searchhint" class="vh">Press slash to search from anywhere, Escape to clear.</span>
    </div>
    <label class="toggle"><input type="checkbox" id="unsure"> <span class="long">Only entries I couldn't confirm</span><span class="short">Not confirmed only</span> ({unsure})</label>
    <p id="status" class="vh" role="status" aria-live="polite"></p>
  </div>
</header>
<div class="layout">
  <nav class="modules" aria-label="Modules">
    <button type="button" class="navtoggle" aria-expanded="false" aria-controls="navlist">Modules <span aria-hidden="true">▾</span></button>
    <div class="navlist" id="navlist">
      {"".join(nav)}
      <p class="all"><button type="button" class="btn" id="showall">Show all modules</button></p>
    </div>
  </nav>
  <main id="content" tabindex="-1">
    <div id="intro">
      <div class="hero">
        <h1>{html.escape(doc["title"])}</h1>
        {blocks_html(doc["intro"])}
        <p>{total} entries, in the order of the Editor's module list. {unsure} hold something I couldn't confirm in the firmware's code; they carry a <span class="badge">{ICON_WARN}not confirmed</span> marker.</p>
      </div>
      <section class="prose" aria-labelledby="read-h"><h2 id="read-h">How to read a value</h2>{blocks_html(read)}</section>
    </div>
    <div id="filterbar" class="filterbar" hidden><span id="filtertext"></span><button type="button" class="btn" id="clear">Clear filters</button></div>
    <p id="empty" class="empty" hidden>Nothing matches. Try a shorter word, or clear the filters.</p>
    {"".join(body)}
    <section class="prose" aria-labelledby="unsure-h"><h2 id="unsure-h">What I couldn't confirm</h2><ul>{unsure_list}</ul></section>
    <footer>Generated from <code>docs/editor-thesaurus.md</code> by <code>tools/build_thesaurus.py</code>. The firmware is the source for every claim; where it disagrees with this page, the firmware wins.</footer>
  </main>
</div>
<script>{JS}</script>
</body>
</html>
"""


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--check", action="store_true", help="exit 1 if docs/thesaurus/index.html isn't current")
    ap.add_argument("--json", action="store_true", help="print the parsed entries as JSON")
    args = ap.parse_args()
    doc = parse()
    if args.json:
        json.dump(doc, sys.stdout, indent=1, ensure_ascii=False)
        print()
        return 0
    page = render(doc)
    if args.check:
        if not OUT.exists() or OUT.read_text() != page:
            print(f"{OUT.relative_to(ROOT)} is stale: run python3 tools/build_thesaurus.py", file=sys.stderr)
            return 1
        print(f"{OUT.relative_to(ROOT)} is current ({sum(1 for _ in entries(doc))} entries)")
        return 0
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(page)
    print(f"wrote {OUT.relative_to(ROOT)} ({sum(1 for _ in entries(doc))} entries, {len(page) // 1024} KB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
