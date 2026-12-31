"""Compare standalone LayerCheck controls with QUI-585 and QUI-548 evidence. See mac-find-layers.md."""

import argparse
import hashlib
from collections import Counter
from pathlib import Path

from tools import desktop_shadow_diagnostic as shadow
from tools import desktop_snapshots as snapshots

# QUI-585 first-pass manifest hashes in required, main, mounted order.
PINS = {
    "fresh": (
        "8d672d838ec066d28b71fe9a09b3d9339c973a1bb7905f17779a78608223a763",
        "7181f5877a073b16b30c4aba5fa4f68b3d01e734b260bcd390df362e93597fb7",
        "aa7b371f14e5e4c128a94236a9c8e52a55a24e2794e512f888e2467f11ecbe47",
    ),
    "retained": (
        "fdaf1f41ad0a09ea0218edb0421acfa0b0d911301f3e77fb58aed2fe226ab734",
        "3cb14da81db68a2446bcbcdab0971a927597d6a6ae2a2717d0883827ca82712d",
        "5e66d964c26d3bc869f247974ab9eb5b39309c30010cadb027710261da4957cb",
    ),
}
MODES = (
    "swift separate together subclass cell previous next close none text attributed "
    "context fill hosted opaquetext opaquecontext reference combined distinct"
).split()


def controls(path):
    images = {}
    digest = hashlib.sha256()
    for theme in ("light", "dark"):
        for mode in MODES:
            for effect in ("flat", "shadow"):
                name = f"{theme}-{mode}-{effect}.raw"
                first, second = [snapshots.pixels.read_frame(path / run / name, 360 * 40 * 4) for run in ("a", "b")]
                if first != second:
                    raise ValueError(f"unstable control {name}")
                images[theme, mode, effect] = first
                digest.update(first)
    print("repeated control set", len(images), digest.hexdigest())
    return images


def pairs(root):
    for plan, pins in PINS.items():
        folder = root / plan
        required, digest = snapshots.load(folder / "required.json", "required")
        left, a = snapshots.load(folder / "ref1/manifest.json", "baseline", required)
        right, b = snapshots.load(folder / "cand1/manifest.json", "candidate", required)
        if (digest, a, b) != pins:
            raise ValueError(f"unexpected {plan} input")
        for lframe, rframe in zip(left["frames"], right["frames"], strict=True):
            yield lframe, snapshots.read(folder / "ref1", lframe), snapshots.read(folder / "cand1", rframe)


def strip(data, start, end=360):
    """Full-height columns with no pixel translation except right alignment by panel width."""
    stride = len(data) // 40
    return b"".join(data[i - (360 - start) * 4 : i - (360 - end) * 4] for i in range(stride, len(data) + 1, stride))


def changed(a, b):
    if len(a) != len(b):
        raise ValueError("geometry mismatch")
    return sum(a[i : i + 4] != b[i : i + 4] for i in range(0, len(a), 4))


def report(args):
    images = controls(args.controls)
    earlier = {key: {row["id"]: data for row, data in shadow.frames(args.earlier, key)} for key in shadow.PINS}
    for theme in ("light", "dark"):
        for effect in ("flat", "shadow"):

            def diff(a, b, x=0, end=360, theme=theme, effect=effect):
                return changed(strip(images[theme, a, effect], x, end), strip(images[theme, b, effect], x, end))

            print(theme, effect)
            for a, b in [
                ("swift", "separate"),
                ("separate", "together"),
                ("together", "subclass"),
                ("subclass", "cell"),
                ("swift", "cell"),
                ("reference", "combined"),
                ("reference", "distinct"),
            ]:
                print(a, b, "half/actions/gap", diff(a, b, 180), diff(a, b, 252), diff(a, b, 315, 324))
            print("count vs text", {key: diff("text", key) for key in ("attributed", "context", "fill", "hosted")})
            print("context vs fill/attribute", diff("context", "fill"), diff("context", "attributed"))
            print("magnifier", diff("swift", "separate", 12, 28))
            print("opaque", diff("opaquetext", "opaquecontext"))
            print(
                "gap center",
                {
                    key: images[theme, key, effect][(19 * 360 + 319) * 4 : (19 * 360 + 320) * 4].hex()
                    for key in ("none", "previous", "next", "close", "separate", "together", "cell")
                },
            )
        for key, control in [("ref1/without", "text"), ("cand1/without", "context")]:
            print(
                theme,
                key,
                "count",
                changed(
                    strip(earlier[key][f"{theme}-360-matching"], 198, 252),
                    strip(images[theme, control, "flat"], 198, 252),
                ),
            )
        print(
            theme,
            "earlier grouped",
            changed(
                strip(earlier["cand1/original"][f"{theme}-360-empty"], 252),
                strip(images[theme, "together", "shadow"], 252),
            ),
        )
    totals = Counter()
    for frame, left, right in pairs(args.pairs):
        theme, state = frame["theme"], frame["state"]
        totals["all"] += changed(left, right)
        totals["actions"] += changed(strip(left, 252), strip(right, 252))
        if frame["id"] in earlier["ref1/original"]:
            totals["reference drift"] += changed(left, earlier["ref1/original"][frame["id"]])
            previous = earlier["cand1/original"][frame["id"]]
            totals["mounted drift"] += changed(right, previous)
            totals["mounted action drift"] += changed(strip(right, 252), strip(previous, 252))
        if state in ("empty", "initial", "cleared"):
            modes = ("swift", "cell")
        elif state in ("matching", "unfocused", "selected", "short"):
            modes = ("reference", "combined")
        else:
            continue
        controls_pair = [images[theme, mode, "shadow"] for mode in modes]
        for x in (180, 216, 252):
            mismatch = [
                changed(strip(original, x), strip(control, x))
                for original, control in zip((left, right), controls_pair, strict=True)
            ]
            if any(mismatch):
                print(frame["id"], f"trailing {360 - x} drift", mismatch)
            else:
                totals[f"exact trailing {360 - x} pairs"] += 1
                totals[f"reproduced trailing {360 - x} pixels"] += changed(strip(left, x), strip(right, x))
    print(dict(totals))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("controls", "pairs", "earlier"):
        parser.add_argument(name, type=Path)
    report(parser.parse_args())
