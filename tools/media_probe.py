"""Serve the local, muted media checks in an isolated candidate's guest."""

import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

FIXTURES = Path(__file__).resolve().parent / "fixtures"
ROUTES = {
    "/media-probe": ("protected-media.html", "text/html; charset=utf-8"),
    "/media-probe.mjs": ("media-probe.mjs", "text/javascript; charset=utf-8"),
    "/native-media.mp4": ("native-media.mp4", "video/mp4"),
    "/native-audio.aac": ("native-audio.aac", "audio/aac"),
}


class MediaHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}" or self.path not in ROUTES:
            self.send_error(404)
            return
        name, mime = ROUTES[self.path]
        data = (FIXTURES / name).read_bytes()
        # Chromium may request a new byte range when the MP4 playhead moves.
        size = len(data)
        match = re.fullmatch(r"bytes=([0-9]{1,16})-([0-9]{0,16})", self.headers.get("Range", ""))
        if match:
            start = int(match[1])
            end = min(int(match[2] or size - 1), size - 1)
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.end_headers()
                return
            data = data[start : end + 1]
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        else:
            self.send_response(200)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Permissions-Policy", "camera=(), microphone=(), display-capture=(), encrypted-media=()")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'none'; script-src 'self' 'unsafe-inline'; connect-src 'self'; "
            "media-src 'self' blob:; frame-ancestors 'none'",
        )
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), MediaHandler) as server:
        print(f"http://127.0.0.1:{server.server_port}/media-probe", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
