"""Serve fixed media responses on loopback for MovieRangeTransportTests."""
import http.server
import sys
import threading
import time


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/disconnect":
            return
        if self.path == "/stall":
            time.sleep(10)
            return
        if self.path == "/slow":
            time.sleep(1.2)
        status = {"/whole": 200, "/missing": 404, "/ignored": 200}.get(self.path, 206)
        self.send_response(status)
        self.send_header("Content-Type", "application/octet-stream")
        if self.path == "/ignored":
            self.send_header("Content-Length", "8000000000")
        elif self.path != "/overflow":
            self.send_header("Content-Length", "2")
        if status == 206:
            self.send_header("Content-Range", "bytes 0-1/100")
        self.end_headers()
        if self.path == "/slow":
            self.wfile.write(b"a")
            self.wfile.flush()
            time.sleep(1.2)
            self.wfile.write(b"b")
            return
        self.wfile.write(b"abc" if self.path == "/overflow" else b"ab")


with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(server.server_port, flush=True)
    # The test closes the pipe on completion. EOF also cleans up after a test crash.
    sys.stdin.buffer.read(1)
