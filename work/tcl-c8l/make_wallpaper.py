#!/usr/bin/env python3
"""Draw a minimal dark wallpaper as theme/wallpaper.jpg (1920x1080).

Usage: tools/venv/bin/python -I work/tcl-c8l/make_wallpaper.py [out.jpg]

A near-flat warm graphite with one large, very soft glow low on the left. Computed in floating point
at full resolution and dithered (random +-1 LSB before rounding), so the 8-bit steps never line up into
visible bands. Pair it with "wallpaper_true_color": true in config.json: the default RGB_565 decode
has only 32-64 levels per channel and bands any dark gradient.
Change BASE / GLOW / GLOW_AT / GLOW_SIZE below and re-run for another mood.
"""
import os
import sys

import numpy as np
from PIL import Image

W, H = 1920, 1080
BASE = np.array([17, 15, 19], dtype=np.float32)      # warm graphite
GLOW = np.array([58, 38, 30], dtype=np.float32)      # dusty amber, added on top of BASE at the centre
GLOW_AT = (0.18, 0.95)                               # x, y as fractions of the screen
GLOW_SIZE = 0.75                                     # radius as a fraction of the width
VIGNETTE = 0.35                                      # darkening towards the top-right corner


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "theme", "wallpaper.jpg")
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    nx, ny = x / W, y / H
    d = np.hypot((nx - GLOW_AT[0]) * (W / H), ny - GLOW_AT[1]) / (GLOW_SIZE * W / H)
    glow = np.clip(1.0 - d, 0.0, 1.0)
    glow = glow * glow * (3 - 2 * glow)              # smoothstep: no visible edge
    vig = 1.0 - VIGNETTE * np.clip(np.hypot(nx - 1.0, ny) / 1.2, 0, 1) ** 2 * (1 - glow)
    img = (BASE[None, None, :] + GLOW[None, None, :] * glow[..., None]) * vig[..., None]
    rng = np.random.default_rng(3)
    img = img + rng.uniform(-1.0, 1.0, img.shape).astype(np.float32)   # dither
    img = np.clip(np.round(img), 0, 255).astype(np.uint8)
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    Image.fromarray(img, "RGB").save(out, "JPEG", quality=95, subsampling=0, optimize=True)
    print(out, os.path.getsize(out), "bytes")


if __name__ == "__main__":
    main()
