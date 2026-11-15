"""Create authored, disposable CSS import cases in a simulator's Documents folder."""

import argparse
import json
from pathlib import Path

SITE = "http://127.0.0.1/*"
SMALL_CSS = "h1 { color: rgb(1, 2, 3) }"
LARGE_CSS = SMALL_CSS + "/*" + "0" * (300 * 1024) + "*/"


def package(
    root: Path, name: str, blocks: list[dict], files: dict[str, str], *, display_name: str | None = None
) -> None:
    folder = root / name
    folder.mkdir(parents=True, exist_ok=True)
    manifest = {
        "manifest_version": 3,
        "name": display_name if display_name is not None else name,
        "version": "1.0",
        "description": "Authored Website Styles validation fixture.",
        "content_scripts": blocks,
    }
    (folder / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    for filename, text in files.items():
        (folder / filename).write_text(text, encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("destination", type=Path)
    root = parser.parse_args().destination

    def block(sites: list[str], sheets: list[str]) -> dict:
        return {"matches": sites, "css": sheets}

    css = {"style.css": SMALL_CSS}
    package(root, "Overlapping Host Marker", [block(["http://*"], list(css))], css)
    package(root, "Multiline Style Name", [block([SITE], list(css))], css, display_name="Styles\nProfile: Studio")
    package(root, "Directional Style Name", [block([SITE], list(css))], css, display_name="Styles \u202eexample.test")
    package(root, "Duplicate Host Marker", [block([SITE, SITE], list(css))], css)
    package(root, "Duplicate Sheet Marker", [block([SITE], ["style.css", "style.css"])], css)
    many = {f"sheet{index}.css": SMALL_CSS for index in range(20)}
    package(root, "Expanded Sheet Count", [block([SITE], list(many))] * 4, many)
    sites = [f"https://site{index}.example.test/*" for index in range(14)]
    package(root, "Expanded Folder Count", [block(sites, list(many))], many)
    large = {"style.css": LARGE_CSS}
    package(root, "Expanded Byte Count", [block([SITE], list(large))] * 2, large)
    package(root, "Large Style One", [block([SITE], list(large))], large)
    package(root, "Large Style Two", [block([SITE], list(large))], large)


if __name__ == "__main__":
    main()
