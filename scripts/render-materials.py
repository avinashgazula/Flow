#!/usr/bin/env python3
"""Renders the page backgrounds of every theme but Matinee, which stays plain paper, from the photographs in design/materials.

Usage:  python3 scripts/render-materials.py [--sheet path/to/sheet.png]
Needs Pillow, numpy and scipy, only here, and macOS's sips, which writes the app's pictures as HEIC: about half the size of a JPEG that looks the same.

What it writes, a light and a dark picture for each theme, on the paper colours of testdata/contracts/themes.json:
  Flow/Resources/Assets.xcassets/Material<Theme>.imageset   one picture that fills the screen, 2704 pixels wide for a television; marble
                                                            is 2048 square
  web/src/styles/materials/<theme>-<side>.webp              the same, smaller

Leather comes from the two wide photographs (*-leather-wide.jpg), in one piece on any screen. The square ones are the icons' own. The four
pastels have two wide photographs each, one for the light side and one for the dark.
The photographs are lit unevenly and are far too lively to read on. So only their relief is used, evened out over the picture and laid
on the theme's own colour; terrazzo and pearl keep a good part of theirs. And it is measured: the brightest or darkest vein still leaves the theme's small text readable on it, or
nothing is written.
"""
import json
import subprocess
import sys
import tempfile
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


def broad(value, sigma):
    """A very wide blur, done small: the same to the eye and a hundred times quicker."""
    small = Image.fromarray(value).resize((value.shape[1] // 8, value.shape[0] // 8), Image.BOX)
    small = soft(np.asarray(small), sigma / 8).astype(np.float32)
    return np.asarray(Image.fromarray(small).resize((value.shape[1], value.shape[0]), Image.BICUBIC))


def bent(value, up, down):
    """Nothing stands out further than `up` or sinks deeper than `down`, however bright or black it was."""
    return np.where(value > 0, up * np.tanh(value / up), down * np.tanh(value / down))


def cloth(picture, paper, up, down):
    """Bouclé or linen: only the weave's relief, as leather's."""
    light = picture.mean(axis=2)
    relief = light - broad(light, 70)
    relief = np.tanh(relief / (np.sqrt(broad(relief ** 2, 220)) + 1e-3) / 2.2)
    return paper + np.where(relief > 0, relief * up, relief * down)[..., None] * (paper / paper.mean())


def terrazzo(picture, paper, up, down):
    """The chips as they stand out from the stone around them, in their own colours."""
    ground = []
    for channel in range(3):
        small = Image.fromarray(picture[..., channel]).resize((picture.shape[1] // 8, picture.shape[0] // 8), Image.BOX)
        small = soft(ndimage.median_filter(np.asarray(small), 25, mode="reflect"), 8).astype(np.float32)
        ground.append(np.asarray(Image.fromarray(small).resize((picture.shape[1], picture.shape[0]), Image.BICUBIC)))
    away = ndimage.gaussian_filter(picture - np.dstack(ground), (0.8, 0.8, 0))
    light = away.mean(axis=2, keepdims=True)
    return paper + bent(light * 0.62, up, down) + (away - light) * 0.78


def pearl(picture, paper, up, down, tint):
    """Mother-of-pearl: its bands and flashes evened out over the picture, and some of its shimmer."""
    light = picture.mean(axis=2)
    bands = light - broad(light, 330)
    bands = bands / (np.sqrt(broad(bands ** 2, 330)) + 4)
    bands = np.where(bands > 0, up * np.tanh(bands * 0.65), down * np.tanh(bands * 0.65))
    colour = picture - picture.mean(axis=2, keepdims=True)
    return paper + bands[..., None] + (colour - colour.mean(axis=(0, 1))) * tint


def luminance(rgb):
    c = rgb / 255
    c = np.where(c <= 0.03928, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)
    return c @ np.array([0.2126, 0.7152, 0.0722])


def check(name, picture, tokens):
    """Every ink the theme sets small, against the picture as the eye blends it."""
    ground = luminance(ndimage.gaussian_filter(picture, (1.5, 1.5, 0)))
    lowest = {}
    for ink in ("fg", "muted", "faint", "mark", "spot"):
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
# The pastels: the photograph, what it is made of, and how far that may lighten and darken the paper.
PASTEL = {("sherbet", "light"): ("pink-boucle", cloth, 11, 30), ("sherbet", "dark"): ("burgundy-boucle", cloth, 22, 14),
          ("lavender", "light"): ("lavender-terrazzo", terrazzo, 12, 30), ("lavender", "dark"): ("plum-terrazzo", terrazzo, 44, 10),
          ("pistachio", "light"): ("sage-linen", cloth, 9, 22), ("pistachio", "dark"): ("forest-linen", cloth, 17, 11),
          ("peach", "light"): ("peach-pearl", pearl, 9, 20, 0.55), ("peach", "dark"): ("dark-pearl", pearl, 30, 12, 0.35)}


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
    for key, (name, lay, *how) in PASTEL.items():
        # The photographs' outermost rows are darker here too.
        pictures[key] = lay(photo(name)[8:-8, 8:-8], TOKENS[key]["bg"], *how)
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
        with tempfile.TemporaryDirectory() as temporary:
            whole = Path(temporary) / "whole.png"
            image.save(whole)
            # The weave of a cloth is fine all over, which costs far more than it shows.
            subprocess.run(["sips", "-s", "format", "heic", "-s", "formatOptions", "50" if (theme, side) in PASTEL else "60",
                            whole, "--out", folder / f"{side}.heic"], check=True, stdout=subprocess.DEVNULL)
        (folder / f"{side}.jpg").unlink(missing_ok=True)
        entries = []
        for file in ("light", "dark"):
            look = {"appearances": [{"appearance": "luminosity", "value": "dark"}]} if file == "dark" else {}
            entries.append({"idiom": "universal", "filename": f"{file}.heic", **look})
        (folder / "Contents.json").write_text(json.dumps({"images": entries, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
        web = ROOT / f"web/src/styles/materials/{theme}-{side}.webp"
        web.parent.mkdir(parents=True, exist_ok=True)
        small = image.resize((1800, 1800) if (theme, side) in MARBLE else (2048, round(2048 * image.height / image.width)), Image.LANCZOS)
        small.save(web, quality=72 if (theme, side) in MARBLE else 55, method=6)
        print(f"  {theme} {side}: {(folder / f'{side}.heic').stat().st_size // 1024} KB, {web.stat().st_size // 1024} KB on the web")

    if "--sheet" in sys.argv:
        sheet = Image.new("RGB", (9 * 620, 2 * 1220))
        for i, theme in enumerate(["blackLeather", "whiteLeather", "blackMarble", "whiteMarble", "sherbet", "lavender", "pistachio", "peach", "driveIn"]):
            for j, side in enumerate(["dark", "light"]):
                picture = Image.fromarray(pictures[theme, side].astype(np.uint8))
                # The middle of it, as a phone held upright shows.
                wide = picture.height // 2
                picture = picture.crop(((picture.width - wide) // 2, 0, (picture.width + wide) // 2, picture.height))
                sheet.paste(picture.resize((610, 1210), Image.LANCZOS), (i * 620, j * 1220))
        sheet.save(sys.argv[sys.argv.index("--sheet") + 1])


main()
