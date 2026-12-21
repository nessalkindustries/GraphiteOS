#!/usr/bin/env python3
"""Fastfetch logo: the GraphiteOS Design 3 mark as truecolor half-block text (works in any
terminal/TTY with truecolor; no image protocol). Each cell is '▀' with fg = upper pixel,
bg = lower pixel. Rendered straight from the master SVG (tools/design3_mark.py).
usage: make-fetch-logo.py [OUT.txt] [cols]      (defaults: graphite/assets/fastfetch/logo.txt, 32)"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import design3_mark as G
from PIL import Image
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "graphite", "assets", "fastfetch", "logo.txt")
cols = int(sys.argv[2]) if len(sys.argv) > 2 else 32
big = G.mark(1024); big = big.crop(big.getbbox())
rows2 = max(2, round(cols * big.height / big.width) // 2 * 2)   # half blocks: square pixels
px = big.resize((cols, rows2), Image.LANCZOS).load()
def cell(i, j):
    r, g, b, a = px[i, j]
    return (r, g, b) if a >= 110 else None
lines = []
for j in range(0, rows2, 2):
    s = ""
    for i in range(cols):
        u, d = cell(i, j), cell(i, j + 1)
        if u and d: s += "\033[38;2;%d;%d;%dm\033[48;2;%d;%d;%dm▀\033[49m" % (*u, *d)
        elif u: s += "\033[38;2;%d;%d;%dm▀" % u
        elif d: s += "\033[38;2;%d;%d;%dm▄" % d
        else: s += " "
    lines.append(s.rstrip() + "\033[0m")
open(out, "w").write("\n".join(lines) + "\n")
