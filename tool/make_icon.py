#!/usr/bin/env python3
"""Draws the launcher icon sources (needs Pillow):

  assets/icon/icon.png             full icon, 1024 px (iOS, legacy Android)
  assets/icon/icon_foreground.png  glyph only, transparent, inside the adaptive safe zone
  assets/icon/icon_monochrome.png  same glyph for Android 13 themed icons

Then run:  dart run flutter_launcher_icons
"""
import math
import os
from PIL import Image, ImageDraw

S = 1024
K = 4  # supersampling
TOP = (10, 58, 92)      # dark blue
BOTTOM = (12, 110, 122)  # teal
OUT = os.path.join(os.path.dirname(__file__), '..', 'assets', 'icon')


def background():
    img = Image.new('RGB', (S, S))
    px = img.load()
    for y in range(S):
        f = y / (S - 1)
        c = tuple(round(TOP[i] + (BOTTOM[i] - TOP[i]) * f) for i in range(3))
        for x in range(S):
            px[x, y] = c
    return img


def glyph(scale, track_fill):
    """White mountain with an S-shaped ski track, on transparent. `scale` 1.0 fills
    about 70% of the canvas; `track_fill` is what the track is painted with."""
    n = S * K
    img = Image.new('RGBA', (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def P(x, y):  # design coordinates -1..1 around the centre
        return (n / 2 + x * scale * n / 2, n / 2 + y * scale * n / 2)

    white = (255, 255, 255, 255)
    # Back peak (right, smaller) then main peak.
    d.polygon([P(0.12, 0.52), P(0.44, -0.18), P(0.74, 0.52)], fill=(255, 255, 255, 190))
    d.polygon([P(-0.72, 0.52), P(-0.10, -0.56), P(0.52, 0.52)], fill=white)
    # Ski track: a widening S from the summit to the foot of the main peak.
    pts = []
    for i in range(0, 201):
        t = i / 200
        y = -0.50 + t * 1.02
        x = -0.10 + math.sin(t * math.pi * 2.6) * (0.03 + 0.17 * t)
        pts.append((x, y, 0.016 + 0.022 * t))
    for x, y, r in pts:
        cx, cy = P(x, y)
        rr = r * scale * n / 2
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], fill=track_fill)
    return img.resize((S, S), Image.LANCZOS)


def main():
    os.makedirs(OUT, exist_ok=True)
    bg = background()
    mid = tuple(round((TOP[i] + BOTTOM[i]) / 2) for i in range(3)) + (255,)

    full = bg.convert('RGBA')
    full.alpha_composite(glyph(0.92, mid))
    full.convert('RGB').save(os.path.join(OUT, 'icon.png'))

    # flutter_launcher_icons insets these by 16%, which lands the glyph inside the
    # adaptive-icon safe zone (inner 66%).
    glyph(0.85, mid).save(os.path.join(OUT, 'icon_foreground.png'))
    bg.save(os.path.join(OUT, 'icon_background.png'))
    glyph(0.85, (0, 0, 0, 0)).save(os.path.join(OUT, 'icon_monochrome.png'))


if __name__ == '__main__':
    main()
