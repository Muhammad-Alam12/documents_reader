#!/usr/bin/env python3
"""Builds DocuAI's Android launcher icons from assets/images/logo.png.

v1.0.15: the APK still shipped Flutter's default launcher icon. This writes
  - mipmap-*/ic_launcher.png and ic_launcher_round.png (legacy, API < 26)
  - mipmap-*/ic_launcher_foreground.png and ic_launcher_monochrome.png
    (adaptive icon layers: the page + sparkle glyph inside the 66 dp safe
    zone of the 108 dp canvas; the background is a gradient drawable)
  - store/play_icon_512.png (full-bleed 512 x 512 for the Play listing)

The glyph is cut from the logo by removing its diagonal purple gradient.
Run from the repository root:  python3 tool/make_launcher_icons.py
"""
import os

from PIL import Image, ImageDraw

LOGO = 'assets/images/logo.png'
RES = 'android/app/src/main/res'
DENSITIES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
# Gradient of the logo (top-left -> bottom-right), measured from the file.
TL, BR = (80, 69, 228), (122, 58, 237)


def gradient(size):
    im = Image.new('RGBA', (size, size))
    px = im.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * size)
            px[x, y] = tuple(round(TL[i] + (BR[i] - TL[i]) * t) for i in range(3)) + (255,)
    return im


def glyph(logo):
    """The logo's foreground (page, lines, sparkle) on transparent."""
    w, h = logo.size
    out = Image.new('RGBA', logo.size, (0, 0, 0, 0))
    src, dst = logo.load(), out.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = src[x, y]
            if a == 0:
                continue
            t = (x + y) / (w + h)
            m = [TL[i] + (BR[i] - TL[i]) * t for i in range(3)]
            d = max(abs(r - m[0]), abs(g - m[1]), abs(b - m[2]))
            k = min(1.0, max(0.0, (d - 4) / 8))
            if k > 0:
                dst[x, y] = (r, g, b, round(a * k))
    return out.crop(out.getbbox())


def main():
    logo = Image.open(LOGO).convert('RGBA')
    fg = glyph(logo)
    for name, s in DENSITIES.items():
        d = os.path.join(RES, f'mipmap-{name}')
        os.makedirs(d, exist_ok=True)
        # Legacy square-ish icon: the logo itself (already a rounded square).
        legacy = round(48 * s)
        logo.resize((legacy, legacy), Image.LANCZOS).save(os.path.join(d, 'ic_launcher.png'))
        # Legacy round icon: gradient circle + glyph.
        big = legacy * 4
        circle = gradient(big)
        mask = Image.new('L', (big, big), 0)
        ImageDraw.Draw(mask).ellipse((0, 0, big - 1, big - 1), fill=255)
        g = fg.copy()
        gh = round(big * 0.56)
        g = g.resize((round(g.width * gh / g.height), gh), Image.LANCZOS)
        circle.alpha_composite(g, ((big - g.width) // 2, (big - g.height) // 2))
        circle.putalpha(mask)
        circle.resize((legacy, legacy), Image.LANCZOS).save(os.path.join(d, 'ic_launcher_round.png'))
        # Adaptive layers: 108 dp canvas, glyph 52 dp tall (inside the
        # 66 dp safe circle).
        canvas = round(108 * s)
        fgl = Image.new('RGBA', (canvas, canvas), (0, 0, 0, 0))
        gh = round(52 * s)
        g = fg.resize((round(fg.width * gh / fg.height), gh), Image.LANCZOS)
        fgl.alpha_composite(g, ((canvas - g.width) // 2, (canvas - g.height) // 2))
        fgl.save(os.path.join(d, 'ic_launcher_foreground.png'))
        mono = Image.new('RGBA', fgl.size, (255, 255, 255, 0))
        mono.putalpha(fgl.getchannel('A'))
        mono.save(os.path.join(d, 'ic_launcher_monochrome.png'))
    # Play Store listing icon (full square; Play applies its own mask).
    os.makedirs('store', exist_ok=True)
    store = gradient(512)
    gh = round(512 * 0.62)
    g = fg.resize((round(fg.width * gh / fg.height), gh), Image.LANCZOS)
    store.alpha_composite(g, ((512 - g.width) // 2, (512 - g.height) // 2))
    store.convert('RGB').save('store/play_icon_512.png')


if __name__ == '__main__':
    main()
