#!/usr/bin/env python3
"""Exercise the actual embedded Chromium renderer with local HTTP fixtures."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import signal
import ssl
import subprocess
import sys
import tempfile
import threading
import time


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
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
        if self.path.startswith(("/pagead/js/adsbygoogle.js", "/a8c-analytics.js")):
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
        if self.path in ("/protected-media", "/protected-media.mp4", "/protected-audio.mp4"):
            fixture = (
                Path(__file__).resolve().parent
                / "fixtures"
                / (
                    {"/protected-media.mp4": "encrypted-h264.mp4", "/protected-audio.mp4": "encrypted-aac.mp4"}.get(
                        self.path, "protected-media.html"
                    )
                )
            )
            body = fixture.read_bytes()
            self.send_response(200)
            self.send_header(
                "Content-Type",
                ("audio/mp4" if self.path == "/protected-audio.mp4" else "video/mp4")
                if self.path.endswith(".mp4")
                else "text/html; charset=utf-8",
            )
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
        self.send_response(200)
        self.send_header("Content-Type", "image/svg+xml" if self.path == "/favicon.svg" else "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        if self.path == "/favicon.svg":
            body = '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><path fill="#1945D8" d="M0 0h16v16H0z"/></svg>'
        elif self.path == "/command-history":
            body = '<link rel="icon" href="/favicon.svg"><title>Aven historical page</title><p>History fixture</p>'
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
                'function sample(){const css=getComputedStyle(document.documentElement);'
                'document.title=css.backgroundColor==="rgb(44, 88, 132)"'
                '&&!css.getPropertyValue("--aven-test-style")'
                '?(innerWidth>=850&&innerHeight>=490?"quick-view-native-style-large-viewport":"quick-view-native-style")'
                ':"quick-view-custom-style";'
                "requestAnimationFrame(sample)}requestAnimationFrame(sample);"
                "</script><p>Quick View style fixture</p>"
            )
        elif self.path.startswith("/quick-view-page"):
            body = (
                '<title>quick-view-ready</title><input autofocus value="retained state"><script>'
                'if(location.search){addEventListener("keydown",e=>{if(e.key==="Escape"){e.preventDefault();e.stopPropagation();document.title="quick-view-captured"}},true)}'
                "</script><h1>Quick View fixture</h1>"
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
        else:
            title = "next-one" if "aven_smoke=one" in self.headers.get("Cookie", "") else "next-empty"
            body = f"<title>{title}</title><h1>{title}</h1>"
        self.end_headers()
        self.wfile.write(body.encode())

    def log_message(self, *args):
        pass


def main(
    app,
    expected_version,
    pip_only=False,
    roadmap_only=False,
    tab_media_only=False,
    website_profiles_only=False,
    quick_view_hover_only=False,
    developer_mode_only=False,
):
    app = Path(app).resolve()
    executable = app / "Contents/MacOS/Aven"
    server = ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
    server.website_profile_requests = 0
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    process = None
    tls_server = None
    tls_worker = None
    try:
        with tempfile.TemporaryDirectory(prefix="aven-smoke-") as temporary:
            temporary = Path(temporary)
            result = temporary / "result.json"
            (temporary / "Downloads").mkdir()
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
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(certificate, key)
            tls_server.socket = context.wrap_socket(tls_server.socket, server_side=True)
            tls_worker = threading.Thread(target=tls_server.serve_forever, daemon=True)
            tls_worker.start()
            env = os.environ.copy()
            env["AVEN_WORKSPACE_PATH"] = str(temporary / "workspace.json")
            args = [
                str(executable),
                "--no-first-run",
                "--no-default-browser-check",
                "--no-startup-window",
                "--disable-sync",
                "--disable-background-networking",
                "--use-mock-keychain",
                "--mute-audio",
                "--use-fake-device-for-media-stream",
                "--load-extension="
                + ",".join(
                    str((Path(__file__).parent / "fixtures/extensions" / name).resolve())
                    for name in ("popup", "button")
                ),
                "--host-resolver-rules=MAP pagead2.googlesyndication.com 127.0.0.1, MAP tracker.aven.test 127.0.0.1",
                f"--user-data-dir={temporary / 'profiles'}",
                f"--aven-smoke-result={result}",
                f"--aven-smoke-url=http://127.0.0.1:{server.server_port}",
                f"--aven-smoke-bad-tls-url=https://127.0.0.1:{tls_server.server_port}",
                "about:blank",
            ]
            if pip_only:
                args.append("--aven-smoke-pip-only")
            if roadmap_only:
                args.append("--aven-smoke-roadmap-only")
            if tab_media_only:
                args.append("--aven-smoke-tab-media-only")
            if website_profiles_only:
                args.append("--aven-smoke-website-profiles-only")
            if quick_view_hover_only:
                args.append("--aven-smoke-quick-view-hover-only")
            if developer_mode_only:
                args.append("--aven-smoke-developer-mode-only")
            with (temporary / "process.log").open("w+") as log:
                process = subprocess.Popen(args, env=env, stdout=log, stderr=log, start_new_session=True)
                try:
                    # Cold macOS validation of component libraries precedes the UI test's own deadline.
                    code = process.wait(timeout=600)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGTERM)
                    try:
                        process.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait()
                    log.seek(0)
                    raise RuntimeError(
                        f"Chromium smoke test timed out during startup or shutdown: {log.read()[-8000:]}"
                    )
                if code != 0 or not result.exists():
                    log.seek(0)
                    raise RuntimeError(f"Aven smoke test failed ({code}): {log.read()[-8000:]}")
                report = json.loads(result.read_text())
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
                    "glance-page-transfer",
                    "quick-view-dismissal",
                    "quick-view-triggers",
                    "quick-view-captured-escape",
                    "quick-view-maximize",
                    "quick-view-layout",
                    "web-context-menu",
                    "tab-audio-controls",
                    "tab-video-controls",
                    "tab-media-lifecycle",
                    "video-pip",
                    "video-pip-close-pauses",
                    "video-pip-size-toggle",
                    "automatic-video-pip",
                    "automatic-app-video-pip",
                    "muted-video-pip",
                    "document-pip",
                    "meeting-pip",
                    "meeting-pip-chat",
                    "meeting-pip-size-toggle",
                    "pip-return-to-space",
                    "pip-interaction-keeps-focus",
                    "pip-dismissal",
                    "media-device-permission",
                    "media-device-denial",
                    "site-permission-bubble",
                }
                if pip_only:
                    expected = {check for check in expected if "pip" in check} | {"bridge-version"}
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
                    expected = {"bridge-version", "tab-audio-controls", "tab-video-controls", "tab-media-lifecycle"}
                if website_profiles_only:
                    expected = {
                        "bridge-version",
                        "website-profile-storage-isolation",
                        "website-profile-redirect-before-request",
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
                        "site-permission-bubble",
                    }
                if (
                    report.get("passed") is not True
                    or set(report.get("checks", [])) != expected
                    or report.get("chromiumVersion") != expected_version
                ):
                    log.seek(0)
                    raise RuntimeError(f"Incomplete or failed browser smoke test: {report}\n{log.read()[-8000:]}")
                if tls_server.requests:
                    raise RuntimeError(
                        "The untrusted HTTPS fixture received a request; certificate verification was bypassed"
                    )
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
        server.shutdown()
        server.server_close()
        worker.join()
        if tls_server is not None:
            if tls_worker is not None:
                tls_server.shutdown()
                tls_worker.join()
            tls_server.server_close()


if __name__ == "__main__":
    try:
        main(
            sys.argv[1],
            sys.argv[2],
            pip_only="--pip-only" in sys.argv[3:],
            roadmap_only="--roadmap-only" in sys.argv[3:],
            tab_media_only="--tab-media-only" in sys.argv[3:],
            website_profiles_only="--website-profiles-only" in sys.argv[3:],
            quick_view_hover_only="--quick-view-hover-only" in sys.argv[3:],
            developer_mode_only="--developer-mode-only" in sys.argv[3:],
        )
    except (RuntimeError, OSError, ValueError) as error:
        sys.exit(str(error))
