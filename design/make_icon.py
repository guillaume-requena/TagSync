"""Draws the TagSync app icon (iPhone + Mac) from geometry, so it can be tweaked and re-exported.

    python3 design/make_icon.py            # writes both icon sets + design/icon_preview.png
"""
import math, random
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageChops

ROOT = Path(__file__).resolve().parent.parent
SS = 4                      # supersampling
U = 1024 / 510 * SS         # geometry below is in the original 510 px artwork's units

RED = (206, 36, 28)         # flat, slightly warm red
RED_DARK = (150, 18, 16)    # same red, deeper: shadows
LIGHT = (248, 246, 243)     # near-white, like Claude's mark
MARK = 1.12                 # how big the mark is (1 = the original artwork)
FLAT = True                 # no shadows: one flat mark on a flat colour

def P(x, y):                # 510-space → canvas
    return (x * U, y * U)

def rounded_polygon(pts, r, steps=12):
    """Polygon with rounded corners (radius r, canvas units)."""
    out = []
    n = len(pts)
    for i in range(n):
        p0, p1, p2 = pts[i - 1], pts[i], pts[(i + 1) % n]
        v1 = (p0[0] - p1[0], p0[1] - p1[1]); v2 = (p2[0] - p1[0], p2[1] - p1[1])
        l1 = math.hypot(*v1); l2 = math.hypot(*v2)
        v1 = (v1[0] / l1, v1[1] / l1); v2 = (v2[0] / l2, v2[1] / l2)
        ang = math.acos(max(-1, min(1, v1[0] * v2[0] + v1[1] * v2[1])))
        d = r / math.tan(ang / 2)
        a = (p1[0] + v1[0] * d, p1[1] + v1[1] * d)
        b = (p1[0] + v2[0] * d, p1[1] + v2[1] * d)
        bis = (v1[0] + v2[0], v1[1] + v2[1]); lb = math.hypot(*bis)
        c = (p1[0] + bis[0] / lb * r / math.sin(ang / 2), p1[1] + bis[1] / lb * r / math.sin(ang / 2))
        a0 = math.atan2(a[1] - c[1], a[0] - c[0]); a1 = math.atan2(b[1] - c[1], b[0] - c[0])
        da = (a1 - a0 + math.pi) % (2 * math.pi) - math.pi
        for k in range(steps + 1):
            t = a0 + da * k / steps
            out.append((c[0] + r * math.cos(t), c[1] + r * math.sin(t)))
    return out

def arrow(cx, cy, mid, half, tail_deg, base_deg, tip_deg, head_half):
    """Clockwise arc arrow (angles in degrees, counter-clockwise from +x, y up).
    The head is centred on the shaft's mid-line: same distance inside and outside."""
    pts = []
    def pol(r, deg):
        a = math.radians(deg)
        return (cx + r * math.cos(a), cy - r * math.sin(a))
    n = 80
    # outer edge tail → head base, head, inner edge back to tail
    for k in range(n + 1):
        pts.append(pol(mid + half, tail_deg + (base_deg - tail_deg) * k / n))
    # Isosceles head: the tip goes straight ahead of the base's middle, along the shaft's direction
    # there (the tangent), so both sides are equal. tip_deg only sets how long the head is.
    bx, by = pol(mid, base_deg)
    a = math.radians(base_deg)
    length = mid * math.radians(base_deg - tip_deg)
    tip = (bx + length * math.sin(a), by + length * math.cos(a))   # clockwise tangent, screen coords
    pts.append(pol(mid + head_half, base_deg))
    pts.append(tip)
    pts.append(pol(mid - head_half, base_deg))
    for k in range(n + 1):
        pts.append(pol(mid - half, base_deg + (tail_deg - base_deg) * k / n))
    return pts

def art():
    """The mark, MARK times its original size, on a flat red square."""
    W = int(510 * U)
    big = _art(W)           # full size, then blown up MARK times and cropped back to W
    out = Image.new("RGB", (W, W), RED)
    out.paste(big.resize((int(big.width * MARK), int(big.height * MARK)), Image.LANCZOS)
              .crop(((int(big.width * MARK) - W) // 2, (int(big.height * MARK) - W) // 2,
                     (int(big.width * MARK) - W) // 2 + W, (int(big.height * MARK) - W) // 2 + W)))
    return out

def _art(W):
    U = W / 510
    def P(x, y): return (x * U, y * U)
    img = Image.new("RGB", (W, W), RED)
    cx = cy = 255 * U

    # hexagon (pointy top) with a soft, darker-red shadow under it
    hex_pts = [P(255 + 178 * math.cos(math.radians(90 + 60 * i)), 255 - 178 * math.sin(math.radians(90 + 60 * i)))
               for i in range(6)]
    hexagon = rounded_polygon(hex_pts, 34 * U)
    shadow = Image.new("L", (W, W), 0)
    if not FLAT: ImageDraw.Draw(shadow).polygon([(x, y + 10 * U) for x, y in hexagon], fill=150)
    shadow = shadow.filter(ImageFilter.GaussianBlur(14 * U))
    img = Image.composite(Image.new("RGB", (W, W), RED_DARK), img, shadow)
    d = ImageDraw.Draw(img)
    d.polygon(hexagon, fill=LIGHT)

    # red disk "cut" through the hexagon, with a thin inner shade at its top edge
    R = 128 * U
    d.ellipse((cx - R, cy - R, cx + R, cy + R), fill=RED)
    inner = Image.new("L", (W, W), 0)
    di = ImageDraw.Draw(inner)
    di.ellipse((cx - R, cy - R, cx + R, cy + R), fill=0 if FLAT else 110)
    di.ellipse((cx - R, cy - R + 9 * U, cx + R, cy + R + 9 * U), fill=0)
    inner = inner.filter(ImageFilter.GaussianBlur(5 * U))
    img = Image.composite(Image.new("RGB", (W, W), RED_DARK), img, inner)
    d = ImageDraw.Draw(img)

    # centre disk + the two arrows, all the same light grey
    r0 = 44 * U
    d.ellipse((cx - r0, cy - r0, cx + r0, cy + r0), fill=LIGHT)
    mid, half, head = 78 * U, 11 * U, 22 * U
    d.polygon(arrow(cx, cy, mid, half, 160, 32, 4, head), fill=LIGHT)    # top: left → right
    d.polygon(arrow(cx, cy, mid, half, 340, 212, 184, head), fill=LIGHT) # bottom: right → left
    return img

def grain(img, amount=0.45, seed=7):
    """Fine monochrome grain, like printed paper (amount: strength of the noise)."""
    random.seed(seed)
    noise = Image.effect_noise(img.size, 18)                    # grey noise around 128
    offset = noise.point(lambda v: max(0, min(255, int(128 + (v - 128) * amount))))
    n = Image.merge("RGB", (offset,) * 3)
    return ImageChops.add(img, n, 1, -128)


def finish(img, size):
    small = img.resize((size, size), Image.LANCZOS)
    return grain(small)

def mac_icon(master, size=1024):
    """macOS shape: rounded square on a transparent canvas, with Apple's margins and a soft shadow."""
    inner, off, radius = 824, 100, 185
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    body = master.resize((inner, inner), Image.LANCZOS).convert("RGBA")
    mask = Image.new("L", (inner * 4, inner * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, inner * 4 - 1, inner * 4 - 1), radius * 4, fill=255)
    mask = mask.resize((inner, inner), Image.LANCZOS)
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sm = Image.new("L", (size, size), 0)
    sm.paste(mask, (off, off + 12))
    shadow.putalpha(sm.filter(ImageFilter.GaussianBlur(18)).point(lambda v: v * 60 // 255))
    canvas = Image.alpha_composite(canvas, shadow)
    body.putalpha(mask)
    canvas.alpha_composite(body, (off, off))
    return canvas

if __name__ == "__main__":
    master = finish(art(), 1024)
    ios = ROOT / "TagSync/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    master.save(ios)
    mac = master   # full bleed: macOS 26 masks it itself; margins or transparency get it put on a grey plate
    macdir = ROOT / "TagSyncMac/Assets.xcassets/AppIcon.appiconset"
    for s in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            mac.resize((s * scale, s * scale), Image.LANCZOS).save(macdir / f"icon_{s}x{s}@{scale}x.png")
    # Preview: as the Dock shows it (system-rounded), big and at Dock size.
    rounded = mac_icon(master)
    prev = Image.new("RGBA", (1424, 1024), (40, 40, 40, 255))
    prev.alpha_composite(rounded, (0, 0))
    small = rounded.resize((128, 128), Image.LANCZOS)
    prev.alpha_composite(small, (1148, 448))
    prev.save(ROOT / "design/icon_preview.png")
    print("ok")
