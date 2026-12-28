"""Loopback content-blocking fixture; candidate-only resolver rules map the test hosts here."""

import argparse
import json
import os
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit


class Fixture(ThreadingHTTPServer):
    def __init__(self, port):
        super().__init__(("127.0.0.1", port), Page)
        self.observed = {}
        self.requests = []
        self.lock = threading.Lock()


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/state":
            with self.server.lock:
                data = json.dumps({"observed": self.server.observed, "requests": self.server.requests}).encode()
            kind = "application/json"
        elif url.path == "/observed":
            query = {key: values[0] for key, values in parse_qs(url.query).items()}
            with self.server.lock:
                self.server.observed[query["case"]] = query
            data, kind = b"OK", "text/plain"
        elif url.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", f"http://tracker.aven.test:{self.server.server_port}/a8c-analytics.js")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        elif url.path.endswith(".js"):
            with self.server.lock:
                self.server.requests.append({"host": self.headers.get("Host"), "path": url.path})
            data, kind = b"/* harmless Aven fixture */", "text/javascript"
        elif url.path.startswith("/categories/"):
            # One same-origin request per case. The bundled Rust rules test
            # keeps these paths tied to the current network lists.
            data = b"""<!doctype html><title>Checking protection</title>
<h1>Content blocking</h1><p id="results">Checking requests</p>
<script>
const load = path => new Promise(resolve => {
  const script = document.createElement('script');
  script.onload = () => resolve(1); script.onerror = () => resolve(0);
  script.src = path; document.head.append(script);
});
(async () => {
 const values = (await Promise.all([
   load('/banner-ads-rotator/fixture.js'), load('/a8c-analytics.js'),
   load('/banner-ads-rotator/a8c-analytics.js'), load('/application.js')
 ])).join('');
 document.title='Categories '+values;
 document.getElementById('results').textContent='Ad, tracker, both, ordinary: '+values;
 await fetch('/observed?'+new URLSearchParams({
   case:location.pathname,host:location.hostname,values,token:Math.random().toString(36).slice(2)
 }));
})();
</script>"""
            kind = "text/html; charset=utf-8"
        elif url.path == "/top-level":
            data = b"<!doctype html><title>Top-level ad-domain navigation allowed</title><p>Top-level navigation allowed.</p>"
            kind = "text/html"
        else:
            port = self.server.server_port
            script = f"""
const load = url => new Promise(resolve => {{
  const script = document.createElement('script');
  script.onload = () => resolve(1); script.onerror = () => resolve(0);
  script.src = url; document.head.append(script);
}});
const result = Promise.all([
 load('http://pagead2.googlesyndication.com:{port}/pagead/js/adsbygoogle.js'),
 load('http://tracker.aven.test:{port}/a8c-analytics.js'), load('/redirect')
]).then(values => values.join(''));
"""
            if url.path == "/child":
                body = f"<script>{script}result.then(value=>parent.postMessage({{blocking:value}},'*'));</script>"
            else:
                body = f"""<!doctype html><title>Checking blocking</title><h1>Aven content blocking fixture</h1>
<p id="result">Checking requests</p><input aria-label="Retained fixture text">
<script>{script}
const token=Math.random().toString(36).slice(2);
addEventListener('message', async event => {{
 if(event.source !== document.querySelector('iframe').contentWindow || !event.data.blocking) return;
 const values=await result, child=event.data.blocking;
 document.title='Blocking '+values+' / '+child;
 document.getElementById('result').textContent=document.title;
 fetch('/observed?'+new URLSearchParams({{case:location.pathname,host:location.hostname,values,child,token}}));
}});
</script><iframe src="http://localhost:{port}/child"></iframe>"""
            data, kind = body.encode(), "text/html; charset=utf-8"
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_args):
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=63486)
    parser.add_argument("--receipt", type=Path, required=True)
    args = parser.parse_args()
    server = Fixture(args.port)
    args.receipt.write_text(json.dumps({"pid": os.getpid(), "port": server.server_port}))
    server.serve_forever()


if __name__ == "__main__":
    main()
