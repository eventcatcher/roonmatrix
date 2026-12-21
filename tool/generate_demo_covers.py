"""Generates the fictional album covers used by the demo mode (assets/demo).

All motifs are drawn by this script, artists and titles are invented.
Requires Pillow: python3 tool/generate_demo_covers.py
"""
import math
import os
import random

from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "demo")
S = 1600  # drawing size, downsampled for smooth edges
FINAL = 800
AVENIR = "/System/Library/Fonts/Avenir Next.ttc"
FUTURA = "/System/Library/Fonts/Supplemental/Futura.ttc"
DIDOT = "/System/Library/Fonts/Supplemental/Didot.ttc"


def font(path, size, index=0):
    return ImageFont.truetype(path, size, index=index)


def gradient(top, bottom):
    strip = Image.new("RGB", (1, S))
    for y in range(S):
        k = y / (S - 1)
        strip.putpixel((0, y), tuple(round(a + (b - a) * k) for a, b in zip(top, bottom)))
    return strip.resize((S, S))


def spaced(d, xy, text, f, fill, spacing=0, center=False):
    width = sum(d.textlength(c, font=f) + spacing for c in text) - spacing
    x, y = xy
    if center:
        x -= width / 2
    for c in text:
        d.text((x, y), c, font=f, fill=fill)
        x += d.textlength(c, font=f) + spacing


def save(im, name):
    im.convert("RGB").resize((FINAL, FINAL), Image.LANCZOS).save(
        os.path.join(OUT, name + ".jpg"), quality=88, optimize=True)


def paper_lanterns():
    im = gradient((24, 20, 62), (232, 96, 84))
    r = random.Random(3)
    lanterns = sorted(((r.uniform(120, 1480), r.uniform(330, 1330), r.uniform(45, 135)) for _ in range(17)), key=lambda v: v[2])
    glow = Image.new("RGB", (S, S))
    g = ImageDraw.Draw(glow)
    for x, y, s in lanterns:
        g.ellipse((x - 1.6 * s, y - 1.6 * s, x + 1.6 * s, y + 1.6 * s), fill=(150, 80, 30))
    im = Image.blend(im, Image.composite(glow, im, glow.convert("L").filter(ImageFilter.GaussianBlur(50))), .6)
    d = ImageDraw.Draw(im)
    for x, y, s in lanterns:
        d.rounded_rectangle((x - s * .7, y - s, x + s * .7, y + s), s * .4, fill=(255, 196, 104))
        for k in (-.5, 0, .5):
            d.line((x - s * .68, y + k * s, x + s * .68, y + k * s), fill=(236, 140, 72), width=4)
        d.rectangle((x - s * .35, y + s * .95, x + s * .35, y + s * 1.08), fill=(110, 40, 60))
    spaced(d, (S / 2, 95), "MIRA SOLENNE", font(FUTURA, 104), "white", 22, True)
    spaced(d, (S / 2, 1450), "PAPER LANTERNS", font(FUTURA, 54), (255, 236, 214), 20, True)
    save(im, "paper_lanterns")


def tidal_glass():
    im = gradient((238, 246, 244), (190, 226, 226))
    d = ImageDraw.Draw(im)
    colors = [(148, 210, 208), (92, 178, 184), (46, 138, 156), (24, 98, 126), (14, 64, 94), (8, 38, 64)]
    for i, c in enumerate(colors):
        base = 640 + i * 165
        pts = [(x, base + 70 * math.sin(x / (210 + 24 * i) + i * 1.3) + 26 * math.sin(x / 95 + i)) for x in range(0, S + 10, 10)]
        d.polygon(pts + [(S, S), (0, S)], fill=c)
    d.ellipse((1010, 210, 1330, 530), fill=(250, 128, 92))
    d.text((110, 120), "Harbour\nFiction", font=font(AVENIR, 170), fill=(8, 38, 64), spacing=0)
    d.text((116, 1450), "Tidal Glass", font=font(AVENIR, 70, 5), fill="white")
    save(im, "tidal_glass")


def neon_orchard():
    im = Image.new("RGB", (S, S), (16, 8, 34))
    lines = Image.new("RGB", (S, S))
    d = ImageDraw.Draw(lines)
    r = random.Random(11)

    def branch(x, y, a, length, depth):
        x2, y2 = x + math.cos(a) * length, y + math.sin(a) * length
        c = (255, 60, 170) if depth > 3 else (70, 230, 255)
        d.line((x, y, x2, y2), fill=c, width=3 + depth * 4)
        if depth == 0:
            d.ellipse((x2 - 17, y2 - 17, x2 + 17, y2 + 17), fill=(190, 255, 90))
            return
        for s in (-1, 1):
            branch(x2, y2, a + s * r.uniform(.28, .55), length * r.uniform(.72, .84), depth - 1)

    branch(S / 2, 1330, -math.pi / 2, 270, 7)
    blur = lines.filter(ImageFilter.GaussianBlur(24))
    im = Image.composite(lines, Image.blend(im, blur, .55), lines.convert("L").point(lambda v: 255 if v > 20 else 0))
    d = ImageDraw.Draw(im)
    spaced(d, (S / 2, 1400), "NEON ORCHARD", font(AVENIR, 104), (255, 255, 255), 24, True)
    spaced(d, (S / 2, 80), "Velvet Kilowatt", font(AVENIR, 62, 5), (70, 230, 255), 12, True)
    save(im, "neon_orchard")


def quiet_machines():
    im = Image.new("RGB", (S, S), (236, 230, 216))
    d = ImageDraw.Draw(im)

    def gear(cx, cy, rad, teeth, c, hole):
        pts = []
        for i in range(teeth * 4):
            a = 2 * math.pi * (i + .5) / (teeth * 4)
            q = rad if i % 4 < 2 else rad * .86
            pts.append((cx + q * math.cos(a), cy + q * math.sin(a)))
        d.polygon(pts, fill=c)
        d.ellipse((cx - hole, cy - hole, cx + hole, cy + hole), fill=(236, 230, 216))

    gear(610, 860, 420, 18, (214, 74, 52), 150)
    gear(1165, 520, 270, 12, (32, 44, 58), 90)
    gear(1190, 1130, 225, 10, (232, 172, 60), 74)
    f = font(FUTURA, 118)
    d.text((100, 92), "OTTO & THE\nLONG WAVES", font=f, fill=(32, 44, 58), spacing=4)
    d.text((104, 1430), "quiet machines", font=font(FUTURA, 78), fill=(214, 74, 52))
    save(im, "quiet_machines")


def northbound():
    im = gradient((12, 26, 58), (98, 150, 178))
    veil = Image.new("RGB", (S, S))
    v = ImageDraw.Draw(veil)
    for i in range(0, S, 8):
        y = 430 + 130 * math.sin(i / 230) + 40 * math.sin(i / 70)
        v.line((i, y - 260, i, y + 130), fill=(40, 220, 150), width=9)
    mask = veil.convert("L").filter(ImageFilter.GaussianBlur(70)).point(lambda p: int(p * .8))
    im.paste(veil.filter(ImageFilter.GaussianBlur(34)), (0, 0), mask)
    d = ImageDraw.Draw(im)
    r = random.Random(5)
    for _ in range(170):
        x, y, q = r.uniform(0, S), r.uniform(0, 780), r.uniform(1.5, 4.5)
        d.ellipse((x - q, y - q, x + q, y + q), fill=(230, 240, 250))
    for base, amp, c in ((980, 210, (58, 92, 122)), (1120, 170, (32, 58, 86)), (1270, 120, (14, 30, 52))):
        pts, x = [(0, S)], 0
        while x <= S + 120:
            pts.append((x, base - amp * r.uniform(.1, 1)))
            x += r.uniform(80, 170)
        d.polygon(pts + [(S + 120, S)], fill=c)
    spaced(d, (S / 2, 1360), "NORTHBOUND", font(AVENIR, 128), "white", 34, True)
    spaced(d, (S / 2, 1505), "Juna Falk", font(AVENIR, 54, 5), (170, 205, 220), 14, True)
    save(im, "northbound")


def soft_geometry():
    im = Image.new("RGB", (S, S), (250, 214, 204))
    d = ImageDraw.Draw(im, "RGBA")
    d.pieslice((150, 330, 950, 1130), 90, 270, fill=(62, 84, 172, 255))
    d.ellipse((560, 430, 1160, 1030), fill=(246, 112, 88, 215))
    d.rounded_rectangle((880, 640, 1430, 1190), 40, fill=(250, 190, 72, 215))
    d.polygon([(330, 1290), (680, 760), (1030, 1290)], fill=(36, 150, 134, 215))
    spaced(d, (S / 2, 105), "CASPER LINDQUIST TRIO", font(FUTURA, 80), (44, 50, 96), 10, True)
    spaced(d, (S / 2, 1420), "Soft Geometry", font(DIDOT, 128), (44, 50, 96), 4, True)
    save(im, "soft_geometry")


def static_bloom():
    im = Image.new("RGB", (S, S), (20, 22, 26))
    d = ImageDraw.Draw(im)
    for i in range(46):
        for j in range(46):
            x, y = 45 + i * 33.5, 45 + j * 33.5
            dx, dy = x - S / 2, y - S / 2
            rad, a = math.hypot(dx, dy), math.atan2(dy, dx)
            petal = 330 + 250 * abs(math.cos(a * 3))
            k = max(0, 1 - rad / petal)
            q = 2.5 + 14 * k ** .5
            c = (255, 208, 70) if rad < 130 else (240, 70, 110) if k > 0 else (74, 80, 92)
            d.ellipse((x - q, y - q, x + q, y + q), fill=c)
    f = font(AVENIR, 92)
    d.rectangle((0, 1395, S, S), fill=(20, 22, 26))
    d.text((60, 1430), "STATIC BLOOM", font=f, fill="white")
    d.text((S - 60, 1452), "Pixel Aunt", font=font(AVENIR, 66, 5), fill=(240, 70, 110), anchor="ra")
    save(im, "static_bloom")


def golden_mile():
    im = Image.new("RGB", (S, S), (112, 34, 46))
    d = ImageDraw.Draw(im)
    cx, cy = S / 2, 1010
    cols = [(244, 176, 64), (232, 116, 52), (246, 224, 180)]
    for i in range(12):
        q = 780 - i * 60
        d.pieslice((cx - q, cy - q, cx + q, cy + q), 180, 360, fill=cols[i % 3] if i < 11 else (112, 34, 46))
    d.rectangle((0, cy, S, S), fill=(58, 18, 34))
    for i in range(7):
        w, y = 640 - i * 78, cy + 30 + i * 32
        d.rounded_rectangle((cx - w, y, cx + w, y + 13), 6, fill=cols[i % 3])
    spaced(d, (S / 2, 1330), "The Golden Mile", font(DIDOT, 150), (246, 224, 180), 0, True)
    spaced(d, (S / 2, 1500), "ROSALIND CREED", font(FUTURA, 46), (244, 176, 64), 20, True)
    save(im, "golden_mile")


def night_bus_radio():
    im = gradient((10, 14, 30), (38, 30, 72))
    blobs = Image.new("RGB", (S, S))
    b = ImageDraw.Draw(blobs)
    r = random.Random(21)
    pal = [(255, 170, 60), (255, 80, 90), (70, 170, 255), (90, 230, 170), (230, 120, 255)]
    for _ in range(44):
        x, y, q = r.uniform(0, S), r.uniform(380, 1240), r.uniform(26, 105)
        c = tuple(int(v * r.uniform(.35, .8)) for v in r.choice(pal))
        b.ellipse((x - q, y - q, x + q, y + q), fill=c)
    blobs = blobs.filter(ImageFilter.GaussianBlur(7))
    im = Image.composite(blobs, im, blobs.convert("L").point(lambda p: min(255, int(p * 2.1))))
    d = ImageDraw.Draw(im)
    r2 = random.Random(2)
    for _ in range(120):
        x, y, q = r2.uniform(0, S), r2.uniform(0, S), r2.uniform(20, 70)
        d.line((x, y, x - q * .25, y + q), fill=(150, 170, 210), width=2)
    d.text((90, 90), "NIGHT BUS\nRADIO", font=font(AVENIR, 190), fill="white", spacing=-20)
    d.text((98, 1450), "Delta Kiosk", font=font(AVENIR, 72, 5), fill=(255, 200, 120))
    save(im, "night_bus_radio")


def field_notes():
    im = Image.new("RGB", (S, S), (218, 226, 196))
    d = ImageDraw.Draw(im)

    def leaf(x, y, a, length, c):
        side = []
        for sgn in (1, -1):
            edge = []
            for i in range(31):
                k = i / 30
                w = sgn * length * .23 * math.sin(math.pi * k ** .8)
                edge.append((x + math.cos(a) * length * k - math.sin(a) * w, y + math.sin(a) * length * k + math.cos(a) * w))
            side += edge if sgn == 1 else edge[::-1]
        d.polygon(side, fill=c)
        d.line((x, y, x + math.cos(a) * length * .92, y + math.sin(a) * length * .92), fill=(218, 226, 196), width=5)

    greens = [(40, 92, 66), (78, 134, 82), (132, 168, 88), (206, 130, 62)]
    d.line((S / 2, 1330, S / 2, 420), fill=greens[0], width=14)
    for i in range(8):
        y, q = 1240 - i * 100, 500 - i * 36
        leaf(S / 2, y, -.42, q, greens[i % 4])
        leaf(S / 2, y - 45, math.pi + .42, q, greens[(i + 1) % 4])
    leaf(S / 2, 450, -math.pi / 2, 240, greens[1])
    spaced(d, (S / 2, 66), "Field Notes", font(DIDOT, 124), (40, 92, 66), 2, True)
    spaced(d, (S / 2, 1440), "WREN HOLLOWAY", font(FUTURA, 74), (40, 92, 66), 18, True)
    save(im, "field_notes")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for draw in (paper_lanterns, tidal_glass, neon_orchard, quiet_machines, northbound,
                 soft_geometry, static_bloom, golden_mile, night_bus_radio, field_notes):
        draw()
