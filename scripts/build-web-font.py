#!/usr/bin/env python3
"""Builds the website's typeface, Bricolage Grotesque (SIL OFL 1.1), from Google Fonts' own file.

The published file also carries a width axis and more weights than the website uses. Without them, and split into Latin
and Latin Extended so a page only downloads the accents it shows, it is a third of the size. The optical-size axis stays:
it is what makes a title lively and a caption calm. The names carry a version because the service worker keeps a font for
good under its name: raise VERSION when the files change.

Needs fonttools and brotli (python3 -m venv /tmp/fontenv && /tmp/fontenv/bin/pip install fonttools brotli), then from
the repository root: /tmp/fontenv/bin/python scripts/build-web-font.py
"""
import io
import urllib.request
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

VERSION = 1
SOURCE = "https://raw.githubusercontent.com/google/fonts/main/ofl/bricolagegrotesque/"
OUT = Path(__file__).resolve().parent.parent / "web/public/fonts"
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
    instancer.instantiateVariableFont(TTFont(io.BytesIO(source)), {"wdth": 100, "wght": (400, 700)}).save(trimmed)
    for name, characters in RANGES.items():
        font = TTFont(io.BytesIO(trimmed.getvalue()))
        options = subset.Options(flavor="woff2", layout_features=["*"], hinting=False)
        subsetter = subset.Subsetter(options)
        subsetter.populate(unicodes=characters)
        subsetter.subset(font)
        out = OUT / f"bricolage-grotesque-v{VERSION}-{name}.woff2"
        subset.save_font(font, str(out), options)
        print(out.name, f"{out.stat().st_size / 1024:.0f} KB")
    (OUT / "OFL-Bricolage-Grotesque.txt").write_bytes(fetch("OFL.txt"))


if __name__ == "__main__":
    main()
