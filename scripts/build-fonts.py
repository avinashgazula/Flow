#!/usr/bin/env python3
"""Builds the typefaces Marquee bundles, from Google Fonts' own files (all SIL OFL 1.1).

The apps get three static cuts of each face (Regular 400, SemiBold 600 and Bold 700, the weights Theme.Typeface asks for:
Bold is for titles), subset to Latin, Latin Extended, Cyrillic, Greek and Vietnamese, with every OpenType feature kept,
in Flow/Resources/Fonts, each with its licence (two ship as published instead: see UNMODIFIED). A face with an optical-size axis is cut at its text size for Regular and
SemiBold and at its display size for Bold, so a title gets the tighter drawing made for large type.

The website takes its files from the @fontsource-variable packages (web/package.json) and only needs one of them fixed:
Schibsted Grotesk also swaps punctuation (. , : ; # %) for wider "tabular" ones under the tnum feature, so a rating read
"8 . 4" and a time "4 : 48" wherever Marquee lines figures up. `tabular_digits_only` keeps tnum for the digits and nothing
else; the fixed woff2 files go to web/src/assets/fonts and the app cuts get the same fix. (Zalando Sans widens the space
the same way, but its licence reserves its name, so it isn't changed: see UNMODIFIED.)

Needs fonttools and brotli (python3 -m venv /tmp/fontenv && /tmp/fontenv/bin/pip install fonttools brotli), then from
the repository root: /tmp/fontenv/bin/python scripts/build-fonts.py
"""
import os
import sys
import urllib.parse
import urllib.request
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

ROOT = Path(__file__).resolve().parent.parent
APP_FONTS = ROOT / "Flow/Resources/Fonts"
WEB_FONTS = ROOT / "web/src/assets/fonts"
WEB_LICENCES = ROOT / "web/public/fonts"
CACHE = Path(os.environ.get("TMPDIR", "/tmp")) / "marquee-fonts"
SOURCE = "https://raw.githubusercontent.com/google/fonts/main/ofl/"

# (PostScript family, Google Fonts folder, variable file, the @fontsource-variable package if the website needs a fixed
# copy, whether tnum must be limited to digits)
FACES = [
    ("Inter", "inter", "Inter[opsz,wght].ttf", None, False),
    ("Geist", "geist", "Geist[wght].ttf", None, False),
    ("Manrope", "manrope", "Manrope[wght].ttf", None, False),
    ("Archivo", "archivo", "Archivo[wdth,wght].ttf", None, False),
    ("Onest", "onest", "Onest[wght].ttf", None, False),
    ("HostGrotesk", "hostgrotesk", "HostGrotesk[wght].ttf", None, False),
    ("TikTokSans", "tiktoksans", "TikTokSans[opsz,slnt,wdth,wght].ttf", "tiktok-sans", False),
    ("AtkinsonHyperlegibleNext", "atkinsonhyperlegiblenext", "AtkinsonHyperlegibleNext[wght].ttf", None, False),
    ("SpecialGothic", "specialgothic", "SpecialGothic[wdth,wght].ttf", None, False),
    ("MonaSans", "monasans", "MonaSans[wdth,wght].ttf", None, False),
    ("FamiljenGrotesk", "familjengrotesk", "FamiljenGrotesk[wght].ttf", None, False),
    ("SchibstedGrotesk", "schibstedgrotesk", "SchibstedGrotesk[wght].ttf", "schibsted-grotesk", True),
    ("ZalandoSans", "zalandosans", "ZalandoSans[wdth,wght].ttf", None, False),
]
# Faces whose licence reserves their name (Mona Sans: "Mona"; Zalando Sans: "Zalando"). A cut, a subset or a fix would be
# a Modified Version, which may not carry that name, so these ship as Google Fonts published them: the variable file,
# untouched, as <family>-Variable.ttf, and the apps set its weight through the wght axis (Theme.Face). The website serves
# the @fontsource files as published for the same reason.
UNMODIFIED = {"MonaSans", "ZalandoSans"}
WEIGHTS = [("Regular", 400), ("SemiBold", 600), ("Bold", 700)]
# Latin, Latin Extended (A, B, Additional), Vietnamese, Greek, Cyrillic, and the punctuation, currency and symbols
# Marquee shows. A face that lacks a script simply has none of it.
UNICODES = [*range(0x20, 0x7F), *range(0xA0, 0x250), *range(0x250, 0x2B0), *range(0x2B0, 0x370), *range(0x370, 0x400),
            *range(0x400, 0x530), *range(0x1E00, 0x1F00), *range(0x1F00, 0x2000), *range(0x2000, 0x2070),
            *range(0x20A0, 0x20C1), 0x2116, 0x2122, 0x2190, 0x2191, 0x2192, 0x2193, 0x2212, 0x2215, 0x25CF, 0xFFFD]


def fetch(folder: str, name: str) -> Path:
    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / f"{folder}-{name}"
    if not path.exists():
        urllib.request.urlretrieve(SOURCE + folder + "/" + urllib.parse.quote(name), path)
    return path


def tabular_digits_only(font: TTFont) -> None:
    """Limits every tnum substitution to the digits 0 to 9, so tabular figures never widen punctuation or the space."""
    if "GSUB" not in font:
        return
    cmap = font.getBestCmap()
    digits = {cmap[c] for c in range(0x30, 0x3A) if c in cmap}
    table = font["GSUB"].table
    lookups = {i for record in table.FeatureList.FeatureRecord if record.FeatureTag == "tnum"
               for i in record.Feature.LookupListIndex}
    for i in lookups:
        for sub in table.LookupList.Lookup[i].SubTable:
            sub = getattr(sub, "ExtSubTable", sub)
            if getattr(sub, "mapping", None) is not None:
                sub.mapping = {k: v for k, v in sub.mapping.items() if k in digits}


def repair_stat(font: TTFont) -> None:
    """Gives every name the STAT table points at a record, from the style name. TikTok Sans's web files point at name 17,
    which they don't carry, and Firefox throws the table away with an error in the console; a cut renamed here drops
    name 17 too."""
    if "STAT" not in font:
        return
    stat = font["STAT"].table
    ids = set()
    if stat.DesignAxisRecord:
        ids |= {a.AxisNameID for a in stat.DesignAxisRecord.Axis}
    if stat.AxisValueArray:
        ids |= {v.ValueNameID for v in stat.AxisValueArray.AxisValue}
    if getattr(stat, "ElidedFallbackNameID", None):
        ids.add(stat.ElidedFallbackNameID)
    name = font["name"]
    have = {n.nameID for n in name.names}
    style = name.getDebugName(2) or "Regular"
    for nid in sorted(ids - have):
        name.setName(style, nid, 3, 1, 0x409)


def rename(font: TTFont, family: str, style: str) -> None:
    """One family per face with three styles, under names the apps ask for (`<Family>-<Style>`)."""
    name = font["name"]
    pretty = name.getDebugName(16) or name.getDebugName(1) or family
    for nid in (16, 17, 21, 22, 25):
        name.removeNames(nameID=nid)
    shown = style
    for nid, text in ((1, f"{pretty} {shown}" if style == "SemiBold" else pretty), (2, "Regular" if style == "SemiBold" else style),
                      (4, f"{pretty} {shown}"), (6, f"{family}-{style}"), (3, f"{family}-{style};Marquee")):
        name.setName(text, nid, 3, 1, 0x409)
        name.setName(text, nid, 1, 0, 0)
    font["OS/2"].usWeightClass = dict(WEIGHTS)[style]


def app_cuts(family: str, folder: str, file: str, fix: bool) -> None:
    source = fetch(folder, file)
    licence = fetch(folder, "OFL.txt")
    APP_FONTS.mkdir(parents=True, exist_ok=True)
    if family in UNMODIFIED:
        out = APP_FONTS / f"{family}-Variable.ttf"
        out.write_bytes(source.read_bytes())
        (APP_FONTS / f"OFL-{family}.txt").write_bytes(licence.read_bytes())
        print(f"{out.relative_to(ROOT)}  {out.stat().st_size // 1024} KB, as published")
        return
    for style, weight in WEIGHTS:
        font = TTFont(source, recalcTimestamp=False)
        axes = {a.axisTag: a for a in font["fvar"].axes}
        pins = {"wght": max(axes["wght"].minValue, min(weight, axes["wght"].maxValue))}
        if "wdth" in axes: pins["wdth"] = 100
        if "slnt" in axes: pins["slnt"] = 0
        if "opsz" in axes: pins["opsz"] = axes["opsz"].maxValue if style == "Bold" else axes["opsz"].minValue
        font = instancer.instantiateVariableFont(font, pins)
        if fix: tabular_digits_only(font)
        options = subset.Options()
        options.layout_features = ["*"]
        options.name_IDs = ["*"]
        options.name_languages = ["*"]
        options.notdef_outline = True
        options.glyph_names = False
        sub = subset.Subsetter(options)
        sub.populate(unicodes=UNICODES)
        sub.subset(font)
        rename(font, family, style)
        repair_stat(font)
        out = APP_FONTS / f"{family}-{style}.ttf"
        font.save(out)
        print(f"{out.relative_to(ROOT)}  {out.stat().st_size // 1024} KB")
    (APP_FONTS / f"OFL-{family}.txt").write_bytes(licence.read_bytes())


def web_fixes(package: str, tabular: bool) -> None:
    files = ROOT / "web/node_modules/@fontsource-variable" / package / "files"
    WEB_FONTS.mkdir(parents=True, exist_ok=True)
    for path in sorted(files.glob(f"{package}-*-wght-normal.woff2")):
        font = TTFont(path, recalcTimestamp=False)
        if tabular: tabular_digits_only(font)
        repair_stat(font)
        font.flavor = "woff2"
        out = WEB_FONTS / path.name
        font.save(out)
        print(f"{out.relative_to(ROOT)}  {out.stat().st_size // 1024} KB")


def main() -> None:
    for family, folder, file, package, fix in FACES:
        app_cuts(family, folder, file, fix)
        licence = fetch(folder, "OFL.txt")
        WEB_LICENCES.mkdir(parents=True, exist_ok=True)
        names = TTFont(fetch(folder, file))["name"]
        pretty = (names.getDebugName(16) or names.getDebugName(1)).replace(" ", "-")
        (WEB_LICENCES / f"OFL-{pretty}.txt").write_bytes(licence.read_bytes())
        if package:
            web_fixes(package, fix)


if __name__ == "__main__":
    sys.exit(main())
