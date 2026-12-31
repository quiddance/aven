"""Read the four pinned QUI-548 populated shadow captures. See plans/eidos/shadow-diagnostic.md."""

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path

if __package__:
    from .desktop_snapshots import read
else:
    from desktop_snapshots import read


PINS = {
    "ref1/original": "b7aa4cfee71482b95b794fed6920ec7232df66c082e4d36b3370f2b77f1a227b",
    "cand1/original": "4e0f278f6576731dd73158f6c0fcb303182c4f06cbd0ce0c1f45c7fe0ac3e407",
    "ref1/without": "2c32a1dd64f158ce91c4a013f3bde8933fae23e4d527bb66237b2dbcd57d9b2d",
    "cand1/without": "199dc3a8faa2082fd2b0c196627c2e47a3f3f5efca2868e2b4ede99dcb8106a9",
}


def frames(root, name):
    directory = root / name
    path = directory / "manifest.json"
    if any(p.is_symlink() for p in (directory.parent, directory, path)) or not path.is_file():
        raise ValueError("invalid capture path")
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != PINS[name]:
        raise ValueError("unexpected shadow manifest")
    for frame in json.loads(raw)["frames"]:
        data = read(directory, frame)
        yield {k: v for k, v in frame.items() if k not in ("journey", "sha256")}, data


def region(x, y, width):
    if 12 <= x < 28 and 12 <= y < 28:
        return "magnifier"
    if 33 <= x < 113 and 10 <= y < 30:
        return "query"
    if width - 162 <= x < width - 108 and 6 <= y < 34:
        return "count"
    return "outside"


def delta(left, right):
    if left[3] != right[3]:
        raise ValueError("alpha mismatch")
    change = left[0] - right[0]
    if left[1] - right[1] != change or left[2] - right[2] != change:
        raise ValueError("unequal signed channel differences")
    return change


def analyze(root):
    totals = Counter()
    transitions = Counter()
    gaps = Counter()
    captures = [list(frames(root, name)) for name in PINS]
    if any(len(rows) != 20 for rows in captures):
        raise ValueError("incomplete captures")
    for index in range(20):
        group = [rows[index] for rows in captures]
        meta = group[0][0]
        if any(other != meta for other, _ in group):
            raise ValueError("frame context or geometry mismatch")
        totals["quartets"] += 1
        width = meta["width"]
        for i in range(0, len(group[0][1]), 4):
            a, b, c, d = (data[i : i + 4] for _, data in group)
            before, after = delta(a, b), delta(c, d)
            if not (before or after):
                continue
            y, x = divmod(i // 4, width)
            totals["original"] += bool(before)
            totals["without"] += bool(after)
            totals["disappeared"] += not after
            totals["introduced"] += not before
            totals["maximum"] = max(totals["maximum"], abs(before), abs(after))
            if width - 45 <= x < width - 36:
                gaps[" ".join(color.hex() for color in (a, b, c, d))] += 1
            if abs(before) == 2:
                transitions[f"{region(x, y, width)} {before:+} to {after:+}"] += 1
                totals["original_twos"] += 1
                totals["same_signed_two"] += before == after
                totals["became_one"] += abs(after) == 1
                totals["became_zero"] += not after
    return {"totals": totals, "gap_rgba": gaps, "signed": transitions}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    try:
        print(json.dumps(analyze(parser.parse_args().root), indent=2, sort_keys=True))
    except (OSError, ValueError) as error:
        parser.error(str(error))
