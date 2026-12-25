#!/usr/bin/env python3
"""Renders every icon Marquee ships from pictures of a cinema ticket. design/icon/tickets.jpg has it on black leather, white leather, black
marble and white marble, as the icon of a phone. ticket-cream.jpg and ticket-black.jpg are the ticket by itself, on green to be cut out, and
the materials by themselves are in design/materials: the four pastel icons are the cream ticket laid on theirs. banner.jpg is the wide picture for Apple TV's Top Shelf.

Usage:  python3 scripts/render-icons.py [--sheet path/to/contact-sheet.png] [--store]
--store writes the iPhone icons in full detail, for a build that goes to the App Store, which shows them at 1024.
Needs Pillow, numpy and scipy, only here; nothing about them is a dependency of the app or the site.

What it writes (the file names and pixel sizes the catalogs already name, so every Contents.json stays valid):
  Flow/Resources/Assets.xcassets
    AppIcon.appiconset             Black Leather, the default: full bleed and square without alpha, because iOS cuts the corners
                                   itself; the same picture for the dark appearance, or iOS would darken it on its own; a
                                   grayscale one for tinted. The Mac sizes are drawn as macOS wants them: a rounded body of
                                   824 on a canvas of 1024 with a soft shadow.
    AppIcon-Light, -BlackMarble, -WhiteMarble, -Sherbet, -Lavender, -Pistachio, -Peach   the alternate icons (`-Light`, White
                                   Leather, kept the name it had)
    IconPreview*.imageset          the same eight, small, for Settings: an app can't load its own icons as images
    App Icon & Top Shelf Image.brandassets   Apple TV: the material at the back, the ticket's shadow, then the ticket in front, so parallax
                                   lifts it off. The Top Shelf pictures are the whole banner, its leather carried on to the sides.
    App Icon <material>.imagestack Apple TV's seven alternate icons, in the same layers
  web/public                       icon-180/192/512 (Black Leather) and the maskable 192/512. icon.svg, the tab's icon, is the ticket's
                                   outline and drawn by hand, as is the logo (web/src/components/Logo.tsx): a photograph is mud at 16 pixels.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Flow/Resources/Assets.xcassets"
BRAND = CATALOG / "App Icon & Top Shelf Image.brandassets"
WEB = ROOT / "web/public"
BANNER = np.asarray(Image.open(ROOT / "design/icon/banner.jpg").convert("RGB")).astype(np.float32)
MATERIALS = {name: np.asarray(Image.open(ROOT / f"design/materials/{name}.jpg").convert("RGB")).astype(np.float32)
             for name in ("black-leather", "white-leather", "black-marble", "white-marble", "pink-boucle", "lavender-terrazzo", "sage-linen", "peach-pearl")}
# The pastel icons: the material, its colour out of the light and in the beam, and how much of the photograph's height one shows.
PASTELS = {"Sherbet": ("pink-boucle", (222, 176, 174), (247, 211, 206), 640), "Lavender": ("lavender-terrazzo", (172, 158, 192), (208, 194, 226), 900),
           "Pistachio": ("sage-linen", (172, 188, 166), (207, 219, 198), 640), "Peach": ("peach-pearl", (232, 205, 182), (253, 233, 214), 1300)}
PICTURE = np.asarray(Image.open(ROOT / "design/icon/tickets.jpg").convert("RGB")).astype(np.float32)

# Where the white leather one sits in the picture, and how far apart the four are. They are the same shape.
STEP_X, STEP_Y = 757, 751


def body():
    """The rounded square's own pixels and its box, read from the white leather one: it stands out from the dark ground."""
    left, top, size = 905, 153, 676
    light = PICTURE[top:top + size, left:left + size].mean(axis=2) > 75
    light = ndimage.binary_fill_holes(ndimage.binary_opening(light, iterations=2))
    labels, _ = ndimage.label(light)
    light = labels == np.bincount(labels.ravel())[1:].argmax() + 1
    rows, columns = np.where(light.any(axis=1))[0], np.where(light.any(axis=0))[0]
    box = (left + columns[0], top + rows[0], left + columns[-1] + 1, top + rows[-1] + 1)
    return light[rows[0]:rows[-1] + 1, columns[0]:columns[-1] + 1], box


def squared(column, row, size=1024):
    """One of the four as a full square. The picture's corners are rounder than the systems' own, so what lies outside them is
    carried on from the nearest point just inside the edge, softened so that it doesn't run out in streaks."""
    mask, (x0, y0, x1, y1) = body()
    x0, x1 = x0 - (1 - column) * STEP_X, x1 - (1 - column) * STEP_X
    y0, y1 = y0 + row * STEP_Y, y1 + row * STEP_Y
    art = PICTURE[y0:y1, x0:x1].copy()
    inside = ndimage.binary_erosion(np.pad(mask, 1), iterations=4)[1:-1, 1:-1]
    _, (near_y, near_x) = ndimage.distance_transform_edt(~inside, return_indices=True)
    art = art[near_y, near_x]
    soft = np.dstack([ndimage.gaussian_filter(art[..., c], 9) for c in range(3)])
    outside = np.clip((ndimage.distance_transform_edt(~inside) - 3) / 6, 0, 1)[..., None]
    art = art * (1 - outside) + soft * outside
    return Image.fromarray(art.clip(0, 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)


def squircle(size, fill):
    """The systems' rounded square as a mask, `fill` of the canvas wide."""
    scale = 4 if size <= 512 else 2
    axis = (np.arange(size * scale) + 0.5) / (size * scale) * 2 - 1
    x, y = np.meshgrid(np.abs(axis) / fill, np.abs(axis) / fill)
    return Image.fromarray(((x ** 5 + y ** 5 <= 1) * 255).astype(np.uint8)).resize((size, size), Image.LANCZOS)


def mac(art, size):
    """An 824 body on a 1024 canvas with a soft shadow, transparent around it."""
    full = 1024
    mask = squircle(full, 824 / 1024)
    shadow = Image.new("L", (full, full))
    shadow.paste(mask, (0, 14))
    shadow = shadow.filter(ImageFilter.GaussianBlur(16)).point(lambda v: int(v * 0.5))
    canvas = Image.new("RGBA", (full, full))
    canvas.putalpha(shadow)
    drawn = Image.new("RGBA", (full, full))
    drawn.paste(art.resize((824, 824), Image.LANCZOS), (100, 100))
    drawn.putalpha(mask)
    return Image.alpha_composite(canvas, drawn).resize((size, size), Image.LANCZOS)


def ticket(colour):
    """A ticket cut out of its green, holes and notches included, as large as it is in the picture."""
    art = np.asarray(Image.open(ROOT / f"design/icon/ticket-{colour}.jpg").convert("RGB")).astype(np.float32)
    green = art[..., 1] - np.maximum(art[..., 0], art[..., 2])
    alpha = 1 - np.clip((green - 25) / 130, 0, 1)
    # At the very edge the paper has green in it, so its colour there is the nearest clean paper's.
    solid = ndimage.binary_erosion(green < 12, iterations=3)
    _, (near_y, near_x) = ndimage.distance_transform_edt(~solid, return_indices=True)
    paper = np.where(solid[..., None], art, art[near_y, near_x])
    cut = Image.fromarray(np.dstack([paper, alpha * 255]).clip(0, 255).astype(np.uint8), "RGBA")
    return cut.crop(cut.getchannel("A").point(lambda v: 255 if v > 40 else 0).getbbox())


def sized(cut, width):
    return cut.resize((width, round(width * cut.height / cut.width)), Image.LANCZOS)


def material(name, width, height, grain=1.0):
    """The middle of a material, about 1 all over: the photograph with its light taken out. `grain` is how many pixels one of its becomes."""
    whole = MATERIALS[name]
    w, h = round(width / grain), round(height / grain)
    y0, x0 = (whole.shape[0] - h) // 2, (whole.shape[1] - w) // 2
    tone = ndimage.gaussian_filter(whole.mean(axis=2), 60 if "leather" in name or "boucle" in name or "linen" in name else 200)
    flat = (whole / tone[..., None])[y0:y0 + h, x0:x0 + w]
    if name in {kind for kind, *_ in PASTELS.values()}:
        # The pastels are named by the shade they end up with, so the photograph's own colour mustn't be counted a second time.
        flat = flat / flat.mean(axis=(0, 1))
    planes = [np.asarray(Image.fromarray(flat[..., c]).resize((width, height), Image.LANCZOS)) for c in range(3)]
    return np.dstack(planes)


def shelf(width, height):
    """The whole banner, which is not as wide as the shelf: the leather goes on at both sides as its own mirror image."""
    full = BANNER.copy()
    # A bright speck of dust on the leather, a star on a television.
    full[282:308, 2096:2124] = ndimage.median_filter(full[282:308, 2096:2124], (9, 9, 1))
    more = max(0, round(full.shape[0] * width / height) - full.shape[1])
    full = np.pad(full, ((0, 0), (more // 2, more - more // 2), (0, 0)), mode="symmetric")
    return Image.fromarray(full.astype(np.uint8)).resize((width, height), Image.LANCZOS)


def light(width, height, shade, lit):
    """The beam across the picture: a soft-edged band from lower left to upper right."""
    x, y = np.meshgrid(np.arange(width) / height, np.arange(height) / height)
    across = (x - width / height / 2) * 0.72 + (y - 0.5) * 0.69
    band = 1 / (1 + np.exp(-(across + 0.17) / 0.028)) * (1 / (1 + np.exp((across - 0.14) / 0.028)))
    fade = np.clip(1.15 - 0.5 * np.abs(y - 0.35), 0, 1)
    band = (band * fade)[..., None]
    return np.array(shade, np.float32) * (1 - band) + np.array(lit, np.float32) * band


def shadow(width, height, front, place, blur, drop, strength):
    alpha = Image.new("L", (width, height))
    alpha.paste(front.getchannel("A"), (place[0], place[1] + drop))
    out = Image.new("RGBA", (width, height))
    out.putalpha(alpha.filter(ImageFilter.GaussianBlur(blur)).point(lambda v: int(v * strength)))
    return out


def pastel(name, front, size=1024):
    """An icon made of its parts: the ticket as large on it as on the four photographed ones, lying in the same light."""
    kind, shade, lit, show = PASTELS[name]
    ground = material(kind, size, size, grain=size / show) * light(size, size, shade, lit)
    canvas = Image.fromarray(ground.clip(0, 255).astype(np.uint8)).convert("RGBA")
    front = sized(front, round(size * 0.80))
    place = ((size - front.width) // 2, (size - front.height) // 2)
    canvas.alpha_composite(shadow(size, size, front, place, size * 0.016, round(size * 0.018), 0.45))
    canvas.alpha_composite(front, place)
    return canvas.convert("RGB")


def save(image, path, **options):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, optimize=True, **options)
    print(f"  {path.relative_to(ROOT)}  {image.width}x{image.height}")


def phone(art):
    """An iPhone icon as the catalog takes it. Xcode puts the whole 1024 picture into the app, uncompressed but for lzfse, which
    makes nothing of leather: eight of them were 37 MB. No device shows one larger than 192 pixels, so each pixel here stands
    for four and the last two bits go, which leaves a fifth of that and nothing to see."""
    if "--store" in sys.argv:
        return art
    small = art.resize((512, 512), Image.LANCZOS).point(lambda value: min(255, (value & 0xFC) + 2))
    return small.resize((1024, 1024), Image.NEAREST)


def layered(folder):
    """The catalog's own files for a new image stack."""
    def note(path, **content):
        path.write_text(json.dumps({**content, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    note(folder / "Contents.json", layers=[{"filename": f"{part}.imagestacklayer"} for part in ("Front", "Middle", "Back")])
    for part in ("Front", "Middle", "Back"):
        note(folder / f"{part}.imagestacklayer/Contents.json")
        note(folder / f"{part}.imagestacklayer/Content.imageset/Contents.json",
             images=[{"idiom": "tv", "filename": f"{part.lower()}@{scale}x.png", "scale": f"{scale}x"} for scale in (1, 2)])


def listed(folder):
    """The catalog's own file for a new icon or preview."""
    folder.mkdir(parents=True, exist_ok=True)
    images = [{"filename": "icon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}] if folder.suffix == ".appiconset" \
        else [{"filename": "icon.png", "idiom": "universal"}, {"filename": "icon-tv.png", "idiom": "tv"}]
    (folder / "Contents.json").write_text(json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")


def main():
    tickets = {colour: ticket(colour) for colour in ("cream", "black")}
    icons = {"BlackLeather": squared(0, 0), "WhiteLeather": squared(1, 0), "BlackMarble": squared(0, 1), "WhiteMarble": squared(1, 1)}
    icons.update({name: pastel(name, tickets["cream"]) for name in PASTELS})
    default = icons["BlackLeather"]

    save(phone(default), CATALOG / "AppIcon.appiconset/icon-1024.png")
    save(phone(default), CATALOG / "AppIcon.appiconset/icon-1024-dark.png")
    save(phone(default.convert("L").convert("RGB")), CATALOG / "AppIcon.appiconset/icon-1024-tinted.png")
    for folder, name in [("AppIcon-Light", "WhiteLeather"), ("AppIcon-BlackMarble", "BlackMarble"), ("AppIcon-WhiteMarble", "WhiteMarble")] + [(f"AppIcon-{name}", name) for name in PASTELS]:
        listed(CATALOG / f"{folder}.appiconset")
        save(phone(icons[name]), CATALOG / f"{folder}.appiconset/icon-1024.png")
    for name, art in icons.items():
        listed(CATALOG / f"IconPreview{name}.imageset")
        save(art.resize((288, 288), Image.LANCZOS), CATALOG / f"IconPreview{name}.imageset/icon.png")
    for point in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            save(mac(default, point * scale), CATALOG / f"AppIcon.appiconset/mac-{point}@{scale}x.png")

    primary = [(BRAND / "App Icon.imagestack", 400, 240, "@1x"), (BRAND / "App Icon.imagestack", 800, 480, "@2x"),
               (BRAND / "App Icon - App Store.imagestack", 1280, 768, "@1x")]
    # A material, the ticket on it, its colour out of the light and in the beam, and how dark a shadow it takes.
    for name, colour, shade, lit, depth, title in [("black-leather", "cream", (35, 35, 36), (76, 75, 68), 0.7, None),
                                                   ("white-leather", "black", (214, 214, 213), (247, 247, 242), 0.42, "White Leather"),
                                                   ("black-marble", "cream", (24, 24, 27), (52, 53, 48), 0.7, "Black Marble"),
                                                   ("white-marble", "black", (212, 212, 209), (249, 247, 240), 0.42, "White Marble")] + [
                                                       (kind, "cream", shade, lit, 0.45, name) for name, (kind, shade, lit, _) in PASTELS.items()]:
        alternate = CATALOG / f"App Icon {title}.imagestack"
        for folder, w, h, suffix in primary if title is None else [(alternate, 400, 240, "@1x"), (alternate, 800, 480, "@2x")]:
            front = sized(tickets[colour], round(w * 0.72))
            place = ((w - front.width) // 2, (h - front.height) // 2)
            layer = Image.new("RGBA", (w, h))
            layer.paste(front, place)
            ground = material(name, w, h, grain=h / {"leather": 640, "boucle": 560, "linen": 560, "terrazzo": 900}.get(name.split("-")[1], 1100)) * light(w, h, shade, lit)
            layers = {"Back": Image.fromarray(ground.clip(0, 255).astype(np.uint8)),
                      "Middle": shadow(w, h, front, place, h * 0.02, round(h * 0.022), depth), "Front": layer}
            if h == 480:
                # Settings shows the icon as one flat picture: an app can't load its own.
                whole = layers["Back"].convert("RGBA")
                whole.alpha_composite(layers["Middle"])
                whole.alpha_composite(layer)
                save(whole.convert("RGB"), CATALOG / f"IconPreview{(title or 'Black Leather').replace(' ', '')}.imageset/icon-tv.png")
            for part, image in layers.items():
                save(image, folder / f"{part}.imagestacklayer/Content.imageset/{part.lower()}{suffix}.png")
        if title:
            layered(alternate)

    for folder, w, h in [("Top Shelf Image.imageset", 1920, 720), ("Top Shelf Image Wide.imageset", 2320, 720)]:
        for scale in (1, 2):
            # 256 colours, mixed: a fraction of the size, and the beam's soft edges don't show as steps.
            flat = shelf(w * scale, h * scale)
            flat = flat.quantize(palette=flat.quantize(256), dither=Image.Dither.FLOYDSTEINBERG)
            save(flat, BRAND / folder / f"shelf@{scale}x.png")

    # iOS cuts the corners of 180 itself. Browsers show the other two as they are, so those come with their corners cut.
    save(default.resize((180, 180), Image.LANCZOS), WEB / "icon-180.png")
    for size in (192, 512):
        rounded = default.convert("RGBA")
        rounded.putalpha(squircle(1024, 1))
        save(rounded.resize((size, size), Image.LANCZOS), WEB / f"icon-{size}.png")
    # Launchers cut a circle of 80% of the width out of a maskable icon, and the ticket is wider than that. So it is drawn smaller,
    # on leather that goes on to the edges.
    for size in (192, 512):
        ground = material("black-leather", 1024, 1024, grain=1.4) * light(1024, 1024, (33, 34, 38), (72, 73, 66))
        canvas = Image.fromarray(ground.clip(0, 255).astype(np.uint8)).convert("RGBA")
        front = sized(tickets["cream"], 690)
        place = ((1024 - front.width) // 2, (1024 - front.height) // 2)
        canvas.alpha_composite(shadow(1024, 1024, front, place, 14, 16, 0.7))
        canvas.alpha_composite(front, place)
        save(canvas.convert("RGB").resize((size, size), Image.LANCZOS), WEB / f"icon-maskable-{size}.png")

    if "--sheet" in sys.argv:
        sheet = Image.new("RGB", (4260, 1960), (120, 120, 126))
        mask = squircle(500, 1)
        for i, art in enumerate(icons.values()):
            sheet.paste(art.resize((500, 500), Image.LANCZOS), (28 + i * 528, 28), mask)
        x = 28
        for size in (180, 120, 80, 60, 40, 29):
            for j, art in enumerate(icons.values()):
                sheet.paste(art.resize((size, size), Image.LANCZOS), (x + (j % 2) * (size + 12), 560 + (j // 2) * (size + 12)), squircle(size, 1))
            x += 2 * size + 50
        for i, size in enumerate((256, 128, 64, 32, 16)):
            art = mac(default, size)
            sheet.paste(art, (1200 + sum((256, 128, 64, 32, 16)[:i]) + 20 * i, 560), art)
        for i, folder in enumerate([BRAND / "App Icon.imagestack"] + [CATALOG / f"App Icon {t}.imagestack" for t in ("White Leather", "Black Marble", "White Marble", *PASTELS)]):
            for part in ("Back", "Middle", "Front"):
                art = Image.open(folder / f"{part}.imagestacklayer/Content.imageset/{part.lower()}@2x.png").convert("RGBA")
                art = art.resize((400, 240), Image.LANCZOS)
                sheet.paste(art, (28 + (i % 2) * 412 + (i // 4) * 2120, 960 + (i % 4 // 2) * 252), art)
        sheet.paste(Image.open(BRAND / "Top Shelf Image.imageset/shelf@1x.png").resize((1240, 465)), (860, 960))
        round_mask = squircle(400, 1).point(lambda v: 0)
        yy, xx = np.mgrid[:400, :400]
        round_mask = Image.fromarray((((xx - 200) ** 2 + (yy - 200) ** 2 <= 160 ** 2) * 255).astype(np.uint8))
        sheet.paste(Image.open(WEB / "icon-maskable-512.png").resize((400, 400)), (28, 1480), round_mask)
        for i, name in enumerate(["icon-512.png", "icon-180.png"]):
            art = Image.open(WEB / name).convert("RGBA").resize((400, 400))
            sheet.paste(art, (460 + 432 * i, 1480), art)
        sheet.save(sys.argv[sys.argv.index("--sheet") + 1])


if __name__ == "__main__":
    main()
