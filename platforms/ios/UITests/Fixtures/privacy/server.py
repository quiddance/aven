"""Serve the loopback browser-filter regression fixture without contacting external domains."""

import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

PAGE = Path(__file__).with_name("index.html").read_bytes()
TRANSPORTS = Path(__file__).with_name("transports.html").read_bytes()
FRAMES = Path(__file__).with_name("frames.html").read_bytes()


class PrivacyFixture(BaseHTTPRequestHandler):
    beacons = set()

    def do_POST(self):
        url = urlsplit(self.path)
        if url.path != "/api/ad-track":
            self.send_error(404)
            return
        self.beacons.add(url.query)
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
        url = urlsplit(self.path)
        path = url.path
        if path == "/":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Set-Cookie", "aven-auth=local; Path=/; SameSite=Lax")
            payload = PAGE
        elif path == "/transports":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            payload = TRANSPORTS
        elif path == "/frames":
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            payload = FRAMES.replace(b"__PORT__", str(self.server.server_port).encode("ascii"))
        elif path == "/received":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            payload = b"true" if url.query in self.beacons else b"false"
            self.beacons.discard(url.query)
        elif path in (
            "/ads/cbr.js",
            "/api/adtracking",
            "/google_analytics_gtag.js",
            "/clean.js",
            "/positive-signal.js",
            "/negative-signal.js",
            "/qualified-signal.js",
            "/tracker.example/clean.js",
        ):
            self.send_response(200)
            self.send_header("Content-Type", "application/javascript")
            payload = b"// Aven test fixture resource.\n"
        else:
            self.send_error(404)
            return
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8774)
    ThreadingHTTPServer(("127.0.0.1", parser.parse_args().port), PrivacyFixture).serve_forever()
