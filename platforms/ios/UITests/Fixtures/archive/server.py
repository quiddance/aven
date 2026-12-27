"""Serve a form and count synthetic submissions for the mobile archive regression."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, parse_qsl, urlencode, urlsplit
from xml.etree.ElementTree import Element, SubElement, tostring


def form(method, action, label, **fields):
    node = Element("form", method=method, action=action)
    for name, value in fields.items():
        SubElement(node, "input", type="hidden", name=name, value=value)
    SubElement(node, "button").text = label
    return node


def link(href, label):
    node = Element("a", href=href)
    node.text = label
    return node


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
        self.submitted(request.query)

    def submitted(self, query):
        self.page("Form submitted", link("/destination?" + query, "Continue to saved destination"))

    def do_GET(self):
        request = urlsplit(self.path)
        if request.path == "/start":
            self.page(
                "Form archive start",
                form("post", "/submitted?" + request.query, "Submit fixture form", note="archive-simulation"),
            )
        elif request.path == "/get-start":
            run = parse_qs(request.query).get("run", [""])[0]
            self.page("Form archive start", form("get", "/get-submitted", "Submit fixture form", run=run))
        elif request.path == "/get-submitted":
            self.submissions[request.query] = self.submissions.get(request.query, 0) + 1
            print(f"GET {request.path} {request.query} body-size=0", flush=True)
            self.submitted(request.query)
        elif request.path == "/profile-source":
            run = parse_qs(request.query).get("run", [""])[0]
            endpoint = "http://localhost:8894/profile-entry"
            self.page(
                "Profile routing source",
                form("get", endpoint, "Submit to another profile", run=run, entry="form"),
                link(endpoint + "?" + urlencode({"run": run, "entry": "link"}), "Follow routed link"),
                heading=False,
            )
        elif request.path == "/profile-entry":
            size = int(self.headers.get("Content-Length", "0"))
            self.submissions[request.query] = self.submissions.get(request.query, 0) + 1
            print(f"GET {request.path} {request.query} body-size={size} host={self.headers['Host']}", flush=True)
            self.page(
                "Routed profile entry", link("/profile-destination?" + request.query, "Continue in destination profile")
            )
        elif request.path == "/profile-destination":
            self.page("Routed saved destination")
        elif request.path == "/destination":
            self.page("Saved destination")
        elif request.path == "/submissions":
            self.reply(str(self.submissions.get(request.query, 0)), "text/plain")
        else:
            self.send_error(404)

    def page(self, title, *controls, heading=True):
        document = Element("html")
        SubElement(document, "title").text = title
        if heading:
            SubElement(document, "h1").text = title
        document.extend(controls)
        self.reply(tostring(document, encoding="unicode", method="html"))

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
