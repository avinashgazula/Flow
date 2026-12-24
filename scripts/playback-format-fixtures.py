#!/usr/bin/env python3
"""Generate and serve synthetic playback fixtures for tvos-performance.sh.

Pass --listen with this Mac's LAN address to allow a paired Apple TV to reach the
fixtures. The server writes the manifest to --manifest once it is ready.
"""

import argparse
import functools
import http.server
import json
import re
import shutil
import signal
import subprocess
import tempfile
from pathlib import Path


AUTH_HEADERS = {"Authorization": "Basic Zml4dHVyZTptYXRyaXg=", "Accept": "video/mp4, video/*"}


# Each command remuxes the shared AVC/AAC clip or encodes the indicated stream.
FIXTURES = (
    ("base.mp4", "MP4 · AVC + AAC", None),
    ("h264-aac.m4v", "M4V · AVC + AAC", "-c copy -f mp4"),
    ("h264-aac.mov", "QuickTime MOV · AVC + AAC", "-c copy"),
    ("h264-aac.3gp", "3GP · AVC + AAC", "-c copy -f 3gp"),
    ("hevc-main10.mkv", "MKV · HEVC Main 10", "-c:v libx265 -preset ultrafast -x265-params pools=4:log-level=error -pix_fmt yuv420p10le -c:a copy"),
    ("hevc-main10.mp4", "MP4 · HEVC Main 10", "-c:v libx265 -preset ultrafast -x265-params pools=4:log-level=error -pix_fmt yuv420p10le -tag:v hvc1 -c:a copy"),
    ("av1.mp4", "MP4 · AV1 + AAC", "-c:v libaom-av1 -cpu-used 8 -row-mt 1 -threads 4 -c:a copy"),
    ("av1.webm", "WebM · AV1 + Opus", "-c:v libaom-av1 -cpu-used 8 -row-mt 1 -threads 4 -c:a libopus"),
    ("vp8.webm", "WebM · VP8 + Vorbis", "-c:v libvpx -deadline realtime -cpu-used 7 -threads 4 -c:a libvorbis"),
    ("vp9.webm", "WebM · VP9 + Opus", "-c:v libvpx-vp9 -deadline realtime -cpu-used 7 -threads 4 -c:a libopus"),
    ("h264-hi10p.mkv", "MKV · AVC High 10", "-c:v libx264 -threads 4 -preset ultrafast -pix_fmt yuv420p10le -c:a copy"),
    ("h264-422.mkv", "MKV · AVC 4:2:2", "-c:v libx264 -threads 4 -preset ultrafast -pix_fmt yuv422p -c:a copy"),
    ("h264-aac.mkv", "MKV · AVC + AAC", "-c copy"),
    ("ac3.mp4", "MP4 · AC-3", "-c:v copy -c:a ac3"),
    ("eac3.mp4", "MP4 · E-AC-3", "-c:v copy -c:a eac3"),
    ("alac.mov", "MOV · ALAC", "-c:v copy -c:a alac"),
    ("flac.mp4", "MP4 · FLAC", "-c:v copy -c:a flac -strict experimental"),
    ("flac.mkv", "MKV · FLAC", "-c:v copy -c:a flac"),
    ("opus.mkv", "MKV · Opus", "-c:v copy -c:a libopus"),
    ("vorbis.mkv", "MKV · Vorbis", "-c:v copy -c:a libvorbis"),
    ("pcm.mkv", "MKV · 24-bit PCM", "-c:v copy -c:a pcm_s24le"),
    ("dts.mkv", "MKV · DTS", "-c:v copy -c:a dca -strict experimental"),
    ("truehd.mkv", "MKV · TrueHD", "-c:v copy -c:a truehd -strict experimental"),
    ("transport.ts", "MPEG-TS · AVC + AAC", "-c copy"),
    ("bluray.m2ts", "M2TS · AVC + AAC", "-c copy -mpegts_m2ts_mode 1"),
    ("hls-ts/index.m3u8", "HLS VOD · MPEG-TS", "-c copy -hls_time 2 -hls_playlist_type vod"),
    ("hls-fmp4/index.m3u8", "HLS VOD · fMP4", "-c copy -hls_time 2 -hls_segment_type fmp4 -hls_playlist_type vod"),
    ("hls-hevc-ts/index.m3u8", "HLS VOD · HEVC in MPEG-TS",
     "-c:v libx265 -preset ultrafast -x265-params pools=4:log-level=error -c:a aac -hls_time 2 -hls_playlist_type vod"),
    ("dash/index.mpd", "MPEG-DASH · fMP4", "-c copy -f dash -seg_duration 2"),
    ("xvid.avi", "AVI · Xvid + MP3", "-c:v mpeg4 -tag:v XVID -c:a libmp3lame"),
    ("mjpeg.avi", "AVI · MJPEG", "-c:v mjpeg -q:v 8 -threads 4 -an"),
    ("h264-mp3.avi", "AVI · AVC + MP3", "-c:v copy -c:a libmp3lame"),
    ("windows.wmv", "ASF · WMV + WMA", "-c:v wmv2 -c:a wmav2"),
    ("legacy.flv", "FLV · Sorenson Spark + MP3", "-c:v flv1 -c:a libmp3lame"),
    ("h264-aac.flv", "FLV · AVC + AAC", "-c copy"),
    ("real.rm", "RealMedia · RV20 + AC-3", "-c:v rv20 -c:a ac3"),
    ("program.vob", "DVD VOB · MPEG-2 + AC-3", "-target ntsc-dvd"),
    ("mpeg-ps.mpg", "MPEG-PS · MPEG-2 + MP2", "-c:v mpeg2video -c:a mp2"),
    ("hevc-ac3.ts", "MPEG-TS · HEVC + AC-3", "-c:v libx265 -preset ultrafast -x265-params pools=4:log-level=error -c:a ac3"),
    ("mpeg2-ac3.ts", "MPEG-TS · MPEG-2 + AC-3", "-c:v mpeg2video -b:v 2M -c:a ac3"),
    ("mpeg2-ac3.mkv", "MKV · MPEG-2 + AC-3", "-c:v mpeg2video -b:v 2M -c:a ac3"),
    ("xvid-mp3.mkv", "MKV · Xvid + MP3", "-c:v mpeg4 -tag:v XVID -c:a libmp3lame"),
    ("theora.ogv", "Ogg · Theora + Vorbis", "-c:v libtheora -c:a libvorbis"),
    ("audio.mp3", "Audio · MP3", "-vn -c:a libmp3lame"),
    ("audio.m4a", "Audio · MPEG-4 AAC", "-vn -c:a copy"),
    ("audio.aac", "Audio · ADTS AAC", "-vn -c:a copy"),
    ("audio.ac3", "Audio · raw AC-3", "-vn -c:a ac3"),
    ("audio.eac3", "Audio · raw E-AC-3", "-vn -c:a eac3"),
    ("audio.flac", "Audio · FLAC", "-vn -c:a flac"),
    ("audio.wav", "Audio · WAVE PCM", "-vn -c:a pcm_s16le"),
    ("audio.caf", "Audio · CAF PCM", "-vn -c:a pcm_s16le"),
    ("audio.ogg", "Audio · Ogg Opus", "-vn -c:a libopus"),
    ("audio.mka", "Audio · Matroska Opus", "-vn -c:a libopus"),
    ("audio.mp2", "Audio · MP2", "-vn -c:a mp2"),
)


def generate(root, ffmpeg, seconds=24):
    subprocess.run(ffmpeg + [
        "-f", "lavfi", "-i", "testsrc2=s=640x360:r=24", "-f", "lavfi", "-i", "sine=f=523:r=48000",
        "-t", str(seconds), "-c:v", "libx264", "-threads", "4", "-preset", "ultrafast", "-g", "48", "-pix_fmt",
        "yuv420p", "-c:a", "aac", "-movflags", "+faststart", "base.mp4",
    ], cwd=root, check=True)
    for path, _, options in FIXTURES:
        if options is not None:
            (root / path).parent.mkdir(exist_ok=True)
            subprocess.run(ffmpeg + ["-i", "base.mp4"] + options.split() + [path], cwd=root, check=True)


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
                      ".m3u8": "application/vnd.apple.mpegurl", ".mpd": "application/dash+xml",
                      ".m4s": "video/mp4", ".ts": "video/mp2t"}

    def translate_path(self, path):
        if path.split("?", 1)[0] in ("/headers", "/signed.mp4", "/no-extension"):
            return str(Path(self.directory) / ("h264-aac.mkv" if path.startswith("/no-extension") else "base.mp4"))
        return super().translate_path(path)

    def send_head(self):
        if self.path.startswith("/redirect"):
            self.send_response(302)
            self.send_header("Location", "/base.mp4")
            self.end_headers()
            return
        if self.path.startswith("/headers") and any(self.headers.get(name) != value for name, value in AUTH_HEADERS.items()):
            self.send_error(401)
            return
        if self.path.startswith("/signed.mp4") and self.path != "/signed.mp4?api_key=matrix-fixture":
            self.send_error(401)
            return
        path = Path(self.translate_path(self.path))
        if not path.is_file():
            self.send_error(404)
            return
        size = path.stat().st_size
        interval = self.headers.get("Range")
        start, end = 0, size - 1
        if interval:
            match = re.fullmatch(r"bytes=(\d*)-(\d*)", interval)
            if not match or not any(match.groups()):
                self.send_error(416)
                return
            first, last = match.groups()
            if first:
                start = int(first)
                if last:
                    end = min(end, int(last))
            else:
                start = max(0, size - int(last))
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.end_headers()
                return
        fp = path.open("rb")
        fp.seek(start)
        self.remaining = end - start + 1
        self.send_response(206 if interval else 200)
        if interval:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(self.remaining))
        self.send_header("Content-Type", self.guess_type(str(path)))
        self.end_headers()
        return fp

    def copyfile(self, source, outputfile):
        try:
            while self.remaining and (data := source.read(min(131072, self.remaining))):
                outputfile.write(data)
                self.remaining -= len(data)
        except (BrokenPipeError, ConnectionResetError):
            return

def write_manifest(manifest, base):
    entries = [
        dict(url=base + path, title=title, audioOnly=path.startswith("audio."), seekSeconds=8, noPicture=path == "theora.ogv")
        for path, title, _ in FIXTURES
    ]
    entries += [
        dict(url=base + "no-extension", title="Extensionless MKV with provider filename", filename="fixture.mkv", seekSeconds=8),
        dict(url=base + "no-extension", title="Extensionless MKV detected from content", seekSeconds=8),
        dict(url=base + "redirect", title="HTTP redirect to MP4", seekSeconds=8),
        dict(url=base + "signed.mp4?api_key=matrix-fixture", title="Media server query-token MP4", category="mediaServers", seekSeconds=8),
        dict(url=base + "headers", title="WebDAV-style header authentication", category="webDAV", filename="fixture.mp4",
             headers=AUTH_HEADERS, seekSeconds=8),
        dict(url=base + "hls-ts/index.m3u8", title="IPTV VOD source with TS HLS", category="iptv", seekSeconds=8),
        dict(url=base + "live/index.m3u8", title="IPTV live HLS", category="iptv"),
    ]
    manifest.write_text(json.dumps(entries, ensure_ascii=False, indent=2) + "\n")


def stop_server(_signal, _frame):
    raise KeyboardInterrupt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--listen", default="127.0.0.1", help="IPv4 address to bind and advertise")
    parser.add_argument("--port", default=0, type=int, help="HTTP port, or 0 for an available port")
    parser.add_argument("--manifest", required=True, type=Path, help="output path for the fixture JSON")
    args = parser.parse_args()
    executable = shutil.which("ffmpeg")
    if executable is None:
        parser.error("ffmpeg is required")
    signal.signal(signal.SIGTERM, stop_server)
    ffmpeg = [executable, "-hide_banner", "-loglevel", "error", "-nostdin"]
    with tempfile.TemporaryDirectory(prefix="marquee-format-fixtures-") as directory:
        root = Path(directory)
        generate(root, ffmpeg)
        (root / "live").mkdir()
        live = subprocess.Popen(ffmpeg + [
            "-re", "-stream_loop", "-1", "-i", "base.mp4", "-c", "copy", "-hls_time", "2",
            "-hls_list_size", "8", "-hls_flags", "delete_segments", "live/index.m3u8",
        ], cwd=root)
        try:
            handler = functools.partial(Handler, directory=directory)
            with http.server.ThreadingHTTPServer((args.listen, args.port), handler) as server:
                write_manifest(args.manifest, f"http://{args.listen}:{server.server_port}/")
                print(f"Serving {args.manifest}", flush=True)
                server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            live.terminate()
            live.wait()


if __name__ == "__main__":
    main()
