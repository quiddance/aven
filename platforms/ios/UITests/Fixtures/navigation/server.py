"""Serve authored navigation pages and count their actual HTTP methods."""

import json
import os
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Event
from urllib.parse import urlsplit
from uuid import UUID


class NavigationFixture(BaseHTTPRequestHandler):
    requests: dict[str, Counter[str]] = {}
    redirected = set()
    widened = set()
    held: dict[str, Event] = {}

    def route(self):
        # MobileNavigationTrailTests allocates one UUID per navigation trail.
        run, _, page = urlsplit(self.path).path.strip("/").partition("/")
        try:
            return str(UUID(run)).upper(), page
        except ValueError:
            return None, page

    def do_POST(self):
        run, page = self.route()
        if run is None or page != "post":
            self.send_error(404)
            return
        size = int(self.headers["Content-Length"])
        self.rfile.read(size)
        self.record(run, f"POST {page} {size}")
        self.html("Post response", '<a href="get-start">Continue to GET form</a>')

    def do_GET(self):
        run, page = self.route()
        if run is None:
            self.send_error(404)
            return
        if page == "counts":
            self.reply(json.dumps(self.requests.get(run, {})), "application/json")
            return
        if page == "widen-b":
            self.widened.add(run)
            self.reply("OK", "text/plain")
            return
        if page in {"hold-a", "release-a"}:
            hold = self.held.setdefault(run, Event())
            if page == "hold-a":
                hold.clear()
            else:
                hold.set()
            self.reply("OK", "text/plain")
            return
        if page in {"block-a", "unblock-a"}:
            if page == "block-a":
                self.redirected.add(run)
            else:
                self.redirected.discard(run)
            self.reply("OK", "text/plain")
            return
        if page not in {
            "a",
            "b",
            "c",
            "branch",
            "other-profile",
            "get-start",
            "get-form",
            "redirect",
            "redirected",
            "finish",
            "escape",
        }:
            self.send_error(404)
            return

        self.record(run, f"GET {page} 0")
        if page == "a" and (hold := self.held.get(run)) is not None and not hold.wait(timeout=90):
            self.send_error(503)
            return
        if page in {"a", "redirect"} and (page == "redirect" or run in self.redirected):
            target = "redirected"
            if page == "a":
                target = f"http://localhost:{self.server.server_port}/{run}/escape"
            self.send_response(302)
            self.send_header("Location", target)
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return

        pages = {
            "a": ("Navigation A", '<a href="b">Visit B</a>'),
            "b": (
                "Navigation B",
                '<meta name="viewport" content="width=device-width, initial-scale=1">'
                '<input aria-label="Live note" style="font-size:16px"><a href="c">Visit C</a> '
                '<button type="button" onclick="document.querySelector(\'input\').blur()">Dismiss typing</button> '
                '<a href="branch">Open a new branch</a> '
                '<a href="redirect">Visit redirect</a> '
                f'<a href="http://localhost:{self.server.server_port}/{run}/other-profile">Visit another profile</a>'
                '<form method="post" action="post"><input type="hidden" name="note" value="synthetic">'
                '<button>Submit POST</button></form><p id="note-document"></p><output id="geometry"></output>'
                '<script>document.getElementById("note-document").textContent = '
                "'Note document ' + Math.floor(Math.random() * 1000000000);"
                "const measure = () => { const view = window.visualViewport;"
                'document.getElementById("geometry").textContent = '
                "`Viewport width ${Math.round(view.width)} page width ${document.documentElement.scrollWidth} "
                "scale ${view.scale.toFixed(2)}`; };"
                'window.addEventListener("load", measure); window.visualViewport.addEventListener("resize", measure);'
                "measure();</script>",
            ),
            "c": ("Navigation C", ""),
            "branch": (
                "Navigation D",
                '<input aria-label="Branch note"><p id="token"></p><a href="b">Visit B again</a>'
                '<script>document.getElementById("token").textContent = '
                "'Branch document ' + Math.floor(Math.random() * 1000000000);</script>",
            ),
            "other-profile": ("Other profile page", ""),
            "get-start": (
                "GET form source",
                '<form method="get" action="get-form"><input type="hidden" name="sample" value="synthetic">'
                "<button>Submit GET form</button></form>",
            ),
            "get-form": ("GET form result", '<a href="redirect">Visit redirect</a>'),
            "redirected": ("Redirected result", '<a href="finish">Finish navigation</a>'),
            "finish": ("Navigation finish", ""),
            "escape": ("Unexpected redirect target", ""),
        }
        if page == "b" and run in self.widened:
            title, body = pages[page]
            self.html(
                title,
                body + '<div style="width: calc(100vw + 1200px); height: 48px"></div>'
                '<output id="pan" style="position:fixed; top:200px">Page has not panned</output>'
                '<script>addEventListener("scroll", () => {'
                'document.getElementById("pan").textContent = scrollX > 0 ? '
                '"Page panned horizontally" : "Page has not panned"})</script>',
            )
            return
        self.html(*pages[page])

    def record(self, run, event):
        self.requests.setdefault(run, Counter())[event] += 1
        print(f"{run}: {event}", flush=True)

    def html(self, title, body):
        self.reply(f"<title>{title}</title><h1>{title}</h1>{body}", "text/html")

    def reply(self, page, content_type):
        payload = page.encode()
        self.send_response(200)
        self.send_header("Content-Type", f"{content_type}; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        try:
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    port = int(os.environ.get("AVEN_NAVIGATION_FIXTURE_PORT", "8895"))
    ThreadingHTTPServer(("127.0.0.1", port), NavigationFixture).serve_forever()
