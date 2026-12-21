#!/usr/bin/env python3
"""Default Graphite wallpaper: clean obsidian/graphite background with a subtle Design 3
eclipse-ribbon mark in the centre (no cyan). The file names keep "crystal" so existing
theme configs, fallbacks and saved user wallpaper paths keep working.
Writes graphite/assets/backgrounds/graphite-crystal.png (3840x2160) and graphite-crystal-1440.png (2560x1440)."""
import os, random, sys
from PIL import Image, ImageDraw, ImageFilter
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import design3_mark as G
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "graphite", "assets", "backgrounds")
def mix(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))
def render(W, H):
    u = W / 3840; rnd = random.Random(11)
    img = Image.new("RGB", (W, H)); d = ImageDraw.Draw(img)
    top, bot = (17, 18, 21), (8, 8, 10)
    for y in range(H): d.line([(0, y), (W, y)], fill=mix(top, bot, y / H))
    # very faint graphite facets
    lay = Image.new("RGBA", (W, H), (0, 0, 0, 0)); ld = ImageDraw.Draw(lay)
    for _ in range(36):
        cx, cy, r = rnd.uniform(0, W), rnd.uniform(0, H), rnd.uniform(220, 760) * u
        pts = [(cx + rnd.uniform(-r, r), cy + rnd.uniform(-r, r)) for _ in range(3)]
        v = rnd.randint(26, 44)
        ld.polygon(pts, fill=(v, v, v + 3, rnd.randint(18, 48)))
    img.paste(lay, (0, 0), lay)
    # soft central glow, neutral grey
    glow = Image.new("L", (W, H), 0); gd = ImageDraw.Draw(glow)
    cx, cy, rr = W / 2, H / 2 - 40 * u, 900 * u
    gd.ellipse([cx - rr, cy - rr * 0.8, cx + rr, cy + rr * 0.8], fill=46)
    glow = glow.filter(ImageFilter.GaussianBlur(260 * u))
    img = Image.composite(Image.new("RGB", (W, H), (40, 41, 46)), img, glow)
    # the Design 3 mark: muted toward the background so it stays quiet behind windows
    s = int(1180 * u); x, y = (W - s) // 2, (H - s) // 2 - int(40 * u)
    m = G.mark(s, tint=((22, 23, 27), 0.62))
    a = m.split()[3].point(lambda v: int(v * 0.85)); img.paste(m, (x, y), a)
    # fine grain to avoid banding
    noise = Image.effect_noise((W, H), 6).convert("L")
    img = Image.blend(img, Image.merge("RGB", (noise, noise, noise)), 0.025)
    return img
render(3840, 2160).save(os.path.join(OUT, "graphite-crystal.png"), optimize=True)
render(2560, 1440).save(os.path.join(OUT, "graphite-crystal-1440.png"), optimize=True)
