#!/usr/bin/env python3
"""Rebuild the tvOS Theora objects against MPVKit 1.1.0-n9.0.2's codec registry.

Usage: python3 scripts/build-tvos-theora.py PATH/Libavcodec.xcframework
The input is Xcode's resolved LGPL MPVKit artifact. The script preserves its
codec registry order and adds the upstream FFmpeg Theora decoder.
"""

import argparse
import hashlib
import plistlib
import re
import subprocess
import tempfile
from pathlib import Path


FFMPEG_VERSION = "n9.0.2"
FFMPEG_SHA256 = "6e374ed621e48faa40639307dff48ba6fe574a509977956d2cce9669b7cc27e9"
OUTPUT = Path(__file__).resolve().parent.parent / "Packages" / "FlowDecoders" / "Theora"
CODEC_RELOCATION = re.compile(
    r"^([0-9a-f]+)\s+False\s+.*?\s+True\s+UNSIGND\s+False\s+_(ff_\w+_(?:encoder|decoder))$"
)
CODEC_SYMBOL = re.compile(r"^_(ff_\w+_(?:encoder|decoder))$")


def run(*arguments, cwd=None):
    subprocess.run(arguments, cwd=cwd, check=True)


def output(*arguments):
    return subprocess.check_output(arguments, text=True).strip()


def upstream_registry(archive, architecture, directory):
    thin = directory / "upstream.a"
    run("xcrun", "lipo", str(archive), "-thin", architecture, "-output", str(thin))
    run("ar", "x", str(thin), "allcodecs.o", cwd=directory)
    original = str(directory / "allcodecs.o")
    relocations = (
        match for line in output("otool", "-rv", original).splitlines()
        if (match := CODEC_RELOCATION.fullmatch(line.strip()))
    )
    codecs = [name for _, name in sorted((int(match[1], 16), match[2]) for match in relocations)]
    names = {
        match[1] for line in output("xcrun", "llvm-nm", "-u", original).splitlines()
        if (match := CODEC_SYMBOL.fullmatch(line.strip()))
    }
    if not codecs or len(codecs) != len(names) or set(codecs) != names or "ff_theora_decoder" in names:
        raise SystemExit("The upstream codec registry changed. Review the MPVKit pin and regenerated codec list.")
    return codecs + ["ff_theora_decoder"]


def build_slice(source, archive, sdk, architecture, directory):
    directory.mkdir()
    codecs = upstream_registry(archive, architecture, directory)
    platform = "tvos17.0-simulator" if sdk == "appletvsimulator" else "tvos17.0"
    cc = output("xcrun", "--sdk", sdk, "--find", "clang")
    sysroot = output("xcrun", "--sdk", sdk, "--show-sdk-path")
    flags = f"-target {architecture}-apple-{platform} -isysroot {sysroot}"
    ffmpeg_arch = "x86_64" if architecture == "x86_64" else "aarch64"
    run(
        str(source / "configure"), "--disable-everything", "--disable-programs", "--disable-doc",
        "--disable-debug", "--disable-asm", "--disable-autodetect", "--enable-avcodec", "--enable-decoder=theora",
        "--enable-cross-compile", f"--arch={ffmpeg_arch}", "--target-os=darwin", f"--cc={cc}",
        f"--extra-cflags={flags}", f"--extra-ldflags={flags}", cwd=directory,
    )
    # Keep the registration order identical so existing defaults, including AV1, stay the same.
    registry = "".join(f"    &{name},\n" for name in codecs)
    (directory / "libavcodec" / "codec_list.c").write_text(
        "static const FFCodec * const codec_list[] = {\n" + registry + "    NULL };\n"
    )
    run("make", "-j4", "libavcodec/allcodecs.o", "libavcodec/vp3.o", cwd=directory)
    return directory / "libavcodec"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("framework", type=Path)
    parser.add_argument("--source-tar", type=Path, help="reuse the pinned FFmpeg source archive")
    args = parser.parse_args()
    framework = args.framework.resolve()
    libraries = plistlib.loads((framework / "Info.plist").read_bytes())["AvailableLibraries"]
    with tempfile.TemporaryDirectory(prefix="marquee-theora-") as temp:
        work = Path(temp)
        tar = args.source_tar.resolve() if args.source_tar else work / "ffmpeg.tar.gz"
        if args.source_tar is None:
            url = f"https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/refs/tags/{FFMPEG_VERSION}"
            run("curl", "-fL", "--retry", "2", url, "-o", str(tar))
        if hashlib.sha256(tar.read_bytes()).hexdigest() != FFMPEG_SHA256:
            raise SystemExit("FFmpeg source archive checksum mismatch.")
        run("tar", "-xzf", str(tar), "-C", str(work))
        source = work / f"FFmpeg-{FFMPEG_VERSION}"
        for entry in libraries:
            if entry["SupportedPlatform"] != "tvos":
                continue
            sdk = "appletvsimulator" if entry.get("SupportedPlatformVariant") == "simulator" else "appletvos"
            framework_dir = framework / entry["LibraryIdentifier"] / entry["LibraryPath"]
            archive = framework_dir / "Libavcodec"
            objects = [
                build_slice(source, archive, sdk, architecture, work / f"{sdk}-{architecture}")
                for architecture in entry["SupportedArchitectures"]
            ]
            destination = OUTPUT / sdk
            destination.mkdir(parents=True, exist_ok=True)
            # Xcode 26.3's linker requires page-aligned slices in universal object files.
            alignment = [arg for arch in entry["SupportedArchitectures"] for arg in ("-segalign", arch, "4000")]
            for name in ("allcodecs.o", "vp3.o"):
                run("xcrun", "lipo", "-create", *(str(obj / name) for obj in objects),
                    *alignment, "-output", str(destination / name))


if __name__ == "__main__":
    main()
