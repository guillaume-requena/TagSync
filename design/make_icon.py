"""Draws the TagSync icon: a white hexagon with a sync ring on the holographic gradient.

    python3 design/make_icon.py            # writes design/icon-mac.png and design/icon-ios.png
"""
import math
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

S = 4096                      # supersampled canvas, downscaled to 1024 at the end
GLYPH_SCALE = 1.25            # size of the hexagon symbol relative to the tile
OUT = Path(__file__).resolve().parent


# Holographic palette of the "Ce soir, on regarde" artifact (its --holo gradient):
# radial blobs over a diagonal blue → violet → gold base. First listed is drawn on top.
HOLO_BASE = [(0.0, "#4ba7d8"), (0.55, "#7a3d9a"), (1.0, "#f2c84a")]           # 135deg
HOLO_BLOBS = [((0.12, 0.88), "#f2df4a", 0.42), ((0.00, 0.45), "#56b45e", 0.45),
              ((0.50, 0.08), "#2a55a6", 0.45), ((1.00, 0.00), "#6b3a97", 0.50),
              ((0.96, 0.62), "#d6426f", 0.48), ((0.80, 1.00), "#f0a03a", 0.45)]


def rgb(hex_):
    return np.array([int(hex_[i:i + 2], 16) for i in (1, 3, 5)], dtype=float)


def holo(w: int, h: int) -> Image.Image:
    """Same maths as CSS: linear-gradient(135deg, …) under radial-gradient(circle at x y,
    color 0, transparent p) layers (p is a share of the distance to the farthest corner)."""
    ys, xs = np.mgrid[0:h, 0:w].astype(float)
    # 135deg linear gradient: runs from the top-left corner to the bottom-right one.
    t = np.clip((xs / w + ys / h) / 2, 0, 1)[..., None]
    stops = HOLO_BASE
    img = np.zeros((h, w, 3))
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        k = np.clip((t - t0) / (t1 - t0), 0, 1)
        inside = (t >= t0) & (t <= t1)
        img = np.where(inside, rgb(c0) * (1 - k) + rgb(c1) * k, img)
    for (cx, cy), color, share in reversed(HOLO_BLOBS):
        px, py = cx * w, cy * h
        far = max(np.hypot(px - x, py - y) for x in (0, w) for y in (0, h))
        a = np.clip(1 - np.hypot(xs - px, ys - py) / (share * far), 0, 1)[..., None]
        img = img * (1 - a) + rgb(color) * a
    # Soft sheen like the artifact's covers: light from the top left, a touch darker below.
    sheen = np.clip(1 - (xs / w * 0.4 + ys / h), 0, 1)[..., None]
    img = img + (255 - img) * 0.16 * sheen
    return Image.fromarray(img.clip(0, 255).astype("uint8"), "RGB")


def rounded_hexagon(size, cx, cy, r, corner):
    """Pointy-top hexagon with round corners: draw it sharp, blur, threshold."""
    m = Image.new("L", (size, size), 0)
    pts = [(cx + r * math.cos(math.radians(90 + 60 * i)), cy - r * math.sin(math.radians(90 + 60 * i)))
           for i in range(6)]
    ImageDraw.Draw(m).polygon(pts, fill=255)
    return m.filter(ImageFilter.GaussianBlur(corner)).point(lambda v: 255 if v > 150 else 0)


def glyph(size: int) -> Image.Image:
    """White hexagon, circular window, centre disc and two sync arrows around it."""
    c = size / 2
    g = rounded_hexagon(size, c, c, size * 0.31, size * 0.035)
    d = ImageDraw.Draw(g)
    hole = size * 0.195
    d.ellipse([c - hole, c - hole, c + hole, c + hole], fill=0)
    disc = size * 0.075
    d.ellipse([c - disc, c - disc, c + disc, c + disc], fill=255)

    ring_r, width = size * 0.135, size * 0.032
    for start in (200, 20):                                   # two arcs, 140° each
        end = start + 125
        box = [c - ring_r, c - ring_r, c + ring_r, c + ring_r]
        d.arc(box, start, end, fill=255, width=int(width))
        a = math.radians(end)                                   # arrow head at the end
        tip = (c + ring_r * math.cos(a), c + ring_r * math.sin(a))
        tangent = (-math.sin(a), math.cos(a))
        normal = (math.cos(a), math.sin(a))
        L, W = size * 0.055, size * 0.05
        p1 = (tip[0] + tangent[0] * L, tip[1] + tangent[1] * L)
        p2 = (tip[0] + normal[0] * W, tip[1] + normal[1] * W)
        p3 = (tip[0] - normal[0] * W, tip[1] - normal[1] * W)
        d.polygon([p1, p2, p3], fill=255)
    return g


def metal(mask: Image.Image) -> Image.Image:
    """Polished silver like the artifact's heart: light-to-grey gradient, a soft diagonal
    sheen, and a bevel (lit from the top left) following the glyph's edges."""
    n = mask.width
    ys, xs = np.mgrid[0:n, 0:n].astype(float) / n
    top, mid, low = rgb("#fbfcfd"), rgb("#cfd4dc"), rgb("#eef0f4")      # .btn.main silver
    t = ys[..., None]
    base = np.where(t < 0.62, top * (1 - t / 0.62) + mid * (t / 0.62),
                    mid * (1 - (t - 0.62) / 0.38) + low * ((t - 0.62) / 0.38))
    # Brushed-metal sheen: a bright diagonal band and a faint darker one.
    d = xs - ys
    sheen = 0.10 * np.exp(-((d + 0.15) / 0.12) ** 2) - 0.06 * np.exp(-((d - 0.35) / 0.15) ** 2)
    img = base + 255 * sheen[..., None]
    # Bevel: derivative of the blurred mask, light coming from the top left.
    m = np.asarray(mask.filter(ImageFilter.GaussianBlur(n / 160)), dtype=float) / 255
    gy, gx = np.gradient(m)
    light = -(gx + gy) * n / 40
    img = img + np.clip(light, -1, 1)[..., None] * 70
    return Image.fromarray(img.clip(0, 255).astype("uint8"), "RGB").convert("RGBA")


def compose(full_bleed: bool) -> Image.Image:
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    if full_bleed:                     # iOS: opaque square, the system rounds the corners
        box, radius = (0, 0, S, S), 0
    else:                              # macOS: 824/1024 squircle with room for the shadow
        m = S * 100 / 1024
        box, radius = (m, m * 0.9, S - m, S - m * 1.1), S * 0.185
    w, h = int(box[2] - box[0]), int(box[3] - box[1])

    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)
    if not full_bleed:
        shadow = mask.filter(ImageFilter.GaussianBlur(S / 70)).point(lambda v: int(v * 0.45))
        canvas.paste((0, 0, 0, 255), (0, int(S * 0.012)), shadow)

    bg = holo(w // 4, h // 4).resize((w, h), Image.BICUBIC).convert("RGBA")
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    layer.paste(bg, (int(box[0]), int(box[1])))
    canvas.paste(layer, (0, 0), mask)

    gl = glyph(int(min(w, h) * GLYPH_SCALE))
    gx, gy = int(box[0] + (w - gl.width) / 2), int(box[1] + (h - gl.height) / 2)
    glow = gl.filter(ImageFilter.GaussianBlur(S / 90)).point(lambda v: int(v * 0.35))
    canvas.paste((30, 20, 60, 255), (gx, gy + int(S * 0.008)), glow)        # soft drop shadow
    canvas.paste(metal(gl), (gx, gy), gl)

    icon = canvas.resize((1024, 1024), Image.LANCZOS)
    return icon.convert("RGB") if full_bleed else icon


if __name__ == "__main__":
    compose(full_bleed=False).save(OUT / "icon-mac.png")
    compose(full_bleed=True).save(OUT / "icon-ios.png")
    print("wrote", OUT / "icon-mac.png", OUT / "icon-ios.png")
