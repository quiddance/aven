"""Package four verified WinUI Profiles, icon preset, Downloads or sidebar row captures for desktop_snapshots.py paired.

Supply each binary stream and its recorded SHA-256 only after checking the
collector's exit status and stderr PASS marker. Basenames identify individual runs.
"""

import argparse
import hashlib
import json
import re
from pathlib import Path

MAIN = "430a586276f1b90307ed8b6689ffbeac2e9a637b"
PRESET_MAIN = "1e654a7df75cfda617b6b91ee2bd684488b9af43"
PRE_ARMOUR_PRESET_MAIN = "4c7d4e1cc79047bea07133dc43fdff39b64df176"
SIDEBAR_MAIN = "271a93bcce72dc4c88e16e425e9b67bd0f35a495"
ARMOUR_MAIN = "48abdcf50f0ff49f33fb8b2fcd38b3270ad49a22"
ROLES = {"ref1": "main", "cand1": "candidate", "ref2": "main", "cand2": "candidate"}


def environment(fields):
    version, language, contrast, motion, scale = fields
    if not re.fullmatch("[1-9][0-9]{0,19}", version) or int(version) >= 2**64:
        raise ValueError("invalid Windows version")
    if not re.fullmatch("[A-Za-z]+(?:-[A-Za-z0-9]+)*", language) or language.lower() == "unknown":
        raise ValueError("invalid language")
    if contrast != "normal" or motion not in ("normal", "reduced") or scale != "100":
        raise ValueError("unsupported display environment")
    os_version = ".".join(str(int(version) >> shift & 65535) for shift in (48, 32, 16, 0))
    return dict(os=os_version, locale=language, contrast=contrast, motion=motion, scale_percent=100)


def frame(context, theme, width, index, *, height, journey, states):
    state, selection = states[index]
    return dict(
        context,
        id=f"{theme}-{width}-{state}",
        journey=journey,
        input=f"mount-{index}",
        state=state,
        theme=theme,
        width=width,
        height=height,
        format="bgra",
        renderer="winui",
        capture_api="RenderTargetBitmap",
        color_space="srgb",
        alpha="premultiplied",
        focus="none",
        selection=selection,
        clock="layout-2x-commit-100ms",
    )


def read_capture(path, expected, role, context, cases, height):
    if path.is_symlink() or not path.is_file() or path.stat().st_nlink != 1:
        raise ValueError("expected independent capture files")
    digest = hashlib.sha256()
    frames = []
    with path.open("rb") as stream:
        for theme, width, index in cases:
            header = stream.readline(256)
            fields = header.decode("ascii").split(" ")
            if fields[5:] != [role, theme, str(index), str(width), f"{height}\n"]:
                raise ValueError("unexpected frame header or order")
            current = environment(fields[:5])
            if context is not None and context != current:
                raise ValueError("capture environment changed")
            context = current
            size = width * height * 4
            pixels = stream.read(size)
            if len(pixels) != size or pixels.count(pixels[:4]) == size // 4 or not any(pixels[3::4]):
                raise ValueError("truncated or blank frame")
            frames.append(pixels)
            digest.update(header)
            digest.update(pixels)
        if stream.read(1) or digest.hexdigest() != expected:
            raise ValueError("trailing bytes or capture digest mismatch")
    return context, frames


def save(path, data):
    with path.open("xb") as stream:
        stream.write(data)


def manifest(path, data):
    raw = (json.dumps(data, indent=2) + "\n").encode()
    save(path, raw)
    print(path.parent.name if path.name == "manifest.json" else path.name, hashlib.sha256(raw).hexdigest())


def package(args):
    if not re.fullmatch("[a-f0-9]{64}", args.build) or not re.fullmatch("[a-f0-9]{40}", args.candidate_revision):
        raise ValueError("invalid build digest or revision")
    captures = {}
    runs = set()
    context = None
    if args.preset_reference and not args.presets:
        raise ValueError("--preset-reference requires --presets")
    if args.sidebar_reference and not (args.footer or args.empty_downloads or args.regular_tab or args.new_tab):
        raise ValueError("--sidebar-reference requires a sidebar or Downloads mode")
    reference = args.sidebar_reference or SIDEBAR_MAIN
    if args.footer:
        widths, height = (320,), 52
        journey = "sidebar-footer"
        states = (("left-work", "work"), ("left-home", "home"), ("right-work", "work"), ("right-home", "home"))
    elif args.empty_downloads:
        widths, height = (420,), 400
        journey, states = "library-downloads", (("empty", "none"),)
    elif args.regular_tab:
        widths, height = (300, 244), 37
        journey = "sidebar-regular-tab"
        states = (("inactive", "none"), ("active", "none"), ("selected", "selected"))
    elif args.new_tab:
        widths, height = (300, 244), 36
        journey, states = "sidebar-new-tab", (("resting", "none"),)
    elif args.presets:
        reference = args.preset_reference or PRESET_MAIN
        widths, height = (462, 410), 216
        journey, states = "icon-presets", (("circle", "preset-0"), ("person", "preset-32"))
    else:
        reference = MAIN
        widths, height = (610, 510), 216
        journey, states = "settings-profiles", (("work", "profile-0"), ("personal", "profile-1"))
    if (
        args.presets or args.new_tab or args.regular_tab or args.empty_downloads or args.footer
    ) and args.candidate_revision == reference:
        raise ValueError("expected a distinct candidate")
    cases = [(theme, width, index) for theme in ("light", "dark") for width in widths for index in range(len(states))]
    for name, role in ROLES.items():
        source, digest = getattr(args, name)
        path = Path(source)
        run = path.name
        if not re.fullmatch("[A-Za-z0-9][A-Za-z0-9._+-]*", run) or run.lower() in runs | {"unknown"}:
            raise ValueError("invalid or reused run identifier")
        runs.add(run.lower())
        context, images = read_capture(path, digest, role, context, cases, height)
        captures[name] = (run, images)

    required = [frame(context, *case, height=height, journey=journey, states=states) for case in cases]
    args.output.mkdir(mode=0o700)
    for name, (run, images) in captures.items():
        directory = args.output / name
        directory.mkdir(mode=0o700)
        frames = []
        for metadata, pixels in zip(required, images, strict=True):
            save(directory / (metadata["id"] + ".raw"), pixels)
            frames.append(dict(metadata, sha256=hashlib.sha256(pixels).hexdigest()))
        revision = reference if ROLES[name] == "main" else args.candidate_revision
        manifest(
            directory / "manifest.json",
            dict(platform="windows", frames=frames, run=run, build=args.build, revision=revision),
        )
    manifest(args.output / "required.json", dict(platform="windows", frames=required))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("output", type=Path, metavar="NEW_DIR")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--empty-downloads", action="store_true", help="require the AVEN_EMPTY_DOWNLOADS_CAPTURE raster set"
    )
    mode.add_argument("--footer", action="store_true", help="require the AVEN_FOOTER_CAPTURE raster set")
    mode.add_argument("--regular-tab", action="store_true", help="require the AVEN_REGULAR_TAB_CAPTURE raster set")
    mode.add_argument("--new-tab", action="store_true", help="require the AVEN_NEW_TAB_CAPTURE raster set")
    mode.add_argument("--presets", action="store_true", help="require the AVEN_PRESET_CAPTURE raster set")
    parser.add_argument(
        "--preset-reference",
        choices=(PRESET_MAIN, PRE_ARMOUR_PRESET_MAIN, ARMOUR_MAIN),
        help="preset source verified at build time (default: historical 1e654a7d)",
    )
    parser.add_argument(
        "--sidebar-reference",
        choices=(SIDEBAR_MAIN, ARMOUR_MAIN),
        help="sidebar or Downloads source verified at build time (default: historical 271a93bc)",
    )
    parser.add_argument("--build", required=True, metavar="EXE_SHA256")
    parser.add_argument("--candidate-revision", required=True)
    for name in ROLES:
        parser.add_argument("--" + name, nargs=2, required=True, metavar=("STREAM", "SHA256"))
    try:
        package(parser.parse_args(argv))
    except (ValueError, OSError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
