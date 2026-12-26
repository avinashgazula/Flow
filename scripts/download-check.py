#!/usr/bin/env python3
"""A film server that misbehaves on purpose, for the player check's downloads scenario.

    python3 scripts/download-check.py 8791 &
    FLOW_CHECK_ONLY=downloads FLOW_CHECK_DOWNLOADS=http://127.0.0.1:8791 scripts/player-check.sh ios

/trickle is that film again: it opens at once and then arrives at a quarter of the speed it plays at, and /silent takes the
request and never answers. /plain serves the film, /slow serves it over about ten seconds, /drops cuts the first connection at 40 percent, /busy
answers 503 the first time, /unsized serves it slowly without saying how long it is, and /expired always answers 403. /film is a real Matroska film, two minutes of colour bars that
ffmpeg makes the first time, at an address that doesn't say so; /page answers with a web page, /playlist with an HLS playlist,
/error with a message in JSON and /empty with nothing, all as if they were the film. Each request is printed with the range it asked for.
"""
import pathlib
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FILM = (bytes(range(251)) * (8_000_000 // 251 + 1))[:8_000_000]


def matroska() -> bytes:
    """Needs ffmpeg (brew install ffmpeg). Kept in build/, which git ignores."""
    path = pathlib.Path(__file__).parent.parent / "build/download-check.mkv"
    if not path.exists():
        path.parent.mkdir(exist_ok=True)
        part = path.with_suffix(".part.mkv")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=120",
                        "-f", "lavfi", "-i", "sine=frequency=440:duration=120", "-c:v", "libx264", "-preset", "veryfast", "-b:v", "300k",
                        "-pix_fmt", "yuv420p", "-g", "48", "-c:a", "aac", "-shortest", str(part)], check=True)
        part.rename(path)
    return path.read_bytes()


MATROSKA = matroska()
OTHER = {"film": MATROSKA, "trickle": MATROSKA, "page": b"<!DOCTYPE html><html><body>Please sign in</body></html>", "playlist": b"#EXTM3U\n#EXT-X-VERSION:3\n",
         "error": b'{\n  "error": "This link has expired"\n}', "empty": b""}
seen: dict[str, int] = {}
line = threading.Lock()  # One slow line, however many requests share it.


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def do_GET(self):
        kind = self.path.strip("/").split("/")[0]
        seen[kind] = seen.get(kind, 0) + 1
        asked = self.headers.get("Range")
        print(kind, seen[kind], asked or "whole", self.headers.get("X-Check", "-"), flush=True)
        if kind == "expired" or (kind == "busy" and seen[kind] == 1):
            self.send_response(403 if kind == "expired" else 503)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if kind == "silent":
            time.sleep(90)
            return
        start = int(asked.split("=")[1].split("-")[0]) if asked else 0
        whole = OTHER.get(kind, FILM)
        body = whole[start:]
        self.send_response(206 if asked else 200)
        if kind == "unsized":
            self.send_header("Transfer-Encoding", "chunked")
        else:
            self.send_header("Content-Length", str(len(body)))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", '"film"')
        self.send_header("Content-Type", "video/x-matroska")
        if asked:
            self.send_header("Content-Range", f"bytes {start}-{len(whole) - 1}/{len(whole)}")
        self.end_headers()
        step = 10_000 if kind == "trickle" else 200_000
        for at in range(0, len(body), step):
            if kind == "drops" and seen[kind] == 1 and at > len(body) * 0.4:
                self.connection.shutdown(socket.SHUT_RDWR)
                self.close_connection = True
                return
            try:
                piece = body[at:at + step]
                self.wfile.write(b"%x\r\n%s\r\n" % (len(piece), piece) if kind == "unsized" else piece)
                self.wfile.flush()
            except OSError:
                return
            if kind in ("slow", "drops", "unsized"):
                time.sleep(0.25)
            # The head of the file comes at full speed, so it opens.
            if kind == "trickle" and start + at > 100_000:
                with line:
                    time.sleep(0.33)
        if kind == "unsized":
            self.wfile.write(b"0\r\n\r\n")


class Server(ThreadingHTTPServer):
    def handle_error(self, *_):
        pass  # The app hanging up is part of the check.


Server(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8791), Handler).serve_forever()
