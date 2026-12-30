"""Compare packed 8-bit synthetic frames exactly, row by row from the top left."""

import argparse
import hashlib
import json
import sys
from pathlib import Path

MAX_EDGE = 16_384
MAX_PIXELS = 16_777_216


def frame_size(width, height, pixel_format):
    if any(type(n) is not int or not 1 <= n <= MAX_EDGE for n in (width, height)):
        raise ValueError
    if width * height > MAX_PIXELS or pixel_format not in ("rgba", "bgra"):
        raise ValueError
    return width * height * 4


def compare(reference: bytes, candidate: bytes, width: int, height: int, pixel_format: str) -> dict:
    """Return exact differences or raise ValueError for invalid or blank frames.

    bounding_box is null for equal frames, otherwise [left, top, right, bottom]
    in pixels with exclusive right and bottom edges. Both formats put alpha last.
    """
    size = frame_size(width, height, pixel_format)
    for frame in (reference, candidate):
        if not isinstance(frame, bytes) or len(frame) != size:
            raise ValueError
        if frame.count(frame[:4]) == width * height or not any(frame[3::4]):
            raise ValueError

    changed = largest = 0
    left, top, right, bottom = width, height, 0, 0
    stride = width * 4
    for y in range(height):
        start = y * stride
        end = start + stride
        if reference[start:end] == candidate[start:end]:
            continue
        top = min(top, y)
        bottom = y + 1
        for offset in range(start, end, 4):
            before = reference[offset : offset + 4]
            after = candidate[offset : offset + 4]
            if before == after:
                continue
            x = (offset - start) // 4
            left = min(left, x)
            right = max(right, x + 1)
            changed += 1
            for channel in range(4):
                largest = max(largest, abs(before[channel] - after[channel]))

    return {
        "reference_sha256": hashlib.sha256(reference).hexdigest(),
        "candidate_sha256": hashlib.sha256(candidate).hexdigest(),
        "changed_pixels": changed,
        "total_pixels": width * height,
        "max_channel_delta": largest,
        "bounding_box": [left, top, right, bottom] if changed else None,
    }


class Parser(argparse.ArgumentParser):
    def error(self, message):
        # argparse's default diagnostic can echo private paths and invalid arguments.
        raise ValueError


def read_frame(path, size):
    if not path.is_file() or path.stat().st_size != size:
        raise ValueError
    with path.open("rb") as stream:
        return stream.read(size + 1)


def main(argv):
    parser = Parser(prog="compare_desktop_pixels.py", description=__doc__, allow_abbrev=False)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--width", type=int, required=True)
    parser.add_argument("--height", type=int, required=True)
    parser.add_argument("--format", choices=("rgba", "bgra"), required=True)
    try:
        args = parser.parse_args(argv)
        size = frame_size(args.width, args.height, args.format)
        reference = read_frame(args.reference, size)
        candidate = read_frame(args.candidate, size)
        result = compare(reference, candidate, args.width, args.height, args.format)
    except (OSError, ValueError):
        parser.print_usage(sys.stderr)
        print("Invalid arguments or unreadable, malformed or blank frame", file=sys.stderr)
        return 2
    print(json.dumps(result))
    return int(result["changed_pixels"] != 0)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
