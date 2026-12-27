"""Aven-authored loopback fixture for scoped loaders, workers and WebSockets."""

import argparse
import base64
import collections
import hashlib
import json
import struct
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PAGE = b"""<!doctype html><meta charset="utf-8"><title>aven-vpn-pending</title>
<link rel="stylesheet" href="/style"><h1>Aven VPN routing fixture</h1><input value="keep this input">
<script>
(async()=>{
  try {
    await (await fetch('/subresource')).text();
    await new Promise((resolve,reject)=>{
      const source='onmessage=async()=>{try{postMessage(await(await fetch('+JSON.stringify(location.origin+'/worker')+')).text())}catch(e){postMessage("failure")}}';
      const worker=new Worker(URL.createObjectURL(new Blob([source],{type:'text/javascript'})));
      worker.onmessage=e=>{worker.terminate();e.data==='aven-vpn-native'?resolve():reject(new Error('worker'))};
      worker.onerror=reject;worker.postMessage('go');
    });
    await new Promise((resolve,reject)=>{
      const frame=document.createElement('iframe');frame.onload=resolve;frame.onerror=reject;frame.src='/child';document.body.append(frame);
    });
    const socket=new WebSocket('/socket');
    socket.onopen=()=>socket.send('aven-vpn-echo');
    socket.onmessage=e=>{if(e.data==='aven-vpn-echo')document.title='aven-vpn-route-ok'};
    socket.onclose=()=>document.title='aven-vpn-route-retired';
    socket.onerror=()=>document.title='aven-vpn-route-retired';
    window.fixtureSocket=socket;
  }catch(e){document.title='aven-vpn-failed:'+e.name}
})();
</script>"""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    counts = collections.Counter()
    lock = threading.Lock()

    def log_message(self, *_arguments):
        pass

    def exact(self, count):
        data = b""
        while len(data) < count:
            value = self.rfile.read(count - len(data))
            if not value:
                raise EOFError
            data += value
        return data

    def do_GET(self):
        with self.lock:
            self.counts[self.path] += 1
        if self.path == "/socket":
            key = self.headers.get("Sec-WebSocket-Key", "")
            # RFC 6455 section 4.2.2 requires this exact public handshake checksum.
            challenge = (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode("ascii")
            accept = base64.b64encode(hashlib.sha1(challenge, usedforsecurity=False).digest()).decode("ascii")
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", accept)
            self.end_headers()
            try:
                while True:
                    opcode, length = self.exact(2)
                    if opcode & 15 == 8:
                        return
                    if not length & 128:
                        return
                    length &= 127
                    if length == 126:
                        length = struct.unpack("!H", self.exact(2))[0]
                    if length >= 1024:
                        return
                    mask, payload = self.exact(4), self.exact(length)
                    data = bytes(value ^ mask[index % 4] for index, value in enumerate(payload))
                    self.wfile.write(bytes([129, len(data)]) + data)
                    self.wfile.flush()
            except (EOFError, BrokenPipeError, ConnectionResetError):
                return
        if self.path == "/counts":
            with self.lock:
                body = json.dumps(dict(self.counts)).encode()
            kind = "application/json"
        elif self.path.startswith("/page") or self.path.startswith("/blocked"):
            body, kind = PAGE, "text/html"
        elif self.path == "/child":
            body, kind = b"<!doctype html><title>child</title>Child fixture", "text/html"
        elif self.path == "/style":
            body, kind = b"body{font-family:system-ui;background:#f6f4ed;color:#242424;padding:32px}", "text/css"
        else:
            body, kind = b"aven-vpn-native", "text/plain"
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port-file", type=Path, required=True)
    options = parser.parse_args()
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        options.port_file.write_text(json.dumps({"port": server.server_port}))
        server.serve_forever()
