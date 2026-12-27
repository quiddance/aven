"""Read Chromium release metadata from the upstream HTTPS endpoints."""

import json
import re
from contextlib import closing
from http.client import HTTPSConnection

GITILES = "https://chromium.googlesource.com/chromium/src/+/"


def _read(host, path, timeout):
    with closing(HTTPSConnection(host, timeout=timeout)) as connection:
        connection.request("GET", path)
        with connection.getresponse() as response:
            if response.status != 200:
                raise RuntimeError(f"{host} returned HTTP {response.status}")
            return response.read().decode()


def release_commit(version, *, timeout=60):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Expected a four-component Chromium release version")
    raw = _read("chromium.googlesource.com", f"/chromium/src/+/refs/tags/{version}?format=JSON", timeout)
    if not raw.startswith(")]}'\n"):
        raise ValueError("Missing Gitiles JSON prefix")
    commit = json.loads(raw[5:])["commit"]
    if not re.fullmatch("[0-9a-f]{40}", commit):
        raise ValueError("Invalid Chromium tag")
    return commit


def latest_mac_version():
    raw = _read(
        "versionhistory.googleapis.com", "/v1/chrome/platforms/mac_arm64/channels/stable/versions?pageSize=1", 60
    )
    return json.loads(raw)["versions"][0]["version"]
