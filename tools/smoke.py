#!/usr/bin/env python3
"""Exercise the actual embedded Chromium renderer with local HTTP fixtures."""

import base64
import ctypes
import fcntl
import json
import os
import plistlib
import re
import shutil
import signal
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def seal_private_storage_fixture(directory):
    """Run only after this fixture's browser exited, before deleting its temporary tree."""
    root = directory.resolve()
    for attempt in range(60):
        inventory = plistlib.loads(subprocess.check_output(["/usr/bin/hdiutil", "info", "-plist"], timeout=15))
        mounted = [
            item
            for item in inventory.get("images", [])
            if item.get("image-path") and Path(item["image-path"]).resolve().is_relative_to(root)
        ]
        if not mounted:
            return
        if attempt >= 10:
            for item in mounted:
                device = next(
                    (
                        part["dev-entry"]
                        for part in item.get("system-entities", [])
                        if re.fullmatch(r"/dev/disk[0-9]+", part.get("dev-entry", ""))
                    ),
                    None,
                )
                if device is None:
                    raise RuntimeError("Disposable encrypted fixture has no owned device")
                subprocess.run(["/usr/bin/hdiutil", "detach", "-force", device], check=True, timeout=30)
        time.sleep(0.2)
    raise RuntimeError("Disposable encrypted fixture did not seal")


def pdf_fixture():
    """Two pages and a metadata title that cannot be inferred from the URL."""
    objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 400 500] /Resources << >> >>",
        "<< /Type /Page /Parent 2 0 R /Contents 5 0 R >>",
        "<< /Type /Page /Parent 2 0 R /Contents 6 0 R >>",
    ]
    for color in ("0 0.4 0.8", "0.8 0.4 0"):
        stream = f"{color} rg 50 50 300 400 re f\n"
        objects.append(f"<< /Length {len(stream)} >>\nstream\n{stream}endstream")
    objects.append("<< /Title (Aven two page document) >>")
    body = "%PDF-1.7\n"
    offsets = []
    for number, obj in enumerate(objects, 1):
        offsets.append(len(body))
        body += f"{number} 0 obj\n{obj}\nendobj\n"
    start = len(body)
    body += "xref\n0 8\n0000000000 65535 f \n"
    body += "".join(f"{offset:010} 00000 n \n" for offset in offsets)
    body += f"trailer\n<< /Size 8 /Root 1 0 R /Info 7 0 R >>\nstartxref\n{start}\n%%EOF\n"
    return body.encode("ascii")


class Fixture(BaseHTTPRequestHandler):
    html_pages = {
        "/media-panel": "media-panel.html",
        "/renderer-stability": "renderer-stability.html",
        "/fullscreen": "fullscreen.html",
        "/fullscreen-child": "fullscreen-child.html",
        "/full-page": "full-page.html",
        "/cosmetic": "cosmetic.html",
        "/optional-lists": "optional-lists.html",
        "/cosmetic-frame": "cosmetic.html",
        "/cosmetic-control": "cosmetic.html",
    }

    def repair_page(self, body, *, accept_memory=False):
        self.send_response(200)
        if accept_memory:
            self.send_header("Accept-CH", "Sec-CH-Device-Memory, Device-Memory")
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def signal_echo(self):
        language = self.headers.get("Accept-Language", "")
        first = language.split(",")[0].split(";")[0].strip()
        memory = self.headers.get("Sec-CH-Device-Memory") or self.headers.get("Device-Memory")
        return json.dumps(
            {
                "first": first if re.fullmatch("[a-zA-Z0-9-]+", first) else "",
                "single": "," not in language,
                "memory": memory if memory and re.fullmatch("[0-9.]+", memory) else None,
            }
        ).encode()

    def navigation_fixture(self):
        port = self.server.server_port
        other = f"http://shop.destination.test:{port}"
        original = "/navigation-land?gclid=x&keep=%2f%26&fbclid=y&keep=one+two&gclid=z"
        clean = "/navigation-land?keep=%2f%26&keep=one+two"
        signed = "/navigation-land?gclid=x&signature=opaque"
        if self.path in (original, clean, signed):
            label = {original: "original", clean: "clean", signed: "signed"}[self.path]
            if self.headers.get("Referer"):
                label = "unexpected-referrer"
            return self.repair_page(f"<title>{label}</title>".encode())
        if self.path == "/navigation-loricachain":
            self.send_response(302)
            self.send_header("Location", other + "/navigation-loricachain-final")
            self.end_headers()
            return
        if self.path == "/navigation-loricachain-final":
            return self.repair_page(b"<title>redirected</title>")
        returns = {
            "/navigation-login?state=opaque&gclid=x": "/navigation-callback?code=opaque&gclid=x",
            "/navigation-checkout?gclid=x": "/navigation-payment?receipt=opaque&gclid=x",
        }
        if self.path in returns:
            self.send_response(302)
            self.send_header("Location", other + returns[self.path])
            self.end_headers()
            return
        if self.path in returns.values():
            return self.repair_page(b"""<script>
                document.title = localStorage.getItem('own') ? 'session-kept' : 'session-lost';
                </script>""")
        if self.path == "/navigation-cookie-redirect":
            self.send_response(302)
            self.send_header("Location", other + "/navigation-loricachain-final")
            self.send_header("Set-Cookie", "lorica=1; Path=/; SameSite=Lax")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            return
        if self.path == "/navigation-sandbox":
            body = b"<title>opaque-page</title>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Security-Policy", "sandbox")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/navigation-blob":
            return self.repair_page(b"""<script>
                const html = '<title>blob-ready</title>';
                location.replace(URL.createObjectURL(new Blob([html], { type: 'text/html' })));
                </script>""")
        if self.path == "/navigation-embed":
            # A loopback origin can set Secure test cookies in the local fixture.
            return self.repair_page(
                f"""<script>addEventListener('message', e => {{
                    if (e.origin === 'http://127.0.0.1:{port}') document.title = e.data;
                }});</script><iframe src="http://127.0.0.1:{port}/navigation-embedded"></iframe>""".encode()
            )
        if self.path == "/navigation-embedded":
            return self.repair_page(b"""<script>
                try {
                  document.cookie = 'embedded=1; Secure; SameSite=None; Path=/';
                  parent.postMessage(document.cookie.includes('embedded=1') ? 'embed-on' : 'embed-off', '*');
                } catch { parent.postMessage('embed-error', '*'); }
                </script>""")
        if self.path in ("/navigation-save", "/navigation-read"):
            return self.repair_page(b"""<title>scripts-off</title><script>
                try {
                  if (location.pathname.endsWith('save')) {
                    document.cookie = 'lorica=1; Path=/; SameSite=Lax';
                    localStorage.setItem('lorica', '1');
                  }
                  document.title = 'stored-' + Number(document.cookie.includes('lorica=1'))
                    + Number(localStorage.getItem('lorica') === '1');
                } catch { document.title = 'storage-off'; }
                </script>""")
        if self.path == "/navigation-bounce":
            return self.repair_page(
                b"""<script>
                const seen = localStorage.getItem('visit') && document.cookie.includes('visit=1');
                localStorage.setItem('visit', '1');
                document.cookie = "visit=1; SameSite=Lax; Path=/";
                location.replace('"""
                + other.encode()
                + b"""/navigation-destination?' + (seen ? 'again' : 'first'));
                </script>"""
            )
        if self.path in ("/navigation-destination?first", "/navigation-destination?again"):
            return self.repair_page(
                b"""<script>
                const prior = localStorage.getItem('own');
                document.title = (prior ? 'repeat' : 'initial') + location.search;
                localStorage.setItem('own', '1');
                </script>"""
            )
        links = {
            "/navigation-start": other + original + "#part",
            "/navigation-chain": other + "/navigation-loricachain?gclid=discarded",
            "/navigation-tab": other + original + "#part",
            "/navigation-identity": f"http://via.bounce.test:{port}/navigation-login?state=opaque&gclid=x",
            "/navigation-order": f"http://via.bounce.test:{port}/navigation-checkout?gclid=x",
            "/navigation-same": original,
            "/navigation-signed": other + signed,
            "/navigation-hop": f"http://via.bounce.test:{port}/navigation-bounce",
            "/navigation-skip": "https://out.reddit.com/?url=https%3A%2F%2Fwww.example.org%2F",
        }
        start = '<title>ready</title><meta name="referrer" content="no-referrer">'
        style = 'style="position:fixed;inset:0;width:100%;height:100%"'
        if self.path == "/navigation-form":
            return self.repair_page(
                (
                    start
                    + f'<form method="post" action="{other}/navigation-post?gclid=x"><button {style}>Submit</button></form>'
                ).encode()
            )
        if self.path in links:
            target = 'target="_blank"' if self.path == "/navigation-tab" else ""
            return self.repair_page((start + f'<a href="{links[self.path]}" {target} {style}>Follow</a>').encode())
        self.send_error(404)

    def do_POST(self):
        if self.path == "/navigation-post?gclid=x":
            return self.repair_page(b"<title>posted-with-id</title>")
        if self.path == "/cosmetic-post":
            return self.repair_page(b"<title>posted</title>")
        self.send_error(404)

    def do_GET(self):
        if mode := getattr(self.server, "lorica_mode", ""):
            if self.server.signal_probe:
                if re.fullmatch(r"/lorica-signals-error-[0-9]{1,2}", self.path):
                    print(self.path, file=sys.stderr, flush=True)
                    return self.repair_page(b"")
                if self.path == "/lorica-signals-square.ttf":
                    body = self.server.signal_font
                    self.send_response(200)
                    self.send_header("Content-Type", "font/ttf")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                if self.path == "/lorica-signals-redirect":
                    self.send_response(302)
                    self.send_header("Location", "/lorica-signals-echo")
                    self.send_header("Accept-CH", "Sec-CH-Device-Memory, Device-Memory")
                    self.end_headers()
                    return
                if self.path == "/lorica-signals-echo":
                    return self.repair_page(self.signal_echo())
                if re.fullmatch(r"/lorica-signals-(local|hidden)-(skip|voices|unavailable)-(hint|nohint)", self.path):
                    self.server.signal_checks.append(self.path.removeprefix("/lorica-signals-"))
                    return self.repair_page(b"")
            if self.path in {"/cosmetic-control", "/lorica-frame", "/lorica-scope", "/lorica-scope-frame"}:
                page = Path(__file__).resolve().parent / "fixtures" / "lorica-graphics.html"
                reduced = mode in {"webgl", "both"}
                body = page.read_bytes().replace(b"window.REDUCED", json.dumps(reduced).encode())
                body = body.replace(b"/* SDK_MEDIA_PROBE */", self.server.media_probe)
                body = body.replace(b"/* SDK_SIGNAL_PROBE */", self.server.signal_probe)
                initial = self.signal_echo() if self.server.signal_probe else b"null"
                body = body.replace(b"window.INITIAL_SIGNALS", initial)
                body = body.replace(b"window.FAKE_CAPTURE", json.dumps(self.server.fake_capture).encode())
                body = body.replace(b"/* SDK_CANVAS_PROBE */", self.server.canvas_probe)
                return self.repair_page(body, accept_memory=bool(self.server.signal_probe))
            if self.path in {"/lorica-media-scoped", "/lorica-media-webgpu", "/lorica-media-unavailable"}:
                self.server.media_checks.append(self.path.removeprefix("/lorica-media-"))
                return self.repair_page(b"")
            if self.path == "/lorica-canvas-passed":
                self.server.canvas_checks += 1
                return self.repair_page(b"")
            if self.path == "/lorica-graphics-passed":
                self.server.graphics_passed = True
                return self.repair_page(b"")
        if self.path.startswith("/navigation-"):
            return self.navigation_fixture()
        if self.path in {"/cosmetic-16", "/cosmetic-17"}:
            count = int(self.path.removeprefix("/cosmetic-"))
            body = f'<title>frames-{count}</title><div class="aD-sLoT"></div>'.encode()
            return self.repair_page(body + b'<iframe src="/cosmetic-frame"></iframe>' * (count - 1))
        if self.path == "/cosmetic-form":
            return self.repair_page(
                b'<form method="post" action="/cosmetic-post"></form><script>document.forms[0].submit()</script>'
            )
        if self.path == "/cosmetic-reload":
            if not getattr(self.server, "repair_armed", False):
                self.server.repair_armed = True
                return self.repair_page(b"<title>repair-ready</title>")
            self.send_response(302)
            self.send_header("Location", f"http://tracker.aven.test:{self.server.server_port}/cosmetic-target")
            self.end_headers()
            return
        if self.path == "/cosmetic-target":
            return self.repair_page(b'<title>redirected</title><script src="/banner-ads-rotator/fixture.js"></script>')
        if self.path in {"/inline-document", "/binary.PDF", "/attachment"}:
            body = pdf_fixture()
            self.send_response(200)
            self.send_header(
                "Content-Type", "application/octet-stream" if self.path == "/binary.PDF" else "application/pdf"
            )
            if self.path == "/attachment":
                self.send_header("Content-Disposition", 'attachment; filename="aven-fixture.pdf"')
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if re.fullmatch(r"/network-pending-[0-9]+", self.path) and getattr(self.server, "network_markers", None):
            # Signal only once the request is on the wire. Hold the response until cancellation.
            marker = self.server.network_markers / self.path[1:]
            marker.touch()
            self.connection.settimeout(10)
            try:
                if self.connection.recv(1):
                    return
            except ConnectionResetError:
                pass
            except OSError:
                return
            marker.with_suffix(".closed").touch()
            return
        if self.path == "/folio-redirect":
            self.server.folio_redirects += 1
            self.send_response(302)
            self.send_header("Location", f"http://localhost:{self.server.server_port}/folio-external")
            self.end_headers()
            return
        if self.path == "/folio-external":
            self.server.folio_external += 1
            self.send_response(204)
            self.end_headers()
            return
        if self.path == "/folio-style.css":
            body = b"body{margin:0;min-height:100vh;background:linear-gradient(to right,#00c864 50%,#ffb000 50%)}"
            self.send_response(200)
            self.send_header("Content-Type", "text/css")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/folio-page":
            body = (
                b"<!doctype html><html><head><title>Field notes</title>"
                b'<meta name="description" content="A local study">'
                b'<meta property="og:image" content="/folio.png"><link rel="stylesheet" href="/folio-style.css">'
                b'<link rel="stylesheet" href="/folio-redirect"></head><body>'
                b'<script>document.body.style.background="black"</script></body></html>'
            )
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/folio.png":
            body = base64.b64decode(
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
            )
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/glance-colors":
            body = (
                "<!doctype html><title>Aven color fixture</title>"
                "<style>html,body{margin:0;width:100%;height:100%}body{display:flex}"
                "div{width:16.666667%;height:100%}</style>"
                + "".join(
                    f'<div style="background:{color}"></div>'
                    for color in ["#f00", "#0f0", "#00f", "#0ff", "#fff", "#000"]
                )
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path in ("/tab-opener-source", "/tab-opener-child", "/tab-opener-next"):
            page = self.path.removeprefix("/tab-")
            links = (
                '<a href="/tab-opener-child" target="_blank" rel="noopener">Open a new tab</a>'
                '<a href="/tab-opener-child">Command-click a new tab</a>'
                if page == "opener-source"
                else '<a href="/tab-opener-next">Continue in this tab</a>'
            )
            body = (
                f"<!doctype html><title>{page}</title>"
                "<style>body{margin:0}a{display:block;width:260px;height:60px;line-height:60px}</style>" + links
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/allow-error-retry":
            self.server.error_retry_ready = True
            self.send_response(204)
            self.end_headers()
            return
        if self.path == "/error-page-retry":
            if not self.server.error_retry_ready:
                self.close_connection = True
                return
            body = b"<!doctype html><title>aven-error-recovered</title><p>Connection restored.</p>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path.startswith("/fullscreen-event?") and len(self.path) < 2048:
            events = self.server.fullscreen_events
            if len(events) < 64:
                events.append(self.path)
            self.send_response(204)
            self.end_headers()
            return
        if self.path in self.html_pages:
            body = (Path(__file__).resolve().parent / "fixtures" / self.html_pages[self.path]).read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/developer-capture":
            body = (
                b"<!doctype html><title>Aven Capture Fixture</title>"
                b"<style>body{background:#135}main{position:fixed;left:20vw;top:20vh;"
                b"width:40vw;height:40vh;background:#f20}</style><main></main>"
            )
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/website-profile-redirect":
            self.send_response(302)
            self.send_header("Location", f"http://localhost:{self.server.server_port}/website-profile-target")
            self.end_headers()
            return
        if self.path == "/website-profile-target":
            self.server.website_profile_requests += 1
            cookie = self.headers.get("Cookie", "")
            correct = (
                "aven_session=private" in cookie
                and "aven_strict=" not in cookie
                and self.headers.get("Sec-Fetch-Site") == "cross-site"
                and self.server.website_profile_requests == 1
            )
            title = "bound-cookie-on-first-request" if correct else "incorrect-profile-request"
            body = f"<!doctype html><title>{title}</title>".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/reader-article":
            paragraph = "The observatory records changes in the sky across every season. " * 12
            body = (
                "<!doctype html><title>Aven Reader Fixture</title>"
                "<nav>Unrelated navigation</nav><article><h1>Aven Reader Fixture</h1>"
                f"<p>{paragraph}</p><h2>Winter notes</h2><p>{paragraph}</p></article>"
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/content-blocking-main":
            body = b"<!doctype html><title>unblocked-ad-domain</title><p>Top-level navigation remains allowed.</p>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/cleanup":
            body = (
                "<!doctype html><title>loading</title><main>Keep this content</main>"
                '<footer class="mw-footer-container">Optional footer</footer><script>setInterval(()=>{'
                'document.title=getComputedStyle(document.querySelector("footer")).display==="none"'
                '?"cleanup-hidden":"cleanup-visible"},40)</script>'
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'unsafe-inline'")
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/transparency-slow":
            time.sleep(2)
            self.send_response(204)
            self.end_headers()
            return
        if self.path == "/extension-popup-pending":
            self.server.extension_popup_pending_requests += 1
            self.server.extension_popup_release.wait(timeout=60)
            self.send_response(204)
            self.end_headers()
            return
        if self.path in ("/transparency-start", "/transparency-pending"):
            if self.path == "/transparency-pending":
                time.sleep(1)
            body = (
                "<!doctype html><html><head><script>"
                'const early=getComputedStyle(document.documentElement).getPropertyValue("--aven-transparency-ready").trim()==="yes";'
                'requestAnimationFrame(()=>{document.title=early&&document.readyState!=="complete"'
                '&&getComputedStyle(document.documentElement).backgroundColor==="rgba(0, 0, 0, 0)"'
                '?"transparent-before-load":"transparency-late"});'
                '</script></head><body><img src="/transparency-slow" alt=""></body></html>'
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.send_header(
                "Content-Security-Policy", "default-src 'self'; script-src 'unsafe-inline'; style-src 'none'"
            )
            self.end_headers()
            self.wfile.write(body[:15])
            self.wfile.flush()
            time.sleep(0.15)
            self.wfile.write(body[15:])
            return
        if self.path.startswith("/content-blocking-redirect"):
            self.send_response(302)
            self.send_header("Location", f"http://tracker.aven.test:{self.server.server_port}/a8c-analytics.js")
            self.end_headers()
            return
        if self.path.startswith(("/pagead/js/adsbygoogle.js", "/a8c-analytics.js", "/banner-ads-rotator/")):
            body = b"/* harmless local blocker fixture */"
            self.send_response(200)
            self.send_header("Content-Type", "text/javascript")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path.startswith("/content-blocking"):
            port = self.server.server_port
            script = (
                "<script>const load=url=>new Promise(resolve=>{const s=document.createElement('script');"
                "s.onload=()=>resolve(1);s.onerror=()=>resolve(0);s.src=url;document.head.append(s)});"
                "const result=Promise.all(["
                f"load('http://pagead2.googlesyndication.com:{port}/pagead/js/adsbygoogle.js'),"
                f"load('http://tracker.aven.test:{port}/a8c-analytics.js'),"
                "load('/content-blocking-redirect')]).then(values=>values.join(''));</script>"
            )
            if self.path.startswith("/content-blocking-child"):
                body = script + "<script>result.then(blocking=>parent.postMessage({blocking},'*'))</script>"
            else:
                body = (
                    "<title>loading</title>"
                    + script
                    + "<script>const loadID=crypto.randomUUID();addEventListener('message',async event=>{"
                    "if(event.source===document.querySelector('iframe').contentWindow && event.data.blocking)"
                    "document.title='blocking-'+await result+'-'+event.data.blocking+'-'+loadID})</script>"
                    f'<iframe src="http://localhost:{port}/content-blocking-child"></iframe>'
                )
            data = body.encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if self.path in ("/transparency", "/transparency.css"):
            if self.path.endswith(".css"):
                content_type = "text/css"
                body = (
                    "html,body,main{background:rgb(35,45,55)!important;color:white}"
                    "button{background:rgb(80,90,100);color:white;--aven-normal:site;--aven-important:site!important}"
                )
            else:
                content_type = "text/html"
                body = (
                    '<link rel="stylesheet" href="/transparency.css"><title>loading</title>'
                    "<main><h1>Transparent content fixture</h1><button>Opaque control</button></main>"
                    "<script>setInterval(()=>{"
                    'const clear=[document.documentElement,document.body,document.querySelector("main")]'
                    '.every(e=>getComputedStyle(e).backgroundColor==="rgba(0, 0, 0, 0)");'
                    'const custom=getComputedStyle(document.querySelector("main")).getPropertyValue("--aven-custom").trim()==="applied";'
                    'const button=getComputedStyle(document.querySelector("button"));'
                    'const cascade=!custom||(button.getPropertyValue("--aven-normal").trim()==="custom"'
                    '&&button.getPropertyValue("--aven-important").trim()==="custom");'
                    'document.title=(clear?"transparent":"opaque")+(custom?"-custom":"")+'
                    '(cascade&&button.backgroundColor==="rgb(80, 90, 100)"&&button.color==="rgb(255, 255, 255)"?"-readable":"-broken");'
                    "},40)</script>"
                )
            data = body.encode()
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header(
                "Content-Security-Policy", "default-src 'self'; script-src 'unsafe-inline'; style-src 'self'"
            )
            self.end_headers()
            self.wfile.write(data)
            return
        if self.path == "/tab-media":
            body = (Path(__file__).resolve().parent / "fixtures/tab-media.html").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/permissions":
            body = (
                "<title>permissions-ready</title><style>button{position:absolute;left:10px;width:110px;height:42px}"
                "#location{top:10px}#notifications{top:65px}</style>"
                '<button id="location">Location</button><button id="notifications">Notifications</button><script>'
                'document.querySelector("#location").onclick = () => navigator.geolocation.getCurrentPosition('
                '() => document.title = "location-granted", error => document.title = "location-error-" + error.code);'
                'document.querySelector("#notifications").onclick = async () => {'
                'document.title = "notifications-" + await Notification.requestPermission();'
                "};</script>"
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/pip":
            body = (Path(__file__).resolve().parent / "fixtures/pip.html").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        media_files = {
            "/protected-media": ("protected-media.html", "text/html; charset=utf-8"),
            "/protected-media.mp4": ("encrypted-h264.mp4", "video/mp4"),
            "/protected-audio.mp4": ("encrypted-aac.mp4", "audio/mp4"),
            "/native-media.mp4": ("native-media.mp4", "video/mp4"),
            "/native-audio.aac": ("native-audio.aac", "audio/aac"),
        }
        if self.path in media_files:
            name, mime = media_files[self.path]
            body = (Path(__file__).resolve().parent / "fixtures" / name).read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/download":
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Disposition", 'attachment; filename="aven-download-fixture.txt"')
            self.send_header("Content-Length", str(2 * 1024 * 1024))
            self.end_headers()
            try:
                for _ in range(64):
                    self.wfile.write(b"A" * 32768)
                    self.wfile.flush()
                    time.sleep(0.06)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if isinstance(self.server.socket, ssl.SSLSocket):
            self.server.requests += 1
        self.send_response({"/command-history-404": 404, "/command-history-500": 500}.get(self.path, 200))
        self.send_header(
            "Content-Type",
            {"/favicon.svg": "image/svg+xml", "/live-folder-feed": "application/rss+xml"}.get(
                self.path, "text/html; charset=utf-8"
            ),
        )
        self.send_header("Cache-Control", "no-store")
        if self.path == "/favicon.svg":
            body = '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><path fill="#1945D8" d="M0 0h16v16H0z"/></svg>'
        elif self.path == "/live-folder-feed":
            body = '<rss version="2.0"><channel><title>Aven fixture</title><item><guid>fixture-article</guid><title>Aven fixture article</title><link>https://example.test/article</link></item></channel></rss>'
        elif self.path == "/command-history":
            body = '<link rel="icon" href="/favicon.svg"><title>Aven historical page</title><p>History fixture</p>'
        elif self.path in ("/command-history-404", "/command-history-500"):
            code = self.path.rsplit("-", 1)[1]
            body = f'<link rel="icon" href="/favicon.svg"><title>Aven history error {code}</title><p>Error fixture</p>'
        elif self.path in ("/private-regular", "/private-write", "/private-read"):
            value = {"/private-regular": "regular", "/private-write": "private"}.get(self.path)
            write = (
                f'document.cookie="aven_session={value}; SameSite=Lax; Path=/";'
                f'document.cookie="aven_strict={value}; SameSite=Strict; Path=/";'
                f'localStorage.setItem("aven_session","{value}");'
                if value
                else ""
            )
            body = (
                "<title>checking</title><script>"
                'const cookie=document.cookie.match(/(?:^|; )aven_session=([^;]*)/)?.[1]||"empty";'
                'document.title=cookie+"-"+(localStorage.getItem("aven_session")||"empty");'
                f"{write}</script><h1>Private browsing fixture</h1>"
            )
        elif self.path == "/start":
            self.send_header("Set-Cookie", "aven_smoke=one; SameSite=Lax; Path=/")
            body = (
                '<link rel="icon" href="/favicon.svg"><title>loading</title><script>'
                'function ready(){if(innerWidth>=600&&innerHeight>=400){document.title="script-ready"}'
                'else{document.title="viewport:"+innerWidth+"x"+innerHeight;requestAnimationFrame(ready)}}'
                "requestAnimationFrame(ready)</script><h1>Chromium renderer fixture</h1>"
            )
        elif self.path == "/quick-view-links":
            body = (
                "<title>quick-view-links</title><style>a{position:absolute;left:20px;width:220px;height:28px;display:block}</style>"
                '<a style="top:20px" href="/quick-view-page">Regular link</a>'
                '<a style="top:70px" target="_blank" href="/quick-view-page?capture=1">New tab link</a>'
                '<a style="top:120px" href="/quick-view-page" onclick="window.open(this.href);return false">New window link</a>'
            )
        elif self.path == "/quick-view-hover":
            body = (
                "<title>quick-view-hover</title>"
                "<style>a{position:absolute;left:20px;width:220px;height:28px;display:block}</style>"
                '<a style="top:20px" href="/quick-view-style">Local link</a>'
                '<a style="top:70px" href="/website-profile-redirect">Profile redirect</a>'
            )
        elif self.path == "/quick-view-style":
            body = (
                "<title>quick-view-style-loading</title>"
                "<style>html,body{background:rgb(44,88,132)}</style><script>"
                "function sample(){const css=getComputedStyle(document.documentElement);"
                'document.title=css.backgroundColor==="rgb(44, 88, 132)"'
                '&&!css.getPropertyValue("--aven-test-style")'
                '?(innerWidth>=850&&innerHeight>=490?"quick-view-native-style-large-viewport":"quick-view-native-style")'
                ':"quick-view-custom-style";'
                "requestAnimationFrame(sample)}requestAnimationFrame(sample);"
                "</script><p>Quick View style fixture</p>"
            )
        elif self.path == "/quick-view-child":
            body = "<title>quick-view-child</title><p>Opened in the preview</p>"
        elif self.path.startswith("/quick-view-page"):
            body = (
                '<title>quick-view-ready</title><input autofocus value="retained state"><script>'
                'if(location.search){addEventListener("keydown",e=>{if(e.key==="Escape"){e.preventDefault();e.stopPropagation();document.title="quick-view-captured"}},true)}'
                "</script><h1>Quick View fixture</h1>"
                '<a style="position:absolute;top:150px;left:20px;width:220px;height:28px" '
                'href="/quick-view-child" target="_blank">Continue in preview</a>'
            )
        elif self.path == "/viewport-size":
            body = (
                "<!doctype html><script>let timer;"
                'const report=()=>document.title="viewport:"+innerWidth+"x"+innerHeight;'
                'addEventListener("resize",()=>{clearTimeout(timer);timer=setTimeout(report,40)});'
                "report()</script>"
            )
        elif self.path == "/shortcuts":
            self.server.shortcut_requests = getattr(self.server, "shortcut_requests", 0) + 1
            body = (
                f"<title>shortcut-page-{self.server.shortcut_requests}</title><p>needle</p><p>needle</p><p>needle</p>"
            )
        elif self.path == "/extension-frames":
            body = (
                "<title>Aven framed login fixture</title><h1>Extension frame access</h1>"
                '<iframe title="Same-site login" src="/extension-login"></iframe>'
                f'<iframe id="cross" title="Cross-site login" '
                f'src="http://localhost:{self.server.server_port}/extension-login"></iframe>'
            )
        elif self.path.startswith("/extension-login"):
            body = (
                "<title>Aven login fields</title><main></main><script>setTimeout(() => {"
                'document.querySelector("main").innerHTML = '
                '\'<form><label>Username<input autocomplete="username"></label>'
                '<label>Password<input type="password" autocomplete="current-password"></label></form>\';'
                "}, 100);</script>"
            )
        elif self.path == "/first":
            body = "<title>first-ready</title><h1>First warm tab</h1>"
        else:
            title = "next-one" if "aven_smoke=one" in self.headers.get("Cookie", "") else "next-empty"
            body = f"<title>{title}</title><h1>{title}</h1>"
        self.end_headers()
        self.wfile.write(body.encode())

    def log_message(self, *args):
        pass


def verify_helper_sandboxes(process, wrapper, deadline):
    check = ctypes.CDLL(None).sandbox_check
    check.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int)
    check.restype = ctypes.c_int
    wrapper_path = ctypes.c_char_p(os.fsencode(wrapper.resolve(strict=True)))
    required = {"renderer", "gpu", "network"}
    seen = set()
    starting = {}
    while process.poll() is None and time.monotonic() < deadline:
        process_rows = subprocess.check_output(["/bin/ps", "-axo", "pid=,ppid="], text=True)
        children = [
            pid for pid, parent in (row.split() for row in process_rows.splitlines()) if int(parent) == process.pid
        ]
        if children:
            # Inspect command lines only for children of the disposable browser.
            child_rows = subprocess.run(
                ["/bin/ps", "-ww", "-p", ",".join(children), "-o", "pid=,command="],
                check=False,
                capture_output=True,
                text=True,
            ).stdout
            for row in child_rows.splitlines():
                pid, *command = row.split()
                if "--type=renderer" in command:
                    role = "renderer"
                elif "--type=gpu-process" in command:
                    role = "gpu"
                elif "--utility-sub-type=network.mojom.NetworkService" in command:
                    role = "network"
                else:
                    continue
                # Darwin's path filter is 1. Chromium uses filter 0 to query sandbox presence.
                checks = (
                    check(int(pid), None, 0),
                    check(int(pid), b"file-read-data", 1, wrapper_path),
                    check(int(pid), b"file-map-executable", 1, wrapper_path),
                )
                if -1 in checks:  # A helper may have exited during the query.
                    continue
                if checks[0] == 0:
                    now = time.monotonic()
                    if now - starting.setdefault(pid, now) < 2:
                        continue  # Seatbelt is installed inside the helper's entry point.
                if checks != (1, 1, 1):
                    raise RuntimeError(f"Unexpected {role} sandbox state, wrapper read and mapping results: {checks}")
                seen.add(role)
            if required <= seen:
                return sorted(seen)
        time.sleep(0.5)
    raise RuntimeError(f"Could not verify helper sandbox policies for {', '.join(sorted(required - seen))}")


def media_test_switches(*, headless, history_only):
    switches = ["--use-fake-device-for-media-stream"]
    if headless and history_only:
        # The isolated history test has no permission UI or external ICE servers.
        # Chromium gates non-default interfaces (including loopback) on media
        # permission. Leave the interactive permission tests on their real path.
        switches.extend(["--use-fake-ui-for-media-stream", "--allow-loopback-in-peer-connection"])
    return switches


MEETING_PIP_CHECKS = {
    "meeting-pip",
    "meeting-pip-chat",
    "meeting-pip-size-toggle",
    "meeting-pip-participant-navigation",
    "meeting-pip-links",
    "meeting-pip-resize",
    "meeting-pip-unsupported",
    "meeting-pip-lock",
    "pip-dismissal",
}
PIP_CHECKS = {
    *MEETING_PIP_CHECKS,
    "video-pip",
    "video-pip-close-pauses",
    "video-pip-size-toggle",
    "automatic-video-pip",
    "automatic-app-video-pip",
    "muted-video-pip-excluded",
    "document-pip",
    "pip-return-to-space",
    "pip-interaction-keeps-focus",
}


def main(
    app,
    expected_version,
    pip_only=False,
    meeting_pip_only=False,
    roadmap_only=False,
    tab_media_only=False,
    website_profiles_only=False,
    quick_view_hover_only=False,
    developer_mode_only=False,
    protected_page_only=False,
    private_storage_only=False,
    private_storage_interactive=False,
    media_panel_only=False,
    check_helper_sandboxes=False,
    history_only=False,
    module_settings_only=False,
    arc_import_only=False,
    renderer_stability_only=False,
    tab_switch_only=False,
    glance_focus_only=False,
    glance_colors_only=False,
    full_page_only=False,
    cosmetic_only=False,
    folio_only=False,
    pdf_only=False,
    fullscreen_only=False,
    dock_only=False,
    extension_actions_only=False,
    error_page_only=False,
    headless=False,
    virtual_media=False,
):
    app = Path(app).resolve()
    executable = app / "Contents/MacOS/Aven"
    if cosmetic_only and (
        not headless
        or b"aven-local-headless-cosmetic-v1" not in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes()
    ):
        raise RuntimeError("Cosmetic checks require a compatible hidden build. No app was launched.")
    if full_page_only and (
        not headless
        or b"aven-local-headless-full-page-v1" not in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes()
    ):
        raise RuntimeError("Full-page checks require a compatible hidden build. No app was launched.")
    if folio_only and not headless:
        raise RuntimeError("Folio checks require hidden mode; no app was launched.")
    if module_settings_only and (
        not headless or b"aven-local-headless-modules-v1" not in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes()
    ):
        raise RuntimeError("Module checks require the hidden example build; no app was launched.")
    if headless:
        require_headless_app(app, folio_only=folio_only)
        if pdf_only and b"aven-local-headless-pdf-v1" not in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes():
            raise RuntimeError("This build cannot run hidden PDF checks; no app was launched.")
        if (
            glance_colors_only
            and b"aven-local-headless-glance-colors-v1" not in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes()
        ):
            raise RuntimeError("This build cannot run hidden Glance color checks; no app was launched.")
    mode = os.environ.get("AVEN_SMOKE_LORICA_ADVANCED", "") if cosmetic_only else ""
    if mode not in {"", "control", "webgl", "aliases", "both"}:
        raise ValueError("Unknown Lorica experiment")
    server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
    server.canvas_checks = 0
    server.canvas_probe = b""
    server.media_probe = b""
    server.media_checks = []
    server.signal_probe = b""
    server.signal_checks = []
    signals = os.environ.get("AVEN_SMOKE_LORICA_SIGNALS", "") if mode else ""
    if signals not in {"", "1", "devices"}:
        raise ValueError("Unknown Lorica signals experiment")
    server.fake_capture = signals == "devices"
    lorica_media = os.environ.get("AVEN_SMOKE_LORICA_MEDIA", "") if mode else ""
    if lorica_media not in {"", "1", "swiftshader"}:
        raise ValueError("Unknown Lorica media experiment")
    if mode and (signals or lorica_media or os.environ.get("AVEN_SMOKE_LORICA_CANVAS") == "1"):
        locator = Path(__file__).resolve().parents[1] / "chromium/adblock/sdk.py"
        sdk = Path(subprocess.check_output([sys.executable, locator], text=True).strip()).parent
        server.canvas_probe = (sdk / "tests/canvas.js").read_bytes()
        if signals:
            server.signal_probe = (sdk / "tests/signals.js").read_bytes()
            server.signal_font = (sdk / "tests/square.ttf").read_bytes()
        if lorica_media:
            server.media_probe = (sdk / "tests/media.js").read_bytes()
    server.lorica_mode = mode
    server.graphics_passed = False
    server.website_profile_requests = 0
    server.folio_redirects = 0
    server.folio_external = 0
    server.fullscreen_events = []
    server.extension_popup_pending_requests = 0
    server.error_retry_ready = False
    server.extension_popup_release = threading.Event()
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    process = None
    tls_server = None
    tls_worker = None
    try:
        with tempfile.TemporaryDirectory(prefix="aven-smoke-") as temporary:
            temporary = Path(temporary)
            result = temporary / "result.json"
            if history_only:
                server.network_markers = temporary
            (temporary / "Downloads").mkdir()
            media = temporary / "Media"
            media.mkdir()
            (media / "media-fixture.svg").write_text(
                '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="200"><rect width="300" height="200" fill="#dce8f1"/><circle cx="150" cy="100" r="55" fill="#376c91"/></svg>'
            )
            (temporary / "navigation.html").write_text(
                "<title>local-page-ready</title><h1>Local navigation fixture</h1>"
            )
            certificate = temporary / "certificate.pem"
            key = temporary / "key.pem"
            subprocess.run(
                [
                    "/usr/bin/openssl",
                    "req",
                    "-x509",
                    "-newkey",
                    "rsa:2048",
                    "-nodes",
                    "-days",
                    "1",
                    "-subj",
                    "/CN=localhost",
                    "-keyout",
                    str(key),
                    "-out",
                    str(certificate),
                ],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
            )
            tls_server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
            tls_server.requests = 0
            context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
            context.minimum_version = ssl.TLSVersion.TLSv1_2
            context.load_cert_chain(certificate, key)
            navigation_hosts = set()
            if cosmetic_only:

                def note_host(_socket, name, _context):
                    if name in ("out.reddit.com", "www.example.org", "upgrade.aven.test"):
                        navigation_hosts.add(name)

                context.set_servername_callback(note_host)
            tls_server.socket = context.wrap_socket(tls_server.socket, server_side=True)
            tls_worker = threading.Thread(target=tls_server.serve_forever, daemon=True)
            tls_worker.start()
            env = (
                {"PATH": os.defpath, "TMPDIR": str(temporary) + "/", "CFFIXED_USER_HOME": str(temporary)}
                if check_helper_sandboxes
                else os.environ.copy()
            )
            env["AVEN_WORKSPACE_PATH"] = str(temporary / "workspace.json")
            env["AVEN_MEDIA_FIXTURE_DIR"] = str(media)
            extensions = temporary / "extensions"
            shutil.copytree(Path(__file__).parent / "fixtures/extensions", extensions)
            popup_html = extensions / "popup/popup.html"
            popup_html.write_text(
                popup_html.read_text().replace(
                    "__AVEN_PENDING_POPUP__", f"http://127.0.0.1:{server.server_port}/extension-popup-pending"
                )
            )
            args = [
                str(executable),
                "--no-first-run",
                "--no-default-browser-check",
                "--no-startup-window",
                "--disable-sync",
                "--disable-background-networking",
                "--use-mock-keychain",
                "--mute-audio",
                *media_test_switches(headless=headless, history_only=history_only),
                "--load-extension=" + ",".join(str((extensions / name).resolve()) for name in ("popup", "button")),
                "--host-resolver-rules=MAP pagead2.googlesyndication.com 127.0.0.1, MAP tracker.aven.test 127.0.0.1",
                f"--user-data-dir={temporary / 'profiles'}",
                f"--aven-smoke-result={result}",
                f"--aven-smoke-url=http://127.0.0.1:{server.server_port}",
                f"--aven-smoke-bad-tls-url=https://127.0.0.1:{tls_server.server_port}",
                "about:blank",
            ]
            if headless:
                args.append("--aven-smoke-headless")
            if virtual_media:
                # A disposable Tart guest may have neither a working multicast resolver nor an audio sink.
                # Keep real permission prompts, codec negotiation and playback checks.
                args.extend(["--disable-features=WebRtcHideLocalIpsWithMdns", "--disable-audio-output"])
            if pip_only:
                args.append("--aven-smoke-pip-only")
            if meeting_pip_only:
                args.append("--aven-smoke-meeting-pip-only")
            if roadmap_only:
                args.append("--aven-smoke-roadmap-only")
            if tab_media_only:
                args.append("--aven-smoke-tab-media-only")
            if website_profiles_only:
                args.append("--aven-smoke-website-profiles-only")
            if module_settings_only:
                args.append("--aven-smoke-module-settings-only")
            if history_only:
                args.append("--aven-smoke-history-only")
            if arc_import_only:
                args.append("--aven-smoke-arc-import-only")
            if quick_view_hover_only:
                args.append("--aven-smoke-quick-view-hover-only")
            if developer_mode_only:
                args.append("--aven-smoke-developer-mode-only")
            if protected_page_only:
                args.append("--aven-smoke-protected-page-only")
            if private_storage_only:
                args.append("--aven-smoke-private-storage-only")
                if private_storage_interactive:
                    args.append("--aven-smoke-private-storage-interactive")
            if media_panel_only:
                args.append("--aven-smoke-media-panel-only")
            if renderer_stability_only:
                args.append("--aven-smoke-renderer-stability-only")
            if tab_switch_only:
                args.append("--aven-smoke-tab-switch-only")
            if folio_only:
                args.append("--aven-smoke-folio-only")
            if pdf_only:
                args.append("--aven-smoke-pdf-only")
            if cosmetic_only:
                env.update(HOME=str(temporary), CFFIXED_USER_HOME=str(temporary))
                # NSArgumentDomain parses plain NO as a string. Pass a typed Boolean
                # so the list service uses the packaged lists without downloads.
                disabled = '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><false/></plist>'
                args.extend(["--aven-smoke-cosmetic-only", "-AvenAutomaticallyUpdates", disabled])
                args.append("--no-proxy-server")
                if server.fake_capture:
                    index = args.index("--use-fake-device-for-media-stream")
                    args[index] += "=device-count=2"
                    args.append("--use-fake-ui-for-media-stream")
                if lorica_media == "swiftshader":
                    args.extend(["--use-gl=angle", "--use-angle=swiftshader-webgl", "--enable-unsafe-swiftshader"])
                if mode == "both" and os.environ.get("AVEN_SMOKE_LORICA_DEFAULTS") == "1":
                    enabled = disabled.replace("<false/>", "<true/>")
                    args.extend(["-AvenDNSAliases", enabled, "-AvenReduceWebGL", enabled])
                else:
                    if mode in {"aliases", "both"}:
                        args.append("--aven-dns-aliases")
                    if mode in {"webgl", "both"}:
                        args.append("--aven-reduce-webgl")
                resolver = next(i for i, arg in enumerate(args) if arg.startswith("--host-resolver-rules="))
                args[resolver] += (
                    ", MAP cosmetic.aven.test 127.0.0.1, MAP shop.destination.test 127.0.0.1, MAP via.bounce.test 127.0.0.1"
                )
                args[resolver] += ", MAP probe.graphics.test 127.0.0.1, MAP other.graphics.test 127.0.0.1"
                for host in ("out.reddit.com", "www.example.org", "upgrade.aven.test"):
                    args[resolver] += f", MAP {host} 127.0.0.1:{tls_server.server_port}"
            if full_page_only:
                args.append("--aven-smoke-full-page-only")
            if glance_colors_only:
                args.append("--aven-smoke-glance-colors-only")
            if glance_focus_only:
                args.append("--aven-smoke-glance-focus-only")
            if fullscreen_only:
                args.extend(["--aven-smoke-fullscreen-only", "-warnBeforeQuitting", "YES"])
            if dock_only:
                args.append("--aven-smoke-dock-only")
            if extension_actions_only:
                args.append("--aven-smoke-extension-actions-only")
            if error_page_only:
                args.append("--aven-smoke-error-page-only")
                args.append("--host-resolver-rules=MAP error.aven.invalid ~NOTFOUND")
                scheme = "0" if os.environ.get("AVEN_ERROR_PAGE_DARK") == "1" else "1"
                args.append("--blink-settings=preferredColorScheme=" + scheme)
            if check_helper_sandboxes:
                profiles = temporary / "profiles"
                profiles.mkdir()
                (profiles / "Local State").write_text(
                    json.dumps(
                        {"net": {"network_service_failed_launch_major_version": int(expected_version.split(".")[0])}}
                    )
                )
                args.append("--enable-features=NetworkServiceInProcess,RestartNetworkServiceUnsandboxedForFailedLaunch")
            with (temporary / "process.log").open("w+") as log:
                process = subprocess.Popen(args, env=env, stdout=log, stderr=log, start_new_session=True)
                deadline = time.monotonic() + 600
                if check_helper_sandboxes:
                    helpers = verify_helper_sandboxes(process, app / "Contents/Frameworks/AvenUI.dylib", deadline)
                try:
                    # Cold macOS validation of component libraries precedes the UI test's own deadline.
                    code = process.wait(timeout=max(0, deadline - time.monotonic()))
                except subprocess.TimeoutExpired as error:
                    os.killpg(process.pid, signal.SIGTERM)
                    try:
                        process.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait()
                    log.seek(0)
                    raise RuntimeError(
                        f"Chromium smoke test timed out during startup or shutdown: {log.read()[-8000:]}"
                    ) from error
                finally:
                    if private_storage_only and process.poll() is not None:
                        seal_private_storage_fixture(temporary)
                if code != 0 or not result.exists():
                    log.seek(0)
                    raise RuntimeError(f"Aven smoke test failed ({code}): {log.read()[-8000:]}")
                report = json.loads(result.read_text())
                if headless and (
                    report.get("headless") is not True or report.get("headlessProtocol") != "aven-local-headless-v1"
                ):
                    raise RuntimeError("The app did not execute the local headless protocol")
                expected = {
                    "bridge-version",
                    "renderer-javascript",
                    "native-view-host",
                    "navigation",
                    "web-transparency",
                    "web-transparency-document-start",
                    "web-transparency-initial-background",
                    "web-cleanup",
                    "content-blocking",
                    "content-blocking-counts",
                    "native-extension-actions",
                    "extension-popup-click-new-tab",
                    "extension-permission-prompt-and-contexts",
                    "native-password-suggestion-setting",
                    "same-profile-cookies",
                    "profile-isolation",
                    "favicon",
                    "certificate-errors",
                    "native-certificate-inspection",
                    "swiftui-host-layout",
                    "native-window-visible",
                    "native-menu-surface",
                    "native-header-alignment",
                    "space-profile-reassignment",
                    "page-audio-muting",
                    "split-view-hosts",
                    "split-page-focus",
                    "split-three-native-tiles",
                    "split-four-native-tiles",
                    "split-tile-drag",
                    "split-hover-controls",
                    "split-tile-drag-columns",
                    "split-tile-drag-reorientation",
                    "split-shortcut-commands",
                    "split-sidebar-row-drops",
                    "split-sidebar-web-orientations",
                    "download-progress",
                    "download-pause-resume",
                    "download-completion",
                    "download-index-search",
                    "download-file-sync",
                    "protected-content-default",
                    "encrypted-media-playback",
                    "h264-aac-codecs",
                    "progressive-mp4-adts",
                    "web-audio-aac",
                    "webrtc-h264-vp8-opus",
                    "widevine-license-gate",
                    "internal-page-navigation",
                    "local-file-navigation",
                    "source-navigation",
                    "sidebar-auto-hide-layout",
                    "shortcut-menu-bindings",
                    "private-browsing-isolation",
                    "private-extension-consent",
                    "find-in-page",
                    "page-zoom",
                    "force-reload",
                    "developer-tools-inline",
                    "source-command-inline",
                    "remote-debugging-runtime",
                    "remote-debugging-approval",
                    "remote-debugging-protocol",
                    "window-translucency",
                    "native-load-progress",
                    "native-connection-security",
                    "sidebar-library-layout",
                    "sidebar-hover-corridor",
                    "site-settings-navigation",
                    "extension-manager-navigation",
                    "native-profile-settings",
                    "native-autofill-settings",
                    "command-history-search",
                    "command-history-profile-isolation",
                    "command-history-favicon",
                    "command-history-http-errors",
                    "command-history-after-error",
                    "glance-page-transfer",
                    "quick-view-dismissal",
                    "quick-view-triggers",
                    "quick-view-captured-escape",
                    "quick-view-maximize",
                    "quick-view-layout",
                    "quick-view-new-tab-link",
                    "web-context-menu",
                    "tab-incidental-audio-excluded",
                    "tab-incidental-pip-excluded",
                    "tab-audio-controls",
                    "tab-video-controls",
                    "tab-media-lifecycle",
                    *PIP_CHECKS,
                    "media-device-permission",
                    "media-device-denial",
                    "site-permission-bubble",
                }
                if extension_actions_only:
                    expected = {
                        "bridge-version",
                        "native-extension-actions",
                        "extension-popup-click-new-tab",
                        "extension-permission-prompt-and-contexts",
                        "native-password-suggestion-setting",
                    }
                if pip_only:
                    expected = {"bridge-version", *PIP_CHECKS}
                if meeting_pip_only:
                    expected = {"bridge-version", *MEETING_PIP_CHECKS}
                if roadmap_only:
                    expected = {
                        "bridge-version",
                        "mirrored-windows",
                        "navigation-restore",
                        "reader-mode",
                        "native-autofill-settings",
                        "rapid-window-resize",
                    }
                if tab_media_only:
                    expected = {
                        "bridge-version",
                        "tab-incidental-audio-excluded",
                        "tab-incidental-pip-excluded",
                        "tab-audio-controls",
                        "tab-video-controls",
                        "tab-media-lifecycle",
                    }
                if renderer_stability_only:
                    expected = {
                        "bridge-version",
                        "renderer-dom-move-image-decode",
                        "renderer-resize-visibility",
                        "renderer-painted-frame",
                    }
                if glance_focus_only:
                    expected = {
                        "bridge-version",
                        "glance-direct-activation",
                        "glance-external-direct-activation",
                        "glance-reuse-direct-activation",
                        "glance-dock-reopen-and-window-list",
                    }
                if dock_only:
                    expected = {
                        "bridge-version",
                        "dock-native-window-menu",
                        "dock-browser-window-listed",
                        "dock-window-selected",
                        "dock-closed-window-removed",
                    }
                if fullscreen_only:
                    expected = {
                        "bridge-version",
                        "fullscreen-element-and-script-exit",
                        "fullscreen-nested-frame-origin",
                        "fullscreen-browser-exit",
                        "fullscreen-video-and-escape",
                        "fullscreen-quit-cancel",
                        "fullscreen-hidden-page-exit",
                        "fullscreen-lock-exit",
                        "fullscreen-navigation-exit",
                    }
                if tab_switch_only:
                    expected = {
                        "bridge-version",
                        "tab-switch-native-handoff",
                        "tab-switch-no-transition",
                        "space-swipe-page-before-settling",
                        "space-switch-native-handoff",
                        "drawer-back-swipe-transition",
                    }
                if website_profiles_only:
                    expected = {
                        "bridge-version",
                        "website-profile-storage-isolation",
                        "website-profile-redirect-before-request",
                    }
                if folio_only:
                    if server.folio_redirects < 2 or server.folio_external:
                        raise RuntimeError(f"Folio asset redirects attempted {server.folio_redirects}, followed {server.folio_external}")
                    expected = {
                        "bridge-version",
                        "folio-command-split",
                        "folio-split-header",
                        "folio-viewport-cache",
                        "folio-image-cache",
                        "folio-drop-destination",
                        "folio-paste-preview",
                        "folio-provider-parity",
                        "folio-image-paste",
                        "folio-inline-layout",
                        "folio-rich-text",
                    }
                if pdf_only:
                    expected = {
                        "bridge-version",
                        "pdf-inline",
                        "pdf-binary",
                        "pdf-attachment",
                        "pdf-downloads",
                        "pdf-preview",
                        "pdf-exit",
                    }
                if cosmetic_only:
                    expected = {
                        "bridge-version",
                        "aven-local-headless-cosmetic-v1",
                        "cosmetic-policy",
                        "cosmetic-navigation",
                        "cosmetic-counts",
                        "cosmetic-repairs",
                        "cosmetic-repair-boundaries",
                    }
                    if b"aven-lorica-controls-v1" in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes():
                        expected.add("aven-lorica-controls-v1")
                        if b"aven-lorica-navigation-v1" in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes():
                            expected.add("aven-lorica-navigation-v1")
                            targets = {"www.example.org"}
                            if b"aven-lorica-permissions-v1" in (app / "Contents/Frameworks/AvenUI.dylib").read_bytes():
                                expected.add("aven-lorica-permissions-v1")
                                targets.add("upgrade.aven.test")
                            if report.get("passed") and navigation_hosts != targets:
                                raise RuntimeError("Unexpected navigation TLS hosts")
                    ui = (app / "Contents/Frameworks/AvenUI.dylib").read_bytes() if mode else b""
                    if b"lorica-scope-fixture" in ui or b"lorica-private" in ui:
                        expected.add("lorica-private")
                        if b"lorica-scope-fixture" in ui:
                            expected.add("lorica-scope-fixture")
                        if os.environ.get("AVEN_SMOKE_LORICA_LIVE") == "1":
                            expected.add("lorica-live-https")
                    if os.environ.get("AVEN_SMOKE_LORICA_PACKS") == "1":
                        expected.add("aven-lorica-packs-v1")
                if full_page_only:
                    expected = {
                        "bridge-version",
                        "aven-local-headless-full-page-v1",
                        "full-page-retry",
                        "full-page-pixels",
                    }
                if glance_colors_only:
                    expected = {"bridge-version", "glance-renderer-colors"}
                if arc_import_only:
                    expected = {
                        "bridge-version",
                        "arc-password-anonymous-descriptor",
                        "arc-password-conflicts-kept",
                        "arc-password-profile-isolation",
                        "arc-cookie-profile-isolation",
                        "live-folder-native-feed-refresh",
                    }
                if module_settings_only:
                    expected = {
                        "bridge-version",
                        "module-settings-mount",
                        "module-settings-resize-theme",
                        "module-settings-navigation",
                        "module-settings-remount-close",
                        "aven-local-headless-modules-v1",
                    }
                if history_only:
                    expected = {
                        "bridge-version",
                        "network-request-cleanup",
                        "encrypted-media-playback",
                        "h264-aac-codecs",
                        "progressive-mp4-adts",
                        "web-audio-aac",
                        "webrtc-h264-vp8-opus",
                        "widevine-license-gate",
                        "command-history-search",
                        "command-history-profile-isolation",
                        "command-history-favicon",
                        "command-history-http-errors",
                        "command-history-after-error",
                        "tab-opener-target-blank",
                        "tab-opener-command-click",
                        "tab-opener-background-toast",
                    }
                if quick_view_hover_only:
                    expected = {
                        "bridge-version",
                        "quick-view-hover-trigger",
                        "quick-view-preview-fills-card",
                        "quick-view-hover-profile-isolation",
                        "quick-view-expand-live-page",
                        "quick-view-style-isolation",
                    }
                if developer_mode_only:
                    expected = {
                        "bridge-version",
                        "developer-toolbar",
                        "developer-screenshot",
                        "developer-region-interaction",
                        "developer-tools",
                        "developer-pane-isolation",
                        "developer-pane-toolbar-layout",
                        "site-permission-bubble",
                    }
                if protected_page_only:
                    expected = {
                        "bridge-version",
                        "protected-page-hidden",
                        "protected-page-muted",
                        "protected-page-capture-denied",
                        "protected-page-resumed",
                    }
                if media_panel_only:
                    expected = {
                        "bridge-version",
                        "media-live-page",
                        "media-page-resize",
                        "media-text-insertion",
                        "media-file-discovery",
                        "media-preview-dismissal",
                        "media-clipboard-preserved",
                    }
                if private_storage_only:
                    expected = {
                        "bridge-version",
                        "private-profile-encrypted",
                        "private-export-excluded",
                        "private-manual-lock-sealed",
                        "private-password-remount",
                        "private-protection-removal",
                        "private-removal-fresh-auth",
                        "private-in-place-password-change",
                        "private-recovery-key-reset",
                        "private-relocated-backup-recovery",
                        "private-wrong-kit-retry",
                        "private-hardware-rebind-recovery",
                    }
                if error_page_only:
                    expected = {
                        "bridge-version",
                        "custom-network-error",
                        "error-page-reload",
                        "custom-dns-error",
                        "security-error-preserved",
                    }
                if private_storage_interactive:
                    expected = {
                        "bridge-version",
                        "private-device-enrollment",
                        "private-device-password-replacement",
                        "private-device-password-fallback",
                        "private-mac-lock-sleep",
                        "private-device-restore-organization",
                    }
                if (
                    report.get("passed") is not True
                    or set(report.get("checks", [])) != expected
                    or report.get("chromiumVersion") != expected_version
                ):
                    log.seek(0)
                    raise RuntimeError(
                        f"Incomplete or failed browser smoke test: {report}\n"
                        f"Fullscreen fixture events: {server.fullscreen_events}\n"
                        f"Pending popup resources: {server.extension_popup_pending_requests}\n{log.read()[-8000:]}"
                    )
                if mode:
                    if server.canvas_probe:
                        if server.canvas_checks != 2:
                            raise RuntimeError("Missing regular or private canvas probe")
                        report["loricaCanvas"] = server.canvas_checks
                    if lorica_media:
                        if server.media_checks.count("scoped") != 2 or len(server.media_checks) < 4:
                            raise RuntimeError("Missing regular or private media probes")
                        report["loricaMedia"] = server.media_checks
                    if signals:
                        if len(server.signal_checks) < 4:
                            raise RuntimeError("Missing regular or private signal probes")
                        report["loricaSignals"] = server.signal_checks
                        report["loricaSyntheticCapture"] = server.fake_capture
                    if not server.graphics_passed:
                        raise RuntimeError("Missing WebGL document, frame or worker results")
                    log.seek(0)
                    bindings = {row for row in log.read().splitlines() if row.startswith("lorica-bound ")}
                    expected_bindings = set()
                    if "lorica-scope-fixture" in expected and mode in {"webgl", "both"}:
                        expected_bindings = {
                            f"lorica-bound {private} {worker} {child}"
                            for private in (0, 1)
                            for worker, child in ((0, 0), (1, 0), (1, 1))
                        }
                    if bindings != expected_bindings:
                        raise RuntimeError(f"Unexpected browser fingerprint scope coverage {bindings}")
                    report["loricaBindings"] = len(bindings)
                    report["loricaGraphics"] = mode
                if "native-extension-actions" in expected and server.extension_popup_pending_requests != 2:
                    raise RuntimeError("The popup sizing check did not hold its first load pending")
                if tls_server.requests:
                    raise RuntimeError(
                        "The untrusted HTTPS fixture received a request; certificate verification was bypassed"
                    )
                if check_helper_sandboxes:
                    report["sandboxedHelpers"] = helpers
                print(json.dumps(report, indent=2))
    finally:
        if process is not None:
            # This process group belongs exclusively to the fixture, including helper processes.
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
        server.extension_popup_release.set()
        server.shutdown()
        server.server_close()
        worker.join()
        if tls_server is not None:
            if tls_worker is not None:
                tls_server.shutdown()
                tls_worker.join()
            tls_server.server_close()


def run_in_vm(vm, app, smoke_args):
    tart = shutil.which("tart")
    if tart is None:
        raise RuntimeError(
            "Headless macOS smoke tests require Tart and the aven-test guest (or AVEN_SMOKE_VM). No host UI was opened. See docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop"
        )
    runner = Path(__file__).resolve()
    share = runner.parents[1] / ".local/smoke-share"
    share.mkdir(parents=True, exist_ok=True)
    app = Path(app).resolve(strict=True)
    runtime = [
        path
        for pattern in ("*.dylib", "*.so", "*.pak", "*.bin", "*.dat", "MEIPreload")
        for path in app.parent.glob(pattern)
    ]
    with (share / ".lock").open("a") as lock:
        # The focus and PiP checks need exclusive use of the guest desktop.
        fcntl.flock(lock, fcntl.LOCK_EX)
        with tempfile.TemporaryDirectory(prefix="run-", dir=share) as directory:
            staging = Path(directory)
            staging.chmod(0o755)
            # Copy framework links as archive entries. Following them across VirtioFS can break the bundle.
            archive = staging / "runtime.tar"
            subprocess.run(
                [
                    "/usr/bin/tar",
                    "-cf",
                    archive,
                    "-C",
                    app.parent,
                    f"./{app.name}",
                    *(f"./{path.name}" for path in runtime),
                    "-C",
                    runner.parent,
                    runner.name,
                    "fixtures",
                ],
                check=True,
            )
            archive.chmod(0o644)
            guest_source = f"/Volumes/My Shared Files/aven-smoke/{staging.name}"
            # Run on the guest disk so Chromium's helpers and fixtures see a normal filesystem.
            guest_script = """
set -eu
if [ "$(/bin/launchctl managername)" != Aqua ]; then
    echo "Sign in to the test VM's macOS desktop and start the Tart Guest Agent there." >&2
    exit 1
fi
source_dir="$1"
shift
if [ ! -r "$source_dir/runtime.tar" ]; then
    echo "Restart the test VM with the checkout's read-only aven-smoke directory share." >&2
    exit 1
fi
work=$(/usr/bin/mktemp -d)
trap '/bin/rm -rf "$work"' EXIT
/usr/bin/tar -xf "$source_dir/runtime.tar" -C "$work"
cd "$work"
/usr/bin/codesign --verify --deep --strict "$1"
PATH="/opt/homebrew/bin:$PATH" /usr/bin/env -u AVEN_SMOKE_VM python3 smoke.py "$@" {mode}
""".format(mode=guest_mode(smoke_args))
            return subprocess.run(
                [tart, "exec", vm, "/bin/sh", "-c", guest_script, "aven-smoke", guest_source, app.name, *smoke_args],
                check=False,
            ).returncode


HIDDEN_ONLY = {"--cosmetic-only", "--module-settings-only", "--folio-only", "--full-page-only"}


def guest_mode(args):
    if len(args) == 1 and os.environ.get("AVEN_SMOKE_VM_MEDIA") == "1":
        return "--headed --virtual-media"
    return "--headless" if HIDDEN_ONLY.intersection(args) else "--headed"


LOCAL_HEADLESS_SUITES = {
    "--cosmetic-only",
    "--full-page-only",
    "--pdf-only",
    "--arc-import-only",
    "--history-only",
    "--glance-colors-only",
    "--module-settings-only",
    "--folio-only",
}


def require_headless_app(app, *, folio_only=False):
    library = Path(app) / "Contents/Frameworks/AvenUI.dylib"
    contents = library.read_bytes()
    if b"aven-local-headless-v1" not in contents:
        raise RuntimeError(
            "This app predates local headless testing. Rebuild it or use AVEN_SMOKE_VM; no app was launched."
        )
    # Older debug builds expose the short test name. Optimized Swift can inline it.
    if folio_only and b"aven-local-headless-folio-v1" not in contents and b"folio-rich-text" not in contents:
        raise RuntimeError("This build cannot run hidden Folio checks; no app was launched.")


def run_cli(args):
    if len(args) < 2:
        raise ValueError("Usage: smoke.py APP VERSION [SUITE] [--headless | --headed]")
    headed = "--headed" in args[2:]
    requested_headless = "--headless" in args[2:]
    virtual_media = "--virtual-media" in args[2:]
    if virtual_media and (
        args[2:] != ["--headed", "--virtual-media"]
        or sys.platform != "darwin"
        or subprocess.check_output(["/usr/sbin/sysctl", "-n", "kern.hv_vmm_present"], text=True).strip() != "1"
    ):
        raise ValueError("Virtual media is only available for the full desktop suite in a disposable guest")
    if headed and requested_headless:
        raise ValueError("Choose --headless or --headed, not both")
    args = [arg for arg in args if arg not in {"--headed", "--headless"}]
    suites = {arg for arg in args[2:] if arg.endswith("-only")}
    local_headless = len(args[2:]) == 1 and suites <= LOCAL_HEADLESS_SUITES and bool(suites)
    if HIDDEN_ONLY & suites and (headed or not local_headless):
        raise ValueError("Run " + sorted(HIDDEN_ONLY & suites)[0] + " by itself in hidden mode")
    if not headed:
        if vm := os.environ.get("AVEN_SMOKE_VM"):
            return run_in_vm(vm, args[0], args[1:])
        if requested_headless and not local_headless:
            raise ValueError("This suite needs a real desktop. Use the hidden macOS VM; no app was launched.")
        if not local_headless and sys.platform == "darwin":
            return run_in_vm("aven-test", args[0], args[1:])
    main(
        args[0],
        args[1],
        virtual_media=virtual_media,
        pip_only="--pip-only" in args[2:],
        meeting_pip_only="--meeting-pip-only" in args[2:],
        roadmap_only="--roadmap-only" in args[2:],
        tab_media_only="--tab-media-only" in args[2:],
        website_profiles_only="--website-profiles-only" in args[2:],
        quick_view_hover_only="--quick-view-hover-only" in args[2:],
        developer_mode_only="--developer-mode-only" in args[2:],
        protected_page_only="--protected-page-only" in args[2:],
        private_storage_only="--private-storage-only" in args[2:] or "--private-storage-interactive" in args[2:],
        private_storage_interactive="--private-storage-interactive" in args[2:],
        media_panel_only="--media-panel-only" in args[2:],
        check_helper_sandboxes="--check-helper-sandboxes" in args[2:],
        history_only="--history-only" in args[2:],
        module_settings_only="--module-settings-only" in args[2:],
        arc_import_only="--arc-import-only" in args[2:],
        renderer_stability_only="--renderer-stability-only" in args[2:],
        tab_switch_only="--tab-switch-only" in args[2:],
        glance_focus_only="--glance-focus-only" in args[2:],
        full_page_only="--full-page-only" in args[2:],
        cosmetic_only="--cosmetic-only" in args[2:],
        glance_colors_only="--glance-colors-only" in args[2:],
        folio_only="--folio-only" in args[2:],
        pdf_only="--pdf-only" in args[2:],
        fullscreen_only="--fullscreen-only" in args[2:],
        dock_only="--dock-only" in args[2:],
        extension_actions_only="--extension-actions-only" in args[2:],
        error_page_only="--error-page-only" in args[2:],
        headless=not headed and local_headless,
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(run_cli(sys.argv[1:]))
    except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
