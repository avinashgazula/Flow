#!/usr/bin/env python3
"""Builds Marquee's typeface, Bricolage Grotesque (SIL OFL 1.1), from Google Fonts' own file.

The website gets a variable font without the width axis, 400 to 700, split into Latin and Latin Extended so a page only
downloads the accents it shows. The optical-size axis stays: it is what makes a title lively and a caption calm. The names
carry a version because the service worker keeps a font for good under its name: raise VERSION when the files change.

The apps get five fixed cuts (Flow/Resources/Fonts, chosen by Theme.Typeface). SwiftUI scales a named font with Dynamic
Type on its own, which it doesn't do for one built from variation axes, so each optical size the design uses is a font.

Needs fonttools and brotli (python3 -m venv /tmp/fontenv && /tmp/fontenv/bin/pip install fonttools brotli), then from
the repository root: /tmp/fontenv/bin/python scripts/build-fonts.py
"""
import io
import urllib.request
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

VERSION = 1
SOURCE = "https://raw.githubusercontent.com/google/fonts/main/ofl/bricolagegrotesque/"
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "web/public/fonts"
APP = ROOT / "Flow/Resources/Fonts"
# (family, style, optical size, weight): text up to about 20 points, titles from there, and the largest names.
CUTS = [("Bricolage Text", "Regular", 14, 400), ("Bricolage Text", "SemiBold", 14, 600),
        ("Bricolage Title", "SemiBold", 28, 600), ("Bricolage Title", "Bold", 28, 700), ("Bricolage Poster", "Bold", 72, 700)]
# Keep these in step with unicode-range in web/src/styles/fonts.css and web/public/about/site.css.
RANGES = {
    "latin": [*range(0x20, 0x7F), *range(0xA0, 0x100), 0x131, 0x152, 0x153, 0x2BB, 0x2BC, 0x2C6, 0x2DA, 0x2DC,
              *range(0x2000, 0x2070), 0x20AC, 0x2122, *range(0x2190, 0x2194), 0x2212, 0x2215],
    "latin-ext": [*range(0x100, 0x131), *range(0x132, 0x152), *range(0x154, 0x2BB), *range(0x1E00, 0x1F00), *range(0x20A0, 0x20AC),
                  *range(0x20AD, 0x20C1), 0x2113],
}


def fetch(name: str) -> bytes:
    with urllib.request.urlopen(SOURCE + name) as reply:
        return reply.read()


def main() -> None:
    source = fetch("BricolageGrotesque%5Bopsz%2Cwdth%2Cwght%5D.ttf")
    # Saved and read back before it is split: instancing leaves blank glyphs without an entry the subsetter looks for.
    trimmed = io.BytesIO()
    instancer.instantiateVariableFont(TTFont(io.BytesIO(source), recalcTimestamp=False), {"wdth": 100, "wght": (400, 700)}).save(trimmed)
    for name, characters in RANGES.items():
        font = TTFont(io.BytesIO(trimmed.getvalue()), recalcTimestamp=False)
        options = subset.Options(flavor="woff2", layout_features=["*"], hinting=False)
        subsetter = subset.Subsetter(options)
        subsetter.populate(unicodes=characters)
        subsetter.subset(font)
        out = OUT / f"bricolage-grotesque-v{VERSION}-{name}.woff2"
        subset.save_font(font, str(out), options)
        print(out.name, f"{out.stat().st_size / 1024:.0f} KB")
    APP.mkdir(exist_ok=True)
    for family, style, optical, weight in CUTS:
        font = instancer.instantiateVariableFont(TTFont(io.BytesIO(source), recalcTimestamp=False), {"wdth": 100, "wght": weight, "opsz": optical})
        postscript = f"{family.replace(' ', '')}-{style}"
        for record in list(font["name"].names):
            if record.nameID in (3, 16, 17, 21, 22, 25):
                font["name"].removeNames(nameID=record.nameID)
        # Each cut is a family of its own as far as the system is concerned, so none is taken for another's bold.
        for name_id, text in ((1, f"{family} {style}"), (2, "Regular"), (3, postscript), (4, f"{family} {style}"), (6, postscript)):
            font["name"].setName(text, name_id, 3, 1, 0x409)
            font["name"].setName(text, name_id, 1, 0, 0)
        font["OS/2"].usWeightClass = weight
        if "STAT" in font:
            del font["STAT"]
        font.save(APP / f"{postscript}.ttf")
        print(postscript, f"{(APP / f'{postscript}.ttf').stat().st_size / 1024:.0f} KB")
    licence = fetch("OFL.txt")
    for folder in (OUT, APP):
        (folder / "OFL-Bricolage-Grotesque.txt").write_bytes(licence)


if __name__ == "__main__":
    main()
