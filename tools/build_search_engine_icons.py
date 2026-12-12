#!/usr/bin/env python3
"""Build shared provider paths with the existing fonttools development dependency."""

import hashlib
import json
import xml.etree.ElementTree as ET
from pathlib import Path

from fontTools.pens.recordingPen import RecordingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets/search-engines"
PROVIDERS = {
    "duckduckgo": "duckduckgo.com",
    "google": "google.com",
    "microsoftbing": "bing.com",
    "brave": "search.brave.com",
    "ecosia": "ecosia.org",
}


def build():
    paths = {}
    provenance = json.loads((ASSETS / "provenance.json").read_text())
    for entry in provenance["icons"]:
        raw = (ASSETS / (entry["slug"] + ".svg")).read_bytes()
        assert hashlib.sha256(raw).hexdigest() == entry["sha256"]
        svg = ET.fromstring(raw)
        assert svg.attrib["viewBox"] == "0 0 24 24"
        pen = RecordingPen()
        scaled = TransformPen(pen, (256 / 24, 0, 0, 256 / 24, 0, 0))
        for element in svg:
            if element.tag.rsplit("}", 1)[-1] == "path":
                parse_path(element.attrib["d"], scaled)
        commands = []
        for verb, points in pen.value:
            opcode, count = {
                "moveTo": (0, 1),
                "lineTo": (1, 1),
                "curveTo": (2, 3),
                "qCurveTo": (3, 2),
                "closePath": (4, 0),
                "endPath": (4, 0),
            }[verb]
            assert len(points) == count
            commands.append([opcode, *[round(value, 6) for point in points for value in point]])
        assert commands
        paths[PROVIDERS[entry["slug"]]] = commands
    assert len(paths) == len(PROVIDERS)
    return (json.dumps(paths, separators=(",", ":"), sort_keys=True) + "\n").encode()


if __name__ == "__main__":
    output = ROOT / "platforms/macos/Sources/AvenKit/Resources/SearchEngineIcons.json"
    output.write_bytes(build())
