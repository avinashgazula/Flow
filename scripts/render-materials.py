#!/usr/bin/env python3
"""Renders the page backgrounds of the four material themes: leather grain grown from the app icon's picture, and marble.

Usage:  python3 scripts/render-materials.py [--sheet path/to/sheet.png]
Needs Pillow, numpy and scipy, only here.

What it writes, a light and a dark picture for each theme, in the colours of testdata/contracts/themes.json:
  Flow/Resources/Assets.xcassets/Material<Theme>.imageset   leather as a tile of 1024 pixels, drawn at 512 points; marble as one
                                                            picture of 2048 that fills the screen
  web/public/materials/<theme>-<side>.webp                  the same, smaller

They are quiet on purpose, and measured: the darkest or lightest vein still leaves the theme's small text readable on it, or
nothing is written.
"""
import importlib.util
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("icons", ROOT / "scripts/render-icons.py")
icons = importlib.util.module_from_spec(spec)
spec.loader.exec_module(icons)

TOKENS = {(c["input"]["theme"], c["input"]["side"]): {k: np.array([int(v[i:i + 2], 16) for i in (1, 3, 5)], np.float32) for k, v in c["expected"].items()}
          for c in json.loads((ROOT / "testdata/contracts/themes.json").read_text())["cases"] if c["op"] == "palette"}


def seamless(tile, over):
    """The picture `over` smaller each way, its edges joined along the line where the two differ least."""
    for _ in range(2):
        n = tile.shape[1] - over
        left, right = tile[:, :over], tile[:, n:]
        cost = (left - right) ** 2
        for i in range(1, len(cost)):
            cost[i] += ndimage.minimum_filter1d(cost[i - 1], 3, mode="nearest")
        x = int(cost[-1].argmin())
        path = [x]
        for i in range(len(cost) - 2, -1, -1):
            low = max(0, x - 1)
            x = low + int(cost[i, low:x + 2].argmin())
            path.append(x)
        keep = (np.arange(over)[None, :] >= np.array(path[::-1])[:, None]).astype(np.float32)
        keep = ndimage.gaussian_filter1d(keep, 1.2, axis=1)
        out = tile[:, :n].copy()
        out[:, :over] = left * keep + right * (1 - keep)
        tile = out.T
    return tile


def grain():
    """Leather's relief as a tile: 0 on the flat, up to 1 on a ridge and down to -1 in a crease."""
    size, over = 1024, 96
    relief = icons.leather(size + over, size + over, grain=1.35).mean(axis=2)
    relief = seamless(relief, over)
    # Patches of lighter and darker hide would show as a pattern once the tile repeats.
    padded = np.pad(relief, 128, mode="wrap")
    relief = relief - ndimage.gaussian_filter(padded, 24)[128:-128, 128:-128]
    return np.clip(relief / np.percentile(np.abs(relief), 99.5), -1, 1)


def noise(size, scale, seed, octaves=5):
    """Smooth noise about 0, `scale` the width of its largest shapes in pixels."""
    pick = np.random.default_rng(seed)
    out = np.zeros((size, size), np.float32)
    for octave in range(octaves):
        cells = max(2, round(size / (scale / 2 ** octave))) + 3
        layer = ndimage.zoom(pick.normal(size=(cells, cells)).astype(np.float32), size / (cells - 3), order=3)[:size, :size]
        out += layer / 2 ** octave
    return out / out.std()


def crack(pick, start, heading, length, rough):
    """A crack as points a few pixels apart: it keeps its heading, wandering a little and kinking now and then."""
    points, heading_now = [np.array(start, np.float32)], heading
    for _ in range(int(length / 7)):
        heading_now += pick.normal(0, rough) + (heading - heading_now) * 0.09
        if pick.random() < 0.035:
            heading_now += pick.normal(0, rough * 5)
        points.append(points[-1] + 7 * np.array([np.cos(heading_now), np.sin(heading_now)], np.float32))
    return np.array(points)


def drawn(size, cracks):
    """Cracks as a picture, 0 to 1. Each is (points, width, strength); it thins to nothing at its end, and swells on the way."""
    scale = 2
    pick = np.random.default_rng(3)
    layers = np.zeros((size, size), np.float32)
    # The strong ones last, over the rest.
    for points, width, strength in sorted(cracks, key=lambda c: c[2]):
        image = Image.new("L", (size * scale, size * scale))
        pen = ImageDraw.Draw(image)
        swell = ndimage.gaussian_filter1d(pick.normal(size=len(points)), 5, mode="nearest")
        swell = 1 + 0.9 * swell / (np.abs(swell).max() + 1e-6)
        fade = ndimage.gaussian_filter1d(pick.normal(size=len(points)), 9, mode="nearest")
        fade = np.clip(0.72 + 0.5 * fade / (np.abs(fade).max() + 1e-6), 0.12, 1)
        for i in range(len(points) - 1):
            taper = min(1, (len(points) - i) / (len(points) * 0.45))
            w = max(1, width * swell[i] * taper * scale)
            a, b = points[i] * scale, points[i + 1] * scale
            shade = int(255 * strength * fade[i] * (0.35 + 0.65 * taper))
            pen.line([tuple(a), tuple(b)], fill=shade, width=round(w))
            if w > 3:
                pen.ellipse([b[0] - w / 2, b[1] - w / 2, b[0] + w / 2, b[1] + w / 2], fill=shade)
        small = np.asarray(image.resize((size, size), Image.BOX)).astype(np.float32) / 255
        layers = np.maximum(layers, small)
    return layers


def forked(pick, start, heading, length, rough, width, strength, depth):
    """A crack and those that leave it, each shorter, finer and fainter than the one it came from."""
    points = crack(pick, start, heading, length, rough)
    out = [(points, width, strength)]
    if depth:
        for _ in range(pick.integers(2, 5)):
            at = points[int(len(points) * pick.uniform(0.08, 0.85))]
            aside = heading + pick.choice([-1, 1]) * pick.uniform(0.35, 1.0)
            out += forked(pick, at, aside, length * pick.uniform(0.25, 0.6), rough * 1.2, width * 0.5, strength * pick.uniform(0.5, 0.8), depth - 1)
    return out


def black_marble():
    """Dark stone, as on the icon: a few bright cracks that fork, long hairlines across them, and specks."""
    size = 2048
    pick = np.random.default_rng(21)
    cracks = []
    # Set by hand, so that a phone (the middle of the picture) and a wide screen (a band across it) both show some, and neither a cage.
    for start, heading, length, width, strength in [((700, -20), 1.15, 1150, 5.5, 1), ((1500, 380), 2.45, 900, 4, 0.8), ((520, 1240), 0.62, 1100, 4.5, 0.9),
                                                    ((1330, 2070), -1.95, 760, 5, 0.95), ((-20, 700), 0.35, 760, 4, 0.8), ((2070, 1180), 2.75, 700, 4.5, 0.85)]:
        cracks += forked(pick, start, heading, length, 0.09, width, strength, 2)
    for _ in range(34):
        cracks.append((crack(pick, pick.uniform(0, size, 2), pick.choice([0.5, 1.2, 2.5]) + pick.normal(0, 0.3), pick.uniform(300, 1200), 0.02), 1, pick.uniform(0.18, 0.4)))
    stone = drawn(size, cracks)
    specks = np.zeros((size, size), np.float32)
    for _ in range(620):
        y, x = pick.integers(0, size, 2)
        specks[y, x] = pick.uniform(0.3, 1) ** 2 * 9
    specks = np.clip(ndimage.gaussian_filter(specks, 1.0) * (noise(size, 500, 5, 2) > -0.2), 0, 0.5)
    halo = ndimage.gaussian_filter(stone, 14)
    return np.clip(np.maximum(stone, specks) + 0.8 * halo, 0, 1), np.zeros((size, size), np.float32), np.clip(noise(size, 700, 80, 5) / 2.5, -1, 1)


def white_marble():
    """Pale stone, as on the icon: soft veins in clusters, some grey and some tan, with the stone clouded around them."""
    size = 2048
    pick = np.random.default_rng(8)

    def veins(starts, seed):
        cracks = []
        for start, heading, length, strength in starts:
            cracks += forked(pick, start, heading, length, 0.24, 5, strength, 3)
        sharp = drawn(size, cracks)
        patchy = np.clip(0.6 + 0.6 * noise(size, 260, seed, 3), 0.1, 1)
        return np.clip((0.8 * ndimage.gaussian_filter(sharp, 1.6) + 1.5 * ndimage.gaussian_filter(sharp, 8) + 2.2 * ndimage.gaussian_filter(sharp, 34)) * patchy, 0, 1)

    grey = veins([((620, 60), 1.0, 1000, 0.95), ((1450, 900), 2.2, 900, 0.9), ((420, 1500), 0.3, 900, 0.8), ((1700, 200), 2.0, 700, 0.7), ((200, 500), 0.8, 700, 0.7)], 31)
    tan = veins([((1180, 300), 1.9, 850, 0.95), ((780, 1250), 0.9, 800, 0.9), ((1750, 1450), 2.6, 800, 0.8), ((150, 1100), 0.6, 600, 0.7)], 33)
    return grey, tan, np.clip(noise(size, 600, 90, 5) / 2.5, -1, 1)


def luminance(rgb):
    c = rgb / 255
    c = np.where(c <= 0.03928, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)
    return c @ np.array([0.2126, 0.7152, 0.0722])


def check(name, picture, tokens):
    """Every ink the theme sets small, against the picture as the eye blends it."""
    ground = luminance(ndimage.gaussian_filter(picture, (1.5, 1.5, 0)))
    lowest = {}
    for ink in ("fg", "muted", "faint", "mark"):
        value = luminance(tokens[ink])
        ratio = (np.maximum(value, ground) + 0.05) / (np.minimum(value, ground) + 0.05)
        lowest[ink] = (float(ratio.min()), float(np.percentile(ratio, 1)))
        if lowest[ink][1] < 4.5 or lowest[ink][0] < (4.5 if ink == "fg" else 3.6):
            sys.exit(f"{name}: {ink} is {lowest[ink][0]:.2f} at worst and {lowest[ink][1]:.2f} on 99% of it")
    print(f"  {name}: " + ", ".join(f"{k} {v[0]:.1f}/{v[1]:.1f}" for k, v in lowest.items()))


# How far each picture leaves the theme's paper. Leather: the ridges, the creases. Marble: the vein's colour and how much of it, a second
# vein's, and the clouds.
LEATHER = {("blackLeather", "dark"): (24, 17), ("blackLeather", "light"): (9, 26), ("whiteLeather", "dark"): (22, 16), ("whiteLeather", "light"): (6, 25)}
MARBLE = {("blackMarble", "dark"): ((206, 214, 230), 0.21, (0, 0, 0), 0, 6), ("blackMarble", "light"): ((74, 90, 124), 0.27, (0, 0, 0), 0, 5),
          ("whiteMarble", "dark"): ((214, 214, 214), 0.115, (226, 160, 128), 0.14, 6), ("whiteMarble", "light"): ((92, 94, 100), 0.23, (176, 118, 84), 0.26, 9)}


def main():
    pictures = {}
    relief = grain()
    for key, (up, down) in LEATHER.items():
        height = np.where(relief > 0, relief * up, relief * down)[..., None]
        pictures[key] = TOKENS[key]["bg"] + height * (TOKENS[key]["bg"] / TOKENS[key]["bg"].mean())
    stones = {"blackMarble": black_marble(), "whiteMarble": white_marble()}
    for key, (colour, strength, second, share, cloud) in MARBLE.items():
        vein, other, clouds = stones[key[0]]
        picture = TOKENS[key]["bg"] + (clouds * cloud)[..., None]
        for amount, ink in ((vein * strength, colour), (other * share, second)):
            picture = picture * (1 - amount[..., None]) + np.array(ink, np.float32) * amount[..., None]
        pictures[key] = picture
    pictures = {k: v.clip(0, 255) for k, v in pictures.items()}
    for (theme, side), picture in pictures.items():
        check(f"{theme} {side}", picture, TOKENS[theme, side])

    pick = np.random.default_rng(1)
    for (theme, side), picture in pictures.items():
        # Half a step of noise, or the clouds show as bands.
        image = Image.fromarray((picture + pick.uniform(-0.5, 0.5, picture.shape)).round().clip(0, 255).astype(np.uint8))
        name = "Material" + theme[0].upper() + theme[1:]
        folder = ROOT / f"Flow/Resources/Assets.xcassets/{name}.imageset"
        folder.mkdir(parents=True, exist_ok=True)
        image.save(folder / f"{side}.jpg", quality=88, subsampling=0, optimize=True)
        entries = []
        for file in ("light", "dark"):
            look = {"appearances": [{"appearance": "luminosity", "value": "dark"}]} if file == "dark" else {}
            if "Leather" in theme:
                # Half the size in points on a phone, a tablet and a Mac; twice that on a television, to be seen from the sofa.
                entries += [{"idiom": "universal", "scale": "2x", "filename": f"{file}.jpg", **look}, {"idiom": "tv", "scale": "1x", "filename": f"{file}.jpg", **look}]
            else:
                entries.append({"idiom": "universal", "filename": f"{file}.jpg", **look})
        (folder / "Contents.json").write_text(json.dumps({"images": entries, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
        web = ROOT / f"web/public/materials/{theme}-{side}.webp"
        web.parent.mkdir(parents=True, exist_ok=True)
        small = image if "Leather" in theme else image.resize((1600, 1600), Image.LANCZOS)
        small.save(web, quality=72, method=6)
        print(f"  {theme} {side}: {(folder / f'{side}.jpg').stat().st_size // 1024} KB, {web.stat().st_size // 1024} KB on the web")

    if "--sheet" in sys.argv:
        sheet = Image.new("RGB", (4 * 620, 2 * 1220))
        for i, theme in enumerate(["blackLeather", "whiteLeather", "blackMarble", "whiteMarble"]):
            for j, side in enumerate(["dark", "light"]):
                picture = Image.fromarray(pictures[theme, side].astype(np.uint8))
                if "Leather" in theme:
                    tiled = Image.new("RGB", (2048, 2048))
                    for x in (0, 1024):
                        for y in (0, 1024):
                            tiled.paste(picture, (x, y))
                    picture = tiled.crop((0, 0, 900, 1800))
                else:
                    picture = picture.crop((512, 0, 1536, 2048))
                sheet.paste(picture.resize((610, 1210), Image.LANCZOS), (i * 620, j * 1220))
        sheet.save(sys.argv[sys.argv.index("--sheet") + 1])


main()
