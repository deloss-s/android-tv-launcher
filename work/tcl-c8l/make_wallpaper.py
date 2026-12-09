#!/usr/bin/env python3
"""Draw the Material You wallpaper as theme/wallpaper.jpg (1920x1080), in the colours of the theme's seed_color.

Usage: tools/venv/bin/python -I work/tcl-c8l/make_wallpaper.py [out.jpg]

A dark tonal surface with three large, very soft colour fields, like a Pixel / Google TV backdrop: the primary
container low on the left, the tertiary up on the right, a quieter secondary in between. Same seed and the same
HSL tones as the launcher's Material.java, so the wallpaper, focus ring and pills match. Computed in floating
point and dithered (+-1 LSB before rounding) so the dark gradients never band; pair it with
"wallpaper_true_color": true. Change seed_color in theme/config.json and re-run for another palette.
"""
import colorsys
import json
import os
import sys

import numpy as np
from PIL import Image

W, H = 1920, 1080
HERE = os.path.dirname(os.path.abspath(__file__))


def tone(hue, sat, t):
    r, g, b = colorsys.hls_to_rgb((hue % 360) / 360.0, t / 100.0, sat)
    return np.array([r, g, b], dtype=np.float32) * 255.0


def seed_hue():
    try:
        with open(os.path.join(HERE, "theme", "config.json"), encoding="utf-8") as f:
            seed = json.load(f).get("seed_color", "#6750A4").lstrip("#")[-6:]
        r, g, b = (int(seed[i:i + 2], 16) / 255.0 for i in (0, 2, 4))
    except (OSError, ValueError):
        r, g, b = 0x67 / 255.0, 0x50 / 255.0, 0xA4 / 255.0
    return colorsys.rgb_to_hls(r, g, b)[0] * 360.0


def blob(nx, ny, cx, cy, rx, ry):
    d = np.hypot((nx - cx) / rx, (ny - cy) / ry)
    v = np.clip(1.0 - d, 0.0, 1.0)
    return v * v * (3 - 2 * v)       # smoothstep: no visible edge


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "theme", "wallpaper.jpg")
    h = seed_hue()
    surface = tone(h, 0.16, 5)
    fields = [  # colour, centre x/y, radius x/y (fractions of the screen), strength
        (tone(h, 0.62, 38), 0.10, 1.00, 0.80, 1.00, 0.90),          # primary container, bottom left
        (tone(h + 60, 0.55, 32), 0.96, 0.02, 0.62, 0.85, 0.80),     # tertiary, top right
        (tone(h - 40, 0.45, 26), 0.66, 0.70, 0.50, 0.65, 0.60),     # secondary, middle
    ]
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    nx, ny = x / W, y / H
    img = np.broadcast_to(surface, (H, W, 3)).copy()
    for color, cx, cy, rx, ry, k in fields:
        a = (blob(nx, ny, cx, cy, rx, ry) * k)[..., None]
        img = img * (1 - a) + color[None, None, :] * a
    # Keep the clock corner (top left) calm and dark so the time reads at a glance.
    calm = blob(nx, ny, 0.12, 0.12, 0.45, 0.55)[..., None] * 0.55
    img = img * (1 - calm) + surface[None, None, :] * calm
    rng = np.random.default_rng(3)
    img = img + rng.uniform(-1.0, 1.0, img.shape).astype(np.float32)   # dither
    img = np.clip(np.round(img), 0, 255).astype(np.uint8)
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    Image.fromarray(img, "RGB").save(out, "JPEG", quality=95, subsampling=0, optimize=True)
    print(out, os.path.getsize(out), "bytes")


if __name__ == "__main__":
    main()
