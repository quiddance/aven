"""Embed the pinned synthetic Settings search frames as exact UTF-8 bytes."""

import hashlib
import sys
from pathlib import Path


def emit(fixtures, out):
    data = (fixtures / "search-v1.jsonl").read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(data).hexdigest() != "31f1d82abe922c01c7203a3a43d523cc716684b5248c795d98e199ccc20fbbb1":
        raise ValueError("unexpected Settings search fixture")
    with (out / "SearchFrames.h").open("x", encoding="ascii") as header:
        print("constexpr std::string_view frames[] = {", file=header)
        for frame in data.splitlines():
            literal = "".join(f"\\{byte:03o}" for byte in frame)
            print(f'    "{literal}",', file=header)
        print("};", file=header)


if __name__ == "__main__":
    emit(Path(sys.argv[1]), Path(sys.argv[2]))
