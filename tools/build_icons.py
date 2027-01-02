#!/usr/bin/env python3
"""Regenerate Aven's shared icon paths and Windows font from shared SVGs.

Development-only dependency: fonttools==4.60.1. Normal app builds use the
checked-in outputs and do not require Python packages or network access.
"""

import argparse
import hashlib
import json
import math
import re
import xml.etree.ElementTree as ET
from io import BytesIO
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets/icons"


def build() -> dict[Path, bytes]:
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.cu2quPen import Cu2QuPen
    from fontTools.pens.recordingPen import RecordingPen
    from fontTools.pens.transformPen import TransformPen
    from fontTools.pens.ttGlyphPen import TTGlyphPen
    from fontTools.svgLib.path import parse_path

    catalog = json.loads((ASSETS / "catalog.json").read_text())
    assert catalog["schema"] == 1
    assert "questionmark" in catalog["icons"]
    for name, entry in catalog["icons"].items():
        assert re.fullmatch(r"[a-zA-Z0-9.]+", name), name
        assert re.fullmatch(r"[A-Za-z0-9]+", entry["source"]), name
        assert entry["weight"] in ("regular", "bold", "fill"), name
        assert isinstance(entry.get("mirror", False), bool), name
    entries = {
        name: {"source": entry["source"] + ("Mirrored" if entry.get("mirror") else ""), "weight": entry["weight"]}
        for name, entry in catalog["icons"].items()
    }
    paths, glyphs, cmap = {}, {}, {}
    # Append Aven artwork after the upstream families to preserve existing font codepoints.
    originals = catalog["originals"]
    sources = sorted(
        {(entry["source"], entry.get("mirror", False)) for entry in catalog["icons"].values()},
        key=lambda pair: (pair[0] in originals, pair),
    )
    hashes = {}
    pen = TTGlyphPen(None)
    glyphs[".notdef"] = pen.glyph()
    for source, mirror in sources:
        for weight in originals.get(source, ("regular", "bold", "fill")):
            assert weight in ("regular", "bold", "fill")
            key = f"{source}{'Mirrored' if mirror else ''}/{weight}"
            file = ASSETS / "svg" / f"{source}-{weight}.svg"
            raw = file.read_bytes()
            hashes[str(file.relative_to(ASSETS))] = hashlib.sha256(raw).hexdigest()
            root = ET.fromstring(raw)
            assert root.attrib["viewBox"] == "0 0 256 256"
            recorder, pen = RecordingPen(), TTGlyphPen(None)
            quadratic = Cu2QuPen(pen, max_err=0.5)
            transformed = TransformPen(quadratic, (4, 0, 0, -4, 0, 1024))
            source_pen = TransformPen(recorder, (-1, 0, 0, 1, 256, 0)) if mirror else recorder
            for element in root:
                assert element.tag.rsplit("}", 1)[-1] == "path", file
                assert set(element.attrib) <= {"d", "fill-rule"}, file
                assert element.attrib.get("fill-rule", "nonzero") == "nonzero", file
                parse_path(element.attrib["d"], source_pen)
            recorder.replay(transformed)
            commands = []
            verbs = {"moveTo": 0, "lineTo": 1, "curveTo": 2, "qCurveTo": 3, "closePath": 4, "endPath": 4}
            for verb, points in recorder.value:
                assert verb in verbs, (key, verb)
                assert (
                    len(points)
                    == {"moveTo": 1, "lineTo": 1, "curveTo": 3, "qCurveTo": 2, "closePath": 0, "endPath": 0}[verb]
                )
                commands.append([verbs[verb], *[value for point in points for value in point]])
                assert all(math.isfinite(value) for value in commands[-1]), key
            assert commands, key
            paths[key] = commands
            glyphs[key] = pen.glyph()
            cmap[0xF000 + len(paths) - 1] = key
    for code, name in catalog["windows"].items():
        assert re.fullmatch(r"E[0-9A-F]{3}", code), code
        entry = entries[name]
        cmap[int(code, 16)] = f"{entry['source']}/{entry['weight']}"
    builder = FontBuilder(1024, isTTF=True)
    builder.setupGlyphOrder(list(glyphs))
    builder.setupCharacterMap(cmap)
    builder.setupGlyf(glyphs)
    builder.setupHorizontalMetrics(
        {name: (1024, glyph.xMin if glyph.numberOfContours else 0) for name, glyph in glyphs.items()}
    )
    builder.setupHorizontalHeader(ascent=1024, descent=0)
    builder.setupNameTable(
        {
            "familyName": catalog["family"],
            "styleName": "Regular",
            "uniqueFontIdentifier": "AvenInterfaceIcons-1.1",
            "fullName": catalog["family"],
            "psName": "AvenInterfaceIcons",
            "version": "Version 1.1",
            "licenseDescription": "Phosphor Icons (MIT) and Aven artwork. See assets/icons/README.md.",
            "copyright": "Copyright (c) Phosphor Icons. Includes original Aven connection icons.",
        }
    )
    builder.setupOS2(sTypoAscender=1024, sTypoDescender=0, usWinAscent=1024, usWinDescent=0)
    builder.setupPost()
    builder.setupMaxp()
    builder.font["head"].created = builder.font["head"].modified = 3_878_323_200
    builder.font.recalcTimestamp = False
    font = BytesIO()
    builder.save(font)
    data = {"icons": entries, "paths": paths}
    presets = catalog["spaces"]
    assert len({entry["symbol"] for entry in presets}) == len(presets)
    aliases = {}
    swift_presets = [
        "// Generated by tools/build_icons.py. Source and artwork: assets/icons/catalog.json.",
        "import Foundation",
        "",
        "extension SpaceSymbols {",
        "    public static let presets: [Preset] = [",
    ]
    space_header = [
        "// Generated by tools/build_icons.py. Source: assets/icons/catalog.json.",
        "#ifndef AVEN_SHARED_SPACE_ICONS_H_",
        "#define AVEN_SHARED_SPACE_ICONS_H_",
        "#include <array>",
        "#include <string_view>",
        "namespace aven::icons {",
        "struct SpaceIcon { std::string_view symbol; std::string_view name; };",
        "struct WideSpaceIcon { const wchar_t* symbol; const wchar_t* name; };",
        "inline constexpr std::array kSpaceIcons{",
    ]
    for entry in presets:
        symbol, name = entry["symbol"], entry["name"]
        assert symbol in entries and re.fullmatch(r"[A-Za-z ]+", name)
        swift_presets.append(f'        Preset(symbol: "{symbol}", name: "{name}"),')
        space_header.append(f'    SpaceIcon{{"{symbol}", "{name}"}},')
        for alias in [symbol, *entry["aliases"]]:
            assert re.fullmatch(r"[a-z0-9.-]+", alias)
            assert alias not in aliases or aliases[alias] == symbol, alias
            aliases[alias] = symbol
    swift_presets += ["    ]", "", "    static let importedAliases: [String: String] = ["]
    for alias, symbol in sorted(aliases.items()):
        swift_presets.append(f'        "{alias}": "{symbol}",')
    swift_presets += ["    ]", "}", ""]
    space_header += ["};", "inline constexpr std::array kWideSpaceIcons{"]
    for entry in presets:
        space_header.append(f'    WideSpaceIcon{{L"{entry["symbol"]}", L"{entry["name"]}"}},')
    space_header += ["};", "}  // namespace aven::icons", "#endif", ""]
    json_bytes = (json.dumps(data, separators=(",", ":")) + "\n").encode()
    header = [
        "// Generated by tools/build_icons.py from Phosphor and Aven SVGs.",
        "// Do not edit. Source, license and provenance: assets/icons/README.md.",
        "#ifndef AVEN_SHARED_ICON_PATHS_H_",
        "#define AVEN_SHARED_ICON_PATHS_H_",
        "#include <array>",
        "#include <span>",
        "#include <string_view>",
        "namespace aven::icons {",
        "enum class Verb { kMove, kLine, kCubic, kQuad, kClose };",
        "struct Command { Verb verb; std::array<float, 6> p; };",
        "struct Path { std::span<const Command> commands; };",
        "struct Entry { std::string_view name; const Path* normal; const Path* bold; };",
        "",
    ]
    names = {}
    for index, (key, commands) in enumerate(paths.items()):
        name = f"kPath{index}"
        names[key] = name
        header.append(f"inline constexpr Command {name}Commands[] = {{")
        for command in commands:
            verb = ["kMove", "kLine", "kCubic", "kQuad", "kClose"][command[0]]
            values = ", ".join(f"{float(v):.6f}f" for v in command[1:])
            header.append(f"  {{Verb::{verb}, {{{values}}}}},")
        header += ["};", f"inline constexpr Path {name}{{{name}Commands}};"]
    header.append("inline constexpr Entry kIcons[] = {")
    for alias, entry in sorted(entries.items()):
        normal = names[f"{entry['source']}/{entry['weight']}"]
        bold = names[f"{entry['source']}/{'fill' if entry['weight'] == 'fill' else 'bold'}"]
        header.append(f'  {{"{alias}", &{normal}, &{bold}}},')
    header += [
        "};",
        "inline const Path* Find(std::string_view name, bool bold = false) {",
        "  for (const auto& icon : kIcons)",
        "    if (icon.name == name) return bold ? icon.bold : icon.normal;",
        "  return nullptr;",
        "}",
        "}  // namespace aven::icons",
        "#endif",
        "",
    ]
    vector_header = [
        "// Generated from Phosphor and Aven SVGs by tools/build_icons.py.",
        "#ifndef AVEN_SHARED_VECTOR_ICONS_H_",
        "#define AVEN_SHARED_VECTOR_ICONS_H_",
        '#include "ui/gfx/vector_icon_types.h"',
        "#include <string_view>",
        "namespace aven::icons {",
    ]
    for index, (key, commands) in enumerate(paths.items()):
        vector_header.append(f"inline constexpr gfx::PathElement kVectorData{index}[] = {{")
        vector_header.append("  gfx::CANVAS_DIMENSIONS, 256.0f, gfx::FILL_RULE_NONZERO,")
        for command in commands:
            verb = ["MOVE_TO", "LINE_TO", "CUBIC_TO", "QUADRATIC_TO", "CLOSE"][command[0]]
            values = ", ".join(f"{float(value):.6f}f" for value in command[1:])
            vector_header.append(f"  gfx::{verb}," + (f" {values}," if values else ""))
        vector_header += [
            "};",
            f"inline constexpr gfx::VectorIconRep kVectorRep{index}[] = {{{{kVectorData{index}}}}};",
            f'inline constexpr gfx::VectorIcon kVector{index}(kVectorRep{index}, 1, "aven-{key}");',
        ]
    vector_header.append("inline const gfx::VectorIcon& Vector(std::string_view name, bool bold = false) {")
    indices = {key: index for index, key in enumerate(paths)}
    font_header = [
        "// Generated from Phosphor and Aven SVGs by tools/build_icons.py.",
        "#ifndef AVEN_SHARED_FONT_ICONS_H_",
        "#define AVEN_SHARED_FONT_ICONS_H_",
        "#include <string_view>",
        "namespace aven::icons {",
        "struct FontEntry { std::wstring_view name; const wchar_t* normal; const wchar_t* bold; };",
        "inline constexpr FontEntry kFontIcons[] = {",
    ]
    regular_glyphs = {}
    for alias, entry in sorted(entries.items()):
        normal = indices[f"{entry['source']}/{entry['weight']}"]
        regular_glyphs[alias] = 0xF000 + normal
        bold = indices[f"{entry['source']}/{'fill' if entry['weight'] == 'fill' else 'bold'}"]
        vector_header.append(f'  if (name == "{alias}") return bold ? kVector{bold} : kVector{normal};')
        font_header.append(f'  {{L"{alias}", L"\\u{regular_glyphs[alias]:04X}", L"\\u{0xF000 + bold:04X}"}},')
    font_header += [
        "};",
        "inline constexpr const wchar_t* FontGlyph(std::wstring_view name, bool bold = false) {",
        "  for (const auto& icon : kFontIcons)",
        "    if (icon.name == name) return bold ? icon.bold : icon.normal;",
        "  return nullptr;",
        "}",
        "}  // namespace aven::icons",
        "#endif",
        "",
    ]
    vector_header += [
        '  return Vector("questionmark");',
        "}",
        "}  // namespace aven::icons",
        "#endif",
        "",
    ]
    rust_presets = [
        "// Generated by tools/build_icons.py. Source and artwork: assets/icons/catalog.json.",
        "pub(crate) const PRESETS: &[(&str, &str, char)] = &[",
    ]
    for entry in presets:
        symbol, name = entry["symbol"], entry["name"]
        glyph = regular_glyphs[symbol]
        rust_presets.append(f'    ("{symbol}", "{name}", \'\\u{{{glyph:X}}}\'),')
    rust_presets += ["];", ""]
    return {
        ROOT / "platforms/desktop/settings-view/src/space_presets.rs": "\n".join(rust_presets).encode(),
        ROOT / "core/Sources/AvenCore/SpaceIconPresets.swift": "\n".join(swift_presets).encode(),
        ROOT / "platforms/desktop/icons/space_icons.h": "\n".join(space_header).encode(),
        ASSETS / "AvenIcons.ttf": font.getvalue(),
        ROOT / "platforms/desktop/icons/aven_vector_icons.h": "\n".join(vector_header).encode(),
        ASSETS / "sources.json": (json.dumps(hashes, indent=2, sort_keys=True) + "\n").encode(),
        ROOT / "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json": json_bytes,
        ROOT / "platforms/macos/Sources/AvenKit/Resources/AvenIcons-LICENSE.txt": (ASSETS / "LICENSE").read_bytes(),
        ROOT / "platforms/desktop/icons/aven_icons.h": "\n".join(header).encode(),
        ROOT / "platforms/desktop/icons/aven_font_icons.h": "\n".join(font_header).encode(),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the checked-in outputs without changing them")
    args = parser.parse_args()
    for path, data in build().items():
        if args.check:
            if not path.exists() or path.read_bytes() != data:
                raise SystemExit(f"Icon output is stale: {path.relative_to(ROOT)}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    print("Shared icon outputs verified." if args.check else "Shared icon outputs generated.")


if __name__ == "__main__":
    main()
