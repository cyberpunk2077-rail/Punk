"""Draws the Rail Mate hero scene as separate SVG layers in website/art/scene/.

Every layer is 1030 units high. The train itself is a real photo, made by cut_train.py. All layers except sky repeat sideways without
a visible join, so the page can slide them to make the train look like it is moving.

Usage:  python website/art/make_scene.py
"""
import random
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "art" / "scene"
H = 1030
# Background blur, like a camera focused on the train.
SOFT = '<filter id="b" x="0" y="0" width="100%" height="100%"><feGaussianBlur stdDeviation="{} {}"/></filter>'


def save(name, width, body, defs=""):
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / f"{name}.svg").write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {H}" width="{width}" height="{H}">'
        f"<defs>{defs}</defs>{body}</svg>", encoding="utf-8")


def grad(id_, *stops, x2=0, y2=1):
    s = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in stops)
    return f'<linearGradient id="{id_}" x1="0" y1="0" x2="{x2}" y2="{y2}">{s}</linearGradient>'


def wrapped(width, x, reach, draw):
    """Draws at x, and again on the other side when it crosses the tile's edge."""
    out = draw(x)
    if x - reach < 0:
        out += draw(x + width)
    if x + reach > width:
        out += draw(x - width)
    return out


def sky():
    save("sky", 1200, '<rect width="1200" height="1030" fill="url(#s)"/>',
         grad("s", (0, "#4ba3ee"), (.35, "#8cc7f7"), (.6, "#d5ecfd"), (.75, "#eef7fe")))


def clouds():
    rnd, w, body = random.Random(4), 2400, ""
    for x, y, size in [(180, 300, 1.1), (640, 420, .8), (1010, 250, 1.25), (1480, 400, 1), (1900, 290, 1.2), (2230, 440, .7)]:
        puffs = [(rnd.uniform(-150, 150), rnd.uniform(-14, 14), rnd.uniform(26, 44)) for _ in range(15)]
        puffs += [(rnd.uniform(-80, 80), rnd.uniform(-52, -18), rnd.uniform(34, 56)) for _ in range(8)]

        def draw(cx):
            shade = "".join(f'<circle cx="{cx+a*size:.0f}" cy="{y+(b+15)*size:.0f}" r="{r*size:.0f}"/>' for a, b, r in puffs)
            light = "".join(f'<circle cx="{cx+a*size:.0f}" cy="{y+(b-3)*size:.0f}" r="{r*size:.0f}"/>' for a, b, r in puffs)
            return f'<g filter="url(#b)"><g fill="#c3dcf1">{shade}</g><g fill="#fff">{light}</g></g>'
        body += wrapped(w, x, 230 * size, draw)
    save("clouds", w, f'<g opacity=".93">{body}</g>', '<filter id="b" x="-20%" y="-30%" width="140%" height="160%"><feGaussianBlur stdDeviation="8"/></filter>')


def hills():
    w = 2400
    far = f"M0 600C200 540 380 520 600 565S1000 620 1240 555 1700 520 1900 570 2250 640 {w} 600V800H0Z"
    near = f"M0 640C260 600 420 590 700 628S1250 660 1500 612 2050 590 {w} 640V800H0Z"
    save("hills", w, f'<g filter="url(#b)"><path d="{far}" fill="url(#f)"/><path d="{near}" fill="url(#n)"/></g>',
         SOFT.format(5, 5) + grad("f", (0, "#a9cbe0"), (1, "#c9e0ea")) + grad("n", (0, "#8fbf9b"), (1, "#a9cf9f")))


def trees():
    rnd, w, body = random.Random(11), 2000, ""
    body += f'<rect y="700" width="{w}" height="110" fill="#5d9440"/>'
    spots = sorted((rnd.uniform(0, w), rnd.choice([1.2, 1.5, 1.8, 2.1, 2.4]) * rnd.uniform(.9, 1.05)) for _ in range(26))
    for x, size in spots:
        dark, mid, light = rnd.choice([("#2c6a30", "#3f8a3a", "#6db04b"), ("#33702c", "#4f9438", "#86bd4f"), ("#25602f", "#38803b", "#5fa34a")])
        base = 742
        leaves = [(rnd.uniform(-40, 40), rnd.uniform(-88, -26), rnd.uniform(17, 31)) for _ in range(16)]
        tips = [(rnd.uniform(-34, 26), rnd.uniform(-106, -48), rnd.uniform(7, 14)) for _ in range(18)]

        def draw(cx):
            g = f'<rect x="{cx-4*size:.0f}" y="{base-34*size:.0f}" width="{8*size:.0f}" height="{40*size:.0f}" fill="#5b4632"/>'
            for col, dx, dy in ((dark, 5, 8), (mid, -2, -2)):
                g += f'<g fill="{col}">' + "".join(f'<circle cx="{cx+(a+dx)*size:.0f}" cy="{base+(b+dy)*size:.0f}" r="{r*size:.0f}"/>' for a, b, r in leaves) + "</g>"
            g += f'<g fill="{light}" opacity=".75">' + "".join(f'<circle cx="{cx+a*size:.0f}" cy="{base+b*size:.0f}" r="{r*size:.0f}"/>' for a, b, r in tips) + "</g>"
            return g
        body += wrapped(w, x, 80 * size, draw)
    for _ in range(46):  # low bushes hide the trunks
        x, r, c = rnd.uniform(0, w), rnd.uniform(16, 32), rnd.choice(["#3b7d35", "#4d8f3a", "#6aa544"])
        body += wrapped(w, x, r, lambda cx: f'<ellipse cx="{cx:.0f}" cy="750" rx="{r*1.4:.0f}" ry="{r:.0f}" fill="{c}"/>')
    save("trees", w, f'<g filter="url(#b)">{body}</g>', SOFT.format(4, 1.6))


def poles():
    """One mast per 800 units, with the wires hanging between masts."""
    w, x, m = 800, 400, "#7d8890"
    lattice = "".join(f'<path d="M{x-8} {y}L{x+8} {y+20}M{x+8} {y}L{x-8} {y+20}"/>' for y in range(452, 780, 20))
    wires = (f'<path d="M0 470Q200 496 400 470T800 470" stroke-width="2"/><path d="M0 524H800" stroke-width="2.4"/>'
             + "".join(f'<path d="M{a} {470+26*(1-((a%400-200)/200)**2)*.5:.0f}V524" stroke-width="1.2"/>' for a in range(50, 800, 100) if a != 400))
    # The wires must meet at the tile's edges, so the sag is drawn as two equal halves.
    wires = wires.replace("M0 470Q200 496 400 470T800 470", "M0 470Q200 496 400 470Q600 496 800 470")
    save("poles", w, f'<g fill="none" stroke="#59646c">{wires}</g>'
         f'<g fill="none" stroke="{m}" stroke-width="2.4">{lattice}<path d="M{x-8} 446V800M{x+8} 446V800" stroke-width="4"/></g>'
         f'<g fill="none" stroke="#66727a" stroke-width="4"><path d="M{x} 470H{x+92}M{x} 512L{x+92} 470M{x+20} 524H{x+104}"/></g>'
         f'<g fill="#a14a2c"><rect x="{x+20}" y="463" width="16" height="14" rx="3"/><rect x="{x+20}" y="517" width="16" height="14" rx="3"/></g>')


def ground():
    rnd, w = random.Random(23), 1200
    body = f'<rect y="764" width="{w}" height="266" fill="url(#g)"/>'
    greys = ["#8d8a86", "#a7a39d", "#6f6d6b", "#bcb7af", "#7f7a74", "#99948c"]

    def stones(y0, y1, count, small, big):
        s = ""
        for _ in range(count):
            y = rnd.uniform(y0, y1)
            r = small + (big - small) * (y - y0) / (y1 - y0) * rnd.uniform(.6, 1.2)
            x, c, sq = rnd.uniform(0, w), rnd.choice(greys), rnd.uniform(.5, .75)
            s += wrapped(w, x, r, lambda cx: f'<ellipse cx="{cx:.0f}" cy="{y:.0f}" rx="{r:.1f}" ry="{r*sq:.1f}" fill="{c}"/>')
        return s

    def track(y, scale):
        s = ""
        for x in range(0, w, 60):  # sleepers
            s += f'<path d="M{x+12} {y-9*scale:.0f}h{26*scale:.0f}l{6*scale:.0f} {30*scale:.0f}h{-38*scale:.0f}z" fill="#c9c4ba"/><path d="M{x+12-6*scale:.0f} {y+21*scale:.0f}h{38*scale:.0f}v{5*scale:.0f}h{-38*scale:.0f}z" fill="#8f8a80"/>'
        for dy in (-5, 13):  # rails
            a, t = y + dy * scale, 5 * scale
            s += f'<rect y="{a:.1f}" width="{w}" height="{t:.1f}" fill="#5b4a40"/><rect y="{a-1.5*scale:.1f}" width="{w}" height="{2.2*scale:.1f}" fill="#e3e7ea"/>'
        return s

    body += stones(772, 880, 900, 2.4, 5)
    body += track(806, .8)
    for _ in range(34):  # grass between the tracks
        x, y, k = rnd.uniform(0, w), rnd.uniform(850, 876), rnd.uniform(.4, 1)
        c = rnd.choice(["#4f8f36", "#6fa83f", "#89b94c"])
        body += wrapped(w, x, 20, lambda cx: f'<path d="M{cx:.0f} {y:.0f}q{-9*k:.0f} {-12*k:.0f} {-13*k:.0f} {-20*k:.0f}q{9*k:.0f} {4*k:.0f} {12*k:.0f} {13*k:.0f}q0 {-16*k:.0f} {4*k:.0f} {-26*k:.0f}q{3*k:.0f} {12*k:.0f} {3*k:.0f} {25*k:.0f}q{5*k:.0f} {-10*k:.0f} {13*k:.0f} {-13*k:.0f}q{-5*k:.0f} {10*k:.0f} {-12*k:.0f} {21*k:.0f}z" fill="{c}"/>')
    body += stones(880, 1026, 800, 4, 9)
    body += track(918, 1.5)
    save("ground", w, body, grad("g", (0, "#8a857e"), (.4, "#aaa59c"), (1, "#c5c0b7")))


for layer in (sky, clouds, hills, trees, poles, ground):
    layer()
print({f.name: f"{f.stat().st_size // 1024} KB" for f in OUT.iterdir()})
