import importlib.util
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("build_icons", ROOT / "tools/build_icons.py")
icons = importlib.util.module_from_spec(spec)
spec.loader.exec_module(icons)


class SharedIconTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("clang++"), "clang++ is unavailable")
    def test_expanded_space_presets_are_shared_and_resolve_in_linux_and_windows(self):
        source = f'''
        #include "{ROOT / "platforms/linux/space_icon_paths.h"}"
        static_assert(aven::icons::kSpaceIcons.size() == 84);
        static_assert(aven::icons::kWideSpaceIcons.size() == aven::icons::kSpaceIcons.size());
        int main() {{
          for (const auto& icon : aven::icons::kSpaceIcons)
            if (!aven::linux_ui::FindSpaceIcon(icon.symbol)) return 1;
          return aven::linux_ui::FindSpaceIcon("github") &&
                 aven::linux_ui::FindSpaceIcon("rocket.fill") ? 0 : 2;
        }}
        '''
        with tempfile.TemporaryDirectory() as temporary:
            binary = Path(temporary) / "space-icons-test"
            subprocess.run(
                [
                    "clang++",
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-I",
                    str(ROOT),
                    "-x",
                    "c++",
                    "-",
                    "-o",
                    str(binary),
                ],
                input=source,
                text=True,
                check=True,
            )
            subprocess.run([str(binary)], check=True)

    @unittest.skipUnless(importlib.util.find_spec("fontTools"), "Install the documented icon development tools")
    def test_outputs_are_current_and_windows_codes_exist(self):
        from io import BytesIO

        from fontTools.ttLib import TTFont

        outputs = icons.build()
        for path, data in outputs.items():
            self.assertEqual(path.read_bytes(), data, str(path.relative_to(ROOT)))
        catalog = json.loads((icons.ASSETS / "catalog.json").read_text())
        font = TTFont(BytesIO(outputs[icons.ASSETS / "AvenIcons.ttf"]))
        cmap = font.getBestCmap()
        for code in catalog["windows"]:
            glyph = font["glyf"][cmap[int(code, 16)]]
            self.assertGreater(glyph.numberOfContours, 0, code)
        paths = json.loads(outputs[ROOT / "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json"])["paths"]
        for weight in ("regular", "bold", "fill"):
            left, right = paths[f"SidebarSimple/{weight}"], paths[f"SidebarSimpleMirrored/{weight}"]
            self.assertNotEqual(left, right)
            self.assertEqual(len(left), len(right))
            for a, b in zip(left, right):  # noqa: B905 -- fontTools also supports the Apple Python 3.9 toolchain.
                self.assertEqual(a[0], b[0])
                for index in range(1, len(a), 2):
                    self.assertAlmostEqual(a[index] + b[index], 256)
                    self.assertEqual(a[index + 1], b[index + 1])

    @unittest.skipUnless(
        importlib.util.find_spec("fontTools") and shutil.which("clang++"), "Icon tools and clang++ are unavailable"
    )
    def test_font_lookup_matches_catalog_weights_and_font_cmap(self):
        from fontTools.ttLib import TTFont

        catalog = json.loads((icons.ASSETS / "catalog.json").read_text())
        with TTFont(icons.ASSETS / "AvenIcons.ttf") as font:
            codepoints = {glyph: code for code, glyph in font.getBestCmap().items() if code >= 0xF000}
        source = [
            f'#include "{ROOT / "platforms/desktop/icons/aven_font_icons.h"}"',
            "using aven::icons::FontGlyph;",
            'static_assert(FontGlyph(L"unknown-icon") == nullptr);',
            'static_assert(FontGlyph(L"unknown-icon", true) == nullptr);',
            'static_assert(FontGlyph(L"") == nullptr);',
        ]
        for alias, entry in catalog["icons"].items():
            family = entry["source"] + ("Mirrored" if entry.get("mirror") else "")
            for bold in (False, True):
                weight = "bold" if bold and entry["weight"] != "fill" else entry["weight"]
                code = codepoints[f"{family}/{weight}"]
                source.append(
                    f'static_assert(std::wstring_view(FontGlyph(L"{alias}", {str(bold).lower()})) == L"\\u{code:04X}");'
                )
        source.append("int main() {}")
        with tempfile.TemporaryDirectory() as temporary:
            binary = Path(temporary) / "font-icons-test"
            subprocess.run(
                ["clang++", "-std=c++17", "-Wall", "-Wextra", "-Werror", "-x", "c++", "-", "-o", str(binary)],
                input="\n".join(source),
                text=True,
                check=True,
            )
            subprocess.run([str(binary)], check=True)

    @unittest.skipUnless(shutil.which("clang++"), "clang++ is unavailable")
    def test_portable_rasterizer_preserves_holes_and_control_names(self):
        with tempfile.TemporaryDirectory() as temporary:
            binary = Path(temporary) / "icons-test"
            subprocess.run(
                [
                    "clang++",
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    str(ROOT / "platforms/desktop/icons/Tests/icon_test.cc"),
                    "-o",
                    str(binary),
                ],
                check=True,
            )
            subprocess.run([str(binary)], check=True)

    @unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "macOS Swift is unavailable")
    def test_packaged_mac_catalog_does_not_use_development_fallback(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / "Probe.app/Contents"
            binary = app / "MacOS/Probe"
            resources = app / "Resources/Aven_AvenKit.bundle/Resources"
            binary.parent.mkdir(parents=True)
            resources.mkdir(parents=True)
            (app / "Info.plist").write_text(
                '<?xml version="1.0"?><plist version="1.0"><dict>'
                "<key>CFBundleExecutable</key><string>Probe</string>"
                "<key>CFBundleIdentifier</key><string>dev.aven.icon-probe</string>"
                "<key>CFBundlePackageType</key><string>APPL</string></dict></plist>"
            )
            shutil.copyfile(
                ROOT / "platforms/macos/Sources/AvenKit/Resources/AvenIcons.json", resources / "AvenIcons.json"
            )
            main = Path(temporary) / "main.swift"
            main.write_text(
                'import Foundation\nextension Bundle { static var module: Bundle { fatalError("Development fallback") } }\n'
                "precondition(AvenIconCatalog.names.count >= 140)\n"
                'precondition(AvenIconCatalog.commands(for: "globe")?.isEmpty == false)\n'
            )
            subprocess.run(
                [
                    "swiftc",
                    str(ROOT / "platforms/macos/Sources/AvenKit/AvenIconCatalog.swift"),
                    str(main),
                    "-o",
                    str(binary),
                ],
                check=True,
            )
            subprocess.run([str(binary)], check=True)
