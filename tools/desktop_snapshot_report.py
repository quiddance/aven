"""Build a private offline preview from a complete, validated desktop snapshot suite."""

import base64
import json
import os
import struct
import zlib
from pathlib import Path
from types import SimpleNamespace

if __package__:
    from . import desktop_snapshots as snapshots
else:
    import desktop_snapshots as snapshots

TEMPLATE = Path(__file__).with_suffix(".html")
PLACEHOLDER = "__REPORT_DATA__"
MAX_RAW = 256 * 1024 * 1024
MAX_PAYLOAD = 64 * 1024 * 1024
PAIRS = {
    "cross": ("baseline", "candidate"),
    "repeat_cross": ("main_repeat", "candidate_repeat"),
    "main_repeat": ("baseline", "main_repeat"),
    "candidate_repeat": ("candidate", "candidate_repeat"),
}


def png(frame, rgba):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    width, height = frame["width"], frame["height"]
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    stride = width * 4
    rows = b"".join(b"\0" + rgba[i : i + stride] for i in range(0, len(rgba), stride))
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
    return "data:image/png;base64," + base64.b64encode(data).decode("ascii")


def preview(frame, raw):
    rgba = bytearray(raw)
    if frame["format"] == "bgra":
        rgba[::4], rgba[2::4] = rgba[2::4], rgba[::4]
    if frame["alpha"] == "premultiplied":
        for i, alpha in enumerate(rgba[3::4]):
            if 0 < alpha < 255:
                for j in range(4 * i, 4 * i + 3):
                    rgba[j] = min(255, (rgba[j] * 255 + alpha // 2) // alpha)
    return png(frame, rgba)


def images(frame, captures, report):
    raw = {}
    for name in ("cross", "repeat_cross"):
        comparison = report if name == "cross" else report[name]
        item = comparison["frames"][frame["id"]]
        for role, key in zip(PAIRS[name], ("reference_sha256", "candidate_sha256"), strict=True):
            raw[role] = snapshots.read(captures[role], dict(frame, sha256=item[key]))
    result = {role: preview(frame, data) for role, data in raw.items()}
    # Compare original bytes, including alpha, before any preview conversion.
    for name, (left, right) in PAIRS.items():
        mask = bytearray()
        for a, b in zip(memoryview(raw[left]).cast("I"), memoryview(raw[right]).cast("I"), strict=True):
            mask.extend(b"\x13\x19\x23\xff" if a == b else b"\xff\x50\x4a\xff")
        result[name + "_delta"] = png(frame, mask)
    return result


def export(args, groups, result):
    output = args.html
    parent = output.parent.stat()
    if parent.st_mode & 0o077 or (hasattr(os, "getuid") and parent.st_uid != os.getuid()):
        raise snapshots.Invalid("HTML output requires a private directory")
    destination = SimpleNamespace(evidence=output, required=args.plan)
    snapshots.check_destination(destination, [])
    rendered = []
    remaining = MAX_RAW
    embedded = 0
    for group, entry in zip(groups, result["groups"], strict=True):
        destination.required = args.plan.parent / group["required"]
        captures = {role: args.plan.parent / group[role] for role in (*PAIRS["cross"], *PAIRS["repeat_cross"])}
        snapshots.check_destination(destination, captures.values())
        required, digest = snapshots.load(destination.required, "required")
        if digest != group["required_sha256"]:
            raise snapshots.Invalid("requirements changed before HTML export")
        frames = {}
        for frame in required["frames"]:
            if frame["color_space"] != "srgb" or frame["alpha"] not in ("straight", "premultiplied"):
                raise snapshots.Invalid("unsupported HTML preview format")
            remaining -= frame["width"] * frame["height"] * 4 * (len(captures) + len(PAIRS))
            if remaining < 0:
                raise snapshots.Invalid("HTML preview exceeds raw pixel limit")
            previews = images(frame, captures, entry["report"])
            embedded += sum(map(len, previews.values()))
            if embedded > MAX_PAYLOAD:
                raise snapshots.Invalid("HTML preview exceeds embedded data limit")
            frames[frame["id"]] = previews
        rendered.append(dict(entry, metadata=required["frames"], images=frames))
    data = (
        json.dumps(dict(result, groups=rendered), separators=(",", ":")).replace("<", "\\u003c").replace("&", "\\u0026")
    )
    if len(data) > MAX_PAYLOAD:
        raise snapshots.Invalid("HTML preview exceeds embedded data limit")
    template = TEMPLATE.read_text(encoding="utf-8")
    if template.count(PLACEHOLDER) != 1:
        raise snapshots.Invalid("invalid HTML report template")
    snapshots.write_private(output, template.replace(PLACEHOLDER, data).encode())
