"""GraphiteOS Design 3 logo (eclipse ring wrapped by a folded ribbon), replacing the cyan crystal G.

Master SVGs live in graphite/assets/branding/: graphite-mark-dark.svg (white/silver, for dark
backgrounds), graphite-mark-light.svg (dark/grey, for light backgrounds) and graphite-mark-mono.svg
(currentColor). graphiteos.svg is the dark mark (installed as the hicolor app/launcher icon).

Pure Pillow/numpy rasterizer for these SVGs (paths with M/L/C/Z, fill-rule evenodd), so the branding
generators need no SVG library. Shared by tools/make-branding.py, make-plymouth.py,
make-crystal-wallpaper.py and make-fetch-logo.py."""
import re
import os
import numpy as np
from PIL import Image

def parse_path(d):
    toks = re.findall(r'[MLCZmlcz]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?', d)
    subs, cur, pos, cmd, i = [], [], (0.0, 0.0), None, 0
    def bez(p0, p1, p2, p3, n=24):
        return [tuple((1-t)**3*p0[k] + 3*(1-t)**2*t*p1[k] + 3*(1-t)*t*t*p2[k] + t**3*p3[k] for k in (0, 1))
                for t in (j / n for j in range(1, n + 1))]
    while i < len(toks):
        t = toks[i]
        if t.isalpha():
            cmd = t; i += 1
            if cmd in 'Zz':
                if cur: subs.append(cur)
                cur = []; pos = start
                continue
        n = {'M': 2, 'L': 2, 'C': 6}[cmd.upper()] if cmd else 0
        v = [float(x) for x in toks[i:i + n]]; i += n
        rel = cmd.islower()
        if cmd.upper() == 'M':
            if cur: subs.append(cur)
            pos = (v[0] + (pos[0] if rel else 0), v[1] + (pos[1] if rel else 0)); start = pos
            cur = [pos]; cmd = 'l' if rel else 'L'
        elif cmd.upper() == 'L':
            pos = (v[0] + (pos[0] if rel else 0), v[1] + (pos[1] if rel else 0)); cur.append(pos)
        else:
            pts = [(v[k] + (pos[0] if rel else 0), v[k+1] + (pos[1] if rel else 0)) for k in (0, 2, 4)]
            cur.extend(bez(pos, *pts)); pos = pts[2]
    if cur: subs.append(cur)
    return subs

def fill_evenodd(subs, W, H, ss=1):
    """Coverage mask via even-odd scanline at subsampled rows, supersampled horizontally."""
    edges = []
    for sp in subs:
        pts = sp + [sp[0]]
        for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
            if y0 != y1: edges.append((x0, y0, x1, y1))
    E = np.array(edges)
    xa, ya, xb, yb = E.T
    ymin, ymax = np.minimum(ya, yb), np.maximum(ya, yb)
    SY = 4
    acc = np.zeros((H, W), dtype=np.float32)
    for row in range(H):
        cov = np.zeros(W * ss, dtype=np.float32)
        for s in range(SY):
            y = row + (s + 0.5) / SY
            m = (ymin <= y) & (y < ymax)
            if not m.any(): continue
            xi = xa[m] + (y - ya[m]) * (xb[m] - xa[m]) / (yb[m] - ya[m])
            xi = np.sort(xi) * ss
            for k in range(0, len(xi) - 1, 2):
                l, r = xi[k], xi[k + 1]
                if r <= 0 or l >= W * ss: continue
                l = max(l, 0); r = min(r, W * ss)
                il, ir = int(np.floor(l)), int(np.ceil(r))
                seg = np.zeros(W * ss)
                # fractional coverage
                a, b = int(np.floor(l)), int(np.floor(r))
                if a == b:
                    seg[a] += r - l
                else:
                    seg[a] += a + 1 - l
                    if b < W * ss: seg[b] += r - b
                    seg[a + 1:b] += 1
                cov += seg
        acc[row] = cov.reshape(W, ss).sum(axis=1) / (ss * SY)
    return np.clip(acc, 0, 1)

def load(svg_path):
    s = open(svg_path).read()
    vb = [float(x) for x in re.search(r'viewBox="([^"]+)"', s).group(1).split()]
    root_fill = re.search(r'<svg[^>]*\sfill="([^"]+)"', s)
    paths = []
    for m in re.finditer(r'<path([^>]*)/>', s):
        attrs = m.group(1)
        f = re.search(r'fill="([^"]+)"', attrs)
        f = f.group(1) if f else (root_fill.group(1) if root_fill else '#000')
        d = re.search(r' d="([^"]+)"', attrs).group(1)
        paths.append((f, parse_path(d)))
    return vb, paths

def hexrgb(h):
    h = h.lstrip('#'); return tuple(int(h[i:i+2], 16) for i in (0, 2, 4))

def render(svg_path, size, mono_color=None, ss=3, cache={}):
    """RGBA PIL image size x size. mono_color: rgb tuple used for currentColor."""
    key = (svg_path, size, mono_color, ss)
    if key in cache: return cache[key].copy()
    vb, paths = load(svg_path)
    vx, vy, vw, vh = vb
    S = size * ss
    out = np.zeros((S, S, 4), dtype=np.float32)
    for f, subs in paths:
        # map coords to pixels
        mapped = [[((x - vx) / vw * S, (y - vy) / vh * S) for x, y in sp] for sp in subs]
        a = fill_evenodd(mapped, S, S)
        col = mono_color if (f == 'currentColor' and mono_color) else ((255, 255, 255) if f == 'currentColor' else hexrgb(f))
        # composite over
        src_a = a
        dst_a = out[..., 3]
        new_a = src_a + dst_a * (1 - src_a)
        for c in range(3):
            out[..., c] = np.where(new_a > 0, (col[c] * src_a + out[..., c] * dst_a * (1 - src_a)) / np.maximum(new_a, 1e-6), 0)
        out[..., 3] = new_a
    im = Image.fromarray(np.dstack([out[..., :3], out[..., 3] * 255]).round().clip(0, 255).astype(np.uint8), 'RGBA')
    im = im.resize((size, size), Image.LANCZOS)
    cache[key] = im
    return im.copy()


BRAND = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "graphite", "assets", "branding")

def mark(size, variant="dark", mono_color=None, alpha=255, tint=None):
    """RGBA Design 3 mark, size x size px, transparent background.
    variant: dark | light | mono. tint=(rgb, t) mixes every colour towards rgb. alpha scales opacity."""
    im = render(os.path.join(BRAND, f"graphite-mark-{variant}.svg"), size, mono_color=mono_color,
                ss=4 if size <= 128 else 2)
    if tint or alpha != 255:
        px = im.load()
        for y in range(size):
            for x in range(size):
                r, g, b, a = px[x, y]
                if tint:
                    r, g, b = (int(c + (tint[0][i] - c) * tint[1]) for i, c in enumerate((r, g, b)))
                px[x, y] = (r, g, b, a * alpha // 255)
    return im
