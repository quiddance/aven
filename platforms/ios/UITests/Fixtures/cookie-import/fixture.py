"""Stage synthetic portable cookies or serve their isolated loopback verification page."""

import argparse
import json
import sqlite3
import time
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit


def prepare(directory):
    directory.mkdir(parents=True, exist_ok=True)
    expiry = int(time.time()) + 86_400
    cookie = {
        "domain": "127.0.0.1",
        "name": "portable_fixture",
        "value": "imported",
        "path": "/scope",
        "hostOnly": True,
        "secure": False,
        "httpOnly": True,
        "sameSite": "lax",
        "expirationDate": expiry,
        "sourceScheme": "NonSecure",
    }
    rows = [
        cookie,
        dict(cookie, value="duplicate"),
        dict(cookie, name="unsupported_fixture", secure=True, sameSite="no_restriction"),
        dict(cookie, name="partition_fixture", partitionKey={"topLevelSite": "https://partition.example.test"}),
        dict(cookie, name="unspecified_fixture", sameSite="unspecified"),
        dict(cookie, domain=".co.uk", name="suffix_fixture", hostOnly=False),
    ]
    (directory / "Aven Test Portable Cookies.json").write_text(json.dumps(rows), encoding="utf-8")
    file = directory / "Aven Test Firefox Cookies.sqlite"
    file.unlink(missing_ok=True)
    with sqlite3.connect(file) as database:
        database.executescript(
            """PRAGMA user_version = 16;
               CREATE TABLE moz_cookies(host TEXT, name TEXT, value TEXT, path TEXT, isSecure INTEGER,
                 isHttpOnly INTEGER, sameSite INTEGER, expiry INTEGER, originAttributes TEXT,
                 isPartitionedAttributeSet INTEGER, schemeMap INTEGER);"""
        )
        database.execute(
            "INSERT INTO moz_cookies VALUES ('127.0.0.1','portable_fixture','imported','/scope',0,1,1,?,'',0,1)",
            (expiry * 1000,),
        )


class FixturePage(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        cookies = SimpleCookie(self.headers.get("Cookie", ""))
        cookie = cookies.get("portable_fixture")
        state = {"old": "Original cookie received", "imported": "Imported cookie received"}
        label = state.get(cookie.value, "No profile cookie received") if cookie else "No profile cookie received"
        payload = f"""<!doctype html>
        <title>Cookie import fixture</title><meta name="viewport" content="width=device-width">
        <h1>{label}</h1><p id="script"></p>
        <a href="/scope/read">Check profile cookie</a><br><a href="/scoped/path-check">Check path boundary</a>
        <script>
        document.getElementById('script').textContent = document.cookie.includes('portable_fixture=')
            ? 'Cookie visible to JavaScript' : 'Cookie hidden from JavaScript';
        </script>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(payload)))
        if path == "/scope/seed":
            self.send_header("Set-Cookie", "portable_fixture=old; Path=/scope; HttpOnly; SameSite=Lax")
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", nargs="?", type=Path)
    parser.add_argument("--serve", action="store_true")
    arguments = parser.parse_args()
    if arguments.serve:
        ThreadingHTTPServer(("127.0.0.1", 8899), FixturePage).serve_forever()
    elif arguments.directory:
        prepare(arguments.directory)
    else:
        parser.error("choose a fixture directory or --serve")
