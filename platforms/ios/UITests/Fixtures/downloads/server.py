"""Serve deterministic WebKit download fixtures on Simulator loopback."""

import re
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

PAGE = Path(__file__).with_name("index.html").read_bytes()
REPORT = b"Aven download test report.\n"
PAYLOAD = b"A" * (1024 * 1024 * 8)


class DownloadsFixture(BaseHTTPRequestHandler):
    def do_GET(self):
        route = urlparse(self.path)
        if route.path == "/":
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(PAGE)))
            self.end_headers()
            self.wfile.write(PAGE)
            return
        if route.path == "/report":
            name = "Private Report.txt" if route.query == "private" else "Aven Report.txt"
            data = REPORT
        elif route.path == "/slow":
            name = "Slow Download.txt"
            data = PAYLOAD
        else:
            self.send_error(404)
            return
        count = len(data)
        start = 0
        if range_header := self.headers.get("Range"):
            match = re.fullmatch(r"bytes=(\d+)-", range_header)
            if match is None or int(match[1]) >= count:
                self.send_error(416)
                return
            start = int(match[1])
        self.send_response(206 if start else 200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(count - start))
        self.send_header("Content-Disposition", f'attachment; filename="{name}"')
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", '"aven-download-fixture"')
        if start:
            self.send_header("Content-Range", f"bytes {start}-{count - 1}/{count}")
        self.end_headers()
        try:
            for offset in range(start, count, 65536):
                self.wfile.write(data[offset : offset + 65536])
                if route.path == "/slow":
                    time.sleep(0.15)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8771), DownloadsFixture).serve_forever()
