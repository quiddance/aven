"""Package four verified WinUI Profiles or icon preset captures for desktop_snapshots.py paired.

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
CURRENT_PRESET_MAIN = "4c7d4e1cc79047bea07133dc43fdff39b64df176"
ROLES = {"ref1": "main", "cand1": "candidate", "ref2": "main", "cand2": "candidate"}
HEIGHT = 216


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


def frame(context, theme, width, index, presets):
    state = ("circle", "person")[index] if presets else ("work", "personal")[index]
    return dict(
        context,
        id=f"{theme}-{width}-{state}",
        journey="icon-presets" if presets else "settings-profiles",
        input=f"mount-{index}",
        state=state,
        theme=theme,
        width=width,
        height=HEIGHT,
        format="bgra",
        renderer="winui",
        capture_api="RenderTargetBitmap",
        color_space="srgb",
        alpha="premultiplied",
        focus="none",
        selection=("preset-0", "preset-32")[index] if presets else f"profile-{index}",
        clock="layout-2x-commit-100ms",
    )


def read_capture(path, expected, role, context, cases):
    if path.is_symlink() or not path.is_file() or path.stat().st_nlink != 1:
        raise ValueError("expected independent capture files")
    digest = hashlib.sha256()
    frames = []
    with path.open("rb") as stream:
        for theme, width, index in cases:
            header = stream.readline(256)
            fields = header.decode("ascii").split(" ")
            if fields[5:] != [role, theme, str(index), str(width), f"{HEIGHT}\n"]:
                raise ValueError("unexpected frame header or order")
            current = environment(fields[:5])
            if context is not None and context != current:
                raise ValueError("capture environment changed")
            context = current
            size = width * HEIGHT * 4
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
    widths = (462, 410) if args.presets else (610, 510)
    cases = [(theme, width, index) for theme in ("light", "dark") for width in widths for index in (0, 1)]
    if args.preset_reference and not args.presets:
        raise ValueError("--preset-reference requires --presets")
    reference = (args.preset_reference or PRESET_MAIN) if args.presets else MAIN
    if args.presets and args.candidate_revision == reference:
        raise ValueError("expected a distinct preset candidate")
    for name, role in ROLES.items():
        source, digest = getattr(args, name)
        path = Path(source)
        run = path.name
        if not re.fullmatch("[A-Za-z0-9][A-Za-z0-9._+-]*", run) or run.lower() in runs | {"unknown"}:
            raise ValueError("invalid or reused run identifier")
        runs.add(run.lower())
        context, images = read_capture(path, digest, role, context, cases)
        captures[name] = (run, images)

    required = [frame(context, *case, args.presets) for case in cases]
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
    parser.add_argument("--presets", action="store_true", help="require the AVEN_PRESET_CAPTURE raster set")
    parser.add_argument(
        "--preset-reference",
        choices=(PRESET_MAIN, CURRENT_PRESET_MAIN),
        help="preset source verified at build time (default: historical 1e654a7d)",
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
