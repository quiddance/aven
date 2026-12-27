"""Owned loopback Library fixture; archive rows and repository records come only from Aven UI/Chromium."""

import hashlib
import importlib.util
import io
import json
import struct
import sys
import threading
import wave
import zlib
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
from uuid import UUID, uuid4


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def media_payload(kind):
    """Independently authored fixture bytes; never downloaded third-party media."""
    if kind in ("png", "tall_png"):

        def chunk(name, body):
            return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))

        width, height = (32, 24) if kind == "png" else (32, 4096)
        scanlines = b"".join(b"\0" + bytes([56, 74, 98]) * width for _ in range(height))
        return (
            b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(scanlines))
            + chunk(b"IEND", b"")
        )
    if kind == "wav":
        output = io.BytesIO()
        with wave.open(output, "wb") as audio:
            audio.setparams((1, 2, 8000, 8000, "NONE", "not compressed"))
            audio.writeframes(b"\0\0" * 8000)
        return output.getvalue()
    if kind == "pdf":
        objects = [
            b"<< /Type /Catalog /Pages 2 0 R >>",
            b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 220] /Contents 4 0 R >>",
            b"<< /Length 32 >>\nstream\n0.2 0.3 0.4 rg 0 0 300 220 re f\nendstream",
        ]
        content = b"%PDF-1.4\n"
        offsets = [0]
        for index, body in enumerate(objects, 1):
            offsets.append(len(content))
            content += str(index).encode() + b" 0 obj\n" + body + b"\nendobj\n"
        xref = len(content)
        content += b"xref\n0 5\n0000000000 65535 f \n" + b"".join(
            f"{offset:010} 00000 n \n".encode() for offset in offsets[1:]
        )
        return content + f"trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    if kind == "mp4":
        # Aven-owned solid-color H.264 fixture authored 2026-11-21 with FFmpeg:
        # lavfi color=c=0x384A62:s=64x48:d=1:r=12, libx264/yuv420p, no audio.
        return Path(__file__).with_name("fixtures").joinpath("library-preview.mp4").read_bytes()
    raise ValueError("Unsupported owned media fixture")


def controls(profile):
    return """<p><a id=librarydownload download>Download Library fixture</a>
<a id=libraryheld download>Start held Library download</a>
<a id=librarypng download>Download Library PNG</a>
<a id=librarypdf download>Download Library PDF</a>
<a id=librarywav download>Download Library Audio</a>
<a id=librarymp4 download>Download Library Video</a></p>
<input type=file tabindex=-1 id=mediaDrop aria-label="Media file drop zone"
 style="display:block;min-height:90px;width:100%">
<label>Media dropped file name<input id=mediaDropName readonly tabindex=-1 aria-label="Media dropped file name"></label>
<label>Media dropped file type<input id=mediaDropType readonly tabindex=-1 aria-label="Media dropped file type"></label>
<label>Media dropped file bytes<input id=mediaDropBytes readonly tabindex=-1 aria-label="Media dropped file bytes"></label>
<label>Media dropped file SHA256<input id=mediaDropHash readonly tabindex=-1 aria-label="Media dropped file SHA256"></label>
<label>Media trusted drop<input id=mediaDropTrusted readonly tabindex=-1 aria-label="Media trusted drop"></label>
<label>Media secure drop context<input id=mediaDropSecure readonly tabindex=-1 aria-label="Media secure drop context"></label>
<script>
(() => {
 const profile=PROFILE, key='aven-library-next-'+profile;
 document.cookie='aven-library='+profile+'; Path=/; SameSite=Lax';
 localStorage.setItem('aven-library-profile',profile);
 for(const [id,hold,kind] of [['librarydownload',0,'txt'],['libraryheld',1,'txt'],['librarypng',0,'png'],['librarypdf',0,'pdf'],['librarywav',0,'wav'],['librarymp4',0,'mp4']]) {
  const link=document.getElementById(id);
  link.href='/library-download?profile='+profile+'&index=1&hold='+hold;
  link.addEventListener('click',event=>{
   if(!event.isTrusted){event.preventDefault();return;}
   const index=Number(localStorage.getItem(key)||0)+1;
   localStorage.setItem(key,String(index));
   link.href='/library-download?profile='+profile+'&index='+index+'&hold='+hold+'&kind='+kind;
   navigator.sendBeacon('/event/feature/'+token+'/library-download/'+profile+':'+index+':'+hold);
  });
 }
 const drop=document.getElementById('mediaDrop');
 document.getElementById('mediaDropSecure').value=String(window.isSecureContext&&Boolean(globalThis.crypto?.subtle));
 // Let Chromium perform the native file-input drop. A drop event alone
 // does not prove that the browser accepted a file into the control.
 let trustedDrop=false;
 drop.addEventListener('drop',event=>{
  trustedDrop=event.isTrusted&&event.dataTransfer.files.length===1;
  document.getElementById('mediaDropTrusted').value='false';
 });
 drop.addEventListener('change',async event=>{
  const accepted=trustedDrop&&event.isTrusted&&drop.files.length===1;
  trustedDrop=false;
  if(!accepted)return;
  const file=drop.files[0],bytes=await file.arrayBuffer();
  const hash=await crypto.subtle.digest('SHA-256',bytes);
  if(drop.files[0]!==file)return;
  document.getElementById('mediaDropName').value=file.name;
  document.getElementById('mediaDropType').value=file.type;
  document.getElementById('mediaDropBytes').value=String(bytes.byteLength);
  document.getElementById('mediaDropHash').value=[...new Uint8Array(hash)].map(byte=>byte.toString(16).padStart(2,'0')).join('');
  document.getElementById('mediaDropTrusted').value='true';
  drop.value='';
 });
})();</script>""".replace("PROFILE", json.dumps(profile))


def protection_controls():
    """Only the opted-in protection case gets these owned interaction witnesses."""
    return """<p><a href="/feature-page?spaces-protection=1" aria-label="Preview protection fixture">Preview protection fixture</a></p>
<div style="height:1100px" aria-hidden="true"></div>
<button id="protectionScrollEnd" type="button" aria-label="Protection scroll end">Protection scroll end</button>
<script>
addEventListener('scroll', event => {
 if(event.isTrusted)record('protection-scroll',String(scrollY));
}, {passive:true});
</script>"""


def seed_reserved_protection(root, source_root, dock):
    """Copy one completed owned enrollment's metadata/record, never profile data."""
    marker = b"aven-owned-media-fixture\n"
    if root == source_root or root.is_symlink() or source_root.is_symlink():
        raise ValueError("Reserved startup requires separate owned fixture roots")
    for directory in (root, source_root):
        if directory.joinpath(".aven-media-fixture").read_bytes() != marker:
            raise ValueError("Reserved startup requires exact owned fixture markers")
    packet_path = source_root / "spaces-protection-seed.json"
    if packet_path.is_symlink() or packet_path.stat().st_size > 16384:
        raise ValueError("Invalid owned protection seed")
    packet = json.loads(packet_path.read_text(encoding="utf-8-sig"))
    space, profile = packet["space"], packet["profile"]
    protection = space["protection"]
    for value in (space["id"], profile["id"], protection["credentialID"]):
        if str(UUID(value)).upper() != value:
            raise ValueError("Protection seed requires canonical enrollment IDs")
    if (
        packet["kind"] != "aven-owned-created-private-space"
        or space["profileID"] != profile["id"]
        or protection["method"] != "password"
        or space.get("tabs")
        or space.get("folders")
        or space.get("splits")
    ):
        raise ValueError("Reserved startup requires the owned empty private Space")
    source_store = source_root / "credentials"
    source_record = source_store / protection["credentialID"]
    if source_store.is_symlink() or source_record.is_symlink():
        raise ValueError("Owned enrollment must be a regular case-local record")
    record = source_record.read_bytes()
    if len(record) != 120:
        raise ValueError("Owned enrollment record has the wrong size")
    store = root / "credentials"
    store.mkdir(exist_ok=False)
    with store.joinpath(protection["credentialID"]).open("xb") as stream:
        stream.write(record)
    workspace = root / "browser/Default/Workspace.json"
    if workspace.is_symlink() or not workspace.is_file():
        raise ValueError("Reserved startup requires a fresh seeded fixture Workspace")
    workspace.write_text(
        json.dumps(
            {
                "version": 2,
                "profiles": [profile],
                "spaces": [space],
                "selectedSpaceID": space["id"],
                "sidebarVisible": True,
                "sidebarPosition": dock,
            }
        )
    )
    return space


def run(module_path, root, dock, reserved_from=None):
    helper = load(Path(__file__).with_name("pinned_child_fixture.py"), "aven_child_fixture")
    fixture = helper.load_fixture(module_path)

    class Handler(fixture.Fixture):
        def do_GET(self):
            url = urlsplit(self.path)
            query = parse_qs(url.query)
            if url.path == "/smoke-results":
                with self.server.lock:
                    body = json.dumps(
                        {
                            "requests": self.server.requests,
                            "loads": self.server.loads,
                            "events": self.server.events,
                            "downloads": self.server.downloads,
                        }
                    ).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            elif url.path == "/feature-page":
                profile = query.get("library-profile", ["personal"])[0]
                if profile not in ("personal", "work"):
                    self.send_error(400)
                    return
                token = uuid4().hex
                with self.server.lock:
                    self.server.requests.append(self.path)
                    self.server.loads["/feature-page"].append(token)
                extra = protection_controls() if query.get("spaces-protection") == ["1"] else ""
                self.respond(helper.feature_page(token) + controls(profile) + extra)
            elif url.path in ("/library-archive-personal", "/library-archive-work"):
                profile = url.path.removeprefix("/library-archive-")
                token = uuid4().hex
                with self.server.lock:
                    self.server.requests.append(self.path)
                    self.server.loads[url.path].append(token)
                self.respond(
                    f"<!doctype html><title>Library Archived {profile.title()}</title>"
                    f"<h1>Archive document {token}</h1><label>Archive candidate draft "
                    '<input aria-label="Archive candidate draft"></label>'
                )
            elif url.path == "/library-download":
                profile = query.get("profile", [""])[0]
                index, hold = query.get("index", [""])[0], query.get("hold", ["0"])[0]
                if (
                    profile not in ("personal", "work")
                    or not index.isdecimal()
                    or not 1 <= int(index) <= 120
                    or hold not in ("0", "1")
                ):
                    self.send_error(400)
                    return
                kind = query.get("kind", ["txt"])[0]
                if kind not in ("txt", "png", "pdf", "wav", "mp4"):
                    self.send_error(400)
                    return
                key = profile + ":" + index
                gate = threading.Event()
                if hold == "0":
                    gate.set()
                record = {
                    "key": key,
                    "profile": profile,
                    "index": int(index),
                    "held": hold == "1",
                    "cookie_matches": f"aven-library={profile}" in self.headers.get("Cookie", ""),
                    "name": f"aven-library-{profile}-{index}.{kind}",
                    "kind": kind,
                    "completed": False,
                }
                body = ("Aven Library fixture " + key + "\n").encode() if kind == "txt" else media_payload(kind)
                if hold == "1" and kind == "txt":
                    body *= 8192
                record["sha256"] = hashlib.sha256(body).hexdigest()
                with self.server.lock:
                    if key in self.server.gates:
                        self.send_error(409)
                        return
                    self.server.gates[key] = gate
                    self.server.downloads.append(record)
                self.send_response(200)
                self.send_header(
                    "Content-Type",
                    {
                        "txt": "text/plain",
                        "png": "image/png",
                        "pdf": "application/pdf",
                        "wav": "audio/wav",
                        "mp4": "video/mp4",
                    }[kind],
                )
                self.send_header("Content-Disposition", 'attachment; filename="' + record["name"] + '"')
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                try:
                    # Deliver a non-final sniffable prefix so Chromium can create
                    # the actual running download before the completion gate.
                    prefix = 65536 if hold == "1" and kind == "txt" else 1
                    self.wfile.write(body[:prefix])
                    self.wfile.flush()
                    if not gate.wait(90):
                        return
                    self.wfile.write(body[prefix:])
                    self.wfile.flush()
                    with self.server.lock:
                        record["completed"] = True
                except (BrokenPipeError, ConnectionResetError, OSError):
                    pass
            elif url.path == "/favicon.ico":
                self.send_response(204)
                self.end_headers()
            else:
                self.send_error(404)

        def do_POST(self):
            if self.path.startswith("/library-release/"):
                key = self.path.removeprefix("/library-release/")
                with self.server.lock:
                    gate = self.server.gates.get(key)
                    if gate:
                        gate.set()
                self.send_response(204 if gate else 404)
                self.end_headers()
                return
            if not self.path.startswith("/event/feature/") or len(self.path) > 2048 or len(self.server.events) >= 2048:
                self.send_error(400)
                return
            super().do_POST()

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        server.lock = threading.Lock()
        server.requests, server.events, server.downloads, server.gates = [], [], [], {}
        server.loads = {"/feature-page": [], "/library-archive-personal": [], "/library-archive-work": []}
        origin = fixture.origin_for(server)
        spaces = fixture.seed_workspace(root / "browser", origin)
        personal, work = spaces["personal"], spaces["work"]
        personal["tabs"][0].update(url=origin + "/feature-page", title="Feature Original")
        work.update(tabs=[], selectedTabID=None)
        workspace = root / "browser/Default/Workspace.json"
        saved = json.loads(workspace.read_text())
        saved.update(spaces=[personal, work], selectedSpaceID=personal["id"], sidebarVisible=True, sidebarPosition=dock)
        assert not saved.get("archivedTabs"), "Library fixture must not seed archive records"
        workspace.write_text(json.dumps(saved))
        helper.seed_download_targets(root, {"personal": personal, "work": work})
        if reserved_from is not None:
            spaces = {"personal": seed_reserved_protection(root, reserved_from, dock)}
        with (root / "seed.json").open("x") as stream:
            json.dump({"origin": origin, "spaces": spaces, "feature_case": "Library"}, stream)
        try:
            server.serve_forever()
        finally:
            for gate in server.gates.values():
                gate.set()


if __name__ == "__main__":
    module, directory, dock, case = sys.argv[1:]
    if case != "Library" or dock not in ("left", "right"):
        raise ValueError("Library fixture requires its exact case and dock")
    run(Path(module), Path(directory), dock)
