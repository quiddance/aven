"""Serve a form and count synthetic submissions for the mobile archive regression."""

from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, parse_qsl, urlencode, urlsplit


class ArchiveFixture(BaseHTTPRequestHandler):
    submissions: dict[str, int] = {}

    def do_POST(self):
        request = urlsplit(self.path)
        if request.path != "/submitted":
            self.send_error(404)
            return
        size = int(self.headers["Content-Length"])
        self.rfile.read(size)
        self.submissions[request.query] = self.submissions.get(request.query, 0) + 1
        print(f"POST {request.path} {request.query} body-size={size}", flush=True)
        parameters = parse_qsl(request.query, keep_blank_values=True)
        if any(key == "redirect" for key, _ in parameters):
            self.send_response(303)
            self.send_header("Location", "/destination?" + urlencode(parameters))
            self.end_headers()
            return
        link = f'<a href="/destination?{escape(request.query)}">Continue to saved destination</a>'
        self.reply(f"<title>Form submitted</title><h1>Form submitted</h1>{link}")

    def do_GET(self):
        request = urlsplit(self.path)
        if request.path == "/start":
            self.reply(
                "<title>Form archive start</title><h1>Form archive start</h1>"
                f'<form method="post" action="/submitted?{escape(request.query)}">'
                '<input type="hidden" name="note" value="archive-simulation"><button>Submit fixture form</button></form>'
            )
        elif request.path == "/get-start":
            run = parse_qs(request.query).get("run", [""])[0]
            self.reply(
                "<title>Form archive start</title><h1>Form archive start</h1>"
                '<form method="get" action="/get-submitted">'
                f'<input type="hidden" name="run" value="{escape(run)}"><button>Submit fixture form</button></form>'
            )
        elif request.path == "/get-submitted":
            self.submissions[request.query] = self.submissions.get(request.query, 0) + 1
            print(f"GET {request.path} {request.query} body-size=0", flush=True)
            link = f'<a href="/destination?{escape(request.query)}">Continue to saved destination</a>'
            self.reply(f"<title>Form submitted</title><h1>Form submitted</h1>{link}")
        elif request.path == "/profile-source":
            run = parse_qs(request.query).get("run", [""])[0]
            endpoint = "http://localhost:8894/profile-entry"
            self.reply(
                "<title>Profile routing source</title>"
                f'<form method="get" action="{endpoint}">'
                f'<input type="hidden" name="run" value="{escape(run)}">'
                '<input type="hidden" name="entry" value="form"><button>Submit to another profile</button></form>'
                f'<a href="{endpoint}?run={escape(run)}&amp;entry=link">Follow routed link</a>'
            )
        elif request.path == "/profile-entry":
            size = int(self.headers.get("Content-Length", "0"))
            self.submissions[request.query] = self.submissions.get(request.query, 0) + 1
            print(f"GET {request.path} {request.query} body-size={size} host={self.headers['Host']}", flush=True)
            link = f'<a href="/profile-destination?{escape(request.query)}">Continue in destination profile</a>'
            self.reply(f"<title>Routed profile entry</title><h1>Routed profile entry</h1>{link}")
        elif request.path == "/profile-destination":
            self.reply("<title>Routed saved destination</title><h1>Routed saved destination</h1>")
        elif request.path == "/destination":
            self.reply("<title>Saved destination</title><h1>Saved destination</h1>")
        elif request.path == "/submissions":
            self.reply(str(self.submissions.get(request.query, 0)), "text/plain")
        else:
            self.send_error(404)

    def reply(self, page, content_type="text/html"):
        payload = page.encode()
        self.send_response(200)
        self.send_header("Content-Type", f"{content_type}; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8894), ArchiveFixture).serve_forever()
