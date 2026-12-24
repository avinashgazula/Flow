#!/usr/bin/env python3
"""Renders the page backgrounds of every theme but Matinee, which stays plain paper, from the photographs in design/materials.

Usage:  python3 scripts/render-materials.py [--sheet path/to/sheet.png]
Needs Pillow, numpy and scipy, only here.

What it writes, a light and a dark picture for each theme, on the paper colours of testdata/contracts/themes.json:
  Flow/Resources/Assets.xcassets/Material<Theme>.imageset   one picture that fills the screen: leather 2704 pixels wide, for a television,
                                                            and marble 2048 square
  web/src/styles/materials/<theme>-<side>.webp              the same, smaller

Leather comes from the two wide photographs (*-leather-wide.jpg), in one piece on any screen. The square ones are the icons' own.
The photographs are lit unevenly and are far too lively to read on. So only their relief is used, evened out over the picture and laid
on the theme's own colour. And it is measured: the brightest or darkest vein still leaves the theme's small text readable on it, or
nothing is written.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent

TOKENS = {(c["input"]["theme"], c["input"]["side"]): {k: np.array([int(v[i:i + 2], 16) for i in (1, 3, 5)], np.float32) for k, v in c["expected"].items()}
          for c in json.loads((ROOT / "testdata/contracts/themes.json").read_text())["cases"] if c["op"] == "palette"}


def photo(name):
    return np.asarray(Image.open(ROOT / f"design/materials/{name}.jpg").convert("RGB")).astype(np.float32)


def soft(value, sigma):
    return ndimage.gaussian_filter(value, sigma, mode="reflect")


def hide(name):
    """Leather's relief: 0 on the flat, up to 1 on a lit ridge and down to -1 in a crease."""
    # The photograph's outermost rows are darker, as if it were seen from under a frame.
    light = photo(name)[8:-8, 8:-8].mean(axis=2)
    # Without the light that falls off across the hide, but with its broad folds, and the grain as deep in a dark corner as in a bright one.
    relief = light - soft(light, 90)
    relief = relief / (np.sqrt(soft(relief ** 2, 260)) + 1e-3)
    return np.tanh(relief / 2.6)


def around(layer):
    small = np.asarray(Image.fromarray(layer).resize((128, 128), Image.BOX))
    small = soft(ndimage.median_filter(small, 25, mode="reflect"), 6)
    return np.asarray(Image.fromarray(small.astype(np.float32)).resize((2048, 2048), Image.BICUBIC))


def stone(name, sign):
    """Marble as how far each point stands out from the stone around it, 0 to 1, how far its colour does, and the clouds in it."""
    picture = photo(name)
    light = picture.mean(axis=2)
    # The stone is what most of a neighbourhood is, so a broad vein doesn't count as part of it.
    away = (light - around(light)) * sign
    noise = np.median(np.abs(away))
    vein = np.clip(away - noise, 0, None)
    vein = vein / np.percentile(vein, 99.7)
    colour = picture - light[..., None]
    colour = colour - np.dstack([around(colour[..., i]) for i in range(3)])
    clouds = soft(np.clip(away, -4 * noise, 4 * noise), 5)
    # Fine veins are brought up and broad ones held down, short of flat: a vein that is one shade all over looks cut out.
    return vein / (vein + 0.7), colour, clouds / (np.abs(clouds).max() + 1e-6)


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


# How far each picture leaves the theme's paper. Leather: the photograph, whether it is mirrored, the ridges, the creases. Marble: the
# photograph, whether its veins are lighter or darker than the stone, whether it is mirrored, the vein's colour, how much of it, how
# much of the photograph's own colour, and the clouds.
LEATHER = {("blackLeather", "dark"): ("black-leather", False, 38, 24), ("blackLeather", "light"): ("white-leather", True, 9, 26),
           ("whiteLeather", "dark"): ("black-leather", True, 35, 23), ("whiteLeather", "light"): ("white-leather", False, 4, 26),
           ("driveIn", "dark"): ("black-leather", False, 36, 20), ("driveIn", "light"): ("white-leather", False, 5, 26)}
MARBLE = {("blackMarble", "dark"): ("black-marble", 1, False, (206, 214, 226), 0.3, 0.6, 5), ("blackMarble", "light"): ("black-marble", 1, True, (78, 88, 108), 0.36, 0, 4),
          ("whiteMarble", "dark"): ("white-marble", -1, True, (222, 220, 216), 0.18, 0.5, 5), ("whiteMarble", "light"): ("white-marble", -1, False, (96, 96, 98), 0.33, 0.9, 5)}
# The two coloured stones have veins in the theme's own mark.
for theme in ("sherbet", "pistachio"):
    MARBLE[theme, "dark"] = ("black-marble", 1, False, TOKENS[theme, "dark"]["mark"], 0.24, 0, 4)
    MARBLE[theme, "light"] = ("white-marble", -1, False, TOKENS[theme, "light"]["mark"], 0.26, 0, 4)


def main():
    pictures = {}
    hides = {name: hide(f"{name}-wide") for name in ("black-leather", "white-leather")}
    stones = {name: stone(name, sign) for name, sign in (("black-marble", 1), ("white-marble", -1))}
    for key, (name, mirrored, up, down) in LEATHER.items():
        relief = hides[name][:, ::-1] if mirrored else hides[name]
        height = np.where(relief > 0, relief * up, relief * down)[..., None]
        pictures[key] = TOKENS[key]["bg"] + height * (TOKENS[key]["bg"] / TOKENS[key]["bg"].mean())
    for key, (name, _, mirrored, ink, strength, tint, cloud) in MARBLE.items():
        vein, colour, clouds = (layer[:, ::-1] if mirrored else layer for layer in stones[name])
        amount = (vein * strength)[..., None]
        pictures[key] = (TOKENS[key]["bg"] + (clouds * cloud)[..., None]) * (1 - amount) + np.array(ink, np.float32) * amount + colour * tint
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
            entries.append({"idiom": "universal", "filename": f"{file}.jpg", **look})
        (folder / "Contents.json").write_text(json.dumps({"images": entries, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
        web = ROOT / f"web/src/styles/materials/{theme}-{side}.webp"
        web.parent.mkdir(parents=True, exist_ok=True)
        small = image.resize((2048, round(2048 * image.height / image.width)) if (theme, "light") in LEATHER else (1800, 1800), Image.LANCZOS)
        small.save(web, quality=55 if (theme, "light") in LEATHER else 72, method=6)
        print(f"  {theme} {side}: {(folder / f'{side}.jpg').stat().st_size // 1024} KB, {web.stat().st_size // 1024} KB on the web")

    if "--sheet" in sys.argv:
        sheet = Image.new("RGB", (7 * 620, 2 * 1220))
        for i, theme in enumerate(["blackLeather", "whiteLeather", "blackMarble", "whiteMarble", "sherbet", "driveIn", "pistachio"]):
            for j, side in enumerate(["dark", "light"]):
                picture = Image.fromarray(pictures[theme, side].astype(np.uint8))
                # The middle of it, as a phone held upright shows.
                wide = picture.height // 2
                picture = picture.crop(((picture.width - wide) // 2, 0, (picture.width + wide) // 2, picture.height))
                sheet.paste(picture.resize((610, 1210), Image.LANCZOS), (i * 620, j * 1220))
        sheet.save(sys.argv[sys.argv.index("--sheet") + 1])


main()
