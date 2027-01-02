"""Package the binary stream from Capture.cpp without changing pixels."""

import argparse
import hashlib
import json
import re
from pathlib import Path


def check(condition, message):
    if not condition:
        raise ValueError(message)


def environment(fields):
    version, language, contrast, motion, scale = fields
    check(version.isascii() and version.isdecimal() and 0 < int(version) < 2**64, "invalid Windows version")
    check(re.fullmatch(r"[a-zA-Z0-9-]+", language) and language.lower() != "unknown", "invalid language")
    check(contrast == "normal" and motion in {"normal", "reduced"} and scale == "100", "unsupported environment")
    os_version = ".".join(str(int(version) >> offset & 65535) for offset in (48, 32, 16, 0))
    return dict(os=os_version, locale=language, contrast=contrast, motion=motion, scale_percent=int(scale))


def cases(setup):
    if setup == "popup":
        yield "light", "seed", 360
        yield "dark", "retain", 360
        yield "light", "retain", 360
        return
    if setup == "popup-query":
        yield "light", "empty", 360
        yield "dark", "seed", 360
        return
    if setup == "retained":
        yield "light", "seed", 360
        for theme in ("dark", "light"):
            yield theme, "retain", 360
            yield theme, "wait", 360
        yield "light", "clear", 360
        yield "light", "restore", 360
        return
    if setup in ("initial", "absent"):
        states = ("empty",) if setup == "initial" else ("no-match",)
        widths = (250, 249, 240, 360)
    else:
        states = ("short", "long", "empty")
        widths = (360, 240, 249, 250)
    themes = ("light", "dark")
    if setup == "private":
        themes = ("dark",)
        states = ("empty", "short", "long", "no-match")
    for theme in themes:
        for state in states:
            for width in widths:
                yield theme, state, width


def frame(context, theme, state, width, setup):
    metadata = dict(
        context,
        id=f"{setup}-{theme}-{state}-{width}",
        journey="find",
        input="snapshot",
        state=state,
        theme=theme,
        width=width,
        height=48,
        format="bgra",
        renderer="winui",
        capture_api="RenderTargetBitmap",
        color_space="srgb",
        alpha="premultiplied",
        focus="none",
        selection="none",
        clock="layout-2x-commit-100ms",
    )
    if setup in ("retained", "popup", "popup-query"):
        metadata["input"] = {"retain": "change-theme", "wait": "none"}.get(state, "snapshot")
        metadata["clock"] = "dispatch-10ms-layout-2x-commit-100ms"
    return metadata


def save(path, data):
    with path.open("xb") as out:
        out.write(data)
    print(path.name, hashlib.sha256(data).hexdigest())


def collect(args):
    result = {"platform": "windows", "frames": []}
    with args.stream.open("rb") as stream:
        if args.command == "plan":
            context = environment(stream.readline(256).decode("ascii").split())
            result["frames"] = [frame(context, *case, args.setup) for case in cases(args.setup)]
            path = args.output
        else:
            check(re.fullmatch("[a-f0-9]{40}", args.revision), "invalid source revision")
            check(re.fullmatch("[a-f0-9]{64}", args.build), "invalid executable hash")
            check(
                re.fullmatch("[a-zA-Z0-9][a-zA-Z0-9._+-]*", args.run) and args.run.lower() != "unknown", "invalid run"
            )
            result.update(run=args.run, build=args.build, revision=args.revision)
            args.output.mkdir(mode=0o700)
            path = args.output / "manifest.json"
            for theme, state, width in cases(args.setup):
                header = stream.readline(256).decode("ascii").split()
                role = ("" if args.setup == "mounted" else args.setup + "-") + args.command
                check(header[5:] == [role, theme, state, str(width), "48"], "unexpected frame header")
                metadata = frame(environment(header[:5]), theme, state, width, args.setup)
                size = width * 48 * 4
                pixels = stream.read(size)
                check(len(pixels) == size, "truncated pixels")
                metadata["sha256"] = hashlib.sha256(pixels).hexdigest()
                result["frames"].append(metadata)
                save(args.output / (metadata["id"] + ".raw"), pixels)
        check(not stream.read(1), "trailing data")
    save(path, (json.dumps(result, indent=2) + "\n").encode())


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest="command", required=True)
    for role in ("plan", "main", "candidate"):
        parser = commands.add_parser(role)
        parser.add_argument("stream", type=Path)
        parser.add_argument("output", type=Path)
        parser.add_argument(
            "--setup",
            choices=["fresh", "mounted", "initial", "retained", "absent", "private", "popup", "popup-query"],
            required=True,
        )
        if role != "plan":
            for key in ("revision", "build", "run"):
                parser.add_argument("--" + key, required=True)
    collect(cli.parse_args())
