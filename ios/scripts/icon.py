"""Draws the app icon: a day as a landscape."""
import math, pathlib
from PIL import Image, ImageDraw

SIZE, SCALE = 1024, 3
N = SIZE * SCALE
OUT = pathlib.Path(__file__).parent.parent / "App/Assets.xcassets/AppIcon.appiconset"

def curve(points):
    """Monotone cubic through (x, y) in 0...1, sampled per pixel."""
    xs, ys = zip(*points)
    d = [(ys[i + 1] - ys[i]) / (xs[i + 1] - xs[i]) for i in range(len(xs) - 1)]
    m = [d[0]] + [0 if a * b <= 0 else 2 * a * b / (a + b) for a, b in zip(d, d[1:])] + [d[-1]]
    result, k = [], 0
    for px in range(N + 1):
        x = px / N
        while k < len(d) - 1 and x > xs[k + 1]: k += 1
        h = xs[k + 1] - xs[k]; t = (x - xs[k]) / h
        result.append(ys[k] * (1 + 2 * t) * (1 - t) ** 2 + m[k] * h * t * (1 - t) ** 2 + ys[k + 1] * t * t * (3 - 2 * t) + m[k + 1] * h * t * t * (t - 1))
    return result

FAR = curve([(0, .56), (.24, .43), (.52, .55), (.84, .36), (1, .43)])
MID = curve([(0, .64), (.12, .67), (.38, .53), (.62, .60), (1, .52)])
DAY = curve([(0, .80), (.13, .81), (.26, .795), (.36, .72), (.43, .735), (.55, .60), (.655, .375), (.70, .41), (.80, .655), (.87, .70), (.94, .685), (1, .72)])

def lerp(a, b, t): return tuple(round(x + (y - x) * t) for x, y in zip(a, b))
def rgb(value): return (value >> 16 & 255, value >> 8 & 255, value & 255)

def draw(sky, far, mid, day):
    image = Image.new("RGB", (N, N)); pen = ImageDraw.Draw(image)
    top, middle, horizon = map(rgb, sky)
    for y in range(N):
        t = y / N / .62
        pen.line([(0, y), (N, y)], fill=lerp(top, middle, t / .55) if t < .55 else lerp(middle, horizon, min((t - .55) / .45, 1)))
    for ridge, color in ((FAR, far), (MID, mid), (DAY, day)):
        pen.polygon([(0, N)] + [(x, y * N) for x, y in enumerate(ridge)] + [(N, N)], fill=rgb(color))
    return image.resize((SIZE, SIZE), Image.LANCZOS)

draw((0x5E9FC0, 0x93C3D6, 0xC3DDD8), 0xA3C4C8, 0x5F8F99, 0xF4F6F2).save(OUT / "icon.png")
draw((0x071B26, 0x0F3444, 0x2F7480), 0x24606C, 0x17404C, 0x061017).save(OUT / "icon-dark.png")
draw((0x1C1C1C, 0x303030, 0x565656), 0x6E6E6E, 0x9A9A9A, 0xF0F0F0).convert("L").save(OUT / "icon-tinted.png")
