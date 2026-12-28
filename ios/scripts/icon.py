"""Draws the app icon: the light of a good day, ending at the line of your pulse.

    python3 scripts/icon.py        (needs Pillow and NumPy)
"""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SIZE, SCALE = 1024, 3
N = SIZE * SCALE
OUT = Path(__file__).resolve().parent.parent / "App/Assets.xcassets/AppIcon.appiconset"


def blob(x, y, radius):
    """Soft round light, centre and radius as shares of the icon."""
    yy, xx = np.mgrid[0:SIZE, 0:SIZE] / SIZE
    return np.exp(-((xx - x) ** 2 + (yy - y) ** 2) / (2 * radius**2))[..., None]


def light(deep, full, bright, base):
    picture = np.ones((SIZE, SIZE, 3)) * np.array(base, float)
    for color, spot, strength in [(deep, blob(0.15, 0.35, 0.42), 1), (full, blob(0.62, 0.12, 0.36), 1), (full, blob(0.10, 0.02, 0.30), 0.8), (bright, blob(0.72, 0.10, 0.17), 0.85)]:
        picture = picture * (1 - spot * strength) + np.array(color, float) * spot * strength
    return Image.fromarray(picture.clip(0, 255).astype("uint8")).resize((N, N), Image.LANCZOS)


def curve():
    """A calm night, the morning, one hard hour."""
    x = np.linspace(0, 1, 900)
    bump = lambda middle, width, height: height * np.exp(-((x - middle) ** 2) / (2 * width**2))
    y = 0.745 - 0.10 / (1 + np.exp(-(x - 0.26) / 0.022)) - bump(0.31, 0.032, 0.07) - bump(0.47, 0.045, 0.045) - bump(0.72, 0.052, 0.30) + 0.006 * np.sin(x * 40)
    return [(float(a * N), float(b * N)) for a, b in zip(x, y)]


def draw(name, background, line, dot):
    picture, points = background.convert("RGB"), curve()
    pen = ImageDraw.Draw(picture)
    pen.polygon([(0, N), *points, (N, N)], fill=(0, 0, 0))
    end = next(i for i, (x, _) in enumerate(points) if x >= 0.845 * N)
    width = int(0.030 * N)
    pen.line(points[: end + 1], fill=line, width=width, joint="curve")
    for x, y in points[: end + 1 : 3]:
        pen.ellipse((x - width / 2, y - width / 2, x + width / 2, y + width / 2), fill=line)
    x, y = points[end]
    glow = Image.new("L", (N, N), 0)
    ImageDraw.Draw(glow).ellipse((x - 0.075 * N, y - 0.075 * N, x + 0.075 * N, y + 0.075 * N), fill=95)
    picture.paste(Image.new("RGB", (N, N), dot), (0, 0), glow.filter(ImageFilter.GaussianBlur(0.006 * N)))
    ImageDraw.Draw(picture).ellipse((x - 0.043 * N, y - 0.043 * N, x + 0.043 * N, y + 0.043 * N), fill=dot)
    picture.resize((SIZE, SIZE), Image.LANCZOS).save(OUT / name)


green = light((6, 96, 44), (24, 196, 86), (150, 255, 185), (3, 40, 20))
draw("icon.png", green, (255, 255, 255), (44, 230, 107))
draw("icon-dark.png", light((4, 60, 28), (15, 150, 66), (90, 235, 140), (0, 10, 5)), (245, 245, 245), (44, 230, 107))
draw("icon-tinted.png", light((60, 60, 60), (130, 130, 130), (215, 215, 215), (18, 18, 18)), (255, 255, 255), (255, 255, 255))
