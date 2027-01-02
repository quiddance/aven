"""Embed the pinned synthetic Windows download frame without any guest input files."""

import hashlib
import sys
from pathlib import Path


def emit(fixtures, out):
    data = (fixtures / "download-v1.jsonl").read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(data).hexdigest() != "8ed6e92b6ad7db87633d084bde22b7be5ade59f46af47b7425db8dc2ca8eb246":
        raise ValueError("unexpected download fixture")
    windows, _mac = data.splitlines()
    literal = "".join(f"\\{byte:03o}" for byte in windows)
    with (out / "DownloadFrames.h").open("x", encoding="ascii") as header:
        print(f'constexpr char snapshot[] = "{literal}";', file=header)


if __name__ == "__main__":
    emit(Path(sys.argv[1]), Path(sys.argv[2]))
