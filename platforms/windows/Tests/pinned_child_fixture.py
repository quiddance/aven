"""Owned loopback page and existing Workspace seed; no browser automation or accessibility client."""

import hashlib
import importlib.util
import json
import os
import shutil
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
from contextlib import ExitStack
from http.cookies import CookieError, SimpleCookie
from pathlib import Path
from threading import Event, Lock
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

MULTI_WINDOW_PROFILES = {
    "primary": "personal",
    "tab-window-target": "personal",
    "middle": "work",
    "last": "work",
    "reload-personal": "personal",
    "reload-work": "work",
    "pin-work-folder": "work",
    "pin-home-loose": "personal",
    "pin-work-loose": "work",
    "request-work-primary": "work",
    "request-home-last": "personal",
    "request-work-middle": "work",
    "background-seed-work": "work",
    "background-primary": "personal",
    "background-child": "work",
    "background-assigned": "work",
    "adopt-primary": "personal",
    "adopt-child": "work",
    "adopt-noopener-primary": "personal",
    "adopt-noopener-child": "work",
    "adopt-assigned-primary": "work",
    "adopt-assigned-child": "work",
    "adopt-direct-primary": "work",
    "adopt-direct-child": "work",
}

for _space in ("personal", "work"):
    for _pane in ("a", "b", "c"):
        MULTI_WINDOW_PROFILES["split-" + _space + "-" + _pane] = _space
    for _role in ("top", "last", "essential", "split-a", "split-b", "filler"):
        MULTI_WINDOW_PROFILES["reveal-" + _space + "-" + _role] = _space


for _letter in "bcdefghij":
    MULTI_WINDOW_PROFILES["row-join-" + _letter] = "personal"


def seed_sidebar_split_join(fixture, personal, origin):
    """Ten ordinary rows for the separate physical SidebarSplitJoin case."""
    first = personal["tabs"][0]
    first.update(title="Row Join A", customTitle="Row Join A", url=origin + "/feature-page?multi=primary")
    tabs = {"a": first}
    for letter in "bcdefghij":
        title = "Row Join " + letter.upper()
        tabs[letter] = {
            "id": fixture.fixture_id(),
            "url": origin + "/feature-page?multi=row-join-" + letter,
            "title": title,
            "customTitle": title,
            "pinned": False,
        }
    personal.update(tabs=list(tabs.values()), selectedTabID=first["id"], folders=[], splits=[])
    return {"tabs": tabs, "profile_id": personal["profileID"]}


def seed_sidebar_reveal(fixture, spaces, origin):
    """Long pin folders stay collapsed until the final public reveal phase."""
    result = {}
    for key in ("personal", "work"):
        space = spaces[key]
        prefix = "Reveal " + key.title()
        folder = {"id": fixture.fixture_id(), "name": prefix + " Folder", "collapsed": True}
        space.setdefault("folders", []).append(folder)

        def pin(role, title, space_key=key):
            url = origin + "/feature-page?multi=reveal-" + space_key + "-" + role
            return {
                "id": fixture.fixture_id(),
                "url": url,
                "title": title,
                "customTitle": title,
                "pinned": True,
                "pinnedURL": url,
                "pinnedTitle": title,
            }

        top = pin("top", prefix + " Top")
        essential = dict(pin("essential", prefix + " Essential"), essential=True)
        space["tabs"].extend([top, essential])
        for number in range(24):
            space["tabs"].append(dict(pin("filler", prefix + " Row " + str(number + 1)), folderID=folder["id"]))
        last = dict(pin("last", prefix + " Last"), folderID=folder["id"])
        first_pane = pin("split-a", prefix + " Split A")
        second_pane = pin("split-b", prefix + " Split B")
        space["tabs"].extend([last, first_pane, second_pane])
        split = {
            "id": fixture.fixture_id(),
            "tabIDs": [first_pane["id"], second_pane["id"]],
            "layout": "sideBySide",
            "anchor": first_pane["id"],
        }
        space.setdefault("splits", []).append(split)
        result[key] = {
            "folder": folder,
            "top": top,
            "last": last,
            "essential": essential,
            "split": split,
            "split_a": first_pane,
            "split_b": second_pane,
        }
    return result


def cross_owner_core_pair(
    path,
    expected_sha256,
    *,
    background_link=False,
    recent_tabs=False,
    recent_ui=False,
    renderer_tabs=False,
    split_actions=False,
    split_ui=False,
):
    """Inspect only fixed named optional capabilities; never load or call an image."""
    if (
        any(
            type(flag) is not bool
            for flag in (background_link, recent_tabs, recent_ui, renderer_tabs, split_actions, split_ui)
        )
        or sum((background_link, recent_tabs, recent_ui, renderer_tabs, split_actions, split_ui)) > 1
    ):
        raise ValueError("Invalid bounded feature capability choice")
    path = Path(path)
    before = path.stat()
    if not 0 < before.st_size <= 32 * 1024 * 1024:
        raise ValueError("The staged Core image exceeds the file-only inspection bound")
    data = path.read_bytes()
    after = path.stat()
    if not 0 < len(data) <= 32 * 1024 * 1024 or hashlib.sha256(data).hexdigest() != expected_sha256.lower():
        raise ValueError("The already-mapped staged Core file changed")
    if (before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns) != (
        after.st_dev,
        after.st_ino,
        after.st_size,
        after.st_mtime_ns,
    ):
        raise ValueError("The staged Core identity changed while read")
    present = cross_owner_core_export_names(
        data,
        background_link=background_link,
        recent_tabs=recent_tabs,
        recent_ui=recent_ui,
        renderer_tabs=renderer_tabs,
        split_actions=split_actions,
        split_ui=split_ui,
    )
    names = (
        ["AvenGetPinnedSplitApi1"]
        if split_ui
        else sorted(
            [
                "aven_core_workspace_split_in_window",
                "aven_core_command_open_split_in_window",
                "aven_core_command_submit_split",
                "aven_core_workspace_visit_split_shortcuts",
                "aven_core_command_prepare_split_submission",
            ]
        )
        if split_actions
        else [
            "aven_core_workspace_adopt_renderer_tab_in_window",
            "aven_core_workspace_replace_renderer_tab_for_profile_in_window",
        ]
        if renderer_tabs
        else ["AvenGetPinnedRecentTabsApi1"]
        if recent_ui
        else [
            "aven_core_private_window_recent_tabs_open",
            "aven_core_recent_tabs_visit_shortcuts",
            "aven_core_regular_window_recent_tabs_open",
        ]
        if recent_tabs
        else ["aven_core_workspace_open_background_link_in_window"]
        if background_link
        else ["aven_core_workspace_begin_tab_close_in_window", "aven_core_workspace_finish_tab_close_in_window"]
    )
    return {
        "sha256": expected_sha256.lower(),
        "present": present,
        "missing": [name for name in names if name not in present],
        "complete": present == names,
    }


def cross_owner_core_export_names(
    data,
    *,
    background_link=False,
    recent_tabs=False,
    recent_ui=False,
    renderer_tabs=False,
    split_actions=False,
    split_ui=False,
):
    """Read only fixed optional capability names; Recent Core ordinals are not preassigned."""
    if (
        any(
            type(flag) is not bool
            for flag in (background_link, recent_tabs, recent_ui, renderer_tabs, split_actions, split_ui)
        )
        or sum((background_link, recent_tabs, recent_ui, renderer_tabs, split_actions, split_ui)) > 1
    ):
        raise ValueError("Invalid bounded feature capability choice")

    def field(offset, code="I"):
        size = struct.calcsize("<" + code)
        if offset < 0 or offset + size > len(data):
            raise ValueError("Truncated Core PE metadata")
        return struct.unpack_from("<" + code, data, offset)[0]

    if data[:2] != b"MZ":
        raise ValueError("Invalid Core DOS header")
    pe = field(60)
    if pe < 64 or data[pe : pe + 4] != b"PE\0\0" or field(pe + 4, "H") not in (0xAA64, 0x8664):
        raise ValueError("Invalid native Core PE header")
    count, optional_size = field(pe + 6, "H"), field(pe + 20, "H")
    optional = pe + 24
    if not 0 < count <= 96 or optional_size < 120 or field(optional, "H") != 0x20B or field(optional + 108) < 1:
        raise ValueError("Invalid Core PE32+ directories")
    sections = []
    for index in range(count):
        entry = optional + optional_size + 40 * index
        field(entry + 36)
        sections.append((field(entry + 12), field(entry + 20), field(entry + 16)))

    def rva(address, size):
        matches = [
            raw + address - start
            for start, raw, length in sections
            if start <= address and size >= 0 and address - start + size <= length
        ]
        if len(matches) != 1 or matches[0] + size > len(data):
            raise ValueError("Core export RVA is outside one file-backed section")
        return matches[0]

    export, export_size = field(optional + 112), field(optional + 116)
    directory = rva(export, 40)
    if export_size < 40 or export + export_size > 0x100000000:
        raise ValueError("Invalid Core export directory")
    rva(export, export_size)
    base, functions, names = field(directory + 16), field(directory + 20), field(directory + 24)
    if not 0 < names <= functions <= 4096:
        raise ValueError("Core export counts exceed their bound")
    addresses = rva(field(directory + 28), functions * 4)
    pointers, ordinals = rva(field(directory + 32), names * 4), rva(field(directory + 36), names * 2)
    expected = (
        {"AvenGetPinnedSplitApi1": 75}
        if split_ui
        else {
            "aven_core_workspace_split_in_window": None,
            "aven_core_command_open_split_in_window": None,
            "aven_core_command_submit_split": None,
            "aven_core_workspace_visit_split_shortcuts": None,
            "aven_core_command_prepare_split_submission": None,
        }
        if split_actions
        else {
            "aven_core_workspace_adopt_renderer_tab_in_window": None,
            "aven_core_workspace_replace_renderer_tab_for_profile_in_window": None,
        }
        if renderer_tabs
        else {"AvenGetPinnedRecentTabsApi1": 74}
        if recent_ui
        else {
            "aven_core_private_window_recent_tabs_open": None,
            "aven_core_recent_tabs_visit_shortcuts": None,
            "aven_core_regular_window_recent_tabs_open": None,
        }
        if recent_tabs
        else {"aven_core_workspace_open_background_link_in_window": 117}
        if background_link
        else {
            "aven_core_workspace_begin_tab_close_in_window": 115,
            "aven_core_workspace_finish_tab_close_in_window": 116,
        }
    )
    found, seen, capability_ordinals = [], set(), set()
    for index in range(names):
        address = field(pointers + index * 4)
        chars = []
        for offset in range(256):
            byte = data[rva(address + offset, 1)]
            if byte == 0:
                break
            if byte > 127:
                raise ValueError("Non-ASCII Core export name")
            chars.append(chr(byte))
        else:
            raise ValueError("Unterminated Core export name")
        name, ordinal = "".join(chars), field(ordinals + index * 2, "H")
        if not name or name in seen or ordinal >= functions:
            raise ValueError("Invalid or duplicate Core export name/ordinal")
        seen.add(name)
        if name in expected:
            if ordinal in capability_ordinals:
                raise ValueError("Optional capability names alias one export ordinal")
            capability_ordinals.add(ordinal)
            target = field(addresses + ordinal * 4)
            if (
                (expected[name] is not None and base + ordinal != expected[name])
                or (renderer_tabs and base + ordinal <= 119)
                or not target
                or export <= target < export + export_size
            ):
                raise ValueError("The optional Core capability is not the expected direct export")
            rva(target, 1)
            found.append(name)
    return sorted(found)


def seed_multi_window_pins(fixture, spaces, origin):
    """Disposable visible rows only; owner assignment still happens through real UI."""
    result = {"pins": {}, "requests": {}}
    for role, space_key, title, folder in (
        ("pin-work-folder", "work", "Cross Work Folder Pin", True),
        ("pin-home-loose", "personal", "Cross Home Loose Pin", False),
        ("pin-work-loose", "work", "Cross Work Loose Pin", False),
    ):
        space = spaces[space_key]
        url = origin + "/feature-page?multi=" + role
        tab = {
            "id": fixture.fixture_id(),
            "url": url,
            "title": title,
            "customTitle": title,
            "pinned": True,
            "pinnedURL": url,
            "pinnedTitle": title,
        }
        if folder:
            folder_id = fixture.fixture_id()
            space.setdefault("folders", []).append({"id": folder_id, "name": "Cross Pin Folder", "collapsed": False})
            tab["folderID"] = folder_id
        space["tabs"].append(tab)
        result["pins"][role] = {
            "tab": tab.copy(),
            "space": space["id"],
            "space_name": space["name"],
            "profile": space["profileID"],
        }
    for role in ("request-work-primary", "request-home-last", "request-work-middle"):
        key = "personal" if MULTI_WINDOW_PROFILES[role] == "personal" else "work"
        space, title = spaces[key], "Cross Draft " + role
        tab = {
            "id": fixture.fixture_id(),
            "url": origin + "/feature-page?multi=" + role,
            "title": title,
            "customTitle": title,
            "pinned": False,
        }
        space["tabs"].append(tab)
        result["requests"][role] = {"tab": tab.copy(), "space": space["id"], "space_name": space["name"]}
    return result


def seed_download_targets(root, spaces):
    """Keep every real Chromium transfer inside this run's disposable directory."""
    for profile_id in dict.fromkeys(space["profileID"] for space in spaces.values()):
        target = root / "downloads" / profile_id
        target.mkdir(parents=True, exist_ok=True)
        profile = root / "browser" / ("Profile " + profile_id)
        profile.mkdir(parents=True, exist_ok=True)
        with (profile / "Preferences").open("x", encoding="utf-8") as stream:
            json.dump({"download": {"default_directory": str(target), "prompt_for_download": False}}, stream)


def load_fixture(path):
    spec = importlib.util.spec_from_file_location("aven_owned_fixture", path)
    fixture = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fixture)
    return fixture


def page(token):
    return (
        """<!doctype html><meta charset=utf-8><title>Normal Child Keyboard</title>
<style>body{font:24px system-ui;padding:32px}input{font:inherit}</style>
<h1>Normal keyboard fixture</h1><label>Draft <input id=draft aria-label="Normal child draft"></label>
<script>
const token='"""
        + token
        + """', draft=document.querySelector('#draft');
const record=(kind,key='')=>fetch('/event/normal-keys/'+token+'/'+kind+'/'+encodeURIComponent(key)+'/'+
 encodeURIComponent(draft.value)+'/'+(document.activeElement===draft)+'/'+document.hasFocus(),{method:'POST',keepalive:true});
record('loaded');
document.addEventListener('keydown',e=>{
 if(e.isTrusted && e.key==='Tab' && document.hasFocus()) record('tab','Tab');
 if(e.isTrusted && e.target===draft && document.activeElement===draft && document.hasFocus() &&
    ['x','Backspace'].includes(e.key)) record('key',e.key);
},true);
draft.addEventListener('input',e=>{
 if(e.isTrusted && document.activeElement===draft && document.hasFocus()) record('value');
});
draft.addEventListener('focusin',e=>{if(e.isTrusted && document.hasFocus())record('edit-focus');});
addEventListener('pagehide',()=>record('retired'));
</script>"""
    )


def serve_normal(module, root, dock):
    fixture = load_fixture(module)

    class Handler(fixture.Fixture):
        def do_GET(self):
            if self.path == "/smoke-results":
                body = json.dumps(
                    {"requests": self.server.requests, "loads": self.server.loads, "events": self.server.events}
                ).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            elif self.path == "/normal-primary":
                self.server.requests.append(self.path)
                token = uuid4().hex
                self.server.loads["normal_primary"].append(token)
                self.respond(
                    "<!doctype html><meta charset=utf-8><title>Normal Primary Ready</title>"
                    "<h1>Primary readiness fixture</h1><script>"
                    "addEventListener('DOMContentLoaded',()=>fetch('/event/normal-primary/"
                    + token
                    + "/ready',{method:'POST',keepalive:true}));</script>"
                )
            elif self.path == "/normal-child":
                self.server.requests.append(self.path)
                token = uuid4().hex
                self.server.loads["normal_child"].append(token)
                self.respond(page(token))
            elif self.path == "/favicon.ico":
                body = (Path(__file__).parent / "fixtures/sidebar-favicon.png").read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "image/png")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                self.server.requests.append(self.path)
                self.send_error(404)

        def do_POST(self):
            allowed = self.path.startswith(("/event/normal-keys/", "/event/normal-primary/"))
            if not allowed or len(self.path) > 256 or len(self.server.events) >= 32:
                self.send_error(400)
                return
            super().do_POST()

    with ExitStack() as stack:
        server = stack.enter_context(fixture.ThreadingHTTPServer(("127.0.0.1", 0), Handler))
        server.requests, server.events, server.loads = [], [], {"normal_child": [], "normal_primary": []}
        origin = fixture.origin_for(server)
        spaces = fixture.seed_workspace(root / "browser", origin)
        workspace = root / "browser/Default/Workspace.json"
        saved = json.loads(workspace.read_text(encoding="utf-8"))
        personal = spaces["personal"]
        personal["tabs"][0].update(url=origin + "/normal-primary", title="Normal Primary Ready")
        saved.update(spaces=[personal], selectedSpaceID=personal["id"], sidebarVisible=True, sidebarPosition=dock)
        workspace.write_text(json.dumps(saved), encoding="utf-8")
        with (root / "seed.json").open("x", encoding="utf-8") as stream:
            json.dump(
                {
                    "origin": origin,
                    "space": personal["id"],
                    "profile": personal["profileID"],
                    "primary_tab": personal["selectedTabID"],
                },
                stream,
            )
        server.serve_forever()


def serve_child(module, root, dock, case):
    fixture = load_fixture(module)

    class Handler(fixture.Fixture):
        def do_GET(self):
            if self.path == "/smoke-results":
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
            elif self.path in ("/child2-download-personal", "/child2-download-work"):
                key = self.path.removeprefix("/child2-download-")
                self.server.requests.append(self.path)
                matches = ("aven-child-profile=" + key) in [
                    part.strip() for part in self.headers.get("Cookie", "").split(";")
                ]
                self.server.downloads[key]["cookie_matches"] = matches
                if not matches or case != "Downloads":
                    self.send_error(409)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Disposition", 'attachment; filename="aven-child-' + key + '.bin"')
                self.send_header("Content-Length", "33554432")
                self.end_headers()
                try:
                    for _ in range(1024):
                        self.wfile.write(b"F" * 32768)
                        self.wfile.flush()
                        self.server.downloads[key]["bytes_sent"] += 32768
                        fixture.time.sleep(0.05)
                except (BrokenPipeError, ConnectionResetError):
                    self.server.downloads[key]["disconnected"] = True
            else:
                super().do_GET()

        def respond(self, content):
            if self.path in ("/child-personal", "/child-work", "/child-personal-next"):
                key = "work" if self.path == "/child-work" else "personal"
                if case == "Downloads":
                    label = "Work" if key == "work" else "Personal"
                    content = content.replace(
                        "<script>",
                        '<p><a id=child2download download href="/child2-download-'
                        + key
                        + '">Download '
                        + label
                        + " fixture</a></p><script>",
                        1,
                    )
                    content = content.replace(
                        "</script>",
                        "document.cookie = 'aven-child-profile=" + key + "; Path=/; SameSite=Lax';\n"
                        "child2download.addEventListener('click', event => "
                        "record('child2-download-click', event.isTrusted ? 'trusted' : 'other'));\n</script>",
                        1,
                    )
                content = content.replace(
                    "</script>",
                    """
for (const type of ['pointerdown', 'pointerup', 'click']) {
  draft.addEventListener(type, event => {
    const mouse = event.isTrusted && event.target === draft && event.pointerType === 'mouse' && event.button === 0;
    record('child-footer-edit-' + type, mouse ? 'trusted-mouse' : 'other');
    if (type === 'click')
      record('child-footer-edit-dom-focus', document.activeElement === draft && document.hasFocus() ? 'yes' : 'no');
  });
}
draft.addEventListener('focusin', event => {
  if (event.isTrusted && event.target === draft) record('child-footer-edit-focusin');
});
draft.addEventListener('keydown', event => {
  if (event.isTrusted && event.target === draft && document.activeElement === draft && document.hasFocus() &&
      ['x', 'Backspace'].includes(event.key)) record('child-command-return-key', event.key);
});
</script>""",
                    1,
                )
            super().respond(content)

    with ExitStack() as stack:
        server = stack.enter_context(fixture.ThreadingHTTPServer(("127.0.0.1", 0), Handler))
        server.requests, server.events = [], []
        server.loads = {key: [] for key in fixture.PAGES}
        server.downloads = {
            key: {"cookie_matches": None, "bytes_sent": 0, "disconnected": False} for key in ("personal", "work")
        }
        origin = fixture.origin_for(server)
        spaces = fixture.seed_workspace(root / "browser", origin)
        workspace = root / "browser/Default/Workspace.json"
        saved = json.loads(workspace.read_text(encoding="utf-8"))
        saved.update(spaces=[spaces[key] for key in ("personal", "work")], sidebarVisible=True, sidebarPosition=dock)
        workspace.write_text(json.dumps(saved), encoding="utf-8")
        for key, title, marker in (
            ("child-personal", "Child Personal", "Personal"),
            ("child-work", "Child Work", "Work"),
            ("child-personal-next", "Child Personal Next", "Personal"),
        ):
            fixture.PAGES[key] = (title, marker)
            server.loads[key] = []
        if case == "Downloads":
            seed_download_targets(root, spaces)
        with (root / "seed.json").open("x", encoding="utf-8") as stream:
            json.dump({"origin": origin, "spaces": spaces}, stream)
        server.serve_forever()


def feature_page(token, protect=False):
    """Real same-document metadata events; all mutations require trusted user input."""
    return r"""<!doctype html><meta charset=utf-8><title>Feature Original</title>
<style>body{font:22px system-ui;padding:32px}input,button{font:inherit;margin:8px}</style>
<h1>Feature document TOKEN</h1><label>Feature draft <input id=draft aria-label="Feature draft"></label>
<button id=metadata>Change current document metadata</button><p id=version>Revision 0</p>
<label>Feature trusted input <input id=trustedInput aria-label="Feature trusted input" readonly tabindex=-1></label>
<label>Feature trusted pointer count <input id=trustedPointers aria-label="Feature trusted pointer count" value=0 readonly tabindex=-1></label>
<script>
const token='TOKEN',draft=document.querySelector('#draft'),version=document.querySelector('#version');
const trustedInput=document.querySelector('#trustedInput'),trustedPointers=document.querySelector('#trustedPointers');
let revision=Number((location.hash.match(/^#revision-(\d+)$/)||[])[1]||0);
if(revision){document.title='Feature Revision '+revision;version.textContent='Revision '+revision;}
const record=(kind,detail='')=>navigator.sendBeacon('/event/feature/'+token+'/'+kind+'/'+encodeURIComponent(detail));
document.cookie='aven-feature=retained; Path=/; SameSite=Lax';
localStorage.setItem('aven-feature','retained');
record('ready',location.href);
for(const kind of ['input','focusin','keydown','pointerdown','pointerup','click'])
 draft.addEventListener(kind,e=>{if(e.isTrusted){
  if(kind==='input')trustedInput.value=draft.value;
  record(kind,draft.value);
 }});
for(const kind of ['pointerdown','pointerup','click'])
 document.addEventListener(kind,e=>{if(e.isTrusted){
  trustedPointers.value=String(Number(trustedPointers.value)+1);
  record('page-pointer',kind+':'+e.target.id);
 }},true);
metadata.addEventListener('click',e=>{
 if(!e.isTrusted)return;
 revision++;history.replaceState(null,'','#revision-'+revision);
 document.title='Feature Revision '+revision;version.textContent='Revision '+revision;
 record('metadata',JSON.stringify({revision,url:location.href,title:document.title,draft:draft.value,
 cookie:document.cookie,storage:localStorage.getItem('aven-feature')}));
});
if(PROTECT)addEventListener('beforeunload',e=>{if(draft.value){record('beforeunload',draft.value);e.preventDefault();e.returnValue='';}});
addEventListener('pagehide',()=>record('retired'));
</script>""".replace("TOKEN", token).replace("PROTECT", "true" if protect else "false")


def quick_view_source_page(token, owner):
    marker = "personal" if owner == "primary" else "work"
    link = (
        '<p><a id=qv href="/quick-view-preview?owner=' + owner + '" target="_blank">Preview same-profile page</a></p>'
    )
    layout = (
        "<style>body{font:16px/1.35 system-ui;margin:0;padding:12px}"
        "h1{font-size:18px;margin:0 0 12px;overflow-wrap:anywhere}label{display:block}"
        "input,button{box-sizing:border-box;max-width:100%;margin:4px 0}"
        "input{display:block;width:100%}p{margin:8px 0}</style>"
    )
    source = feature_page(token, True).replace("<h1>", layout + "<h1>", 1)
    source = source.replace("<button id=metadata>", link + "<button id=metadata>", 1)
    return source + (
        '<label>Quick View stored profile marker <input id=qvProfile aria-label="Quick View stored profile marker" readonly tabindex=-1></label>'
        '<label>Quick View source gesture <input id=qvGesture aria-label="Quick View source gesture" readonly tabindex=-1></label>'
        "<script>const qvMarker=" + json.dumps(marker) + ";"
        "document.cookie='aven-qv-profile='+qvMarker+'; Path=/; SameSite=Lax';"
        "localStorage.setItem('aven-qv-profile',qvMarker);qvProfile.value=localStorage.getItem('aven-qv-profile');"
        "qv.addEventListener('click',e=>{if(e.isTrusted){qvGesture.value=JSON.stringify({shift:e.shiftKey,control:e.ctrlKey,alt:e.altKey,meta:e.metaKey,activeId:document.activeElement.id});record('quick-view-link',qvGesture.value);}});</script>"
    )


def quick_view_preview_page(token):
    return r"""<!doctype html><meta charset=utf-8><title>Quick View Live Preview</title>
<style>body{font:22px system-ui;padding:32px}input{font:inherit;margin:8px}</style>
<h1>Quick View document TOKEN</h1><label>Quick View draft <input id=draft aria-label="Quick View draft" autofocus></label>
<label>Quick View trusted input <input id=trustedInput aria-label="Quick View trusted input" readonly tabindex=-1></label>
<label>Quick View trusted pointer count <input id=trustedPointers aria-label="Quick View trusted pointer count" value=0 readonly tabindex=-1></label>
<label>Quick View stored profile marker <input id=profileMarker aria-label="Quick View stored profile marker" readonly tabindex=-1></label>
<label>Quick View live document state <input id=liveState aria-label="Quick View live document state" readonly tabindex=-1></label>
<script>
const token='TOKEN',draft=document.querySelector('#draft'),trustedInput=document.querySelector('#trustedInput');
const trustedPointers=document.querySelector('#trustedPointers');profileMarker.value=localStorage.getItem('aven-qv-profile')||'';
history.replaceState({avenQuickView:token},'');
const updateLiveState=()=>{
 const marker=(document.cookie.match(/(?:^|; )aven-qv-profile=(personal|work)(?:;|$)/)||[])[1]||'';
 liveState.value=JSON.stringify({token,history:history.state&&history.state.avenQuickView,
  entries:history.length,cookie:marker,storage:localStorage.getItem('aven-qv-profile')||''});
};
updateLiveState();addEventListener('resize',updateLiveState);draft.addEventListener('focusin',updateLiveState);
const record=(kind,value='')=>navigator.sendBeacon('/event/feature/'+token+'/'+kind+'/'+encodeURIComponent(value));
record('quick-view-ready',location.href);
draft.addEventListener('input',e=>{if(e.isTrusted){trustedInput.value=draft.value;updateLiveState();}});
for(const kind of ['pointerdown','pointerup','click'])document.addEventListener(kind,e=>{if(e.isTrusted){trustedPointers.value=String(Number(trustedPointers.value)+1);}},true);
addEventListener('beforeunload',e=>{if(draft.value){record('quick-view-beforeunload',draft.value);e.preventDefault();e.returnValue='';}});
addEventListener('pagehide',()=>record('quick-view-retired'));
</script>""".replace("TOKEN", token)


def renderer_blank_page():
    """The opener writes this live document through Chromium's real WindowProxy."""
    return feature_page("RENDERER-TOKEN", True) + (
        '<label>Renderer live identity <input id=rendererIdentity aria-label="Renderer live identity" readonly tabindex=-1></label>'
        "<script>document.title='Renderer live blank';draft.value='renderer-created draft '+token.slice(0,8);"
        "history.pushState({rendererNonce:token},'');"
        "const rendererIdentity=document.querySelector('#rendererIdentity');"
        "const rendererUpdate=()=>rendererIdentity.value=JSON.stringify({token,draft:draft.value,"
        "history_length:history.length,history_state:history.state,opener_live:window.opener!==null});"
        "rendererUpdate();draft.addEventListener('input',rendererUpdate);</script>"
    )


def multi_window_page(token, role, initialize=True):
    """Real trusted feature page plus a controlled per-profile positive witness."""
    expected = MULTI_WINDOW_PROFILES[role]
    return feature_page(token, True) + (
        '<label>Multiwindow profile state <input id=mwState aria-label="Multiwindow profile state" readonly tabindex=-1></label>'
        '<label>Multiwindow profile echo <input id=mwEcho aria-label="Multiwindow profile echo" readonly tabindex=-1></label>'
        "<button id=mwCheck>Verify multiwindow profile</button><script>"
        "const mwRole=" + json.dumps(role) + ",mwExpected=" + json.dumps(expected) + ";"
        "const mwInitialize=" + json.dumps(initialize) + ";document.title='Multiwindow '+mwRole;"
        "if(mwInitialize && localStorage.getItem('aven-multi-profile')===null){"
        "localStorage.setItem('aven-multi-profile',mwExpected);"
        "document.cookie='aven-multi-profile='+mwExpected+'; Path=/; SameSite=Lax';}"
        "const mwState=document.querySelector('#mwState'),mwEcho=document.querySelector('#mwEcho');let mwSequence=0;"
        "const mwUpdate=()=>{const sequence=++mwSequence;"
        "const match=document.cookie.match(/(?:^|; )aven-multi-profile=(personal|work)(?:;|$)/);"
        "mwState.value=JSON.stringify({token,cookie:match?match[1]:'',storage:localStorage.getItem('aven-multi-profile')||''});"
        "fetch('/multi-window-echo?multi='+mwRole+'&token='+token).then(r=>{if(!r.ok)throw Error('profile echo refused');return r.json();})"
        ".then(value=>{mwEcho.value=JSON.stringify({token:value.token,role:value.role,cookie:value.cookie,sequence});});};"
        "mwUpdate();document.querySelector('#mwCheck').addEventListener('click',e=>{if(e.isTrusted)mwUpdate();});</script>"
        '<label>Multiwindow document state <input id=mwDocument aria-label="Multiwindow document state" readonly tabindex=-1></label>'
        "<button id=mwHistory>Advance multiwindow history</button><script>"
        "const mwDocument=document.querySelector('#mwDocument');let mwHistoryStep=0;"
        "const mwDocumentUpdate=()=>mwDocument.value=JSON.stringify({token,href:location.href,title:document.title,"
        "history_length:history.length,history_state:history.state,draft:draft.value,opener_null:window.opener===null});"
        "mwDocumentUpdate();draft.addEventListener('input',mwDocumentUpdate);"
        "metadata.addEventListener('click',mwDocumentUpdate);addEventListener('popstate',mwDocumentUpdate);"
        "document.querySelector('#mwHistory').addEventListener('click',e=>{if(!e.isTrusted)return;"
        "history.pushState({step:++mwHistoryStep},'', '#mw-history-'+mwHistoryStep);mwDocumentUpdate();});</script>"
        '<a id=mwBackground aria-label="Background same-profile link">Open in background</a>'
        '<a id=mwAssigned aria-label="Background assigned-profile link">Open assigned site in background</a><script>'
        "document.querySelector('#mwBackground').href='/feature-page?multi='+"
        "(mwRole==='primary'?'background-primary':'background-child');"
        "const mwAssignedURL=new URL('/feature-page?multi=background-assigned',location);"
        "mwAssignedURL.hostname='localhost';document.querySelector('#mwAssigned').href=mwAssignedURL.href;</script>"
        '<a id=mwAdopt aria-label="Renderer foreground tab" target=_blank rel=opener>Open renderer tab</a>'
        '<a id=mwAdoptNoopener aria-label="Renderer noopener tab" target=_blank rel=noopener>Open isolated renderer tab</a>'
        '<a id=mwAdoptAssigned aria-label="Renderer assigned-profile tab" target=_blank rel=noopener>Open assigned renderer tab</a>'
        '<a id=mwAdoptNavigate aria-label="Adopted page assigned-profile link">Navigate adopted tab to assigned site</a><script>'
        "const mwAdoptOwner=mwRole==='primary'||mwRole.endsWith('-primary')?'primary':'child';"
        "document.querySelector('#mwAdopt').href='/feature-page?multi=adopt-'+mwAdoptOwner;"
        "document.querySelector('#mwAdoptNoopener').href='/feature-page?multi=adopt-noopener-'+mwAdoptOwner;"
        "const mwAdoptAssignedURL=new URL('/feature-page?multi=adopt-assigned-'+mwAdoptOwner,location);"
        "mwAdoptAssignedURL.hostname='localhost';"
        "const mwAdoptDirectURL=new URL(mwAdoptAssignedURL);mwAdoptDirectURL.search='?multi=adopt-direct-'+mwAdoptOwner;"
        "document.querySelector('#mwAdoptAssigned').href=mwAdoptDirectURL.href;"
        "document.querySelector('#mwAdoptNavigate').href=mwAdoptAssignedURL.href;</script>"
        "<button id=mwAdoptLive>Renderer live blank tab</button><script>"
        "const mwRendererMarkup=" + json.dumps(renderer_blank_page()).replace("</", "<\\/") + ";"
        "document.querySelector('#mwAdoptLive').addEventListener('click',e=>{if(!e.isTrusted)return;"
        "const popup=window.open('about:blank','_blank');if(!popup)return;"
        "const nonce=crypto.randomUUID().replaceAll('-','');"
        "popup.document.open();popup.document.write(mwRendererMarkup.replaceAll('RENDERER-TOKEN',nonce));popup.document.close();});</script>"
        "<button id=mwScriptClose>Close renderer-created tab</button><script>"
        "document.querySelector('#mwScriptClose').addEventListener('click',e=>{if(e.isTrusted)window.close();});</script>"
    )


def expired_loopback_context():
    """Create this test's expired certificate without installing it or persisting a shared key."""
    openssl = os.environ.get("AVEN_TEST_OPENSSL") or shutil.which("openssl")
    if not openssl or not Path(openssl).is_absolute():
        raise RuntimeError("Set AVEN_TEST_OPENSSL to the absolute path of OpenSSL 3.5 or newer")
    context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    with tempfile.TemporaryDirectory(prefix="aven-expired-loopback-") as directory:
        certificate = Path(directory) / "localhost.pem"
        key = Path(directory) / "localhost.key"
        subprocess.run(
            [
                openssl,
                "req",
                "-x509",
                "-batch",
                "-newkey",
                "rsa:2048",
                "-noenc",
                "-subj",
                "/CN=127.0.0.1",
                "-addext",
                "subjectAltName=IP:127.0.0.1",
                "-not_before",
                "20200101000000Z",
                "-not_after",
                "20200102000000Z",
                "-keyout",
                str(key),
                "-out",
                str(certificate),
            ],
            check=True,
            timeout=20,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        )
        context.load_cert_chain(certificate, key)
    return context


def serve_features(module, root, dock, case):
    sidebar_split_join = case == "SidebarSplitJoin"
    if sidebar_split_join:
        case = "MultiWindow"
    fixture = load_fixture(module)

    class Handler(fixture.Fixture):
        def do_GET(self):
            route = self.path.split("?", 1)[0] if case in ("Settings", "QuickView", "MultiWindow") else self.path
            if getattr(self.server, "is_tls", False):
                self.server.tls_requests.append(self.path)
            if case == "MultiWindow" and route == "/multi-window-reload-release":
                query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
                role = query.get("multi", [])
                if set(query) != {"multi"} or len(role) != 1 or role[0] not in ("reload-personal", "reload-work"):
                    self.send_error(400)
                    return
                with self.server.multi_window_lock:
                    for pending_role, gate in self.server.reload_responses:
                        if pending_role == role[0]:
                            gate.set()
                self.send_response(204)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if case == "MultiWindow" and route in ("/feature-page", "/multi-window-state", "/multi-window-echo"):
                if len(self.path) > 512:
                    self.send_error(400)
                    return
                query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
                if route == "/multi-window-state":
                    if query:
                        self.send_error(400)
                        return
                    with self.server.multi_window_lock:
                        body = json.dumps(self.server.multi_window).encode()
                else:
                    role = query.get("multi", [""])
                    allowed = {"multi"} if route == "/feature-page" else {"multi", "token"}
                    if (
                        set(query) != allowed
                        or len(role) != 1
                        or role[0] not in MULTI_WINDOW_PROFILES
                        or (role[0].startswith("row-join-") and not sidebar_split_join)
                    ):
                        self.send_error(400)
                        return
                    cookie = SimpleCookie()
                    try:
                        cookie.load(self.headers.get("Cookie", "")[:512])
                    except (CookieError, ValueError):
                        cookie = SimpleCookie()
                    marker = cookie.get("aven-multi-profile")
                    marker = marker.value if marker and marker.value in ("personal", "work") else None
                    if route == "/feature-page":
                        token = uuid4().hex
                        with self.server.multi_window_lock:
                            reveal_source = role[0].startswith("reveal-")
                            reload_source = role[0].startswith("reload-")
                            background_source = role[0].startswith("background-")
                            adoption_source = role[0].startswith("adopt-")
                            split_source = role[0].startswith("split-")
                            source_count = sum(
                                row["role"].startswith("reveal-") == reveal_source
                                and row["role"].startswith("reload-") == reload_source
                                and row["role"].startswith("background-") == background_source
                                and row["role"].startswith("adopt-") == adoption_source
                                and row["role"].startswith("split-") == split_source
                                for row in self.server.multi_window["sources"]
                            )
                            if source_count >= (
                                8
                                if background_source or split_source
                                else 12
                                if reveal_source or reload_source or adoption_source
                                else 24
                            ):
                                self.send_error(429)
                                return
                            initialize = (
                                role[0] != "last"
                                and not adoption_source
                                and (not background_source or role[0] == "background-seed-work")
                                and not any(row["role"] == role[0] for row in self.server.multi_window["sources"])
                            )
                            background_drop = (
                                role[0] == "background-assigned" and not (root / "background-retry-ready").is_file()
                            )
                            self.server.multi_window["sources"].append(
                                {
                                    "role": role[0],
                                    "token": token,
                                    "path": self.path,
                                    "cookie": marker,
                                    **(
                                        {
                                            "host": self.headers.get("Host", ""),
                                            "response": "profile_refused"
                                            if role[0] != "background-seed-work"
                                            and marker != MULTI_WINDOW_PROFILES[role[0]]
                                            else "dropped"
                                            if background_drop
                                            else "document",
                                        }
                                        if background_source or adoption_source
                                        else {}
                                    ),
                                }
                            )
                            self.server.requests.append(self.path)
                            self.server.loads[route].append(token)
                        page = multi_window_page(token, role[0], initialize)
                        if sidebar_split_join and (role[0] == "primary" or role[0].startswith("row-join-")):
                            title = "Row Join " + ("A" if role[0] == "primary" else role[0][-1].upper())
                            page = page.replace("<title>Feature Original</title>", "<title>" + title + "</title>", 1)
                            page = page.replace(
                                "document.title='Multiwindow '+mwRole;", "document.title=" + json.dumps(title) + ";", 1
                            )
                        if (
                            (background_source or adoption_source)
                            and role[0] != "background-seed-work"
                            and marker != MULTI_WINDOW_PROFILES[role[0]]
                        ):
                            self.send_error(403, "Background request used the wrong browser profile")
                            return
                        if background_drop:
                            # Keep all initial/reselect attempts failed until the owned test explicitly
                            # releases this disposable file gate, then presses the real Reload control.
                            self.close_connection = True
                            try:
                                self.connection.shutdown(socket.SHUT_RDWR)
                            except OSError:
                                pass
                            return
                        if split_source or (sidebar_split_join and role[0] != "primary"):
                            # Each simultaneously visible pane has an unambiguous read-only witness.
                            for name in (
                                "Feature draft",
                                "Feature trusted input",
                                "Feature trusted pointer count",
                                "Multiwindow profile state",
                                "Multiwindow profile echo",
                                "Multiwindow document state",
                            ):
                                page = page.replace(
                                    'aria-label="' + name + '"', 'aria-label="' + name + " " + role[0] + '"'
                                )
                            page = page.replace("Advance multiwindow history", "Advance split history " + role[0])
                        if not reload_source:
                            self.respond(page)
                            return
                        # These late, explicit routes use the same held-tail contract as PrivateFixture.
                        for name in (
                            "Feature draft",
                            "Multiwindow profile state",
                            "Multiwindow profile echo",
                            "Multiwindow document state",
                        ):
                            page = page.replace(
                                'aria-label="' + name + '"', 'aria-label="' + name + " " + role[0] + '"'
                            )
                        body = page.encode("utf-8")
                        gate = Event()
                        with self.server.multi_window_lock:
                            self.server.reload_responses.append((role[0], gate))
                        self.connection.settimeout(5)
                        try:
                            self.send_response(200)
                            self.send_header("Content-Type", "text/html; charset=utf-8")
                            self.send_header("Cache-Control", "no-store")
                            self.send_header("Content-Length", str(len(body) + 1))
                            self.end_headers()
                            self.wfile.write(body)
                            self.wfile.flush()
                            if gate.wait(120):
                                self.wfile.write(b" ")
                                self.wfile.flush()
                            else:
                                with self.server.multi_window_lock:
                                    self.server.multi_window["reload_timeouts"].append(token)
                        except (BrokenPipeError, ConnectionResetError, TimeoutError):
                            pass
                        finally:
                            gate.set()
                        return
                    tokens = query.get("token", [])
                    if len(tokens) != 1:
                        self.send_error(400)
                        return
                    with self.server.multi_window_lock:
                        source = next(
                            (
                                row
                                for row in self.server.multi_window["sources"]
                                if row["token"] == tokens[0] and row["role"] == role[0]
                            ),
                            None,
                        )
                        if source is None:
                            self.send_error(400)
                            return
                        if len(self.server.multi_window["echoes"]) >= 128:
                            self.send_error(429)
                            return
                        value = {"role": role[0], "token": tokens[0], "cookie": marker}
                        self.server.multi_window["echoes"].append(value)
                        body = json.dumps(value).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            if case == "QuickView" and route == "/quick-view-state":
                with self.server.quick_view_lock:
                    body = json.dumps(self.server.quick_view).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            if case == "QuickView" and route == "/quick-view-preview":
                query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
                owner = query.get("owner", [""])
                if len(self.path) > 512 or len(owner) != 1 or owner[0] not in ("primary", "child"):
                    self.send_error(400)
                    return
                cookie = SimpleCookie()
                try:
                    cookie.load(self.headers.get("Cookie", "")[:512])
                except (CookieError, ValueError):
                    cookie = SimpleCookie()
                marker = cookie.get("aven-qv-profile")
                marker = marker.value if marker and marker.value in ("personal", "work") else None
                token = uuid4().hex
                with self.server.quick_view_lock:
                    if len(self.server.quick_view["previews"]) >= 32:
                        self.send_error(429)
                        return
                    self.server.quick_view["previews"].append(
                        {"token": token, "owner": owner[0], "path": self.path, "profile_cookie": marker}
                    )
                    self.server.loads["/quick-view-preview"].append(token)
                    self.server.requests.append(self.path)
                self.respond(quick_view_preview_page(token))
                return
            if case == "QuickView" and route == "/feature-page":
                owner = parse_qs(urlsplit(self.path).query, keep_blank_values=True).get("owner", ["primary"])
                if len(self.path) > 512 or len(owner) != 1 or owner[0] not in ("primary", "child"):
                    self.send_error(400)
                    return
                token = uuid4().hex
                with self.server.quick_view_lock:
                    if len(self.server.quick_view["sources"]) >= 16:
                        self.send_error(429)
                        return
                    self.server.requests.append(self.path)
                    self.server.loads[route].append(token)
                    self.server.quick_view["sources"].append({"token": token, "owner": owner[0], "path": self.path})
                self.respond(quick_view_source_page(token, owner[0]))
                return
            if case == "Settings" and route == "/site-styles-fixture":
                token = uuid4().hex
                self.server.requests.append(self.path)
                self.server.loads.setdefault(route, []).append(token)
                page = Path(__file__).with_name("fixtures").joinpath("site-styles.html").read_text()
                self.respond(page.replace("__AVEN_STYLE_DOCUMENT_TOKEN__", json.dumps(token)))
                return
            if self.path == "/smoke-results":
                body = json.dumps(
                    {
                        "requests": self.server.requests,
                        "loads": self.server.loads,
                        "events": self.server.events,
                        "tls_requests": self.server.tls_requests,
                    }
                ).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            elif route in ("/feature-page", "/feature-pin"):
                token = uuid4().hex
                self.server.requests.append(self.path)
                self.server.loads[route].append(token)
                self.respond(feature_page(token, case in ("SelectedClose", "SpaceEditor")))
            elif self.path == "/favicon.ico":
                body = (Path(__file__).parent / "fixtures/sidebar-favicon.png").read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "image/png")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                self.send_error(404)

        def do_POST(self):
            limit = 1024 if case == "MultiWindow" else 256
            if not self.path.startswith("/event/feature/") or len(self.path) > 2048 or len(self.server.events) >= limit:
                self.send_error(400)
                return
            super().do_POST()

    with ExitStack() as stack:
        server = stack.enter_context(fixture.ThreadingHTTPServer(("127.0.0.1", 0), Handler))
        server.requests, server.events, server.tls_requests = [], [], []
        server.loads = {"/feature-page": [], "/feature-pin": []}
        if case == "MultiWindow":
            server.multi_window_lock = Lock()
            server.multi_window = {"sources": [], "echoes": [], "reload_timeouts": []}
            server.reload_responses = []

            def release_reload_responses():
                with server.multi_window_lock:
                    for _, gate in server.reload_responses:
                        gate.set()

            stack.callback(release_reload_responses)
        if case == "QuickView":
            server.loads["/quick-view-preview"] = []
            server.quick_view_lock = Lock()
            server.quick_view = {"sources": [], "previews": []}
        origin = fixture.origin_for(server)
        spaces = fixture.seed_workspace(root / "browser", origin)
        personal, work = spaces["personal"], spaces["work"]
        primary_url = "/feature-page?settings=primary#full" if case == "Settings" else "/feature-page"
        if case == "QuickView":
            primary_url = "/feature-page?owner=primary#full"
        if case == "MultiWindow":
            primary_url = "/feature-page?multi=primary"
        personal["tabs"][0].update(url=origin + primary_url, title="Feature Original")
        work.update(tabs=[], selectedTabID=None)
        cross_owner_pins = (
            seed_multi_window_pins(fixture, spaces, origin)
            if case == "MultiWindow" and not sidebar_split_join
            else None
        )
        sidebar_reveal = (
            seed_sidebar_reveal(fixture, spaces, origin) if case == "MultiWindow" and not sidebar_split_join else None
        )
        sidebar_split_seed = seed_sidebar_split_join(fixture, personal, origin) if sidebar_split_join else None
        spare = None
        if case == "SpaceEditor":
            work["theme"] = {"appearance": "automatic", "grain": 0.31}
            spare = dict(work, id=fixture.fixture_id(), name="Editor Spare", tabs=[], folders=[], selectedTabID=None)
        if case == "SelectedClose":
            work["tabs"] = [
                {
                    "id": fixture.fixture_id(),
                    "url": origin + "/feature-page#revision-7",
                    "title": "Feature Revision 7",
                    "pinned": True,
                    "pinnedURL": origin + "/feature-page",
                    "pinnedTitle": "Feature Pin",
                }
            ]

        workspace = root / "browser/Default/Workspace.json"
        saved = json.loads(workspace.read_text(encoding="utf-8"))
        saved.update(
            spaces=[personal, work] + ([spare] if spare else []),
            selectedSpaceID=personal["id"],
            sidebarVisible=True,
            sidebarPosition=dock,
        )
        workspace.write_text(json.dumps(saved), encoding="utf-8")
        expired = None
        if case == "Security":
            import threading

            context = expired_loopback_context()
            tls = stack.enter_context(fixture.ThreadingHTTPServer(("127.0.0.1", 0), Handler))
            tls.socket = context.wrap_socket(tls.socket, server_side=True)
            tls.requests, tls.events, tls.loads = server.requests, server.events, server.loads
            tls.tls_requests, tls.is_tls = server.tls_requests, True
            expired = "https://127.0.0.1:" + str(tls.server_port) + "/feature-page"
            threading.Thread(target=tls.serve_forever, daemon=True).start()
            stack.callback(tls.shutdown)
        with (root / "seed.json").open("x", encoding="utf-8") as stream:
            json.dump(
                {
                    "origin": origin,
                    "spaces": {"personal": personal, "work": work, **({"spare": spare} if spare else {})},
                    "feature_case": "SidebarSplitJoin" if sidebar_split_join else case,
                    **({"sidebar_split_join": sidebar_split_seed} if sidebar_split_join else {}),
                    "expired_url": expired,
                    **(
                        {
                            "multi_window": {
                                role: origin + "/feature-page?multi=" + role for role in ("primary", "middle", "last")
                            },
                            "multi_window_profiles": MULTI_WINDOW_PROFILES,
                            "cross_owner_pins": cross_owner_pins,
                            "sidebar_reveal": sidebar_reveal,
                        }
                        if case == "MultiWindow"
                        else {}
                    ),
                    **(
                        {
                            "quick_view": {
                                "primary": origin + "/feature-page?owner=primary#full",
                                "child": origin + "/feature-page?owner=child#full",
                            }
                        }
                        if case == "QuickView"
                        else {}
                    ),
                },
                stream,
            )
        server.serve_forever()


if __name__ == "__main__":
    module_path, root_path, dock_side, selected_case = sys.argv[1:]
    if dock_side not in ("left", "right") or selected_case not in (
        "Normal",
        "Strong",
        "Downloads",
        "CloseVeto",
        "Creation",
        "SaveRecovery",
        "SelectedClose",
        "Security",
        "Settings",
        "QuickView",
        "MultiWindow",
        "SidebarSplitJoin",
        "SpaceEditor",
    ):
        raise ValueError("Unknown pinned child case or dock")
    if selected_case in (
        "Creation",
        "SaveRecovery",
        "SelectedClose",
        "Security",
        "Settings",
        "QuickView",
        "MultiWindow",
        "SidebarSplitJoin",
        "SpaceEditor",
    ):
        serve_features(Path(module_path), Path(root_path), dock_side, selected_case)
    elif selected_case == "Normal":
        serve_normal(Path(module_path), Path(root_path), dock_side)
    else:
        serve_child(Path(module_path), Path(root_path), dock_side, selected_case)
