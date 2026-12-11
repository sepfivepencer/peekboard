#!/usr/bin/env python3
"""Generates the Peekboard icon draft SVGs (1024x1024, macOS icon grid)."""
import math, os

OUT = os.path.dirname(os.path.abspath(__file__))
CX = CY = 512
HALF = 412  # 824 px body inside a 1024 canvas, 100 px margins (macOS template)


def squircle(x0=CX - HALF, y0=CY - HALF, size=2 * HALF, R=185.4, smooth=0.6):
    """Continuous-corner rounded square (corner smoothing as in Apple's icon shape)."""
    p = (1 + smooth) * R
    arc = 90 * (1 - smooth)
    L = math.sin(math.radians(arc / 2)) * R * math.sqrt(2)
    alpha = (90 - arc) / 2
    p34 = R * math.tan(math.radians(alpha / 2))
    beta = 45 * smooth
    c = p34 * math.cos(math.radians(beta))
    d = c * math.tan(math.radians(beta))
    b = (p - L - c - d) / 3
    a = 2 * b
    w = h = size
    f = lambda v: f"{v:.3f}"
    cmds = [
        f"M {f(x0 + w - p)} {f(y0)}",
        f"c {f(a)} 0 {f(a+b)} 0 {f(a+b+c)} {f(d)}",
        f"a {f(R)} {f(R)} 0 0 1 {f(L)} {f(L)}",
        f"c {f(d)} {f(c)} {f(d)} {f(b+c)} {f(d)} {f(a+b+c)}",
        f"L {f(x0 + w)} {f(y0 + h - p)}",
        f"c 0 {f(a)} 0 {f(a+b)} {f(-d)} {f(a+b+c)}",
        f"a {f(R)} {f(R)} 0 0 1 {f(-L)} {f(L)}",
        f"c {f(-c)} {f(d)} {f(-(b+c))} {f(d)} {f(-(a+b+c))} {f(d)}",
        f"L {f(x0 + p)} {f(y0 + h)}",
        f"c {f(-a)} 0 {f(-(a+b))} 0 {f(-(a+b+c))} {f(-d)}",
        f"a {f(R)} {f(R)} 0 0 1 {f(-L)} {f(-L)}",
        f"c {f(-d)} {f(-c)} {f(-d)} {f(-(b+c))} {f(-d)} {f(-(a+b+c))}",
        f"L {f(x0)} {f(y0 + p)}",
        f"c 0 {f(-a)} 0 {f(-(a+b))} {f(d)} {f(-(a+b+c))}",
        f"a {f(R)} {f(R)} 0 0 1 {f(L)} {f(-L)}",
        f"c {f(c)} {f(-d)} {f(b+c)} {f(-d)} {f(a+b+c)} {f(-d)}",
        "Z",
    ]
    return " ".join(cmds)


SQ = squircle()


def frame(defs, body, bg_stops, rim=0.55):
    """Wraps body content in the squircle with shadow, background and lighting."""
    stops = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in bg_stops)
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
  <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">{stops}</linearGradient>
  <linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#fff" stop-opacity=".12"/>
    <stop offset=".45" stop-color="#fff" stop-opacity="0"/>
    <stop offset="1" stop-color="#000" stop-opacity=".10"/>
  </linearGradient>
  <linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#fff" stop-opacity="{rim}"/>
    <stop offset=".25" stop-color="#fff" stop-opacity=".08"/>
    <stop offset="1" stop-color="#fff" stop-opacity=".04"/>
  </linearGradient>
  <clipPath id="body"><path d="{SQ}"/></clipPath>
  <filter id="iconShadow" x="-20%" y="-20%" width="140%" height="140%">
    <feGaussianBlur stdDeviation="12"/>
  </filter>
  <filter id="soft" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="22"/></filter>
  <filter id="softS" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="8"/></filter>
  {defs}
</defs>
<path d="{SQ}" transform="translate(0 12)" fill="#000" opacity=".30" filter="url(#iconShadow)"/>
<g clip-path="url(#body)">
  <rect width="1024" height="1024" fill="url(#bg)"/>
  {body}
  <rect width="1024" height="1024" fill="url(#sheen)"/>
  <path d="{SQ}" fill="none" stroke="url(#rim)" stroke-width="6"/>
</g>
</svg>
'''


def card(x, y, w, h, r, fill, extra=""):
    return f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" rx="{r:.1f}" fill="{fill}" {extra}/>'


def mini_page(x, y, w, h, r, hero, uid):
    """A tiny, abstract web page: coloured hero band and two grey lines."""
    hb = h * 0.42
    return f'''
  <clipPath id="pc{uid}"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}"/></clipPath>
  <g clip-path="url(#pc{uid})">
    <rect x="{x}" y="{y}" width="{w}" height="{h}" fill="#fff"/>
    <rect x="{x}" y="{y}" width="{w}" height="{hb}" fill="url(#{hero})"/>
    <rect x="{x + w*0.1}" y="{y + hb + h*0.13}" width="{w*0.62}" height="{h*0.085}" rx="{h*0.0425}" fill="#D5D9E2"/>
    <rect x="{x + w*0.1}" y="{y + hb + h*0.29}" width="{w*0.42}" height="{h*0.085}" rx="{h*0.0425}" fill="#E6E9EF"/>
  </g>'''


# ---------- A: Zoom Grid ----------
def concept_a():
    gx0, gw, gap = 206, 612, 30
    tw = (gw - 2 * gap) / 3
    th = tw * 0.74
    gh = 3 * th + 2 * gap
    gy0 = CY - gh / 2
    tiles = []
    for r in range(3):
        for c in range(3):
            if r == 1 and c == 1:
                continue
            x, y = gx0 + c * (tw + gap), gy0 + r * (th + gap)
            tiles.append(card(x, y, tw, th, 24, "#fff", 'fill-opacity=".20"'))
            tiles.append(card(x, y, tw, th * 0.3, 24, "#fff", 'fill-opacity=".14"'))
    s = 1.9
    w, h = tw * s, th * s
    x, y = CX - w / 2, CY - h / 2
    defs = '''<linearGradient id="heroA" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#7FB2FF"/><stop offset="1" stop-color="#4A6CF7"/></linearGradient>'''
    body = f'''
  <ellipse cx="{CX}" cy="{CY-180}" rx="420" ry="260" fill="#fff" opacity=".10" filter="url(#soft)"/>
  {''.join(tiles)}
  <rect x="{x}" y="{y+26}" width="{w}" height="{h}" rx="40" fill="#0B1460" opacity=".55" filter="url(#soft)"/>
  <rect x="{x}" y="{y+8}" width="{w}" height="{h}" rx="40" fill="#0B1460" opacity=".25" filter="url(#softS)"/>
  {mini_page(x, y, w, h, 40, "heroA", "a")}
  <rect x="{x}" y="{y}" width="{w}" height="{h}" rx="40" fill="none" stroke="#fff" stroke-opacity=".9" stroke-width="2"/>'''
    return frame(defs, body, [(0, "#5B8CFF"), (0.55, "#3F5BEA"), (1, "#2A2FB8")])


# ---------- B: Loupe over the wall ----------
PALETTE = ["#FF8A80", "#FFD166", "#7BDFF2", "#B79CFF", "#80E0A7", "#FFB4D6",
           "#9BB8FF", "#FFC48C", "#6FD3C1", "#F7A1FF", "#A8E06C", "#8EC5FF",
           "#FFA07A", "#C3B1FF", "#7AD7F0", "#FFDB8A"]


def wall(x0, y0, w, cols, rows, gap, r, ratio=0.74):
    tw = (w - (cols - 1) * gap) / cols
    th = tw * ratio
    out = []
    k = 0
    for rr in range(rows):
        for cc in range(cols):
            x, y = x0 + cc * (tw + gap), y0 + rr * (th + gap)
            col = PALETTE[k % len(PALETTE)]
            k += 1
            out.append(card(x, y, tw, th, r, "#fff"))
            out.append(f'<path d="M{x:.1f},{y+th*0.42:.1f} V{y+r:.1f} a{r},{r} 0 0 1 {r},{-r} H{x+tw-r:.1f} a{r},{r} 0 0 1 {r},{r} V{y+th*0.42:.1f} Z" fill="{col}"/>')
            out.append(card(x + tw*0.12, y + th*0.58, tw*0.6, th*0.1, th*0.05, "#DDE1E8"))
            out.append(card(x + tw*0.12, y + th*0.76, tw*0.38, th*0.1, th*0.05, "#E9ECF1"))
    return "".join(out), th


def concept_b():
    cols = rows = 5
    gap, w = 20, 664
    tw = (w - (cols - 1) * gap) / cols
    th = tw * 0.74
    gh = rows * th + (rows - 1) * gap
    x0, y0 = CX - w / 2, CY - gh / 2
    tiles, _ = wall(x0, y0, w, cols, rows, gap, 12)
    lx, ly, lr = CX, CY, 196
    s = 2.15
    defs = f'''
  <clipPath id="lens"><circle cx="{lx}" cy="{ly}" r="{lr}"/></clipPath>
  <linearGradient id="ring" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#9AA1AE"/><stop offset=".5" stop-color="#5B6270"/><stop offset="1" stop-color="#363B45"/></linearGradient>
  <linearGradient id="ringHi" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#fff" stop-opacity=".9"/><stop offset=".5" stop-color="#fff" stop-opacity="0"/></linearGradient>
  <radialGradient id="glass" cx=".35" cy=".25" r=".9">
    <stop offset="0" stop-color="#fff" stop-opacity=".40"/><stop offset=".35" stop-color="#fff" stop-opacity=".05"/>
    <stop offset="1" stop-color="#7FA8FF" stop-opacity=".10"/></radialGradient>
  <radialGradient id="vign" cx=".5" cy=".5" r=".5">
    <stop offset=".78" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".20"/></radialGradient>'''
    body = f'''
  <g opacity=".9">{tiles}</g>
  <circle cx="{lx}" cy="{ly+28}" r="{lr+26}" fill="#1A2033" opacity=".40" filter="url(#soft)"/>
  <g clip-path="url(#lens)">
    <rect width="1024" height="1024" fill="#F2F4F8"/>
    <g transform="translate({lx} {ly}) scale({s}) translate({-lx} {-ly})">{tiles}</g>
    <circle cx="{lx}" cy="{ly}" r="{lr}" fill="url(#vign)"/>
    <circle cx="{lx}" cy="{ly}" r="{lr}" fill="url(#glass)"/>
    <ellipse cx="{lx-80}" cy="{ly-115}" rx="105" ry="40" transform="rotate(-30 {lx-80} {ly-115})" fill="#fff" opacity=".38"/>
  </g>
  <circle cx="{lx}" cy="{ly}" r="{lr+14}" fill="none" stroke="url(#ring)" stroke-width="28"/>
  <circle cx="{lx}" cy="{ly}" r="{lr+27}" fill="none" stroke="url(#ringHi)" stroke-width="2.5"/>
  <circle cx="{lx}" cy="{ly}" r="{lr+28.5}" fill="none" stroke="#1E222A" stroke-opacity=".35" stroke-width="1.5"/>
  <circle cx="{lx}" cy="{ly}" r="{lr+1}" fill="none" stroke="#000" stroke-opacity=".30" stroke-width="2.5"/>'''
    return frame(defs, body, [(0, "#FFFFFF"), (1, "#DCE1EA")], rim=0.9)


# ---------- C: Pull-out stack ----------
def concept_c():
    w, h, r = 480, 344, 38
    defs = '''<linearGradient id="heroC" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#FFB86B"/><stop offset="1" stop-color="#FF6A5C"/></linearGradient>'''
    back = []
    for dy, sc, hero in [(-138, 0.82, "#C98BFF"), (-74, 0.91, "#7FB2FF")]:
        bw, bh = w * sc, h * sc
        bx, by = CX - bw / 2 + 20, CY + dy - bh / 2
        back.append(f'<rect x="{bx}" y="{by+12}" width="{bw}" height="{bh}" rx="{r*sc}" fill="#5A0E2A" opacity=".22" filter="url(#softS)"/>')
        back.append(f'''<clipPath id="bk{int(sc*100)}"><rect x="{bx}" y="{by}" width="{bw}" height="{bh}" rx="{r*sc}"/></clipPath>
  <g clip-path="url(#bk{int(sc*100)})"><rect x="{bx}" y="{by}" width="{bw}" height="{bh}" fill="#F4F2F6"/>
  <rect x="{bx}" y="{by}" width="{bw}" height="{bh*0.42}" fill="{hero}"/></g>''')
    fx, fy = CX - w / 2 + 34, CY - h / 2 + 64
    rot = f'rotate(-5 {fx + w/2} {fy + h/2})'
    body = f'''
  {''.join(back)}
  <g transform="{rot}">
    <rect x="{fx}" y="{fy+34}" width="{w}" height="{h}" rx="{r}" fill="#5A0E2A" opacity=".5" filter="url(#soft)"/>
    <rect x="{fx}" y="{fy+10}" width="{w}" height="{h}" rx="{r}" fill="#5A0E2A" opacity=".22" filter="url(#softS)"/>
    {mini_page(fx, fy, w, h, r, "heroC", "c")}
    <rect x="{fx}" y="{fy}" width="{w}" height="{h}" rx="{r}" fill="none" stroke="#fff" stroke-width="2"/>
  </g>'''
    return frame(defs, body, [(0, "#FFA06E"), (0.5, "#F45E79"), (1, "#C93A8C")])


for name, fn in [("A-zoom-grid", concept_a), ("B-loupe-wall", concept_b), ("C-pull-out-stack", concept_c)]:
    with open(os.path.join(OUT, f"{name}.svg"), "w") as f:
        f.write(fn())
print("ok")
