#!/usr/bin/env python3
"""Erzeugt oserp.ico aus den Formen von public/favicon.svg (braucht Pillow).

Das Symbol liegt fertig im Repository; dieses Skript nur ausführen, wenn sich
das Logo ändert:  python3 packaging/windows/make-icon.py
"""
from pathlib import Path
from PIL import Image, ImageDraw

S = 1024            # Zeichenfläche, wird heruntergerechnet
K = S / 512         # Maßstab gegenüber der viewBox des SVG


def gradient(c1, c2):
    """Diagonaler Verlauf oben links -> unten rechts."""
    img = Image.new('RGBA', (S, S))
    px = img.load()
    for y in range(S):
        for x in range(S):
            t = (x + y) / (2 * S - 2)
            px[x, y] = tuple(round(c1[i] + (c2[i] - c1[i]) * t) for i in range(3)) + (255,)
    return img


def rounded(box, r, fill, opacity=1.0):
    """Ebene mit einem abgerundeten Rechteck; fill ist Farbe oder Verlaufsbild."""
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([v * K for v in box], radius=r * K, fill=round(255 * opacity))
    layer = fill if isinstance(fill, Image.Image) else Image.new('RGBA', (S, S), fill)
    out = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    out.paste(layer, (0, 0), mask)
    return out


def circle(cx, cy, r, fill):
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).ellipse([(cx - r) * K, (cy - r) * K, (cx + r) * K, (cy + r) * K], fill=255)
    layer = fill if isinstance(fill, Image.Image) else Image.new('RGBA', (S, S), fill)
    out = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    out.paste(layer, (0, 0), mask)
    return out


bg = gradient((0x02, 0x77, 0xBD), (0x01, 0x57, 0x9B))
accent = gradient((0x4F, 0xC3, 0xF7), (0x29, 0xB6, 0xF6))
white = (255, 255, 255, 255)
light = (0xE1, 0xF5, 0xFE, 255)

img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
for layer in (
    rounded((16, 16, 496, 496), 96, bg),
    rounded((80, 80, 240, 240), 24, white, 0.95),
    rounded((272, 80, 432, 240), 24, accent, 0.85),
    rounded((80, 272, 240, 432), 24, accent, 0.85),
    rounded((272, 272, 432, 432), 24, white, 0.95),
    rounded((228, 196, 284, 316), 10, light, 0.95),
    rounded((196, 228, 316, 284), 10, light, 0.95),
    circle(256, 256, 22, bg),
    circle(256, 256, 8, (0x4F, 0xC3, 0xF7, 255)),
):
    img = Image.alpha_composite(img, layer)

target = Path(__file__).with_name('oserp.ico')
img.resize((256, 256), Image.LANCZOS).save(
    target, format='ICO', bitmap_format='bmp', sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
print(target)
